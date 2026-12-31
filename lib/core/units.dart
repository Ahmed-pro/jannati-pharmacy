import 'dart:convert';

import 'money.dart';

/// أنواع وحدات البيع الشائعة في الصيدلية. يمكن أيضًا كتابة نوع غير موجود.
const medicineUnits = <String>[
  'علبة',
  'شريط',
  'حبة',
  'كبسولة',
  'قارورة',
  'شراب',
  'نقط',
  'بخاخ',
  'بخاخ أنف',
  'حقنة',
  'أمبولة',
  'فيال',
  'مرهم',
  'كريم',
  'جل',
  'لوشن',
  'تحاميل',
  'لبوس مهبلي',
  'قطرة عين',
  'قطرة أذن',
  'أكياس (فوار/بودرة)',
  'حليب أطفال',
  'لصقة',
  'شاش/ضماد',
  'جهاز/أداة',
  'قطعة',
];

/// وحدة بيع لصنف: اسمها، وكم تساوي من الوحدة الأساسية، وسعرها.
///
/// المخزون يُعد دائمًا بالوحدة الأساسية (أصغر وحدة تُباع، مثل الحبة)،
/// فبيع علبة من 28 حبة ينقص 28.
class SaleUnit {
  const SaleUnit({
    required this.name,
    required this.factor,
    required this.price,
  });
  final String name;
  final int factor;
  final Money price;

  @override
  bool operator ==(Object other) =>
      other is SaleUnit &&
      other.name == name &&
      other.factor == factor &&
      other.price == price;

  @override
  int get hashCode => Object.hash(name, factor, price);

  @override
  String toString() => '$name×$factor=$price';
}

/// يحفظ الوحدات الأكبر (شريط، علبة...) كنص JSON، أو null إن لم توجد.
String? encodePackUnits(List<SaleUnit> packs) => packs.isEmpty
    ? null
    : jsonEncode([
        for (final p in [...packs]..sort((a, b) => a.factor - b.factor))
          {'name': p.name, 'qty': p.factor, 'price': p.price.agorot},
      ]);

List<SaleUnit> decodePackUnits(String? json) => json == null || json.isEmpty
    ? const []
    : [
        for (final p in jsonDecode(json) as List)
          SaleUnit(
            name: (p as Map)['name'] as String,
            factor: p['qty'] as int,
            price: Money(p['price'] as int),
          ),
      ];

/// توحيد كتابة الوحدة: "علبه" و"علبة " تصبح "علبة". غير المعروف يبقى كما كُتب.
String normalizeUnit(String s) {
  String key(String v) =>
      v.trim().replaceAll(RegExp(r'\s+'), ' ').replaceAll('ه', 'ة');
  final k = key(s);
  return medicineUnits.where((u) => key(u) == k).firstOrNull ?? s.trim();
}

/// يصف كمية بالوحدات من الأكبر للأصغر: "2 علبة + 5 حبة".
String describeQty(int qty, List<SaleUnit> units) {
  if (qty <= 0 || units.length < 2) {
    final name = units.isEmpty ? '' : units.first.name;
    return name.isEmpty ? '$qty' : '$qty $name';
  }
  final parts = <String>[];
  var left = qty;
  for (final u in [...units]..sort((a, b) => b.factor - a.factor)) {
    final n = left ~/ u.factor;
    if (n > 0) parts.add('$n ${u.name}');
    left -= n * u.factor;
  }
  return parts.join(' + ');
}

/// كمية بالوحدة الأساسية مع اسمها، وفقط لصنف له أكثر من وحدة حتى لا
/// يُظن أن العدد علب: "84 حبة". غير ذلك العدد وحده.
String baseQtyLabel(int qty, String? unit, String? packUnits) =>
    packUnits == null || unit == null ? '$qty' : '$qty $unit';

/// قيمة كمية بسعر البيع: العلب الكاملة بسعر العلبة، والباقي بالشريط ثم الحبة.
Money saleValueOf(int qty, List<SaleUnit> units) {
  var left = qty;
  var total = const Money.zero();
  for (final u in [...units]..sort((a, b) => b.factor - a.factor)) {
    total += u.price.times(left ~/ u.factor);
    left %= u.factor;
  }
  return total;
}

/// سعر مقترح لجزء من العلبة: سعرها ÷ [parts] مقرّبًا لأعلى 10 أغورات.
Money suggestPartPrice(Money box, int parts) =>
    Money((box.agorot + parts * 10 - 1) ~/ (parts * 10) * 10);

/// تكلفة الوحدة الصغيرة بعد أن صارت العلبة [to] وحدات بدل [from].
Money rescaleCost(Money unitCost, int from, int to) =>
    Money((unitCost.agorot * from * 2 + to) ~/ (to * 2));

/// كمية [qty] بعد إعادة تقسيم علبة من [from] وحدات إلى [to].
///
/// نفس الوحدة (حبة وحبة) تعني أن العدد القديم كان خطأ: كل علبة، ولو كانت
/// مفتوحة، يزيد أو ينقص فيها الفرق. وحدة مختلفة (شريط صار حبات) تُحوّل
/// بالنسبة، والكسر يُهمل ويصححه المستخدم.
int resplitQty(int qty, int from, int to, {required bool sameBase}) {
  if (!sameBase) return qty * to ~/ from;
  final boxes = (qty + from - 1) ~/ from;
  final n = qty + boxes * (to - from);
  return n < 0 ? 0 : n;
}

/// يوزع مبلغ كمية على وحداتها الأساسية بدون فقد أي أغورة: يعيد (كمية، سعر)
/// بسعر واحد إن انقسم المبلغ، وإلا بسعرين الفرق بينهما أغورة.
List<(int, Money)> splitCost(Money total, int qty) {
  final low = total.agorot ~/ qty;
  final extra = total.agorot - low * qty;
  return [
    if (qty > extra) (qty - extra, Money(low)),
    if (extra > 0) (extra, Money(low + 1)),
  ];
}

/// الوحدة المشتركة بين تقسيم قديم وجديد، وبها تتحول الكميات والأسعار.
class UnitLink {
  const UnitLink(this.from, this.to, {required this.sameBase});
  final SaleUnit from;
  final SaleUnit to;

  /// أصغر وحدة بقيت كما هي (حبة وحبة).
  final bool sameBase;
  bool get converts => from.factor != to.factor;
  int convert(int qty) => !converts || qty <= 0
      ? qty
      : resplitQty(qty, from.factor, to.factor, sameBase: sameBase);
}

/// أكبر وحدة موجودة في الاثنين (العلبة غالبًا)، وإلا أكبر وحدة مع أكبر وحدة.
/// صنف بلا وحدة يُعد بالعلبة.
UnitLink linkUnits(List<SaleUnit> from, List<SaleUnit> to) {
  String key(SaleUnit u) => u.name.isEmpty ? 'علبة' : normalizeUnit(u.name);
  SaleUnit top(Iterable<SaleUnit> l) =>
      l.reduce((a, b) => b.factor > a.factor ? b : a);
  final common = from.where((a) => to.any((b) => key(a) == key(b)));
  final a = top(common.isEmpty ? from : common);
  final b = common.isEmpty ? top(to) : to.firstWhere((u) => key(u) == key(a));
  SaleUnit base(List<SaleUnit> l) => l.firstWhere((u) => u.factor == 1);
  return UnitLink(a, b, sameBase: key(base(from)) == key(base(to)));
}
