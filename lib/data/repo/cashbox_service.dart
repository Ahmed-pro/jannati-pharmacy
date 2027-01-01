import 'package:drift/drift.dart';

import '../../core/clock.dart';
import '../../core/errors.dart';
import '../../core/ids.dart';
import '../../core/money.dart';
import '../../core/payment_methods.dart';
import '../../core/permissions.dart';
import '../../core/session.dart';
import '../db/database.dart';
import '../live.dart';
import 'audit.dart';
import 'master_support.dart';
import 'period_sales.dart';
import 'purchases_service.dart' show removePayment;
import 'record_marks.dart';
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
    required this.sales,
    required this.saleCash,
    required this.saleElectronic,
    required this.collectionsCash,
    required this.collectionsElectronic,
    required this.cogs,
    required this.expenses,
    required this.salaries,
    required this.damage,
    required this.purchasesPaid,
    required this.cashIn,
    required this.cashOut,
  });

  /// عدد الفواتير ومبالغها، بنفس أرقام شاشة المبيعات والتقارير.
  final PeriodSales sales;

  /// إجمالي المبيعات (بعد الخصم) لكل الطرق، بما فيها الآجل.
  Money get netSales => sales.total;

  /// مبيعات آجلة (غير محصّلة).
  Money get creditSales => sales.byMethod['credit'] ?? const Money.zero();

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

  /// تكلفة ما سُجل تلفًا في الفترة (تالف أو منتهي الصلاحية أو مكسور).
  final Money damage;

  /// المدفوع للموردين (عند الشراء + دفعات لاحقة، بعد العكوس).
  final Money purchasesPaid;

  /// كل ما دخل وخرج من الصندوق النقدي في الفترة.
  final Money cashIn;
  final Money cashOut;

  Money get collectedTotal =>
      saleCash + saleElectronic + collectionsCash + collectionsElectronic;
  Money get grossProfit => netSales - cogs;
  Money get netProfit => grossProfit - expenses - salaries - damage;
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
          "SELECT EXISTS (SELECT 1 FROM payments p WHERE p.purpose = 'opening_balance' "
          "AND NOT ${paymentHiddenSql('p')}) AS e",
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

  /// حذف رصيد افتتاحي أو إيداع أو سحب سُجل بالخطأ.
  Future<String> removeCashOperation(
    SessionContext ctx,
    String paymentId,
    String reason,
  ) {
    requirePermission(ctx, Permission.manageCash);
    return removePayment(
      ctx,
      db,
      audit,
      paymentId: paymentId,
      purposes: const {'opening_balance', 'cash_deposit', 'cash_withdrawal'},
      reason: reason,
      action: 'cash_reverse',
      now: clock.nowMs(),
    );
  }

  /// سجل الصندوق النقدي لفترة، الأحدث أولًا.
  Stream<List<CashMovement>> watchCashMovements(int fromMs, int toMs) => db
      .customSelect(
        'SELECT p.*, o.purpose AS orig_purpose, '
        '${userNameSql('p.created_by')} AS created_by_name FROM payments p '
        'LEFT JOIN payments o ON o.id = p.reverses_id '
        "WHERE p.method = 'cash' AND p.created_at >= ? AND p.created_at < ? "
        'AND NOT ${paymentHiddenSql('p')} '
        'ORDER BY p.created_at DESC',
        variables: [Variable.withInt(fromMs), Variable.withInt(toMs)],
        readsFrom: {
          db.payments,
          db.appUsers,
          db.salesInvoiceVoids,
          db.auditLog,
          db.employeeLedger,
          db.expenses,
        },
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

    final sales = await periodSales(db, fromMs, toMs);
    final cogs = await db
        .customSelect(
          'SELECT COALESCE(SUM(${lineCostSql('l')}), 0) AS c '
          'FROM ($periodSalesSql) x '
          'JOIN sales_invoice_lines l ON l.invoice_id = x.id',
          variables: range,
        )
        .getSingle();

    // المدفوعات حسب الغرض الأصلي (العكس يُنسب لغرض الدفعة التي عكسها)،
    // ضمن الفترة حسب وقت تسجيلها.
    final pays = await db
        .customSelect(
          "SELECT COALESCE(o.purpose, p.purpose) AS purpose, (p.method = 'cash') AS is_cash, "
          '${salePaymentVoidedSql('p')} AS voided, '
          "SUM(CASE WHEN p.direction = 'in' THEN p.amount ELSE -p.amount END) AS net, "
          "SUM(CASE WHEN p.direction = 'in' THEN p.amount ELSE 0 END) AS gin, "
          "SUM(CASE WHEN p.direction = 'out' THEN p.amount ELSE 0 END) AS gout "
          'FROM payments p LEFT JOIN payments o ON o.id = p.reverses_id '
          'WHERE p.created_at >= ? AND p.created_at < ? '
          'AND NOT ${paymentHiddenSql('p')} '
          'GROUP BY 1, 2, 3',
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
      // فاتورة أُلغيت: نقدها دخل الصندوق وخرج منه، لكنها ليست مبيعات.
      if (r.read<bool>('voided')) continue;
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
          "SELECT COALESCE(SUM(CASE l.type WHEN 'earning' THEN l.amount "
          'ELSE -l.amount END), 0) AS t FROM employee_ledger l '
          "WHERE l.type IN ('earning', 'deduction') "
          "AND ${liveRecordSql('employee_ledger', 'l')} "
          'AND l.created_at >= ? AND l.created_at < ?',
          variables: range,
        )
        .getSingle();

    final damage = await db
        .customSelect(
          'SELECT COALESCE(SUM(-s.qty_delta * '
          '${batchCostSql('s.batch_id', 's.unit_cost')}), 0) AS t '
          "FROM stock_movements s WHERE s.type = 'damage' "
          'AND s.created_at >= ? AND s.created_at < ?',
          variables: range,
        )
        .getSingle();

    return PeriodSummary(
      sales: sales,
      saleCash: saleCash,
      saleElectronic: saleEl,
      collectionsCash: colCash,
      collectionsElectronic: colEl,
      cogs: Money(cogs.read<int>('c')),
      expenses: Money(expenses.read<int>('t')),
      salaries: Money(salaries.read<int>('t')),
      damage: Money(damage.read<int>('t')),
      purchasesPaid: purchasesPaid,
      cashIn: cashIn,
      cashOut: cashOut,
    );
  }

  /// يعيد حساب الملخص كلما تغيرت البيانات المؤثرة.
  Stream<PeriodSummary> watchSummary(int fromMs, int toMs) => liveQuery(db, [
    db.salesInvoices,
    db.salesInvoiceVoids,
    db.payments,
    db.expenses,
    db.employeeLedger,
    db.stockMovements,
    db.auditLog,
  ], () => summary(fromMs, toMs));

  static String _localDate(int ms) {
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    return '${d.year.toString().padLeft(4, '0')}-'
        '${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }
}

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
  'reversal': 'إلغاء',
};

String describePayment(String purpose, {String? origPurpose, String? note}) {
  final base = purpose == 'reversal'
      ? 'إلغاء ${purposeLabels[origPurpose] ?? ''}'.trim()
      : (purposeLabels[purpose] ?? purpose);
  final n = clean(note);
  return n == null ? base : '$base، $n';
}

String methodLabel(String m) => paymentMethodLabels[m] ?? m;
