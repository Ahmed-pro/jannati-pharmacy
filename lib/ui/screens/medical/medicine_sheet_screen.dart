import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../core/dosing.dart';
import '../../../core/medical.dart';
import '../../../core/permissions.dart';
import '../../../core/plural.dart';
import '../../../data/db/database.dart';
import '../../../data/repo/medical_repo.dart';
import '../../../data/repo/medicine_sheet.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/composition_fields.dart';
import '../../widgets/medical_widgets.dart';
import '../inventory/medicine_form_screen.dart';
import 'dose_sheet.dart';
import 'weight_dose_screen.dart';

/// معلومات دواء في صفحة واحدة، تُختار بالضغط: لمن يناسب، وجرعاته، وأعراضه
/// الجانبية. ما كُتب من قبل يظهر محددًا، وزر واحد يحفظ ويعتمد.
class MedicineSheetScreen extends StatefulWidget {
  const MedicineSheetScreen({
    super.key,
    required this.medicineId,
    this.queue = const [],
  });
  final String medicineId;

  /// أدوية تنتظر المراجعة بعد هذا: الحفظ يفتح التالي.
  final List<String> queue;

  @override
  State<MedicineSheetScreen> createState() => _MedicineSheetScreenState();
}

/// قيمة وملاحظتها، كما حُفظت وكما هي الآن.
class _Fact {
  _Fact(this.value0, this.note0) : value = value0, note = note0;
  final String? value0;
  final String? note0;
  String? value;
  String? note;

  bool get changed => value != value0 || note != note0;

  void pick(String? v) {
    // الملاحظة تخص قيمتها: قيمة أخرى تبدأ بلا ملاحظة.
    note = v == value0 ? note0 : null;
    value = v;
  }
}

/// جرعة في الصفحة: محفوظة كما هي، أو عُدلت، أو جديدة ([record] = null).
class _Dose {
  _Dose(this.record, this.rule) : changed = record == null;
  final MedicalRecord? record;
  DoseRule rule;
  bool changed;
}

class _MedicineSheetScreenState extends State<MedicineSheetScreen> {
  MedicineSheet? _sheet;
  Map<Topic, _Fact> _facts = {};
  List<_Dose> _doses = [];
  final _removed = <MedicalRecord>[];

  /// شكل اختير هنا لدواء بلا شكل.
  DrugForm? _form;
  bool _byMonths = false;
  Set<String> _effects = {};
  final _typed = <String>{};

  static const _other = 'مرجع آخر';
  String? _source;
  final _sourceText = TextEditingController();
  final _name = TextEditingController();
  bool _approve = true;
  bool _busy = false;
  String? _sourceError;
  String? _nameError;
  final _sourceKey = GlobalKey();
  final _nameKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _sourceText.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final repo = AppScope.of(context).medical;
    final ctx = SessionScope.of(context);
    final sheet = await repo.sheet(widget.medicineId);
    final name = await repo.lastPharmacist(ctx);
    if (!mounted) return;
    if (name != null && _name.text.isEmpty) _name.text = name;
    setState(() => _show(sheet));
  }

  /// يعرض [sheet]، ويبقى ما غيّره المستخدم كما هو.
  void _show(MedicineSheet sheet) {
    final before = _facts;
    final effectsBefore = _effectsChanged ? _effects : null;
    _sheet = sheet;
    _facts = {
      for (final p in Patient.values)
        for (final t in p.topics)
          t: () {
            final a = sheet.answers[t]!;
            final f = _Fact(
              a.value?.code,
              // ملاحظات أكثر من مادة تُعرض ولا تُعدل: لكل واحدة مصدرها.
              a.records.length == 1 && a.records.single.kind == 'fact'
                  ? a.records.single.detail
                  : null,
            );
            final old = before[t];
            if (old != null && old.changed) {
              f
                ..value = old.value
                ..note = old.note;
            }
            return f;
          }(),
    };
    final months = [for (final t in Patient.pregnant.topics) _facts[t]!];
    _byMonths = months.any(
      (f) => f.value != months.first.value || f.note != months.first.note,
    );
    final m = sheet.medicine;
    _doses = [
      for (final r in [
        ...sheet.index.ownDoses(m),
        ...sheet.index.sharedDoses(m),
      ])
        _doses.where((d) => d.record?.id == r.id).firstOrNull ??
            _Dose(r, r.doseRule),
      ..._doses.where((d) => d.record == null),
    ]..removeWhere((d) => _removed.any((r) => r.id == d.record?.id));
    _effects = effectsBefore ?? {...sheet.sideEffects};
    _typed.addAll(
      sheet.sideEffects.where((e) => !commonSideEffects.contains(e)),
    );
  }

  bool get _effectsChanged {
    final was = _sheet?.sideEffects.toSet() ?? const <String>{};
    return _effects.length != was.length || !_effects.containsAll(was);
  }

  SheetEdits get _edits {
    final effects = _effects.toList();
    return SheetEdits(
      form: _form,
      facts: {
        for (final MapEntry(key: t, value: f) in _facts.entries)
          if (f.changed)
            t: f.value == null
                ? null
                : FactEdit(
                    value: f.value,
                    detail: f.note,
                    sourced: f.value != f.value0,
                  ),
        if (_effectsChanged)
          Topic.sideEffects: effects.isEmpty
              ? null
              : FactEdit(
                  detail: effects.join('، '),
                  sourced: !_sheet!.sideEffects.toSet().containsAll(effects),
                ),
      },
      doses: [
        for (final d in _doses)
          if (d.changed) DoseEdit(d.rule, old: d.record),
      ],
      removed: _removed,
    );
  }

  // ───────────────────────── الحفظ ─────────────────────────

  String? _readSource() => _source == _other
      ? (_sourceText.text.trim().isEmpty ? null : _sourceText.text.trim())
      : _source;

  void _reveal(GlobalKey key) {
    final c = key.currentContext;
    if (c != null) {
      Scrollable.ensureVisible(
        c,
        duration: const Duration(milliseconds: 250),
        alignment: .5,
      );
    }
  }

  Future<void> _save({required bool approve}) async {
    final edits = _edits;
    final source = _readSource();
    if (edits.needsSource && source == null) {
      setState(
        () => _sourceError = _source == _other
            ? 'اكتب اسم المرجع والصفحة'
            : 'اختر من أين أخذت المعلومات الجديدة',
      );
      _reveal(_sourceKey);
      return;
    }
    if (approve && _name.text.trim().isEmpty) {
      setState(() => _nameError = 'اكتب اسم الصيدلي الذي راجعها');
      _reveal(_nameKey);
      return;
    }
    final repo = AppScope.of(context).medical;
    final ctx = SessionScope.of(context);
    setState(() => _busy = true);
    final ok = await runGuarded(
      context,
      () => repo.saveSheet(
        ctx,
        _sheet!,
        edits,
        source: source ?? '',
        pharmacist: approve ? _name.text : null,
      ),
    );
    if (!mounted) return;
    if (!ok) {
      setState(() => _busy = false);
      return;
    }
    showSuccess(
      context,
      approve
          ? 'اعتُمدت معلومات ${bidi(_sheet!.medicine.tradeName)}'
          : 'حُفظت، وتظهر للموظفين بعد اعتماد الصيدلي',
    );
    await _next();
  }

  /// الدواء التالي الذي ما زال ينتظر: اعتماد مادة يعتمد كل أدويتها.
  Future<void> _next() async {
    final repo = AppScope.of(context).medical;
    final nav = Navigator.of(context);
    final waiting = {
      if (widget.queue.isNotEmpty)
        for (final s in await repo.sheets())
          if (s.status == SheetStatus.review) s.medicine.id,
    };
    if (!mounted) return;
    final rest = widget.queue.where(waiting.contains).toList();
    if (rest.isEmpty) {
      nav.pop();
      return;
    }
    await nav.pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) =>
            MedicineSheetScreen(medicineId: rest.first, queue: rest.sublist(1)),
      ),
    );
  }

  // ───────────────────────── التعديل ─────────────────────────

  void _pick(List<Topic> topics, String? v) => setState(() {
    for (final t in topics) {
      final f = _facts[t]!;
      // معلومة يأخذ منها غير هذا الدواء لا تُمسح من هنا، فترجع كما كانت.
      f.pick(
        v == null && f.value0 != null && !_sheet!.canClear(t) ? f.value0 : v,
      );
    }
  });

  Future<void> _editNote(List<Topic> topics, String label) async {
    final typed = await askText(
      context,
      title: 'ملاحظة: $label',
      label: 'تظهر للموظف تحت الاختيار',
      initial: _facts[topics.first]!.note,
      optional: true,
    );
    if (typed == null || !mounted) return;
    setState(() {
      for (final t in topics) {
        _facts[t]!.note = typed.isEmpty ? null : typed;
      }
    });
  }

  Future<void> _addEffect() async {
    final typed = await askText(
      context,
      title: 'عرض جانبي آخر',
      label: 'اكتبه، وافصل بين أكثر من واحد بفاصلة',
      confirm: 'إضافة',
    );
    if (typed == null || !mounted) return;
    setState(() {
      for (final e in splitSideEffects(typed)) {
        _effects.add(e);
        if (!commonSideEffects.contains(e)) _typed.add(e);
      }
    });
  }

  Future<void> _pickForm() async {
    final picked = await pickDrugForm(context, _form);
    if (picked == null || picked.$1 == null || !mounted) return;
    setState(() {
      _form = picked.$1;
      _show(_sheet!.withForm(_form!));
    });
  }

  String? _sharedName(_Dose d) => d.record?.isSubstance ?? false
      ? _sheet!.index.substanceName(d.record!.subjectId)
      : null;

  Future<void> _openDose(_Dose? d, {bool byWeight = false}) async {
    final form = _sheet!.medicine.drugForm;
    final picked = byWeight || d != null && !pickableDose(d.rule, form)
        ? await editWeightDose(
            context,
            form: form,
            initial: d?.rule,
            sharedWith: d == null ? null : _sharedName(d),
          )
        : await pickDose(context, form: form, initial: d?.rule);
    if (picked == null || !mounted) return;
    setState(() {
      final rule = picked.$1;
      if (rule == null) {
        _doses.remove(d);
        if (d?.record case final r?) _removed.add(r);
      } else if (d == null) {
        _doses.add(_Dose(null, rule));
      } else {
        d
          ..rule = rule
          ..changed = true;
      }
    });
  }

  // ───────────────────────── العرض ─────────────────────────

  @override
  Widget build(BuildContext context) {
    final sheet = _sheet;
    if (sheet == null) {
      return const Scaffold(
        appBar: BoxBar(title: 'المعلومات الطبية'),
        body: Center(child: CircularProgressIndicator()),
      );
    }
    final ctx = SessionScope.of(context);
    final edit = can(ctx, Permission.editMedical);
    final canApprove = can(ctx, Permission.approveMedical);
    final edits = _edits;
    final left = widget.queue.length;
    return LeaveGuard(
      dirty: !edits.isEmpty && !_busy,
      child: Scaffold(
        appBar: BoxBar(
          title: sheet.medicine.tradeName,
          entity: true,
          strength: left == 0
              ? null
              : Strength('${left + 1}', label: 'دواء للمراجعة'),
          actions: [
            if (left > 0)
              TextButton(
                onPressed: _busy ? null : _skip,
                child: const Text('تخطي'),
              ),
          ],
        ),
        bottomNavigationBar: BottomAction(
          child: SaveButton(
            label: canApprove && _approve ? 'حفظ واعتماد' : 'حفظ للمراجعة',
            busy: _busy,
            onPressed:
                edits.isEmpty &&
                    !(canApprove && _approve && sheet.drafts.isNotEmpty)
                ? null
                : () => _save(approve: canApprove && _approve),
          ),
        ),
        body: ListView(
          padding: pagePadding(context, top: 14),
          children: [
            _about(sheet),
            if (sheet.medicine.form == null || _form != null) _formShelf(sheet),
            Shelf(
              title: 'لمن يناسب',
              children: [for (final p in Patient.values) ..._patient(p, edit)],
            ),
            _doseShelf(sheet, edit),
            _effectShelf(edit),
            if (edits.needsSource) _sourceShelf(sheet),
            _sources(sheet),
            if (canApprove) _approval(),
          ],
        ),
      ),
    );
  }

  Future<void> _skip() async {
    final rest = widget.queue;
    await Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) =>
            MedicineSheetScreen(medicineId: rest.first, queue: rest.sublist(1)),
      ),
    );
  }

  /// مادة الدواء، وعلى ماذا تُحفظ المعلومات.
  Widget _about(MedicineSheet sheet) {
    final m = sheet.medicine;
    final made = sheet.index.composition(m);
    final t = context.texts;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            joinText([
              if (made != null) bidi(made) else 'المادة الفعالة غير مكتوبة',
              ?m.drugForm?.label,
            ]),
            style: t.bodyLarge,
          ),
          if (made == null &&
              can(SessionScope.of(context), Permission.manageInventory))
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                style: TextButton.styleFrom(padding: EdgeInsets.zero),
                onPressed: () async {
                  await Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => MedicineFormScreen(existing: m),
                    ),
                  );
                  if (mounted) await _load();
                },
                child: const Text('كتابة المادة الفعالة'),
              ),
            )
          else if (sheet.sharedBy > 0)
            Text(
              'الحامل والمرضع وكبير السن والأعراض الجانبية تُحفظ لكل أدوية '
              '${bidi(sheet.index.substanceName(m.ingredientList.single.substanceId))} '
              'عندك (${medicinesText(sheet.sharedBy + 1)}). الرضيع والطفل '
              'لهذا الدواء وحده.',
              style: t.bodySmall,
            ),
        ],
      ),
    );
  }

  Widget _formShelf(MedicineSheet sheet) => Shelf(
    title: 'شكل الدواء',
    children: [
      ListTile(
        title: Text(_form?.label ?? 'غير محدد'),
        subtitle: const Text('حتى تظهر كمية الجرعة بوحدتها: مل أو حبة'),
        trailing: TextButton(
          onPressed: _pickForm,
          child: Text(_form == null ? 'اختيار' : 'تغيير'),
        ),
        onTap: _pickForm,
      ),
    ],
  );

  List<Widget> _patient(Patient p, bool edit) {
    if (p != Patient.pregnant) {
      return [_suitRow(p.label, p.topics, edit, hint: p.hint)];
    }
    final months = [for (final t in p.topics) _facts[t]!];
    if (!_byMonths) {
      return [
        _suitRow(
          p.label,
          p.topics,
          edit,
          action: !edit
              ? null
              : TextButton(
                  onPressed: () => setState(() => _byMonths = true),
                  child: const Text('حسب الأشهر'),
                ),
        ),
      ];
    }
    final same = months.every(
      (f) => f.value == months.first.value && f.note == months.first.note,
    );
    return [
      for (final (i, t) in p.topics.indexed)
        _suitRow(
          i == 0 ? p.label : null,
          [t],
          edit,
          hint: const ['الأشهر 1 إلى 3', 'الأشهر 4 إلى 6', 'الأشهر 7 إلى 9'][i],
          action: i == 0 && edit && same
              ? TextButton(
                  onPressed: () => setState(() => _byMonths = false),
                  child: const Text('كل الأشهر'),
                )
              : null,
        ),
    ];
  }

  Widget _suitRow(
    String? label,
    List<Topic> topics,
    bool edit, {
    String? hint,
    Widget? action,
  }) {
    final t = context.texts;
    final f = _facts[topics.first]!;
    final a = _sheet!.answers[topics.first]!;
    final untouched = !f.changed;
    final name = label ?? hint!;
    final notes = untouched
        ? [
            for (final r in a.records)
              if (r.kind == 'dose')
                'من جرعاته: ${r.doseRule.band}، ${r.doseRule.verdict.label}'
              else if (r.detail != null)
                a.records.length > 1
                    ? '${_sheet!.index.substanceName(r.subjectId)}: ${r.detail}'
                    : r.detail!,
            if (a.missing.isNotEmpty && a.records.isNotEmpty)
              'لا معلومة عن ${a.missing.join('، ')}',
          ]
        : [?f.note];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 40),
            child: Row(
              children: [
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      text: label ?? '',
                      style: t.bodyLarge,
                      children: [
                        if (hint != null)
                          TextSpan(
                            text: label == null ? hint : '  $hint',
                            style: t.bodySmall,
                          ),
                      ],
                    ),
                  ),
                ),
                ?action,
                if (edit && f.value != null)
                  IconButton(
                    tooltip: 'ملاحظة عن $name',
                    icon: const Icon(Icons.edit_note),
                    onPressed: () => _editNote(topics, name),
                  ),
              ],
            ),
          ),
          SuitPicker(
            value: f.value,
            onChanged: edit ? (v) => _pick(topics, v) : null,
          ),
          for (final n in notes)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(n, style: t.bodySmall),
            ),
        ],
      ),
    );
  }

  Widget _doseShelf(MedicineSheet sheet, bool edit) {
    final form = sheet.medicine.drugForm;
    final made = sheet.medicine.ingredientList;
    final ingredient = made.length == 1 ? made.single : null;
    bool isShared(_Dose d) =>
        d.record?.isSubstance ?? !sheet.doseSubject(d.rule).isMedicine;
    final own = [
      for (final d in _doses)
        if (!isShared(d)) d,
    ];
    final mine = [for (final d in own) d.rule];
    final lines = [
      for (final d in own) (d, d.rule),
      for (final d in _doses)
        if (isShared(d))
          for (final r in MedicalIndex.leftOf(d.rule, mine)) (d, r),
    ]..sort((a, b) => MedicalIndex.byAge(a.$2, b.$2));
    // كلها جرعات المادة: يُقال مرة واحدة لا مع كل سطر.
    final allShared =
        sheet.sharedBy > 0 &&
        lines.isNotEmpty &&
        lines.every((l) => _sharedName(l.$1) != null);
    return Shelf(
      title: 'الجرعات',
      children: [
        if (allShared)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: Text(
              'مكتوبة لكل أدوية ${bidi(_sharedName(lines.first.$1)!)} عندك، '
              'وتعديلها هنا يعدلها لها كلها.',
              style: context.texts.bodySmall,
            ),
          ),
        ...doseTiles(
          [for (final (_, rule) in lines) rule],
          ingredient: ingredient,
          form: form,
          sharedName: allShared || sheet.sharedBy == 0
              ? null
              : (i) => _sharedName(lines[i].$1),
          onTap: edit ? (i) => _openDose(lines[i].$1) : null,
        ),
        if (edit)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
            child: Wrap(
              children: [
                TextButton.icon(
                  onPressed: () async {
                    if (form == null) await _pickForm();
                    if (!mounted || _sheet!.medicine.form == null) return;
                    await _openDose(null);
                  },
                  icon: const Icon(Icons.add),
                  label: const Text('إضافة جرعة'),
                ),
                TextButton(
                  onPressed: () => _openDose(null, byWeight: true),
                  child: const Text('جرعة حسب الوزن'),
                ),
              ],
            ),
          )
        else if (lines.isEmpty)
          const ListTile(title: Text('لم تُكتب جرعات')),
      ],
    );
  }

  Widget _effectShelf(bool edit) => Shelf(
    title: 'الأعراض الجانبية',
    divided: false,
    padding: const EdgeInsets.all(14),
    children: [
      Wrap(
        spacing: 8,
        children: [
          for (final e in [..._typed, ...commonSideEffects])
            if (edit || _effects.contains(e))
              FilterChip(
                label: Text(e, softWrap: true, maxLines: 4),
                selected: _effects.contains(e),
                showCheckmark: false,
                onSelected: !edit
                    ? null
                    : (on) => setState(
                        () => on ? _effects.add(e) : _effects.remove(e),
                      ),
              ),
          if (edit)
            ActionChip(
              avatar: const Icon(Icons.add),
              label: const Text('غيرها'),
              onPressed: _addEffect,
            ),
        ],
      ),
    ],
  );

  Widget _sourceShelf(MedicineSheet sheet) {
    final name = sheet.medicine.tradeName;
    return Shelf(
      key: _sourceKey,
      title: 'من أين المعلومات الجديدة؟',
      divided: false,
      padding: const EdgeInsets.all(14),
      children: [
        ChoiceRow<String?>(
          options: {
            'نشرة $name': 'نشرة الدواء',
            'علبة $name': 'مكتوبة على العلبة',
            _other: 'مرجع آخر',
          },
          selected: _source,
          onChanged: (v) => setState(() {
            _source = v;
            _sourceError = null;
          }),
        ),
        if (_source == _other) ...[
          const SizedBox(height: 12),
          TextField(
            controller: _sourceText,
            decoration: const InputDecoration(
              labelText: 'اسم المرجع ورقم الصفحة',
            ),
            onChanged: (_) => setState(() => _sourceError = null),
          ),
        ],
        if (_sourceError != null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              _sourceError!,
              style: TextStyle(color: context.colors.error),
            ),
          ),
      ],
    );
  }

  /// مصادر ما هو مكتوب الآن، ليُراجع منها قبل الاعتماد.
  Widget _sources(MedicineSheet sheet) {
    final sources = <(String, String?)>{
      for (final r in sheet.records) (r.source, r.sourceUrl),
    };
    if (sources.isEmpty) return const SizedBox.shrink();
    return Shelf(
      title: 'مصدر المعلومات المكتوبة',
      divided: false,
      padding: const EdgeInsets.all(16),
      children: [
        for (final (i, (source, url)) in sources.indexed) ...[
          if (i > 0) const SizedBox(height: 10),
          SelectableText(
            [source, if (url != null) bidi(url)].join('\n'),
            style: context.texts.bodySmall,
          ),
        ],
      ],
    );
  }

  Widget _approval() => ApprovalShelf(
    key: _nameKey,
    on: _approve,
    name: _name,
    error: _nameError,
    hint: 'تظهر للموظفين فور الحفظ',
    onChanged: (v) => setState(() {
      _approve = v;
      _nameError = null;
    }),
  );
}
