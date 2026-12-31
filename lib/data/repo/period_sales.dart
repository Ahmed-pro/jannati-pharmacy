import 'package:drift/drift.dart';

import '../../core/money.dart';
import '../db/database.dart';
import 'record_marks.dart';

/// القاعدة الوحيدة لمبيعات أي فترة [?1، ?2)، وكل الشاشات والتقارير تجمع منها:
/// الفاتورة تُحسب يوم تسجيلها، وإلغاؤها يُطرح يوم الإلغاء، والمحذوفة والنسخة
/// التي قبل التعديل لا تُحسبان أبدًا.
///
/// سطر لكل تسجيل وكل إلغاء: `sg` إشارة المبلغ، و`n` ما يضيفه لعدد فواتير
/// الفترة، و`early` إلغاء فاتورة سُجلت خارج الفترة (يُطرح مبلغها فقط).
final String periodSalesSql = () {
  const cols =
      'i.id, i.created_by, i.payment_method, i.subtotal, i.discount, i.total';
  const inside = 'i.created_at >= ?1 AND i.created_at < ?2';
  final counted = 'NOT ${saleHiddenSql('i.id')}';
  return 'SELECT $cols, 1 AS sg, 1 AS n, 0 AS early FROM sales_invoices i '
      'WHERE $inside AND $counted '
      'UNION ALL '
      'SELECT $cols, -1, CASE WHEN $inside THEN -1 ELSE 0 END, '
      'CASE WHEN $inside THEN 0 ELSE 1 END '
      'FROM sales_invoice_voids v JOIN sales_invoices i ON i.id = v.invoice_id '
      'WHERE v.created_at >= ?1 AND v.created_at < ?2 AND $counted';
}();

/// مبيعات فترة حسب [periodSalesSql].
class PeriodSales {
  const PeriodSales({
    this.count = 0,
    this.voided = 0,
    this.earlierVoids = 0,
    this.earlierVoided = const Money.zero(),
    this.gross = const Money.zero(),
    this.discounts = const Money.zero(),
    this.total = const Money.zero(),
    this.methods = const {},
  });

  factory PeriodSales._of(List<QueryRow> rows) {
    var count = 0;
    var voided = 0;
    var early = 0;
    var earlyTotal = 0;
    var gross = 0;
    var discounts = 0;
    var total = 0;
    final methods = <String, ({int count, Money total})>{};
    for (final r in rows) {
      final n = r.read<int>('n');
      final t = r.read<int>('t');
      final e = r.read<int>('early');
      count += n;
      voided += r.read<int>('voided');
      early += e;
      earlyTotal += r.read<int>('early_total');
      gross += r.read<int>('sub');
      discounts += r.read<int>('disc');
      total += t;
      // طريقة كل فواتيرها أُلغيت في نفس الفترة لا تظهر.
      if (n != 0 || t != 0 || e != 0) {
        methods[r.read<String>('m')] = (count: n, total: Money(t));
      }
    }
    return PeriodSales(
      count: count,
      voided: voided,
      earlierVoids: early,
      earlierVoided: Money(earlyTotal),
      gross: Money(gross),
      discounts: Money(discounts),
      total: Money(total),
      methods: methods,
    );
  }

  /// فواتير سُجلت في الفترة ولم تُلغَ فيها.
  final int count;

  /// سُجلت وأُلغيت في الفترة نفسها: لا أثر لها في أي مبلغ.
  final int voided;

  /// فواتير من قبل الفترة أُلغيت فيها، ومجموعها المطروح.
  final int earlierVoids;
  final Money earlierVoided;

  /// فواتير الفترة قبل الخصم، وخصوماتها.
  final Money gross;
  final Money discounts;

  /// الصافي لكل الطرق بما فيها الآجل = [gross] − [discounts] − [earlierVoided].
  final Money total;
  final Map<String, ({int count, Money total})> methods;

  Map<String, Money> get byMethod => {
    for (final e in methods.entries) e.key: e.value.total,
  };
  bool get isEmpty => count == 0 && voided == 0 && earlierVoids == 0;
}

Selectable<QueryRow> _rows(AppDatabase db, int fromMs, int toMs) =>
    db.customSelect(
      'SELECT payment_method AS m, SUM(n) AS n, '
      'SUM(CASE WHEN sg < 0 AND early = 0 THEN 1 ELSE 0 END) AS voided, '
      'SUM(early) AS early, SUM(early * total) AS early_total, '
      'SUM((1 - early) * sg * subtotal) AS sub, '
      'SUM((1 - early) * sg * discount) AS disc, '
      'SUM(sg * total) AS t FROM ($periodSalesSql) GROUP BY payment_method',
      variables: [Variable.withInt(fromMs), Variable.withInt(toMs)],
      readsFrom: {db.salesInvoices, db.salesInvoiceVoids, db.auditLog},
    );

Future<PeriodSales> periodSales(AppDatabase db, int fromMs, int toMs) async =>
    PeriodSales._of(await _rows(db, fromMs, toMs).get());

Stream<PeriodSales> watchPeriodSales(AppDatabase db, int fromMs, int toMs) =>
    _rows(db, fromMs, toMs).watch().map(PeriodSales._of);
