import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pharmaflow/app_services.dart';
import 'package:pharmaflow/auth/auth_service.dart';
import 'package:pharmaflow/core/ids.dart';
import 'package:pharmaflow/core/session.dart';
import 'package:pharmaflow/data/db/database.dart';
import 'package:pharmaflow/sync/remote_store.dart';
import 'package:pharmaflow/sync/sync_engine.dart';
import 'package:pharmaflow/sync/sync_pull.dart';
import 'package:pharmaflow/sync/sync_runner.dart';
import 'package:pharmaflow/ui/screens/sync_queue_screen.dart';
import 'package:pharmaflow/ui/theme.dart';
import 'package:pharmaflow/ui/widgets/sync_alerts.dart';

import 'fake_auth.dart';
import 'fake_remote.dart';
import 'helpers.dart';
import 'widget_helpers.dart';

/// ما يراه المستخدم من المزامنة: عدد ما ينتظره، وأخطاء يفهمها.
void main() {
  // نصوص كما تأتي من Firebase على الآيفون والأندرويد.
  const lost = [
    'غير متصل: انتهت مهلة الاتصال بالخادم',
    '[cloud_firestore/unknown] Network error (such as timeout, interrupted '
        'connection or unreachable host) has occurred.',
    'سحب: [cloud_firestore/unknown] Network error (such as timeout, '
        'interrupted connection or unreachable host) has occurred.',
    'غير متصل: failed to connect to all addresses; last error: INTERNAL: '
        'ipv4:192.0.2.1:443: Handshake read failed (Socket closed)',
  ];

  group('نص الخطأ', () {
    test('كل أشكال الانقطاع جملة واحدة', () {
      expect(
        {for (final e in lost) syncErrorText(e)},
        {'انقطع الإنترنت أثناء المزامنة'},
      );
      // الآيفون: رمز unknown، والنص وحده يدل على الانقطاع.
      expect(
        isConnectionLost('unknown', 'Network error (such as timeout…'),
        isTrue,
      );
      expect(isConnectionLost('unavailable', null), isTrue);
      expect(isConnectionLost('unknown', 'Internal assertion'), isFalse);
      expect(isConnectionLost('permission-denied', null), isFalse);
    });

    test('انتهاء الحصة ورفض القواعد لا يُقال عنهما انقطاع', () {
      expect(syncErrorText('غير متصل: Quota exceeded.'), contains('حصة'));
      expect(
        syncErrorText('[cloud_firestore/permission-denied] The caller does…'),
        contains('قواعد Firestore'),
      );
    });

    test('رسائل البرنامج تبقى كما هي، وغيرها يبقى نصه للدعم', () {
      for (final e in [
        SyncEngine.medicalRulesHint,
        const SyncSignedOutException().toString(),
      ]) {
        expect(syncErrorText(e), e);
        expect(syncErrorText('سحب: $e'), e);
      }
      expect(
        syncErrorText('Bad state: boom'),
        'لم تكتمل المزامنة: Bad state: boom',
      );
    });
  });

  group('العدد والشاشة', () {
    late AppDatabase db;
    late FakeRemoteStore remote;
    late SyncRunner runner;
    late AuthService auth;
    late AppServices s;

    setUpAll(loadAppFonts);
    setUp(() {
      db = memoryDb();
      remote = FakeRemoteStore();
      runner = SyncRunner(
        SyncEngine(db, remote),
        connectivityChanges: const Stream.empty(),
      );
      auth = AuthService(
        db,
        FakeAuthGateway()..addAccount('a@ph.ps', 'secret1'),
      );
      s = AppServices(db: db, auth: auth, syncRunner: runner);
    });
    tearDown(() => db.close());

    Future<int> conflicts() async =>
        (await s.watchSyncCounts().first).conflicts;

    /// دواء عُدّل هنا 4 مرات دون إنترنت، وعُدّل على جهاز آخر.
    Future<String> editedOnBoth(SessionContext ctx) async {
      final med = await addMedicine(db, ctx, name: 'Testol');
      await runner.engine.pushPending();
      remote.docs['medicines/$med'] = {
        ...remote.docs['medicines/$med']!,
        'sale_price': 1800,
        'rev': 2,
        '_hash': 'other',
      };
      for (var rev = 2; rev <= 5; rev++) {
        await db.customStatement(
          'UPDATE medicines SET sale_price = ?, rev = ? WHERE id = ?',
          [1500 + rev, rev, med],
        );
      }
      expect((await runner.engine.pushPending()).conflicts, 1);
      return med;
    }

    Future<void> waitingRow() => db
        .into(db.syncConflicts)
        .insert(
          SyncConflictsCompanion.insert(
            id: newId(),
            entityTable: 'stock_movements',
            entityId: newId(),
            localPayload: waitingParentMarker,
            remotePayload: const Value('{}'),
            detectedAt: 1,
          ),
        );

    test('دواء واحد عُدّل مرات كثيرة يُعد مرة، وينتهي بعد القرار', () async {
      final ctx = await localCtx(db);
      expect(await conflicts(), 0);
      await editedOnBoth(ctx);
      expect(await conflicts(), 1);
      await waitingRow(); // يُضاف وحده: لا ينتظر المستخدم.
      expect(await conflicts(), 1);

      final c = (await db.select(db.syncConflicts).get()).firstWhere(
        (c) => c.entityTable == 'medicines',
      );
      await runner.engine.puller.resolveMasterConflict(
        ctx,
        c.id,
        keepLocal: true,
      );
      expect(await conflicts(), 0);
    });

    test('«تمت المراجعة» تُنهي التنبيه لسجل ثابت', () async {
      final ctx = await localCtx(db);
      final med = await addMedicine(db, ctx);
      final b = await addBatch(db, ctx, med);
      final mv = await addMovement(db, ctx, med, b, 'purchase', 5);
      remote.docs['stock_movements/$mv'] = {'qty_delta': 999, '_hash': 'x'};
      await runner.engine.pushPending();
      expect(await conflicts(), 1);
      final c = await db.select(db.syncConflicts).getSingle();
      await runner.engine.puller.acknowledge(ctx, c.id);
      expect(await conflicts(), 0);
    });

    testWidgets('الرئيسية تقول العدد الصحيح، والشاشة سطر لكل سبب', (
      tester,
    ) async {
      phoneView(tester);
      late SessionContext ctx;
      await tester.runAsync(() async {
        final user = await auth.signIn('a@ph.ps', 'secret1');
        ctx = SessionContext(
          userId: user.id,
          deviceId: await db.deviceId(),
          role: user.role,
        );
        await editedOnBoth(ctx);
        await waitingRow();
        for (final (i, e) in lost.indexed) {
          for (var n = 0; n <= i; n++) {
            await db
                .into(db.syncErrors)
                .insert(SyncErrorsCompanion.insert(at: 1000 + i, message: e));
          }
        }
      });
      await tester.pumpWidget(
        AppScope(
          services: s,
          child: SessionScope(
            session: ctx,
            child: MaterialApp(
              theme: buildTheme(Brightness.light),
              home: Directionality(
                textDirection: TextDirection.rtl,
                child: Scaffold(
                  body: SyncAlerts(
                    builder: (_, rows) => Column(children: rows),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await settle(tester);
      await press(tester, find.text('$conflictsText: 1'));
      expect(find.byType(SyncQueueScreen), findsOneWidget);
      expect(find.text('إبقاء نسخة هذا الجهاز'), findsOneWidget);
      expect(find.text('بانتظار جهاز آخر'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('انقطع الإنترنت أثناء المزامنة'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      // 1 + 2 + 3 + 4 بنصوص مختلفة.
      expect(find.textContaining('تكرر 10 مرات'), findsOneWidget);
      expect(find.textContaining('Network error'), findsNothing);
      expect(find.textContaining('ipv4'), findsNothing);
      await closeApp(tester);
    });
  });
}
