import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pharmaflow/app.dart';
import 'package:pharmaflow/app_services.dart';
import 'package:pharmaflow/auth/auth_service.dart';
import 'package:pharmaflow/core/ids.dart';
import 'package:pharmaflow/core/money.dart';
import 'package:pharmaflow/core/session.dart';
import 'package:pharmaflow/data/db/database.dart';
import 'package:pharmaflow/data/repo/medicines_repo.dart';
import 'package:pharmaflow/data/repo/sales_service.dart';
import 'package:pharmaflow/data/repo/stock_service.dart';
import 'package:pharmaflow/ui/screens/inventory/health_screen.dart';
import 'package:pharmaflow/ui/screens/inventory/inventory_screen.dart';
import 'package:pharmaflow/ui/screens/inventory/medicine_detail_screen.dart';
import 'package:pharmaflow/ui/screens/inventory/medicine_form_screen.dart';

import 'fake_auth.dart';
import 'helpers.dart';

/// على شاشة جوال: فحص الأرباح، وصنف كامل بكميته من شاشة واحدة.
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

  testWidgets('شاشات 1.13', (tester) async {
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
    late SessionContext ctx;
    final meds = MedicinesRepo(db);
    await tester.runAsync(() async {
      final u = await auth.signIn('a@ph.ps', 'secret1');
      ctx = SessionContext(
        userId: u.id,
        deviceId: await db.deviceId(),
        role: u.role,
      );
      // شريط بشراء 10 صار حبة بشراء 1 في البطاقة وحدها، كما كان في 1.12.
      const strip = MedicineInput(
        tradeName: 'Augmentin',
        unit: 'شريط',
        purchasePrice: Money(1000),
        salePrice: Money(1700),
      );
      med = await meds.create(ctx, strip);
      await StockService(db).addOpeningStock(
        ctx,
        medicineId: med,
        batchNo: 'B1',
        expiryInput: '12/2099',
        qty: 5,
        unitCost: const Money(1000),
      );
      await meds.update(
        ctx,
        med,
        (await meds.get(med)).rev,
        const MedicineInput(
          tradeName: 'Augmentin',
          unit: 'حبة',
          purchasePrice: Money(100),
          salePrice: Money(170),
        ),
      );
      await SalesService(db).post(
        ctx,
        SaleRequest(
          id: newId(),
          method: 'cash',
          lines: [
            SaleLineRequest(
              medicineId: med,
              qty: 3,
              unitPrice: const Money(170),
              saleUnit: 'حبة',
            ),
          ],
        ),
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
      nav.push(MaterialPageRoute<void>(builder: (_) => w));
      await go(tester);
    }

    Future<void> tap(Finder f) async {
      await tester.ensureVisible(f);
      await tester.tap(f);
      await go(tester);
    }

    await push(const HealthScreen());
    expect(find.text('كميات تكلفتها غلط (1)'), findsOneWidget);
    expect(find.text('الربح المسجل سيزيد 27.00 ₪'), findsOneWidget);
    await shot('v113_health');
    await tap(find.text('صحّح الكل'));
    await tap(find.widgetWithText(FilledButton, 'صحّح'));
    expect(find.textContaining('كل شيء سليم'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
    nav.pop();
    await go(tester);

    Finder field(String label) => find.widgetWithText(TextFormField, label);

    // صنف جديد بكل شيء من شاشة واحدة.
    await push(const MedicineFormScreen());
    await tester.enterText(field('الاسم التجاري *'), 'Crestor');
    await tester.enterText(field('شراء العلبة *'), '28');
    await tester.enterText(field('بيع العلبة *'), '56');
    await tester.enterText(field('كم شريط بالعلبة؟'), '2');
    await tester.enterText(field('كم حبة بالشريط؟'), '14');
    await go(tester);
    await tap(find.text('إضافة كمية'));
    // ناقص الصلاحية: لا يُحفظ.
    await tester.enterText(find.byKey(const ValueKey('qty-علبة')), '3');
    await tester.enterText(find.byKey(const ValueKey('qty-حبة')), '5');
    await tap(find.widgetWithText(FilledButton, 'حفظ'));
    expect(find.text('مثال: 03/2027'), findsOneWidget);
    await tester.enterText(field('الصلاحية'), '03/2099');
    await go(tester);
    await shot('v113_new');
    await tap(find.widgetWithText(FilledButton, 'حفظ'));
    final made = (await tester.runAsync(() => meds.searchStock('Crestor')))!
        .single;
    expect(made.totalQty, 89);
    expect(made.medicine.purchasePrice, 100);
    await tester.pump(const Duration(seconds: 6));

    // شريط ← حبات: يُختار الشريط فتظهر حبات الشريط، والكمية تتحول قدامه.
    late Medicine card;
    await tester.runAsync(() async => card = await meds.get(med));
    await push(MedicineFormScreen(existing: card));
    await tap(
      find.ancestor(
        of: find.textContaining('نوع الوحدة'),
        matching: find.byType(DropdownButtonFormField<String?>),
      ),
    );
    await tester.drag(find.text('حبة').last, const Offset(0, 150));
    await go(tester);
    await tester.tap(find.text('شريط').last);
    await go(tester);
    await tester.enterText(field('شراء الشريط *'), '10');
    await tester.enterText(field('بيع الشريط *'), '17');
    await tester.enterText(field('كم حبة بالشريط؟'), '10');
    await go(tester);
    expect(find.text('= 2 حبة'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('qty-شريط')), '4');
    await tester.enterText(find.byKey(const ValueKey('qty-حبة')), '7');
    await go(tester);
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'حفظ'));
    await go(tester);
    await shot('v113_strip');
    await tap(find.widgetWithText(FilledButton, 'حفظ'));
    final st = (await tester.runAsync(() => meds.stockOf(med)))!;
    expect(st.totalQty, 47);
    expect(st.medicine.unit, 'حبة');
    expect(st.medicine.purchasePrice, 100);
    await tester.pump(const Duration(seconds: 6));

    // حذف الصنف.
    await push(MedicineDetailScreen(medicineId: med));
    await tap(find.byType(PopupMenuButton<String>));
    await tap(find.text('حذف الصنف نهائيًا'));
    await shot('v113_delete');
    await tap(find.widgetWithText(FilledButton, 'حذف'));
    expect(await tester.runAsync(() => meds.searchStock('Augmentin')), isEmpty);
    await push(const Scaffold(body: InventoryScreen()));
    expect(find.text('Augmentin'), findsNothing);
    expect(find.text('Crestor'), findsOneWidget);
    await shot('v113_inventory');

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });
}
