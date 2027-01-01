import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pharmaflow/app_services.dart';
import 'package:pharmaflow/auth/auth_service.dart';
import 'package:pharmaflow/core/dosing.dart';
import 'package:pharmaflow/core/medical.dart';
import 'package:pharmaflow/core/money.dart';
import 'package:pharmaflow/core/session.dart';
import 'package:pharmaflow/data/db/database.dart';
import 'package:pharmaflow/data/repo/cart.dart';
import 'package:pharmaflow/data/repo/medical_repo.dart';
import 'package:pharmaflow/data/repo/medicines_repo.dart';
import 'package:pharmaflow/data/repo/stock_service.dart';
import 'package:pharmaflow/ui/screens/inventory/inventory_screen.dart';
import 'package:pharmaflow/ui/screens/inventory/medicine_form_screen.dart';
import 'package:pharmaflow/ui/screens/medical/child_dose_screen.dart';
import 'package:pharmaflow/ui/screens/medical/medical_screen.dart';
import 'package:pharmaflow/ui/screens/medical/medicine_info_screen.dart';
import 'package:pharmaflow/ui/screens/medical/medicine_sheet_screen.dart';
import 'package:pharmaflow/ui/screens/sales/pos_screen.dart';
import 'package:pharmaflow/ui/theme.dart';
import 'package:pharmaflow/ui/widgets/design.dart';
import 'package:pharmaflow/ui/widgets/medical_widgets.dart';

import 'fake_auth.dart';
import 'helpers.dart';
import 'widget_helpers.dart';

/// شاشات المعلومات الطبية على شاشة جوال. المواد والأرقام وهمية.
void main() {
  late AppDatabase db;
  late AuthService auth;
  late SessionContext ctx;
  late MedicalRepo repo;

  setUpAll(loadAppFonts);

  setUp(() {
    db = memoryDb();
    repo = MedicalRepo(db);
    auth = AuthService(db, FakeAuthGateway()..addAccount('a@ph.ps', 'secret1'));
  });
  tearDown(() => db.close());

  Future<void> shot(WidgetTester tester, String name) async {
    expect(tester.takeException(), isNull, reason: name);
    final shots = Platform.environment['SHOTS'];
    if (shots == null) return;
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('$shots/med-$name.png'),
    );
  }

  Future<void> phone(WidgetTester tester) async {
    phoneView(tester);
    await tester.runAsync(() async {
      final user = await auth.signIn('a@ph.ps', 'secret1');
      ctx = SessionContext(
        userId: user.id,
        deviceId: await db.deviceId(),
        role: user.role,
      );
    });
  }

  Future<void> open(WidgetTester tester, Widget home) async {
    await tester.pumpWidget(
      AppScope(
        services: AppServices(db: db, auth: auth, syncRunner: null),
        child: SessionScope(
          session: ctx,
          child: MaterialApp(
            theme: buildTheme(),
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            builder: (_, child) =>
                Directionality(textDirection: TextDirection.rtl, child: child!),
            home: home,
          ),
        ),
      ),
    );
    await settle(tester);
  }

  Future<String> medicine(
    String name,
    List<Ingredient> made, {
    DrugForm form = DrugForm.tablet,
    int qty = 20,
  }) async {
    final id = await MedicinesRepo(db).create(
      ctx,
      MedicineInput(
        tradeName: name,
        purchasePrice: const Money(600),
        salePrice: const Money(1000),
        form: form,
        ingredients: made,
      ),
    );
    if (qty > 0) {
      await StockService(db).addOpeningStock(
        ctx,
        medicineId: id,
        batchNo: 'B',
        expiryInput: '12/2099',
        qty: qty,
        unitCost: const Money(600),
      );
    }
    return id;
  }

  const source = 'نشرة تجريبية، القسم 4';
  Future<void> approveAll() async =>
      repo.approve(ctx, await repo.all(), pharmacist: 'د. تجربة');

  /// «مناسب» أو «بحذر» أو «غير مناسب» لأحدهم في صفحة الدواء.
  Finder suit(Patient p, String label) => find.descendant(
    of: find.byType(SuitPicker).at(p.index),
    matching: find.text(label),
  );

  testWidgets('بيانات الدواء: مادة جديدة وتركيزها، والاسم العلمي وحده', (
    tester,
  ) async {
    await phone(tester);
    late Medicine m;
    await tester.runAsync(() async {
      m = await MedicinesRepo(db).get(await medicine('Alphadol', const []));
    });
    await open(tester, MedicineFormScreen(existing: m));
    await press(tester, find.text('إضافة المادة الفعالة وتركيزها'));
    await tester.enterText(find.byType(TextField).last, 'Alpha');
    await settle(tester);
    await press(tester, find.text('إضافة «Alpha»'));
    // بلا كمية: يقول ماذا يُكتب.
    await press(tester, find.text('حفظ التركيز'));
    expect(find.text('اكتب الكمية، مثل 500'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'الكمية').last,
      '500',
    );
    await settle(tester, 2);
    await shot(tester, 'strength');
    await press(tester, find.text('حفظ التركيز'));
    expect(find.text('500 ملغ'), findsOneWidget);
    await shot(tester, 'form');
    await press(tester, find.text('حفظ التعديل'));
    await tester.runAsync(() async {
      final now = await MedicinesRepo(db).get(m.id);
      expect(now.scientificName, 'Alpha');
      expect(now.drugForm, DrugForm.tablet);
      expect(now.ingredientList.single.strength, '500 ملغ');
    });
    await closeApp(tester);
  });

  testWidgets('معلومات الدواء بالاختيار، وبعد الاعتماد تظهر للموظف', (
    tester,
  ) async {
    await phone(tester);
    late String med;
    await tester.runAsync(() async {
      final a = await repo.saveSubstance(ctx, name: 'Alpha');
      med = await medicine('Alphadol', [
        Ingredient(a, amount: 500, unit: 'mg'),
      ]);
      await medicine('Alphanol', [Ingredient(a, amount: 500, unit: 'mg')]);
    });
    await open(tester, const MedicalScreen());
    await shot(tester, 'list');
    await press(tester, find.text('Alphadol'));
    await press(tester, suit(Patient.nursing, 'بحذر'));
    await press(tester, suit(Patient.child, 'مناسب'));
    await press(tester, find.widgetWithText(FilterChip, 'نعاس'));
    // لا حفظ بلا مصدر، ولا اعتماد بلا اسم الصيدلي.
    await press(tester, find.text('حفظ واعتماد'));
    expect(find.text('اختر من أين أخذت المعلومات الجديدة'), findsOneWidget);
    await press(tester, find.widgetWithText(ChoiceChip, 'نشرة الدواء'));
    await press(tester, find.text('حفظ واعتماد'));
    expect(find.text('اكتب اسم الصيدلي الذي راجعها'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'اسم الصيدلي'),
      'د. تجربة',
    );
    await settle(tester, 2);
    await shot(tester, 'sheet');
    await press(tester, find.text('حفظ واعتماد'));
    // الدواءان من نفس المادة: المرضع والأعراض لهما، والطفل لدواء واحد.
    expect(find.text('معتمدة'), findsNWidgets(2));
    await shot(tester, 'approved');
    await closeApp(tester);

    await open(tester, MedicineInfoScreen(medicineId: med));
    expect(find.text('Alpha 500 ملغ، حبوب'), findsOneWidget);
    Finder row(String who) => find.ancestor(
      of: find.textContaining(who, findRichText: true),
      matching: find.byType(ListTile),
    );
    for (final (who, tag) in [
      ('المرضع', 'بحذر'),
      ('الطفل', 'مناسب'),
      ('كبير السن', 'غير معروف'),
    ]) {
      expect(
        find.descendant(of: row(who).first, matching: find.text(tag)),
        findsOneWidget,
        reason: who,
      );
    }
    expect(find.text('نعاس'), findsOneWidget);
    await shot(tester, 'info');
    await tester.scrollUntilVisible(
      find.text('Alphanol'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('نفس المادة والتركيز والشكل'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.textContaining('اعتمدها: د. تجربة').first,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await shot(tester, 'info-end');
    await closeApp(tester);
  });

  testWidgets('جرعة الشراب بالاختيار، وقبل الاعتماد لا تظهر للموظف', (
    tester,
  ) async {
    await phone(tester);
    late String med;
    await tester.runAsync(() async {
      final a = await repo.saveSubstance(ctx, name: 'Alpha');
      med = await medicine('Alpha Syrup', [
        Ingredient(a, amount: 120, unit: 'mg', per: 5),
      ], form: DrugForm.syrup);
    });
    await open(tester, MedicineSheetScreen(medicineId: med));
    await press(tester, find.text('إضافة جرعة'));
    await press(tester, find.text('إضافة الجرعة'));
    expect(find.text('اختر العمر والكمية وكم مرة باليوم'), findsOneWidget);
    for (final choice in ['من سنتين إلى 6', '5 مل', '3 مرات']) {
      await press(tester, find.widgetWithText(FilterChip, choice));
    }
    // الجرعة جملة كاملة قبل الإضافة، لتُقارن بالنشرة.
    expect(find.textContaining('5 مل، 3 مرات باليوم'), findsOneWidget);
    await shot(tester, 'dose-pick');
    await press(tester, find.text('إضافة الجرعة'));
    expect(
      find.text('5 مل (120 ملغ)، 3 مرات باليوم'),
      findsNothing,
      reason: 'كُتبت بالمل فلا تُحوّل',
    );
    expect(find.text('5 مل، 3 مرات باليوم'), findsOneWidget);
    await press(tester, find.widgetWithText(ChoiceChip, 'مكتوبة على العلبة'));
    await press(tester, find.text('راجعها صيدلي'));
    await press(tester, find.text('حفظ للمراجعة'));
    await tester.runAsync(() async {
      final r = (await repo.all()).single;
      expect(r.isApproved, isFalse);
      expect(r.source, 'علبة Alpha Syrup');
      expect(r.doseRule.max, 5);
      expect(r.doseRule.unit, 'ml');
      expect(r.doseRule.timesMax, 3);
      expect(r.doseRule.maxDaily, 15);
    });
    await closeApp(tester);

    await open(tester, MedicineInfoScreen(medicineId: med));
    expect(find.text('معلومات تنتظر اعتماد الصيدلي'), findsOneWidget);
    expect(find.text('لا معلومات معتمدة عن هذا الدواء بعد.'), findsOneWidget);
    expect(find.textContaining('مرات باليوم'), findsNothing);
    await shot(tester, 'waiting');
    await closeApp(tester);
  });

  testWidgets('جرعة الطفل: بلا قاعدة لا رقم، وبالوزن تطلب الوزن', (
    tester,
  ) async {
    await phone(tester);
    late String med;
    late String none;
    await tester.runAsync(() async {
      final a = await repo.saveSubstance(ctx, name: 'Alpha');
      final b = await repo.saveSubstance(ctx, name: 'Beta');
      med = await medicine('Alpha Syrup', [
        Ingredient(a, amount: 120, unit: 'mg', per: 5),
      ], form: DrugForm.syrup);
      none = await medicine('Beta', [Ingredient(b)]);
      await repo.saveDose(
        ctx,
        MedicalSubject.substance(a),
        const DoseRule(
          verdict: DoseVerdict.dose,
          ageFrom: Age(6, AgeUnit.month),
          ageTo: Age(12, AgeUnit.year),
          min: 10,
          max: 15,
          timesMin: 3,
          timesMax: 4,
          gapHours: 6,
          maxSingle: 500,
          maxDaily: 2000,
        ),
        const MedicalInput(source: source, route: DrugRoute.oral),
      );
      await approveAll();
    });
    await open(tester, ChildDoseScreen(medicineId: none));
    expect(find.text('لا يمكن حساب الجرعة'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    await closeApp(tester);

    await open(tester, ChildDoseScreen(medicineId: med));
    await tester.enterText(find.widgetWithText(TextField, 'عمر الطفل'), '٣');
    await settle(tester);
    expect(find.text('اكتب وزن الطفل'), findsOneWidget);
    expect(find.text('للمرة الواحدة'), findsNothing);
    await tester.enterText(find.widgetWithText(TextField, 'وزنه الآن'), '14');
    await settle(tester);
    expect(find.text('5.9 إلى 8.7 مل'), findsOneWidget);
    expect(find.textContaining('2000 ملغ'), findsOneWidget);
    await shot(tester, 'dose');
    await closeApp(tester);
  });

  testWidgets('جرعة حسب الوزن: تقول ما ينقص، وتعرضها قبل الحفظ', (
    tester,
  ) async {
    await phone(tester);
    late String med;
    await tester.runAsync(() async {
      final a = await repo.saveSubstance(ctx, name: 'Alpha');
      med = await medicine('Alpha Syrup', [
        Ingredient(a, amount: 120, unit: 'mg', per: 5),
      ], form: DrugForm.syrup);
    });
    await open(tester, MedicineSheetScreen(medicineId: med));
    await press(tester, find.text('جرعة حسب الوزن'));
    Future<void> write(String label, String v, {String? under}) async {
      final f = find.descendant(
        of: under == null
            ? find.byType(Scaffold).last
            : find.ancestor(of: find.text(under), matching: find.byType(Shelf)),
        matching: find.widgetWithText(TextField, label),
      );
      await tester.ensureVisible(f.first);
      await tester.enterText(f.first, v);
      await settle(tester, 1);
    }

    await write('من عمر', '6');
    await write('إلى', '15', under: 'الجرعة كما في النشرة');
    await press(tester, find.text('إضافة الجرعة'));
    // بقيت الصفحة مفتوحة: ناقص كم مرة والحد الأقصى.
    expect(find.text('الجرعة كما في النشرة'), findsOneWidget);
    await press(tester, find.widgetWithText(FilterChip, '4'));
    await write('باليوم', '2000', under: 'الحد الأقصى');
    expect(find.textContaining('15 ملغ لكل كغ'), findsOneWidget);
    await shot(tester, 'weight-dose');
    await press(tester, find.text('إضافة الجرعة'));
    expect(find.text('الجرعة كما في النشرة'), findsNothing);
    expect(find.textContaining('15 ملغ لكل كغ، 4 مرات باليوم'), findsOneWidget);
    await shot(tester, 'sheet-dose');
    await closeApp(tester);
  });

  testWidgets('البيع: تداخل خطير يحتاج تأكيدًا ويُسجل', (tester) async {
    await phone(tester);
    final cart = Cart();
    addTearDown(cart.dispose);
    await tester.runAsync(() async {
      final a = await repo.saveSubstance(ctx, name: 'Alpha');
      final b = await repo.saveSubstance(ctx, name: 'Beta');
      for (final (name, s) in [('Alphadol', a), ('Betadol', b)]) {
        cart.add(
          medicineId: await medicine(name, [Ingredient(s)]),
          name: name,
          unitPrice: const Money(1000),
          allowDiscount: true,
          available: 20,
        );
      }
      await repo.saveInteraction(
        ctx,
        a,
        b,
        Severity.major,
        const MedicalInput(detail: 'شرح التداخل', source: source),
      );
      await approveAll();
    });
    await open(tester, PosScreen(cart: cart));
    expect(find.textContaining('تداخل خطير'), findsOneWidget);
    await shot(tester, 'pos');
    Future<int> invoices() async =>
        (await db.select(db.salesInvoices).get()).length;
    await press(tester, find.text('إتمام البيع'));
    expect(find.text('انتبه قبل البيع'), findsOneWidget);
    await shot(tester, 'pos-confirm');
    await press(tester, find.text('رجوع للسلة'));
    expect(await tester.runAsync(invoices), 0);
    await press(tester, find.text('إتمام البيع'));
    await press(tester, find.text('إتمام البيع رغم التنبيه'));
    await settle(tester);
    expect(await tester.runAsync(invoices), 1);
    await tester.runAsync(() async {
      final log = await (db.select(
        db.auditLog,
      )..where((t) => t.action.equals('sale_despite_warning'))).getSingle();
      expect(log.details, contains('تداخل'));
    });
    await closeApp(tester);
  });

  testWidgets('الأدوية: «يناسب» يعرض المعتمد المناسب فقط', (tester) async {
    await phone(tester);
    await tester.runAsync(() async {
      for (final (name, v) in [('Alpha', 'ok'), ('Beta', 'avoid')]) {
        final s = await repo.saveSubstance(ctx, name: name);
        await medicine('${name}dol', [Ingredient(s)]);
        await repo.saveFact(
          ctx,
          MedicalSubject.substance(s),
          Topic.lactation,
          MedicalInput(value: v, source: source),
        );
      }
      await approveAll();
      // مكتوب أنه مناسب، ولم يعتمده أحد.
      final c = await repo.saveSubstance(ctx, name: 'Gamma');
      await medicine('Gammadol', [Ingredient(c)]);
      await repo.saveFact(
        ctx,
        MedicalSubject.substance(c),
        Topic.lactation,
        const MedicalInput(value: 'ok', source: source),
      );
    });
    await open(tester, const InventoryScreen());
    for (final name in ['Alphadol', 'Betadol', 'Gammadol']) {
      expect(find.text(name), findsOneWidget);
    }
    await press(tester, find.widgetWithText(ChoiceChip, 'يناسب…'));
    await press(tester, find.widgetWithText(FilterChip, 'المرضع'));
    await shot(tester, 'suits');
    await press(tester, find.text('عرض الأدوية'));
    expect(find.widgetWithText(ChoiceChip, 'يناسب المرضع'), findsOneWidget);
    expect(find.text('Alphadol'), findsOneWidget);
    expect(find.text('Betadol'), findsNothing);
    expect(find.text('Gammadol'), findsNothing);
    await shot(tester, 'inventory');
    await closeApp(tester);
  });
}
