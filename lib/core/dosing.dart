/// حساب جرعة الطفل من قاعدة موثقة ومعتمدة. كل الأرقام من القاعدة؛ لا توجد هنا
/// جرعة افتراضية ولا تقدير للوزن من العمر.
library;

import 'dart:math';

import 'medical.dart';
import 'plural.dart';

const daysPerMonth = 30.4375;
const daysPerYear = 365.25;

enum AgeUnit {
  day('يوم', 'أيام', 1),
  month('شهر', 'أشهر', daysPerMonth),
  year('سنة', 'سنوات', daysPerYear);

  const AgeUnit(this.label, this.plural, this.days);
  final String label;
  final String plural;
  final double days;
}

class Age {
  const Age(this.value, this.unit);
  final double value;
  final AgeUnit unit;
  double get days => value * unit.days;

  /// بعد «من عمر» و«أقل من»: سنتين، 6 أشهر، 12 سنة.
  String get label {
    final n = value.toInt();
    if (value != n) return '${plainNumber(value)} ${unit.label}';
    return switch (unit) {
      AgeUnit.day => arabicCount(n, 'يوم', 'يومين', 'أيام', 'يومًا', 'يوم'),
      AgeUnit.month => arabicCount(n, 'شهر', 'شهرين', 'أشهر', 'شهرًا', 'شهر'),
      AgeUnit.year => arabicCount(n, 'سنة', 'سنتين', 'سنوات', 'سنة', 'سنة'),
    };
  }

  Map<String, Object?> toJson() => {'v': value, 'u': unit.name};
  static Age? fromJson(Object? j) => j is Map
      ? Age((j['v'] as num).toDouble(), AgeUnit.values.byName(j['u'] as String))
      : null;
}

enum DoseVerdict {
  dose('جرعة'),
  doctor('بإشراف طبيب فقط'),
  forbidden('ممنوع');

  const DoseVerdict(this.label);
  final String label;
}

/// وحدة الجرعة. الكتلة والوحدة الدولية تُحوّل إلى مل حسب التركيز، والباقي
/// يُعطى كما كُتب في المصدر.
const doseUnitLabels = {
  'mg': 'ملغ',
  'g': 'غم',
  'mcg': 'مكغ',
  'IU': 'وحدة دولية',
  'ml': 'مل',
  'drop': 'نقطة',
  'puff': 'بخة',
  'unit': 'حبة',
};

/// كمية بوحدتها: «5 مل»، «حبة أو حبتين»، «10 إلى 15 ملغ».
String amountText(double a, double b, String unit, [DrugForm? form]) {
  final counted = switch (unit) {
    'drop' => Counted.drop,
    'puff' => Counted.puff,
    'unit' => form?.piece ?? Counted.tablet,
    _ => null,
  };
  if (counted != null) return counted.range(a, b);
  final u = doseUnitLabels[unit] ?? unit;
  return a == b
      ? '${plainNumber(b)} $u'
      : '${plainNumber(a)} إلى ${plainNumber(b)} $u';
}

String _timesCount(int n) =>
    arabicCount(n, 'مرة واحدة', 'مرتين', 'مرات', 'مرة', 'مرة');

/// «مرتين باليوم»، «حتى 4 مرات باليوم»، «3 إلى 4 مرات باليوم».
String timesText(int a, int b) => a == b
    ? '${_timesCount(b)} باليوم'
    : a > 1
    ? '$a إلى ${_timesCount(b)} باليوم'
    : b == 2
    ? 'مرة أو مرتين باليوم'
    : 'حتى ${_timesCount(b)} باليوم';

String hoursText(double h) => h == h.roundToDouble()
    ? arabicCount(h.toInt(), 'ساعة', 'ساعتين', 'ساعات', 'ساعة', 'ساعة')
    : '${plainNumber(h)} ساعة';

class DoseRule {
  const DoseRule({
    required this.verdict,
    this.indication,
    this.ageFrom,
    this.ageTo,
    this.weightFrom,
    this.weightTo,
    this.byWeight = true,
    this.perDay = false,
    this.min,
    this.max,
    this.unit = 'mg',
    this.timesMin,
    this.timesMax,
    this.gapHours,
    this.maxSingle,
    this.maxDaily,
    this.maxDailyPerKg,
    this.duration,
    this.note,
  });

  final DoseVerdict verdict;

  /// لأي حالة (حرارة، التهاب أذن...). null = عام.
  final String? indication;

  /// من [ageFrom] إلى أقل من [ageTo].
  final Age? ageFrom;
  final Age? ageTo;
  final double? weightFrom;
  final double? weightTo;

  /// الجرعة لكل كيلوغرام، وإلا فهي كمية ثابتة لهذا العمر أو الوزن.
  final bool byWeight;

  /// الرقم لليوم كله ويُقسم على عدد المرات، وإلا فهو للمرة الواحدة.
  final bool perDay;
  final double? min;
  final double? max;
  final String unit;
  final int? timesMin;
  final int? timesMax;
  final double? gapHours;

  /// الحدود القصوى بنفس [unit].
  final double? maxSingle;
  final double? maxDaily;
  final double? maxDailyPerKg;
  final String? duration;
  final String? note;

  bool get needsWeight =>
      weightFrom != null ||
      weightTo != null ||
      verdict == DoseVerdict.dose && (byWeight || maxDailyPerKg != null);

  String get band =>
      [?ageBand, if (weightBand != null) 'وزن $weightBand'].join('، ');

  String? get ageBand => ageFrom != null && ageTo != null
      ? 'من ${ageFrom!.label} إلى أقل من ${ageTo!.label}'
      : ageFrom != null
      ? 'من عمر ${ageFrom!.label}'
      : ageTo != null
      ? 'أقل من ${ageTo!.label}'
      : null;

  String? get weightBand => weightFrom != null && weightTo != null
      ? '${plainNumber(weightFrom!)} إلى أقل من ${plainNumber(weightTo!)} كغ'
      : weightFrom != null
      ? '${plainNumber(weightFrom!)} كغ فأكثر'
      : weightTo != null
      ? 'أقل من ${plainNumber(weightTo!)} كغ'
      : null;

  /// لا تختلف عن [o] إلا بالوزن وكمية المرة: تُعرضان في جدول واحد.
  bool sameTable(DoseRule o) {
    (Object?,) key(DoseRule r) => (
      r.verdict != DoseVerdict.dose ||
              r.byWeight ||
              r.perDay ||
              r.weightBand == null ||
              r.problems().isNotEmpty
          ? r
          : (
              r.ageBand,
              r.indication,
              r.unit,
              r.timesMin,
              r.timesMax,
              r.limits().join(),
              r.note,
            ),
    );
    return key(this) == key(o);
  }

  /// من [from] إلى أقل من [to] بالأيام: القاعدة تشمل شيئًا منها.
  bool touchesAge(double from, double to) =>
      (ageFrom?.days ?? 0) < to - 1e-6 &&
      (ageTo?.days ?? double.infinity) > from + 1e-6;

  /// تشملها كلها.
  bool coversAge(double from, double to) =>
      (ageFrom?.days ?? 0) <= from + 1e-6 &&
      (ageTo?.days ?? double.infinity) >= to - 1e-6;

  /// ما يبقى من القاعدة للأعمار خارج [from]–[to].
  List<DoseRule> outsideAge(Age? from, Age? to) =>
      !touchesAge(from?.days ?? 0, to?.days ?? double.infinity)
      ? [this]
      : [
          if (from != null && (ageFrom?.days ?? 0) < from.days - 1e-6)
            _forAge(ageFrom, from),
          if (to != null && (ageTo?.days ?? double.infinity) > to.days + 1e-6)
            _forAge(to, ageTo),
        ];

  DoseRule _forAge(Age? from, Age? to) => DoseRule(
    verdict: verdict,
    indication: indication,
    ageFrom: from,
    ageTo: to,
    weightFrom: weightFrom,
    weightTo: weightTo,
    byWeight: byWeight,
    perDay: perDay,
    min: min,
    max: max,
    unit: unit,
    timesMin: timesMin,
    timesMax: timesMax,
    gapHours: gapHours,
    maxSingle: maxSingle,
    maxDaily: maxDaily,
    maxDailyPerKg: maxDailyPerKg,
    duration: duration,
    note: note,
  );

  /// كم يُعطى وكم مرة، كما يُقال للزبون: بالمل للسائل وبالحبة للحبوب إن كان
  /// تركيز الدواء معروفًا.
  String text({Ingredient? ingredient, DrugForm? form}) {
    if (verdict != DoseVerdict.dose) return verdict.label;
    if (problems().isNotEmpty) return 'الجرعة غير مكتملة';
    final amount = amountText(min!, max!, unit, form);
    final day = perDay ? 'باليوم، مقسومة على ${_timesCount(timesMax!)}' : null;
    final times = timesText(timesMin!, timesMax!);
    if (byWeight) {
      return day == null ? '$amount لكل كغ، $times' : '$amount لكل كغ $day';
    }
    if (day != null) return '$amount $day';
    return '${once(ingredient: ingredient, form: form)}، $times';
  }

  /// كمية المرة الواحدة كما تُقاس: «5 مل (160 ملغ)».
  String once({Ingredient? ingredient, DrugForm? form}) {
    final amount = amountText(min!, max!, unit, form);
    final (measure, _) = _measure(this, min!, max!, ingredient, form);
    return measure == null ? amount : '$measure ($amount)';
  }

  /// الحدود التي لا يقولها [text] وحده.
  List<String> limits([DrugForm? form]) {
    if (verdict != DoseVerdict.dose) return const [];
    String upTo(double v) => amountText(v, v, unit, form);
    final total = (max ?? 0) * (timesMax ?? 0);
    final said = !byWeight && !perDay && ((maxDaily ?? 0) - total).abs() < 1e-6;
    return [
      if (gapHours != null) 'بين الجرعتين ${hoursText(gapHours!)} على الأقل',
      if (maxSingle != null && byWeight) 'أقصى حد للمرة ${upTo(maxSingle!)}',
      if (maxDaily != null && !said) 'أقصى حد باليوم ${upTo(maxDaily!)}',
      if (maxDailyPerKg != null)
        'أقصى حد باليوم ${upTo(maxDailyPerKg!)} لكل كغ',
      if (duration != null) 'المدة: $duration',
    ];
  }

  /// ما ينقص القاعدة لتُحفظ. فارغ = صالحة.
  List<String> problems() {
    final out = <String>[];
    if (ageFrom == null &&
        ageTo == null &&
        weightFrom == null &&
        weightTo == null) {
      out.add('حدد العمر أو الوزن الذي تنطبق عليه القاعدة');
    }
    if (ageFrom != null && ageTo != null && ageFrom!.days >= ageTo!.days) {
      out.add('العمر «من» يجب أن يكون أصغر من «إلى»');
    }
    if (weightFrom != null && weightTo != null && weightFrom! >= weightTo!) {
      out.add('الوزن «من» يجب أن يكون أصغر من «إلى»');
    }
    if (verdict != DoseVerdict.dose) return out;
    final numbers = [
      min,
      max,
      maxSingle,
      maxDaily,
      maxDailyPerKg,
      gapHours,
      weightFrom,
      weightTo,
    ];
    if (numbers.any((n) => n != null && (n <= 0 || !n.isFinite))) {
      out.add('كل الأرقام يجب أن تكون أكبر من صفر');
    }
    if (min == null || max == null) {
      out.add('اكتب الجرعة');
    } else if (min! > max!) {
      out.add('أقل جرعة أكبر من أعلى جرعة');
    }
    if (timesMin == null || timesMax == null || timesMin! < 1) {
      out.add('اكتب كم مرة باليوم');
    } else if (timesMin! > timesMax!) {
      out.add('أقل عدد مرات أكبر من أعلى عدد');
    } else if (perDay && timesMin != timesMax) {
      out.add('جرعة اليوم المقسمة تحتاج عدد مرات واحدًا');
    }
    // طفل ثقيل الوزن: بلا حد أقصى ثابت قد تتجاوز جرعته جرعة البالغ.
    if (byWeight && maxSingle == null && maxDaily == null) {
      out.add('الجرعة حسب الوزن تحتاج حدًا أقصى للمرة أو لليوم');
    }
    if (maxDaily == null && maxDailyPerKg == null) {
      out.add('اكتب الحد الأقصى باليوم');
    }
    return out;
  }

  Map<String, Object?> toJson() => {
    'indication': ?indication,
    'age_from': ?ageFrom?.toJson(),
    'age_to': ?ageTo?.toJson(),
    'weight_from': ?weightFrom,
    'weight_to': ?weightTo,
    if (verdict == DoseVerdict.dose) ...{
      'by_weight': byWeight,
      'per_day': perDay,
      'min': min,
      'max': max,
      'unit': unit,
      'times_min': timesMin,
      'times_max': timesMax,
      'gap_hours': ?gapHours,
      'max_single': ?maxSingle,
      'max_daily': ?maxDaily,
      'max_daily_kg': ?maxDailyPerKg,
      'duration': ?duration,
    },
    'note': ?note,
  };

  static DoseRule fromJson(String? verdict, Map<String, Object?> j) {
    double? n(String k) => (j[k] as num?)?.toDouble();
    return DoseRule(
      // حكم لا يعرفه هذا الإصدار يُعامل كأنه يحتاج طبيبًا، لا كجرعة.
      verdict:
          DoseVerdict.values.where((v) => v.name == verdict).firstOrNull ??
          DoseVerdict.doctor,
      indication: j['indication'] as String?,
      ageFrom: Age.fromJson(j['age_from']),
      ageTo: Age.fromJson(j['age_to']),
      weightFrom: n('weight_from'),
      weightTo: n('weight_to'),
      byWeight: j['by_weight'] as bool? ?? true,
      perDay: j['per_day'] as bool? ?? false,
      min: n('min'),
      max: n('max'),
      unit: j['unit'] as String? ?? 'mg',
      timesMin: (j['times_min'] as num?)?.toInt(),
      timesMax: (j['times_max'] as num?)?.toInt(),
      gapHours: n('gap_hours'),
      maxSingle: n('max_single'),
      maxDaily: n('max_daily'),
      maxDailyPerKg: n('max_daily_kg'),
      duration: j['duration'] as String?,
      note: j['note'] as String?,
    );
  }
}

/// جرعة محسوبة لطفل. [low] و[high] للمرة الواحدة بوحدة [DoseRule.unit].
class ChildDose {
  const ChildDose({
    required this.rule,
    required this.low,
    required this.high,
    required this.dailyMax,
    required this.capped,
    this.form,
    this.measure,
    this.measureNote,
  });
  final DoseRule rule;
  final DrugForm? form;
  final double low;
  final double high;
  final double dailyMax;

  /// الحساب بالوزن تجاوز الحد الأقصى فأُنزل إليه.
  final bool capped;

  /// الجرعة بالمل أو بالحبات حسب تركيز هذا المستحضر، أو null.
  final String? measure;

  /// لماذا لا تُحوّل، أو تنبيه عند القياس.
  final String? measureNote;

  String get amount {
    final (a, b) = (doseFloor(low), doseFloor(high));
    return amountText(a, b, rule.unit, form);
  }

  String get dailyMaxText {
    final v = doseFloor(dailyMax);
    return amountText(v, v, rule.unit, form);
  }

  String get times => timesText(rule.timesMin!, rule.timesMax!);
}

/// نتيجة الحساب: إما جرعات، أو سبب واحد واضح لعدم إعطاء رقم.
class DoseAnswer {
  const DoseAnswer({
    this.doses = const [],
    this.stops = const [],
    this.askWeight = false,
  });
  final List<ChildDose> doses;

  /// قواعد «ممنوع» أو «بإشراف طبيب» التي تنطبق.
  final List<DoseRule> stops;

  /// الجرعة هنا تعتمد على الوزن: لا رقم بالعمر وحده.
  final bool askWeight;

  bool get nothing => doses.isEmpty && stops.isEmpty && !askWeight;
}

/// رقم الجرعة مقرّبًا للأسفل دائمًا، فلا يتجاوز الحد بالتقريب.
double doseFloor(double v) => _floor(v, v >= 100 ? 0 : (v >= 10 ? 1 : 2));

double _floor(double v, int digits) {
  final p = pow(10, digits).toDouble();
  return (v * p + 1e-6).floorToDouble() / p;
}

/// [rules] القواعد المعتمدة لهذا الدواء فقط. [weightKg] null = غير معروف.
/// [ingredient] تركيز المستحضر، و[form] شكله.
DoseAnswer childDose(
  List<DoseRule> rules, {
  required Age age,
  double? weightKg,
  Ingredient? ingredient,
  DrugForm? form,
}) {
  final byAge = [
    for (final r in rules)
      if ((r.ageFrom == null || age.days >= r.ageFrom!.days - 1e-6) &&
          (r.ageTo == null || age.days < r.ageTo!.days - 1e-6))
        r,
  ];
  // ممنوع لهذا العمر مهما كان الوزن.
  final banned = [
    for (final r in byAge)
      if (r.verdict == DoseVerdict.forbidden && !r.needsWeight) r,
  ];
  if (banned.any((r) => r.indication == null)) return DoseAnswer(stops: banned);
  if (weightKg == null && byAge.any((r) => r.needsWeight)) {
    return DoseAnswer(stops: banned, askWeight: true);
  }
  final fits = [
    for (final r in byAge)
      if ((r.weightFrom == null || weightKg! >= r.weightFrom!) &&
          (r.weightTo == null || weightKg! < r.weightTo!))
        r,
  ];
  bool stoppedBy(DoseVerdict v, DoseRule d) => fits.any(
    (r) =>
        r.verdict == v &&
        (r.indication == null ||
            d.indication != null &&
                nameKey(r.indication!) == nameKey(d.indication!)),
  );
  final forbidden = fits.where((r) => r.verdict == DoseVerdict.forbidden);
  if (forbidden.any((r) => r.indication == null)) {
    return DoseAnswer(stops: forbidden.toList());
  }
  final stops = [
    ...forbidden,
    ...fits.where((r) => r.verdict == DoseVerdict.doctor),
  ];
  final candidates = [
    for (final r in fits)
      if (r.verdict == DoseVerdict.dose &&
          r.problems().isEmpty &&
          !stoppedBy(DoseVerdict.forbidden, r) &&
          !stoppedBy(DoseVerdict.doctor, r))
        r,
  ];
  // قاعدة بالوزن وأخرى بالعمر لنفس الحالة: الوزن هو المعتمد.
  final doses = [
    for (final r in candidates)
      if (r.needsWeight ||
          !candidates.any(
            (o) =>
                o.needsWeight &&
                nameKey(o.indication ?? '') == nameKey(r.indication ?? ''),
          ))
        _compute(r, weightKg, ingredient, form),
  ];
  return DoseAnswer(doses: doses, stops: stops);
}

ChildDose _compute(
  DoseRule r,
  double? weightKg,
  Ingredient? ingredient,
  DrugForm? form,
) {
  final k =
      (r.byWeight ? weightKg! : 1.0) /
      (r.perDay ? r.timesMax!.toDouble() : 1.0);
  final wanted = r.max! * k;
  final daily = [
    ?r.maxDaily,
    if (r.maxDailyPerKg != null) r.maxDailyPerKg! * weightKg!,
  ].reduce(min);
  final high = [wanted, ?r.maxSingle, daily / r.timesMax!].reduce(min);
  final low = min(r.min! * k, high);
  final (measure, note) = _measure(r, low, high, ingredient, form);
  return ChildDose(
    rule: r,
    low: low,
    high: high,
    dailyMax: daily,
    capped: high < wanted - 1e-9,
    form: form,
    measure: measure,
    measureNote: note,
  );
}

/// الجرعة بما يُقاس فعلًا: مل للسائل، أو حبات كاملة.
(String?, String?) _measure(
  DoseRule r,
  double low,
  double high,
  Ingredient? i,
  DrugForm? form,
) {
  if (!strengthUnitLabels.containsKey(r.unit)) return (null, null);
  if (i?.amount == null) {
    return (null, 'اكتب تركيز الدواء في بطاقته حتى تُحسب الجرعة بالمل');
  }
  final each = convertAmount(i!.amount!, i.unit!, r.unit);
  if (each == null) {
    return (null, 'وحدة التركيز غير وحدة الجرعة، فلا تُحوّل');
  }
  if (i.per != null) {
    final mlPer = i.per! / each;
    // الأقل من 1 مل يُقاس بمحقنة 1 مل، والأكبر لأقرب 0.1 مل.
    final top = high * mlPer;
    final digits = top < 1 ? 2 : 1;
    final b = _floor(top, digits);
    if (b <= 0) return (null, 'الكمية أصغر من أن تُقاس. راجع الطبيب');
    final step = digits == 2 ? 0.01 : 0.1;
    final a = min(((low * mlPer) / step - 1e-6).ceilToDouble() * step, b);
    final text = plainNumber(b);
    final from = plainNumber(double.parse(a.toStringAsFixed(digits)));
    return (from == text ? '$text مل' : '$from إلى $text مل', null);
  }
  final piece = form?.piece;
  if (piece == null) {
    return (null, 'اكتب التركيز لكل مل (مثال: 250mg/5ml) وشكل الدواء');
  }
  final most = (high / each + 1e-6).floor();
  final least = (low / each - 1e-6).ceil();
  if (most < 1 || least > most) {
    return (
      null,
      'لا تساوي ${piece.one} كاملة بهذا التركيز. اختر تركيزًا أو شكلًا آخر',
    );
  }
  final top = most.toDouble();
  return (piece.range(least >= most ? top : least.toDouble(), top), null);
}
