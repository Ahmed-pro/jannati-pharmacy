import 'package:drift/drift.dart';

import 'common.dart';
import 'inventory.dart';

/// فاتورة شراء مُرحّلة (ثابتة).
class PurchaseInvoices extends Table with RecordColumns {
  TextColumn get supplierId => text().references(Suppliers, #id)();
  TextColumn get supplierInvoiceNo => text().nullable()();
  TextColumn get invoiceDate => text().withLength(min: 10, max: 10)();
  IntColumn get subtotal => integer()();
  IntColumn get discount => integer().withDefault(const Constant(0))();
  IntColumn get total => integer()();
  TextColumn get note => text().nullable()();

  @override
  List<String> get customConstraints => [
    'CHECK (subtotal >= 0 AND discount >= 0 AND discount <= subtotal)',
    'CHECK (total = subtotal - discount)',
  ];
}

class PurchaseInvoiceLines extends Table with RecordColumns {
  TextColumn get purchaseInvoiceId =>
      text().references(PurchaseInvoices, #id)();
  IntColumn get lineNo => integer()();
  TextColumn get medicineId => text().references(Medicines, #id)();
  TextColumn get batchId => text().references(Batches, #id)();
  IntColumn get qty => integer()();
  IntColumn get unitCost => integer()();
  IntColumn get lineTotal => integer()();

  @override
  List<Set<Column<Object>>> get uniqueKeys => [
    {purchaseInvoiceId, lineNo},
  ];

  @override
  List<String> get customConstraints => [
    'CHECK (qty > 0 AND unit_cost >= 0)',
    'CHECK (line_total = qty * unit_cost)',
  ];
}

class PurchaseInvoiceVoids extends Table with RecordColumns {
  TextColumn get purchaseInvoiceId =>
      text().unique().references(PurchaseInvoices, #id)();
  TextColumn get reason => text().withLength(min: 1)();
}
