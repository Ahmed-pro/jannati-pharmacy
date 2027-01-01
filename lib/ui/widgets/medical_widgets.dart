import 'package:material_ui/material_ui.dart';

import '../../app_services.dart';
import '../../core/dosing.dart';
import '../../core/medical.dart';
import '../../data/db/database.dart';
import '../../data/repo/medical_repo.dart';
import '../theme.dart';
import 'common.dart';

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

Tint tintOf(Tone tone) => switch (tone) {
  Tone.good => Tint.good,
  Tone.warn => Tint.warn,
  Tone.bad => Tint.bad,
  Tone.neutral => Tint.info,
};

/// وسم قيمة الملاءمة: مناسب، بحذر، غير مناسب.
Tag suitTag(TopicValue v) =>
    Tag(suitLabels[v.code] ?? v.label, tint: tintOf(v.tone));

/// مناسب أو بحذر أو غير مناسب بضغطة: كبسولة بثلاثة أجزاء، والمختار بلون
/// دلالته. الضغط على المختار يمسحه. [onChanged] null = للعرض فقط.
class SuitPicker extends StatelessWidget {
  const SuitPicker({super.key, required this.value, required this.onChanged});
  final String? value;
  final ValueChanged<String?>? onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    const tints = {'ok': Tint.good, 'caution': Tint.warn, 'avoid': Tint.bad};
    return Material(
      color: c.surface,
      clipBehavior: Clip.antiAlias,
      shape: StadiumBorder(side: BorderSide(color: c.outlineVariant)),
      child: Row(
        children: [
          for (final e in suitLabels.entries)
            Expanded(
              child: Semantics(
                button: true,
                selected: value == e.key,
                child: InkWell(
                  onTap: onChanged == null
                      ? null
                      : () => onChanged!(value == e.key ? null : e.key),
                  child: () {
                    final on = value == e.key;
                    final t = tintColors(context, tints[e.key]!);
                    return AnimatedContainer(
                      duration: MediaQuery.disableAnimationsOf(context)
                          ? Duration.zero
                          : const Duration(milliseconds: 140),
                      height: 44,
                      alignment: Alignment.center,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      decoration: BoxDecoration(
                        color: on ? t.solid : t.solid.withValues(alpha: 0),
                        border: e.key == 'caution' && value == null
                            ? Border.symmetric(
                                vertical: BorderSide(color: c.outlineVariant),
                              )
                            : null,
                      ),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          e.value,
                          style: context.texts.labelLarge?.copyWith(
                            fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                            color: on ? t.onSolid : c.onSurface,
                          ),
                        ),
                      ),
                    );
                  }(),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// جرعات دواء: كل جرعة في سطر، وما لا يختلف إلا بالوزن في جدول واحد.
/// [onTap] و[sharedName] برقم الجرعة في [rules].
List<Widget> doseTiles(
  List<DoseRule> rules, {
  Ingredient? ingredient,
  DrugForm? form,
  String? Function(int)? sharedName,
  ValueChanged<int>? onTap,
}) {
  final out = <Widget>[];
  for (var i = 0; i < rules.length;) {
    var end = i + 1;
    while (end < rules.length &&
        rules[end].sameTable(rules[i]) &&
        sharedName?.call(end) == sharedName?.call(i)) {
      end++;
    }
    final from = i;
    out.add(
      end - i == 1
          ? DoseTile(
              rules[i],
              ingredient: ingredient,
              form: form,
              sharedName: sharedName?.call(i),
              onTap: onTap == null ? null : () => onTap(from),
            )
          : _DoseTable(
              rules.sublist(i, end),
              ingredient: ingredient,
              form: form,
              sharedName: sharedName?.call(i),
              onTap: onTap == null ? null : (k) => onTap(from + k),
            ),
    );
    i = end;
  }
  return out;
}

class _DoseTable extends StatelessWidget {
  const _DoseTable(
    this.rules, {
    this.ingredient,
    this.form,
    this.sharedName,
    this.onTap,
  });
  final List<DoseRule> rules;
  final Ingredient? ingredient;
  final DrugForm? form;
  final String? sharedName;
  final ValueChanged<int>? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.texts;
    final r = rules.first;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  joinText([?r.ageBand, 'حسب الوزن', ?r.indication]),
                  style: t.bodyMedium?.copyWith(color: context.appColors.muted),
                ),
                Text(timesText(r.timesMin!, r.timesMax!), style: t.bodyLarge),
                for (final l in [
                  ...r.limits(form),
                  ?r.note,
                  if (sharedName != null) 'لكل أدوية ${bidi(sharedName!)}',
                ])
                  Text(l, style: t.bodySmall),
              ],
            ),
          ),
          for (final (i, x) in rules.indexed)
            InkWell(
              onTap: onTap == null ? null : () => onTap!(i),
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: onTap == null ? 7 : 12,
                ),
                child: Row(
                  children: [
                    Expanded(child: Text(x.weightBand!, style: t.bodyMedium)),
                    const SizedBox(width: 12),
                    Text(
                      x.once(ingredient: ingredient, form: form),
                      style: t.titleMedium,
                    ),
                    if (onTap != null)
                      const Padding(
                        padding: EdgeInsetsDirectional.only(start: 4),
                        child: Icon(Icons.chevron_right),
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// جرعة في قائمة: لمن هي، وكم تُعطى، وحدودها.
class DoseTile extends StatelessWidget {
  const DoseTile(
    this.rule, {
    super.key,
    this.ingredient,
    this.form,
    this.sharedName,
    this.onTap,
  });
  final DoseRule rule;

  /// مادة الدواء وتركيزها، لتُحوّل الجرعة إلى مل أو حبات.
  final Ingredient? ingredient;
  final DrugForm? form;

  /// اسم المادة إن كانت الجرعة لكل أدويتها.
  final String? sharedName;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.texts;
    final stop = rule.verdict != DoseVerdict.dose;
    return ListTile(
      title: Text(
        joinText([rule.band, ?rule.indication]),
        style: t.bodyMedium?.copyWith(color: context.appColors.muted),
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            rule.text(ingredient: ingredient, form: form),
            style: t.bodyLarge?.copyWith(
              color: stop
                  ? tintColors(
                      context,
                      rule.verdict == DoseVerdict.forbidden
                          ? Tint.bad
                          : Tint.warn,
                    ).solid
                  : null,
            ),
          ),
          for (final l in [
            ...rule.limits(form),
            ?rule.note,
            if (sharedName != null) 'لكل أدوية ${bidi(sharedName!)}',
          ])
            Text(l, style: t.bodySmall),
        ],
      ),
      trailing: onTap == null ? null : const Icon(Icons.chevron_right),
      onTap: onTap,
    );
  }
}

/// من راجع المعلومات قبل أن تظهر للموظفين. [hint] ما يحدث فور الحفظ.
class ApprovalShelf extends StatelessWidget {
  const ApprovalShelf({
    super.key,
    required this.on,
    required this.name,
    required this.onChanged,
    required this.hint,
    this.error,
  });
  final bool on;
  final TextEditingController name;
  final ValueChanged<bool> onChanged;
  final String hint;
  final String? error;

  @override
  Widget build(BuildContext context) => Shelf(
    title: 'الاعتماد',
    divided: false,
    children: [
      SwitchListTile(
        title: const Text('راجعها صيدلي'),
        subtitle: Text(on ? hint : 'تبقى للمراجعة ولا تظهر للموظفين'),
        value: on,
        onChanged: onChanged,
      ),
      if (on)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          child: TextField(
            controller: name,
            decoration: InputDecoration(
              labelText: 'اسم الصيدلي',
              errorText: error,
            ),
          ),
        ),
    ],
  );
}

/// مصدر المعلومة ومن اعتمدها. يظهر تحت كل معلومة.
class SourceLine extends StatelessWidget {
  const SourceLine(this.r, {super.key});
  final MedicalRecord r;

  static String textOf(MedicalRecord r) => [
    'المصدر: ${r.source}',
    if (r.sourceUrl != null) bidi(r.sourceUrl!),
    if (r.isApproved) 'اعتمدها: ${r.approvedName}',
  ].join('\n');

  @override
  Widget build(BuildContext context) =>
      SelectableText(textOf(r), style: context.texts.bodySmall);
}

class AlertTile extends StatelessWidget {
  const AlertTile(this.a, {super.key});
  final CartAlert a;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: Icon(
      a.blocks ? Icons.warning_amber_rounded : Icons.info_outline,
      color: tintColors(context, tintOf(a.tone)).solid,
    ),
    title: Text(a.title),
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
      final t = tintColors(context, tintOf(list.first.tone));
      return Material(
        color: t.soft,
        child: ListTile(
          dense: true,
          leading: Icon(Icons.warning_amber_rounded, color: t.onSoft),
          title: Text(
            list.first.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: context.texts.titleSmall?.copyWith(color: t.onSoft),
          ),
          subtitle: list.length == 1
              ? null
              : Text(
                  'وتنبيهات أخرى: ${list.length - 1}',
                  style: TextStyle(color: t.onSoft),
                ),
          trailing: Icon(Icons.expand_less, color: t.onSoft),
          onTap: () => showSheet<void>(
            context,
            title: 'تنبيهات السلة',
            builder: (_) =>
                Column(children: [for (final a in list) AlertTile(a)]),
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
