import 'package:drift/drift.dart';

import 'common.dart';
import 'inventory.dart';

/// الزبائن (بيانات أساسية).
class Customers extends Table with RecordColumns, MasterColumns {
  TextColumn get name => text().withLength(min: 1, max: 200)();
  TextColumn get phone => text().nullable()();
  TextColumn get notes => text().nullable()();

  /// سقف الدين بالأغورة (اختياري).
  IntColumn get creditLimit => integer().nullable()();

  @override
  List<String> get customConstraints => [
    'CHECK (credit_limit IS NULL OR credit_limit >= 0)',
  ];
}

/// فاتورة بيع مُرحّلة. ثابتة: لا تعديل ولا حذف؛ الإلغاء بسجل إلغاء مستقل.
/// المبلغ المحصّل لا يُخزن هنا؛ يُحسب من جدول payments المرتبط بالفاتورة.
class SalesInvoices extends Table with RecordColumns {
  TextColumn get invoiceNo => text().unique()();
  TextColumn get customerId => text().nullable().references(Customers, #id)();
  IntColumn get subtotal => integer()();
  IntColumn get discount => integer().withDefault(const Constant(0))();
  IntColumn get total => integer()();

  /// cash | palpay | jawwal_pay | bank_transfer | usdt | credit
  TextColumn get paymentMethod => text()();
  TextColumn get note => text().nullable()();

  @override
  List<String> get customConstraints => [
    'CHECK (subtotal >= 0 AND discount >= 0 AND discount <= subtotal)',
    'CHECK (total = subtotal - discount)',
    "CHECK (payment_method IN ('cash','palpay','jawwal_pay','bank_transfer','usdt','credit'))",
    "CHECK (payment_method <> 'credit' OR customer_id IS NOT NULL)",
  ];
}

class SalesInvoiceLines extends Table with RecordColumns {
  TextColumn get invoiceId => text().references(SalesInvoices, #id)();
  IntColumn get lineNo => integer()();
  TextColumn get medicineId => text().references(Medicines, #id)();
  TextColumn get batchId => text().references(Batches, #id)();
  IntColumn get qty => integer()();
  IntColumn get unitPrice => integer()();
  IntColumn get unitCost => integer()();
  IntColumn get discount => integer().withDefault(const Constant(0))();
  IntColumn get lineTotal => integer()();

  /// الوحدة التي بيع بها السطر وكم تساوي من الوحدة الأساسية (نسخة الجداول 4).
  /// [qty] يبقى بالوحدة الأساسية. null = فاتورة قديمة.
  TextColumn get saleUnit => text().nullable()();
  IntColumn get saleUnitQty => integer().nullable()();

  @override
  List<Set<Column<Object>>> get uniqueKeys => [
    {invoiceId, lineNo},
  ];

  @override
  List<String> get customConstraints => [
    'CHECK (qty > 0 AND unit_price >= 0 AND unit_cost >= 0 AND discount >= 0)',
    'CHECK (line_total = qty * unit_price - discount AND line_total >= 0)',
  ];
}

/// إلغاء فاتورة بيع. invoice_id فريد: لا تُلغى الفاتورة مرتين.
class SalesInvoiceVoids extends Table with RecordColumns {
  TextColumn get invoiceId => text().unique().references(SalesInvoices, #id)();
  TextColumn get reason => text().withLength(min: 1)();
}
