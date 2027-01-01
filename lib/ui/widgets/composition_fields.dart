import 'package:material_ui/material_ui.dart';

import '../../app_services.dart';
import '../../core/medical.dart';
import '../../core/permissions.dart';
import '../../data/db/database.dart';
import '../../data/repo/medical_repo.dart';
import 'common.dart';
import 'date_field.dart';

/// الشكل الدوائي والمواد الفعالة وتركيزها في بطاقة الدواء.
class CompositionFields extends StatelessWidget {
  const CompositionFields({
    super.key,
    required this.form,
    required this.ingredients,
    required this.names,
    required this.onForm,
    required this.onIngredients,
  });
  final DrugForm? form;
  final List<Ingredient> ingredients;

  /// أسماء المواد المعروفة.
  final Map<String, String> names;
  final ValueChanged<DrugForm?> onForm;
  final void Function(List<Ingredient>, Map<String, String> newNames)
  onIngredients;

  Future<void> _add(BuildContext context) async {
    final s = await pickSubstance(context);
    if (s == null || !context.mounted) return;
    if (ingredients.any((i) => i.substanceId == s.id)) return;
    final i = await askStrength(context, s.name, Ingredient(s.id), form: form);
    onIngredients([...ingredients, i ?? Ingredient(s.id)], {s.id: s.name});
  }

  Future<void> _edit(BuildContext context, Ingredient old) async {
    final i = await askStrength(
      context,
      names[old.substanceId] ?? '',
      old,
      form: form,
    );
    if (i == null) return;
    onIngredients([for (final x in ingredients) x == old ? i : x], const {});
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      PickField(
        label: 'الشكل الدوائي',
        text: form?.label,
        onTap: () async {
          final v = await pickDrugForm(context, form);
          if (v != null) onForm(v.$1);
        },
      ),
      for (final i in ingredients)
        ListTile(
          contentPadding: const EdgeInsetsDirectional.only(start: 4),
          title: Text(bidi(names[i.substanceId] ?? '…')),
          subtitle: Text(
            i.strength == null ? 'اضغط لكتابة التركيز' : bidi(i.strength!),
          ),
          onTap: () => _edit(context, i),
          trailing: IconButton(
            tooltip: 'حذف المادة',
            icon: const Icon(Icons.delete_outline),
            onPressed: () => onIngredients([
              for (final x in ingredients)
                if (x != i) x,
            ], const {}),
          ),
        ),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton.icon(
          onPressed: () => _add(context),
          icon: const Icon(Icons.add),
          label: Text(
            ingredients.isEmpty
                ? 'إضافة المادة الفعالة وتركيزها'
                : 'إضافة مادة فعالة أخرى',
          ),
        ),
      ),
    ],
  );
}

/// شكل الدواء بضغطة. يعيد `(الشكل,)`، أو null إن أُغلقت النافذة.
Future<(DrugForm?,)?> pickDrugForm(BuildContext context, DrugForm? selected) =>
    showSheet<(DrugForm?,)>(
      context,
      title: 'الشكل الدوائي',
      builder: (sheet) => ChoiceRow<DrugForm?>(
        options: {
          for (final f in DrugForm.values) f: f.label,
          null: 'غير محدد',
        },
        selected: selected,
        onChanged: (f) => Navigator.pop(sheet, (f,)),
      ),
    );

/// تركيز المادة كما على العلبة: الكمية ووحدتها، وفي كم. null = أُغلقت النافذة.
Future<Ingredient?> askStrength(
  BuildContext context,
  String name,
  Ingredient old, {
  DrugForm? form,
}) => showSheet<Ingredient>(
  context,
  title: 'تركيز $name',
  subtitle: 'كما هو مكتوب على العلبة',
  builder: (_) => _StrengthForm(old, form),
);

class _StrengthForm extends StatefulWidget {
  const _StrengthForm(this.old, this.form);
  final Ingredient old;
  final DrugForm? form;

  @override
  State<_StrengthForm> createState() => _StrengthFormState();
}

class _StrengthFormState extends State<_StrengthForm> {
  /// 0 = في القطعة الواحدة، وإلا فعدد المللترات.
  static const _piece = 0.0;
  static const _other = -1.0;

  late final _amount = TextEditingController(
    text: widget.old.amount == null ? '' : plainNumber(widget.old.amount!),
  );
  late final _ml = TextEditingController();
  late String _unit = widget.old.unit ?? 'mg';
  late double? _per = _firstPer();
  String? _error;

  bool get _solid => widget.form?.piece != null;

  double? _firstPer() {
    if (widget.old.amount != null) return widget.old.per ?? _piece;
    // الحبوب تركيزها في الحبة. السائل يُسأل عنه: خطأ فيه يغيّر الجرعة.
    return _solid ? _piece : null;
  }

  @override
  void dispose() {
    _amount.dispose();
    _ml.dispose();
    super.dispose();
  }

  static double? _number(TextEditingController c) {
    final v = double.tryParse(latinDigits(c.text.trim()).replaceAll(',', '.'));
    return v == null || v <= 0 ? null : v;
  }

  void _save() {
    final amount = _number(_amount);
    final percent = _unit == '%';
    final per = percent
        ? _piece
        : _per == _other
        ? _number(_ml)
        : _per;
    if (amount == null || per == null) {
      setState(
        () => _error = amount == null
            ? 'اكتب الكمية، مثل 500'
            : _per == null
            ? 'اختر في كم مل هذه الكمية'
            : 'اكتب عدد المللترات',
      );
      return;
    }
    Navigator.pop(
      context,
      Ingredient(
        widget.old.substanceId,
        amount: amount,
        unit: _unit,
        per: per == _piece ? null : per,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final saved = widget.old.per;
    final form = widget.form;
    final perPiece =
        _solid ||
        form == null ||
        form == DrugForm.injection ||
        form == DrugForm.patch ||
        form == DrugForm.other ||
        widget.old.amount != null && saved == null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _amount,
          autofocus: widget.old.amount == null,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: 'الكمية'),
          onChanged: (_) => setState(() => _error = null),
        ),
        const SizedBox(height: 12),
        ChoiceRow<String>(
          options: strengthUnitLabels,
          selected: _unit,
          onChanged: (v) => setState(() => _unit = v),
        ),
        if (_unit != '%') ...[
          const FieldLabel('في كل'),
          ChoiceRow<double?>(
            options: {
              if (perPiece)
                _piece: switch (form) {
                  DrugForm.injection => 'الحقنة كاملة',
                  DrugForm.patch => 'لصقة',
                  _ => form?.piece?.one ?? 'حبة أو قطعة',
                },
              if (!_solid || saved != null) ...{
                5.0: '5 مل',
                1.0: '1 مل',
                if (saved != null && saved != 5 && saved != 1)
                  saved: '${plainNumber(saved)} مل',
                _other: 'كمية أخرى',
              },
            },
            selected: _per,
            onChanged: (v) => setState(() {
              _per = v;
              _error = null;
            }),
          ),
          if (_per == _other) ...[
            const SizedBox(height: 12),
            TextField(
              controller: _ml,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(labelText: 'كم مل'),
              onChanged: (_) => setState(() => _error = null),
            ),
          ],
        ],
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        const SizedBox(height: 20),
        FilledButton(onPressed: _save, child: const Text('حفظ التركيز')),
        TextButton(
          onPressed: () =>
              Navigator.pop(context, Ingredient(widget.old.substanceId)),
          child: const Text('لا أعرف التركيز'),
        ),
      ],
    );
  }
}

/// اختيار مادة فعالة بالبحث، أو إضافتها إن لم توجد.
Future<Substance?> pickSubstance(BuildContext context) => Navigator.of(
  context,
).push<Substance>(MaterialPageRoute(builder: (_) => const _SubstancePicker()));

class _SubstancePicker extends StatefulWidget {
  const _SubstancePicker();

  @override
  State<_SubstancePicker> createState() => _SubstancePickerState();
}

class _SubstancePickerState extends State<_SubstancePicker> {
  final _q = TextEditingController();
  final _focus = FocusNode();
  List<Substance>? _all;

  @override
  void initState() {
    super.initState();
    _focus.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final all = await AppScope.of(context).medical.substances();
      if (mounted) setState(() => _all = all);
    });
  }

  @override
  void dispose() {
    _q.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _add(String name) async {
    final repo = AppScope.of(context).medical;
    final ctx = SessionScope.of(context);
    Substance? made;
    await runGuarded(context, () async {
      final id = await repo.saveSubstance(ctx, name: name);
      made = (await repo.substances()).firstWhere((s) => s.id == id);
    });
    if (made != null && mounted) Navigator.pop(context, made);
  }

  @override
  Widget build(BuildContext context) {
    final q = _q.text.trim();
    final all = _all ?? const <Substance>[];
    final hits = [
      for (final s in all)
        if (nameKey('${s.name} ${s.aliases ?? ''}').contains(nameKey(q))) s,
    ];
    final ctx = SessionScope.of(context);
    final add =
        q.isNotEmpty &&
        (can(ctx, Permission.editMedical) ||
            can(ctx, Permission.manageInventory)) &&
        MedicalRepo.findIn(all, q) == null;
    return Scaffold(
      appBar: BoxBar(
        title: 'المادة الفعالة',
        bottom: SearchCapsule(
          hint: 'اسم المادة، مثل Paracetamol',
          controller: _q,
          focusNode: _focus,
          onChanged: (_) => setState(() {}),
        ),
      ),
      body: _all == null
          ? const Center(child: CircularProgressIndicator())
          : hits.isEmpty && !add
          ? const EmptyState(
              icon: Icons.science_outlined,
              text: 'اكتب اسم المادة الفعالة',
              hint: 'كما هي مكتوبة على العلبة بالإنجليزي',
            )
          : ShelfListView(
              top: [
                if (add) ...[
                  SheetOption(
                    icon: Icons.add,
                    title: 'إضافة «$q»',
                    subtitle: 'مادة فعالة جديدة',
                    onTap: () => _add(q),
                  ),
                  const SizedBox(height: 4),
                ],
              ],
              count: hits.length,
              row: (i) => ListTile(
                title: Text(bidi(hits[i].name)),
                subtitle: hits[i].aliases == null
                    ? null
                    : Text(hits[i].aliases!),
                onTap: () => Navigator.pop(context, hits[i]),
              ),
            ),
    );
  }
}
