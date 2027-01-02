import 'dart:convert';

import '../core/categories.dart';
import '../core/format.dart';
import '../core/medical.dart';
import '../core/money.dart';
import '../core/units.dart';
import '../data/db/database.dart';
import 'payload.dart';

/// حقل يختلف بين نسختي سجل عُدّل على جهازين.
typedef FieldDiff = ({String label, String here, String there});

/// ما يُقارن، باسمه كما في شاشات الإدخال.
const _labels = {
  'trade_name': 'الاسم',
  'name': 'الاسم',
  'sale_price': 'سعر البيع',
  'purchase_price': 'سعر الشراء',
  'pack_units': 'وحدات البيع',
  'unit': 'أصغر وحدة',
  'barcode': 'الباركود',
  'scientific_name': 'الاسم العلمي',
  'manufacturer': 'الشركة المصنّعة',
  'category': 'التصنيف',
  'form': 'الشكل',
  'min_stock': 'الحد الأدنى',
  'allow_discount': 'يقبل الخصم',
  'phone': 'الهاتف',
  'address': 'العنوان',
  'notes': 'ملاحظات',
  'credit_limit': 'حد الدين',
  'hire_date': 'بداية العمل',
  'value': 'القيمة',
  'detail': 'النص',
  'source': 'المصدر',
  'archived': 'مخفي',
};

String _show(String field, Object? v) {
  if (v == null || v == '') return 'فارغ';
  return switch (field) {
    'sale_price' ||
    'purchase_price' ||
    'credit_limit' => Money((v as num).toInt()).format(),
    'archived' || 'allow_discount' => v == 1 || v == true ? 'نعم' : 'لا',
    'pack_units' => decodePackUnits(
      '$v',
    ).map((u) => '${u.name} ${u.price}').join('، '),
    'category' => categoryLabel('$v') ?? '$v',
    'form' => DrugForm.of('$v')?.label ?? '$v',
    'value' => suitLabels[v] ?? '$v',
    'hire_date' => dateText('$v'),
    _ => '$v',
  };
}

/// اسم السجل، وما يختلف فيه بين هذا الجهاز والجهاز الآخر، فيُختار عن معرفة.
Future<({String? name, List<FieldDiff> fields})> conflictDiff(
  AppDatabase db,
  SyncConflict c,
) async {
  final here = await readRow(db, c.entityTable, c.entityId);
  final there = c.remotePayload == null
      ? null
      : jsonDecode(c.remotePayload!) as Map<String, Object?>;
  final name = here?['trade_name'] ?? here?['name'];
  if (here == null || there == null) {
    return (name: name as String?, fields: const <FieldDiff>[]);
  }
  return (
    name: name as String?,
    fields: [
      for (final MapEntry(:key, value: label) in _labels.entries)
        if (here.containsKey(key) && there.containsKey(key))
          if ((_show(key, here[key]), _show(key, there[key]))
              case (final a, final b) when a != b)
            (label: label, here: a, there: b),
    ],
  );
}
