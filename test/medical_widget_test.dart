import 'dart:io';

import 'package:flutter/services.dart';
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
import 'package:pharmaflow/ui/screens/sales/pos_screen.dart';
import 'package:pharmaflow/ui/theme.dart';

import 'fake_auth.dart';
import 'helpers.dart';

/// شاشات المعلومات الطبية على شاشة جوال. المواد والأرقام وهمية.
void main() {
  late AppDatabase db;
  late AuthService auth;
  late SessionContext ctx;
  late MedicalRepo repo;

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

  setUp(() {
    db = memoryDb();
    repo = MedicalRepo(db);
    auth = AuthService(db, FakeAuthGateway()..addAccount('a@ph.ps', 'secret1'));
  });
  tearDown(() => db.close());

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
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.755;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      final user = await auth.signIn('a@ph.ps', 'secret1');
      ctx = SessionContext(
        userId: user.id,
        deviceId: await db.deviceId(),
        role: user.role,
      );
    });
  }

  Widget host(Widget home) => AppScope(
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
  );

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> tap(WidgetTester tester, Finder f) async {
    await tester.ensureVisible(f);
    await tester.pump();
    await tester.tap(f);
    await go(tester);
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

  testWidgets('بطاقة الصنف: مادة جديدة وتركيزها، والاسم العلمي يُكتب وحده', (
    tester,
  ) async {
    await phone(tester);
    late Medicine m;
    await tester.runAsync(() async {
      m = await MedicinesRepo(db).get(await medicine('Alphadol', const []));
    });
    await tester.pumpWidget(host(MedicineFormScreen(existing: m)));
    await go(tester);
    await tap(tester, find.text('إضافة المادة الفعالة وتركيزها'));
    await tester.enterText(find.byType(TextField).last, 'Alpha');
    await go(tester);
    await tester.tap(find.text('إضافة «Alpha»'));
    await go(tester);
    await tester.enterText(find.byType(TextField).last, 'خمسمية');
    await tester.tap(find.text('موافق'));
    await go(tester);
    expect(find.textContaining('اكتبه هكذا'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, '500mg');
    await tester.tap(find.text('موافق'));
    await go(tester);
    expect(find.text('500 ملغ'), findsOneWidget);
    await shot(tester, 'form');
    await tap(tester, find.text('حفظ'));
    await tester.runAsync(() async {
      final now = await MedicinesRepo(db).get(m.id);
      expect(now.scientificName, 'Alpha');
      expect(now.drugForm, DrugForm.tablet);
      expect(now.ingredientList.single.strength, '500 ملغ');
    });
    await close(tester);
  });

  testWidgets('كتابة خاصية ثم اعتمادها تظهر للموظف', (tester) async {
    await phone(tester);
    late String med;
    await tester.runAsync(() async {
      final a = await repo.saveSubstance(ctx, name: 'Alpha');
      med = await medicine('Alphadol', [
        Ingredient(a, amount: 500, unit: 'mg'),
      ]);
      await medicine('Alphanol', [Ingredient(a, amount: 500, unit: 'mg')]);
    });
    await tester.pumpWidget(host(const MedicalScreen()));
    await go(tester);
    await shot(tester, 'substances');
    await tester.tap(find.text('Alpha'));
    await go(tester);
    await shot(tester, 'subject-empty');
    await tap(tester, find.text('الرضاعة'));
    await tester.tap(find.text('بحذر أو بإشراف طبيب'));
    await go(tester);
    await tap(tester, find.text('حفظ كمسودة'));
    expect(find.textContaining('اكتب المصدر'), findsOneWidget);
    await tester.tap(find.text('حسنًا'));
    await go(tester);
    await tester.enterText(find.widgetWithText(TextField, 'المصدر *'), source);
    await shot(tester, 'fact');
    await tap(tester, find.text('حفظ كمسودة'));
    expect(find.text('بانتظار الاعتماد'), findsOneWidget);
    await shot(tester, 'subject');
    await tester.tap(find.text('مراجعة واعتماد (1)'));
    await go(tester);
    // لا اعتماد بلا اسم وتأكيد المراجعة.
    await tester.tap(find.widgetWithText(FilledButton, 'اعتماد'));
    await go(tester);
    expect(find.text('راجعت كل ما فوق مع مصدره'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'د. تجربة');
    await tester.tap(find.byType(Checkbox));
    await go(tester);
    await shot(tester, 'approve');
    await tester.tap(find.widgetWithText(FilledButton, 'اعتماد'));
    await go(tester);
    expect(find.text('معتمدة'), findsOneWidget);
    await close(tester);

    await tester.pumpWidget(host(MedicineInfoScreen(medicineId: med)));
    await go(tester);
    expect(find.text('Alpha 500 ملغ'), findsOneWidget);
    expect(find.text('بحذر أو بإشراف طبيب'), findsOneWidget);
    expect(find.text('غير معروف'), findsWidgets);
    expect(find.textContaining('اعتمدها: د. تجربة'), findsOneWidget);
    await shot(tester, 'info');
    await tester.scrollUntilVisible(
      find.text('Alphanol'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await go(tester);
    expect(find.textContaining('نفس المادة والتركيز والشكل'), findsOneWidget);
    await shot(tester, 'info-end');
    await close(tester);
  });

  testWidgets('حاسبة الطفل: بلا قاعدة لا رقم، وبالوزن تطلب الوزن', (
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
      await repo.approve(ctx, await repo.all(), pharmacist: 'د. تجربة');
    });
    await tester.pumpWidget(host(ChildDoseScreen(medicineId: none)));
    await go(tester);
    expect(find.text('لا يمكن حساب الجرعة'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    await close(tester);

    await tester.pumpWidget(host(ChildDoseScreen(medicineId: med)));
    await go(tester);
    await tester.enterText(find.byType(TextField).first, '٣');
    await go(tester);
    expect(find.text('اكتب وزن الطفل'), findsOneWidget);
    expect(find.textContaining('كم مرة باليوم'), findsNothing);
    await tester.enterText(find.byType(TextField).last, '14');
    await go(tester);
    expect(find.text('5.9 إلى 8.7 مل'), findsOneWidget);
    expect(find.text('2000 ملغ'), findsOneWidget);
    await shot(tester, 'dose');
    await close(tester);
  });

  testWidgets('محرر الجرعة: يقول ما ينقص ويعرض القاعدة قبل الحفظ', (
    tester,
  ) async {
    await phone(tester);
    await tester.runAsync(() => repo.saveSubstance(ctx, name: 'Alpha'));
    await tester.pumpWidget(host(const MedicalScreen()));
    await go(tester);
    await tester.tap(find.text('Alpha'));
    await go(tester);
    await tap(tester, find.text('جرعة أطفال'));
    expect(find.textContaining('ينقص:'), findsOneWidget);
    Future<void> write(String label, String v) async {
      final f = find.widgetWithText(TextField, label);
      await tester.ensureVisible(f);
      await tester.enterText(f, v);
      await tester.pump();
    }

    await write('من عمر', '6');
    await write('أعلى جرعة *', '15');
    await write('أعلى مرات باليوم *', '4');
    await write('أقصى باليوم (ملغ)', '2000');
    await go(tester);
    await shot(tester, 'dose-editor');
    await write('المصدر *', source);
    expect(find.textContaining('15 ملغ/كغ كل مرة × 4 باليوم'), findsOneWidget);
    await tap(tester, find.text('حفظ كمسودة'));
    expect(find.textContaining('اختر طريقة الاستعمال'), findsOneWidget);
    await tester.tap(find.text('حسنًا'));
    await go(tester);
    await tap(tester, find.text('طريقة الاستعمال *'));
    await tester.tap(find.text('بالفم').last);
    await go(tester);
    await tap(tester, find.text('حفظ كمسودة'));
    expect(find.text('بانتظار الاعتماد'), findsOneWidget);
    await shot(tester, 'subject-dose');
    await close(tester);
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
      await repo.approve(ctx, await repo.all(), pharmacist: 'د. تجربة');
    });
    await tester.pumpWidget(host(Scaffold(body: PosScreen(cart: cart))));
    await go(tester);
    expect(find.textContaining('تداخل خطير'), findsOneWidget);
    await shot(tester, 'pos');
    final pay = find.byWidgetPredicate(
      (w) => w is Text && (w.data ?? '').contains('إتمام'),
    );
    Future<int> invoices() async =>
        (await db.select(db.salesInvoices).get()).length;
    await tap(tester, pay.last);
    expect(find.text('انتبه قبل البيع'), findsOneWidget);
    await shot(tester, 'pos-confirm');
    await tester.tap(find.text('رجوع للسلة'));
    await go(tester);
    expect(await tester.runAsync(invoices), 0);
    await tap(tester, pay.last);
    await tester.tap(find.text('إتمام البيع رغم التنبيه'));
    await go(tester);
    await go(tester);
    expect(await tester.runAsync(invoices), 1);
    await tester.runAsync(() async {
      final log = await (db.select(
        db.auditLog,
      )..where((t) => t.action.equals('sale_despite_warning'))).getSingle();
      expect(log.details, contains('تداخل'));
    });
    await close(tester);
  });

  testWidgets('البحث بالخصائص: المعتمد المطابق فقط', (tester) async {
    await phone(tester);
    await tester.runAsync(() async {
      final a = await repo.saveSubstance(ctx, name: 'Alpha');
      final b = await repo.saveSubstance(ctx, name: 'Beta');
      await medicine('Alphadol', [Ingredient(a)]);
      await medicine('Betadol', [Ingredient(b)]);
      for (final (s, v) in [(a, 'no'), (b, 'yes')]) {
        await repo.saveFact(
          ctx,
          MedicalSubject.substance(s),
          Topic.drowsiness,
          MedicalInput(value: v, source: source),
        );
      }
      await repo.approve(ctx, await repo.all(), pharmacist: 'د. تجربة');
    });
    await tester.pumpWidget(host(const InventoryScreen()));
    await go(tester);
    expect(find.text('Betadol'), findsOneWidget);
    await tester.tap(find.text('خصائص الدواء'));
    await go(tester);
    await tester.scrollUntilVisible(
      find.text('يسبب النعاس'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await go(tester);
    final row = find
        .ancestor(
          of: find.widgetWithText(ChoiceChip, 'ممكن'),
          matching: find.byType(Wrap),
        )
        .first;
    await tap(
      tester,
      find.descendant(of: row, matching: find.widgetWithText(ChoiceChip, 'لا')),
    );
    await shot(tester, 'traits');
    await tester.tap(find.text('عرض الأدوية'));
    await go(tester);
    expect(find.text('Alphadol'), findsOneWidget);
    expect(find.text('Betadol'), findsNothing);
    await shot(tester, 'inventory');
    await close(tester);
  });
}
