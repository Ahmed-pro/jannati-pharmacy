import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pharmaflow/app.dart';
import 'package:pharmaflow/app_services.dart';
import 'package:pharmaflow/auth/auth_service.dart';
import 'package:pharmaflow/auth/local_auth_gateway.dart';
import 'package:pharmaflow/data/db/database.dart';
import 'package:pharmaflow/data/demo/demo_account.dart';
import 'package:pharmaflow/data/demo/trial_data.dart';
import 'package:pharmaflow/license/license_service.dart';
import 'package:pharmaflow/ui/screens/backup_screen.dart';
import 'package:pharmaflow/ui/screens/inventory/import_medicines_screen.dart';

import 'helpers.dart';
import 'widget_helpers.dart';

void main() {
  setUpAll(loadAppFonts);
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

  test('التجهيز مرة واحدة، ولا يعيد البيانات بعد مسحها', () async {
    final gw = LocalAuthGateway(db);
    final auth = AuthService(db, gw);
    await prepareDemo(db, gw, auth);
    expect(auth.current.value, isNull);
    final n = (await db.select(db.medicines).get()).length;
    expect(n, trialMeds.length);
    await prepareDemo(db, gw, auth);
    expect((await db.select(db.medicines).get()).length, n);
    expect((await gw.listMembers()).single.email, 'demo');
  });

  late LicenseService license;
  late DateTime now;

  /// يفتح النسخة التجريبية كأول مرة ويدخل بالحساب الجاهز.
  Future<void> open(WidgetTester tester) async {
    phoneView(tester);
    now = DateTime.now();
    late LocalAuthGateway gw;
    late AuthService auth;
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
    await settle(tester, 20);
    // الحقول معبّأة: يكفي زر الدخول.
    await tester.tap(find.widgetWithText(FilledButton, 'تسجيل الدخول'));
    await settle(tester, 40);
  }

  testWidgets('دخول بالحساب الجاهز، ثم إقفال كامل بعد 14 يومًا', (
    tester,
  ) async {
    await open(tester);
    expect(find.text('مستخدم تجريبي، مالك'), findsOneWidget);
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
    expect(find.text('مستخدم تجريبي، مالك'), findsNothing);
    await closeApp(tester);
  });

  testWidgets('النسخ الاحتياطي وملفات الأدوية موقوفة، وغيرها يعمل', (
    tester,
  ) async {
    await open(tester);
    final stopped = find.text(
      'موقوف في النسخة التجريبية، ويعمل في النسخة الكاملة.',
    );
    Future<void> expectStopped() async {
      expect(stopped, findsOneWidget);
      Navigator.pop(tester.element(stopped));
      await settle(tester);
      expect(stopped, findsNothing);
    }

    Future<void> menu(String item) async {
      await tester.tap(find.byTooltip('المزيد'));
      await settle(tester);
      await tester.tap(find.text(item));
      await settle(tester);
    }

    await openSection(tester, 'الإعدادات');
    await press(tester, find.text('النسخ الاحتياطي'));
    await expectStopped();
    expect(find.byType(BackupScreen), findsNothing);
    await tester.drag(find.byType(ListView), const Offset(0, -2000));
    await settle(tester);
    expect(find.text('تسجيل الخروج'), findsOneWidget);
    expect(find.text('مسح كل البيانات'), findsNothing);

    await openSection(tester, 'المعلومات الطبية');
    for (final item in ['تنزيل ملف Excel', 'رفع ملف Excel']) {
      await menu(item);
      await expectStopped();
    }

    await openSection(tester, 'الأدوية');
    await menu('استيراد من Excel');
    await expectStopped();
    expect(find.byType(ImportMedicinesScreen), findsNothing);
    await menu('طباعة المخزون');
    await press(tester, find.text('مشاركة'));
    await expectStopped();

    // تقرير المبيعات يُطبع ويُرسل كالعادة.
    await openSection(tester, 'التقارير');
    await press(tester, find.text('المبيعات'));
    await press(tester, find.text('مشاركة'));
    expect(stopped, findsNothing);
    expect(find.text('ملف PDF'), findsOneWidget);
    await closeApp(tester);
  });
}
