import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pharmaflow/app.dart';
import 'package:pharmaflow/app_services.dart';
import 'package:pharmaflow/auth/auth_service.dart';
import 'package:pharmaflow/core/money.dart';
import 'package:pharmaflow/core/session.dart';
import 'package:pharmaflow/core/units.dart';
import 'package:pharmaflow/data/db/database.dart';
import 'package:pharmaflow/data/repo/cart.dart';
import 'package:pharmaflow/data/repo/medicines_repo.dart';
import 'package:pharmaflow/data/repo/stock_service.dart';
import 'package:pharmaflow/ui/screens/inventory/inventory_screen.dart';
import 'package:pharmaflow/ui/screens/inventory/medicine_form_screen.dart';
import 'package:pharmaflow/ui/screens/sales/pos_screen.dart';

import 'fake_auth.dart';
import 'helpers.dart';

/// على شاشة جوال: صنف جديد يُسأل عن الشرائط والحبات، والبيع ينتقل من السعر
/// القديم للجديد وينبه، والبحث بالباركود في المخزون.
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

  testWidgets('صنف جديد بالعلبة، وبيع بسعرين، وبحث بالباركود', (tester) async {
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
    await tester.runAsync(() async {
      final u = await auth.signIn('a@ph.ps', 'secret1');
      ctx = SessionContext(
        userId: u.id,
        deviceId: await db.deviceId(),
        role: u.role,
      );
    });
    await tester.pumpWidget(
      PharmaApp(
        services: AppServices(db: db, auth: auth, syncRunner: null),
      ),
    );
    await go(tester);
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    Future<void> push(Widget w) async {
      nav.push(MaterialPageRoute<void>(builder: (_) => Scaffold(body: w)));
      await go(tester);
    }

    Finder field(String label) => find.widgetWithText(TextFormField, label);

    await push(const MedicineFormScreen());
    await tester.enterText(field('الاسم التجاري *'), 'Panadol');
    await tester.enterText(field('الباركود'), '6291100000017');
    await tester.ensureVisible(field('شراء العلبة *'));
    await tester.enterText(field('شراء العلبة *'), '.90');
    await tester.enterText(field('بيع العلبة *'), '24');
    await tester.enterText(field('كم شريط بالعلبة؟'), '2');
    await tester.enterText(field('كم حبة بالشريط؟'), '12');
    await go(tester);
    expect(find.widgetWithText(TextFormField, '12.00'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, '1.00'), findsOneWidget);
    await shot('form');
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'حفظ'));
    await go(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'حفظ'));
    await go(tester);

    late Medicine m;
    var seeded = false;
    // دون runAsync: انتظار القاعدة داخله يتوقف على قراءات الشاشة المفتوحة.
    Future<void> seed() async {
      m = (await MedicinesRepo(db).findByBarcode('6291100000017')).single;
      final stock = StockService(db);
      Future<void> add(int qty, List<SaleUnit>? units) async {
        await stock.addOpeningStock(
          ctx,
          medicineId: m.id,
          batchNo: 'B',
          expiryInput: '12/2099',
          qty: qty,
          unitCost: const Money(4),
          saleUnits: units,
        );
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }

      await add(24, null);
      await add(48, const [
        SaleUnit(name: 'حبة', factor: 1, price: Money(130)),
        SaleUnit(name: 'شريط', factor: 12, price: Money(1500)),
        SaleUnit(name: 'علبة', factor: 24, price: Money(3000)),
      ]);
      seeded = true;
    }

    unawaited(seed());
    for (var i = 0; i < 10 && !seeded; i++) {
      await go(tester);
    }
    expect(m.saleUnits, const [
      SaleUnit(name: 'حبة', factor: 1, price: Money(100)),
      SaleUnit(name: 'شريط', factor: 12, price: Money(1200)),
      SaleUnit(name: 'علبة', factor: 24, price: Money(2400)),
    ]);
    expect(m.purchasePrice, 4);

    await push(const InventoryScreen());
    await tester.enterText(find.byType(TextField).last, '62911');
    await go(tester);
    expect(find.text('Panadol'), findsWidgets);
    expect(find.text('أكثر من سعر'), findsOneWidget);
    await shot('inventory');
    nav.pop();
    await go(tester);

    final cart = Cart();
    await push(PosScreen(cart: cart));
    await tester.enterText(find.byType(TextField).last, 'Panadol');
    await go(tester);
    await tester.tap(find.widgetWithText(ListTile, 'Panadol').last);
    await go(tester);
    await shot('pick');
    await tester.tap(find.widgetWithText(ListTile, 'علبة').last);
    await go(tester);
    await tester.tap(find.byIcon(Icons.add_circle_outline).last);
    await go(tester);
    expect(cart.lines.map((l) => (l.unitPrice.agorot, l.qty)), [
      (2400, 1),
      (3000, 1),
    ]);
    expect(find.textContaining('خلصت كمية'), findsOneWidget);
    await tester.tap(find.text('Jawwal Pay'));
    await go(tester);
    await shot('payer');
    await tester.tap(find.text('تخطي'));
    await go(tester);
    await tester.tap(find.text('نقدًا'));
    await go(tester);
    await shot('cart');
    // الإشعار يغطي زر الإتمام لثوانٍ.
    await tester.pump(const Duration(seconds: 5));
    await go(tester);
    await tester.tap(find.text('إتمام البيع'));
    await go(tester);
    expect(find.text('تغيّر سعر البيع'), findsOneWidget);
    await shot('notice');
    await tester.tap(find.text('فهمت'));
    await go(tester);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });
}
