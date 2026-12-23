import '../../core/money.dart';
import '../../core/units.dart';
import '../db/database.dart';
import 'medicines_repo.dart';

/// ماذا نفعل بدواء موجود منه كمية بسعر قديم وكمية بسعر جديد؟
enum PricePolicy {
  oldFirst(
    'السعر القديم أولًا',
    'يبيع الكمية القديمة بسعرها، وعندما تخلص ينتقل للسعر الجديد',
  ),
  newFirst(
    'السعر الجديد أولًا',
    'يبيع الكمية الجديدة بسعرها، وعندما تخلص يرجع للسعر القديم',
  ),
  average(
    'المتوسط بين السعرين',
    'يبيع كل الكمية بمتوسط السعرين حتى تخلص إحداهما',
  );

  const PricePolicy(this.label, this.description);
  final String label;
  final String description;

  static const settingKey = 'price_policy';

  static Future<PricePolicy> load(AppDatabase db) async {
    final v = await db.getSetting(settingKey);
    return values.where((p) => p.name == v).firstOrNull ?? oldFirst;
  }

  Future<void> save(AppDatabase db) => db.setSetting(settingKey, name);
}

/// كمية من صنف لها نفس أسعار البيع.
class PriceTier {
  const PriceTier({
    required this.key,
    required this.units,
    required this.batches,
  });

  /// أسعار هذه الكمية كنص ثابت، أو null إن كان للصنف سعر واحد (أو متوسط).
  final String? key;
  final List<SaleUnit> units;
  final List<BatchStock> batches;

  int get qty => batches.fold(0, (s, b) => s + b.qty);

  Money? priceOf(String? unit, int factor) => units
      .where((u) => u.factor == factor && (unit == null || u.name == unit))
      .firstOrNull
      ?.price;

  /// سعر أكبر وحدة للعرض: "12.00 ₪ (علبة)".
  String get label {
    final u = units.reduce((a, b) => b.factor > a.factor ? b : a);
    return u.name.isEmpty
        ? u.price.format()
        : '${u.price.format()} (${u.name})';
  }
}

bool _sameShape(List<SaleUnit> a, List<SaleUnit> b) =>
    a.length == b.length &&
    a.every((x) => b.any((y) => y.name == x.name && y.factor == x.factor));

/// أسعار بيع تشغيلة: أسعارها الخاصة إن وُجدت، وإلا أسعار بطاقة الصنف.
/// تعديل السعر من بطاقة الصنف يلغي الأسعار الخاصة الأقدم منه.
List<SaleUnit> unitsOfBatch(Medicine m, BatchStock b) {
  if (b.saleUnits == null || b.createdAt < (m.priceSetAt ?? 0)) {
    return m.saleUnits;
  }
  final own = decodePackUnits(b.saleUnits);
  return _sameShape(own, m.saleUnits) ? own : m.saleUnits;
}

/// يجمع التشغيلات حسب سعر البيع، من الأقدم للأحدث.
List<PriceTier> priceGroups(Medicine m, List<BatchStock> batches) {
  final card = encodePackUnits(m.saleUnits)!;
  final groups = <String, List<BatchStock>>{};
  for (final b in batches.where((b) => b.qty > 0)) {
    groups.putIfAbsent(encodePackUnits(unitsOfBatch(m, b))!, () => []).add(b);
  }
  int age(List<BatchStock> l) =>
      l.map((b) => b.createdAt).reduce((a, b) => a < b ? a : b);
  final keys = groups.keys.toList()
    ..sort((a, b) {
      final c = age(groups[a]!).compareTo(age(groups[b]!));
      if (c != 0) return c;
      // نفس اللحظة: سعر البطاقة هو الأقدم.
      return (a == card ? 0 : 1) - (b == card ? 0 : 1);
    });
  return [
    for (final k in keys)
      PriceTier(key: k, units: decodePackUnits(k), batches: groups[k]!),
  ];
}

/// ما يُباع الآن وبأي سعر، بترتيب البيع حسب إعداد الصيدلية.
/// سعر واحد = عنصر واحد بمفتاح null، فيبقى البيع كما كان تمامًا.
List<PriceTier> priceTiers(
  Medicine m,
  List<BatchStock> batches,
  PricePolicy policy,
) {
  final groups = priceGroups(m, batches);
  if (groups.isEmpty) return const [];
  if (groups.length == 1) {
    return [
      PriceTier(
        key: null,
        units: groups.single.units,
        batches: groups.single.batches,
      ),
    ];
  }
  return switch (policy) {
    PricePolicy.oldFirst => groups,
    PricePolicy.newFirst => groups.reversed.toList(),
    PricePolicy.average => [
      PriceTier(
        key: null,
        units: [
          for (final u in groups.first.units)
            SaleUnit(
              name: u.name,
              factor: u.factor,
              price: _average([
                for (final g in groups) g.priceOf(u.name, u.factor)!,
              ]),
            ),
        ],
        batches: [for (final g in groups) ...g.batches],
      ),
    ],
  };
}

Money _average(List<Money> prices) {
  final sum = prices.fold(0, (s, p) => s + p.agorot);
  return Money((sum * 2 + prices.length) ~/ (prices.length * 2));
}

/// سعر بيع كمية محددة من وحدة، ومن أي كمية تُصرف.
class PriceQuote {
  const PriceQuote({
    required this.key,
    required this.price,
    required this.tierQty,
    required this.count,
  });

  /// null = تُصرف من أي كمية متوفرة.
  final String? key;
  final Money price;

  /// كل الكمية بهذا السعر (بالوحدة الأساسية)، وnull بلا حد غير المتوفر كله.
  final int? tierQty;

  /// كم وحدة يمكن بيعها الآن بهذا السعر.
  final int count;
}

/// أول سعر يكفي لوحدة واحدة على الأقل بعد خصم ما في السلة.
/// [reserved] كمية السلة من هذا السعر، و[reservedAll] كلها.
/// إن لم تكفِ أي كمية وحدها (علبة موزعة بين سعرين) تُباع بآخر سعر.
PriceQuote? quotePrice(
  List<PriceTier> tiers, {
  required String? unit,
  required int factor,
  required int Function(String? key) reserved,
  required int reservedAll,
}) {
  final left = tiers.fold(0, (s, t) => s + t.qty) - reservedAll;
  if (left < factor) return null;
  for (final t in tiers) {
    final free = t.key == null ? left : t.qty - reserved(t.key);
    final n = (free < left ? free : left) ~/ factor;
    final price = t.priceOf(unit, factor);
    if (n > 0 && price != null) {
      return PriceQuote(
        key: t.key,
        price: price,
        tierQty: t.key == null ? null : t.qty,
        count: n,
      );
    }
  }
  final price = tiers.last.priceOf(unit, factor);
  return price == null
      ? null
      : PriceQuote(key: null, price: price, tierQty: null, count: 1);
}

/// يغيّر سعر وحدة ويضبط بقية الوحدات بنفس النسبة (لأقرب 10 أغورات للأعلى).
/// [explicit] أسعار كتبها المستخدم بنفسه فلا تُحسب.
List<SaleUnit> repriceUnits(
  List<SaleUnit> units,
  String unit,
  Money price, {
  Map<String, Money> explicit = const {},
}) {
  final from = units.firstWhere((u) => u.name == unit);
  Money scaled(SaleUnit u) {
    if (from.price == price) return u.price;
    if (!from.price.isPositive || !u.price.isPositive) {
      return u.factor < from.factor
          ? suggestPartPrice(price, from.factor ~/ u.factor)
          : price.times(u.factor ~/ from.factor);
    }
    final d = from.price.agorot * 10;
    return Money((u.price.agorot * price.agorot + d - 1) ~/ d * 10);
  }

  return [
    for (final u in units)
      SaleUnit(
        name: u.name,
        factor: u.factor,
        price: u.name == unit ? price : explicit[u.name] ?? scaled(u),
      ),
  ];
}
