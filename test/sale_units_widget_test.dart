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
import 'package:pharmaflow/ui/screens/inventory/medicine_form_screen.dart';
import 'package:pharmaflow/ui/screens/purchases/purchase_form_screen.dart';
import 'package:pharmaflow/ui/screens/sales/pos_screen.dart';

import 'fake_auth.dart';
import 'helpers.dart';
import 'widget_helpers.dart';

/// على شاشة جوال: البيع يسأل عن الوحدة، ونموذج الصنف وفاتورة الشراء
/// يعرضان الوحدات دون أخطاء تخطيط.
void main() {
  late AppDatabase db;
  late AuthService auth;

  setUp(() {
    db = memoryDb();
    auth = AuthService(db, FakeAuthGateway()..addAccount('a@ph.ps', 'secret1'));
  });
  tearDown(() => db.close());

  // الخط الحقيقي: خط الاختبار الافتراضي أعرض من العربي فيعطي تجاوزًا وهميًا.
  setUpAll(loadAppFonts);

  Future<void> go(WidgetTester tester) => settle(tester);

  testWidgets('بيع حبة وعلبة من نفس الصنف', (tester) async {
    phoneView(tester);

    late Medicine med;
    await tester.runAsync(() async {
      final u = await auth.signIn('a@ph.ps', 'secret1');
      final ctx = SessionContext(
        userId: u.id,
        deviceId: await db.deviceId(),
        role: u.role,
      );
      final repo = MedicinesRepo(db);
      final id = await repo.create(
        ctx,
        MedicineInput(
          tradeName: 'Crestor',
          unit: 'حبة',
          packs: [SaleUnit(name: 'علبة', factor: 28, price: Money(5000))],
          purchasePrice: Money(168),
          salePrice: Money(200),
        ),
      );
      await StockService(db).addOpeningStock(
        ctx,
        medicineId: id,
        batchNo: 'A',
        expiryInput: '12/2099',
        qty: 30,
        unitCost: Money(168),
      );
      med = await repo.get(id);
      final boxed = await repo.create(
        ctx,
        MedicineInput(
          tradeName: 'Boxed',
          unit: 'علبة',
          purchasePrice: Money(2000),
          salePrice: Money(3000),
        ),
      );
      await StockService(db).addOpeningStock(
        ctx,
        medicineId: boxed,
        batchNo: 'A',
        expiryInput: '12/2099',
        qty: 2,
        unitCost: Money(2000),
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

    await push(PosScreen(cart: Cart()));
    for (final unit in ['علبة', 'حبة']) {
      await tester.enterText(find.byType(TextField).last, 'Crestor');
      await go(tester);
      expect(find.textContaining('المتوفر 1 علبة + 2 حبة'), findsOneWidget);
      await tester.tap(find.widgetWithText(ListTile, 'Crestor').last);
      await go(tester);
      await tester.tap(find.text(unit).last);
      await go(tester);
    }
    for (final (qty, total) in [('1 علبة', '50 ₪'), ('1 حبة', '2 ₪')]) {
      expect(find.text(qty), findsOneWidget);
      expect(find.text(total), findsOneWidget);
    }
    expect(find.text('52 ₪'), findsOneWidget);
    // دواء بالعلبة فقط: يظهر خيار حبة/شريط ويُقسم من صفحة البيع نفسها.
    await tester.enterText(find.byType(TextField).last, 'Boxed');
    await go(tester);
    await tester.tap(find.widgetWithText(ListTile, 'Boxed').last);
    await go(tester);
    await tester.tap(find.text('حبة أو شريط'));
    await go(tester);
    await tester.enterText(
      find.widgetWithText(TextField, 'كم شريط بالعلبة؟'),
      '2',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'كم حبة بالشريط؟'),
      '10',
    );
    await go(tester);
    expect(find.text('= 40 حبة'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'حفظ التعديل'));
    await go(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'حفظ').last);
    await go(tester);
    await tester.tap(find.text('حبة').last);
    await go(tester);
    expect(find.text('1.50 ₪'), findsOneWidget);
    expect(find.text('1 حبة'), findsNWidgets(2));
    nav.pop();
    await go(tester);

    await push(MedicineFormScreen(existing: med));
    // صنف مقسّم يُعدل بخانات العلبة نفسها.
    expect(find.text('بيع العلبة *'), findsOneWidget);
    expect(
      find.descendant(
        of: find.widgetWithText(TextFormField, 'كم حبة بالشريط؟'),
        matching: find.text('28'),
      ),
      findsOneWidget,
    );
    nav.pop();
    await go(tester);

    await push(const PurchaseFormScreen());
    await tester.tap(find.text('إضافة دواء'));
    await go(tester);
    await tester.tap(find.widgetWithText(ListTile, 'Crestor').last);
    await go(tester);
    expect(find.text('علبة (28 حبة)'), findsOneWidget);
    Finder field(String label) => find.widgetWithText(TextFormField, label);
    await tester.enterText(field('رقم التشغيلة (اختياري)'), 'N1');
    await tester.enterText(field('الصلاحية *'), '12/2099');
    await tester.enterText(field('الكمية (علبة) *'), '2');
    await tester.enterText(field('سعر الشراء (علبة) *'), '47');
    await go(tester);
    await tester.tap(find.text('إضافة للفاتورة 94 ₪'));
    await go(tester);
    expect(find.textContaining('2 علبة، المجموع 94 ₪'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}
