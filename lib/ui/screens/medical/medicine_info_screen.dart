import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../core/categories.dart';
import '../../../core/medical.dart';
import '../../../core/money.dart';
import '../../../core/permissions.dart';
import '../../../core/units.dart';
import '../../../data/db/database.dart';
import '../../../data/repo/medical_repo.dart';
import '../../../data/repo/medicines_repo.dart';
import '../../widgets/common.dart';
import '../../widgets/medical_widgets.dart';
import '../inventory/medicine_form_screen.dart';
import 'child_dose_screen.dart';
import 'subject_screen.dart';

/// ما يحتاجه الموظف وقت البيع عن دواء: خصائصه، وتداخلاته، وبدائله. تظهر
/// المعلومات المعتمدة فقط، وكل ما ليس له معلومة يُكتب «غير معروف».
class MedicineInfoScreen extends StatefulWidget {
  const MedicineInfoScreen({super.key, required this.medicineId});
  final String medicineId;

  @override
  State<MedicineInfoScreen> createState() => _MedicineInfoScreenState();
}

class _MedicineInfoScreenState extends State<MedicineInfoScreen> {
  Stream<List<MedicineStock>>? _stock;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _stock ??= AppScope.of(context).medicines.watchStock(includeArchived: true);
  }

  @override
  Widget build(BuildContext context) => MedicalIndexBuilder(
    builder: (context, index) => StreamBuilder<List<MedicineStock>>(
      stream: _stock,
      builder: (context, snap) {
        final all = snap.data;
        final me = all
            ?.where((s) => s.medicine.id == widget.medicineId)
            .firstOrNull;
        if (index == null || all == null) {
          return Scaffold(
            appBar: AppBar(),
            body: const Center(child: CircularProgressIndicator()),
          );
        }
        if (me == null) {
          return Scaffold(
            appBar: AppBar(),
            body: const EmptyState(
              icon: Icons.medication_outlined,
              text: 'الصنف غير موجود',
            ),
          );
        }
        return _page(context, me.medicine, index, all);
      },
    ),
  );

  Widget _page(
    BuildContext context,
    Medicine m,
    MedicalIndex index,
    List<MedicineStock> all,
  ) {
    final t = Theme.of(context);
    final ctx = SessionScope.of(context);
    final made = index.composition(m);
    final byId = {for (final s in all) s.medicine.id: s};
    final meds = [for (final s in all) s.medicine];
    final alternatives = index.alternatives(m, meds);
    final similar = index.similarNames(m, meds);
    final interactions = index.interactionsOf(m);
    return Scaffold(
      appBar: AppBar(
        title: Text(m.tradeName),
        actions: [
          if (can(ctx, Permission.editMedical) ||
              can(ctx, Permission.approveMedical))
            IconButton(
              tooltip: 'كتابة معلومات هذا الدواء',
              icon: const Icon(Icons.edit_note),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => MedicalSubjectScreen(
                    subject: MedicalSubject.medicine(m.id),
                    title: m.tradeName,
                  ),
                ),
              ),
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    made ?? 'المادة الفعالة غير مكتوبة',
                    style: t.textTheme.titleMedium,
                  ),
                  Text(
                    [
                      m.drugForm?.label ?? 'الشكل غير مكتوب',
                      ?categoryLabel(m.category),
                    ].join(' • '),
                  ),
                  if (made == null) ...[
                    const SizedBox(height: 8),
                    const Text(
                      'اكتب المادة الفعالة في بطاقة الدواء حتى تظهر معلوماته '
                      'وبدائله وتداخلاته.',
                    ),
                    if (can(ctx, Permission.manageInventory))
                      TextButton.icon(
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => MedicineFormScreen(existing: m),
                          ),
                        ),
                        icon: const Icon(Icons.edit_outlined),
                        label: const Text('تعديل بطاقة الدواء'),
                      ),
                  ],
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => ChildDoseScreen(medicineId: m.id),
                      ),
                    ),
                    icon: const Icon(Icons.child_care),
                    label: const Text('حساب جرعة طفل'),
                  ),
                ],
              ),
            ),
          ),
          for (final g in TopicGroup.values)
            _group(t, g.label, [
              for (final topic in Topic.values)
                if (topic.group == g) _topic(context, m, index, topic),
            ]),
          _group(t, 'التداخل مع مواد أخرى', [
            if (interactions.isEmpty)
              const ListTile(
                title: Text('غير معروف'),
                subtitle: Text('لا يوجد تداخل مكتوب ومعتمد لهذا الدواء'),
              ),
            for (final (name, r) in interactions)
              ListTile(
                title: Text(name),
                subtitle: _RecordText(r),
                trailing: () {
                  final s = Severity.of(r.value) ?? Severity.major;
                  return ToneTag(s.label, toneColor(context, s.tone));
                }(),
              ),
          ]),
          _group(t, 'بدائل فيها نفس المادة', [
            if (alternatives.isEmpty)
              ListTile(
                title: Text(
                  made == null
                      ? 'غير معروف قبل كتابة المادة الفعالة'
                      : 'لا يوجد عندك دواء آخر بنفس المادة',
                ),
              ),
            for (final (o, level) in alternatives)
              _other(context, byId[o.id]!, level.label),
          ]),
          if (similar.isNotEmpty)
            _group(t, 'أسماء قريبة، انتبه وقت الصرف', [
              for (final o in similar)
                _other(
                  context,
                  byId[o.id]!,
                  index.composition(o) ?? 'المادة الفعالة غير مكتوبة',
                ),
            ]),
          const SizedBox(height: 12),
          Text(
            '«غير معروف» يعني أن المعلومة لم تُكتب أو لم يعتمدها الصيدلي بعد، '
            'ولا يعني أن الدواء آمن.',
            style: t.textTheme.bodySmall,
          ),
        ],
      ),
    );
  }

  Widget _group(ThemeData t, String title, List<Widget> rows) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const SizedBox(height: 16),
      Text(title, style: t.textTheme.titleMedium),
      const SizedBox(height: 4),
      Card(child: Column(children: rows)),
    ],
  );

  Widget _topic(
    BuildContext context,
    Medicine m,
    MedicalIndex index,
    Topic topic,
  ) {
    final a = index.topic(m, topic);
    final v = a.value;
    return ListTile(
      dense: true,
      title: Text(topic.label, style: const TextStyle(fontSize: 15)),
      subtitle: a.records.isEmpty
          ? null
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final r in a.records)
                  _RecordText(
                    r,
                    // دواء بأكثر من مادة: أي مادة تخصها المعلومة وما قيمتها.
                    prefix: m.ingredientList.length > 1 && r.isSubstance
                        ? [
                            index.substanceName(r.subjectId),
                            ?topic.value(r.value)?.label,
                          ].join(': ')
                        : null,
                  ),
                if (a.missing.isNotEmpty)
                  Text('لا توجد معلومة عن: ${a.missing.join('، ')}'),
              ],
            ),
      trailing: v != null
          ? ToneTag(v.label, toneColor(context, v.tone))
          : topic.isText && a.known
          ? null
          : ToneTag('غير معروف', Theme.of(context).colorScheme.outline),
    );
  }

  Widget _other(BuildContext context, MedicineStock s, String note) => ListTile(
    title: Text(s.medicine.tradeName),
    subtitle: Text(
      '$note\n${s.isOutOfStock ? 'غير متوفر' : 'المتوفر: ${describeQty(s.sellableQty, s.medicine.saleUnits)}'}',
    ),
    trailing: Text(
      Money(s.medicine.salePrice).format(),
      style: Theme.of(context).textTheme.titleMedium,
    ),
    onTap: () => Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MedicineInfoScreen(medicineId: s.medicine.id),
      ),
    ),
  );
}

class _RecordText extends StatelessWidget {
  const _RecordText(this.r, {this.prefix});
  final MedicalRecord r;
  final String? prefix;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 4),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (prefix != null)
          Text(prefix!, style: const TextStyle(fontWeight: FontWeight.w600)),
        if (r.detail != null) Text(r.detail!),
        SourceLine(r),
      ],
    ),
  );
}
