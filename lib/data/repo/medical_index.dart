import 'dart:convert';

import '../../core/dosing.dart';
import '../../core/medical.dart';
import '../db/database.dart';

extension MedicalRecordState on MedicalRecord {
  bool get isApproved => approvedRev == rev;
  bool get isSubstance => subjectType == 'substance';
  Topic? get topicOf => Topic.of(topic);
  DoseRule get doseRule => DoseRule.fromJson(
    value,
    data == null
        ? const {}
        : (jsonDecode(data!) as Map).cast<String, Object?>(),
  );
}

extension MedicineComposition on Medicine {
  List<Ingredient> get ingredientList => decodeIngredients(ingredients);
  DrugForm? get drugForm => DrugForm.of(form);
}

/// خاصية دواء بعد جمع معلومات مواده.
class TopicAnswer {
  const TopicAnswer(this.topic, this.records, this.missing, this.value);
  final Topic topic;

  /// المعلومات المعتمدة التي جاءت منها.
  final List<MedicalRecord> records;

  /// مواد في الدواء بلا معلومة معتمدة عن هذا الموضوع.
  final List<String> missing;

  /// القيمة المعروضة، أو null = غير معروف. «مناسب» لا تُعطى إلا إن عُرفت لكل
  /// مواد الدواء.
  final TopicValue? value;

  bool get known => topic.isText ? records.isNotEmpty : value != null;
}

class InteractionHit {
  const InteractionHit(this.a, this.b, this.first, this.second, this.record);
  final Medicine a;
  final Medicine b;
  final String first;
  final String second;
  final MedicalRecord record;

  /// درجة لا يعرفها هذا الإصدار تُعامل كأنها خطيرة.
  Severity get severity => Severity.of(record.value) ?? Severity.major;
}

/// تنبيه على أدوية في السلة.
class CartAlert {
  const CartAlert(this.title, this.detail, this.tone, {this.blocks = false});
  final String title;
  final String? detail;
  final Tone tone;

  /// يحتاج تأكيدًا قبل إتمام البيع.
  final bool blocks;
}

enum MatchLevel {
  equivalent('نفس المادة والتركيز والشكل'),
  sameStrength('نفس المادة والتركيز، شكل مختلف'),
  sameSubstance('نفس المادة، تركيز مختلف');

  const MatchLevel(this.label);
  final String label;
}

/// يجيب عن أسئلة الشاشات من المعلومات المعتمدة في الذاكرة.
class MedicalIndex {
  MedicalIndex({
    required List<Substance> substances,
    required List<MedicalRecord> records,
  }) {
    // نفس المادة أُضيفت على جهازين قبل المزامنة: تُعامل كمادة واحدة.
    final byName = <String, String>{};
    for (final s in [...substances]..sort((a, b) => a.id.compareTo(b.id))) {
      _same[s.id] = byName.putIfAbsent(nameKey(s.name), () => s.id);
      _names[s.id] = s.name;
    }
    for (final r in records) {
      if (r.kind == 'interaction') {
        final o = r.otherId;
        if (o == null) continue;
        (_pairs[_pair(r.subjectId, o)] ??= []).add(r);
      } else {
        (_bySubject['${r.subjectType}:${_canon(r.subjectId)}'] ??= []).add(r);
      }
    }
  }

  final _same = <String, String>{};
  final _names = <String, String>{};
  final _bySubject = <String, List<MedicalRecord>>{};
  final _pairs = <String, List<MedicalRecord>>{};

  String _canon(String id) => _same[id] ?? id;
  String _pair(String a, String b) =>
      ([_canon(a), _canon(b)]..sort()).join('|');
  String substanceName(String id) => _names[id] ?? 'مادة غير معروفة';

  String? composition(Medicine m) {
    final list = m.ingredientList;
    if (list.isEmpty) return null;
    return [
      for (final i in list)
        [substanceName(i.substanceId), ?i.strength].join(' '),
    ].join(' + ');
  }

  List<MedicalRecord> _of(String type, String id) =>
      _bySubject['$type:${_canon(id)}'] ?? const [];

  /// معلومات المادة لطريقة استعمال [route]: الخاصة بها أولى من العامة.
  List<MedicalRecord> _facts(String substance, Topic t, DrugRoute? route) {
    final all = _of(
      'substance',
      substance,
    ).where((r) => r.kind == 'fact' && r.topic == t.name);
    final exact = all.where((r) => r.route != null && r.route == route?.name);
    return (exact.isNotEmpty ? exact : all.where((r) => r.route == null))
        .toList();
  }

  TopicAnswer topic(Medicine m, Topic t) {
    final own = [
      for (final r in _of('medicine', m.id))
        if (r.kind == 'fact' && r.topic == t.name) r,
    ];
    if (own.isNotEmpty) return TopicAnswer(t, own, const [], _worst(t, own));
    if (t.product) return TopicAnswer(t, const [], const [], null);
    final records = <MedicalRecord>[];
    final missing = <String>[];
    final ingredients = m.ingredientList;
    for (final i in ingredients) {
      final f = _facts(i.substanceId, t, m.drugForm?.route);
      records.addAll(f);
      if (f.isEmpty) missing.add(substanceName(i.substanceId));
    }
    var value = _worst(t, records);
    // الأخف لا يُعلن ومادة أخرى في الدواء غير معروفة.
    if (missing.isNotEmpty && value != null && value.tone == Tone.good) {
      value = null;
    }
    return TopicAnswer(t, records, missing, value);
  }

  static TopicValue? _worst(Topic t, List<MedicalRecord> records) {
    if (t.isText || records.isEmpty) return null;
    final values = [for (final r in records) t.value(r.value)];
    // قيمة من إصدار أحدث: لا نحكم بدونها.
    if (values.contains(null)) return null;
    if (!t.ranked) {
      return values.toSet().length == 1 ? values.first : null;
    }
    return t.values_!.firstWhere(values.contains);
  }

  /// الدواء يطابق كل الخصائص المطلوبة. غير المعروف لا يطابق.
  bool matches(Medicine m, Map<Topic, String> wanted) =>
      wanted.entries.every((e) => topic(m, e.key).value?.code == e.value);

  // ───────────────────────── التداخلات ─────────────────────────

  List<InteractionHit> interactions(Medicine a, Medicine b) => [
    for (final i in a.ingredientList)
      for (final j in b.ingredientList)
        for (final r
            in _pairs[_pair(i.substanceId, j.substanceId)] ??
                const <MedicalRecord>[])
          InteractionHit(
            a,
            b,
            substanceName(i.substanceId),
            substanceName(j.substanceId),
            r,
          ),
  ];

  /// كل تداخلات مواد الدواء: اسم المادة الأخرى والمعلومة.
  List<(String, MedicalRecord)> interactionsOf(Medicine m) {
    final mine = {for (final i in m.ingredientList) _canon(i.substanceId)};
    final out = [
      for (final e in _pairs.entries)
        for (final r in e.value)
          if (mine.contains(_canon(r.subjectId)))
            (substanceName(r.otherId!), r)
          else if (mine.contains(_canon(r.otherId!)))
            (substanceName(r.subjectId), r),
    ];
    int rank(MedicalRecord r) => Severity.of(r.value)?.index ?? 0;
    return out..sort((a, b) => rank(a.$2).compareTo(rank(b.$2)));
  }

  /// تنبيهات أدوية تُباع معًا، الأشد أولًا.
  List<CartAlert> cartAlerts(List<Medicine> meds) {
    final out = <CartAlert>[];
    for (var x = 0; x < meds.length; x++) {
      for (var y = x + 1; y < meds.length; y++) {
        final (a, b) = (meds[x], meds[y]);
        for (final h in interactions(a, b)) {
          out.add(
            CartAlert(
              'تداخل ${h.severity.label}: ${a.tradeName} مع ${b.tradeName}',
              h.record.detail,
              h.severity.tone,
              blocks: h.severity.blocks,
            ),
          );
        }
        bool systemic(Medicine m) => m.drugForm?.route?.systemic ?? true;
        if (!systemic(a) || !systemic(b)) continue;
        final mine = {for (final i in a.ingredientList) _canon(i.substanceId)};
        final both = [
          for (final i in b.ingredientList)
            if (mine.contains(_canon(i.substanceId)))
              substanceName(i.substanceId),
        ];
        if (both.isNotEmpty) {
          out.add(
            CartAlert(
              'نفس المادة مرتين (${both.join('، ')}): '
                  '${a.tradeName} و${b.tradeName}',
              'انتبه لمجموع الجرعة إذا كانا لنفس الشخص.',
              Tone.warn,
              blocks: true,
            ),
          );
        }
      }
    }
    for (final m in meds) {
      for (final (t, text) in const [
        (Topic.highRisk, 'دواء عالي الخطورة'),
        (Topic.prescription, 'يحتاج وصفة طبية'),
      ]) {
        final a = topic(m, t);
        if (a.value?.code == 'yes') {
          out.add(
            CartAlert(
              '$text: ${m.tradeName}',
              a.records.map((r) => r.detail).nonNulls.join('\n'),
              a.value!.tone,
            ),
          );
        }
      }
      for (final r in topic(m, Topic.lookAlike).records) {
        out.add(
          CartAlert(
            'تأكد من الاسم والعلبة: ${m.tradeName}',
            r.detail,
            Tone.warn,
          ),
        );
      }
    }
    int rank(CartAlert a) =>
        (a.blocks ? 0 : 10) +
        const [Tone.bad, Tone.warn, Tone.neutral, Tone.good].indexOf(a.tone);
    return out..sort((a, b) => rank(a).compareTo(rank(b)));
  }

  // ───────────────────────── البدائل ─────────────────────────

  /// أدوية فيها نفس المواد الفعالة بالضبط، الأقرب أولًا. تركيز غير مكتوب لا
  /// يُعد مكافئًا.
  List<(Medicine, MatchLevel)> alternatives(Medicine m, List<Medicine> all) {
    final mine = {for (final i in m.ingredientList) _canon(i.substanceId): i};
    if (mine.isEmpty) return const [];
    final out = <(Medicine, MatchLevel)>[];
    for (final o in all) {
      if (o.id == m.id || o.archived) continue;
      final theirs = {
        for (final i in o.ingredientList) _canon(i.substanceId): i,
      };
      if (theirs.length != mine.length ||
          !theirs.keys.every(mine.containsKey)) {
        continue;
      }
      final strength = mine.entries.every(
        (e) => e.value.sameStrength(theirs[e.key]!),
      );
      final form = m.form != null && m.form == o.form;
      out.add((
        o,
        strength && form
            ? MatchLevel.equivalent
            : strength
            ? MatchLevel.sameStrength
            : MatchLevel.sameSubstance,
      ));
    }
    return out..sort((a, b) => a.$2.index.compareTo(b.$2.index));
  }

  /// أدوية اسمها قريب من اسم [m]، وليست نفس المادة (الخلط بينها هو الخطر).
  List<Medicine> similarNames(Medicine m, List<Medicine> all) {
    final name = _word(m.tradeName);
    if (name.length < 4) return const [];
    final same = {for (final (o, _) in alternatives(m, all)) o.id};
    return [
      for (final o in all)
        if (o.id != m.id && !o.archived && !same.contains(o.id))
          if (_close(name, _word(o.tradeName))) o,
    ];
  }

  /// أول كلمة في الاسم بلا أرقام: «Cetal 250» ← cetal.
  static String _word(String s) =>
      nameKey(s)
          .split(' ')
          .map((w) => w.replaceAll(RegExp(r'[^a-zء-ي]'), ''))
          .firstWhere((w) => w.isNotEmpty, orElse: () => '');

  static bool _close(String a, String b) {
    if (b.length < 4 || a == b) return false;
    final limit = a.length < 7 ? 1 : 2;
    if ((a.length - b.length).abs() > limit) return false;
    var row = List.generate(b.length + 1, (i) => i);
    for (var i = 1; i <= a.length; i++) {
      final next = [i];
      for (var j = 1; j <= b.length; j++) {
        final swap = row[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1);
        final step = (row[j] < next[j - 1] ? row[j] : next[j - 1]) + 1;
        next.add(swap < step ? swap : step);
      }
      row = next;
    }
    return row.last <= limit;
  }

  // ───────────────────────── جرعات الأطفال ─────────────────────────

  /// قواعد هذا الدواء: المكتوبة عليه نفسه، وإلا قواعد مادته لنفس طريقة
  /// الاستعمال. دواء بأكثر من مادة لا يأخذ قاعدة مادة واحدة منه.
  ({List<MedicalRecord> records, String? why}) doseRecords(Medicine m) {
    final own = [
      for (final r in _of('medicine', m.id))
        if (r.kind == 'dose') r,
    ];
    if (own.isNotEmpty) return (records: own, why: null);
    final ingredients = m.ingredientList;
    if (ingredients.isEmpty) {
      return (
        records: const [],
        why: 'المادة الفعالة لهذا الدواء غير مكتوبة في بطاقته.',
      );
    }
    if (ingredients.length > 1) {
      return (
        records: const [],
        why:
            'فيه أكثر من مادة فعالة، فجرعته تُكتب عليه هو من نشرته ولم '
            'تُكتب بعد.',
      );
    }
    final route = m.drugForm?.route;
    if (route == null) {
      return (records: const [], why: 'شكل الدواء غير مكتوب في بطاقته.');
    }
    final found = [
      for (final r in _of('substance', ingredients.single.substanceId))
        if (r.kind == 'dose' && r.route == route.name) r,
    ];
    return (
      records: found,
      why: found.isEmpty
          ? 'لا توجد جرعة أطفال موثقة ومعتمدة لهذا الدواء.'
          : null,
    );
  }

  DoseAnswer childDoseOf(Medicine m, Age age, double? weightKg) {
    final i = m.ingredientList;
    return childDose(
      [for (final r in doseRecords(m).records) r.doseRule],
      age: age,
      weightKg: weightKg,
      ingredient: i.length == 1 ? i.single : null,
      form: m.drugForm,
    );
  }
}
