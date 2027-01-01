/// مفردات المعلومات الطبية: الأشكال الدوائية، والتركيز، والمواضيع وقيمها.
///
/// هنا أسماء الخانات فقط. لا توجد في الكود أي معلومة طبية ولا جرعة: كل معلومة
/// يدخلها المستخدم بمصدرها ويعتمدها صيدلي (medical_repo.dart).
library;

import 'dart:convert';

// ───────────────────────── الشكل وطريقة الاستعمال ─────────────────────────

enum DrugRoute {
  oral('بالفم'),
  injection('حقن'),
  skin('على الجلد'),
  eye('العين'),
  ear('الأذن'),
  nose('الأنف'),
  inhaled('استنشاق'),
  rectal('شرجي'),
  vaginal('مهبلي'),
  mouth('الفم والحلق (موضعي)');

  const DrugRoute(this.label);
  final String label;

  /// تصل للجسم كله عادة: تكرار المادة فيها يستحق تنبيهًا.
  bool get systemic =>
      this == oral || this == injection || this == rectal || this == inhaled;

  static DrugRoute? of(String? name) =>
      values.where((r) => r.name == name).firstOrNull;
}

enum DrugForm {
  tablet('حبوب', DrugRoute.oral, one: 'حبة'),
  capsule('كبسول', DrugRoute.oral, one: 'كبسولة'),
  effervescent('فوار', DrugRoute.oral, one: 'حبة فوارة'),
  syrup('شراب', DrugRoute.oral),
  suspension('معلّق', DrugRoute.oral),
  oralDrops('نقط بالفم', DrugRoute.oral),
  sachet('أكياس', DrugRoute.oral, one: 'كيس'),
  injection('حقن', DrugRoute.injection),
  cream('كريم', DrugRoute.skin),
  ointment('مرهم', DrugRoute.skin),
  gel('جل', DrugRoute.skin),
  lotion('محلول أو لوشن للجلد', DrugRoute.skin),
  patch('لصقة', DrugRoute.skin),
  eyeDrops('قطرة عين', DrugRoute.eye),
  eyeOintment('مرهم عين', DrugRoute.eye),
  earDrops('قطرة أذن', DrugRoute.ear),
  nasalSpray('بخاخ أو قطرة أنف', DrugRoute.nose),
  inhaler('بخاخ استنشاق', DrugRoute.inhaled),
  nebules('محلول تبخيرة', DrugRoute.inhaled),
  suppository('تحاميل', DrugRoute.rectal, one: 'تحميلة'),
  vaginal('تحاميل أو كريم مهبلي', DrugRoute.vaginal),
  mouthwash('غسول أو جل للفم', DrugRoute.mouth),
  other('شكل آخر', null);

  const DrugForm(this.label, this.route, {this.one});
  final String label;
  final DrugRoute? route;

  /// اسم القطعة الواحدة لما يُعد بالحبة: الجرعة تُقارن بحبة كاملة ولا تُحوّل
  /// إلى مل. null = ليس بالحبة.
  final String? one;

  static DrugForm? of(String? name) =>
      values.where((f) => f.name == name).firstOrNull;
}

// ───────────────────────── المادة الفعالة والتركيز ─────────────────────────

/// وحدات الكتلة بالميكروغرام، فيُقارن 0.5 غم مع 500 ملغ.
const _massInMcg = {'mcg': 1.0, 'mg': 1000.0, 'g': 1000000.0};
const strengthUnitLabels = {
  'mg': 'ملغ',
  'g': 'غم',
  'mcg': 'مكغ',
  'IU': 'وحدة دولية',
  '%': '%',
};

/// يحوّل كمية بين وحدتين من نفس النوع، أو null (وحدة دولية ≠ ملغ).
double? convertAmount(double v, String from, String to) {
  if (from == to) return v;
  final (a, b) = (_massInMcg[from], _massInMcg[to]);
  return a == null || b == null ? null : v * a / b;
}

/// رقم بلا أصفار زائدة: 2.50 ← 2.5.
String plainNumber(double v) {
  if (v == v.roundToDouble()) return v.toStringAsFixed(0);
  return v
      .toStringAsFixed(4)
      .replaceFirst(RegExp(r'0+$'), '')
      .replaceFirst(RegExp(r'\.$'), '');
}

/// مادة فعالة في دواء، وتركيزها إن عُرف: [amount] [unit] في كل [per] مل،
/// أو في الحبة الواحدة إن كان [per] null.
class Ingredient {
  const Ingredient(this.substanceId, {this.amount, this.unit, this.per});
  final String substanceId;
  final double? amount;
  final String? unit;
  final double? per;

  String? get strength => amount == null
      ? null
      : '${plainNumber(amount!)}${unit == '%' ? '%' : ' ${strengthUnitLabels[unit]}'}'
            '${per == null ? '' : '/${per == 1 ? '' : plainNumber(per!)} مل'}';

  /// نفس التركيز ولو كُتب بشكل آخر: 250 ملغ/5 مل = 50 ملغ/مل.
  bool sameStrength(Ingredient o) {
    if (amount == null || o.amount == null) return false;
    if ((per == null) != (o.per == null)) return false;
    final other = convertAmount(o.amount!, o.unit!, unit!);
    if (other == null) return false;
    final a = amount! / (per ?? 1);
    final b = other / (o.per ?? 1);
    return (a - b).abs() <= a * 1e-6;
  }

  Map<String, Object?> toJson() => {
    's': substanceId,
    if (amount != null) ...{'a': amount, 'u': unit, 'per': ?per},
  };

  @override
  bool operator ==(Object other) =>
      other is Ingredient &&
      other.substanceId == substanceId &&
      other.amount == amount &&
      other.unit == unit &&
      other.per == per;
  @override
  int get hashCode => Object.hash(substanceId, amount, unit, per);
}

String? encodeIngredients(List<Ingredient> list) =>
    list.isEmpty ? null : jsonEncode([for (final i in list) i.toJson()]);

List<Ingredient> decodeIngredients(String? json) {
  if (json == null || json.isEmpty) return const [];
  return [
    for (final e in (jsonDecode(json) as List).cast<Map<String, Object?>>())
      Ingredient(
        e['s']! as String,
        amount: (e['a'] as num?)?.toDouble(),
        unit: e['u'] as String?,
        per: (e['per'] as num?)?.toDouble(),
      ),
  ];
}

class Concentration {
  const Concentration(this.amount, this.unit, this.per);
  final double amount;
  final String unit;
  final double? per;
}

const _unitWords = {
  'mg': 'mg', 'ملغ': 'mg', 'ملغم': 'mg', 'مجم': 'mg', 'ملجم': 'mg', //
  'g': 'g', 'gm': 'g', 'غم': 'g', 'غرام': 'g', 'جم': 'g',
  'mcg': 'mcg', 'µg': 'mcg', 'ug': 'mcg', 'مكغ': 'mcg', 'مكجم': 'mcg',
  'iu': 'IU', 'وحدة': 'IU', 'وحدة دولية': 'IU',
  '%': '%',
};

/// أرقام عربية وفاصلة عشرية عربية كما يكتبها Excel العربي.
String latinDigits(String s) {
  const ar = '٠١٢٣٤٥٦٧٨٩';
  final out = StringBuffer();
  for (final ch in s.split('')) {
    final i = ar.indexOf(ch);
    out.write(i >= 0 ? '$i' : (ch == '٫' ? '.' : ch));
  }
  return out.toString();
}

/// يقرأ «500mg» أو «250mg/5ml» أو «400mg + 57mg / 5ml» (المقام الأخير للكل).
/// null = لم يُفهم؛ لا نخمّن تركيزًا.
List<Concentration>? parseStrengths(String text) {
  var s = latinDigits(text).toLowerCase().replaceAll(' ', '');
  double? sharedPer;
  final per = RegExp(r'/(\d+(?:\.\d+)?)?(?:ml|مل)$').firstMatch(s);
  final parts = s.split('+');
  if (per != null && parts.length > 1) {
    sharedPer = double.parse(per[1] ?? '1');
    s = s.substring(0, per.start);
  }
  final out = <Concentration>[];
  for (final p in s.split('+')) {
    final m = RegExp(
      r'^(\d+(?:\.\d+)?)([^\d/]+)(?:/(\d+(?:\.\d+)?)?(?:ml|مل))?$',
    ).firstMatch(p);
    final unit = _unitWords[m?[2]];
    if (m == null || unit == null) return null;
    final own = p.contains('/') ? double.parse(m[3] ?? '1') : null;
    final amount = double.parse(m[1]!);
    if (amount <= 0 || own == 0 || sharedPer == 0) return null;
    if (unit == '%' && (own ?? sharedPer) != null) return null;
    out.add(Concentration(amount, unit, own ?? sharedPer));
  }
  return out;
}

/// أسماء المواد في خانة واحدة: «Paracetamol + Caffeine».
List<String> splitSubstances(String text) => [
  for (final p in text.split('+'))
    if (p.trim().isNotEmpty) p.trim().replaceAll(RegExp(r'\s+'), ' '),
];

/// مفتاح مقارنة الأسماء: نفس المادة ولو اختلفت المسافات أو حالة الحروف.
String nameKey(String s) => s
    .trim()
    .toLowerCase()
    .replaceAll(RegExp(r'[\s\-_]+'), ' ')
    .replaceAll(RegExp('[أإآ]'), 'ا')
    .replaceAll('ة', 'ه')
    .replaceAll('ى', 'ي');

// ───────────────────────── المواضيع ─────────────────────────

enum TopicGroup {
  people('لمن يناسب'),
  conditions('أمراض مزمنة'),
  use('طريقة الاستعمال'),
  content('المكونات'),
  safety('الأمان'),
  text('معلومات');

  const TopicGroup(this.label);
  final String label;
}

/// كيف تُلوّن القيمة.
enum Tone { good, warn, bad, neutral }

class TopicValue {
  const TopicValue(this.code, this.label, this.tone);
  final String code;
  final String label;
  final Tone tone;
}

/// قيم الملاءمة، من الأشد إلى الأخف.
const _suit = [
  TopicValue('avoid', 'غير مناسب', Tone.bad),
  TopicValue('caution', 'بحذر أو بإشراف طبيب', Tone.warn),
  TopicValue('ok', 'مناسب', Tone.good),
];
const _yesNoBad = [
  TopicValue('yes', 'نعم', Tone.warn),
  TopicValue('no', 'لا', Tone.good),
];

enum Topic {
  pregnancy1('الحمل: الأشهر 1–3', TopicGroup.people, _suit),
  pregnancy2('الحمل: الأشهر 4–6', TopicGroup.people, _suit),
  pregnancy3('الحمل: الأشهر 7–9', TopicGroup.people, _suit),
  lactation('الرضاعة', TopicGroup.people, _suit),
  infants('الرضّع (أقل من سنتين)', TopicGroup.people, _suit),
  children('الأطفال', TopicGroup.people, _suit),
  adults('البالغون', TopicGroup.people, _suit),
  elderly('كبار السن', TopicGroup.people, _suit),
  liver('مرضى الكبد', TopicGroup.conditions, _suit),
  kidney('مرضى الكلى', TopicGroup.conditions, _suit),
  heart('مرضى القلب', TopicGroup.conditions, _suit),
  diabetes('مرضى السكري', TopicGroup.conditions, _suit),
  hypertension('مرضى الضغط', TopicGroup.conditions, _suit),
  asthma('مرضى الربو', TopicGroup.conditions, _suit),
  drowsiness('يسبب النعاس', TopicGroup.use, [
    TopicValue('yes', 'نعم', Tone.warn),
    TopicValue('maybe', 'ممكن', Tone.warn),
    TopicValue('no', 'لا', Tone.good),
  ]),
  food('الطعام', TopicGroup.use, [
    TopicValue('empty', 'على معدة فارغة', Tone.neutral),
    TopicValue('before', 'قبل الطعام', Tone.neutral),
    TopicValue('with', 'مع الطعام', Tone.neutral),
    TopicValue('after', 'بعد الطعام', Tone.neutral),
    TopicValue('any', 'مع الطعام أو بدونه', Tone.neutral),
  ], ranked: false),
  prescription('يحتاج وصفة طبية', TopicGroup.use, _yesNoBad, product: true),
  fridge('يحتاج تبريد', TopicGroup.use, _yesNoBad, product: true),
  sugar('يحتوي على سكر', TopicGroup.content, _yesNoBad, product: true),
  lactose('يحتوي على لاكتوز', TopicGroup.content, _yesNoBad, product: true),
  sodium('يحتوي على صوديوم', TopicGroup.content, _yesNoBad, product: true),
  highRisk('دواء عالي الخطورة', TopicGroup.safety, [
    TopicValue('yes', 'نعم', Tone.bad),
    TopicValue('no', 'لا', Tone.good),
  ]),
  lookAlike('تشابه بالاسم أو العبوة', TopicGroup.safety, null, product: true),
  contraindications('موانع الاستعمال', TopicGroup.text, null),
  sideEffects('الأعراض الجانبية', TopicGroup.text, null),
  allergy('الحساسية', TopicGroup.text, null);

  const Topic(
    this.label,
    this.group,
    this.values_, {
    this.product = false,
    this.ranked = true,
  });
  final String label;
  final TopicGroup group;

  /// القيم من الأشد إلى الأخف، أو null لموضوع نصه حر.
  final List<TopicValue>? values_;

  /// يختلف بين الشركات لنفس المادة، فيُكتب على الدواء نفسه لا على المادة.
  final bool product;

  /// قيمة دواء فيه أكثر من مادة هي الأشد بينها.
  final bool ranked;

  bool get isText => values_ == null;
  TopicValue? value(String? code) =>
      values_?.where((v) => v.code == code).firstOrNull;

  static Topic? of(String? name) =>
      values.where((t) => t.name == name).firstOrNull;
}

/// من يُسأل عنه عند البيع، ومواضيع ملاءمته. هذه وحدها التي تُكتب وتُعرض، مع
/// الجرعات والأعراض الجانبية. باقي المواضيع محفوظة ولا تظهر.
enum Patient {
  pregnant('الحامل', [Topic.pregnancy1, Topic.pregnancy2, Topic.pregnancy3]),
  nursing('المرضع', [Topic.lactation]),
  infant('الرضيع', [Topic.infants], hint: 'أقل من سنتين'),
  child('الطفل', [Topic.children]),
  elderly('كبير السن', [Topic.elderly]);

  const Patient(this.label, this.topics, {this.hint});
  final String label;
  final List<Topic> topics;
  final String? hint;
}

/// قيم الملاءمة بالترتيب الذي تُختار به، باسم قصير.
const suitLabels = {'ok': 'مناسب', 'caution': 'بحذر', 'avoid': 'غير مناسب'};

/// أعراض جانبية شائعة تُختار بضغطة. غيرها يُكتب.
const commonSideEffects = [
  'نعاس',
  'دوخة',
  'صداع',
  'غثيان',
  'قيء',
  'إسهال',
  'إمساك',
  'ألم معدة',
  'حرقة معدة',
  'غازات وانتفاخ',
  'جفاف الفم',
  'قلة شهية',
  'تعب',
  'أرق',
  'عصبية',
  'خفقان',
  'تعرّق',
  'طفح جلدي',
  'حكة',
  'حساسية للشمس',
];

/// نص الأعراض كما حُفظ («غثيان، وقيء») ← كل عرض لحاله.
List<String> splitSideEffects(String? text) => [
  for (final p in (text ?? '').split(RegExp('[،,\n]')))
    if (p.trim().isNotEmpty) _sideEffect(p.trim()),
];

/// واو العطف ليست من الاسم، واسم كُتب بصيغة أخرى يُعرف باسمه في القائمة.
String _sideEffect(String s) {
  const same = {
    'تقيؤ': 'قيء',
    'دوار': 'دوخة',
    'فقدان الشهية': 'قلة شهية',
    'ألم بالمعدة': 'ألم معدة',
    'ألم في المعدة': 'ألم معدة',
    'حرقة': 'حرقة معدة',
    'حموضة': 'حرقة معدة',
    'خفقان القلب': 'خفقان',
  };
  // «وهن» و«وذمة» و«وخز» و«وجع» و«ورم»: الواو من الكلمة نفسها.
  final bare = s.replaceFirst(RegExp(r'^و(?!هن|ذم|خز|جع|رم)'), '');
  return commonSideEffects.contains(bare) ? bare : same[bare] ?? bare;
}

// ───────────────────────── التداخلات ─────────────────────────

/// درجة التداخل، من الأشد.
enum Severity {
  contraindicated('ممنوع معًا', Tone.bad),
  major('خطير', Tone.bad),
  moderate('متوسط', Tone.warn),
  minor('بسيط', Tone.neutral);

  const Severity(this.label, this.tone);
  final String label;
  final Tone tone;

  /// يحتاج تأكيد البائع قبل إتمام البيع.
  bool get blocks => this == contraindicated || this == major;

  static Severity? of(String? name) =>
      values.where((s) => s.name == name).firstOrNull;
}
