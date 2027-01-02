import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pharmaflow/app.dart';
import 'package:pharmaflow/app_services.dart';
import 'package:pharmaflow/auth/auth_service.dart';
import 'package:pharmaflow/auth/local_auth_gateway.dart';
import 'package:pharmaflow/core/dates.dart';
import 'package:pharmaflow/data/db/database.dart';
import 'package:pharmaflow/data/demo/demo_account.dart';
import 'package:pharmaflow/data/demo/trial_data.dart';
import 'package:pharmaflow/license/license.dart';
import 'package:pharmaflow/license/license_service.dart';
import 'package:pharmaflow/ui/screens/backup_screen.dart';
import 'package:pharmaflow/ui/screens/inventory/import_medicines_screen.dart';

import 'helpers.dart';
import 'license_codes.dart';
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

  late TestCodes codes;
  late LicenseService license;
  late DateTime now;
  Future<DateTime?> Function()? internet;

  String day(int fromToday) =>
      formatDate(DateTime(now.year, now.month, now.day + fromToday));

  Future<void> install() async {
    license = LicenseService(
      file: File('${dir.path}/trial.json'),
      deviceCode: testDevice,
      publicKey: codes.publicKey,
      trueTime: () async => internet?.call(),
      now: () => now,
    );
    await license.load(existingInstall: false);
  }

  /// يفتح النسخة التجريبية كأول مرة، فتطلب الكود.
  Future<void> open(WidgetTester tester) async {
    phoneView(tester);
    now = DateTime.now();
    internet = null;
    late LocalAuthGateway gw;
    late AuthService auth;
    await tester.runAsync(() async {
      codes = await TestCodes.create();
      gw = LocalAuthGateway(db);
      auth = AuthService(db, gw);
      await prepareDemo(db, gw, auth);
      await install();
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
  }

  Future<void> enterCode(WidgetTester tester, {required int days}) async {
    final code = await tester.runAsync(() => codes.issue(until: day(days)));
    await tester.enterText(find.byType(TextField), code!);
    await press(tester, find.text('تفعيل'));
  }

  Future<void> signIn(WidgetTester tester) async {
    // الحقول معبّأة: يكفي زر الدخول.
    await tester.tap(find.widgetWithText(FilledButton, 'تسجيل الدخول'));
    await settle(tester, 40);
  }

  /// يمرّ [d] والبرنامج مفتوح.
  Future<void> pass(WidgetTester tester, Duration d) async {
    now = now.add(d);
    await tester.runAsync(license.refresh);
    await settle(tester, 2);
  }

  final home = find.text('أهلًا مستخدم تجريبي');

  testWidgets('لا تُفتح إلا بكود، وتُقفل كاملة بانتهاء مدته', (tester) async {
    await open(tester);
    expect(find.text('نسخة تجريبية'), findsOneWidget);
    expect(find.text(testDevice), findsOneWidget);
    expect(find.text('تسجيل الدخول'), findsNothing);

    await enterCode(tester, days: 7);
    await signIn(tester);
    expect(home, findsOneWidget);
    expect(find.text('نسخة تجريبية: الأيام الباقية 7'), findsOneWidget);
    // لا ذكر للمزامنة في النسخة التجريبية.
    expect(find.textContaining('بانتظار'), findsNothing);

    await openSection(tester, 'الإعدادات');
    await pass(tester, const Duration(days: 7));
    expect(find.text('الإعدادات'), findsWidgets);
    await pass(tester, const Duration(days: 1));
    expect(find.text('انتهت الفترة التجريبية'), findsOneWidget);
    expect(find.text('الإعدادات'), findsNothing);

    // كود جديد يمدّد التجربة ببياناتها.
    await enterCode(tester, days: 3);
    expect(home, findsOneWidget);
    expect(find.text('نسخة تجريبية: الأيام الباقية 3'), findsOneWidget);
    await closeApp(tester);
  });

  test('حذفها وتثبيتها من جديد لا يعيد مدة انتهت', () async {
    codes = await TestCodes.create();
    now = DateTime(2027, 1, 2, 10);
    await install();
    final code = await codes.issue(until: day(7));
    await license.activate(code);
    now = now.add(const Duration(days: 8));
    await File('${dir.path}/trial.json').delete();
    await install();
    expect(license.state, LicenseState.none);
    await expectLater(license.activate(code), throwsA(isA<LicenseException>()));
    expect(license.state, LicenseState.none);
  });

  testWidgets('ساعة أُرجعت للخلف توقفها حتى تُصحّح', (tester) async {
    await open(tester);
    await enterCode(tester, days: 7);
    await signIn(tester);

    final wrong = find.text('تاريخ الجوال غير صحيح');
    await pass(tester, const Duration(days: -30));
    expect(wrong, findsOneWidget);
    expect(home, findsNothing);
    await pass(tester, const Duration(days: 30));
    expect(wrong, findsNothing);
    expect(home, findsOneWidget);

    // أُرجعت الساعة وانتهت المدة فعلًا: يعرفها متى اتصل بالإنترنت.
    final real = now.add(const Duration(days: 9));
    internet = () async => real;
    await tester.runAsync(license.syncClock);
    await settle(tester, 2);
    expect(wrong, findsOneWidget);
    now = real;
    await press(tester, find.text('تحقق الآن'));
    expect(find.text('انتهت الفترة التجريبية'), findsOneWidget);
    await closeApp(tester);
  });

  testWidgets('النسخ الاحتياطي وملفات الأدوية موقوفة، وغيرها يعمل', (
    tester,
  ) async {
    await open(tester);
    await enterCode(tester, days: 7);
    await signIn(tester);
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
