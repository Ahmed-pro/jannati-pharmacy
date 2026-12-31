import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pharmaflow/app.dart';
import 'package:pharmaflow/app_services.dart';
import 'package:pharmaflow/auth/auth_service.dart';
import 'package:pharmaflow/core/session.dart';
import 'package:pharmaflow/data/db/database.dart';
import 'package:pharmaflow/data/demo/demo_data.dart';
import 'package:drift/drift.dart' show Variable;

import 'fake_auth.dart';
import 'helpers.dart';

/// شاشات المرحلة الثالثة على شاشة بحجم جوال مع بيانات تجريبية كاملة:
/// تُفتح دون أخطاء تخطيط وتعرض الأرقام الصحيحة.
void main() {
  late AppDatabase db;
  late AuthService auth;

  setUp(() {
    db = memoryDb();
    auth = AuthService(db, FakeAuthGateway()..addAccount('a@ph.ps', 'secret1'));
  });
  tearDown(() => db.close());

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
  }

  Future<void> go(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
  }

  testWidgets('الزبائن، الصندوق، المصروفات، الموظفون', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.755;
    addTearDown(tester.view.reset);

    await tester.runAsync(() async {
      final u = await auth.signIn('a@ph.ps', 'secret1');
      await loadDemoData(
        db,
        SessionContext(
          userId: u.id,
          deviceId: await db.deviceId(),
          role: u.role,
        ),
      );
    });
    await tester.pumpWidget(
      PharmaApp(
        services: AppServices(db: db, auth: auth, syncRunner: null),
      ),
    );
    await settle(tester);

    Future<void> open(String name) async {
      await tester.tap(find.byIcon(Icons.menu));
      await go(tester);
      await tester.tap(
        find.descendant(of: find.byType(Drawer), matching: find.text(name)),
      );
      await go(tester);
      expect(find.widgetWithText(AppBar, name), findsOneWidget);
    }

    // الزبائن والديون: إجمالي الدين = 2×16 + 13 − 20 + 18 = 43
    await open('الزبائن والديون');
    expect(find.text('إجمالي الديون على الزبائن'), findsOneWidget);
    expect(find.text('43.00 ₪'), findsOneWidget);
    await tester.tap(find.text('أبو محمد'));
    await go(tester);
    expect(find.text('تحصيل دفعة'), findsOneWidget);
    expect(find.text('كشف الحساب'), findsOneWidget);
    expect(find.textContaining('تحصيل (نقدًا)'), findsOneWidget);
    await tester.tap(find.text('تحصيل دفعة'));
    await go(tester);
    expect(find.text('تحصيل من أبو محمد'), findsOneWidget);
    await tester.tap(find.text('إلغاء'));
    await go(tester);
    await tester.tap(find.byType(BackButton));
    await go(tester);

    // الصندوق
    await open('الصندوق');
    expect(find.text('رصيد الصندوق النقدي'), findsOneWidget);
    expect(find.text('إجمالي المبيعات'), findsOneWidget);
    expect(
      find.text('صافي الربح (بعد المصروفات والرواتب والتالف)'),
      findsOneWidget,
    );
    await tester.tap(find.text('هذا الشهر'));
    await go(tester);

    // المصروفات
    await open('المصروفات');
    expect(find.text('إجمالي المصروفات'), findsOneWidget);
    await tester.tap(find.text('مصروف جديد'));
    await go(tester);
    expect(find.text('حفظ المصروف'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await go(tester);

    // الموظفون: سارة مستحقها 300، ومحمد بالساعة
    await open('الموظفون والرواتب');
    expect(find.text('سارة أحمد'), findsOneWidget);
    expect(find.text('300.00 ₪'), findsOneWidget);
    await tester.tap(find.text('محمد خليل'));
    await go(tester);
    expect(find.text('احتساب المستحقات'), findsOneWidget);
    await tester.tap(find.text('الحضور'));
    await go(tester);
    expect(find.text('تسجيل حضور'), findsOneWidget);
    expect(find.text('8س 0د'), findsNWidgets(3));
    await tester.tap(find.text('طريقة الأجر'));
    await go(tester);
    expect(find.textContaining('بالساعة: 25.00 ₪'), findsOneWidget);
    await tester.tap(find.text('الحساب'));
    await go(tester);
    await tester.tap(find.text('احتساب المستحقات'));
    await go(tester);
    await tester.tap(find.text('معاينة'));
    await go(tester);
    expect(find.text('معاينة الاحتساب'), findsOneWidget);
    expect(find.text('600.00 ₪'), findsNWidgets(2)); // الجزء والإجمالي
    await tester.tap(find.text('ترحيل الاحتساب'));
    await go(tester);
    final bal = await tester.runAsync(() async {
      final list = await db.select(db.employees).get();
      final m = list.firstWhere((e) => e.name == 'محمد خليل');
      final r = await db
          .customSelect(
            "SELECT SUM(amount) AS t FROM employee_ledger WHERE employee_id = ? AND type = 'earning'",
            variables: [Variable.withString(m.id)],
          )
          .getSingle();
      return r.read<int>('t');
    });
    expect(bal, 60000);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}
