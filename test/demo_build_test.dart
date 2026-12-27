import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pharmaflow/app.dart';
import 'package:pharmaflow/app_services.dart';
import 'package:pharmaflow/core/session.dart';
import 'package:pharmaflow/data/backup/backup_service.dart';
import 'package:pharmaflow/auth/auth_service.dart';
import 'package:pharmaflow/auth/local_auth_gateway.dart';
import 'package:pharmaflow/data/db/database.dart';
import 'package:pharmaflow/data/demo/demo_account.dart';
import 'package:pharmaflow/license/license_service.dart';

import 'helpers.dart';

void main() {
  late AppDatabase db;
  late Directory dir;
  setUp(() async {
    db = memoryDb();
    dir = await Directory.systemTemp.createTemp('pf-demo');
  });
  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  test('النسخة التجريبية تصدّر ولا تستعيد ولا تدمج', () async {
    final svc = BackupService(backupsDir: dir, allowImport: false);
    final ctx = SessionContext(userId: 'u', deviceId: 'd', role: 'owner');
    await expectLater(
      svc.restore(backup: File('x'), liveDb: db, liveFile: File('y')),
      throwsA(isA<BackupException>()),
    );
    await expectLater(
      svc.merge(backup: File('x'), liveDb: db, ctx: ctx),
      throwsA(isA<BackupException>()),
    );
  });

  test('التجهيز مرة واحدة، ولا يعيد البيانات بعد مسحها', () async {
    final gw = LocalAuthGateway(db);
    final auth = AuthService(db, gw);
    await prepareDemo(db, gw, auth);
    expect(auth.current.value, isNull);
    final n = (await db.select(db.medicines).get()).length;
    expect(n, 20);
    await prepareDemo(db, gw, auth);
    expect((await db.select(db.medicines).get()).length, n);
    expect((await gw.listMembers()).single.email, 'demo');
  });

  testWidgets('دخول بالحساب الجاهز، ثم إقفال كامل بعد 14 يومًا', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.755;
    addTearDown(tester.view.reset);
    var now = DateTime.now();
    late LocalAuthGateway gw;
    late AuthService auth;
    late LicenseService license;
    await tester.runAsync(() async {
      gw = LocalAuthGateway(db);
      auth = AuthService(db, gw);
      await prepareDemo(db, gw, auth);
      license = LicenseService(
        file: File('${dir.path}/license.json'),
        deviceCode: 'K7QXM-4D2PA',
        now: () => now,
      );
      await license.load(existingInstall: await gw.hasAccounts());
    });
    Future<void> settle() async {
      for (var i = 0; i < 30; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    await tester.pumpWidget(
      PharmaApp(
        services: AppServices(
          db: db,
          auth: auth,
          syncRunner: null,
          localGateway: gw,
          license: license,
          isDemo: true,
        ),
      ),
    );
    await settle();
    // الحقول معبّأة: يكفي زر الدخول.
    await tester.tap(find.widgetWithText(FilledButton, 'تسجيل الدخول'));
    await settle();
    expect(find.text('أهلًا مستخدم تجريبي'), findsOneWidget);
    expect(find.text('نسخة تجريبية: الأيام الباقية 14'), findsOneWidget);

    // لا ذكر للمزامنة في نسخة العرض.
    expect(find.textContaining('بانتظار'), findsNothing);

    now = now.add(const Duration(days: 13));
    await tester.runAsync(license.refresh);
    await tester.pump();
    expect(find.text('انتهت الفترة التجريبية'), findsNothing);

    now = now.add(const Duration(days: 1, minutes: 1));
    await tester.runAsync(license.refresh);
    await tester.pump();
    expect(find.text('انتهت الفترة التجريبية'), findsOneWidget);
    expect(find.text('أهلًا مستخدم تجريبي'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}
