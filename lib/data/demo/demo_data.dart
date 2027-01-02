import '../../core/dates.dart';
import '../../core/errors.dart';
import '../../core/ids.dart';
import '../../core/medical.dart';
import '../../core/money.dart';
import '../../core/session.dart';
import '../../core/units.dart';
import '../db/database.dart';
import '../repo/cashbox_service.dart';
import '../repo/customers_repo.dart';
import '../repo/employees_service.dart';
import '../repo/expenses_service.dart';
import '../repo/medicines_repo.dart';
import '../repo/purchases_service.dart';
import '../repo/sales_service.dart';
import '../repo/stock_service.dart';
import '../repo/suppliers_repo.dart';

/// دواء وهمي. [sale] و[cost] للوحدة الأساسية: العلبة، أو الحبة إن كان له [packs].
class DemoMed {
  const DemoMed(
    this.name,
    this.sci,
    this.sale,
    this.cost,
    this.category,
    this.form, {
    this.min = 10,
    this.discount = true,
    this.unit = 'علبة',
    this.packs = const [],
  });
  final String name;
  final String? sci;
  final String sale;
  final String cost;
  final String category;
  final DrugForm form;
  final int min;
  final bool discount;
  final String unit;

  /// وحدات أكبر: الاسم، كم وحدة أساسية فيها، سعرها.
  final List<(String, int, String)> packs;

  /// وحدات البيع من الأصغر.
  List<SaleUnit> get units => [
    SaleUnit(name: unit, factor: 1, price: Money.parse(sale)),
    for (final (name, factor, price) in packs)
      SaleUnit(name: name, factor: factor, price: Money.parse(price)),
  ];

  MedicineInput input(
    int index,
    String supplierId, {
    List<Ingredient> ingredients = const [],
  }) => MedicineInput(
    tradeName: name,
    scientificName: sci,
    barcode: _barcode(index),
    unit: unit,
    packs: units.sublist(1),
    supplierId: supplierId,
    purchasePrice: Money.parse(cost),
    salePrice: Money.parse(sale),
    minStock: min,
    allowDiscount: discount,
    category: category,
    form: form,
    ingredients: ingredients,
  );
}

const demoMeds = [
  DemoMed(
    'Panadol 500mg 24 Tabs',
    'Paracetamol',
    '12.00',
    '8.50',
    'analgesic/simple',
    DrugForm.tablet,
  ),
  DemoMed(
    'Panadol Extra 24 Tabs',
    'Paracetamol + Caffeine',
    '15.00',
    '10.50',
    'analgesic/simple',
    DrugForm.tablet,
  ),
  DemoMed(
    'Augmentin 1g 14 Tabs',
    'Amoxicillin + Clavulanic acid',
    '45.00',
    '32.00',
    'antiinfective/antibiotic',
    DrugForm.tablet,
    min: 5,
  ),
  DemoMed(
    'Amoxil 500mg 20 Caps',
    'Amoxicillin',
    '22.00',
    '15.00',
    'antiinfective/antibiotic',
    DrugForm.capsule,
  ),
  DemoMed(
    'Brufen 400mg 30 Tabs',
    'Ibuprofen',
    '14.00',
    '9.00',
    'analgesic/nsaid',
    DrugForm.tablet,
  ),
  DemoMed(
    'Voltaren 50mg 20 Tabs',
    'Diclofenac sodium',
    '18.00',
    '12.00',
    'analgesic/nsaid',
    DrugForm.tablet,
  ),
  DemoMed(
    'Nexium 40mg 14 Tabs',
    'Esomeprazole',
    '55.00',
    '40.00',
    'digestive/acid',
    DrugForm.tablet,
    min: 5,
    discount: false,
  ),
  DemoMed(
    'Omeprazole 20mg 14 Caps',
    'Omeprazole',
    '20.00',
    '12.00',
    'digestive/acid',
    DrugForm.capsule,
  ),
  DemoMed(
    'Zyrtec 10mg 10 Tabs',
    'Cetirizine',
    '25.00',
    '17.00',
    'respiratory/allergy',
    DrugForm.tablet,
  ),
  DemoMed(
    'Claritine 10mg 10 Tabs',
    'Loratadine',
    '24.00',
    '16.00',
    'respiratory/allergy',
    DrugForm.tablet,
  ),
  DemoMed(
    'Ventolin Inhaler 100mcg',
    'Salbutamol',
    '30.00',
    '21.00',
    'respiratory/asthma',
    DrugForm.inhaler,
    min: 5,
    unit: 'بخاخ',
  ),
  DemoMed(
    'Glucophage 850mg 30 Tabs',
    'Metformin',
    '16.00',
    '10.00',
    'cardiometabolic/diabetes_oral',
    DrugForm.tablet,
  ),
  DemoMed(
    'Concor 5mg 30 Tabs',
    'Bisoprolol',
    '28.00',
    '19.00',
    'cardiometabolic/pressure',
    DrugForm.tablet,
    discount: false,
  ),
  DemoMed(
    'Lipitor 20mg 30 Tabs',
    'Atorvastatin',
    '60.00',
    '44.00',
    'cardiometabolic/cholesterol',
    DrugForm.tablet,
    min: 5,
    discount: false,
  ),
  DemoMed(
    'Aspirin Protect 100mg 30 Tabs',
    'Acetylsalicylic acid',
    '13.00',
    '8.00',
    'bone_blood_immune/clotting',
    DrugForm.tablet,
  ),
  DemoMed(
    'Vitamin C 1000mg Effervescent',
    'Ascorbic acid',
    '20.00',
    '12.00',
    'supplement/vitamin',
    DrugForm.effervescent,
  ),
  DemoMed(
    'Otrivin Nasal Spray 0.1%',
    'Xylometazoline',
    '19.00',
    '13.00',
    'skin_eye_ent/nose',
    DrugForm.nasalSpray,
    unit: 'بخاخ أنف',
  ),
  DemoMed(
    'Strepsils Honey & Lemon 24',
    'Amylmetacresol',
    '17.00',
    '11.00',
    'skin_eye_ent/mouth',
    DrugForm.other,
  ),
  DemoMed(
    'Fucidin Cream 15g',
    'Fusidic acid',
    '26.00',
    '18.00',
    'skin_eye_ent/skin',
    DrugForm.cream,
    unit: 'كريم',
  ),
  DemoMed(
    'Zinnat 500mg 10 Tabs',
    'Cefuroxime',
    '48.00',
    '35.00',
    'antiinfective/antibiotic',
    DrugForm.tablet,
    min: 5,
  ),
];

String _barcode(int i) {
  // EAN-13 صحيح الصيغة يبدأ بـ 729 مع رقم تحقق.
  final base = '7290000${(100 + i).toString().padLeft(5, '0')}';
  var sum = 0;
  for (var k = 0; k < 12; k++) {
    sum += int.parse(base[k]) * (k.isEven ? 1 : 3);
  }
  return '$base${(10 - sum % 10) % 10}';
}

/// آخر يوم في الشهر بعد [months] شهر.
String monthsAhead(int months) {
  final now = DateTime.now();
  final d = DateTime(now.year, now.month + months + 1, 0);
  return formatDate(d);
}

const _businessDataSql =
    'SELECT (SELECT COUNT(*) FROM medicines) + (SELECT COUNT(*) FROM suppliers) '
    '+ (SELECT COUNT(*) FROM customers) + (SELECT COUNT(*) FROM sales_invoices) '
    '+ (SELECT COUNT(*) FROM purchase_invoices) AS n';

Future<bool> databaseHasBusinessData(AppDatabase db) async {
  final r = await db.customSelect(_businessDataSql).getSingle();
  return r.read<int>('n') > 0;
}

Stream<bool> watchHasBusinessData(AppDatabase db) => db
    .customSelect(
      _businessDataSql,
      readsFrom: {
        db.medicines,
        db.suppliers,
        db.customers,
        db.salesInvoices,
        db.purchaseInvoices,
      },
    )
    .watchSingle()
    .map((r) => r.read<int>('n') > 0);

/// بيانات تجريبية للنسخة المحلية فقط، تُنشأ عبر نفس الخدمات الحقيقية
/// (فواتير شراء، حركات مخزون، مبيعات، دفعات) فتبقى كل الحسابات متسقة.
/// تُرفض إذا كانت القاعدة تحتوي بيانات، كي لا تختلط ببيانات حقيقية.
Future<void> loadDemoData(AppDatabase db, SessionContext ctx) async {
  if (ctx.role != 'owner') {
    throw const BusinessException('تحميل البيانات التجريبية للمالك فقط');
  }
  if (await databaseHasBusinessData(db)) {
    throw const BusinessException(
      'يوجد بيانات في التطبيق. البيانات التجريبية تُحمّل على تطبيق فارغ فقط',
    );
  }
  final suppliers = SuppliersRepo(db);
  final medicines = MedicinesRepo(db);
  final customers = CustomersRepo(db);
  final purchases = PurchasesService(db);
  final sales = SalesService(db);
  final stock = StockService(db);

  await db.transaction(() async {
    final s1 = await suppliers.create(
      ctx,
      const SupplierInput(name: 'Pharma Care Co.', phone: '0599000111'),
    );
    final s2 = await suppliers.create(
      ctx,
      const SupplierInput(
        name: 'Al-Quds Medical Supplies',
        phone: '0599000222',
      ),
    );
    final s3 = await suppliers.create(
      ctx,
      const SupplierInput(name: 'Nablus Drug Store', phone: '0599000333'),
    );
    final sups = [s1, s2, s3];

    // رصيد صندوق افتتاحي قبل أي دفع نقدي.
    await CashboxService(db).recordCashOperation(
      ctx,
      kind: 'opening',
      amount: Money.parse('20000'),
      note: 'رصيد افتتاحي (بيانات تجريبية)',
    );

    final ids = <String>[];
    for (final (i, m) in demoMeds.indexed) {
      ids.add(await medicines.create(ctx, m.input(i, sups[i % 3])));
    }

    // ثلاث فواتير شراء (مدفوعة كليًا/جزئيًا/آجلة) بصلاحيات متنوعة.
    for (var s = 0; s < 3; s++) {
      final lines = <PurchaseLineInput>[];
      for (var i = s; i < demoMeds.length; i += 3) {
        // صنفان قريبا الانتهاء (خلال شهرين)، والباقي بعد سنة إلى سنتين.
        final expiry = (i == 4 || i == 9)
            ? monthsAhead(1)
            : monthsAhead(12 + i);
        // صنف واحد بكمية قليلة لإظهار تنبيه النقص.
        final qty = i == 6 ? 3 : 20 + (i * 7) % 30;
        lines.add(
          PurchaseLineInput(
            medicineId: ids[i],
            batchNo: 'LOT${2400 + i}',
            expiryInput: expiry,
            qty: qty,
            unitCost: Money.parse(demoMeds[i].cost),
          ),
        );
      }
      final draft = PurchaseDraft(
        supplierId: sups[s],
        supplierInvoiceNo: 'INV-${1001 + s}',
        invoiceDate: todayLocal(),
        lines: lines,
      );
      final total = draft.total;
      final paid = switch (s) {
        0 => total,
        1 => Money(total.agorot ~/ 2),
        _ => const Money.zero(),
      };
      await purchases.post(
        ctx,
        PurchaseDraft(
          id: draft.id,
          supplierId: draft.supplierId,
          supplierInvoiceNo: draft.supplierInvoiceNo,
          invoiceDate: draft.invoiceDate,
          lines: draft.lines,
          paidAmount: paid,
          paidMethod: 'cash',
        ),
      );
    }

    // تشغيلة قديمة منتهية الصلاحية (لإظهار تنبيه المنتهي؛ لا يمكن بيعها).
    final expiredBatch = await stock.insertBatch(
      ctx,
      medicineId: ids[0],
      batchNo: 'LOT1999',
      expiryDate: formatDate(DateTime.now().subtract(const Duration(days: 20))),
      unitCost: Money.parse('8.00'),
    );
    await stock.insertMovement(
      ctx,
      medicineId: ids[0],
      batchId: expiredBatch,
      type: 'opening',
      qtyDelta: 4,
      unitCost: Money.parse('8.00'),
      note: 'بيانات تجريبية',
    );

    final c1 = await customers.create(
      ctx,
      CustomerInput(
        name: 'أبو محمد',
        phone: '0598111222',
        creditLimit: Money.parse('500'),
      ),
    );
    final c2 = await customers.create(
      ctx,
      const CustomerInput(name: 'أم خالد', phone: '0598333444'),
    );
    await customers.create(ctx, const CustomerInput(name: 'عيادة د. سعيد'));

    Future<void> sell(
      List<(int, int)> items,
      String method, {
      String? customer,
      String discount = '0',
    }) async {
      await sales.post(
        ctx,
        SaleRequest(
          id: newId(),
          lines: [
            for (final (i, q) in items)
              SaleLineRequest(
                medicineId: ids[i],
                qty: q,
                unitPrice: Money.parse(demoMeds[i].sale),
              ),
          ],
          method: method,
          customerId: customer,
          discount: Money.parse(discount),
          electronicConfirmed: method != 'cash' && method != 'credit',
        ),
      );
    }

    await sell([(0, 2), (4, 1)], 'cash');
    await sell([(2, 1)], 'palpay');
    await sell([(8, 1), (15, 2)], 'cash', discount: '2');
    await sell([(11, 2), (14, 1)], 'credit', customer: c1);
    await sell([(3, 1), (16, 1)], 'jawwal_pay');
    await sell([(5, 1)], 'credit', customer: c2);
    await sell([(1, 3)], 'cash');

    // تحصيل جزئي من دين أبو محمد.
    await customers.recordCollection(
      ctx,
      id: newId(),
      customerId: c1,
      amount: Money.parse('20'),
      method: 'cash',
    );

    // مصروفات.
    final expenses = ExpensesService(db);
    final today = todayLocal();
    final cats = defaultExpenseCategories.map((k, v) => MapEntry(v, k));
    await expenses.record(
      ctx,
      id: newId(),
      categoryId: cats['إيجار']!,
      amount: Money.parse('1500'),
      date: monthStart(today),
      method: 'cash',
      description: 'إيجار الشهر',
    );
    await expenses.record(
      ctx,
      id: newId(),
      categoryId: cats['كهرباء']!,
      amount: Money.parse('320'),
      date: addDays(today, -1),
      method: 'cash',
      description: 'فاتورة الكهرباء',
    );
    await expenses.record(
      ctx,
      id: newId(),
      categoryId: cats['مصروفات أخرى']!,
      amount: Money.parse('45'),
      date: today,
      method: 'cash',
      description: 'أدوات تنظيف',
    );

    // موظفان: شهري (محتسب الشهر الماضي ومصروف جزء منه) وبالساعة.
    final employees = EmployeesService(db);
    final lastMonthStart = monthStart(addDays(monthStart(today), -1));
    final sara = await employees.create(
      ctx,
      EmployeeInput(
        name: 'سارة أحمد',
        phone: '0597000111',
        hireDate: lastMonthStart,
      ),
      payType: 'monthly',
      rate: Money.parse('3500'),
    );
    final p = await employees.preview(sara, addDays(monthStart(today), -1));
    await employees.settle(ctx, sara, toDate: p.to, expectedFrom: p.from);
    await employees.pay(
      ctx,
      id: newId(),
      employeeId: sara,
      amount: Money.parse('3000'),
      method: 'cash',
      note: 'راتب الشهر الماضي',
    );
    await employees.pay(
      ctx,
      id: newId(),
      employeeId: sara,
      amount: Money.parse('200'),
      method: 'cash',
      advance: true,
      note: 'سلفة',
    );

    final mohammad = await employees.create(
      ctx,
      EmployeeInput(name: 'محمد خليل', hireDate: addDays(today, -10)),
      payType: 'hourly',
      rate: Money.parse('25'),
    );
    final now = DateTime.now();
    for (var d = 3; d >= 1; d--) {
      final start = DateTime(now.year, now.month, now.day - d, 9);
      await employees.addManualShift(
        ctx,
        mohammad,
        start: start.millisecondsSinceEpoch,
        end: start.add(const Duration(hours: 8)).millisecondsSinceEpoch,
      );
    }
  });
}
