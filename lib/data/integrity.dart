import 'db/database.dart';
import 'repo/record_marks.dart';

/// نتيجة فحص سلامة البيانات المحلية.
class IntegrityReport {
  const IntegrityReport({
    required this.problems,
    required this.pendingSync,
    required this.openConflicts,
    required this.negativeBatches,
  });

  /// أخطاء حقيقية (ملف متضرر، روابط مفقودة، فاتورة لا تطابق بنودها
  /// أو دفعاتها). يجب أن تكون فارغة دائمًا.
  final List<String> problems;

  /// عمليات لم تُرفع بعد (طبيعي دون إنترنت).
  final int pendingSync;
  final int openConflicts;

  /// تشغيلات رصيدها سالب (بيع متزامن من جهازين دون إنترنت): تحتاج تسوية جرد.
  final int negativeBatches;

  bool get ok => problems.isEmpty;
}

/// يفحص الملف والروابط والحسابات دون تعديل أي شيء.
Future<IntegrityReport> checkIntegrity(AppDatabase db) async {
  final problems = <String>[];

  final ic = await db.customSelect('PRAGMA integrity_check').get();
  final icText = ic.map((r) => r.data.values.first.toString()).join('، ');
  if (icText != 'ok') problems.add('ملف قاعدة البيانات متضرر: $icText');

  final fk = await db
      .customSelect(
        'SELECT "table" AS t, COUNT(*) AS n FROM pragma_foreign_key_check GROUP BY 1',
      )
      .get();
  for (final r in fk) {
    problems.add('روابط مفقودة في ${r.read<String>('t')}: ${r.read<int>('n')}');
  }

  // الفاتورة = مجموع بنودها − الخصم.
  final badTotals = await db
      .customSelect(
        'SELECT i.invoice_no AS no FROM sales_invoices i '
        'LEFT JOIN (SELECT invoice_id, SUM(line_total) AS s FROM sales_invoice_lines GROUP BY invoice_id) l '
        'ON l.invoice_id = i.id '
        'WHERE COALESCE(l.s, 0) <> i.subtotal OR i.subtotal - i.discount <> i.total',
      )
      .get();
  for (final r in badTotals) {
    problems.add('فاتورة ${r.read<String>('no')} لا تطابق مجموع بنودها');
  }

  // المحصّل للفاتورة غير الآجلة = قيمتها، وللملغاة = صفر.
  final badPaid = await db
      .customSelect(
        'SELECT i.invoice_no AS no FROM sales_invoices i '
        'LEFT JOIN (SELECT COALESCE(o.source_id, p.source_id) AS inv, '
        "  SUM(CASE WHEN p.direction = 'in' THEN p.amount ELSE -p.amount END) AS net "
        '  FROM payments p LEFT JOIN payments o ON o.id = p.reverses_id '
        "  WHERE COALESCE(o.source_table, p.source_table) = 'sales_invoices' "
        "  AND COALESCE(o.purpose, p.purpose) = 'sale' GROUP BY 1) x ON x.inv = i.id "
        "WHERE i.payment_method <> 'credit' AND COALESCE(x.net, 0) <> "
        'CASE WHEN EXISTS (SELECT 1 FROM sales_invoice_voids v WHERE v.invoice_id = i.id) '
        'THEN 0 ELSE i.total END',
      )
      .get();
  for (final r in badPaid) {
    problems.add('دفعات الفاتورة ${r.read<String>('no')} لا تطابق قيمتها');
  }

  final counts = await db
      .customSelect(
        "SELECT (SELECT COUNT(DISTINCT entity_table || ':' || entity_id) "
        "FROM sync_outbox WHERE status = 'pending' "
        "AND NOT ${localOnlySql('sync_outbox')}) AS p, "
        '(SELECT COUNT(*) FROM sync_conflicts WHERE resolved_at IS NULL) AS c, '
        '(SELECT COUNT(*) FROM v_batch_stock WHERE qty < 0) AS n',
      )
      .getSingle();
  return IntegrityReport(
    problems: problems,
    pendingSync: counts.read<int>('p'),
    openConflicts: counts.read<int>('c'),
    negativeBatches: counts.read<int>('n'),
  );
}
