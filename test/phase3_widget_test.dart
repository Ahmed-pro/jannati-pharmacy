import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pharmaflow/app.dart';
import 'package:pharmaflow/app_services.dart';
import 'package:pharmaflow/auth/auth_service.dart';
import 'package:pharmaflow/core/money.dart';
import 'package:pharmaflow/core/session.dart';
import 'package:pharmaflow/data/db/database.dart';
import 'package:pharmaflow/data/demo/demo_data.dart';
import 'package:pharmaflow/data/repo/cashbox_service.dart';
import 'package:pharmaflow/data/repo/employees_service.dart';

import 'fake_auth.dart';
import 'helpers.dart';
import 'widget_helpers.dart';

/// الزبائن والصندوق والمصروفات والموظفون على شاشة جوال ببيانات تجريبية:
/// تُفتح دون أخطاء تخطيط وتعرض الأرقام الصحيحة.
void main() {
  setUpAll(loadAppFonts);
  late AppDatabase db;
  late AuthService auth;

  setUp(() {
    db = memoryDb();
    auth = AuthService(db, FakeAuthGateway()..addAccount('a@ph.ps', 'secret1'));
  });
  tearDown(() => db.close());

  Future<void> start(WidgetTester tester) async {
    phoneView(tester);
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
  }

  testWidgets('الزبائن، الصندوق، المصروفات', (tester) async {
    await start(tester);

    // الزبائن: إجمالي الدين = 2×16 + 13 − 20 + 18 = 43
    await openSection(tester, 'الزبائن');
    expect(find.text('ديون على زبونين'), findsOneWidget);
    expect(find.text('43 ₪'), findsOneWidget);
    await tester.tap(find.text('أبو محمد'));
    await settle(tester);
    expect(find.text('كشف الحساب'), findsOneWidget);
    expect(find.text('دفعة نقدًا'), findsOneWidget);
    await tester.tap(find.text('تسجيل دفعة'));
    await settle(tester);
    expect(find.text('دفعة من أبو محمد'), findsOneWidget);
    // الدين 25: لا تُقبل دفعة أكبر منه.
    await tester.enterText(find.byType(TextField).first, '30');
    await settle(tester, 2);
    await tester.tap(find.text('تسجيل دفعة 30 ₪'));
    await settle(tester);
    expect(find.text('دفعة من أبو محمد'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, '5');
    await settle(tester, 2);
    await tester.tap(find.text('تسجيل دفعة 5 ₪'));
    await settle(tester);
    expect(find.text('دفعة من أبو محمد'), findsNothing);
    expect(find.text('20 ₪'), findsWidgets);

    await openSection(tester, 'الصندوق');
    expect(find.text('نقد في الصندوق'), findsOneWidget);
    expect(find.text('إجمالي المبيعات'), findsOneWidget);
    await tester.tap(find.text('هذا الشهر'));
    await settle(tester);
    await tester.scrollUntilVisible(
      find.text('بعد المصروفات والرواتب والتالف'),
      200,
      scrollable: find.byType(Scrollable).first,
    );

    await openSection(tester, 'المصروفات');
    expect(find.text('كل المصروفات'), findsOneWidget);
    await tester.tap(find.text('مصروف جديد').last);
    await settle(tester);
    expect(find.text('التصنيف'), findsOneWidget);

    // مبلغ مكتوب لا يضيع بضغطة رجوع.
    await tester.enterText(find.byType(TextField).first, '50');
    await tester.pump();
    expect(find.text('تسجيل مصروف 50 ₪'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await settle(tester);
    await tester.tap(find.text('متابعة'));
    await settle(tester);
    expect(find.text('تسجيل مصروف 50 ₪'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await settle(tester);
    await tester.tap(find.text('خروج بدون حفظ'));
    await settle(tester);
    expect(find.text('كل المصروفات'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await closeApp(tester);
  });

  testWidgets('الموظف: إضافة دوام من التقويم، صرف الراتب، ثم حذف الصرف', (
    tester,
  ) async {
    await start(tester);
    final employees = EmployeesService(db);
    Future<(Money due, Money balance, Money cash)> numbers() async {
      late (Money, Money, Money) r;
      await tester.runAsync(() async {
        final m = (await employees.watchAll().first).firstWhere(
          (e) => e.employee.name == 'محمد خليل',
        );
        final a = await employees.watchAccount(m.employee.id).first;
        r = (
          m.due,
          a.balance,
          await CashboxService(db).watchCashBalance().first,
        );
      });
      return r;
    }

    await openSection(tester, 'الموظفون');
    expect(find.text('سارة أحمد'), findsOneWidget);
    expect(find.text('300 ₪'), findsOneWidget);
    expect(find.text('600 ₪'), findsOneWidget); // 3 أيام × 8 ساعات × 25
    await tester.tap(find.text('محمد خليل'));
    await settle(tester);

    // يوم فارغ قبل خمسة أيام: يُحدد من التقويم ويُضاف دوامه.
    await tester.tap(find.text('الدوام').last);
    await settle(tester);
    final now = DateTime.now();
    final day = DateTime(now.year, now.month, now.day - 5);
    if (day.month != now.month) {
      await tester.tap(find.byTooltip('الشهر السابق'));
      await settle(tester);
    }
    await press(tester, find.text('${day.day}'));
    expect(find.text('المحدد: يوم واحد'), findsOneWidget);
    await tester.tap(find.textContaining('إضافة دوام'));
    await settle(tester);
    expect((await numbers()).$1, Money.parse('800'));
    expect(find.text('800 ₪'), findsWidgets);

    // صرف الراتب بخطوة واحدة: يُسجل الراتب ويخرج من الصندوق.
    final cash = (await numbers()).$3;
    await tester.tap(find.text('الراتب').last);
    await settle(tester);
    await tester.tap(find.text('صرف الراتب'));
    await settle(tester);
    await tester.tap(find.text('صرف 800 ₪'));
    await settle(tester, 20);
    var n = await numbers();
    expect(n.$1, const Money.zero());
    expect(n.$3, cash - Money.parse('800'));

    // صُرف بالخطأ: حذف الحركة يرجع المبلغ للصندوق ولحسابه.
    await tester.pump(const Duration(seconds: 5));
    await press(tester, find.text('صرف راتب').first);
    expect(find.text('دُفعت من'), findsOneWidget);
    await tester.tap(find.text('حذف'));
    await settle(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'حذف'));
    await settle(tester, 20);
    n = await numbers();
    expect(n.$1, Money.parse('800'));
    expect(n.$3, cash);
    expect(tester.takeException(), isNull);
    await closeApp(tester);
  });
}
