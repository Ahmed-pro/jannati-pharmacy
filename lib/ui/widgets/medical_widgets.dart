import 'package:material_ui/material_ui.dart';

import '../../app_services.dart';
import '../../core/medical.dart';
import '../../core/permissions.dart';
import '../../data/db/database.dart';
import '../../data/repo/medical_repo.dart';
import '../theme.dart';
import 'common.dart';
import 'date_field.dart';

/// يقرأ المعلومات المعتمدة ويعيد البناء كلما تغيّرت.
class MedicalIndexBuilder extends StatefulWidget {
  const MedicalIndexBuilder({super.key, required this.builder});

  /// null قبل أول قراءة.
  final Widget Function(BuildContext, MedicalIndex?) builder;

  @override
  State<MedicalIndexBuilder> createState() => _MedicalIndexBuilderState();
}

class _MedicalIndexBuilderState extends State<MedicalIndexBuilder> {
  Stream<MedicalIndex>? _index;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _index ??= AppScope.of(context).medical.watchIndex();
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<MedicalIndex>(
    stream: _index,
    builder: (context, snap) => widget.builder(context, snap.data),
  );
}

Color toneColor(BuildContext context, Tone tone) => switch (tone) {
  Tone.good => context.appColors.success,
  Tone.warn => context.appColors.warning,
  Tone.bad => Theme.of(context).colorScheme.error,
  Tone.neutral => Theme.of(context).colorScheme.primary,
};

class ToneTag extends StatelessWidget {
  const ToneTag(this.text, this.color, {super.key});
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Text(
      text,
      style: TextStyle(color: color, fontWeight: FontWeight.w600),
    ),
  );
}

/// مصدر المعلومة ومن اعتمدها. يظهر تحت كل معلومة.
class SourceLine extends StatelessWidget {
  const SourceLine(this.r, {super.key});
  final MedicalRecord r;

  @override
  Widget build(BuildContext context) => SelectableText(
    [
      'المصدر: ${r.source}',
      ?r.sourceUrl,
      if (r.isApproved) 'اعتمدها: ${r.approvedName}',
    ].join('\n'),
    style: Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: Theme.of(context).colorScheme.outline),
  );
}

class AlertTile extends StatelessWidget {
  const AlertTile(this.a, {super.key});
  final CartAlert a;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: Icon(
      a.blocks ? Icons.warning_amber_rounded : Icons.info_outline,
      color: toneColor(context, a.tone),
    ),
    title: Text(a.title, style: const TextStyle(fontWeight: FontWeight.w600)),
    subtitle: (a.detail ?? '').isEmpty ? null : Text(a.detail!),
  );
}

/// شريط فوق الدفع: أشد تنبيه على أدوية السلة، والضغط يعرضها كلها.
class CartAlertStrip extends StatefulWidget {
  const CartAlertStrip({super.key, required this.medicineIds});
  final Set<String> medicineIds;

  @override
  State<CartAlertStrip> createState() => _CartAlertStripState();
}

class _CartAlertStripState extends State<CartAlertStrip> {
  Stream<List<CartAlert>>? _alerts;

  void _load() =>
      _alerts = AppScope.of(context).medical
          .watchCartAlerts(widget.medicineIds);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_alerts == null) _load();
  }

  @override
  void didUpdateWidget(CartAlertStrip old) {
    super.didUpdateWidget(old);
    if (old.medicineIds.length != widget.medicineIds.length ||
        !old.medicineIds.containsAll(widget.medicineIds)) {
      _load();
    }
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<List<CartAlert>>(
    stream: _alerts,
    builder: (context, snap) {
      final list = snap.data ?? const <CartAlert>[];
      if (list.isEmpty) return const SizedBox.shrink();
      final color = toneColor(context, list.first.tone);
      return Material(
        color: color.withValues(alpha: 0.12),
        child: ListTile(
          dense: true,
          leading: Icon(Icons.warning_amber_rounded, color: color),
          title: Text(
            list.first.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: color, fontWeight: FontWeight.w600),
          ),
          subtitle: list.length == 1
              ? null
              : Text('وتنبيهات أخرى: ${list.length - 1}'),
          trailing: const Icon(Icons.expand_less),
          onTap: () => showModalBottomSheet<void>(
            context: context,
            isScrollControlled: true,
            useSafeArea: true,
            builder: (_) => ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.all(16),
              children: [for (final a in list) AlertTile(a)],
            ),
          ),
        ),
      );
    },
  );
}

/// تنبيه خطير على السلة: يكمل البائع بقراره، ويُسجل ذلك مع الفاتورة.
Future<bool> confirmAlerts(BuildContext context, List<CartAlert> alerts) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: Icon(
        Icons.warning_amber_rounded,
        color: Theme.of(ctx).colorScheme.error,
      ),
      title: const Text('انتبه قبل البيع'),
      content: SizedBox(
        width: double.maxFinite,
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final a in alerts) AlertTile(a),
            const Text('إذا كانت لنفس الشخص، اسأل الصيدلي قبل إتمام البيع.'),
          ],
        ),
      ),
      actionsOverflowDirection: VerticalDirection.up,
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('إتمام البيع رغم التنبيه'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('رجوع للسلة'),
        ),
      ],
    ),
  );
  return ok == true;
}

/// اختيار مادة فعالة بالبحث، أو إضافتها إن لم توجد.
Future<Substance?> pickSubstance(BuildContext context) =>
    showModalBottomSheet<Substance>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => const _SubstancePicker(),
    );

class _SubstancePicker extends StatefulWidget {
  const _SubstancePicker();

  @override
  State<_SubstancePicker> createState() => _SubstancePickerState();
}

class _SubstancePickerState extends State<_SubstancePicker> {
  final _q = TextEditingController();
  List<Substance>? _all;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final all = await AppScope.of(context).medical.substances();
      if (mounted) setState(() => _all = all);
    });
  }

  @override
  void dispose() {
    _q.dispose();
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
    final canAdd =
        can(ctx, Permission.editMedical) ||
        can(ctx, Permission.manageInventory);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.8,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: TextField(
                controller: _q,
                autofocus: true,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  hintText: 'اسم المادة الفعالة، مثال: Paracetamol',
                  prefixIcon: Icon(Icons.search),
                ),
              ),
            ),
            if (_all == null)
              const Expanded(child: Center(child: CircularProgressIndicator()))
            else
              Expanded(
                child: ListView(
                  children: [
                    if (canAdd &&
                        q.isNotEmpty &&
                        MedicalRepo.findIn(all, q) == null)
                      ListTile(
                        leading: const Icon(Icons.add),
                        title: Text('إضافة «$q»'),
                        subtitle: const Text('مادة فعالة جديدة'),
                        onTap: () => _add(q),
                      ),
                    for (final s in hits)
                      ListTile(
                        title: Text(s.name),
                        subtitle: s.aliases == null ? null : Text(s.aliases!),
                        onTap: () => Navigator.pop(context, s),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// الشكل الدوائي والمواد الفعالة وتركيزها في بطاقة الصنف.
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
    final i = await askStrength(context, s.name, Ingredient(s.id));
    onIngredients([...ingredients, i ?? Ingredient(s.id)], {s.id: s.name});
  }

  Future<void> _edit(BuildContext context, Ingredient old) async {
    final i = await askStrength(context, names[old.substanceId] ?? '', old);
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

/// يسأل عن تركيز المادة. null = ألغى. الفارغ = تركيز غير معروف.
Future<Ingredient?> askStrength(
  BuildContext context,
  String name,
  Ingredient old,
) {
  final c = TextEditingController(
    text: old.amount == null
        ? ''
        : '${plainNumber(old.amount!)}${old.unit}'
              '${old.per == null ? '' : '/${plainNumber(old.per!)}ml'}',
  );
  String? error;
  return showDialog<Ingredient>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        title: Text('تركيز $name'),
        content: TextField(
          controller: c,
          autofocus: true,
          textDirection: TextDirection.ltr,
          textAlign: TextAlign.right,
          decoration: InputDecoration(
            labelText: 'التركيز كما على العلبة',
            hintText: '500mg',
            helperText: 'للحبوب: 500mg\nللشراب: 250mg/5ml',
            helperMaxLines: 2,
            errorText: error,
            errorMaxLines: 2,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(100, 44)),
            onPressed: () {
              if (c.text.trim().isEmpty) {
                Navigator.pop(ctx, Ingredient(old.substanceId));
                return;
              }
              final s = parseStrengths(c.text);
              if (s == null || s.length != 1) {
                setState(() => error = 'اكتبه هكذا: 500mg أو 250mg/5ml');
                return;
              }
              Navigator.pop(
                ctx,
                Ingredient(
                  old.substanceId,
                  amount: s.single.amount,
                  unit: s.single.unit,
                  per: s.single.per,
                ),
              );
            },
            child: const Text('موافق'),
          ),
        ],
      ),
    ),
  );
}
