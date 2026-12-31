import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pharmaflow/app.dart';
import 'package:pharmaflow/app_services.dart';
import 'package:pharmaflow/auth/auth_service.dart';
import 'package:pharmaflow/core/dates.dart';
import 'package:pharmaflow/core/ids.dart';
import 'package:pharmaflow/core/money.dart';
import 'package:pharmaflow/core/session.dart';
import 'package:pharmaflow/data/db/database.dart';
import 'package:pharmaflow/data/repo/cart.dart';
import 'package:pharmaflow/data/repo/medicines_repo.dart';
import 'package:pharmaflow/data/repo/sales_service.dart';
import 'package:pharmaflow/data/repo/stock_service.dart';
import 'package:pharmaflow/data/reports/report.dart';
import 'package:pharmaflow/data/reports/reports_service.dart';
import 'package:pharmaflow/ui/screens/inventory/inventory_screen.dart';
import 'package:pharmaflow/ui/screens/inventory/medicine_detail_screen.dart';
import 'package:pharmaflow/ui/screens/reports/report_view_screen.dart';
import 'package:pharmaflow/ui/screens/sales/pos_screen.dart';

import 'fake_auth.dart';
import 'helpers.dart';

/// على شاشة جوال: إعادة التقسيم من صفحة الصنف، وتقرير المبيعات، وما يراه
/// الكاشير من الأسعار.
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
  }

  testWidgets('إعادة التقسيم وتقرير الدفع وأسعار الكاشير', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.755;
    addTearDown(tester.view.reset);
    final shots = Platform.environment['SHOTS'];
    Future<void> shot(String name) async {
      if (shots == null) return;
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('$shots/$name.png'),
      );
    }

    late SessionContext ctx;
    late String id;
    await tester.runAsync(() async {
      final u = await auth.signIn('a@ph.ps', 'secret1');
      ctx = SessionContext(
        userId: u.id,
        deviceId: await db.deviceId(),
        role: u.role,
      );
      final stock = StockService(db);
      id = await MedicinesRepo(db).create(
        ctx,
        const MedicineInput(
          tradeName: 'Nexium',
          unit: 'علبة',
          purchasePrice: Money(4000),
          salePrice: Money(5000),
        ),
      );
      await stock.addOpeningStock(
        ctx,
        medicineId: id,
        batchNo: 'B1',
        expiryInput: '12/2099',
        qty: 5,
        unitCost: const Money(4000),
      );
      await stock.splitBox(
        ctx,
        medicineId: id,
        pieces: 20,
        piecePrice: const Money(250),
        strips: 2,
        stripPrice: const Money(2500),
      );
      for (final (method, qty) in [
        ('cash', 4),
        ('jawwal_pay', 6),
        ('palpay', 3),
        ('bank_transfer', 7),
      ]) {
        await SalesService(db).post(
          ctx,
          SaleRequest(
            id: newId(),
            method: method,
            electronicConfirmed: true,
            lines: [
              SaleLineRequest(
                medicineId: id,
                qty: qty,
                unitPrice: const Money(250),
                saleUnit: 'حبة',
              ),
            ],
          ),
        );
      }
    });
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

    await push(
      ReportViewScreen(
        kind: ReportKind.sales,
        period: ReportPeriod.day(todayLocal()),
      ),
    );
    expect(find.text('مجموع كل طريقة دفع'), findsOneWidget);
    expect(find.text('Jawwal Pay'), findsWidgets);
    expect(tester.takeException(), isNull);
    await shot('v18_report');
    nav.pop();
    await go(tester);

    await push(MedicineDetailScreen(medicineId: id));
    await shot('v18_detail');
    await tester.tap(find.byTooltip('تعديل'));
    await go(tester);
    Finder field(String label) => find.widgetWithText(TextFormField, label);
    expect(field('10'), findsOneWidget); // حبات الشريط الحالية
    await tester.enterText(field('كم شريط بالعلبة؟'), '3');
    await go(tester);
    await tester.scrollUntilVisible(
      find.widgetWithText(FilledButton, 'حفظ'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await go(tester);
    // 80 حبة = 4 علب كاملة، وكل علبة زادت 10.
    expect(find.text('= 120 حبة'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await shot('v18_resplit');
    await tester.tap(find.widgetWithText(FilledButton, 'حفظ'));
    await go(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'حفظ').last);
    await go(tester);
    expect(find.text('4 علبة'), findsNWidgets(2)); // المجموع والتشغيلة
    await tester.pump(const Duration(seconds: 5));
    nav.pop();
    await go(tester);

    // كاشير بصلاحيات 1.8 الافتراضية: السعران، دون زر التقسيم.
    auth.current.value = auth.current.value!.copyWith(role: 'cashier');
    await go(tester);
    await push(const Scaffold(body: InventoryScreen()));
    expect(find.textContaining('شراء 1.33'), findsOneWidget);
    await shot('v18_inventory_cashier');
    nav.pop();
    await go(tester);
    await push(MedicineDetailScreen(medicineId: id));
    expect(find.text('سعر الشراء (علبة)'), findsOneWidget);
    expect(find.text('تعديل الصنف والكمية'), findsNothing);
    nav.pop();
    await go(tester);
    await push(Scaffold(body: PosScreen(cart: Cart())));
    await tester.enterText(find.byType(TextField).last, 'Nexium');
    await go(tester);
    await tester.tap(find.widgetWithText(ListTile, 'Nexium').last);
    await go(tester);
    expect(find.textContaining('سعر الشراء'), findsNWidgets(3));
    expect(find.textContaining('أقرب صلاحية: 2099-12-31'), findsOneWidget);
    expect(find.textContaining('الربح'), findsNothing);
    await shot('v19_pick_cashier');
    await tester.tap(find.widgetWithText(ListTile, 'حبة').last);
    await go(tester);
    // الضغط على سطر السلة يعرض نفس التفاصيل، ومن لا يرى الشراء لا يراه هنا.
    auth.current.value = auth.current.value!.copyWith(
      permissions: const Value('sell'),
    );
    await go(tester);
    await tester.tap(find.widgetWithText(ListTile, 'Nexium').last);
    await go(tester);
    expect(find.textContaining('أقرب صلاحية'), findsOneWidget);
    expect(find.textContaining('سعر الشراء'), findsNothing);
    expect(tester.takeException(), isNull);
    await shot('v19_details');

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });
}
