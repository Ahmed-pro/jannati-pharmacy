/// التصنيف العلاجي للدواء: رئيسي وفرعي.
///
/// يُحفظ في `medicines.category` برمز ثابت لا يتغير بتغيّر الاسم المعروض:
/// `analgesic` رئيسي فقط، و`analgesic/nsaid` مع فرعي، و`analgesic/=نص` فرعي
/// كتبه المستخدم. الرموز المنشورة لا تُحذف ولا يُعاد استعمالها.
library;

/// اسما الخانتين في الشاشات وملفات Excel.
const mainCategoryLabel = 'التصنيف الرئيسي';
const subCategoryLabel = 'التصنيف الفرعي';

class MainCategory {
  const MainCategory(this.code, this.label, this.subs);
  final String code;
  final String label;

  /// رمز الفرعي ← اسمه. الاسم لا يتكرر في أي رئيسي آخر، فيُعرف الرئيسي منه.
  final Map<String, String> subs;
}

const medicineCategories = [
  MainCategory('analgesic', 'المسكنات وخافضات الحرارة', {
    'simple': 'مسكن وخافض حرارة',
    'nsaid': 'مضاد التهاب ومسكن (NSAID)',
    'opioid': 'مسكنات قوية (أفيونية)',
    'migraine': 'الصداع والشقيقة',
    'topical': 'مسكنات موضعية',
  }),
  MainCategory('antiinfective', 'المضادات الحيوية', {
    'antibiotic': 'مضاد حيوي (بكتيريا)',
    'antifungal': 'مضاد فطريات',
    'antiviral': 'مضاد فيروسات',
    'antiparasitic': 'مضاد طفيليات وديدان',
  }),
  MainCategory('supplement', 'الفيتامينات والمكملات', {
    'vitamin': 'فيتامينات',
    'mineral': 'معادن (حديد، كالسيوم، زنك)',
    'multi': 'متعدد الفيتامينات',
    'herbal': 'أعشاب ومكملات غذائية',
    'milk': 'حليب وأغذية أطفال',
    'sport': 'مكملات رياضية',
  }),
  MainCategory('respiratory', 'أدوية الجهاز التنفسي والحساسية', {
    'allergy': 'مضاد حساسية',
    'asthma': 'الربو وموسعات الشعب',
    'cough': 'السعال والبلغم',
    'cold': 'الرشح والإنفلونزا',
  }),
  MainCategory('digestive', 'أدوية الجهاز الهضمي', {
    'acid': 'الحموضة والقرحة',
    'nausea': 'الغثيان والقيء',
    'diarrhea': 'الإسهال ومحاليل الجفاف',
    'laxative': 'الإمساك والملينات',
    'spasm': 'المغص والقولون',
    'enzyme': 'الهضم والغازات',
    'liver': 'الكبد والمرارة',
    'hemorrhoid': 'البواسير',
  }),
  MainCategory('cardiometabolic', 'أدوية السكري والضغط والقلب', {
    'diabetes_oral': 'السكري (أقراص)',
    'insulin': 'الإنسولين وحقن السكري',
    'pressure': 'ضغط الدم',
    'heart': 'القلب',
    'cholesterol': 'الكوليسترول والدهون',
  }),
  MainCategory('skin_eye_ent', 'أدوية الجلدية والعيون والأذن والأنف', {
    'skin': 'كريمات ومراهم جلدية',
    'acne': 'حب الشباب والعناية بالبشرة',
    'hair': 'الشعر وفروة الرأس',
    'eye': 'العيون',
    'ear': 'الأذن',
    'nose': 'الأنف',
    'mouth': 'الفم والأسنان',
  }),
  MainCategory('neuro', 'أدوية الجهاز العصبي والنفسي', {
    'epilepsy': 'الصرع والتشنجات',
    'depression': 'الاكتئاب والقلق',
    'psychosis': 'مضاد ذهان',
    'sleep': 'المهدئات والنوم',
    'parkinson': 'باركنسون والذاكرة',
    'nerve': 'التهاب وألم الأعصاب',
  }),
  MainCategory('renal', 'أدوية الكلى والمسالك البولية', {
    'urinary': 'المسالك والتهاب البول',
    'stones': 'الحصى والأملاح',
    'prostate': 'البروستاتا',
    'diuretic': 'مدرات البول',
    'erectile': 'الضعف الجنسي',
  }),
  MainCategory('women_hormones', 'أدوية النساء والتوليد والهرمونات', {
    'contraceptive': 'منع الحمل',
    'pregnancy': 'مكملات الحمل والرضاعة',
    'gyn': 'نسائية موضعية وتحاميل مهبلية',
    'hormone': 'هرمونات نسائية',
    'thyroid': 'الغدة الدرقية',
    'steroid': 'كورتيزون (جهازي)',
  }),
  MainCategory('bone_blood_immune', 'أدوية العظام والمفاصل والدم والمناعة', {
    'bone': 'هشاشة العظام',
    'joint': 'المفاصل',
    'muscle': 'مرخي عضلات',
    'gout': 'النقرس',
    'clotting': 'السيولة والتجلط',
    'anemia': 'فقر الدم',
    'immune': 'المناعة',
  }),
  MainCategory('supplies', 'المطهرات والمستلزمات الطبية وغيرها', {
    'antiseptic': 'مطهرات ومعقمات',
    'dressing': 'شاش ولاصق وضمادات',
    'injection': 'سرنجات ومستلزمات حقن',
    'device': 'أجهزة قياس وفحص',
    'cosmetic': 'تجميل وعناية شخصية',
    'baby': 'مستلزمات أطفال',
    'feminine': 'مستلزمات نسائية',
    'other': 'غير ذلك',
  }),
];

/// تصنيف بلا اختيار في الفلتر: الأدوية التي لم تُصنّف بعد.
const uncategorized = '';

const _customMark = '=';

/// تصنيف محفوظ مفكوكًا. رمز من إصدار أحدث لا يعرفه هذا الإصدار يبقى كما هو.
class MedicineCategory {
  const MedicineCategory(this.main, [this.sub]);
  final String main;
  final String? sub;

  static MedicineCategory? parse(String? code) {
    if (code == null || code.isEmpty) return null;
    final i = code.indexOf('/');
    return i < 0
        ? MedicineCategory(code)
        : MedicineCategory(code.substring(0, i), code.substring(i + 1));
  }

  static String customSub(String text) => '$_customMark${text.trim()}';

  String get code => sub == null ? main : '$main/$sub';

  MainCategory? get _known =>
      medicineCategories.where((c) => c.code == main).firstOrNull;
  String get mainLabel => _known?.label ?? 'تصنيف من إصدار أحدث';
  String? get subLabel => switch (sub) {
    null => null,
    final s when s.startsWith(_customMark) => s.substring(1),
    final s => _known?.subs[s] ?? 'تصنيف من إصدار أحدث',
  };
  String get label => [mainLabel, ?subLabel].join(' › ');
}

String? categoryLabel(String? code) => MedicineCategory.parse(code)?.label;

/// النص كما يُقارن: المسافات والهمزات والتاء المربوطة لا تفرق.
String _key(String s) => s
    .trim()
    .replaceAll(RegExp(r'\s+'), ' ')
    .replaceAll(RegExp('[أإآ]'), 'ا')
    .replaceAll('ة', 'ه')
    .replaceAll('ى', 'ي')
    .toLowerCase();

/// الأسماء الفرعية لكل رئيسي، ومعها ما كتبه المستخدم في أدويته ([used]).
Map<String, List<String>> categoryChoices([Iterable<String?> used = const []]) {
  final custom = <String, Set<String>>{};
  for (final code in used) {
    final c = MedicineCategory.parse(code);
    if (c != null && (c.sub?.startsWith(_customMark) ?? false)) {
      custom.putIfAbsent(c.main, () => {}).add(c.subLabel!);
    }
  }
  return {
    for (final m in medicineCategories)
      m.label: [...m.subs.values, ...?custom[m.code]],
  };
}

/// يقرأ ما كُتب في ملف Excel. [error] يصف الخطأ، و[code] null إن كان فارغًا.
/// الفرعي وحده يكفي: يُعرف الرئيسي منه.
({String? code, String? error}) readCategory(
  String main,
  String sub, {
  Iterable<String?> used = const [],
}) {
  if (main.trim().isEmpty && sub.trim().isEmpty) {
    return (code: null, error: null);
  }
  final m = medicineCategories
      .where((c) => _key(c.label) == _key(main))
      .firstOrNull;
  if (main.trim().isNotEmpty && m == null) {
    return (
      code: null,
      error: 'التصنيف الرئيسي «$main» غير معروف، اختره من القائمة',
    );
  }
  if (sub.trim().isEmpty) return (code: m!.code, error: null);
  for (final c in m == null ? medicineCategories : [m]) {
    for (final e in c.subs.entries) {
      if (_key(e.value) == _key(sub)) {
        return (code: '${c.code}/${e.key}', error: null);
      }
    }
  }
  for (final code in used) {
    final c = MedicineCategory.parse(code);
    if (c != null &&
        (c.sub?.startsWith(_customMark) ?? false) &&
        (m == null || c.main == m.code) &&
        _key(c.subLabel!) == _key(sub)) {
      return (code: code, error: null);
    }
  }
  return (
    code: null,
    error: m == null
        ? 'التصنيف الفرعي «$sub» غير معروف، اختره من القائمة'
        : 'التصنيف الفرعي «$sub» ليس من «${m.label}»، اختره من القائمة',
  );
}
