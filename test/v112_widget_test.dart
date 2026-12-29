import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pharmaflow/app.dart';
import 'package:pharmaflow/app_services.dart';
import 'package:pharmaflow/auth/auth_service.dart';
import 'package:pharmaflow/core/dates.dart';
import 'package:pharmaflow/core/money.dart';
import 'package:pharmaflow/core/session.dart';
import 'package:pharmaflow/data/db/database.dart';
import 'package:pharmaflow/data/repo/cart.dart';
import 'package:pharmaflow/data/repo/medicines_repo.dart';
import 'package:pharmaflow/data/repo/stock_service.dart';
import 'package:pharmaflow/ui/screens/sales/invoice_detail_screen.dart';
import 'package:pharmaflow/ui/screens/sales/pos_screen.dart';
import 'package:pharmaflow/ui/screens/sales/sales_history_screen.dart';

import 'package:pharmaflow/ui/widgets/method_picker.dart';

import 'fake_auth.dart';
import 'helpers.dart';

/// على شاشة جوال: تعديل فاتورة بيع، وتسجيل فاتورة ليوم سابق.
void main() {
  late AppDatabase db;
  late AuthService auth;

  setUp(() {
    db = memoryDb();
    auth = AuthService(db, FakeAuthGateway()..addAccount('a@ph.ps', 'secret1'));
  });
  tearDown(() => db.close());

  setUpAll(() async {
    final loader = FontLoader('Tajawal');
    for (final w in ['Regular', 'Medium', 'Bold']) {
      loader.addFont(rootBundle.load('assets/fonts/Tajawal-$w.ttf'));
    }
    await loader.load();
    final icons = FontLoader('MaterialIcons')
      ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await icons.load();
  });

  Future<void> go(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('شاشات 1.12', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.755;
    addTearDown(tester.view.reset);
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
      await tap(find.widgetWithText(ListTile, 'علبة').last);
    }

    final now = DateTime.now();
    final yesterday = formatDate(DateTime(now.year, now.month, now.day - 1));

    // فاتورة بتاريخ أمس من شاشة الفواتير.
    await push(const SalesHistoryScreen());
    expect(find.text('فاتورة بهذا التاريخ'), findsNothing);
    await tap(find.byTooltip('اليوم السابق'));
    await shot('1_history');
    await tap(find.text('فاتورة بهذا التاريخ'));
    await addNexium();
    await tap(find.byIcon(Icons.add_circle_outline));
    await tap(find.byIcon(Icons.add_circle_outline));
    expect(find.text('تاريخ البيع: $yesterday'), findsOneWidget);
    await shot('2_old');
    await tap(find.text('إتمام البيع'));
    expect(await stock(), 0);
    expect(find.text('102.00 ₪'), findsWidgets);

    // تعديلها: كل الكمية مباعة، فيُحذف الصنف ويُضاف من جديد.
    await tester.pump(const Duration(seconds: 6));
    await tap(find.byType(MethodBadge).last);
    await shot('3_detail');
    await tap(find.text('تعديل الفاتورة'));
    for (var i = 0; i < 3; i++) {
      await tap(find.byIcon(Icons.remove_circle_outline));
    }
    expect(find.textContaining('السلة فارغة'), findsOneWidget);
    await addNexium();
    await tap(find.byIcon(Icons.add_circle_outline));
    await tap(find.byTooltip('إنقاص لعدد صحيح'));
    await tap(find.text('PalPay'));
    await tap(find.text('تخطي'));
    await shot('4_edit');
    await tap(find.text('حفظ التعديل'));
    await tap(find.textContaining('وصلني الإشعار'));
    expect(find.text('آخر تعديل'), findsOneWidget);
    expect(await stock(), 1);
    await tester.pump(const Duration(seconds: 6));
    await go(tester);
    await shot('5_edited');
    nav.pop();
    await go(tester);
    expect(find.text('67.00 ₪'), findsWidgets);
    expect(find.text('102.00 ₪'), findsNothing);
    // النسخة القديمة تفتح الأخيرة مباشرة، وتُعدل منها.
    final first = (await tester.runAsync(
      () => db.select(db.salesInvoiceVoids).getSingle(),
    ))!.invoiceId;
    await push(InvoiceDetailScreen(invoiceId: first));
    await go(tester);
    expect(find.text('67.00 ₪'), findsWidgets);
    expect(find.text('تعديل الفاتورة'), findsOneWidget);
    nav.pop();
    await go(tester);

    // البحث باسم الدواء من يوم آخر، ثم حذف الفاتورة.
    await tap(find.byTooltip('اليوم التالي'));
    expect(find.text('لا توجد فواتير'), findsOneWidget);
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
    await tap(find.widgetWithText(FilledButton, 'حذف'));
    expect(find.text('لا توجد فواتير'), findsOneWidget);
    expect(await stock(), 3);
    await tester.pump(const Duration(seconds: 6));
    nav.pop();
    await go(tester);

    // شاشة البيع نفسها: اليوم افتراضيًا.
    await push(Scaffold(body: PosScreen(cart: Cart())));
    expect(find.text('اليوم'), findsOneWidget);
    await shot('7_pos');

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });
}
