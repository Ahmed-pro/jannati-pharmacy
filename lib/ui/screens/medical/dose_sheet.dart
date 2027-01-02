import 'package:material_ui/material_ui.dart';

import '../../../core/dosing.dart';
import '../../../core/medical.dart';
import '../../../core/plural.dart';
import '../../theme.dart';
import '../../widgets/common.dart';

/// الكميات التي تُختار بضغطة لكل شكل، بوحدتها. فارغ: شكل لا تُقاس له كمية،
/// كالكريم. ليست جرعات مقترحة: لا شيء منها محدد من البداية.
Map<String, List<double>> doseChoices(DrugForm? form) => switch (form) {
  DrugForm.syrup || DrugForm.suspension => const {
    'ml': [2.5, 5, 7.5, 10, 15, 20],
  },
  DrugForm.oralDrops => const {
    'drop': [5, 10, 15, 20, 25, 30],
    'ml': [0.25, 0.5, 1, 1.5, 2, 2.5],
  },
  DrugForm.tablet || DrugForm.effervescent || DrugForm.sachet => const {
    'unit': [0.5, 1, 1.5, 2, 3],
  },
  DrugForm.capsule || DrugForm.suppository => const {
    'unit': [1, 2, 3],
  },
  DrugForm.injection || DrugForm.nebules => const {
    'ml': [1, 2, 2.5, 3, 5],
  },
  DrugForm.eyeDrops || DrugForm.earDrops => const {
    'drop': [1, 2, 3, 4, 5],
  },
  DrugForm.nasalSpray => const {
    'puff': [1, 2],
    'drop': [1, 2, 3],
  },
  DrugForm.inhaler => const {
    'puff': [1, 2, 4],
  },
  DrugForm.mouthwash => const {
    'ml': [5, 10, 15, 20],
  },
  DrugForm.other => const {
    'ml': [2.5, 5, 10, 15],
    'unit': [1, 2],
    'drop': [1, 2, 5, 10],
  },
  _ => const {},
};

/// جرعة تُعدّل باختيار: بعمر لا بوزن، وبوحدة تُقاس كما هي لا بالملغ. ما فيه
/// حد أقصى كُتب بنفسه ليس منها: الاختيار يحسب الحد من الكمية وعدد المرات.
bool pickableDose(DoseRule r, DrugForm? form) =>
    !r.needsWeight &&
    r.gapHours == null &&
    r.duration == null &&
    (r.verdict != DoseVerdict.dose ||
        r.problems().isEmpty &&
            !r.perDay &&
            doseChoices(form).containsKey(r.unit) &&
            (r.maxSingle ?? r.max) == r.max &&
            (r.maxDaily! - r.max! * r.timesMax!).abs() < 1e-6);

/// جرعة بالاختيار: لأي عمر، كم كل مرة، وكم مرة باليوم.
///
/// يعيد `(الجرعة,)`، أو `(null,)` لحذفها، أو null إن أُغلقت النافذة.
Future<(DoseRule?,)?> pickDose(
  BuildContext context, {
  required DrugForm? form,
  DoseRule? initial,
}) => showSheet<(DoseRule?,)>(
  context,
  title: initial == null ? 'جرعة جديدة' : 'تعديل الجرعة',
  builder: (_) => _DoseForm(form, initial),
);

/// أعمار كما تأتي في النشرات. [from] إلى أقل من [to].
const _ages = <(Age?, Age?), String>{
  (null, Age(1, AgeUnit.year)): 'أقل من سنة',
  (null, Age(2, AgeUnit.year)): 'أقل من سنتين',
  (Age(6, AgeUnit.month), Age(2, AgeUnit.year)): 'من 6 أشهر إلى سنتين',
  (Age(2, AgeUnit.year), Age(6, AgeUnit.year)): 'من سنتين إلى 6',
  (Age(6, AgeUnit.year), Age(12, AgeUnit.year)): 'من 6 إلى 12 سنة',
  (Age(12, AgeUnit.year), null): '12 سنة فأكثر',
};

class _DoseForm extends StatefulWidget {
  const _DoseForm(this.form, this.initial);
  final DrugForm? form;
  final DoseRule? initial;

  @override
  State<_DoseForm> createState() => _DoseFormState();
}

class _DoseFormState extends State<_DoseForm> {
  late final _was = widget.initial;
  late final _choices = doseChoices(widget.form);

  /// رقم العمر الجاهز، أو -1 لعمر يُكتب. null = لم يُختر.
  late int? _age = _was == null ? null : _presetOf(_was);
  late DoseVerdict _verdict =
      _was?.verdict ??
      (_choices.isEmpty ? DoseVerdict.doctor : DoseVerdict.dose);
  late String _unit = _was != null && _choices.containsKey(_was.unit)
      ? _was.unit
      : _choices.keys.firstOrNull ?? 'ml';
  late final _amounts = <double>{?_was?.min, ?_was?.max};
  late final _times = <int>{?_was?.timesMin, ?_was?.timesMax};

  late final _from = TextEditingController(text: _n(_was?.ageFrom));
  late final _to = TextEditingController(text: _n(_was?.ageTo));
  late AgeUnit _fromUnit = _was?.ageFrom?.unit ?? AgeUnit.month;
  late AgeUnit _toUnit = _was?.ageTo?.unit ?? AgeUnit.year;
  late final _case = TextEditingController(text: _was?.indication);
  late final _note = TextEditingController(text: _was?.note);
  late bool _more = _was?.indication != null || _was?.note != null;

  /// كميات كتبها المستخدم فوق الجاهزة.
  late final _extra = <double>{
    for (final v in _amounts)
      if (!(_choices[_unit] ?? const []).contains(v)) v,
  };
  String? _error;

  static String _n(Age? a) => a == null ? '' : plainNumber(a.value);

  static int _presetOf(DoseRule r) {
    final i = _ages.keys.toList().indexWhere(
      (k) => _same(k.$1, r.ageFrom) && _same(k.$2, r.ageTo),
    );
    return i;
  }

  static bool _same(Age? a, Age? b) =>
      (a == null) == (b == null) &&
      (a == null || (a.days - b!.days).abs() < 1e-6);

  @override
  void dispose() {
    for (final c in [_from, _to, _case, _note]) {
      c.dispose();
    }
    super.dispose();
  }

  static double? _number(String s) =>
      double.tryParse(latinDigits(s.trim()).replaceAll(',', '.'));

  (Age?, Age?)? get _band {
    final i = _age;
    if (i == null) return null;
    if (i >= 0) return _ages.keys.elementAt(i);
    Age? read(TextEditingController c, AgeUnit u) => switch (_number(c.text)) {
      null => null,
      <= 0 => null,
      final v => Age(v, u),
    };
    final band = (read(_from, _fromUnit), read(_to, _toUnit));
    return band == const (null, null) ? null : band;
  }

  /// القاعدة كما هي الآن، أو null إن نقص اختيار.
  DoseRule? get _rule {
    final band = _band;
    if (band == null) return null;
    String? text(TextEditingController c) =>
        c.text.trim().isEmpty ? null : c.text.trim();
    final dose = _verdict == DoseVerdict.dose;
    if (dose && (_amounts.isEmpty || _times.isEmpty)) return null;
    final amounts = _amounts.toList()..sort();
    final times = _times.toList()..sort();
    return DoseRule(
      verdict: _verdict,
      indication: text(_case),
      ageFrom: band.$1,
      ageTo: band.$2,
      byWeight: false,
      min: dose ? amounts.first : null,
      max: dose ? amounts.last : null,
      unit: _unit,
      timesMin: dose ? times.first : null,
      timesMax: dose ? times.last : null,
      // أقصى ما تسمح به الجرعة نفسها: أكبر كمية في أكثر عدد مرات.
      maxDaily: dose ? amounts.last * times.last : null,
      note: text(_note),
    );
  }

  void _toggle<T>(Set<T> set, T v) => setState(() {
    _error = null;
    if (set.remove(v)) return;
    if (set.length > 1) set.clear();
    set.add(v);
  });

  Future<void> _otherAmount() async {
    final typed = await askText(
      context,
      title: 'كمية أخرى',
      label: 'كم ${doseUnitLabels[_unit]} كل مرة',
      confirm: 'اختيار',
      number: true,
    );
    final v = typed == null ? null : _number(typed);
    if (v == null || v <= 0 || !mounted) return;
    _extra.add(v);
    if (!_amounts.contains(v)) _toggle(_amounts, v);
  }

  void _save() {
    final rule = _rule;
    final missing = [
      if (_band == null) 'العمر',
      if (_verdict == DoseVerdict.dose) ...[
        if (_amounts.isEmpty) 'الكمية',
        if (_times.isEmpty) 'كم مرة باليوم',
      ],
    ];
    if (rule == null) {
      setState(() => _error = 'اختر ${missing.join(' و')}');
      return;
    }
    final problems = rule.problems();
    if (problems.isNotEmpty) {
      setState(() => _error = problems.join('\n'));
      return;
    }
    Navigator.pop(context, (rule,));
  }

  Widget _chip(String label, bool on, VoidCallback onTap) => FilterChip(
    label: Text(label),
    selected: on,
    showCheckmark: false,
    onSelected: (_) => onTap(),
  );

  Widget _ageField(
    TextEditingController c,
    String label,
    AgeUnit unit,
    ValueChanged<AgeUnit> onUnit,
  ) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: Row(
      children: [
        Expanded(
          child: TextField(
            controller: c,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(labelText: label),
            onChanged: (_) => setState(() => _error = null),
          ),
        ),
        const SizedBox(width: 10),
        ChoiceRow<AgeUnit>(
          options: {
            AgeUnit.month: 'أشهر',
            AgeUnit.year: 'سنوات',
            if (unit == AgeUnit.day) AgeUnit.day: 'أيام',
          },
          selected: unit,
          onChanged: onUnit,
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final rule = _rule;
    final amounts = [...?_choices[_unit], ..._extra]..sort();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const FieldLabel('لأي عمر', top: 0),
        ChipWrap(
          children: [
            for (final (i, label) in _ages.values.indexed)
              _chip(
                label,
                _age == i,
                () => setState(() {
                  _age = i;
                  _error = null;
                }),
              ),
            _chip('عمر آخر', _age == -1, () => setState(() => _age = -1)),
          ],
        ),
        if (_age == -1) ...[
          _ageField(
            _from,
            'من عمر',
            _fromUnit,
            (u) => setState(() => _fromUnit = u),
          ),
          _ageField(
            _to,
            'إلى أقل من',
            _toUnit,
            (u) => setState(() => _toUnit = u),
          ),
        ],
        const FieldLabel('هل يأخذه؟'),
        ChoiceRow<DoseVerdict>(
          options: {
            if (_choices.isNotEmpty) DoseVerdict.dose: 'نعم، بجرعة',
            DoseVerdict.doctor: 'بإشراف طبيب فقط',
            DoseVerdict.forbidden: 'ممنوع',
          },
          selected: _verdict,
          onChanged: (v) => setState(() {
            _verdict = v;
            _error = null;
          }),
        ),
        if (_verdict == DoseVerdict.dose) ...[
          const FieldLabel('كم كل مرة'),
          if (_choices.length > 1) ...[
            ChoiceRow<String>(
              options: {
                for (final u in _choices.keys) u: 'بال${doseUnitLabels[u]}',
              },
              selected: _unit,
              onChanged: (u) => setState(() {
                _unit = u;
                _amounts.clear();
                _extra.clear();
              }),
            ),
            const SizedBox(height: 8),
          ],
          ChipWrap(
            children: [
              for (final v in amounts)
                _chip(
                  amountText(v, v, _unit, widget.form),
                  _amounts.contains(v),
                  () => _toggle(_amounts, v),
                ),
              ActionChip(
                avatar: const Icon(Icons.add),
                label: const Text('كمية أخرى'),
                onPressed: _otherAmount,
              ),
            ],
          ),
          const FieldLabel('كم مرة باليوم'),
          ChipWrap(
            children: [
              for (final n in const [1, 2, 3, 4, 6])
                _chip(
                  timesCount(n),
                  _times.contains(n),
                  () => _toggle(_times, n),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'لجرعة بين كميتين، مثل 5 إلى 10، اختر الاثنتين.',
            style: context.texts.bodySmall,
          ),
        ],
        if (_more) ...[
          const SizedBox(height: 16),
          TextField(
            controller: _case,
            decoration: const InputDecoration(labelText: 'لأي حالة (اختياري)'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _note,
            minLines: 1,
            maxLines: 3,
            decoration: const InputDecoration(labelText: 'ملاحظة (اختياري)'),
          ),
        ] else
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              onPressed: () => setState(() => _more = true),
              child: const Text('إضافة حالة أو ملاحظة'),
            ),
          ),
        const SizedBox(height: 12),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(_error!, style: TextStyle(color: context.colors.error)),
          )
        else if (rule != null && rule.problems().isEmpty)
          DoseSentence(rule, form: widget.form),
        FilledButton(
          onPressed: _save,
          child: Text(_was == null ? 'إضافة الجرعة' : 'حفظ الجرعة'),
        ),
        if (_was != null)
          DangerButton(
            'حذف الجرعة',
            onPressed: () => Navigator.pop(context, (null,)),
          ),
      ],
    );
  }
}

/// الجرعة جملة كاملة قبل حفظها، لتُقارن بالنشرة.
class DoseSentence extends StatelessWidget {
  const DoseSentence(this.rule, {super.key, this.form});
  final DoseRule rule;
  final DrugForm? form;

  @override
  Widget build(BuildContext context) {
    final max = rule.maxDaily;
    final daily = max == null || rule.byWeight
        ? null
        : 'أقصى حد باليوم ${amountText(max, max, rule.unit, form)}';
    final limits = rule.limits(form);
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      decoration: BoxDecoration(
        color: context.colors.primaryContainer,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Text(
        [
          '${rule.band}: ${rule.text(form: form)}.',
          ...limits,
          if (limits.isEmpty) ?daily,
        ].join('\n'),
        style: context.texts.bodyLarge?.copyWith(
          color: context.colors.onPrimaryContainer,
        ),
      ),
    );
  }
}
