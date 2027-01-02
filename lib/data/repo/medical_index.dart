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
  const TopicAnswer(
    this.topic,
    this.records,
    this.missing,
    this.value, {
    this.byDose = false,
  });
  final Topic topic;

  /// المعلومات التي جاءت منها.
  final List<MedicalRecord> records;

  /// مواد في الدواء بلا معلومة عن هذا الموضوع.
  final List<String> missing;

  /// القيمة المعروضة، أو null = غير معروف. «مناسب» لا تُعطى إلا إن عُرفت لكل
  /// مواد الدواء.
  final TopicValue? value;

  /// لا قيمة له وحده، لكن له جرعات مكتوبة: يُقال «حسب الجرعة».
  final bool byDose;

  bool get known =>
      byDose || (topic.isText ? records.isNotEmpty : value != null);
}

/// جرعة تنطبق على دواء، والمعلومة التي جاءت منها. عمر [rule] قد يكون أضيق من
/// المكتوب في المعلومة إن كان للدواء جرعته الخاصة لبعض الأعمار.
class DoseLine {
  const DoseLine(this.record, this.rule);
  final MedicalRecord record;
  final DoseRule rule;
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
    return records.isEmpty
        ? _fromDoses(m, t) ?? TopicAnswer(t, const [], missing, null)
        : TopicAnswer(t, records, missing, value);
  }

  /// الرضيع والطفل بلا معلومة خاصة: قواعد الجرعات تقول «ممنوع» أو «بإشراف
  /// طبيب» لكل هذا العمر، أو فيها جرعة لبعضه.
  TopicAnswer? _fromDoses(Medicine m, Topic t) {
    final (from, to) = switch (t) {
      Topic.infants => (0.0, AgeUnit.year.days * 2),
      Topic.children => (AgeUnit.year.days * 2, AgeUnit.year.days * 12),
      _ => (0.0, 0.0),
    };
    if (to == 0) return null;
    final lines = [
      for (final l in doses(m).lines)
        if (l.rule.touchesAge(from, to)) l,
    ];
    if (lines.isEmpty) return null;
    for (final (verdict, code) in const [
      (DoseVerdict.forbidden, 'avoid'),
      (DoseVerdict.doctor, 'caution'),
    ]) {
      for (final DoseLine(:record, :rule) in lines) {
        if (rule.verdict == verdict &&
            !rule.needsWeight &&
            rule.indication == null &&
            rule.coversAge(from, to)) {
          return TopicAnswer(t, [record], const [], t.value(code));
        }
      }
    }
    return TopicAnswer(t, const [], const [], null, byDose: true);
  }

  static TopicValue? _worst(Topic t, List<MedicalRecord> records) {
    if (t.isText || records.isEmpty) return null;
    final values = [for (final r in records) t.value(r.value)];
    // قيمة من إصدار أحدث: لا نحكم بدونها.
    if (values.contains(null)) return null;
    return t.values_!.firstWhere(values.contains);
  }

  /// ما يجمع الدواء مع غيره: مادته الوحيدة وطريقة استعماله، وما يُكتب عليها
  /// يظهر على كل أدويتها. null = ما يخصه يُكتب عليه وحده.
  String? shareKey(Medicine m) {
    final i = m.ingredientList;
    final route = m.drugForm?.route;
    return i.length != 1 || route == null
        ? null
        : '${_canon(i.single.substanceId)}|${route.name}';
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

  // ───────────────────────── الجرعات ─────────────────────────

  /// جرعات هذا الدواء: المكتوبة عليه نفسه، ومعها جرعات مادته لنفس طريقة
  /// الاستعمال للأعمار التي لم تُكتب عليه. دواء بأكثر من مادة لا يأخذ جرعة مادة
  /// واحدة منه. [why] لماذا لا توجد جرعات.
  ({List<DoseLine> lines, String? why}) doses(Medicine m) {
    final ingredients = m.ingredientList;
    final route = m.drugForm?.route;
    final own = ownDoses(m);
    final mine = [for (final r in own) r.doseRule];
    final lines = [
      for (final r in own) DoseLine(r, r.doseRule),
      for (final r in sharedDoses(m))
        for (final x in leftOf(r.doseRule, mine)) DoseLine(r, x),
    ]..sort((a, b) => byAge(a.rule, b.rule));
    return (
      lines: lines,
      why: lines.isNotEmpty
          ? null
          : ingredients.isEmpty
          ? 'المادة الفعالة لهذا الدواء غير مكتوبة في بطاقته.'
          : ingredients.length > 1
          ? 'فيه أكثر من مادة فعالة، فجرعته تُكتب عليه هو من نشرته ولم '
                'تُكتب بعد.'
          : route == null
          ? 'شكل الدواء غير مكتوب في بطاقته.'
          : 'لا توجد جرعة موثقة ومعتمدة لهذا الدواء.',
    );
  }

  List<MedicalRecord> ownDoses(Medicine m) => [
    for (final r in _of('medicine', m.id))
      if (r.kind == 'dose') r,
  ];

  /// جرعات مادته الوحيدة لنفس طريقة الاستعمال.
  List<MedicalRecord> sharedDoses(Medicine m) {
    final made = m.ingredientList;
    final route = m.drugForm?.route;
    if (made.length != 1 || route == null) return const [];
    return [
      for (final r in _of('substance', made.single.substanceId))
        if (r.kind == 'dose' && r.route == route.name) r,
    ];
  }

  /// ما يبقى من جرعة المادة بعد جرعات الدواء الخاصة [own]: يحل الخاص محلها
  /// لنفس العمر والحالة. إلا أن جرعة بالعمر وحده لا تلغي جرعة حسب الوزن: الوزن
  /// هو المعتمد.
  static List<DoseRule> leftOf(DoseRule shared, List<DoseRule> own) {
    var left = [shared];
    for (final o in own) {
      final same =
          o.indication == null ||
          nameKey(o.indication!) == nameKey(shared.indication ?? '');
      if (!same || (!o.needsWeight && shared.needsWeight)) continue;
      left = [for (final x in left) ...x.outsideAge(o.ageFrom, o.ageTo)];
    }
    return left;
  }

  /// من الأصغر عمرًا ثم الأخف وزنًا.
  static int byAge(DoseRule a, DoseRule b) {
    for (final (x, y) in [
      (a.ageFrom?.days, b.ageFrom?.days),
      (a.weightFrom, b.weightFrom),
      (a.ageTo?.days ?? double.infinity, b.ageTo?.days ?? double.infinity),
    ]) {
      final c = (x ?? 0).compareTo(y ?? 0);
      if (c != 0) return c;
    }
    return 0;
  }

  DoseAnswer childDoseOf(Medicine m, Age age, double? weightKg) {
    final i = m.ingredientList;
    return childDose(
      [for (final l in doses(m).lines) l.rule],
      age: age,
      weightKg: weightKg,
      ingredient: i.length == 1 ? i.single : null,
      form: m.drugForm,
    );
  }
}
