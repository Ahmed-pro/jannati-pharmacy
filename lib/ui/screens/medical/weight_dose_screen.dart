import 'package:material_ui/material_ui.dart';

import '../../../core/dosing.dart';
import '../../../core/medical.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import 'dose_sheet.dart';

/// جرعة حسب الوزن أو بالملغ، كما تُكتب في المراجع. ما يُختار بضغطة له
/// [pickDose].
///
/// يعيد `(الجرعة,)`، أو `(null,)` لحذفها، أو null إن رجع المستخدم.
Future<(DoseRule?,)?> editWeightDose(
  BuildContext context, {
  required DrugForm? form,
  DoseRule? initial,
  String? sharedWith,
}) => Navigator.of(context).push<(DoseRule?,)>(
  MaterialPageRoute(
    builder: (_) => _WeightDoseScreen(form, initial, sharedWith),
  ),
);

class _WeightDoseScreen extends StatefulWidget {
  const _WeightDoseScreen(this.form, this.initial, this.sharedWith);
  final DrugForm? form;
  final DoseRule? initial;

  /// اسم المادة إن كانت الجرعة لكل أدويتها.
  final String? sharedWith;

  @override
  State<_WeightDoseScreen> createState() => _WeightDoseScreenState();
}

class _WeightDoseScreenState extends State<_WeightDoseScreen> {
  late final _was = widget.initial;
  late DoseVerdict _verdict = _was?.verdict ?? DoseVerdict.dose;
  late bool _byWeight = _was?.byWeight ?? true;
  late bool _perDay = _was?.perDay ?? false;
  late String _unit = _was?.unit ?? 'mg';
  late AgeUnit _fromUnit = _was?.ageFrom?.unit ?? AgeUnit.month;
  late AgeUnit _toUnit = _was?.ageTo?.unit ?? AgeUnit.year;
  late final _times = <int>{?_was?.timesMin, ?_was?.timesMax};
  bool _tried = false;

  static String _n(num? v) => v == null ? '' : plainNumber(v.toDouble());
  late final _fields = {
    'ageFrom': TextEditingController(text: _n(_was?.ageFrom?.value)),
    'ageTo': TextEditingController(text: _n(_was?.ageTo?.value)),
    'weightFrom': TextEditingController(text: _n(_was?.weightFrom)),
    'weightTo': TextEditingController(text: _n(_was?.weightTo)),
    'min': TextEditingController(
      text: _was?.min == _was?.max ? '' : _n(_was?.min),
    ),
    'max': TextEditingController(text: _n(_was?.max)),
    'maxSingle': TextEditingController(text: _n(_was?.maxSingle)),
    'maxDaily': TextEditingController(text: _n(_was?.maxDaily)),
    'maxDailyKg': TextEditingController(text: _n(_was?.maxDailyPerKg)),
    'gap': TextEditingController(text: _n(_was?.gapHours)),
  };
  late final _texts = {
    'indication': TextEditingController(text: _was?.indication),
    'duration': TextEditingController(text: _was?.duration),
    'note': TextEditingController(text: _was?.note),
  };

  /// ما في الشاشة نصًا واحدًا، فيُعرف عند الخروج إن تغيّر شيء.
  String get _typed => [
    for (final c in [..._fields.values, ..._texts.values]) c.text,
    _verdict.name,
    _byWeight,
    _perDay,
    _unit,
    _fromUnit.name,
    _toUnit.name,
    ..._times.toList()..sort(),
  ].join('\u0000');
  late final _opened = _typed;

  @override
  void dispose() {
    for (final c in [..._fields.values, ..._texts.values]) {
      c.dispose();
    }
    super.dispose();
  }

  /// رقم الخانة. نص لا يُقرأ رقمًا يُرفض ولا يُعامل كخانة فارغة.
  double? _num(String k) {
    final v = _fields[k]!.text.trim();
    if (v.isEmpty) return null;
    return double.tryParse(latinDigits(v).replaceAll(',', '.')) ?? double.nan;
  }

  String? _text(String k) {
    final v = _texts[k]!.text.trim();
    return v.isEmpty ? null : v;
  }

  List<String> get _problems => _fields.keys.any((k) => _num(k)?.isNaN ?? false)
      ? const ['في خانة رقم نص. اكتب أرقامًا فقط']
      : _rule.problems();

  DoseRule get _rule {
    Age? age(String k, AgeUnit u) => switch (_num(k)) {
      null => null,
      final v => Age(v, u),
    };
    final dose = _verdict == DoseVerdict.dose;
    final times = _times.toList()..sort();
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
      timesMin: dose ? times.firstOrNull : null,
      timesMax: dose ? times.lastOrNull : null,
      gapHours: dose ? _num('gap') : null,
      maxSingle: dose ? _num('maxSingle') : null,
      maxDaily: dose ? _num('maxDaily') : null,
      maxDailyPerKg: dose ? _num('maxDailyKg') : null,
      duration: dose ? _text('duration') : null,
      note: _text('note'),
    );
  }

  void _save() {
    if (_problems.isEmpty) {
      Navigator.pop(context, (_rule,));
      return;
    }
    setState(() => _tried = true);
  }

  Widget _box(String k, String label, {String? suffix}) => TextField(
    controller: _fields[k],
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    decoration: InputDecoration(labelText: label, suffixText: suffix),
    onChanged: (_) => setState(() {}),
  );

  Widget _two(Widget a, Widget b) =>
      Padding(padding: const EdgeInsets.only(top: 12), child: FieldPair(a, b));

  Widget _age(
    String k,
    String label,
    AgeUnit unit,
    ValueChanged<AgeUnit> onUnit,
  ) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: FieldPair(
      _box(k, label),
      Padding(
        padding: const EdgeInsets.only(top: 4),
        child: ChoiceRow<AgeUnit>(
          options: {
            AgeUnit.month: 'أشهر',
            AgeUnit.year: 'سنوات',
            if (unit == AgeUnit.day) AgeUnit.day: 'أيام',
          },
          selected: unit,
          onChanged: (u) => setState(() => onUnit(u)),
        ),
      ),
      need: 148,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final dose = _verdict == DoseVerdict.dose;
    final u = doseUnitLabels[_unit]!;
    const inner = EdgeInsets.fromLTRB(16, 6, 16, 16);
    final problems = _problems;
    return LeaveGuard(
      dirty: _typed != _opened,
      child: Scaffold(
        appBar: BoxBar(
          title: 'جرعة حسب الوزن',
          actions: [
            if (_was != null)
              TextButton(
                onPressed: () => Navigator.pop(context, (null,)),
                child: Text(
                  'حذف',
                  style: TextStyle(color: context.colors.error),
                ),
              ),
          ],
        ),
        bottomNavigationBar: BottomAction(
          child: FilledButton(
            onPressed: _save,
            child: Text(_was == null ? 'إضافة الجرعة' : 'حفظ الجرعة'),
          ),
        ),
        body: ListView(
          padding: pagePadding(context, top: 14),
          children: [
            if (widget.sharedWith != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: Text(
                  'هذه الجرعة لكل أدوية ${bidi(widget.sharedWith!)}، وتعديلها '
                  'يظهر عليها كلها.',
                  style: context.texts.bodyMedium,
                ),
              ),
            ChoiceRow<DoseVerdict>(
              options: const {
                DoseVerdict.dose: 'جرعة',
                DoseVerdict.doctor: 'بإشراف طبيب فقط',
                DoseVerdict.forbidden: 'ممنوع',
              },
              selected: _verdict,
              onChanged: (v) => setState(() => _verdict = v),
            ),
            Shelf(
              title: 'لأي عمر ووزن',
              divided: false,
              padding: inner,
              children: [
                _age('ageFrom', 'من عمر', _fromUnit, (v) => _fromUnit = v),
                _age('ageTo', 'إلى أقل من', _toUnit, (v) => _toUnit = v),
                _two(
                  _box('weightFrom', 'من وزن', suffix: 'كغ'),
                  _box('weightTo', 'إلى أقل من', suffix: 'كغ'),
                ),
              ],
            ),
            if (dose) ...[
              Shelf(
                title: 'الجرعة كما في النشرة',
                divided: false,
                padding: const EdgeInsets.all(16),
                children: [
                  ChoiceRow<bool>(
                    options: const {true: 'لكل كغ', false: 'كمية ثابتة'},
                    selected: _byWeight,
                    onChanged: (v) => setState(() => _byWeight = v),
                  ),
                  const SizedBox(height: 8),
                  ChoiceRow<bool>(
                    options: const {false: 'لكل مرة', true: 'لليوم كله وتُقسم'},
                    selected: _perDay,
                    onChanged: (v) => setState(() => _perDay = v),
                  ),
                  const SizedBox(height: 8),
                  ChoiceRow<String>(
                    options: doseUnitLabels,
                    selected: _unit,
                    onChanged: (v) => setState(() => _unit = v),
                  ),
                  _two(
                    _box('min', 'من (اختياري)', suffix: u),
                    _box('max', 'إلى', suffix: u),
                  ),
                  const FieldLabel('كم مرة باليوم'),
                  ChipWrap(
                    children: [
                      for (var n = 1; n <= 6; n++)
                        FilterChip(
                          label: Text('$n'),
                          selected: _times.contains(n),
                          showCheckmark: false,
                          onSelected: (_) => setState(() {
                            if (_times.remove(n)) return;
                            if (_times.length > 1) _times.clear();
                            _times.add(n);
                          }),
                        ),
                    ],
                  ),
                ],
              ),
              Shelf(
                title: 'الحد الأقصى',
                divided: false,
                padding: inner,
                children: [
                  _two(
                    _box('maxSingle', 'للمرة', suffix: u),
                    _box('maxDaily', 'باليوم', suffix: u),
                  ),
                  _two(
                    _box('maxDailyKg', 'باليوم لكل كغ', suffix: u),
                    _box('gap', 'بين الجرعتين', suffix: 'ساعة'),
                  ),
                ],
              ),
            ],
            Shelf(
              title: 'إضافات (اختيارية)',
              divided: false,
              padding: inner,
              children: [
                for (final (k, label) in [
                  ('indication', 'لأي حالة'),
                  if (dose) ('duration', 'مدة العلاج'),
                  ('note', 'ملاحظة'),
                ])
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: TextField(
                      controller: _texts[k],
                      minLines: 1,
                      maxLines: 3,
                      decoration: InputDecoration(labelText: label),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 18),
            if (problems.isEmpty)
              DoseSentence(_rule, form: widget.form)
            else
              Text(
                problems.join('\n'),
                style: context.texts.bodyMedium?.copyWith(
                  color: _tried
                      ? context.colors.error
                      : context.appColors.muted,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
