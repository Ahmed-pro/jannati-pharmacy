import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pharmaflow/app.dart';
import 'package:pharmaflow/app_services.dart';
import 'package:pharmaflow/auth/auth_service.dart';
import 'package:pharmaflow/core/dates.dart';
import 'package:pharmaflow/core/format.dart';
import 'package:pharmaflow/core/money.dart';
import 'package:pharmaflow/core/session.dart';
import 'package:pharmaflow/data/db/database.dart';
import 'package:pharmaflow/data/repo/cart.dart';
import 'package:pharmaflow/data/repo/medicines_repo.dart';
import 'package:pharmaflow/data/repo/stock_service.dart';
import 'package:pharmaflow/ui/screens/sales/invoice_detail_screen.dart';
import 'package:pharmaflow/ui/screens/sales/pos_screen.dart';
import 'package:pharmaflow/ui/screens/sales/sales_history_screen.dart';

import 'fake_auth.dart';
import 'helpers.dart';
import 'widget_helpers.dart';

/// على شاشة جوال: تعديل فاتورة بيع، وتسجيل فاتورة ليوم سابق.
void main() {
  late AppDatabase db;
  late AuthService auth;

  setUp(() {
    db = memoryDb();
    auth = AuthService(db, FakeAuthGateway()..addAccount('a@ph.ps', 'secret1'));
  });
  tearDown(() => db.close());

  setUpAll(loadAppFonts);

  Future<void> go(WidgetTester tester) => settle(tester);

  testWidgets('شاشات 1.12', (tester) async {
    phoneView(tester);
    final shots = Platform.environment['SHOTS'];
    Future<void> shot(String name) async {
      expect(tester.takeException(), isNull, reason: name);
      if (shots == null) return;
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('$shots/$name.png'),
      );
    }

    late String med;
    final meds = MedicinesRepo(db);
    await tester.runAsync(() async {
      final u = await auth.signIn('a@ph.ps', 'secret1');
      final ctx = SessionContext(
        userId: u.id,
        deviceId: await db.deviceId(),
        role: u.role,
      );
      med = await meds.create(
        ctx,
        const MedicineInput(
          tradeName: 'Nexium',
          unit: 'علبة',
          purchasePrice: Money(2000),
          salePrice: Money(3400),
        ),
      );
      await StockService(db).addOpeningStock(
        ctx,
        medicineId: med,
        batchNo: 'B1',
        expiryInput: '12/2099',
        qty: 3,
        unitCost: const Money(2000),
      );
    });
    Future<int> stock() async =>
        (await tester.runAsync(() => meds.stockOf(med)))!.totalQty;

    await tester.pumpWidget(
      PharmaApp(
        services: AppServices(db: db, auth: auth, syncRunner: null),
      ),
    );
    await go(tester);
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    Future<void> push(Widget w) async {
      nav.push(MaterialPageRoute<void>(builder: (_) => w));
      await go(tester);
    }

    Future<void> tap(Finder f) async {
      await tester.ensureVisible(f);
      await tester.tap(f);
      await go(tester);
    }

    Future<void> addNexium() async {
      await tester.enterText(find.byType(TextField).last, 'Nexium');
      await go(tester);
      await tap(find.widgetWithText(ListTile, 'Nexium').last);
      await tap(find.text('علبة').last);
    }

    Finder more() => find.byTooltip('أكثر');
    final yesterday = fullDayText(addDays(todayLocal(), -1));

    // فاتورة بتاريخ أمس من شاشة الفواتير.
    await push(const SalesHistoryScreen());
    expect(find.text('فاتورة بهذا التاريخ'), findsNothing);
    await tap(find.byTooltip('اليوم السابق'));
    await shot('1_history');
    await tap(find.text('فاتورة بهذا التاريخ'));
    await addNexium();
    await tap(more());
    await tap(more());
    expect(find.text('تاريخ البيع: $yesterday'), findsOneWidget);
    await shot('2_old');
    await tap(find.text('إتمام البيع'));
    expect(await stock(), 0);
    expect(find.text('102 ₪'), findsWidgets);

    // تعديلها: كل الكمية مباعة، فيُحذف الصنف ويُضاف من جديد.
    await tester.pump(const Duration(seconds: 6));
    await tap(find.widgetWithText(ListTile, 'Nexium'));
    await shot('3_detail');
    await tap(find.text('تعديل الفاتورة'));
    await tap(find.byTooltip('أقل'));
    await tap(find.byTooltip('أقل'));
    await tap(find.byTooltip('حذف'));
    expect(find.text('السلة فارغة'), findsOneWidget);
    await addNexium();
    await tap(more());
    await tap(find.byTooltip('إنقاص لعدد صحيح'));
    await tap(find.text('PalPay'));
    await shot('4_edit');
    await tap(find.text('حفظ التعديل'));
    await tap(find.textContaining('وصلني الإشعار'));
    expect(find.text('آخر تعديل'), findsOneWidget);
    expect(await stock(), 1);
    await tester.pump(const Duration(seconds: 6));
    await go(tester);
    await shot('5_edited');

    // صاحب الدفعة يُكتب بعد البيع، ويظهر فورًا، ويُمسح.
    Future<void> payer(String now, String name) async {
      await tap(find.text('تعديل الفاتورة'));
      await tap(find.text(now));
      await tester.enterText(
        find.widgetWithText(TextField, 'اسم صاحب الدفعة (اختياري)'),
        name,
      );
      await tap(find.text('تم'));
      expect(find.text(name.isEmpty ? 'غير مكتوب' : name), findsOneWidget);
      await tap(find.text('حفظ التعديل'));
      expect(find.text('آخر تعديل'), findsOneWidget);
      await tester.pump(const Duration(seconds: 6));
      await go(tester);
    }

    await payer('غير مكتوب', 'سامر');
    expect(find.text('سامر'), findsOneWidget);
    await payer('سامر', '');
    expect(find.text('سامر'), findsNothing);
    expect(await stock(), 1);
    nav.pop();
    await go(tester);
    expect(find.text('67 ₪'), findsWidgets);
    expect(find.text('102 ₪'), findsNothing);
    // النسخة القديمة تفتح الأخيرة مباشرة، وتُعدل منها.
    final first = (await tester.runAsync(
      () => db.select(db.salesInvoiceVoids).get(),
    ))!.first.invoiceId;
    await push(InvoiceDetailScreen(invoiceId: first));
    await go(tester);
    expect(find.text('67 ₪'), findsWidgets);
    expect(find.text('تعديل الفاتورة'), findsOneWidget);
    nav.pop();
    await go(tester);

    // البحث باسم الدواء من يوم آخر، ثم حذف الفاتورة.
    await tap(find.byTooltip('اليوم التالي'));
    expect(find.text('لا فواتير'), findsWidgets);
    await tester.enterText(find.byType(TextField).last, 'nexi');
    await go(tester);
    await shot('6_search');
    await tap(find.widgetWithText(ListTile, 'Nexium'));
    await tester.scrollUntilVisible(
      find.text('حذف الفاتورة نهائيًا'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await tap(find.text('حذف الفاتورة نهائيًا'));
    await shot('6_delete');
    await tap(find.widgetWithText(FilledButton, 'حذف الفاتورة'));
    expect(find.text('لا فاتورة بهذا البحث'), findsOneWidget);
    expect(await stock(), 3);
    await tester.pump(const Duration(seconds: 6));
    nav.pop();
    await go(tester);

    // شاشة البيع نفسها: اليوم افتراضيًا.
    await push(PosScreen(cart: Cart()));
    expect(find.textContaining('تاريخ البيع'), findsNothing);
    expect(find.byTooltip('بيع بتاريخ سابق'), findsOneWidget);
    await shot('7_pos');

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });
}
