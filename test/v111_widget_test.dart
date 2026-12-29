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
import 'package:pharmaflow/data/repo/purchases_service.dart';
import 'package:pharmaflow/data/repo/stock_service.dart';
import 'package:pharmaflow/data/repo/suppliers_repo.dart';
import 'package:pharmaflow/ui/screens/inventory/medicine_detail_screen.dart';
import 'package:pharmaflow/ui/screens/purchases/purchase_detail_screen.dart';
import 'package:pharmaflow/ui/screens/sales/pos_screen.dart';
import 'package:pharmaflow/ui/screens/sales/sales_history_screen.dart';

import 'fake_auth.dart';
import 'helpers.dart';

/// على شاشة جوال: تدوير المبلغ، طريقة الدفع، تعديل الكمية والتقسيم،
/// وتعديل فاتورة شراء.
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

  testWidgets('شاشات 1.11', (tester) async {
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

    late SessionContext ctx;
    late String med;
    late String invoice;
    final meds = MedicinesRepo(db);
    final purchases = PurchasesService(db);
    await tester.runAsync(() async {
      final u = await auth.signIn('a@ph.ps', 'secret1');
      ctx = SessionContext(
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
      final sup = await SuppliersRepo(db)
          .create(ctx, const SupplierInput(name: 'مورد الشمال'));
      await StockService(db).splitBox(
        ctx,
        medicineId: med,
        pieces: 20,
        piecePrice: const Money(170),
        strips: 2,
        stripPrice: const Money(1700),
      );
      invoice = await purchases.post(
        ctx,
        PurchaseDraft(
          supplierId: sup,
          invoiceDate: todayLocal(),
          lines: [
            PurchaseLineInput(
              medicineId: med,
              batchNo: 'B1',
              expiryInput: '12/2099',
              qty: 60,
              unitCost: const Money(100),
            ),
          ],
        ),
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

    Finder field(String label) => find.widgetWithText(TextFormField, label);

    // البيع: 1.70 ← زائد ← 2.00، بجوال باي.
    await push(Scaffold(body: PosScreen(cart: Cart())));
    await tester.enterText(find.byType(TextField).last, 'Nexium');
    await go(tester);
    await tap(find.widgetWithText(ListTile, 'Nexium').last);
    await tap(find.widgetWithText(ListTile, 'حبة').last);
    // لوحة المفاتيح مفتوحة: الدفع ينطوي، والنتائج ظاهرة وتُضغط.
    await tester.tap(find.byType(TextField).last);
    tester.view.viewInsets = const FakeViewPadding(bottom: 1050);
    await go(tester);
    expect(find.text('إتمام البيع'), findsNothing);
    await tester.enterText(find.byType(TextField).last, 'nex');
    await go(tester);
    expect(find.text('السلة (1): 1.70 ₪'), findsOneWidget);
    expect(
      find.widgetWithText(ListTile, 'Nexium').hitTestable(),
      findsOneWidget,
    );
    await shot('0_typing');
    await tap(find.text('السلة والدفع'));
    expect(tester.testTextInput.isVisible, isFalse);
    tester.view.resetViewInsets();
    await go(tester);
    expect(find.text('إتمام البيع'), findsOneWidget);
    await tap(find.byTooltip('زيادة لعدد صحيح'));
    expect(find.text('2.00 ₪'), findsOneWidget);
    expect(find.textContaining('زيادة: 0.30'), findsOneWidget);
    await shot('1_pos');
    await tap(find.text('Jawwal Pay'));
    await tap(find.text('تخطي'));
    await tap(find.text('إتمام البيع'));
    await tap(find.textContaining('وصلني الإشعار'));
    expect(await stock(), 59);
    await tester.pump(const Duration(seconds: 8));
    nav.pop();
    await go(tester);

    await push(const SalesHistoryScreen());
    await tap(find.widgetWithText(ChoiceChip, 'Jawwal Pay'));
    expect(find.text('2.00 ₪'), findsWidgets);
    await shot('2_sales');
    await tap(find.widgetWithText(ChoiceChip, 'نقدًا'));
    expect(find.text('لا توجد فواتير'), findsOneWidget);
    nav.pop();
    await go(tester);

    // المخزون: 2 علبة + 1 شريط + 9 حبة ← شريط صفر.
    await tester.pump(const Duration(seconds: 8));
    await go(tester);
    await push(MedicineDetailScreen(medicineId: med));
    await shot('3_detail');
    await tap(find.widgetWithText(FilledButton, 'تعديل الصنف والكمية'));
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('qty-حبة')),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('= 59 حبة'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('qty-شريط')), '0');
    await tester.enterText(find.byKey(const ValueKey('qty-حبة')), '5');
    await go(tester);
    expect(find.text('= 45 حبة'), findsOneWidget);
    await shot('4_qty');
    await tap(find.widgetWithText(FilledButton, 'حفظ'));
    expect(await stock(), 45);
    await tester.pump(const Duration(seconds: 6));

    // بطاقة الصنف: نفس خانات العلبة، وتغيير الحبات يحوّل المخزون.
    await tap(find.byTooltip('تعديل'));
    expect(find.widgetWithText(TextFormField, '34.00'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, '20.00'), findsOneWidget);
    await tester.enterText(field('كم حبة بالشريط؟'), '12');
    await go(tester);
    await shot('5_form');
    await tap(find.text('حفظ'));
    expect(find.textContaining('يصير'), findsOneWidget);
    await shot('6_convert');
    await tap(find.widgetWithText(FilledButton, 'حفظ').last);
    // 45 حبة = 3 علب مفتوحة أو كاملة، كل علبة زادت 4.
    expect(await stock(), 57);
    await tester.pump(const Duration(seconds: 6));
    nav.pop();
    await go(tester);

    // الفاتورة سُجلت قبل التقسيم الأخير: الصنف مقفول.
    await push(PurchaseDetailScreen(invoiceId: invoice));
    await shot('7_purchase');
    await tap(find.text('تعديل الفاتورة'));
    expect(find.textContaining('احذفه وأضفه من جديد'), findsOneWidget);
    nav.pop();
    nav.pop();
    await go(tester);

    // فاتورة جديدة بالعلبة تُعدل كميتها وسعرها.
    late String second;
    await tester.runAsync(() async {
      final p = await purchases.watchOne(invoice).first;
      second = await purchases.post(
        ctx,
        PurchaseDraft(
          supplierId: p.invoice.supplierId,
          invoiceDate: todayLocal(),
          lines: [
            for (final (q, c) in [(8, 83), (40, 84)])
              PurchaseLineInput(
                medicineId: med,
                batchNo: 'B2',
                expiryInput: '12/2099',
                qty: q,
                unitCost: Money(c),
              ),
          ],
        ),
      );
    });
    await push(PurchaseDetailScreen(invoiceId: second));
    await tap(find.text('تعديل الفاتورة'));
    expect(find.text('الأصناف (1)'), findsOneWidget);
    await shot('8_edit');
    await tap(find.widgetWithText(ListTile, 'Nexium'));
    // 40.24 لعلبتين كما أُدخلت.
    expect(find.widgetWithText(TextFormField, '20.12'), findsOneWidget);
    await tester.enterText(field('الكمية *'), '3');
    await shot('9_line');
    await tap(find.widgetWithText(FilledButton, 'حفظ'));
    await tester.drag(find.byType(ListView).last, const Offset(0, -1500));
    await go(tester);
    await tap(find.byType(FilledButton).last);
    await tap(find.widgetWithText(FilledButton, 'حفظ').last);
    expect(find.text('60.36 ₪'), findsWidgets);
    expect(await stock(), 57 + 72);
    await shot('10_edited');

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });
}
