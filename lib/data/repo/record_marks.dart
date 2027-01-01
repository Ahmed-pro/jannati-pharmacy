/// علامات تُحفظ في سجل التدقيق وتُغيّر معنى سجل ثابت دون لمسه: تصحيح تكلفة،
/// حذف فاتورة أو صنف، ونقل تشغيلة، وتصحيح أجر. السجل ثابت ويتزامن بين الأجهزة، فلا تحتاج
/// أعمدة جديدة ولا تغييرًا في قواعد Firestore.
library;

/// تكلفة الوحدة الصحيحة لتشغيلة: details = {cost}.
const batchCostFix = 'batch_cost_fix';

/// التكلفة الصحيحة لسطر بيع كامل: details = {cost}.
const saleCostFix = 'sale_cost_fix';

/// انتقلت كمية التشغيلة لتشغيلة أخرى: details = {to, num, den}.
const batchMove = 'batch_move';
const saleDelete = 'sale_delete';
const medicineDelete = 'medicine_delete';

/// تصحيح أجر موظف مسجل: details = {pay_type, rate, from} أو {deleted}.
const payTermFix = 'pay_term_fix';

/// أول يوم يُحسب منه راتب الموظف: details = {from}.
const payStart = 'pay_start';

/// سبب إلغاء النسخة القديمة من فاتورة بيع عند تعديلها، وعند حذفها.
const saleEditReason = 'تعديل الفاتورة (نسخة جديدة)';
const saleDeleteReason = 'حذف الفاتورة';

String _latest(String action, String id) =>
    "(SELECT json_extract(f.details, '\$.cost') FROM audit_log f "
    "WHERE f.entity_id = $id AND f.action = '$action' "
    'ORDER BY f.created_at DESC, f.rowid DESC LIMIT 1)';

/// تكلفة وحدة التشغيلة بعد التصحيح.
String batchCostSql(String id, String cost) =>
    'COALESCE(${_latest(batchCostFix, id)}, $cost)';

/// تكلفة سطر بيع كامل بعد التصحيح. [l] اسم جدول sales_invoice_lines.
String lineCostSql(String l) =>
    'COALESCE(${_latest(saleCostFix, '$l.id')}, $l.qty * $l.unit_cost)';

/// فاتورة بيع لا تظهر ولا تُحسب: نسخة قبل التعديل أو فاتورة محذوفة.
String saleHiddenSql(String id) =>
    '(EXISTS (SELECT 1 FROM sales_invoice_voids h WHERE h.invoice_id = $id '
    "AND h.reason IN ('$saleEditReason', '$saleDeleteReason')) "
    'OR EXISTS (SELECT 1 FROM audit_log h WHERE h.entity_id = $id '
    "AND h.action = '$saleDelete'))";

/// فاتورة بيع لا تُحسب في مبيعات أي يوم: ملغاة لأي سبب، أو محذوفة.
String saleVoidedSql(String id) =>
    '(EXISTS (SELECT 1 FROM sales_invoice_voids h WHERE h.invoice_id = $id) '
    'OR ${saleHiddenSql(id)})';

/// دفعة [p] (أو عكسها) لفاتورة ملغاة، فلا تدخل في المحصّل من المبيعات. حركة
/// النقد نفسها تبقى في الصندوق يوم دخوله ويوم رجوعه.
String salePaymentVoidedSql(String p) =>
    "($p.source_table = 'sales_invoices' AND ${saleVoidedSql('$p.source_id')})";

/// دفعات تُسجل وحدها وتُحذف وحدها: تحصيل دين، ودفعة لمورد، وحركة صندوق.
const loosePayments = {
  'debt_collection',
  'supplier_payment',
  'opening_balance',
  'cash_deposit',
  'cash_withdrawal',
};

/// دفعة [p] (أو عكسها) لسجل حُذف أو عُدّل: فاتورة بيع، أو مصروف، أو قيد موظف،
/// أو دفعة حُذفت وحدها. لا تظهر في حركات الصندوق. الدفعة وعكسها يُخفيان معًا،
/// فالرصيد لا يتغير.
String paymentHiddenSql(String p) =>
    "(($p.purpose IN ($_loose) AND ${_reversedSql('payments', '$p.id')}) "
    'OR ($p.reverses_id IS NOT NULL AND EXISTS (SELECT 1 FROM payments h '
    'WHERE h.id = $p.reverses_id AND h.purpose IN ($_loose))) '
    "OR ($p.source_table = 'sales_invoices' AND ${saleHiddenSql('$p.source_id')}) "
    "OR ($p.source_table = 'employee_ledger' AND "
    "${_reversedSql('employee_ledger', '$p.source_id')}) "
    "OR ($p.source_table = 'expenses' AND "
    "${_reversedSql('expenses', '$p.source_id')}))";

final _loose = loosePayments.map((x) => "'$x'").join(', ');

String _reversedSql(String table, String id) =>
    'EXISTS (SELECT 1 FROM $table h WHERE h.reverses_id = $id)';

/// سجل [l] من [table] ليس عكسًا ولم يُعكس. المحذوف والمعدّل لا يُحسبان في أي
/// يوم، وبديلهما يُحسب بتاريخه.
String liveRecordSql(String table, String l) =>
    "($l.reverses_id IS NULL AND NOT ${_reversedSql(table, '$l.id')})";

String medicineDeletedSql(String id) =>
    '(EXISTS (SELECT 1 FROM audit_log h WHERE h.entity_id = $id '
    "AND h.action = '$medicineDelete'))";

/// سجلات للاطلاع فقط: لا يقرؤها التطبيق ولا تغيّر رصيدًا ولا سعرًا، فتبقى على
/// جهازها ولا تُرفع. أي سجل غير مذكور هنا يُرفع، لأن بعضها بيانات (كالتصحيح
/// والحذف والتقسيم).
const localOnlyActions = {
  'login',
  'logout',
  'medicine_create',
  'medicine_update',
  'medicine_price_change',
  'stock_opening',
};

/// سطر طابور [o] يخص سجلًا للاطلاع فقط.
String localOnlySql(String o) =>
    "($o.entity_table = 'audit_log' AND EXISTS (SELECT 1 FROM audit_log g "
    'WHERE g.id = $o.entity_id AND g.action IN '
    "(${localOnlyActions.map((a) => "'$a'").join(', ')})))";
