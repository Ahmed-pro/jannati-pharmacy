import 'package:drift/drift.dart';

import '../../core/money.dart';
import '../db/database.dart';
import 'record_marks.dart';

/// القاعدة الوحيدة لمبيعات أي فترة [?1، ?2)، وكل الشاشات والتقارير تجمع منها:
/// الفاتورة تُحسب يوم البيع، والملغاة والمحذوفة والنسخة التي قبل التعديل لا
/// تُحسب في أي يوم، ولو أُلغيت بعد أيام. فتصحيح فاتورة قديمة يصحّح يومها، ولا
/// ينقص من مبيعات يوم التصحيح.
final String periodSalesSql =
    'SELECT i.id, i.created_by, i.payment_method, i.total '
    'FROM sales_invoices i WHERE i.created_at >= ?1 AND i.created_at < ?2 '
    'AND NOT ${saleVoidedSql('i.id')}';

/// مبيعات فترة حسب [periodSalesSql].
class PeriodSales {
  const PeriodSales({
    this.count = 0,
    this.voided = 0,
    this.gross = const Money.zero(),
    this.discounts = const Money.zero(),
    this.total = const Money.zero(),
    this.methods = const {},
  });

  factory PeriodSales._of(List<QueryRow> rows) {
    var count = 0;
    var voided = 0;
    var gross = 0;
    var discounts = 0;
    var total = 0;
    final methods = <String, ({int count, Money total})>{};
    for (final r in rows) {
      final n = r.read<int>('n');
      final t = r.read<int>('t');
      count += n;
      voided += r.read<int>('voided');
      gross += r.read<int>('sub');
      discounts += r.read<int>('disc');
      total += t;
      // طريقة كل فواتيرها ملغاة لا تظهر.
      if (n != 0) methods[r.read<String>('m')] = (count: n, total: Money(t));
    }
    return PeriodSales(
      count: count,
      voided: voided,
      gross: Money(gross),
      discounts: Money(discounts),
      total: Money(total),
      methods: methods,
    );
  }

  final int count;

  /// فواتير الفترة التي أُلغيت، في الفترة أو بعدها: لا أثر لها في أي مبلغ.
  final int voided;

  /// قبل الخصم، والخصومات.
  final Money gross;
  final Money discounts;

  /// الصافي لكل الطرق بما فيها الآجل = [gross] − [discounts].
  final Money total;
  final Map<String, ({int count, Money total})> methods;

  Map<String, Money> get byMethod => {
    for (final e in methods.entries) e.key: e.value.total,
  };
  bool get isEmpty => count == 0 && voided == 0;
}

/// نفس فواتير [periodSalesSql]، ومعها عدد الملغاة.
Selectable<QueryRow> _rows(AppDatabase db, int fromMs, int toMs) =>
    db.customSelect(
      'SELECT payment_method AS m, SUM(ok) AS n, SUM(1 - ok) AS voided, '
      'SUM(ok * subtotal) AS sub, SUM(ok * discount) AS disc, '
      'SUM(ok * total) AS t FROM (SELECT i.payment_method, i.subtotal, '
      'i.discount, i.total, NOT ${saleVoidedSql('i.id')} AS ok '
      'FROM sales_invoices i WHERE i.created_at >= ?1 AND i.created_at < ?2 '
      'AND NOT ${saleHiddenSql('i.id')}) GROUP BY payment_method',
      variables: [Variable.withInt(fromMs), Variable.withInt(toMs)],
      readsFrom: {db.salesInvoices, db.salesInvoiceVoids, db.auditLog},
    );

Future<PeriodSales> periodSales(AppDatabase db, int fromMs, int toMs) async =>
    PeriodSales._of(await _rows(db, fromMs, toMs).get());

Stream<PeriodSales> watchPeriodSales(AppDatabase db, int fromMs, int toMs) =>
    _rows(db, fromMs, toMs).watch().map(PeriodSales._of);
