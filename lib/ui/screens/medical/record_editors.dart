import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../core/dosing.dart';
import '../../../core/medical.dart';
import '../../../data/db/database.dart';
import '../../../data/repo/medical_repo.dart';
import '../../widgets/common.dart';
import '../../widgets/medical_widgets.dart';

Future<void> _open(BuildContext context, Widget screen) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));

Future<void> openFactEditor(
  BuildContext context,
  MedicalSubject subject,
  Topic topic, {
  required String title,
  MedicalRecord? old,
}) => _open(context, _FactEditor(subject, topic, title, old));

Future<void> openDoseEditor(
  BuildContext context,
  MedicalSubject subject, {
  required String title,
  MedicalRecord? old,
}) => _open(context, _DoseEditor(subject, title, old));

/// [first] المادة المفتوحة: رقمها واسمها.
Future<void> openInteractionEditor(
  BuildContext context, {
  (String, String)? first,
  (String, String)? second,
  MedicalRecord? old,
}) => _open(context, _InteractionEditor(first, second, old));

Future<void> openRecordEditor(
  BuildContext context,
  MedicalRecord r,
  Map<String, String> names,
) async {
  final subject = r.isSubstance
      ? MedicalSubject.substance(r.subjectId)
      : MedicalSubject.medicine(r.subjectId);
  final title = names[r.subjectId] ?? '';
  switch (r.kind) {
    case 'interaction':
      await openInteractionEditor(
        context,
        first: (r.subjectId, title),
        second: (r.otherId!, names[r.otherId] ?? ''),
        old: r,
      );
    case 'dose':
      await openDoseEditor(context, subject, title: title, old: r);
    default:
      final topic = r.topicOf;
      if (topic == null) {
        await showErrorDialog(
          context,
          'هذه المعلومة من إصدار أحدث. حدّث التطبيق لتعديلها',
        );
        return;
      }
      await openFactEditor(context, subject, topic, title: title, old: r);
  }
}

/// المصدر، مشترك بين كل المعلومات. بدونه لا يُحفظ شيء.
class _Source {
  _Source(MedicalRecord? old)
    : source = TextEditingController(text: old?.source),
      url = TextEditingController(text: old?.sourceUrl),
      detail = TextEditingController(text: old?.detail);
  final TextEditingController source;
  final TextEditingController url;
  final TextEditingController detail;

  void dispose() {
    source.dispose();
    url.dispose();
    detail.dispose();
  }

  MedicalInput input({String? value, DrugRoute? route}) => MedicalInput(
    value: value,
    detail: detail.text,
    route: route,
    source: source.text,
    sourceUrl: url.text,
  );

  List<Widget> fields() => [
    const SizedBox(height: 12),
    TextField(
      controller: source,
      decoration: const InputDecoration(
        labelText: 'المصدر *',
        hintText: 'مثال: نشرة الشركة، القسم 4.6',
        helperText: 'النشرة أو المرجع والصفحة. بدون مصدر لا تُحفظ',
      ),
    ),
    const SizedBox(height: 12),
    TextField(
      controller: url,
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.right,
      keyboardType: TextInputType.url,
      decoration: const InputDecoration(labelText: 'رابط المصدر (اختياري)'),
    ),
  ];
}

class _RouteField extends StatelessWidget {
  const _RouteField({
    required this.value,
    required this.onChanged,
    this.required = false,
  });
  final DrugRoute? value;
  final bool required;
  final ValueChanged<DrugRoute?> onChanged;

  @override
  Widget build(BuildContext context) => DropdownButtonFormField<DrugRoute?>(
    initialValue: value,
    isExpanded: true,
    decoration: InputDecoration(
      labelText: required ? 'طريقة الاستعمال *' : 'طريقة الاستعمال',
    ),
    items: [
      DropdownMenuItem(
        value: null,
        child: Text(required ? '—' : 'لكل الأشكال'),
      ),
      for (final r in DrugRoute.values)
        DropdownMenuItem(value: r, child: Text(r.label)),
    ],
    onChanged: onChanged,
  );
}

Widget _page(
  String title,
  List<Widget> children, {
  required VoidCallback? onSave,
}) => Scaffold(
  appBar: AppBar(title: Text(title)),
  body: SingleChildScrollView(
    padding: const EdgeInsets.all(16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ...children,
        const SizedBox(height: 20),
        FilledButton(onPressed: onSave, child: const Text('حفظ كمسودة')),
        const SizedBox(height: 8),
        const Text(
          'لا تظهر للموظفين حتى يعتمدها الصيدلي. تعديل معلومة معتمدة يرجعها '
          'مسودة.',
        ),
      ],
    ),
  ),
);

// ───────────────────────── خاصية ─────────────────────────

class _FactEditor extends StatefulWidget {
  const _FactEditor(this.subject, this.topic, this.title, this.old);
  final MedicalSubject subject;
  final Topic topic;
  final String title;
  final MedicalRecord? old;

  @override
  State<_FactEditor> createState() => _FactEditorState();
}

class _FactEditorState extends State<_FactEditor> {
  late final _source = _Source(widget.old);
  late String? _value = widget.old?.value;
  late DrugRoute? _route = DrugRoute.of(widget.old?.route);

  @override
  void dispose() {
    _source.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final repo = AppScope.of(context).medical;
    final ctx = SessionScope.of(context);
    if (await runGuarded(
      context,
      () => repo.saveFact(
        ctx,
        widget.subject,
        widget.topic,
        _source.input(value: _value, route: _route),
        old: widget.old,
      ),
    )) {
      if (!mounted) return;
      showSuccess(context, 'تم الحفظ كمسودة');
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) => _page(widget.topic.label, [
    Text(widget.title, style: Theme.of(context).textTheme.titleLarge),
    const SizedBox(height: 12),
    if (widget.topic.values_ case final values?)
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final v in values.reversed)
            ChoiceChip(
              label: Text(v.label),
              selected: _value == v.code,
              onSelected: (_) => setState(() => _value = v.code),
            ),
        ],
      ),
    const SizedBox(height: 12),
    TextField(
      controller: _source.detail,
      minLines: widget.topic.isText ? 3 : 1,
      maxLines: 8,
      decoration: InputDecoration(
        labelText: widget.topic.isText ? 'النص *' : 'شرح (اختياري)',
        alignLabelWithHint: true,
      ),
    ),
    if (!widget.subject.isMedicine) ...[
      const SizedBox(height: 12),
      _RouteField(value: _route, onChanged: (v) => setState(() => _route = v)),
    ],
    ..._source.fields(),
  ], onSave: _save);
}

// ───────────────────────── تداخل ─────────────────────────

class _InteractionEditor extends StatefulWidget {
  const _InteractionEditor(this.first, this.second, this.old);
  final (String, String)? first;
  final (String, String)? second;
  final MedicalRecord? old;

  @override
  State<_InteractionEditor> createState() => _InteractionEditorState();
}

class _InteractionEditorState extends State<_InteractionEditor> {
  late final _source = _Source(widget.old);
  late (String, String)? _a = widget.first;
  late (String, String)? _b = widget.second;
  late Severity? _severity = Severity.of(widget.old?.value);

  @override
  void dispose() {
    _source.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final repo = AppScope.of(context).medical;
    final ctx = SessionScope.of(context);
    if (_a == null || _b == null || _severity == null) {
      await showErrorDialog(context, 'اختر المادتين ودرجة التداخل');
      return;
    }
    if (await runGuarded(
      context,
      () => repo.saveInteraction(
        ctx,
        _a!.$1,
        _b!.$1,
        _severity!,
        _source.input(),
        old: widget.old,
      ),
    )) {
      if (!mounted) return;
      showSuccess(context, 'تم الحفظ كمسودة');
      Navigator.pop(context);
    }
  }

  Widget _pick(
    String label,
    (String, String)? v,
    void Function(Substance) on,
  ) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: const Icon(Icons.science_outlined),
    title: Text(v?.$2 ?? label),
    subtitle: v == null ? null : Text(label),
    trailing: const Icon(Icons.search),
    onTap: () async {
      final s = await pickSubstance(context);
      if (s != null && mounted) setState(() => on(s));
    },
  );

  @override
  Widget build(BuildContext context) => _page('تداخل بين مادتين', [
    _pick('المادة الأولى', _a, (s) => _a = (s.id, s.name)),
    _pick('المادة الثانية', _b, (s) => _b = (s.id, s.name)),
    const SizedBox(height: 8),
    Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final s in Severity.values)
          ChoiceChip(
            label: Text(s.label),
            selected: _severity == s,
            onSelected: (_) => setState(() => _severity = s),
          ),
      ],
    ),
    const SizedBox(height: 4),
    const Text('«ممنوع معًا» و«خطير» يوقفان البيع حتى يؤكد البائع.'),
    const SizedBox(height: 12),
    TextField(
      controller: _source.detail,
      minLines: 2,
      maxLines: 8,
      decoration: const InputDecoration(
        labelText: 'ماذا يحدث وماذا نفعل *',
        alignLabelWithHint: true,
      ),
    ),
    ..._source.fields(),
  ], onSave: _save);
}

// ───────────────────────── جرعة أطفال ─────────────────────────

class _DoseEditor extends StatefulWidget {
  const _DoseEditor(this.subject, this.title, this.old);
  final MedicalSubject subject;
  final String title;
  final MedicalRecord? old;

  @override
  State<_DoseEditor> createState() => _DoseEditorState();
}

class _DoseEditorState extends State<_DoseEditor> {
  late final _source = _Source(widget.old);
  late final DoseRule? _was = widget.old?.doseRule;
  late DoseVerdict _verdict = _was?.verdict ?? DoseVerdict.dose;
  late DrugRoute? _route = DrugRoute.of(widget.old?.route);
  late bool _byWeight = _was?.byWeight ?? true;
  late bool _perDay = _was?.perDay ?? false;
  late String _unit = _was?.unit ?? 'mg';
  late AgeUnit _fromUnit = _was?.ageFrom?.unit ?? AgeUnit.month;
  late AgeUnit _toUnit = _was?.ageTo?.unit ?? AgeUnit.year;

  static String _n(num? v) => v == null ? '' : plainNumber(v.toDouble());
  late final _fields = {
    'indication': TextEditingController(text: _was?.indication),
    'ageFrom': TextEditingController(text: _n(_was?.ageFrom?.value)),
    'ageTo': TextEditingController(text: _n(_was?.ageTo?.value)),
    'weightFrom': TextEditingController(text: _n(_was?.weightFrom)),
    'weightTo': TextEditingController(text: _n(_was?.weightTo)),
    'min': TextEditingController(text: _n(_was?.min)),
    'max': TextEditingController(text: _n(_was?.max)),
    'timesMin': TextEditingController(text: _n(_was?.timesMin)),
    'timesMax': TextEditingController(text: _n(_was?.timesMax)),
    'gap': TextEditingController(text: _n(_was?.gapHours)),
    'maxSingle': TextEditingController(text: _n(_was?.maxSingle)),
    'maxDaily': TextEditingController(text: _n(_was?.maxDaily)),
    'maxDailyKg': TextEditingController(text: _n(_was?.maxDailyPerKg)),
    'duration': TextEditingController(text: _was?.duration),
    'note': TextEditingController(text: _was?.note),
  };

  @override
  void dispose() {
    _source.dispose();
    for (final c in _fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  String? _text(String k) {
    final v = _fields[k]!.text.trim();
    return v.isEmpty ? null : v;
  }

  /// رقم الخانة. نص لا يُقرأ رقمًا يُرفض ولا يُعامل كخانة فارغة.
  double? _num(String k) {
    final v = _text(k);
    if (v == null) return null;
    return double.tryParse(latinDigits(v).replaceAll(',', '.')) ?? double.nan;
  }

  int? _int(String k) {
    final v = _num(k);
    if (v == null) return null;
    return v.isNaN || v != v.roundToDouble() ? -1 : v.toInt();
  }

  bool get _badNumber => [
    for (final k in _fields.keys)
      if (!const ['indication', 'duration', 'note'].contains(k)) _num(k),
  ].any((v) => v != null && v.isNaN);

  DoseRule get _rule {
    Age? age(String k, AgeUnit u) => switch (_num(k)) {
      null => null,
      final v => Age(v, u),
    };
    final dose = _verdict == DoseVerdict.dose;
    return DoseRule(
      verdict: _verdict,
      indication: _text('indication'),
      ageFrom: age('ageFrom', _fromUnit),
      ageTo: age('ageTo', _toUnit),
      weightFrom: _num('weightFrom'),
      weightTo: _num('weightTo'),
      byWeight: _byWeight,
      perDay: _perDay,
      min: dose ? _num('min') ?? _num('max') : null,
      max: dose ? _num('max') : null,
      unit: _unit,
      timesMin: dose ? _int('timesMin') ?? _int('timesMax') : null,
      timesMax: dose ? _int('timesMax') : null,
      gapHours: dose ? _num('gap') : null,
      maxSingle: dose ? _num('maxSingle') : null,
      maxDaily: dose ? _num('maxDaily') : null,
      maxDailyPerKg: dose ? _num('maxDailyKg') : null,
      duration: dose ? _text('duration') : null,
      note: _text('note'),
    );
  }

  Future<void> _save() async {
    if (_badNumber) {
      await showErrorDialog(context, 'خانة رقم فيها نص. اكتب أرقامًا فقط');
      return;
    }
    if (!mounted) return;
    final repo = AppScope.of(context).medical;
    final ctx = SessionScope.of(context);
    if (await runGuarded(
      context,
      () => repo.saveDose(
        ctx,
        widget.subject,
        _rule,
        _source.input(route: _route),
        old: widget.old,
      ),
    )) {
      if (!mounted) return;
      showSuccess(context, 'تم الحفظ كمسودة');
      Navigator.pop(context);
    }
  }

  Widget _box(String k, String label, {String? helper}) => TextField(
    controller: _fields[k],
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    decoration: InputDecoration(
      labelText: label,
      helperText: helper,
      helperMaxLines: 2,
    ),
    onChanged: (_) => setState(() {}),
  );

  Widget _two(Widget a, Widget b) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: a),
        const SizedBox(width: 8),
        Expanded(child: b),
      ],
    ),
  );

  Widget _ageUnit(AgeUnit v, ValueChanged<AgeUnit> on) =>
      DropdownButtonFormField<AgeUnit>(
        initialValue: v,
        decoration: const InputDecoration(labelText: 'وحدة العمر'),
        items: [
          for (final u in AgeUnit.values)
            DropdownMenuItem(value: u, child: Text(u.label)),
        ],
        onChanged: (u) => setState(() => on(u!)),
      );

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final u = doseUnitLabels[_unit]!;
    final rule = _rule;
    final ready = !_badNumber && rule.problems().isEmpty;
    return _page('جرعة أطفال', [
      Text(widget.title, style: t.textTheme.titleLarge),
      const SizedBox(height: 12),
      SegmentedButton<DoseVerdict>(
        segments: const [
          ButtonSegment(value: DoseVerdict.dose, label: Text('جرعة')),
          ButtonSegment(value: DoseVerdict.doctor, label: Text('طبيب فقط')),
          ButtonSegment(value: DoseVerdict.forbidden, label: Text('ممنوع')),
        ],
        selected: {_verdict},
        onSelectionChanged: (s) => setState(() => _verdict = s.first),
      ),
      if (!widget.subject.isMedicine) ...[
        const SizedBox(height: 12),
        _RouteField(
          value: _route,
          required: true,
          onChanged: (v) => setState(() => _route = v),
        ),
      ],
      const SizedBox(height: 12),
      TextField(
        controller: _fields['indication'],
        decoration: const InputDecoration(
          labelText: 'لأي حالة (اختياري)',
          hintText: 'فارغ = لكل الحالات',
        ),
        onChanged: (_) => setState(() {}),
      ),
      const SizedBox(height: 16),
      Text('لأي عمر أو وزن', style: t.textTheme.titleMedium),
      _two(
        _box('ageFrom', 'من عمر'),
        _ageUnit(_fromUnit, (v) => _fromUnit = v),
      ),
      _two(
        _box('ageTo', 'إلى أقل من عمر'),
        _ageUnit(_toUnit, (v) => _toUnit = v),
      ),
      _two(
        _box('weightFrom', 'من وزن (كغ)'),
        _box('weightTo', 'إلى أقل من وزن (كغ)'),
      ),
      if (_verdict == DoseVerdict.dose) ...[
        const SizedBox(height: 16),
        Text('الجرعة كما في المصدر', style: t.textTheme.titleMedium),
        const SizedBox(height: 8),
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(value: true, label: Text('لكل كيلوغرام')),
            ButtonSegment(value: false, label: Text('كمية ثابتة')),
          ],
          selected: {_byWeight},
          onSelectionChanged: (s) => setState(() => _byWeight = s.first),
        ),
        const SizedBox(height: 8),
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(value: false, label: Text('للمرة الواحدة')),
            ButtonSegment(value: true, label: Text('لليوم كله')),
          ],
          selected: {_perDay},
          onSelectionChanged: (s) => setState(() => _perDay = s.first),
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          initialValue: _unit,
          decoration: const InputDecoration(labelText: 'وحدة الجرعة'),
          items: [
            for (final e in doseUnitLabels.entries)
              DropdownMenuItem(value: e.key, child: Text(e.value)),
          ],
          onChanged: (v) => setState(() => _unit = v!),
        ),
        _two(
          _box('min', 'أقل جرعة', helper: 'فارغ = نفس الأعلى'),
          _box('max', 'أعلى جرعة *'),
        ),
        _two(
          _box('timesMin', 'أقل مرات باليوم', helper: 'فارغ = نفس الأعلى'),
          _box('timesMax', 'أعلى مرات باليوم *'),
        ),
        _two(
          _box('maxSingle', 'أقصى للمرة ($u)'),
          _box('maxDaily', 'أقصى باليوم ($u)'),
        ),
        _two(
          _box('maxDailyKg', 'أقصى باليوم لكل كغ'),
          _box('gap', 'ساعات بين المرتين'),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _fields['duration'],
          decoration: const InputDecoration(labelText: 'مدة العلاج (اختياري)'),
          onChanged: (_) => setState(() {}),
        ),
      ],
      const SizedBox(height: 12),
      TextField(
        controller: _fields['note'],
        minLines: 1,
        maxLines: 5,
        decoration: const InputDecoration(
          labelText: 'ملاحظة تظهر مع الجرعة (اختياري)',
        ),
      ),
      ..._source.fields(),
      const SizedBox(height: 16),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Text(
            ready
                ? 'كما ستُحفظ، قارنها بالمصدر:\n${rule.band}\n${rule.summary}'
                : _badNumber
                ? 'خانة رقم فيها نص'
                : 'ينقص:\n${rule.problems().join('\n')}',
          ),
        ),
      ),
    ], onSave: _save);
  }
}
