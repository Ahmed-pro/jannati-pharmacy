import '../../core/dates.dart';
import '../../core/errors.dart';
import '../../core/ids.dart';
import '../../core/money.dart';
import '../../core/session.dart';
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

/// بيانات تجريبية للنسخة المحلية فقط، تُنشأ عبر نفس الخدمات الحقيقية
/// (فواتير شراء، حركات مخزون، مبيعات، دفعات) فتبقى كل الحسابات متسقة.
/// تُرفض إذا كانت القاعدة تحتوي بيانات، كي لا تختلط ببيانات حقيقية.
class _Med {
  const _Med(
    this.name,
    this.sci,
    this.sale,
    this.cost, {
    this.min = 10,
    this.discount = true,
  });
  final String name;
  final String sci;
  final String sale;
  final String cost;
  final int min;
  final bool discount;
}

const _meds = [
  _Med('Panadol 500mg 24 Tabs', 'Paracetamol', '12.00', '8.50'),
  _Med('Panadol Extra 24 Tabs', 'Paracetamol + Caffeine', '15.00', '10.50'),
  _Med(
    'Augmentin 1g 14 Tabs',
    'Amoxicillin + Clavulanic acid',
    '45.00',
    '32.00',
    min: 5,
  ),
  _Med('Amoxil 500mg 20 Caps', 'Amoxicillin', '22.00', '15.00'),
  _Med('Brufen 400mg 30 Tabs', 'Ibuprofen', '14.00', '9.00'),
  _Med('Voltaren 50mg 20 Tabs', 'Diclofenac sodium', '18.00', '12.00'),
  _Med(
    'Nexium 40mg 14 Tabs',
    'Esomeprazole',
    '55.00',
    '40.00',
    min: 5,
    discount: false,
  ),
  _Med('Omeprazole 20mg 14 Caps', 'Omeprazole', '20.00', '12.00'),
  _Med('Zyrtec 10mg 10 Tabs', 'Cetirizine', '25.00', '17.00'),
  _Med('Claritine 10mg 10 Tabs', 'Loratadine', '24.00', '16.00'),
  _Med('Ventolin Inhaler 100mcg', 'Salbutamol', '30.00', '21.00', min: 5),
  _Med('Glucophage 850mg 30 Tabs', 'Metformin', '16.00', '10.00'),
  _Med('Concor 5mg 30 Tabs', 'Bisoprolol', '28.00', '19.00', discount: false),
  _Med(
    'Lipitor 20mg 30 Tabs',
    'Atorvastatin',
    '60.00',
    '44.00',
    min: 5,
    discount: false,
  ),
  _Med(
    'Aspirin Protect 100mg 30 Tabs',
    'Acetylsalicylic acid',
    '13.00',
    '8.00',
  ),
  _Med('Vitamin C 1000mg Effervescent', 'Ascorbic acid', '20.00', '12.00'),
  _Med('Otrivin Nasal Spray 0.1%', 'Xylometazoline', '19.00', '13.00'),
  _Med('Strepsils Honey & Lemon 24', 'Amylmetacresol', '17.00', '11.00'),
  _Med('Fucidin Cream 15g', 'Fusidic acid', '26.00', '18.00'),
  _Med('Zinnat 500mg 10 Tabs', 'Cefuroxime', '48.00', '35.00', min: 5),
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

String _monthsAhead(int months) {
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
    for (final (i, m) in _meds.indexed) {
      ids.add(
        await medicines.create(
          ctx,
          MedicineInput(
            tradeName: m.name,
            scientificName: m.sci,
            barcode: _barcode(i),
            supplierId: sups[i % 3],
            purchasePrice: Money.parse(m.cost),
            salePrice: Money.parse(m.sale),
            minStock: m.min,
            allowDiscount: m.discount,
          ),
        ),
      );
    }

    // ثلاث فواتير شراء (مدفوعة كليًا/جزئيًا/آجلة) بصلاحيات متنوعة.
    for (var s = 0; s < 3; s++) {
      final lines = <PurchaseLineInput>[];
      for (var i = s; i < _meds.length; i += 3) {
        // صنفان قريبا الانتهاء (خلال شهرين)، والباقي بعد سنة إلى سنتين.
        final expiry = (i == 4 || i == 9)
            ? _monthsAhead(1)
            : _monthsAhead(12 + i);
        // صنف واحد بكمية قليلة لإظهار تنبيه النقص.
        final qty = i == 6 ? 3 : 20 + (i * 7) % 30;
        lines.add(
          PurchaseLineInput(
            medicineId: ids[i],
            batchNo: 'LOT${2400 + i}',
            expiryInput: expiry,
            qty: qty,
            unitCost: Money.parse(_meds[i].cost),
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
          paidMethod: s == 1 ? 'bank_transfer' : 'cash',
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
                unitPrice: Money.parse(_meds[i].sale),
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
      method: 'bank_transfer',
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
