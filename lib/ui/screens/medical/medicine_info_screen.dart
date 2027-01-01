import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../core/medical.dart';
import '../../../core/permissions.dart';
import '../../../core/units.dart';
import '../../../data/db/database.dart';
import '../../../data/repo/medical_repo.dart';
import '../../../data/repo/medicine_sheet.dart';
import '../../../data/repo/medicines_repo.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/live.dart';
import '../../widgets/medical_widgets.dart';
import 'child_dose_screen.dart';
import 'medicine_sheet_screen.dart';

typedef _Data = ({
  MedicalIndex index,
  List<MedicineStock> all,

  /// معلومات كُتبت لهذا الدواء ولم يعتمدها الصيدلي بعد.
  bool waiting,
});

/// ما يحتاجه الموظف وقت البيع عن دواء: لمن يناسب، وجرعاته، وأعراضه الجانبية،
/// وبدائله. تظهر المعلومات المعتمدة فقط.
class MedicineInfoScreen extends StatelessWidget {
  const MedicineInfoScreen({super.key, required this.medicineId});
  final String medicineId;

  Future<_Data> _load(AppServices s) async {
    final all = await s.medicines.watchStock(includeArchived: true).first;
    return (
      index: await s.medical.index(),
      all: all,
      waiting: await s.medical.hasDrafts(medicineId),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return Live<_Data>(
      watch: () => liveQuery(s.db, [
        s.db.medicines,
        s.db.substances,
        s.db.medicalInfo,
        s.db.stockMovements,
        s.db.batches,
      ], () => _load(s)),
      builder: (context, d) {
        if (d == null) {
          return const Scaffold(
            appBar: BoxBar(title: ''),
            body: Center(child: CircularProgressIndicator()),
          );
        }
        final me = d.all.where((x) => x.medicine.id == medicineId).firstOrNull;
        return me == null
            ? const Scaffold(
                appBar: BoxBar(title: 'المعلومات الطبية'),
                body: EmptyState(
                  icon: Icons.medication_outlined,
                  text: 'هذا الدواء حُذف',
                ),
              )
            : _page(context, me.medicine, d);
      },
    );
  }

  Widget _page(BuildContext context, Medicine m, _Data d) {
    final ctx = SessionScope.of(context);
    final writer =
        can(ctx, Permission.editMedical) || can(ctx, Permission.approveMedical);
    final index = d.index;
    final made = index.composition(m);
    final ingredients = m.ingredientList;
    final byId = {for (final s in d.all) s.medicine.id: s};
    final meds = [for (final s in d.all) s.medicine];
    final alternatives = index.alternatives(m, meds);
    final similar = index.similarNames(m, meds);
    final interactions = index.interactionsOf(m);
    final doses = index.doses(m).lines;
    final answers = {for (final t in Topic.values) t: index.topic(m, t)};
    final effects = {
      for (final r in answers[Topic.sideEffects]!.records)
        ...splitSideEffects(r.detail),
    };
    final suits = Patient.values.any(
      (p) => p.topics.any((t) => answers[t]!.known),
    );
    final any = suits || doses.isNotEmpty || effects.isNotEmpty;
    final sources = {
      for (final a in answers.values) ...a.records,
      for (final l in doses) l.record,
    };
    void edit() => Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MedicineSheetScreen(medicineId: m.id),
      ),
    );
    return Scaffold(
      appBar: BoxBar(
        title: m.tradeName,
        entity: true,
        actions: [
          if (writer && (any || d.waiting))
            TextButton(onPressed: edit, child: const Text('تعديل')),
        ],
      ),
      body: ListView(
        padding: pagePadding(context, top: 14),
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              joinText([
                if (made != null) bidi(made) else 'المادة الفعالة غير مكتوبة',
                ?m.drugForm?.label,
              ]),
              style: context.texts.bodyLarge,
            ),
          ),
          if (writer && d.waiting)
            Shelf(
              children: [
                AttentionRow(
                  icon: Icons.fact_check_outlined,
                  tint: Tint.warn,
                  text: 'معلومات تنتظر اعتماد الصيدلي',
                  hint: 'لا تظهر للموظفين قبل اعتمادها',
                  onTap: edit,
                ),
              ],
            ),
          if (!any)
            Shelf(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
              divided: false,
              children: [
                Text(
                  'لا معلومات معتمدة عن هذا الدواء بعد.',
                  style: context.texts.bodyLarge,
                ),
                const SizedBox(height: 2),
                Text(
                  'هذا لا يعني أنه آمن للحامل أو الطفل. اسأل الصيدلي.',
                  style: context.texts.bodyMedium?.copyWith(
                    color: context.appColors.muted,
                  ),
                ),
                if (writer && !d.waiting) ...[
                  const SizedBox(height: 14),
                  FilledButton(
                    onPressed: edit,
                    child: const Text('إضافة المعلومات'),
                  ),
                ],
              ],
            )
          else ...[
            Shelf(
              title: 'لمن يناسب',
              children: [
                for (final p in Patient.values) _Suits(p, answers, index),
              ],
            ),
            Shelf(
              title: 'الجرعات',
              children: [
                ...doseTiles(
                  [for (final l in doses) l.rule],
                  ingredient: ingredients.length == 1
                      ? ingredients.single
                      : null,
                  form: m.drugForm,
                ),
                if (doses.isEmpty)
                  const ListTile(title: Text('لا جرعات معتمدة بعد'))
                else
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => ChildDoseScreen(medicineId: m.id),
                        ),
                      ),
                      child: const Text('حساب جرعة طفل'),
                    ),
                  ),
              ],
            ),
            if (effects.isNotEmpty)
              Shelf(
                title: 'الأعراض الجانبية',
                divided: false,
                padding: const EdgeInsets.all(14),
                children: [
                  Wrap(
                    spacing: 7,
                    runSpacing: 7,
                    children: [for (final e in effects) Tag(e)],
                  ),
                ],
              ),
          ],
          if (interactions.isNotEmpty)
            Shelf(
              title: 'لا يُعطى معه بلا سؤال الصيدلي',
              children: [
                for (final (name, r) in interactions)
                  ListTile(
                    title: Text(bidi(name)),
                    subtitle: r.detail == null ? null : Text(r.detail!),
                    trailing: () {
                      final s = Severity.of(r.value) ?? Severity.major;
                      return Tag(s.label, tint: tintOf(s.tone));
                    }(),
                  ),
              ],
            ),
          Shelf(
            title: 'أدوية بنفس المادة',
            children: [
              if (alternatives.isEmpty)
                ListTile(
                  title: Text(
                    made == null
                        ? 'تظهر بعد كتابة المادة الفعالة في بيانات الدواء'
                        : 'لا دواء آخر عندك بنفس المادة',
                  ),
                ),
              for (final (o, level) in alternatives)
                _Other(byId[o.id]!, level.label),
            ],
          ),
          if (similar.isNotEmpty)
            Shelf(
              title: 'اسمه قريب ومادته مختلفة',
              children: [
                for (final o in similar)
                  _Other(
                    byId[o.id]!,
                    index.composition(o) ?? 'المادة الفعالة غير مكتوبة',
                  ),
              ],
            ),
          if (sources.isNotEmpty) ...[
            const SizedBox(height: 18),
            for (final s in {for (final r in sources) SourceLine.textOf(r)})
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                child: SelectableText(s, style: context.texts.bodySmall),
              ),
          ],
        ],
      ),
    );
  }
}

/// سطر لمن يناسب الدواء. الحامل سطر واحد إن تساوت الأشهر كلها.
class _Suits extends StatelessWidget {
  const _Suits(this.patient, this.answers, this.index);
  final Patient patient;
  final Map<Topic, TopicAnswer> answers;
  final MedicalIndex index;

  List<String> _notes(TopicAnswer a) => [
    for (final r in a.records)
      if (r.kind == 'dose')
        r.doseRule.verdict.label
      else if (r.detail != null)
        a.records.length > 1
            ? '${bidi(index.substanceName(r.subjectId))}: ${r.detail}'
            : r.detail!,
    if (a.missing.isNotEmpty && a.records.isNotEmpty)
      'لا معلومة عن ${a.missing.join('، ')}',
  ];

  static Widget _tag(TopicAnswer a) => a.value != null
      ? suitTag(a.value!)
      : a.byDose
      ? const Tag('انظر الجرعات', tint: Tint.info)
      : const Tag('غير معروف');

  @override
  Widget build(BuildContext context) {
    final t = context.texts;
    final all = [for (final x in patient.topics) answers[x]!];
    final first = all.first;
    final same = all.every(
      (a) =>
          a.value?.code == first.value?.code &&
          _notes(a).join() == _notes(first).join(),
    );
    Widget row(String label, String? hint, TopicAnswer a) {
      final notes = _notes(a);
      return ListTile(
        title: Text.rich(
          TextSpan(
            text: label,
            children: [
              if (hint != null) TextSpan(text: '  $hint', style: t.bodySmall),
            ],
          ),
        ),
        subtitle: notes.isEmpty ? null : Text(notes.join('\n')),
        trailing: _tag(a),
      );
    }

    if (same) return row(patient.label, patient.hint, first);
    return Column(
      children: [
        for (final (i, a) in all.indexed)
          row(
            patient.label,
            const ['الأشهر 1 إلى 3', 'الأشهر 4 إلى 6', 'الأشهر 7 إلى 9'][i],
            a,
          ),
      ],
    );
  }
}

class _Other extends StatelessWidget {
  const _Other(this.s, this.note);
  final MedicineStock s;
  final String note;

  @override
  Widget build(BuildContext context) {
    final unit = s.medicine.saleUnits.last;
    return ListTile(
      title: Text(bidi(s.medicine.tradeName)),
      subtitle: Text(bidi(note)),
      trailing: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.end,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(unit.price.format(), style: context.texts.titleMedium),
          Text(
            s.isOutOfStock
                ? 'نفد'
                : 'عندك ${describeQty(s.sellableQty, s.medicine.saleUnits)}',
            style: context.texts.bodySmall?.copyWith(
              color: s.isOutOfStock ? context.colors.error : null,
            ),
          ),
        ],
      ),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => MedicineInfoScreen(medicineId: s.medicine.id),
        ),
      ),
    );
  }
}
