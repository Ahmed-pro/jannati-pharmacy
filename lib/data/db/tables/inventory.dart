import 'package:drift/drift.dart';

import 'common.dart';

/// الموردون (بيانات أساسية).
class Suppliers extends Table with RecordColumns, MasterColumns {
  TextColumn get name => text().withLength(min: 1, max: 200)();
  TextColumn get phone => text().nullable()();
  TextColumn get address => text().nullable()();
  TextColumn get notes => text().nullable()();
}

/// الأصناف (بيانات أساسية). الكمية غير مخزنة هنا: تُحسب دائمًا من
/// مجموع حركات المخزون، فلا يمكن تعديلها دون حركة موثقة.
class Medicines extends Table with RecordColumns, MasterColumns {
  TextColumn get tradeName => text().withLength(min: 1, max: 200)();
  TextColumn get scientificName => text().nullable()();
  TextColumn get barcode => text().nullable()();
  TextColumn get manufacturer => text().nullable()();

  /// نوع الوحدة: شريط، قارورة، بخاخ، حقنة، مرهم... (أُضيف في نسخة الجداول 2).
  TextColumn get unit => text().nullable()();

  /// وحدات البيع الأكبر من [unit] بصيغة JSON: [{name, qty, price}]
  /// (أُضيف في نسخة الجداول 4). السعر والكمية في هذا السجل للوحدة الأساسية.
  TextColumn get packUnits => text().nullable()();
  TextColumn get supplierId => text().nullable().references(Suppliers, #id)();

  /// سعر الشراء الافتراضي بالأغورة (1 شيكل = 100 أغورة).
  IntColumn get purchasePrice => integer()();

  /// سعر البيع بالأغورة.
  IntColumn get salePrice => integer()();
  IntColumn get minStock => integer().withDefault(const Constant(0))();
  BoolColumn get allowDiscount => boolean().withDefault(const Constant(true))();

  /// متى حُدد سعر البيع يدويًا من بطاقة الصنف: يلغي أسعار التشغيلات الأقدم
  /// (أُضيف في نسخة الجداول 5).
  IntColumn get priceSetAt => integer().nullable()();

  /// رمز التصنيف العلاجي، انظر core/categories.dart. null = لم يُصنّف
  /// (أُضيف في نسخة الجداول 6).
  TextColumn get category => text().nullable()();

  /// الشكل الدوائي (DrugForm)، والمواد الفعالة بتراكيزها بصيغة JSON
  /// (Ingredient). انظر core/medical.dart (أُضيفا في نسخة الجداول 6).
  TextColumn get form => text().nullable()();
  TextColumn get ingredients => text().nullable()();

  @override
  List<String> get customConstraints => [
    'CHECK (purchase_price >= 0)',
    'CHECK (sale_price >= 0)',
    'CHECK (min_stock >= 0)',
  ];
}

/// التشغيلات: لكل دواء عدة تشغيلات بتواريخ صلاحية مختلفة (أساس FEFO).
/// سجل ثابت لا يُعدَّل.
@DataClassName('BatchRecord')
class Batches extends Table with RecordColumns {
  TextColumn get medicineId => text().references(Medicines, #id)();
  TextColumn get batchNo => text()();

  /// تاريخ الانتهاء بصيغة YYYY-MM-DD (بدون منطقة زمنية).
  TextColumn get expiryDate => text().withLength(min: 10, max: 10)();

  /// تكلفة الوحدة بالأغورة.
  IntColumn get unitCost => integer()();

  /// أسعار بيع هذه الكمية إن اختلفت عن بطاقة الصنف، بصيغة [packUnits] ومعها
  /// الوحدة الأساسية. null = سعر البطاقة (أُضيف في نسخة الجداول 5).
  TextColumn get saleUnits => text().nullable()();

  @override
  List<String> get customConstraints => [
    'CHECK (unit_cost >= 0)',
    "CHECK (expiry_date GLOB '[0-9][0-9][0-9][0-9]-[0-1][0-9]-[0-3][0-9]')",
  ];
}

/// حركات المخزون: المصدر الوحيد للكميات. ثابتة؛ التصحيح بحركة عكسية.
class StockMovements extends Table with RecordColumns {
  TextColumn get medicineId => text().references(Medicines, #id)();
  TextColumn get batchId => text().references(Batches, #id)();

  /// opening | purchase | sale | sale_return | purchase_return | damage |
  /// adjustment | reversal
  TextColumn get type => text()();

  /// موجب = دخول للمخزون، سالب = خروج.
  IntColumn get qtyDelta => integer()();
  IntColumn get unitCost => integer()();
  TextColumn get sourceTable => text().nullable()();
  TextColumn get sourceId => text().nullable()();
  TextColumn get reversesId =>
      text().nullable().unique().references(StockMovements, #id)();
  TextColumn get note => text().nullable()();

  @override
  List<String> get customConstraints => [
    'CHECK (unit_cost >= 0)',
    "CHECK ((type IN ('opening','purchase','sale_return') AND qty_delta > 0)"
        " OR (type IN ('sale','purchase_return','damage') AND qty_delta < 0)"
        " OR (type = 'adjustment' AND qty_delta <> 0)"
        " OR (type = 'reversal' AND qty_delta <> 0 AND reverses_id IS NOT NULL))",
  ];
}
