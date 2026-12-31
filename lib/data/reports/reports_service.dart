import 'package:drift/drift.dart';

import '../../core/categories.dart';
import '../../core/clock.dart';
import '../../core/dates.dart';
import '../../core/money.dart';
import '../../core/units.dart';
import '../../core/payment_methods.dart';
import '../db/database.dart';
import '../repo/cashbox_service.dart';
import '../repo/customers_repo.dart';
import '../repo/employees_service.dart';
import '../repo/expenses_service.dart';
import '../repo/medicines_repo.dart';
import '../repo/period_sales.dart';
import '../repo/price_tiers.dart';
import '../repo/sales_service.dart';
import '../repo/stock_service.dart';
import '../repo/suppliers_repo.dart';
import '../repo/user_names.dart';
import '../repo/record_marks.dart';
import 'report.dart';

const _noCategory = 'بلا تصنيف';

/// أنواع التقارير المتاحة.
enum ReportKind {
  sales('المبيعات', 'يومي أو شهري، حسب طريقة الدفع', needsPeriod: true),
  profit(
    'الأرباح',
    'المبيعات، التكلفة، المصروفات وصافي الربح',
    needsPeriod: true,
  ),
  inventory('المخزون', 'الكميات وقيمة المخزون الحالية'),
  stockAt('المخزون بتاريخ', 'كمية أول ما رفعت الأدوية، أو أي يوم، مقابل الآن'),
  nearExpiry('قريب الانتهاء', 'التشغيلات التي تنتهي خلال 90 يومًا'),
  expired('المنتهية', 'تشغيلات منتهية ما زالت في المخزون'),
  debts('الديون', 'ديون الزبائن ومستحقات الموردين'),
  customerStatement(
    'كشف حساب زبون',
    'كل الفواتير الآجلة والدفعات',
    needsCustomer: true,
  ),
  supplierStatement(
    'كشف حساب مورد',
    'كل المشتريات والدفعات',
    needsSupplier: true,
  ),
  expenses('المصروفات', 'حسب التصنيف مع التفاصيل', needsPeriod: true),
  cashbox('الصندوق', 'حركة النقد ورصيد البداية والنهاية', needsPeriod: true),
  employees(
    'الموظفون والرواتب',
    'الاستحقاقات والسلف والمدفوع والأرصدة',
    needsPeriod: true,
  );

  const ReportKind(
    this.title,
    this.description, {
    this.needsPeriod = false,
    this.needsCustomer = false,
    this.needsSupplier = false,
  });
  final String title;
  final String description;
  final bool needsPeriod;
  final bool needsCustomer;
  final bool needsSupplier;
}

/// يبني التقارير من قاعدة البيانات المحلية. لا يكتب شيئًا.
///
/// كل الأرقام تأتي من نفس الدوال التي تستخدمها الشاشات (ملخص الصندوق،
/// كشوف الحساب، أرصدة الزبائن والموردين)، فلا يختلف التقرير عن الشاشة.
class ReportsService {
  ReportsService(this.db, {this.clock = const Clock()})
    : cashbox = CashboxService(db, clock: clock),
      customers = CustomersRepo(db),
      suppliers = SuppliersRepo(db),
      expensesSvc = ExpensesService(db),
      employeesSvc = EmployeesService(db),
      sales = SalesService(db);

  final AppDatabase db;
  final Clock clock;
  final CashboxService cashbox;
  final CustomersRepo customers;
  final SuppliersRepo suppliers;
  final ExpensesService expensesSvc;
  final EmployeesService employeesSvc;
  final SalesService sales;

  /// أطول فترة تُعرض يومًا بيوم؛ الأطول منها تُجمع شهريًا.
  static const maxDailyBuckets = 62;

  /// أكثر عدد فواتير يُسرد في تقرير واحد، ليبقى العرض والـ PDF سريعين.
  static const maxListedInvoices = 500;

  Future<Report> build(
    ReportKind kind, {
    ReportPeriod? period,
    String? entityId,
  }) {
    ReportPeriod p() =>
        period ?? (throw ArgumentError('هذا التقرير يحتاج فترة'));
    String id() =>
        entityId ?? (throw ArgumentError('هذا التقرير يحتاج اختيار الحساب'));
    return switch (kind) {
      ReportKind.sales => salesReport(p()),
      ReportKind.profit => profitReport(p()),
      ReportKind.inventory => inventoryReport(),
      ReportKind.stockAt => stockAtReport(period),
      ReportKind.nearExpiry => nearExpiryReport(),
      ReportKind.expired => expiredReport(),
      ReportKind.debts => debtsReport(),
      ReportKind.customerStatement => customerStatement(id()),
      ReportKind.supplierStatement => supplierStatement(id()),
      ReportKind.expenses => expensesReport(p()),
      ReportKind.cashbox => cashboxReport(p()),
      ReportKind.employees => employeesReport(p()),
    };
  }

  DateTime get _now => DateTime.fromMillisecondsSinceEpoch(clock.nowMs());

  // ───────────────────────── المبيعات ─────────────────────────

  Future<Report> salesReport(ReportPeriod p) async {
    final s = await cashbox.summary(p.fromMs, p.toMs);
    final byMethod = s.sales.methods;
    final received = await _receivedByMethod(p.fromMs, p.toMs);
    final methods = [
      for (final m in saleMethods)
        if (byMethod.containsKey(m) || received.containsKey(m)) m,
    ];
    const zero = Money.zero();
    double share(String m) {
      final t = byMethod[m]?.total ?? zero;
      return s.netSales.isPositive && t.isPositive
          ? t.agorot / s.netSales.agorot
          : 0;
    }

    String percent(String m) => '${(share(m) * 100).toStringAsFixed(1)}%';
    final collected = received.values.fold(zero, (a, r) => a + r.debts);
    final tables = <ReportTable>[
      ReportTable(
        title: 'حسب طريقة الدفع',
        columns: const [
          ReportColumn('الطريقة', flex: 3),
          ReportColumn('الفواتير', numeric: true),
          ReportColumn('المبيعات ₪', numeric: true, flex: 3),
          ReportColumn('النسبة', numeric: true),
          ReportColumn('ديون محصّلة ₪', numeric: true, flex: 3),
          ReportColumn('الواصل ₪', numeric: true, flex: 3),
        ],
        rows: [
          for (final m in methods)
            [
              methodLabel(m),
              '${byMethod[m]?.count ?? 0}',
              amountCell(byMethod[m]?.total ?? zero),
              percent(m),
              amountCell(received[m]?.debts ?? zero),
              amountCell(received[m]?.total ?? zero),
            ],
        ],
        footer: [
          'المجموع',
          '${s.sales.count}',
          amountCell(s.netSales),
          '',
          amountCell(collected),
          amountCell(received.values.fold(zero, (a, r) => a + r.total)),
        ],
      ),
    ];

    tables.add(await _salesByEmployee(p));

    if (!p.isSingleDay) {
      // عمود لكل طريقة مستخدمة، لمقارنتها بكشف البنك أو المحفظة يومًا بيوم.
      final used = [
        for (final m in methods)
          if (byMethod.containsKey(m)) m,
      ];
      final buckets = _buckets(p);
      final rows = <List<String>>[];
      var count = 0;
      for (final (label, from, to) in buckets) {
        final d = await periodSales(db, from, to);
        if (d.isEmpty) continue;
        count += d.count;
        rows.add([
          label,
          '${d.count}',
          amountCell(d.total),
          for (final m in used) amountCell(d.methods[m]?.total ?? zero),
        ]);
      }
      // محسوبة في يومها، ومبلغها مطروح يوم إلغائها.
      if (count > s.sales.count) {
        rows.add([
          'أُلغيت بعد يومها',
          '-${count - s.sales.count}',
          for (var i = 0; i <= used.length; i++) amountCell(zero),
        ]);
      }
      tables.add(
        ReportTable(
          title: buckets.length > 1 && buckets.first.$1.length == 7
              ? 'حسب الشهر'
              : 'حسب اليوم',
          columns: [
            const ReportColumn('التاريخ', flex: 3),
            const ReportColumn('الفواتير', numeric: true),
            const ReportColumn('الصافي ₪', numeric: true, flex: 3),
            for (final m in used)
              ReportColumn('${methodLabel(m)} ₪', numeric: true, flex: 3),
          ],
          rows: rows,
          footer: [
            'الإجمالي',
            '${s.sales.count}',
            amountCell(s.netSales),
            for (final m in used) amountCell(byMethod[m]!.total),
          ],
        ),
      );
    }

    final invoices = await sales
        .watchBetween(p.fromMs, p.toMs, withVoids: true)
        .first;
    // المبلغ كما يدخل في الصافي، فمجموع العمود هو صافي المبيعات.
    List<String> row(InvoiceSummary i) {
      final amount = i.countedIn(p.fromMs, p.toMs);
      final at = amount.isNegative ? i.voidedAt! : i.invoice.createdAt;
      return [
        i.invoice.invoiceNo,
        p.isSingleDay ? timeOf(at) : dateTimeOf(at),
        i.sellerName ?? unknownUser,
        i.customerName ?? '—',
        methodLabel(i.invoice.paymentMethod),
        amountCell(amount),
        !i.voided
            ? 'مرحّلة'
            : amount.isNegative
            ? 'إلغاء فاتورة ${localDateOf(i.invoice.createdAt)}'
            : amount.isZero
            ? 'ملغاة (${amountCell(i.total)})'
            : 'أُلغيت ${localDateOf(i.voidedAt!)}',
      ];
    }

    final listed = invoices.take(maxListedInvoices).toList();
    tables.add(
      ReportTable(
        title: p.isSingleDay ? 'فواتير اليوم' : 'الفواتير',
        columns: [
          const ReportColumn('رقم الفاتورة', flex: 3),
          ReportColumn('الوقت', flex: p.isSingleDay ? 2 : 3),
          const ReportColumn('البائع', flex: 3),
          const ReportColumn('الزبون', flex: 3),
          const ReportColumn('الدفع'),
          const ReportColumn('المبلغ ₪', numeric: true),
          const ReportColumn('الحالة'),
        ],
        rows: [for (final i in listed.reversed) row(i)],
        footer: [
          listed.length < invoices.length ? 'مجموع كل الفواتير' : 'المجموع',
          '',
          '',
          '',
          '',
          amountCell(s.netSales),
          '',
        ],
        emptyText: p.isSingleDay
            ? 'لا توجد فواتير في هذا اليوم.'
            : 'لا توجد فواتير في هذه الفترة.',
      ),
    );

    return Report(
      title: 'تقرير المبيعات',
      subtitle: p.label,
      generatedAt: _now,
      shares: [
        for (final m in methods)
          ReportShare(
            method: m,
            amount: byMethod[m]?.total ?? zero,
            share: share(m),
            detail: [
              'الفواتير: ${byMethod[m]?.count ?? 0}',
              percent(m),
              if (!(received[m]?.debts ?? zero).isZero)
                'ديون محصّلة ${received[m]!.debts.format()}',
            ].join(' • '),
          ),
      ],
      summary: [
        ReportLine('عدد الفواتير', '${s.sales.count}'),
        if (s.sales.voided > 0)
          ReportLine('فواتير ملغاة (غير محسوبة)', '${s.sales.voided}'),
        ReportLine('إجمالي المبيعات قبل الخصم', s.sales.gross.format()),
        ReportLine('الخصومات', s.sales.discounts.format()),
        if (s.sales.earlierVoids > 0)
          ReportLine(
            'إلغاء فواتير سابقة (${s.sales.earlierVoids})',
            (-s.sales.earlierVoided).format(),
          ),
        ReportLine('صافي المبيعات', s.netSales.format(), emphasis: true),
        ReportLine('محصّل نقدًا', s.saleCash.format()),
        ReportLine('محصّل إلكترونيًا', s.saleElectronic.format()),
        ReportLine('مبيعات آجلة (غير محصّلة)', s.creditSales.format()),
        ReportLine(
          'تحصيلات ديون سابقة',
          (s.collectionsCash + s.collectionsElectronic).format(),
        ),
      ],
      tables: tables,
      notes: [
        if (invoices.length > listed.length)
          'القائمة تعرض آخر ${listed.length} فاتورة من ${invoices.length}؛ '
              'اختر فترة أقصر لعرض الباقي. المجاميع تشمل كل الفواتير.',
        'الفاتورة تُحسب يوم تسجيلها، والإلغاء يُطرح يوم الإلغاء. الفاتورة '
            'المحذوفة لا تُحسب أبدًا.',
        'تعديل فاتورة أو تسجيل فاتورة قديمة يُحسب في يوم البيع نفسه.',
        'هذه نفس أرقام شاشة «فواتير البيع» والرئيسية والصندوق.',
        'المبيعات الآجلة لا تدخل الصندوق حتى تُحصّل.',
        '«الواصل» = المبيعات بهذه الطريقة + الديون المحصّلة بها − المردود '
            'للزبائن. قارنه بكشف المحفظة أو البنك.',
      ],
    );
  }

  /// ما وصل فعلًا من الزبائن بكل طريقة (العكس يُنسب لغرض الدفعة الأصلية).
  Future<Map<String, ({Money debts, Money total})>> _receivedByMethod(
    int fromMs,
    int toMs,
  ) async {
    final rows = await db
        .customSelect(
          'SELECT m, SUM(amt) AS t, '
          "SUM(CASE WHEN purpose = 'debt_collection' THEN amt ELSE 0 END) AS d "
          'FROM (SELECT p.method AS m, COALESCE(o.purpose, p.purpose) AS purpose, '
          " CASE WHEN p.direction = 'in' THEN p.amount ELSE -p.amount END AS amt"
          ' FROM payments p LEFT JOIN payments o ON o.id = p.reverses_id'
          ' WHERE p.created_at >= ?1 AND p.created_at < ?2'
          ' AND NOT ${salePaymentHiddenSql('p')}) '
          "WHERE purpose IN ('sale', 'debt_collection') GROUP BY m",
          variables: [Variable.withInt(fromMs), Variable.withInt(toMs)],
        )
        .get();
    return {
      for (final r in rows)
        r.read<String>('m'): (
          debts: Money(r.read<int>('d')),
          total: Money(r.read<int>('t')),
        ),
    };
  }

  /// مبيعات كل موظف. الإلغاء يُطرح من البائع الأصلي يوم الإلغاء.
  Future<ReportTable> _salesByEmployee(ReportPeriod p) async {
    String sumOf(String cond) =>
        'COALESCE(SUM(CASE WHEN $cond THEN sg * total END), 0)';
    final rows = await db
        .customSelect(
          'SELECT ${userNameSql('x.created_by')} AS name, SUM(n) AS n, '
          'SUM(sg * total) AS t, '
          "${sumOf("payment_method = 'cash'")} AS cash, "
          "${sumOf("payment_method = 'credit'")} AS credit "
          'FROM ($periodSalesSql) x GROUP BY x.created_by '
          'HAVING SUM(n) <> 0 OR SUM(sg * total) <> 0 ORDER BY t DESC',
          variables: [Variable.withInt(p.fromMs), Variable.withInt(p.toMs)],
        )
        .get();
    var n = 0;
    var total = const Money.zero();
    var cash = const Money.zero();
    var credit = const Money.zero();
    final cells = <List<String>>[];
    for (final r in rows) {
      final t = Money(r.read<int>('t'));
      final c = Money(r.read<int>('cash'));
      final cr = Money(r.read<int>('credit'));
      n += r.read<int>('n');
      total += t;
      cash += c;
      credit += cr;
      cells.add([
        r.readNullable<String>('name') ?? unknownUser,
        '${r.read<int>('n')}',
        amountCell(t),
        amountCell(c),
        amountCell(t - c - cr),
        amountCell(cr),
      ]);
    }
    return ReportTable(
      title: 'حسب الموظف (البائع)',
      columns: const [
        ReportColumn('الموظف', flex: 4),
        ReportColumn('الفواتير', numeric: true),
        ReportColumn('الصافي ₪', numeric: true, flex: 3),
        ReportColumn('نقدًا ₪', numeric: true, flex: 3),
        ReportColumn('إلكتروني ₪', numeric: true, flex: 3),
        ReportColumn('آجل ₪', numeric: true, flex: 3),
      ],
      rows: cells,
      footer: [
        'الإجمالي',
        '$n',
        amountCell(total),
        amountCell(cash),
        amountCell(total - cash - credit),
        amountCell(credit),
      ],
    );
  }

  /// يقسم الفترة إلى أيام (حتى [maxDailyBuckets]) أو أشهر.
  List<(String, int, int)> _buckets(ReportPeriod p) {
    final out = <(String, int, int)>[];
    final start = DateTime.parse(p.fromDate);
    final end = DateTime.parse(p.toDate);
    if (p.dayCount <= maxDailyBuckets) {
      for (
        var d = start;
        !d.isAfter(end);
        d = DateTime(d.year, d.month, d.day + 1)
      ) {
        out.add((
          formatDate(d),
          d.millisecondsSinceEpoch,
          DateTime(d.year, d.month, d.day + 1).millisecondsSinceEpoch,
        ));
      }
    } else {
      var m = DateTime(start.year, start.month);
      while (!m.isAfter(end)) {
        final next = DateTime(m.year, m.month + 1);
        final from = m.isBefore(start) ? start : m;
        out.add((
          formatDate(m).substring(0, 7),
          from.millisecondsSinceEpoch,
          next.millisecondsSinceEpoch < p.toMs
              ? next.millisecondsSinceEpoch
              : p.toMs,
        ));
        m = next;
      }
    }
    return out;
  }

  // ───────────────────────── الأرباح ─────────────────────────

  Future<Report> profitReport(ReportPeriod p) async {
    final s = await cashbox.summary(p.fromMs, p.toMs);
    final items = await db
        .customSelect(
          'SELECT m.trade_name AS n, m.unit, m.pack_units, m.category AS cat, '
          'SUM(x.sg * l.qty) AS q, SUM(x.sg * l.line_total) AS sales, '
          'SUM(x.sg * ${lineCostSql('l')}) AS cost FROM ($periodSalesSql) x '
          'JOIN sales_invoice_lines l ON l.invoice_id = x.id '
          'JOIN medicines m ON m.id = l.medicine_id '
          'GROUP BY l.medicine_id HAVING q <> 0 OR sales <> 0 OR cost <> 0 '
          'ORDER BY (sales - cost) DESC, m.trade_name',
          variables: [Variable.withInt(p.fromMs), Variable.withInt(p.toMs)],
        )
        .get();

    var qty = 0;
    var sales = const Money.zero();
    var cost = const Money.zero();
    final rows = <List<String>>[];
    // مبيعات وتكلفة كل تصنيف رئيسي، وما لم يُصنّف في سطر وحده.
    final byCategory = <String, (Money, Money)>{};
    for (final r in items) {
      final q = r.read<int>('q');
      final sa = Money(r.read<int>('sales'));
      final c = Money(r.read<int>('cost'));
      qty += q;
      sales += sa;
      cost += c;
      final cat =
          MedicineCategory.parse(r.readNullable<String>('cat'))?.mainLabel ??
          _noCategory;
      final (cs, cc) =
          byCategory[cat] ?? (const Money.zero(), const Money.zero());
      byCategory[cat] = (cs + sa, cc + c);
      rows.add([
        r.read<String>('n'),
        _qtyCell(r, q),
        amountCell(sa),
        amountCell(c),
        amountCell(sa - c),
      ]);
    }
    final categoryRows = [
      for (final e
          in byCategory.entries.toList()..sort(
            (a, b) =>
                (b.value.$1 - b.value.$2).compareTo(a.value.$1 - a.value.$2),
          ))
        [
          e.key,
          amountCell(e.value.$1),
          amountCell(e.value.$2),
          amountCell(e.value.$1 - e.value.$2),
        ],
    ];
    // الفرق بين مجموع الأسطر وصافي الفواتير هو خصم الفاتورة كلها.
    final discounts = sales - s.netSales;
    if (!discounts.isZero) {
      sales = s.netSales;
      rows.add([
        'خصومات الفواتير',
        '',
        amountCell(-discounts),
        '',
        amountCell(-discounts),
      ]);
      categoryRows.add([
        'خصومات الفواتير',
        amountCell(-discounts),
        '',
        amountCell(-discounts),
      ]);
    }

    return Report(
      title: 'تقرير الأرباح',
      subtitle: p.label,
      generatedAt: _now,
      summary: [
        ReportLine('صافي المبيعات', s.netSales.format()),
        ReportLine('تكلفة البضاعة المباعة', s.cogs.format()),
        ReportLine('مجمل الربح', s.grossProfit.format(), emphasis: true),
        ReportLine('هامش الربح', percent(s.grossProfit, s.netSales)),
        ReportLine('المصروفات', s.expenses.format()),
        ReportLine('الرواتب (المستحقات − الخصومات)', s.salaries.format()),
        ReportLine('التالف والمنتهي (المسجل تلفًا)', s.damage.format()),
        ReportLine('صافي الربح', s.netProfit.format(), emphasis: true),
      ],
      tables: [
        if (byCategory.keys.any((k) => k != _noCategory))
          ReportTable(
            title: 'ربح التصنيفات',
            columns: const [
              ReportColumn('التصنيف', flex: 5),
              ReportColumn('المبيعات ₪', numeric: true, flex: 3),
              ReportColumn('التكلفة ₪', numeric: true, flex: 3),
              ReportColumn('الربح ₪', numeric: true, flex: 3),
            ],
            rows: categoryRows,
            footer: [
              'الإجمالي',
              amountCell(sales),
              amountCell(cost),
              amountCell(sales - cost),
            ],
          ),
        ReportTable(
          title: 'ربح الأصناف',
          columns: const [
            ReportColumn('الصنف', flex: 4),
            ReportColumn('الكمية', numeric: true),
            ReportColumn('المبيعات ₪', numeric: true, flex: 3),
            ReportColumn('التكلفة ₪', numeric: true, flex: 3),
            ReportColumn('الربح ₪', numeric: true, flex: 3),
          ],
          rows: rows,
          footer: [
            'الإجمالي',
            '$qty',
            amountCell(sales),
            amountCell(cost),
            amountCell(sales - cost),
          ],
        ),
      ],
      notes: [
        'التكلفة هي سعر شراء التشغيلة التي صُرفت فعلًا لكل فاتورة.',
        if (!discounts.isZero)
          'ربح كل صنف قبل خصومات الفواتير، والخصومات في سطر وحدها.',
        'الدواء المنتهي يُخصم من الربح يوم تسجيله «تلف» من شاشة الصنف.',
        'السلف ودفعات الرواتب حركات نقدية وليست مصروفًا إضافيًا؛ '
            'المصروف هو الراتب المستحق.',
      ],
    );
  }

  // ───────────────────────── المخزون ─────────────────────────

  /// المخزون كاملًا مع الباركود والأسعار. كل كمية تُقيّم بسعر بيعها هي،
  /// فدواء له سعر قديم وجديد يُحسب بالسعرين.
  Future<Report> inventoryReport() async {
    final today = clock.todayLocal();
    final meds =
        await (db.select(db.medicines)
              ..where((t) => t.archived.equals(false))
              ..orderBy([(t) => OrderingTerm.asc(t.tradeName)]))
            .get();
    final byMed = <String, List<BatchStock>>{};
    for (final b in await MedicinesRepo(db, clock: clock).allBatches()) {
      byMed.putIfAbsent(b.medicineId, () => []).add(b);
    }

    var okCost = const Money.zero();
    var expCost = const Money.zero();
    var saleValue = const Money.zero();
    var low = 0;
    final table = <List<String>>[];
    for (final m in meds) {
      final all = byMed[m.id] ?? const <BatchStock>[];
      final ok = all.where((b) => b.expiryDate.compareTo(today) >= 0).toList();
      final expired = all.where(
        (b) => b.expiryDate.compareTo(today) < 0 && b.qty > 0,
      );
      final q = ok.fold(0, (a, b) => a + b.qty);
      final oc = ok
          .where((b) => b.qty > 0)
          .fold(const Money.zero(), (a, b) => a + b.unitCost.times(b.qty));
      final groups = priceGroups(m, ok);
      final sv = q > 0
          ? groups.fold(
              const Money.zero(),
              (a, g) => a + saleValueOf(g.qty, g.units),
            )
          : const Money.zero();
      okCost += oc;
      expCost += expired.fold(
        const Money.zero(),
        (a, b) => a + b.unitCost.times(b.qty),
      );
      saleValue += sv;
      final isLow = m.minStock > 0 && q <= m.minStock;
      if (isLow) low++;
      final expQty = expired.fold(0, (a, b) => a + b.qty);
      final units = m.saleUnits;
      table.add([
        m.tradeName,
        m.barcode ?? '',
        describeQty(q, units),
        expQty == 0 ? '0' : describeQty(expQty, units),
        m.minStock > 0 ? describeQty(m.minStock, units) : '—',
        units.last.name,
        {
          for (final u in [
            if (groups.isEmpty) units else ...groups.map((g) => g.units),
          ])
            amountCell(u.last.price),
        }.join(' / '),
        amountCell(oc),
        amountCell(sv),
        q < 0 ? 'سالب: يحتاج تسوية' : (isLow ? 'ناقص' : ''),
      ]);
    }

    return Report(
      title: 'تقرير المخزون',
      subtitle: 'حتى $today',
      generatedAt: _now,
      summary: [
        ReportLine('عدد الأصناف', '${meds.length}'),
        ReportLine('أصناف تحت الحد الأدنى', '$low'),
        ReportLine('تكلفة المخزون الصالح', okCost.format(), emphasis: true),
        ReportLine('قيمته بسعر البيع', saleValue.format()),
        ReportLine('تكلفة المخزون المنتهي', expCost.format()),
      ],
      tables: [
        ReportTable(
          title: 'الأصناف',
          columns: const [
            ReportColumn('الصنف', flex: 5),
            ReportColumn('الباركود', flex: 4),
            ReportColumn('صالح', numeric: true, flex: 3),
            ReportColumn('منتهي', numeric: true),
            ReportColumn('الحد الأدنى', numeric: true),
            ReportColumn('الوحدة'),
            ReportColumn('سعر البيع ₪', numeric: true, flex: 3),
            ReportColumn('التكلفة ₪', numeric: true, flex: 3),
            ReportColumn('بسعر البيع ₪', numeric: true, flex: 3),
            ReportColumn('ملاحظة'),
          ],
          rows: table,
          footer: [
            'الإجمالي',
            '',
            '',
            '',
            '',
            '',
            '',
            amountCell(okCost),
            amountCell(saleValue),
            '',
          ],
          emptyText: 'لا توجد أصناف.',
        ),
      ],
      notes: const [
        'التكلفة محسوبة من سعر شراء كل تشغيلة متوفرة.',
        'سعر البيع للوحدة المكتوبة، والدواء الذي له سعران يظهران معًا.',
      ],
    );
  }

  /// كمية كل صنف في نهاية آخر يوم من [p]، أو أول كمية سُجلت له إن كانت
  /// [p] فارغة، مقابل الكمية الآن.
  ///
  /// الكمية القديمة تُحوّل للوحدة الحالية: علب صار الصنف بعدها بالحبة تظهر
  /// علبًا كما كانت، ولا تُقارن علب بحبات.
  Future<Report> stockAtReport(ReportPeriod? p) async {
    final first = p == null;
    final meds =
        await (db.select(db.medicines)
              ..where((t) => t.archived.equals(false))
              ..orderBy([(t) => OrderingTerm.asc(t.tradeName)]))
            .get();
    final now = <String, int>{};
    for (final b in await MedicinesRepo(db, clock: clock).allBatches()) {
      now[b.medicineId] = (now[b.medicineId] ?? 0) + b.qty;
    }

    // الكمية القديمة لكل تشغيلة، بوحدتها هي.
    final old = <String, Map<String, int>>{};
    final firstDay = <String, String>{};
    void add(String med, String batch, int qty) {
      final m = old.putIfAbsent(med, () => {});
      m[batch] = (m[batch] ?? 0) + qty;
    }

    if (first) {
      // يوم أول رصيد افتتاحي للصنف. ما دخل بفاتورة شراء: أول شراء.
      final rows =
          await (db.select(db.stockMovements)
                ..where((t) => t.type.isIn(const ['opening', 'purchase']))
                ..orderBy([
                  (t) => OrderingTerm.asc(t.type),
                  (t) => OrderingTerm.asc(t.createdAt),
                ]))
              .get();
      // نسخة قبل التعديل من فاتورة شراء لا تُعد مع الجديدة.
      final reversed = {
        for (final r in await (db.select(
          db.stockMovements,
        )..where((t) => t.reversesId.isNotNull())).get())
          r.reversesId,
      };
      final kind = <String, String>{};
      for (final r in rows) {
        if (reversed.contains(r.id)) continue;
        final day = localDateOf(r.createdAt);
        if (kind.putIfAbsent(r.medicineId, () => r.type) != r.type) continue;
        if (firstDay.putIfAbsent(r.medicineId, () => day) != day) continue;
        add(r.medicineId, r.batchId, r.qtyDelta);
      }
    } else {
      final rows = await db
          .customSelect(
            'SELECT medicine_id, batch_id, SUM(qty_delta) AS q '
            'FROM stock_movements WHERE created_at < ? '
            'GROUP BY medicine_id, batch_id HAVING q <> 0',
            variables: [Variable<int>(p.toMs)],
          )
          .get();
      for (final r in rows) {
        add(
          r.read<String>('medicine_id'),
          r.read<String>('batch_id'),
          r.read<int>('q'),
        );
      }
    }

    // التحويل يلزم فقط لصنف تغيّر تقسيمه.
    final split = {
      for (final r
          in await db
              .customSelect(
                'SELECT DISTINCT entity_id FROM audit_log '
                "WHERE action = 'medicine_split_box'",
              )
              .get())
        r.read<String?>('entity_id'),
    };
    final stock = StockService(db, clock: clock);

    var less = 0;
    var gone = 0;
    final table = <List<String>>[];
    for (final m in meds) {
      final batches = old[m.id];
      if (first && batches == null) continue;
      var was = 0;
      for (final e in (batches ?? const <String, int>{}).entries) {
        was += split.contains(m.id) && e.value > 0
            ? (await stock.pathOf(e.key)).convert(e.value)
            : e.value;
      }
      final q = now[m.id] ?? 0;
      final diff = q - was;
      if (diff < 0) less++;
      if (was > 0 && q <= 0) gone++;
      final units = m.saleUnits;
      table.add([
        m.tradeName,
        describeQty(was, units),
        describeQty(q, units),
        diff == 0
            ? '—'
            : '${diff < 0 ? 'نقص' : 'زاد'} ${describeQty(diff.abs(), units)}',
        if (first) firstDay[m.id]!,
      ]);
    }

    return Report(
      title: 'تقرير المخزون بتاريخ',
      subtitle: first ? 'أول كمية مسجلة' : 'نهاية يوم ${p.toDate}',
      generatedAt: _now,
      summary: [
        ReportLine('عدد الأصناف', '${table.length}'),
        ReportLine('أصناف نقصت', '$less'),
        ReportLine('أصناف خلصت', '$gone'),
      ],
      tables: [
        ReportTable(
          title: 'الأصناف',
          columns: [
            const ReportColumn('الصنف', flex: 5),
            ReportColumn(
              first ? 'أول كمية' : 'الكمية وقتها',
              numeric: true,
              flex: 3,
            ),
            const ReportColumn('الكمية الآن', numeric: true, flex: 3),
            const ReportColumn('الفرق', numeric: true, flex: 3),
            if (first) const ReportColumn('التاريخ', flex: 3),
          ],
          rows: table,
          emptyText: 'لا توجد أصناف.',
        ),
      ],
      notes: [
        first
            ? 'أول كمية: ما أُدخل للصنف في أول يوم، قبل البيع. '
                  'ما دخل بفاتورة شراء فقط تظهر أول كمية اشتُريت منه.'
            : 'الكمية في نهاية اليوم، بعد بيع ذلك اليوم.',
        'تشمل المنتهي ما دام في المخزون.',
        'صنف تغيّر تقسيمه تظهر كميته القديمة بالتقسيم الحالي.',
      ],
    );
  }

  Future<Report> nearExpiryReport({int days = defaultNearExpiryDays}) async {
    final today = clock.todayLocal();
    final until = addDays(today, days);
    final rows = await _batchRows(
      'v.expiry_date >= ?1 AND v.expiry_date <= ?2',
      [today, until],
    );
    var cost = const Money.zero();
    var qty = 0;
    final table = <List<String>>[];
    for (final b in rows) {
      cost += b.cost;
      qty += b.qty;
      table.add([
        b.name,
        b.batchNo,
        b.expiry,
        '${daysInclusive(today, b.expiry) - 1}',
        b.qtyText,
        amountCell(b.cost),
      ]);
    }
    return Report(
      title: 'الأدوية القريبة من الانتهاء',
      subtitle: 'خلال $days يومًا (حتى $until)',
      generatedAt: _now,
      summary: [
        ReportLine('عدد التشغيلات', '${rows.length}'),
        ReportLine('الكمية', '$qty'),
        ReportLine('تكلفتها', cost.format(), emphasis: true),
      ],
      tables: [
        ReportTable(
          title: 'التشغيلات (الأقرب انتهاءً أولًا)',
          columns: const [
            ReportColumn('الصنف', flex: 4),
            ReportColumn('التشغيلة', flex: 3),
            ReportColumn('الانتهاء', flex: 3),
            ReportColumn('أيام متبقية', numeric: true),
            ReportColumn('الكمية', numeric: true),
            ReportColumn('التكلفة ₪', numeric: true, flex: 3),
          ],
          rows: table,
          footer: ['الإجمالي', '', '', '', '$qty', amountCell(cost)],
          emptyText: 'لا توجد تشغيلات قريبة من الانتهاء.',
        ),
      ],
      notes: const ['البيع يصرف هذه التشغيلات أولًا تلقائيًا (FEFO).'],
    );
  }

  Future<Report> expiredReport() async {
    final today = clock.todayLocal();
    final rows = await _batchRows('v.expiry_date < ?1', [today]);
    var cost = const Money.zero();
    var qty = 0;
    final table = <List<String>>[];
    for (final b in rows) {
      cost += b.cost;
      qty += b.qty;
      table.add([b.name, b.batchNo, b.expiry, b.qtyText, amountCell(b.cost)]);
    }
    return Report(
      title: 'الأدوية المنتهية',
      subtitle: 'حتى $today',
      generatedAt: _now,
      summary: [
        ReportLine('عدد التشغيلات', '${rows.length}'),
        ReportLine('الكمية', '$qty'),
        ReportLine('تكلفتها', cost.format(), emphasis: true),
      ],
      tables: [
        ReportTable(
          title: 'التشغيلات المنتهية في المخزون',
          columns: const [
            ReportColumn('الصنف', flex: 4),
            ReportColumn('التشغيلة', flex: 3),
            ReportColumn('انتهت في', flex: 3),
            ReportColumn('الكمية', numeric: true),
            ReportColumn('التكلفة ₪', numeric: true, flex: 3),
          ],
          rows: table,
          footer: ['الإجمالي', '', '', '$qty', amountCell(cost)],
          emptyText: 'لا توجد أدوية منتهية في المخزون.',
        ),
      ],
      notes: const [
        'البيع يمنعها تلقائيًا. لإخراجها من المخزون سجّل «تلف» من شاشة الصنف.',
      ],
    );
  }

  static String _qtyCell(QueryRow r, int q) => baseQtyLabel(
    q,
    r.readNullable<String>('unit'),
    r.readNullable<String>('pack_units'),
  );

  Future<List<_BatchRow>> _batchRows(String where, List<String> args) async {
    final rows = await db
        .customSelect(
          'SELECT m.trade_name AS n, m.unit, m.pack_units, v.batch_no, v.expiry_date, v.qty, '
          '${batchCostSql('v.batch_id', 'v.unit_cost')} AS unit_cost '
          'FROM v_batch_stock v JOIN medicines m ON m.id = v.medicine_id '
          'WHERE m.archived = 0 AND v.qty > 0 AND $where '
          'ORDER BY v.expiry_date, m.trade_name',
          variables: [for (final a in args) Variable.withString(a)],
        )
        .get();
    return [
      for (final r in rows)
        _BatchRow(
          r.read<String>('n'),
          r.read<String>('batch_no'),
          r.read<String>('expiry_date'),
          r.read<int>('qty'),
          Money(r.read<int>('unit_cost')).times(r.read<int>('qty')),
          _qtyCell(r, r.read<int>('qty')),
        ),
    ];
  }

  // ───────────────────────── الديون والكشوف ─────────────────────────

  Future<Report> debtsReport() async {
    final cs = (await customers.watchAll(onlyWithDebt: true).first)
        .where((c) => !c.balance.isZero)
        .toList();
    final ss = (await suppliers.watchAll().first)
        .where((s) => !s.balance.isZero)
        .toList();
    var cTotal = const Money.zero();
    var sTotal = const Money.zero();
    for (final c in cs) {
      cTotal += c.balance;
    }
    for (final s in ss) {
      sTotal += s.balance;
    }
    return Report(
      title: 'تقرير الديون',
      subtitle: 'حتى ${clock.todayLocal()}',
      generatedAt: _now,
      summary: [
        ReportLine('ديون الزبائن (لنا)', cTotal.format(), emphasis: true),
        ReportLine(
          'عدد الزبائن المدينين',
          '${cs.where((c) => c.balance.isPositive).length}',
        ),
        ReportLine('مستحقات الموردين (علينا)', sTotal.format(), emphasis: true),
      ],
      tables: [
        ReportTable(
          title: 'الزبائن',
          columns: const [
            ReportColumn('الزبون', flex: 4),
            ReportColumn('الهاتف', flex: 3),
            ReportColumn('الرصيد ₪', numeric: true, flex: 3),
          ],
          rows: [
            for (final c in cs)
              [c.customer.name, c.customer.phone ?? '—', amountCell(c.balance)],
          ],
          footer: ['الإجمالي', '', amountCell(cTotal)],
          emptyText: 'لا توجد ديون على الزبائن.',
        ),
        ReportTable(
          title: 'الموردون',
          columns: const [
            ReportColumn('المورد', flex: 4),
            ReportColumn('الهاتف', flex: 3),
            ReportColumn('المستحق ₪', numeric: true, flex: 3),
          ],
          rows: [
            for (final s in ss)
              [s.supplier.name, s.supplier.phone ?? '—', amountCell(s.balance)],
          ],
          footer: ['الإجمالي', '', amountCell(sTotal)],
          emptyText: 'لا توجد مستحقات للموردين.',
        ),
      ],
      notes: const ['الرصيد السالب يعني أن الطرف الآخر له رصيد عندنا.'],
    );
  }

  Future<Report> customerStatement(String customerId) async {
    final c = await customers.get(customerId);
    final entries = await customers.statement(customerId);
    final balance = await customers.balance(customerId);
    return _statement(
      title: 'كشف حساب زبون',
      name: c.name,
      phone: c.phone,
      entries: entries,
      balance: balance,
      debitTitle: 'عليه ₪',
      creditTitle: 'دفع ₪',
      debitTotalLabel: 'مجموع الفواتير الآجلة',
      creditTotalLabel: 'مجموع المدفوع',
      balanceLabel: 'الرصيد المستحق على الزبون',
    );
  }

  Future<Report> supplierStatement(String supplierId) async {
    final s = await suppliers.get(supplierId);
    final entries = await suppliers.statement(supplierId);
    final balance = await suppliers.balance(supplierId);
    return _statement(
      title: 'كشف حساب مورد',
      name: s.name,
      phone: s.phone,
      entries: entries,
      balance: balance,
      debitTitle: 'مشتريات ₪',
      creditTitle: 'مدفوع ₪',
      debitTotalLabel: 'مجموع المشتريات',
      creditTotalLabel: 'مجموع المدفوع',
      balanceLabel: 'المستحق للمورد',
    );
  }

  Report _statement({
    required String title,
    required String name,
    required String? phone,
    required List<StatementEntry> entries,
    required Money balance,
    required String debitTitle,
    required String creditTitle,
    required String debitTotalLabel,
    required String creditTotalLabel,
    required String balanceLabel,
  }) {
    var debit = const Money.zero();
    var credit = const Money.zero();
    for (final e in entries) {
      debit += e.debit;
      credit += e.credit;
    }
    return Report(
      title: title,
      subtitle: name,
      generatedAt: _now,
      summary: [
        if (phone != null && phone.isNotEmpty) ReportLine('الهاتف', phone),
        ReportLine(debitTotalLabel, debit.format()),
        ReportLine(creditTotalLabel, credit.format()),
        ReportLine(balanceLabel, balance.format(), emphasis: true),
      ],
      tables: [
        ReportTable(
          title: 'الحركات',
          columns: [
            const ReportColumn('التاريخ', flex: 3),
            const ReportColumn('البيان', flex: 5),
            const ReportColumn('الموظف', flex: 3),
            ReportColumn(debitTitle, numeric: true, flex: 3),
            ReportColumn(creditTitle, numeric: true, flex: 3),
            const ReportColumn('الرصيد ₪', numeric: true, flex: 3),
          ],
          rows: [
            for (final e in entries)
              [
                dateTimeOf(e.at),
                e.description,
                e.byName ?? unknownUser,
                e.debit.isZero ? '' : amountCell(e.debit),
                e.credit.isZero ? '' : amountCell(e.credit),
                amountCell(e.balance),
              ],
          ],
          footer: [
            'الإجمالي',
            '',
            '',
            amountCell(debit),
            amountCell(credit),
            amountCell(balance),
          ],
          emptyText: 'لا توجد حركات.',
        ),
      ],
    );
  }

  // ───────────────────────── المصروفات ─────────────────────────

  Future<Report> expensesReport(ReportPeriod p) async {
    final byCat = await expensesSvc
        .watchTotalsByCategory(p.fromDate, p.toDate)
        .first;
    final items = await expensesSvc.watchBetween(p.fromDate, p.toDate).first;
    var total = const Money.zero();
    for (final v in byCat.values) {
      total += v;
    }
    return Report(
      title: 'تقرير المصروفات',
      subtitle: p.label,
      generatedAt: _now,
      summary: [
        ReportLine('إجمالي المصروفات', total.format(), emphasis: true),
        ReportLine('عدد القيود', '${items.where((e) => !e.reversed).length}'),
      ],
      tables: [
        ReportTable(
          title: 'حسب التصنيف',
          columns: const [
            ReportColumn('التصنيف', flex: 4),
            ReportColumn('المبلغ ₪', numeric: true, flex: 3),
            ReportColumn('النسبة', numeric: true),
          ],
          rows: [
            for (final e in byCat.entries)
              [e.key, amountCell(e.value), percent(e.value, total)],
          ],
          footer: ['الإجمالي', amountCell(total), total.isZero ? '' : '100%'],
          emptyText: 'لا توجد مصروفات في هذه الفترة.',
        ),
        ReportTable(
          title: 'التفاصيل',
          columns: const [
            ReportColumn('التاريخ', flex: 3),
            ReportColumn('التصنيف', flex: 3),
            ReportColumn('البيان', flex: 4),
            ReportColumn('الموظف', flex: 3),
            ReportColumn('الدفع'),
            ReportColumn('المبلغ ₪', numeric: true, flex: 3),
          ],
          rows: [
            for (final e in items.reversed)
              [
                e.expense.expenseDate,
                e.categoryName,
                [
                  e.expense.description ?? '',
                  if (e.reversed) '(معكوس)',
                ].where((s) => s.isNotEmpty).join(' '),
                e.createdByName ?? unknownUser,
                e.method == null ? '—' : methodLabel(e.method!),
                amountCell(Money(e.expense.amount)),
              ],
          ],
          emptyText: 'لا توجد مصروفات في هذه الفترة.',
        ),
      ],
      notes: const [
        'المصروف المعكوس يظهر في التفاصيل ولا يدخل في الإجمالي.',
        'رواتب الموظفين المسجلين تظهر في تقرير الموظفين وليس هنا.',
      ],
    );
  }

  // ───────────────────────── الصندوق ─────────────────────────

  Future<Report> cashboxReport(ReportPeriod p) async {
    final opening = Money(
      (await db
              .customSelect(
                "SELECT COALESCE(SUM(CASE WHEN direction = 'in' THEN amount ELSE -amount END), 0) AS b "
                "FROM payments p WHERE method = 'cash' AND created_at < ? "
                'AND NOT ${salePaymentHiddenSql('p')}',
                variables: [Variable.withInt(p.fromMs)],
              )
              .getSingle())
          .read<int>('b'),
    );
    final moves = (await cashbox.watchCashMovements(p.fromMs, p.toMs).first)
        .reversed
        .toList();
    var running = opening;
    var cashIn = const Money.zero();
    var cashOut = const Money.zero();
    final rows = <List<String>>[];
    for (final m in moves) {
      running += m.signedAmount;
      if (m.signedAmount.isPositive) {
        cashIn += m.signedAmount;
      } else {
        cashOut -= m.signedAmount;
      }
      rows.add([
        p.isSingleDay
            ? timeOf(m.payment.createdAt)
            : dateTimeOf(m.payment.createdAt),
        m.description,
        m.createdByName ?? unknownUser,
        m.signedAmount.isPositive ? amountCell(m.signedAmount) : '',
        m.signedAmount.isNegative ? amountCell(-m.signedAmount) : '',
        amountCell(running),
      ]);
    }

    final el = await db
        .customSelect(
          "SELECT method AS m, SUM(CASE WHEN direction = 'in' THEN amount ELSE 0 END) AS i, "
          "SUM(CASE WHEN direction = 'out' THEN amount ELSE 0 END) AS o FROM payments p "
          "WHERE method <> 'cash' AND created_at >= ? AND created_at < ? "
          'AND NOT ${salePaymentHiddenSql('p')} '
          'GROUP BY method ORDER BY method',
          variables: [Variable.withInt(p.fromMs), Variable.withInt(p.toMs)],
        )
        .get();

    return Report(
      title: 'تقرير الصندوق',
      subtitle: p.label,
      generatedAt: _now,
      summary: [
        ReportLine('رصيد بداية الفترة', opening.format()),
        ReportLine('مقبوضات نقدية', cashIn.format()),
        ReportLine('مدفوعات نقدية', cashOut.format()),
        ReportLine('رصيد نهاية الفترة', running.format(), emphasis: true),
      ],
      tables: [
        ReportTable(
          title: 'حركة النقد',
          columns: const [
            ReportColumn('الوقت', flex: 3),
            ReportColumn('البيان', flex: 5),
            ReportColumn('الموظف', flex: 3),
            ReportColumn('وارد ₪', numeric: true, flex: 3),
            ReportColumn('صادر ₪', numeric: true, flex: 3),
            ReportColumn('الرصيد ₪', numeric: true, flex: 3),
          ],
          rows: rows,
          footer: [
            'الإجمالي',
            '',
            '',
            amountCell(cashIn),
            amountCell(cashOut),
            amountCell(running),
          ],
          emptyText: 'لا توجد حركة نقدية في هذه الفترة.',
        ),
        ReportTable(
          title: 'الدفعات الإلكترونية (لا تدخل الصندوق النقدي)',
          columns: const [
            ReportColumn('الطريقة', flex: 3),
            ReportColumn('وارد ₪', numeric: true, flex: 3),
            ReportColumn('صادر ₪', numeric: true, flex: 3),
            ReportColumn('الصافي ₪', numeric: true, flex: 3),
          ],
          rows: [
            for (final r in el)
              [
                methodLabel(r.read<String>('m')),
                amountCell(Money(r.read<int>('i'))),
                amountCell(Money(r.read<int>('o'))),
                amountCell(Money(r.read<int>('i') - r.read<int>('o'))),
              ],
          ],
          emptyText: 'لا توجد دفعات إلكترونية في هذه الفترة.',
        ),
      ],
    );
  }

  // ───────────────────────── الموظفون ─────────────────────────

  Future<Report> employeesReport(ReportPeriod p) async {
    String sumOf(String type) =>
        "COALESCE(SUM(CASE WHEN COALESCE(o.type, l.type) = '$type' THEN "
        "(CASE WHEN l.type = 'reversal' THEN -l.amount ELSE l.amount END) END), 0)";
    final rows = await db
        .customSelect(
          'SELECT e.id, e.name, e.archived, ${sumOf('earning')} AS earned, '
          '${sumOf('deduction')} AS deducted, ${sumOf('advance')} AS advanced, '
          '${sumOf('payment')} AS paid, COUNT(l.id) AS n '
          'FROM employees e '
          'LEFT JOIN employee_ledger l ON l.employee_id = e.id '
          ' AND l.created_at >= ?1 AND l.created_at < ?2 '
          'LEFT JOIN employee_ledger o ON o.id = l.reverses_id '
          'GROUP BY e.id HAVING e.archived = 0 OR n > 0 ORDER BY e.name',
          variables: [Variable.withInt(p.fromMs), Variable.withInt(p.toMs)],
        )
        .get();
    final current = {
      for (final s in await employeesSvc.watchAll(includeArchived: true).first)
        s.employee.id: s,
    };

    var earned = const Money.zero();
    var deducted = const Money.zero();
    var advanced = const Money.zero();
    var paid = const Money.zero();
    var balance = const Money.zero();
    final table = <List<String>>[];
    for (final r in rows) {
      final e = Money(r.read<int>('earned'));
      final d = Money(r.read<int>('deducted'));
      final a = Money(r.read<int>('advanced'));
      final pd = Money(r.read<int>('paid'));
      final s = current[r.read<String>('id')];
      final b = s?.balance ?? const Money.zero();
      earned += e;
      deducted += d;
      advanced += a;
      paid += pd;
      balance += b;
      table.add([
        r.read<String>('name'),
        s?.payType == null
            ? '—'
            : '${payTypeLabels[s!.payType] ?? s.payType} ${amountCell(s.rate)}',
        amountCell(e),
        amountCell(d),
        amountCell(a),
        amountCell(pd),
        amountCell(b),
      ]);
    }

    return Report(
      title: 'تقرير الموظفين والرواتب',
      subtitle: p.label,
      generatedAt: _now,
      summary: [
        ReportLine('الاستحقاقات والمكافآت', earned.format()),
        ReportLine('الخصومات', deducted.format()),
        ReportLine(
          'تكلفة الرواتب في الفترة',
          (earned - deducted).format(),
          emphasis: true,
        ),
        ReportLine('السلف المصروفة', advanced.format()),
        ReportLine('الرواتب المدفوعة', paid.format()),
        ReportLine('أرصدة الموظفين الحالية', balance.format()),
      ],
      tables: [
        ReportTable(
          title: 'الموظفون',
          columns: const [
            ReportColumn('الموظف', flex: 4),
            ReportColumn('الأجر الحالي', flex: 3),
            ReportColumn('استحقاق ₪', numeric: true, flex: 3),
            ReportColumn('خصم ₪', numeric: true, flex: 3),
            ReportColumn('سلف ₪', numeric: true, flex: 3),
            ReportColumn('مدفوع ₪', numeric: true, flex: 3),
            ReportColumn('الرصيد الآن ₪', numeric: true, flex: 3),
          ],
          rows: table,
          footer: [
            'الإجمالي',
            '',
            amountCell(earned),
            amountCell(deducted),
            amountCell(advanced),
            amountCell(paid),
            amountCell(balance),
          ],
          emptyText: 'لا يوجد موظفون.',
        ),
      ],
      notes: const [
        'الرصيد الآن = ما تبقى للموظف حتى اليوم (سالب = عليه للصيدلية، مثل سلفة أكبر من المستحق).',
        'العكوس تُطرح بتاريخ تسجيلها.',
      ],
    );
  }
}

class _BatchRow {
  const _BatchRow(
    this.name,
    this.batchNo,
    this.expiry,
    this.qty,
    this.cost,
    this.qtyText,
  );
  final String qtyText;
  final String name;
  final String batchNo;
  final String expiry;
  final int qty;
  final Money cost;
}

/// نسبة مئوية بخانة عشرية واحدة بحساب صحيح (بدون double).
String percent(Money part, Money whole) {
  if (whole.isZero) return '—';
  final den = whole.agorot.abs();
  final a = (part.agorot.abs() * 1000 + den ~/ 2) ~/ den;
  final neg = a != 0 && (part.agorot < 0) != (whole.agorot < 0);
  final s = a % 10 == 0 ? '${a ~/ 10}' : '${a ~/ 10}.${a % 10}';
  return '${neg ? '-' : ''}$s%';
}
