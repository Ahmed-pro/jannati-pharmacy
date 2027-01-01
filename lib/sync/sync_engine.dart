import 'dart:convert';

import 'package:drift/drift.dart';

import '../core/clock.dart';
import '../core/ids.dart';
import '../data/db/database.dart';
import '../data/db/schema_sql.dart';
import '../data/repo/record_marks.dart';
import 'payload.dart';
import 'remote_store.dart';
import 'sync_pull.dart';

enum SyncRunStatus { idle, busy, completed, offline, failed }

class SyncRunResult {
  const SyncRunResult(
    this.status, {
    this.pushed = 0,
    this.conflicts = 0,
    this.pulled = 0,
    this.error,
  });

  final SyncRunStatus status;
  final int pushed;
  final int conflicts;

  /// سجلات وردت من أجهزة أخرى وطُبّقت.
  final int pulled;
  final String? error;
}

/// يرفع طابور المزامنة إلى السحابة بالترتيب.
///
/// ضمانات:
/// - لا يُعلَّم أي سجل "متزامن" إلا بعد أن يؤكد الخادم الحفظ.
/// - إعادة الرفع آمنة: المعرّف ثابت (UUID) والخادم لا يُنشئ نسخة ثانية،
///   ويُتعرف على السجل المرفوع سابقًا عبر الـ hash.
/// - لا يُستبدل أي سجل مالي أو مخزني أبدًا؛ أي اختلاف = تعارض محفوظ للمراجعة.
/// - السجلات المحلية لا تُحذف بعد الرفع.
/// - عند فشل الاتصال يتوقف الرفع، ويُسجل الخطأ، ويُعاد لاحقًا من نفس النقطة.
class SyncEngine {
  SyncEngine(this.db, this.remote, {this.clock = const Clock()});

  final AppDatabase db;
  final RemoteStore remote;
  final Clock clock;
  bool _running = false;
  late final puller = SyncPuller(db, remote, clock: clock);

  /// يُستدعى بعد كل رفع ناجح وقبل السحب (مزامنة حسابات الدخول).
  Future<void> Function()? beforePull;

  /// رفع الطابور ثم سحب عمليات الأجهزة الأخرى.
  Future<SyncRunResult> syncAll({bool pull = true}) async {
    final up = await pushPending();
    if (up.status != SyncRunStatus.completed || !pull) return up;
    try {
      await beforePull?.call();
      final down = await puller.pullAll();
      return SyncRunResult(
        SyncRunStatus.completed,
        pushed: up.pushed,
        conflicts: up.conflicts + down.conflicts,
        pulled: down.applied,
      );
    } on RemoteUnavailableException catch (e) {
      return SyncRunResult(
        SyncRunStatus.offline,
        pushed: up.pushed,
        conflicts: up.conflicts,
        error: e.message,
      );
    } catch (e) {
      await db
          .into(db.syncErrors)
          .insert(
            SyncErrorsCompanion.insert(
              at: clock.nowMs(),
              message: '$pullPrefix$e',
            ),
          );
      return SyncRunResult(
        SyncRunStatus.failed,
        pushed: up.pushed,
        conflicts: up.conflicts,
        error: e.toString(),
      );
    }
  }

  Future<SyncRunResult> pushPending({int batchSize = 200}) async {
    if (_running) return const SyncRunResult(SyncRunStatus.busy);
    _running = true;
    var pushed = 0;
    var conflicts = 0;
    // جداول رفضتها قواعد Firestore القديمة: تنتظر نشر القواعد، ويُرفع الباقي.
    final denied = <String>{};
    try {
      await _skipLocalOnly();
      while (true) {
        final entries =
            await (db.select(db.syncOutbox)
                  ..where(
                    (t) =>
                        t.status.equals('pending') &
                        t.entityTable.isNotIn(denied),
                  )
                  ..orderBy([(t) => OrderingTerm.asc(t.seq)])
                  ..limit(batchSize))
                .get();
        if (entries.isEmpty) break;

        // البيانات الأساسية أولًا (الأصل قبل ما يرتبط به)، ثم السجلات الثابتة
        // التي لم تُجرَّب بعد دفعة واحدة (أول ربط فيه آلاف السجلات)، ثم ما
        // رفضه الخادم منها واحدًا واحدًا.
        final firstTry = [
          for (final e in entries)
            if (e.attempts == 0 && immutableTables.contains(e.entityTable)) e,
        ];
        final batch = firstTry.length > 1 ? firstTry : const <SyncOutboxData>[];
        final masters = entries.where(
          (e) => !immutableTables.contains(e.entityTable),
        );
        final rest = entries.where(
          (e) => immutableTables.contains(e.entityTable),
        );
        for (final e in [...masters, null, ...rest]) {
          try {
            if (e == null) {
              if (batch.isNotEmpty) pushed += await _pushBatch(batch);
              continue;
            }
            if (denied.contains(e.entityTable)) continue;
            // قد يكون عولج ضمن نسخة أحدث لنفس السجل الأساسي.
            final fresh = await (db.select(
              db.syncOutbox,
            )..where((t) => t.seq.equals(e.seq))).getSingle();
            if (fresh.status != 'pending') continue;

            final outcome = await _pushOne(e);
            if (outcome == PushOutcome.conflict) {
              conflicts++;
            } else {
              pushed++;
            }
          } on RemoteUnavailableException catch (err) {
            await _recordFailure(
              e ?? batch.first,
              '$offlinePrefix${err.message}',
            );
            return SyncRunResult(
              SyncRunStatus.offline,
              pushed: pushed,
              conflicts: conflicts,
              error: err.message,
            );
          } catch (err) {
            if (e != null &&
                newRulesTables.contains(e.entityTable) &&
                err.toString().contains('permission-denied')) {
              denied.add(e.entityTable);
              await _recordFailure(e, medicalRulesHint);
              continue;
            }
            await _recordFailure(e ?? batch.first, err.toString());
            return SyncRunResult(
              SyncRunStatus.failed,
              pushed: pushed,
              conflicts: conflicts,
              error: err.toString(),
            );
          }
        }
      }
      await db.setSetting('last_sync_ok_at', clock.nowMs().toString());
      return SyncRunResult(
        SyncRunStatus.completed,
        pushed: pushed,
        conflicts: conflicts,
        error: denied.isEmpty ? null : medicalRulesHint,
      );
    } finally {
      _running = false;
    }
  }

  static const medicalRulesHint =
      'المعلومات الطبية لم تُرفع: انشر قواعد Firestore الجديدة '
      '(firestore-rules) من لوحة Firebase. باقي البيانات تُرفع كالعادة';

  /// سجلات الاطلاع تخرج من الطابور دون رفع، وتبقى على هذا الجهاز.
  Future<void> _skipLocalOnly() => db.customUpdate(
    "UPDATE sync_outbox SET status = 'synced', last_error = NULL "
    "WHERE status = 'pending' AND ${localOnlySql('sync_outbox')}",
    updates: {db.syncOutbox},
  );

  Future<int> _pushBatch(List<SyncOutboxData> entries) async {
    final writes = <RemoteWrite>[];
    for (final e in entries) {
      final row = await readRow(db, e.entityTable, e.entityId);
      if (row == null) return 0; // الرفع المفرد يسجل الخطأ.
      writes.add(
        RemoteWrite(
          collection: e.entityTable,
          id: e.entityId,
          data: row,
          hash: payloadHash(row),
        ),
      );
    }
    if (!await remote.createImmutableBatch(writes)) return 0;
    await db.transaction(() async {
      for (final e in entries) {
        await _markSynced(e.entityTable, e.entityId, revUpTo: e.rev);
      }
    });
    return entries.length;
  }

  Future<PushOutcome> _pushOne(SyncOutboxData e) async {
    final row = await readRow(db, e.entityTable, e.entityId);
    if (row == null) {
      throw StateError('السجل ${e.entityTable}/${e.entityId} غير موجود محليًا');
    }
    final hash = payloadHash(row);

    if (immutableTables.contains(e.entityTable)) {
      final res = await remote.createImmutable(
        collection: e.entityTable,
        id: e.entityId,
        data: row,
        hash: hash,
      );
      if (res.outcome == PushOutcome.conflict) {
        await _recordConflict(e, row, res.remoteData, revUpTo: e.rev);
      } else {
        await _markSynced(e.entityTable, e.entityId, revUpTo: e.rev);
      }
      return res.outcome;
    }

    if (masterTables.contains(e.entityTable)) {
      final rowRev = row['rev'] as int;
      final state =
          await (db.select(db.syncState)..where(
                (t) =>
                    t.entityTable.equals(e.entityTable) &
                    t.entityId.equals(e.entityId),
              ))
              .getSingleOrNull();
      final baseRev = state?.syncedRev ?? 0;
      final res = await remote.pushMaster(
        collection: e.entityTable,
        id: e.entityId,
        data: row,
        hash: hash,
        baseRev: baseRev,
      );
      if (res.outcome == PushOutcome.conflict) {
        await _recordConflict(e, row, res.remoteData, revUpTo: rowRev);
      } else {
        await db.transaction(() async {
          await db
              .into(db.syncState)
              .insertOnConflictUpdate(
                SyncStateCompanion.insert(
                  entityTable: e.entityTable,
                  entityId: e.entityId,
                  syncedRev: rowRev,
                ),
              );
          await _markSynced(e.entityTable, e.entityId, revUpTo: rowRev);
        });
      }
      return res.outcome;
    }

    throw StateError('جدول غير معروف للمزامنة: ${e.entityTable}');
  }

  Future<void> _markSynced(String table, String id, {required int revUpTo}) {
    return (db.update(db.syncOutbox)..where(
          (t) =>
              t.entityTable.equals(table) &
              t.entityId.equals(id) &
              t.rev.isSmallerOrEqualValue(revUpTo) &
              t.status.equals('pending'),
        ))
        .write(
          SyncOutboxCompanion(
            status: const Value('synced'),
            syncedAt: Value(clock.nowMs()),
            lastError: const Value(null),
          ),
        );
  }

  Future<void> _recordConflict(
    SyncOutboxData e,
    Map<String, Object?> local,
    Map<String, Object?>? remoteData, {
    required int revUpTo,
  }) {
    return db.transaction(() async {
      final open =
          await (db.select(db.syncConflicts)..where(
                (t) =>
                    t.entityTable.equals(e.entityTable) &
                    t.entityId.equals(e.entityId) &
                    t.resolvedAt.isNull(),
              ))
              .get();
      if (open.isNotEmpty) {
        await (db.update(
          db.syncConflicts,
        )..where((t) => t.id.equals(open.last.id))).write(
          SyncConflictsCompanion(
            localPayload: Value(jsonEncode(local)),
            remotePayload: Value(
              remoteData == null
                  ? null
                  : jsonEncode(remoteData, toEncodable: (o) => o.toString()),
            ),
          ),
        );
      } else {
        await db
            .into(db.syncConflicts)
            .insert(
              SyncConflictsCompanion.insert(
                id: newId(),
                entityTable: e.entityTable,
                entityId: e.entityId,
                localPayload: jsonEncode(local),
                remotePayload: Value(
                  remoteData == null
                      ? null
                      : jsonEncode(
                          remoteData,
                          toEncodable: (o) => o.toString(),
                        ),
                ),
                detectedAt: clock.nowMs(),
              ),
            );
      }
      await (db.update(db.syncOutbox)..where(
            (t) =>
                t.entityTable.equals(e.entityTable) &
                t.entityId.equals(e.entityId) &
                t.rev.isSmallerOrEqualValue(revUpTo) &
                t.status.equals('pending'),
          ))
          .write(const SyncOutboxCompanion(status: Value('conflict')));
    });
  }

  Future<void> _recordFailure(SyncOutboxData e, String message) {
    final now = clock.nowMs();
    return db.transaction(() async {
      await (db.update(db.syncOutbox)..where((t) => t.seq.equals(e.seq))).write(
        SyncOutboxCompanion(
          attempts: Value(e.attempts + 1),
          lastError: Value(message),
          lastAttemptAt: Value(now),
        ),
      );
      await db
          .into(db.syncErrors)
          .insert(
            SyncErrorsCompanion.insert(
              outboxSeq: Value(e.seq),
              at: now,
              message: message,
            ),
          );
    });
  }
}
