import 'package:drift/drift.dart';

import '../../core/clock.dart';
import '../../core/errors.dart';
import '../../core/ids.dart';
import '../../core/money.dart';
import '../../core/payment_methods.dart';
import '../../core/permissions.dart';
import '../../core/session.dart';
import '../db/database.dart';
import 'audit.dart';
import 'master_support.dart';
import 'user_names.dart';

/// رصيد الصندوق = صافي الحركات النقدية فقط (قبض − صرف، والعكوس تدخل
/// تلقائيًا لأن اتجاهها معاكس للأصل).
const cashBalanceSql =
    "SELECT COALESCE(SUM(CASE WHEN direction = 'in' THEN amount ELSE -amount END), 0) AS b "
    "FROM payments WHERE method = 'cash'";

Future<Money> cashBalance(AppDatabase db) async {
  final r = await db.customSelect(cashBalanceSql).getSingle();
  return Money(r.read<int>('b'));
}

/// سبب إلغاء النسخة القديمة من فاتورة بيع عند تعديلها.
const saleEditReason = 'تعديل الفاتورة (نسخة جديدة)';

/// يُستدعى داخل معاملة أي صرف نقدي: يرفض الصرف إذا كان أكبر من رصيد
/// الصندوق المسجل على هذا الجهاز.
Future<void> ensureCashAvailable(AppDatabase db, Money amount) async {
  if (!amount.isPositive) return;
  final bal = await cashBalance(db);
  if (amount > bal) {
    throw BusinessException(
      'رصيد الصندوق النقدي لا يكفي (المتوفر ${bal.format()}). '
      'سجّل رصيدًا افتتاحيًا أو إيداعًا من شاشة الصندوق، أو اختر طريقة دفع أخرى',
    );
  }
}

/// حركة واحدة في سجل الصندوق.
class CashMovement {
  const CashMovement({
    required this.payment,
    required this.signedAmount,
    required this.description,
    this.createdByName,
  });
  final Payment payment;

  /// الموظف الذي سجّل الحركة.
  final String? createdByName;

  /// موجب = دخل للصندوق، سالب = خرج.
  final Money signedAmount;
  final String description;
}

/// ملخص فترة: يفصل بين المبيعات والمحصّل والآجل والمصروفات والربح.
class PeriodSummary {
  const PeriodSummary({
    required this.invoiceCount,
    required this.voidCount,
    required this.grossSales,
    required this.discounts,
    required this.netSales,
    required this.creditSales,
    required this.saleCash,
    required this.saleElectronic,
    required this.collectionsCash,
    required this.collectionsElectronic,
    required this.cogs,
    required this.expenses,
    required this.salaries,
    required this.purchasesPaid,
    required this.cashIn,
    required this.cashOut,
  });

  /// فواتير أُنشئت في الفترة، وفواتير أُلغيت في الفترة.
  final int invoiceCount;
  final int voidCount;

  /// قبل الخصم.
  final Money grossSales;
  final Money discounts;

  /// إجمالي المبيعات (بعد الخصم) لكل الطرق، بما فيها الآجل.
  final Money netSales;

  /// مبيعات آجلة (غير محصّلة).
  final Money creditSales;

  /// المحصّل من المبيعات نقدًا / إلكترونيًا (بعد خصم المرتجع بالإلغاء).
  final Money saleCash;
  final Money saleElectronic;

  /// تحصيل ديون سابقة.
  final Money collectionsCash;
  final Money collectionsElectronic;

  /// تكلفة البضاعة المباعة.
  final Money cogs;

  /// المصروفات (بعد العكوس) حسب تاريخ المصروف.
  final Money expenses;

  /// استحقاقات الموظفين المحتسبة (بعد الخصومات والعكوس).
  final Money salaries;

  /// المدفوع للموردين (عند الشراء + دفعات لاحقة، بعد العكوس).
  final Money purchasesPaid;

  /// كل ما دخل وخرج من الصندوق النقدي في الفترة.
  final Money cashIn;
  final Money cashOut;

  Money get collectedTotal =>
      saleCash + saleElectronic + collectionsCash + collectionsElectronic;
  Money get grossProfit => netSales - cogs;
  Money get netProfit => grossProfit - expenses - salaries;
}

/// الصندوق: الرصيد، الإيداع والسحب، السجل، الملخص اليومي والشهري.
class CashboxService {
  CashboxService(this.db, {this.clock = const Clock()})
    : audit = AuditLogger(db, clock: clock);

  final AppDatabase db;
  final Clock clock;
  final AuditLogger audit;

  Stream<Money> watchCashBalance() => db
      .customSelect(cashBalanceSql, readsFrom: {db.payments})
      .watchSingle()
      .map((r) => Money(r.read<int>('b')));

  /// صافي كل طريقة دفع (النقدي والإلكتروني) منذ البداية.
  Stream<Map<String, Money>> watchBalancesByMethod() => db
      .customSelect(
        "SELECT method, SUM(CASE WHEN direction = 'in' THEN amount ELSE -amount END) AS b "
        'FROM payments GROUP BY method',
        readsFrom: {db.payments},
      )
      .watch()
      .map(
        (rows) => {
          for (final r in rows)
            r.read<String>('method'): Money(r.read<int>('b')),
        },
      );

  Future<bool> hasOpeningBalance() async {
    final r = await db
        .customSelect(
          "SELECT EXISTS (SELECT 1 FROM payments WHERE purpose = 'opening_balance') AS e",
        )
        .getSingle();
    return r.read<bool>('e');
  }

  /// رصيد افتتاحي (مرة واحدة)، أو إيداع، أو سحب.
  Future<String> recordCashOperation(
    SessionContext ctx, {
    required String kind,
    required Money amount,
    String? note,
  }) async {
    requirePermission(ctx, Permission.manageCash);
    if (!amount.isPositive) throw const BusinessException('أدخل مبلغًا صحيحًا');
    final purpose = switch (kind) {
      'opening' => 'opening_balance',
      'deposit' => 'cash_deposit',
      'withdrawal' => 'cash_withdrawal',
      _ => throw BusinessException('نوع عملية غير معروف: $kind'),
    };
    if (kind == 'withdrawal' && clean(note) == null) {
      throw const BusinessException('اكتب سبب السحب');
    }
    final id = newId();
    await db.transaction(() async {
      if (kind == 'opening' && await hasOpeningBalance()) {
        throw const BusinessException(
          'الرصيد الافتتاحي مسجل مسبقًا. استخدم الإيداع لإضافة مبلغ',
        );
      }
      if (kind == 'withdrawal') await ensureCashAvailable(db, amount);
      await db
          .into(db.payments)
          .insert(
            PaymentsCompanion.insert(
              id: id,
              createdAt: clock.nowMs(),
              createdBy: ctx.userId,
              deviceId: ctx.deviceId,
              direction: kind == 'withdrawal' ? 'out' : 'in',
              method: 'cash',
              amount: amount.agorot,
              partyType: 'none',
              purpose: purpose,
              note: Value(clean(note)),
            ),
          );
      await audit.log(
        ctx,
        'cash_$kind',
        entityTable: 'payments',
        entityId: id,
        details: {'amount': amount.agorot},
      );
    });
    return id;
  }

  /// سجل الصندوق النقدي لفترة، الأحدث أولًا.
  Stream<List<CashMovement>> watchCashMovements(int fromMs, int toMs) => db
      .customSelect(
        'SELECT p.*, o.purpose AS orig_purpose, '
        '${userNameSql('p.created_by')} AS created_by_name FROM payments p '
        'LEFT JOIN payments o ON o.id = p.reverses_id '
        "WHERE p.method = 'cash' AND p.created_at >= ? AND p.created_at < ? "
        'ORDER BY p.created_at DESC',
        variables: [Variable.withInt(fromMs), Variable.withInt(toMs)],
        readsFrom: {db.payments, db.appUsers},
      )
      .watch()
      .map(
        (rows) => [
          for (final r in rows)
            () {
              final p = db.payments.map(r.data);
              final amount = Money(p.amount);
              return CashMovement(
                createdByName: r.readNullable<String>('created_by_name'),
                payment: p,
                signedAmount: p.direction == 'in' ? amount : -amount,
                description: describePayment(
                  p.purpose,
                  origPurpose: r.readNullable<String>('orig_purpose'),
                  note: p.note,
                ),
              );
            }(),
        ],
      );

  /// ملخص الفترة [fromMs, toMs) مع تاريخي البداية والنهاية المحليين
  /// (للمصروفات التي تُسجل بتاريخ).
  Future<PeriodSummary> summary(int fromMs, int toMs) async {
    final range = [Variable.withInt(fromMs), Variable.withInt(toMs)];
    // المصروفات تُسجل بتاريخ يوم: نأخذ الأيام من يوم البداية حتى يوم آخر
    // لحظة في الفترة (شاملة).
    final fromDate = _localDate(fromMs);
    final toDate = _localDate(toMs - 1);

    // الفواتير تُحسب بتاريخ إنشائها، والإلغاء يُطرح بتاريخ الإلغاء،
    // فلا تتغير تقارير الأيام السابقة بأثر رجعي.
    const salesCols =
        // النسخة قبل التعديل لا تُعد: تُضاف وتُطرح في نفس اللحظة.
        'COALESCE(SUM(NOT EXISTS (SELECT 1 FROM sales_invoice_voids e '
        'WHERE e.invoice_id = i.id AND e.reason = ?3)), 0) AS n, '
        'COALESCE(SUM(i.subtotal), 0) AS sub, '
        'COALESCE(SUM(i.discount), 0) AS disc, COALESCE(SUM(i.total), 0) AS tot, '
        "COALESCE(SUM(CASE WHEN i.payment_method = 'credit' THEN i.total END), 0) AS credit";
    final created = await db
        .customSelect(
          'SELECT $salesCols FROM sales_invoices i '
          'WHERE i.created_at >= ?1 AND i.created_at < ?2',
          variables: [...range, Variable.withString(saleEditReason)],
        )
        .getSingle();
    final voided = await db
        .customSelect(
          'SELECT $salesCols FROM sales_invoice_voids v '
          'JOIN sales_invoices i ON i.id = v.invoice_id '
          'WHERE v.created_at >= ?1 AND v.created_at < ?2',
          variables: [...range, Variable.withString(saleEditReason)],
        )
        .getSingle();
    Money diff(String col) =>
        Money(created.read<int>(col) - voided.read<int>(col));

    final cogs = await db
        .customSelect(
          'SELECT '
          '(SELECT COALESCE(SUM(l.qty * l.unit_cost), 0) FROM sales_invoice_lines l '
          ' JOIN sales_invoices i ON i.id = l.invoice_id '
          ' WHERE i.created_at >= ?1 AND i.created_at < ?2) - '
          '(SELECT COALESCE(SUM(l.qty * l.unit_cost), 0) FROM sales_invoice_lines l '
          ' JOIN sales_invoice_voids v ON v.invoice_id = l.invoice_id '
          ' WHERE v.created_at >= ?1 AND v.created_at < ?2) AS c',
          variables: range,
        )
        .getSingle();

    // المدفوعات حسب الغرض الأصلي (العكس يُنسب لغرض الدفعة التي عكسها)،
    // ضمن الفترة حسب وقت تسجيلها.
    final pays = await db
        .customSelect(
          "SELECT COALESCE(o.purpose, p.purpose) AS purpose, (p.method = 'cash') AS is_cash, "
          "SUM(CASE WHEN p.direction = 'in' THEN p.amount ELSE -p.amount END) AS net, "
          "SUM(CASE WHEN p.direction = 'in' THEN p.amount ELSE 0 END) AS gin, "
          "SUM(CASE WHEN p.direction = 'out' THEN p.amount ELSE 0 END) AS gout "
          'FROM payments p LEFT JOIN payments o ON o.id = p.reverses_id '
          'WHERE p.created_at >= ? AND p.created_at < ? '
          'GROUP BY 1, 2',
          variables: range,
        )
        .get();
    var saleCash = const Money.zero();
    var saleEl = const Money.zero();
    var colCash = const Money.zero();
    var colEl = const Money.zero();
    var purchasesPaid = const Money.zero();
    var cashIn = const Money.zero();
    var cashOut = const Money.zero();
    for (final r in pays) {
      final purpose = r.read<String>('purpose');
      final isCash = r.read<bool>('is_cash');
      final net = Money(r.read<int>('net'));
      if (isCash) {
        cashIn += Money(r.read<int>('gin'));
        cashOut += Money(r.read<int>('gout'));
      }
      switch (purpose) {
        case 'sale':
          isCash ? saleCash += net : saleEl += net;
        case 'debt_collection':
          isCash ? colCash += net : colEl += net;
        case 'purchase' || 'supplier_payment':
          purchasesPaid -= net;
      }
    }

    final expenses = await db
        .customSelect(
          'SELECT COALESCE(SUM(CASE WHEN e.reverses_id IS NULL THEN e.amount '
          'ELSE -e.amount END), 0) AS t FROM expenses e '
          'LEFT JOIN expenses o ON o.id = e.reverses_id '
          'WHERE COALESCE(o.expense_date, e.expense_date) >= ? '
          'AND COALESCE(o.expense_date, e.expense_date) <= ?',
          variables: [
            Variable.withString(fromDate),
            Variable.withString(toDate),
          ],
        )
        .getSingle();

    final salaries = await db
        .customSelect(
          'SELECT COALESCE(SUM(${_salarySignSql('l', 'o')}), 0) AS t '
          'FROM employee_ledger l LEFT JOIN employee_ledger o ON o.id = l.reverses_id '
          "WHERE COALESCE(o.type, l.type) IN ('earning', 'deduction') "
          'AND l.created_at >= ? AND l.created_at < ?',
          variables: range,
        )
        .getSingle();

    return PeriodSummary(
      invoiceCount: created.read<int>('n'),
      voidCount: voided.read<int>('n'),
      grossSales: diff('sub'),
      discounts: diff('disc'),
      netSales: diff('tot'),
      creditSales: diff('credit'),
      saleCash: saleCash,
      saleElectronic: saleEl,
      collectionsCash: colCash,
      collectionsElectronic: colEl,
      cogs: Money(cogs.read<int>('c')),
      expenses: Money(expenses.read<int>('t')),
      salaries: Money(salaries.read<int>('t')),
      purchasesPaid: purchasesPaid,
      cashIn: cashIn,
      cashOut: cashOut,
    );
  }

  /// يعيد حساب الملخص كلما تغيرت البيانات المؤثرة.
  Stream<PeriodSummary> watchSummary(int fromMs, int toMs) async* {
    yield await summary(fromMs, toMs);
    await for (final _ in db.tableUpdates(
      TableUpdateQuery.onAllTables([
        db.salesInvoices,
        db.salesInvoiceVoids,
        db.payments,
        db.expenses,
        db.employeeLedger,
      ]),
    )) {
      yield await summary(fromMs, toMs);
    }
  }

  static String _localDate(int ms) {
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    return '${d.year.toString().padLeft(4, '0')}-'
        '${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }
}

/// مساهمة قيد الموظف في المستحق (مصروف الرواتب): الاستحقاق موجب، الخصم سالب،
/// والعكس بعكس إشارة الأصل.
String _salarySignSql(String l, String o) =>
    "CASE WHEN $l.type = 'earning' THEN $l.amount "
    "WHEN $l.type = 'deduction' THEN -$l.amount "
    "WHEN $l.type = 'reversal' AND $o.type = 'earning' THEN -$l.amount "
    "WHEN $l.type = 'reversal' AND $o.type = 'deduction' THEN $l.amount "
    'ELSE 0 END';

const purposeLabels = {
  'sale': 'مبيعات',
  'debt_collection': 'تحصيل دين',
  'purchase': 'دفعة عند الشراء',
  'supplier_payment': 'دفعة لمورد',
  'expense': 'مصروف',
  'salary': 'راتب',
  'employee_advance': 'سلفة موظف',
  'cash_deposit': 'إيداع',
  'cash_withdrawal': 'سحب',
  'opening_balance': 'رصيد افتتاحي',
  'reversal': 'عكس',
};

String describePayment(String purpose, {String? origPurpose, String? note}) {
  final base = purpose == 'reversal'
      ? 'عكس ${purposeLabels[origPurpose] ?? ''}'.trim()
      : (purposeLabels[purpose] ?? purpose);
  final n = clean(note);
  return n == null ? base : '$base – $n';
}

String methodLabel(String m) => paymentMethodLabels[m] ?? m;
