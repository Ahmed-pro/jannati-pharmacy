import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:drift/isolate.dart' show DriftRemoteException;
import 'package:sqlite3/sqlite3.dart' show SqliteException;

import '../core/clock.dart';
import '../core/errors.dart';
import '../core/ids.dart';
import '../core/session.dart';
import '../data/db/database.dart';
import '../data/db/schema_sql.dart';
import 'payload.dart';
import 'remote_store.dart';

/// ترتيب السحب: الجداول الأب قبل الأبناء (قيود العلاقات).
const pullOrder = <String>[
  'expense_categories',
  'suppliers',
  'customers',
  'employees',
  'substances',
  'medicines',
  'medical_info',
  'batches',
  'purchase_invoices',
  'purchase_invoice_lines',
  'purchase_invoice_voids',
  'sales_invoices',
  'sales_invoice_lines',
  'sales_invoice_voids',
  'stock_movements',
  'payments',
  'expenses',
  'employee_pay_terms',
  'attendance_events',
  'employee_ledger',
  'audit_log',
];

/// علامة سجل وارد ينتظر سجلًا مرتبطًا لم يصل بعد.
const waitingParentMarker = '"__waiting_parent__"';

/// بداية علامة سجل وارد رفضته قاعدة هذا الجهاز، وبعدها السبب.
const rejectedMarker = '"__rejected__: ';

/// نافذة إعادة القراءة للخلف (أمان ضد اختلاف التوقيت): سجل حُفظ بوقت أقدم من
/// آخر ما قرأناه، لكنه لم يظهر على الخادم إلا بعده بلحظات.
const pullOverlapMicros = 60 * 1000 * 1000;

/// بعد هذه المدة من آخر جديد لا يبقى على الخادم سجل قيد الحفظ بوقت أقدم منه.
const pullSettleMs = 45 * 1000;

enum ApplyOutcome { inserted, updated, unchanged, conflict, waitingParent }

class PullResult {
  const PullResult({this.applied = 0, this.conflicts = 0, this.waiting = 0});
  final int applied;
  final int conflicts;
  final int waiting;
}

/// يسحب عمليات الأجهزة الأخرى من السحابة ويطبقها محليًا.
///
/// - السجلات الثابتة تُضاف فقط ولا تُستبدل: نفس المعرّف بمحتوى مختلف = تعارض.
/// - البيانات الأساسية تُحدَّث فقط إذا كانت نسخة الخادم أحدث ولا يوجد تعديل
///   محلي لم يُرفع؛ وإلا تُسجل كتعارض يختار المستخدم فيه.
/// - كل سجل يُتحقق من بصمته قبل حفظه، ويُطبَّق في معاملة مستقلة.
/// - تطبيق نفس السجل مرتين لا يغيّر شيئًا (المعرّف ثابت).
class SyncPuller {
  SyncPuller(this.db, this.remote, {this.clock = const Clock()});

  final AppDatabase db;
  final RemoteStore remote;
  final Clock clock;
  final _columns = <String, Set<String>>{};

  static const cursorKey = 'pull_cursor:all';

  /// وقت هذا الجهاز عند آخر تقدّم لموضع السحب.
  static const movedKey = 'pull_cursor:moved_at';

  /// الموضع الذي أُعيدت قراءة ما قبله. ما دام هو الموضع الحالي يُسأل الخادم عن
  /// الجديد فقط: قراءة واحدة بدل إعادة قراءة كل ما رُفع في آخر دقيقة.
  static const settledKey = 'pull_cursor:settled';

  Future<PullResult> pullAll({int pageSize = 300}) async {
    var applied = 0;
    var conflicts = 0;
    var cursor = PullCursor.decode(await db.getSetting(cursorKey));
    final started = clock.nowMs();
    var asked = started;
    var moved = false;
    final settled =
        cursor != null && await db.getSetting(settledKey) == cursor.encode();
    var after = cursor == null || settled
        ? cursor
        : PullCursor(cursor.serverMicros - pullOverlapMicros, '');
    while (true) {
      asked = clock.nowMs();
      final page = await remote.pullChanges(after: after, limit: pageSize);
      // داخل الصفحة: الأب قبل الابن. ما يصل قبل أبيه من صفحة لاحقة ينتظر.
      final sorted = [...page]
        ..sort((a, b) {
          final t = pullOrder
              .indexOf(a.collection)
              .compareTo(pullOrder.indexOf(b.collection));
          if (t != 0) return t;
          return a.cursor.isAfter(b.cursor) ? 1 : -1;
        });
      for (final doc in sorted) {
        // جدول من إصدار أحدث من التطبيق.
        if (!syncedTables.contains(doc.collection)) continue;
        final outcome = await apply(doc.collection, doc.data);
        switch (outcome) {
          case ApplyOutcome.inserted || ApplyOutcome.updated:
            applied++;
          case ApplyOutcome.conflict:
            conflicts++;
          case ApplyOutcome.waitingParent || ApplyOutcome.unchanged:
            break;
        }
      }
      if (page.isNotEmpty) {
        final last = page.last.cursor;
        if (cursor == null || last.isAfter(cursor)) {
          cursor = last;
          moved = true;
          await db.setSetting(cursorKey, cursor.encode());
          await db.setSetting(movedKey, '$asked');
        }
      }
      if (page.length < pageSize) break;
      after = page.last.cursor;
    }
    if (cursor != null && !settled && !moved) {
      final at = int.tryParse(await db.getSetting(movedKey) ?? '');
      if (at == null || at > started) {
        await db.setSetting(movedKey, '$started');
      } else if (started - at >= pullSettleMs) {
        await db.setSetting(settledKey, cursor.encode());
      }
    }
    // ما كان ينتظر سجلًا مرتبطًا يُعاد بعد وصول أبيه، حتى لا يبقى جديد
    // (قد يكون الأب نفسه منتظرًا).
    while (true) {
      final n = await _retryWaiting();
      applied += n;
      if (n == 0) break;
    }
    await db.setSetting('last_pull_ok_at', clock.nowMs().toString());
    final waiting = await _waitingCount();
    return PullResult(applied: applied, conflicts: conflicts, waiting: waiting);
  }

  Future<Set<String>> _cols(String table) async {
    final c = _columns[table];
    if (c != null) return c;
    final rows = await db.customSelect('PRAGMA table_info("$table")').get();
    return _columns[table] = rows.map((r) => r.read<String>('name')).toSet();
  }

  TableInfo<Table, dynamic> _info(String table) =>
      db.allTables.firstWhere((t) => t.actualTableName == table);

  /// يطبّق سجلًا واردًا واحدًا.
  Future<ApplyOutcome> apply(String table, Map<String, Object?> remoteData) {
    return db.transaction(() async {
      final id = remoteData['id'] as String?;
      final hash = remoteData['_hash'] as String?;
      final data = {
        for (final e in remoteData.entries)
          if (!e.key.startsWith('_')) e.key: e.value,
      };
      if (id == null || hash == null || payloadHash(data) != hash) {
        await _conflict(table, id ?? '?', '"__bad_hash__"', remoteData);
        return ApplyOutcome.conflict;
      }
      final cols = await _cols(table);
      final row = {
        for (final e in data.entries)
          if (cols.contains(e.key)) e.key: e.value,
      };
      final local = await readRow(db, table, id);

      if (immutableTables.contains(table)) {
        if (local != null) {
          if (payloadHash(local) == hash) return ApplyOutcome.unchanged;
          await _conflict(table, id, jsonEncode(local), remoteData);
          return ApplyOutcome.conflict;
        }
        return _insert(table, id, row, remoteData);
      }

      // بيانات أساسية.
      final remoteRev = (row['rev'] as num).toInt();
      if (local == null) {
        final r = await _insert(table, id, row, remoteData);
        if (r == ApplyOutcome.inserted) await _setSynced(table, id, remoteRev);
        return r;
      }
      final localRev = (local['rev'] as num).toInt();
      if (remoteRev == localRev && payloadHash(local) != hash) {
        return _fillNewColumns(table, id, local, row);
      }
      if (remoteRev <= localRev) return ApplyOutcome.unchanged;
      final unsent = await db
          .customSelect(
            'SELECT COUNT(*) AS n FROM sync_outbox WHERE entity_table = ? '
            "AND entity_id = ? AND status IN ('pending', 'conflict')",
            variables: [Variable.withString(table), Variable.withString(id)],
          )
          .getSingle();
      if (unsent.read<int>('n') > 0) {
        await _conflict(table, id, jsonEncode(local), remoteData);
        return ApplyOutcome.conflict;
      }
      final setCols = row.keys.where((k) => k != 'id').toList();
      try {
        await db.customUpdate(
          'UPDATE "$table" SET ${setCols.map((c) => '"$c" = ?').join(', ')} '
          'WHERE id = ?',
          variables: [
            for (final c in setCols) Variable<Object>(row[c]),
            Variable.withString(id),
          ],
          updates: {_info(table)},
          updateKind: UpdateKind.update,
        );
      } on Object catch (e) {
        if (_code(e) == null) rethrow;
        await _conflict(table, id, jsonEncode(local), remoteData);
        return ApplyOutcome.conflict;
      }
      await _setSynced(table, id, remoteRev);
      return ApplyOutcome.updated;
    });
  }

  /// نفس نسخة السجل، لكن هذا الجهاز استلمها وهو على إصدار قديم لا يعرف
  /// بعض أعمدتها: تُملأ الفارغة فقط، حتى لا يرفعها ناقصة عند أول تعديل.
  Future<ApplyOutcome> _fillNewColumns(
    String table,
    String id,
    Map<String, Object?> local,
    Map<String, Object?> row,
  ) async {
    final same = row.entries.every(
      (e) => local[e.key] == null || local[e.key] == e.value,
    );
    final empty = [
      for (final e in row.entries)
        if (e.value != null && local[e.key] == null) e.key,
    ];
    // محتوى مختلف فعلًا: يبقى للتعارضات كما كان.
    if (!same || empty.isEmpty) return ApplyOutcome.unchanged;
    await db.customStatement('DROP TRIGGER IF EXISTS trg_${table}_rev');
    await db.customUpdate(
      'UPDATE "$table" SET ${empty.map((c) => '"$c" = ?').join(', ')} '
      'WHERE id = ?',
      variables: [
        for (final c in empty) Variable<Object>(row[c]),
        Variable.withString(id),
      ],
      updates: {_info(table)},
      updateKind: UpdateKind.update,
    );
    await db.customStatement(revTrigger(table));
    return ApplyOutcome.updated;
  }

  Future<ApplyOutcome> _insert(
    String table,
    String id,
    Map<String, Object?> row,
    Map<String, Object?> remoteData,
  ) async {
    if (await _missingParent(table, row)) {
      await _conflict(table, id, waitingParentMarker, remoteData);
      return ApplyOutcome.waitingParent;
    }
    final cols = row.keys.toList();
    try {
      await db.customInsert(
        'INSERT INTO "$table" (${cols.map((c) => '"$c"').join(', ')}) '
        'VALUES (${List.filled(cols.length, '?').join(', ')})',
        variables: [for (final c in cols) Variable<Object>(row[c])],
        updates: {_info(table)},
      );
      // إن كان ينتظر سابقًا فقد وصل الآن.
      await _markResolved(null, table, id, 'applied');
      return ApplyOutcome.inserted;
    } on Object catch (e) {
      final code = _code(e);
      if (code == null) rethrow;
      // 787 = سجل أب غير موجود بعد: ينتظر ويُعاد لاحقًا.
      if (code == 787) {
        await _conflict(table, id, waitingParentMarker, remoteData);
        return ApplyOutcome.waitingParent;
      }
      await _conflict(table, id, '$rejectedMarker${_msg(e)}"', remoteData);
      return ApplyOutcome.conflict;
    }
  }

  /// أصول تفحصها مُشغّلات SQLite قبل قيود العلاقات: وصول السجل قبلها يظهر
  /// كرفض (REVERSAL_MISMATCH مثلًا) لا كأصل ناقص، فنفحصها قبل الحفظ.
  static const _triggerParents = {
    'stock_movements': {
      'batch_id': 'batches',
      'reverses_id': 'stock_movements',
    },
    'payments': {'reverses_id': 'payments'},
  };

  Future<bool> _missingParent(String table, Map<String, Object?> row) async {
    for (final p in (_triggerParents[table] ?? const {}).entries) {
      final ref = row[p.key] as String?;
      if (ref != null && await readRow(db, p.value, ref) == null) return true;
    }
    return false;
  }

  static int? _code(Object e) {
    final inner = e is DriftRemoteException ? e.remoteCause : e;
    return inner is SqliteException ? inner.extendedResultCode : null;
  }

  static String _msg(Object e) {
    final inner = e is DriftRemoteException ? e.remoteCause : e;
    return inner is SqliteException ? inner.message : '$inner';
  }

  Future<void> _setSynced(String table, String id, int rev) => db
      .into(db.syncState)
      .insertOnConflictUpdate(
        SyncStateCompanion.insert(
          entityTable: table,
          entityId: id,
          syncedRev: rev,
        ),
      );

  /// يسجل تعارضًا (مرة واحدة لكل سجل ما دام غير محلول).
  Future<void> _conflict(
    String table,
    String id,
    String localPayload,
    Map<String, Object?> remoteData,
  ) async {
    final open =
        await (db.select(db.syncConflicts)..where(
              (t) =>
                  t.entityTable.equals(table) &
                  t.entityId.equals(id) &
                  t.resolvedAt.isNull(),
            ))
            .get();
    final remoteJson = jsonEncode(remoteData, toEncodable: (o) => o.toString());
    final waiting = localPayload == waitingParentMarker;
    final same = open
        .where((c) => (c.localPayload == waitingParentMarker) == waiting)
        .toList();
    if (same.isNotEmpty) {
      // تعارض مفتوح لنفس السجل: نحدّث نسخة الخادم فقط (لا تكرار).
      await (db.update(db.syncConflicts)
            ..where((t) => t.id.equals(same.last.id)))
          .write(SyncConflictsCompanion(remotePayload: Value(remoteJson)));
      return;
    }
    await db
        .into(db.syncConflicts)
        .insert(
          SyncConflictsCompanion.insert(
            id: newId(),
            entityTable: table,
            entityId: id,
            localPayload: localPayload,
            remotePayload: Value(remoteJson),
            detectedAt: clock.nowMs(),
          ),
        );
  }

  Future<int> _waitingCount() async =>
      (await db
              .customSelect(
                'SELECT COUNT(*) AS n FROM sync_conflicts WHERE resolved_at IS NULL '
                'AND local_payload = ?',
                variables: [Variable.withString(waitingParentMarker)],
              )
              .getSingle())
          .read<int>('n');

  /// إعادة محاولة السجلات التي كانت تنتظر سجلًا مرتبطًا، والأدوية التي رفضتها
  /// إصدارات قبل 2.0.1 لأن باركودها مسجل هنا لدواء آخر.
  Future<int> _retryWaiting() async {
    final waiting =
        await (db.select(db.syncConflicts)
              ..where(
                (t) =>
                    t.resolvedAt.isNull() &
                    (t.localPayload.equals(waitingParentMarker) |
                        (t.entityTable.equals('medicines') &
                            t.localPayload.like('$rejectedMarker%barcode%'))),
              )
              ..orderBy([(t) => OrderingTerm.asc(t.detectedAt)]))
            .get();
    var applied = 0;
    for (final w in waiting) {
      if (await _retry(w)) applied++;
    }
    return applied;
  }

  /// يعيد تطبيق نسخة الخادم المحفوظة مع التعارض. true إن حُفظت الآن.
  Future<bool> _retry(SyncConflict c) async {
    final r = await apply(
      c.entityTable,
      (jsonDecode(c.remotePayload!) as Map).cast<String, Object?>(),
    );
    // ما زال ينتظر أو مرفوضًا: يبقى سجله المفتوح نفسه.
    if (r == ApplyOutcome.waitingParent ||
        r == ApplyOutcome.conflict && c.localPayload != waitingParentMarker) {
      return false;
    }
    await (db.update(
      db.syncConflicts,
    )..where((t) => t.id.equals(c.id) & t.resolvedAt.isNull())).write(
      SyncConflictsCompanion(
        resolvedAt: Value(clock.nowMs()),
        resolution: const Value('retried'),
        resolvedBy: const Value('system'),
      ),
    );
    return r == ApplyOutcome.inserted || r == ApplyOutcome.updated;
  }

  // ------------------------------------------------------- حل التعارضات

  /// حل تعارض في بيانات أساسية: الإبقاء على النسخة المحلية أو اعتماد نسخة
  /// الجهاز الآخر. النتيجة تعديل محلي جديد أعلى من النسختين يُرفع للسحابة.
  Future<void> resolveMasterConflict(
    SessionContext ctx,
    String conflictId, {
    required bool keepLocal,
  }) {
    return db.transaction(() async {
      final c = await (db.select(
        db.syncConflicts,
      )..where((t) => t.id.equals(conflictId))).getSingle();
      if (c.resolvedAt != null) {
        throw const BusinessException('اختيرت نسخته من قبل');
      }
      if (!masterTables.contains(c.entityTable) || c.remotePayload == null) {
        throw const BusinessException('هذا التعارض للمراجعة فقط');
      }
      final table = c.entityTable;
      final remote = {
        for (final e in (jsonDecode(
          c.remotePayload!,
        ) as Map).cast<String, Object?>().entries)
          if (!e.key.startsWith('_')) e.key: e.value,
      };
      final local = await readRow(db, table, c.entityId);
      if (local == null) {
        throw const BusinessException('هذا السجل غير موجود على هذا الجهاز');
      }
      final cols = (await _cols(table)).where((k) => k != 'id').toList();
      final remoteRev = (remote['rev'] as num).toInt();
      final localRev = (local['rev'] as num).toInt();
      final deviceId = await db.deviceId();
      Future<void> write(Map<String, Object?> v) => db.customUpdate(
        'UPDATE "$table" SET ${cols.map((k) => '"$k" = ?').join(', ')} '
        'WHERE id = ?',
        variables: [
          for (final k in cols) Variable<Object>(v[k]),
          Variable.withString(c.entityId),
        ],
        updates: {_info(table)},
        updateKind: UpdateKind.update,
      );
      var base = local;
      // تطبيق نسخة الخادم أولًا إن كانت أحدث (كي يرتفع rev فوقها).
      if (remoteRev > localRev && remote['updated_device_id'] != deviceId) {
        await write({...local, ...remote});
        base = {...local, ...remote};
      }
      final chosen = keepLocal ? local : remote;
      final now = clock.nowMs();
      await write({
        ...base,
        for (final k in cols)
          if (!const {
            'id',
            'created_at',
            'created_by',
            'device_id',
            'rev',
            'updated_at',
            'updated_by',
            'updated_device_id',
          }.contains(k))
            k: chosen[k],
        'rev': (base['rev'] as num).toInt() + 1,
        'updated_at': now,
        'updated_by': ctx.userId,
        'updated_device_id': deviceId,
      });
      await _setSynced(table, c.entityId, remoteRev);
      // النسخ القديمة في الطابور حلّت محلها النسخة الجديدة.
      await db.customUpdate(
        "UPDATE sync_outbox SET status = 'synced', last_error = ? "
        "WHERE entity_table = ? AND entity_id = ? AND status = 'conflict'",
        variables: [
          Variable.withString('تم حل التعارض'),
          Variable.withString(table),
          Variable.withString(c.entityId),
        ],
        updates: {db.syncOutbox},
      );
      await _markResolved(
        ctx,
        c.entityTable,
        c.entityId,
        keepLocal ? 'kept_local' : 'took_remote',
      );
    });
  }

  /// سجل وارد رفضه هذا الجهاز: يُعاد حفظه كما وصل، ومعه ما كان ينتظره.
  Future<void> retryRejected(SessionContext ctx, String conflictId) async {
    final c = await (db.select(
      db.syncConflicts,
    )..where((t) => t.id.equals(conflictId))).getSingle();
    if (c.resolvedAt != null) {
      throw const BusinessException('اختيرت نسخته من قبل');
    }
    if (!await _retry(c)) {
      throw const BusinessException(
        'ما زال هذا السجل غير مقبول على هذا الجهاز. '
        'تأكد أن كل الأجهزة على آخر نسخة من التطبيق',
      );
    }
    while (await _retryWaiting() > 0) {}
  }

  /// تعارض في سجل ثابت: لا يُستبدل شيء؛ يُعلَّم كمراجَع فقط.
  Future<void> acknowledge(SessionContext ctx, String conflictId) async {
    final c = await (db.select(
      db.syncConflicts,
    )..where((t) => t.id.equals(conflictId))).getSingle();
    await (db.update(db.syncConflicts)..where((t) => t.id.equals(c.id))).write(
      SyncConflictsCompanion(
        resolvedAt: Value(clock.nowMs()),
        resolution: const Value('reviewed'),
        resolvedBy: Value(ctx.userId),
      ),
    );
  }

  Future<void> _markResolved(
    SessionContext? ctx,
    String table,
    String id,
    String how,
  ) =>
      (db.update(db.syncConflicts)..where(
            (t) =>
                t.entityTable.equals(table) &
                t.entityId.equals(id) &
                t.resolvedAt.isNull(),
          ))
          .write(
            SyncConflictsCompanion(
              resolvedAt: Value(clock.nowMs()),
              resolution: Value(how),
              resolvedBy: Value(ctx?.userId ?? 'system'),
            ),
          );
}
