/// قواعد الحماية على مستوى SQLite نفسها (Triggers + Indexes + Views).
///
/// الهدف: حتى لو أخطأ كود التطبيق، تمنع قاعدة البيانات:
/// - تعديل أو حذف أي سجل مالي أو مخزني (السجلات الثابتة).
/// - حذف البيانات الأساسية (الأرشفة فقط).
/// - تعديل بيانات أساسية دون رفع رقم النسخة rev.
/// - حفظ أي عملية محلية دون إدراجها في طابور المزامنة (يتم تلقائيًا).
/// - بيع كمية غير متوفرة أو بيع تشغيلة منتهية الصلاحية.
library;

/// الجداول الثابتة (append-only): لا UPDATE ولا DELETE.
const immutableTables = <String>[
  'batches',
  'stock_movements',
  'sales_invoices',
  'sales_invoice_lines',
  'sales_invoice_voids',
  'purchase_invoices',
  'purchase_invoice_lines',
  'purchase_invoice_voids',
  'payments',
  'expenses',
  'employee_pay_terms',
  'attendance_events',
  'employee_ledger',
  'audit_log',
];

/// جداول البيانات الأساسية: تعديل مع rev، أرشفة بدل الحذف.
const masterTables = <String>[
  'suppliers',
  'substances',
  'medicines',
  'customers',
  'expense_categories',
  'employees',
  'medical_info',
];

/// جداول قد لا تعرفها قواعد Firestore المنشورة بعد: رفضها لا يوقف رفع الباقي.
const newRulesTables = {'substances', 'medical_info'};

const syncedTables = [...masterTables, ...immutableTables];

const _isLocal = "(SELECT value FROM app_settings WHERE key = 'device_id')";
const _nowMs = "CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER)";

/// الباركود لصنف نشط واحد، لما يُضاف على هذا الجهاز فقط: دواء أُضيف بنفس
/// الباركود على جهاز آخر قبل المزامنة يُقبل مع كميته ومبيعاته، ويظهر الاثنان
/// في فحص المخزون. (تعديل الباركود تفحصه MedicinesRepo.)
///
/// تُنفَّذ عند كل فتح: قبل 2.0.1 كان فهرسًا فريدًا يرفض الدواء الوارد كله.
const barcodeStatements = [
  'DROP INDEX IF EXISTS ux_medicines_barcode',
  'CREATE INDEX IF NOT EXISTS ix_medicines_barcode ON medicines(barcode) '
      'WHERE barcode IS NOT NULL AND archived = 0',
  'CREATE TRIGGER IF NOT EXISTS trg_medicines_barcode '
      'BEFORE INSERT ON medicines '
      'WHEN NEW.updated_device_id = $_isLocal AND NEW.archived = 0 '
      'AND EXISTS (SELECT 1 FROM medicines WHERE barcode = NEW.barcode '
      'AND archived = 0) '
      "BEGIN SELECT RAISE(ABORT, 'BARCODE_TAKEN'); END",
];

/// مُشغّل رفع رقم النسخة، مستقل لأن التقاط الأعمدة الجديدة يوقفه لحظة
/// (sync_pull.dart).
String revTrigger(String t) =>
    'CREATE TRIGGER IF NOT EXISTS trg_${t}_rev BEFORE UPDATE ON $t '
    'WHEN NEW.rev <= OLD.rev OR (NEW.updated_device_id = $_isLocal '
    'AND NEW.rev <> OLD.rev + 1) '
    "BEGIN SELECT RAISE(ABORT, 'REV_MUST_INCREMENT'); END;";

List<String> buildSchemaStatements() {
  final s = <String>[];

  for (final t in immutableTables) {
    s.add(
      'CREATE TRIGGER IF NOT EXISTS trg_${t}_no_update BEFORE UPDATE ON $t '
      "BEGIN SELECT RAISE(ABORT, 'IMMUTABLE_RECORD'); END;",
    );
    s.add(
      'CREATE TRIGGER IF NOT EXISTS trg_${t}_no_delete BEFORE DELETE ON $t '
      "BEGIN SELECT RAISE(ABORT, 'IMMUTABLE_RECORD'); END;",
    );
    s.add(
      'CREATE TRIGGER IF NOT EXISTS trg_${t}_outbox AFTER INSERT ON $t '
      'WHEN NEW.device_id = $_isLocal '
      'BEGIN INSERT OR IGNORE INTO sync_outbox '
      '(entity_table, entity_id, rev, status, attempts, created_at) '
      "VALUES ('$t', NEW.id, 0, 'pending', 0, $_nowMs); END;",
    );
  }

  for (final t in masterTables) {
    s.add(
      'CREATE TRIGGER IF NOT EXISTS trg_${t}_no_delete BEFORE DELETE ON $t '
      "BEGIN SELECT RAISE(ABORT, 'ARCHIVE_INSTEAD_OF_DELETE'); END;",
    );
    s.add(
      'CREATE TRIGGER IF NOT EXISTS trg_${t}_insert_rev BEFORE INSERT ON $t '
      "WHEN NEW.rev < 1 BEGIN SELECT RAISE(ABORT, 'REV_INVALID'); END;",
    );
    s.add(
      'CREATE TRIGGER IF NOT EXISTS trg_${t}_identity BEFORE UPDATE ON $t '
      'WHEN NEW.id IS NOT OLD.id OR NEW.created_at IS NOT OLD.created_at '
      'OR NEW.created_by IS NOT OLD.created_by '
      'OR NEW.device_id IS NOT OLD.device_id '
      "BEGIN SELECT RAISE(ABORT, 'IDENTITY_IMMUTABLE'); END;",
    );
    // تعديل محلي: rev يزيد بـ 1 بالضبط. تطبيق نسخة واردة من جهاز آخر: rev أكبر.
    s.add(revTrigger(t));
    s.add(
      'CREATE TRIGGER IF NOT EXISTS trg_${t}_outbox_ins AFTER INSERT ON $t '
      'WHEN NEW.updated_device_id = $_isLocal '
      'BEGIN INSERT OR IGNORE INTO sync_outbox '
      '(entity_table, entity_id, rev, status, attempts, created_at) '
      "VALUES ('$t', NEW.id, NEW.rev, 'pending', 0, $_nowMs); END;",
    );
    s.add(
      'CREATE TRIGGER IF NOT EXISTS trg_${t}_outbox_upd AFTER UPDATE ON $t '
      'WHEN NEW.updated_device_id = $_isLocal '
      'BEGIN INSERT OR IGNORE INTO sync_outbox '
      '(entity_table, entity_id, rev, status, attempts, created_at) '
      "VALUES ('$t', NEW.id, NEW.rev, 'pending', 0, $_nowMs); END;",
    );
  }

  // حركة المخزون يجب أن تطابق دواء التشغيلة.
  s.add(
    'CREATE TRIGGER IF NOT EXISTS trg_stock_batch_match '
    'BEFORE INSERT ON stock_movements '
    'WHEN (SELECT medicine_id FROM batches WHERE id = NEW.batch_id) '
    'IS NOT NEW.medicine_id '
    "BEGIN SELECT RAISE(ABORT, 'BATCH_MEDICINE_MISMATCH'); END;",
  );
  // الحركة العكسية = عكس الأصل تمامًا.
  s.add(
    'CREATE TRIGGER IF NOT EXISTS trg_stock_reversal_exact '
    'BEFORE INSERT ON stock_movements '
    "WHEN NEW.type = 'reversal' AND (NEW.qty_delta IS NOT -(SELECT qty_delta "
    'FROM stock_movements WHERE id = NEW.reverses_id) OR NEW.batch_id IS NOT '
    '(SELECT batch_id FROM stock_movements WHERE id = NEW.reverses_id)) '
    "BEGIN SELECT RAISE(ABORT, 'REVERSAL_MISMATCH'); END;",
  );
  // منع الرصيد السالب للعمليات المنفذة على هذا الجهاز.
  // (العمليات الواردة من أجهزة أخرى تُقبل دائمًا كي لا تضيع أي حركة،
  // ويظهر أي رصيد سالب ناتج عنها كتنبيه يحتاج تسوية.)
  s.add(
    'CREATE TRIGGER IF NOT EXISTS trg_stock_no_negative '
    'BEFORE INSERT ON stock_movements '
    'WHEN NEW.qty_delta < 0 AND NEW.device_id = $_isLocal AND '
    '(SELECT COALESCE(SUM(qty_delta), 0) FROM stock_movements '
    'WHERE batch_id = NEW.batch_id) + NEW.qty_delta < 0 '
    "BEGIN SELECT RAISE(ABORT, 'INSUFFICIENT_STOCK'); END;",
  );
  // منع بيع تشغيلة منتهية الصلاحية.
  s.add(
    'CREATE TRIGGER IF NOT EXISTS trg_stock_no_expired_sale '
    'BEFORE INSERT ON stock_movements '
    "WHEN NEW.type = 'sale' AND NEW.device_id = $_isLocal AND "
    "(SELECT expiry_date FROM batches WHERE id = NEW.batch_id) < date('now', 'localtime') "
    "BEGIN SELECT RAISE(ABORT, 'EXPIRED_BATCH'); END;",
  );

  // الدفعة العكسية: نفس المبلغ والطريقة، والاتجاه معاكس.
  s.add(
    'CREATE TRIGGER IF NOT EXISTS trg_payment_reversal_exact '
    'BEFORE INSERT ON payments WHEN NEW.reverses_id IS NOT NULL AND ('
    'NEW.amount IS NOT (SELECT amount FROM payments WHERE id = NEW.reverses_id) '
    'OR NEW.method IS NOT (SELECT method FROM payments WHERE id = NEW.reverses_id) '
    'OR NEW.direction IS (SELECT direction FROM payments WHERE id = NEW.reverses_id)) '
    "BEGIN SELECT RAISE(ABORT, 'REVERSAL_MISMATCH'); END;",
  );

  // فهارس
  s.addAll(const [
    'CREATE INDEX IF NOT EXISTS ix_medicines_trade ON medicines(trade_name)',
    'CREATE INDEX IF NOT EXISTS ix_medicines_sci ON medicines(scientific_name)',
    'CREATE INDEX IF NOT EXISTS ix_medical_subject ON medical_info(subject_id)',
    'CREATE INDEX IF NOT EXISTS ix_batches_med_exp ON batches(medicine_id, expiry_date)',
    'CREATE INDEX IF NOT EXISTS ix_stock_batch ON stock_movements(batch_id)',
    'CREATE INDEX IF NOT EXISTS ix_stock_med ON stock_movements(medicine_id)',
    'CREATE INDEX IF NOT EXISTS ix_stock_source ON stock_movements(source_table, source_id)',
    'CREATE INDEX IF NOT EXISTS ix_sales_created ON sales_invoices(created_at)',
    'CREATE INDEX IF NOT EXISTS ix_sales_customer ON sales_invoices(customer_id)',
    'CREATE INDEX IF NOT EXISTS ix_sales_lines_inv ON sales_invoice_lines(invoice_id)',
    'CREATE INDEX IF NOT EXISTS ix_purchases_supplier ON purchase_invoices(supplier_id)',
    'CREATE INDEX IF NOT EXISTS ix_purchase_lines_inv ON purchase_invoice_lines(purchase_invoice_id)',
    'CREATE INDEX IF NOT EXISTS ix_payments_party ON payments(party_type, party_id)',
    'CREATE INDEX IF NOT EXISTS ix_payments_source ON payments(source_table, source_id)',
    'CREATE INDEX IF NOT EXISTS ix_payments_created ON payments(created_at)',
    'CREATE INDEX IF NOT EXISTS ix_expenses_date ON expenses(expense_date)',
    'CREATE INDEX IF NOT EXISTS ix_attendance_emp ON attendance_events(employee_id, at)',
    'CREATE INDEX IF NOT EXISTS ix_emp_ledger_emp ON employee_ledger(employee_id)',
    'CREATE INDEX IF NOT EXISTS ix_pay_terms_emp ON employee_pay_terms(employee_id, effective_from)',
    'CREATE INDEX IF NOT EXISTS ix_outbox_status ON sync_outbox(status, seq)',
    'CREATE INDEX IF NOT EXISTS ix_audit_created ON audit_log(created_at)',
  ]);

  // رصيد كل تشغيلة = مجموع حركاتها (لا يوجد عمود كمية قابل للتعديل).
  s.add(
    'CREATE VIEW IF NOT EXISTS v_batch_stock AS '
    'SELECT b.id AS batch_id, b.medicine_id, b.batch_no, b.expiry_date, '
    'b.unit_cost, COALESCE(SUM(m.qty_delta), 0) AS qty '
    'FROM batches b LEFT JOIN stock_movements m ON m.batch_id = b.id '
    'GROUP BY b.id',
  );

  return s;
}
