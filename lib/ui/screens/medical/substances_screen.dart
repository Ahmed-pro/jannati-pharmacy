import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../core/medical.dart';
import '../../../core/plural.dart';
import '../../../data/db/database.dart';
import '../../../data/repo/medical_repo.dart';
import '../../widgets/common.dart';
import '../../widgets/live.dart';
import '../../widgets/search_scaffold.dart';

/// المواد الفعالة: تصحيح اسم مادة أو إضافة أسمائها الأخرى. تُضاف المادة نفسها
/// من بطاقة الدواء.
class SubstancesScreen extends StatelessWidget {
  const SubstancesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return SearchScaffold(
      title: 'المواد الفعالة',
      hint: 'ابحث باسم المادة',
      builder: (context, query) =>
          Live<({List<Substance> list, Map<String, int> used})>(
            watch: () =>
                liveQuery(s.db, [s.db.substances, s.db.medicines], () async {
                  final used = <String, int>{};
                  for (final m in await s.db.select(s.db.medicines).get()) {
                    for (final i in m.ingredientList) {
                      used[i.substanceId] = (used[i.substanceId] ?? 0) + 1;
                    }
                  }
                  return (list: await s.medical.substances(), used: used);
                }),
            builder: (context, d) {
              if (d == null) {
                return const Center(child: CircularProgressIndicator());
              }
              final key = nameKey(query);
              final list = [
                for (final x in d.list)
                  if (nameKey('${x.name} ${x.aliases ?? ''}').contains(key)) x,
              ];
              if (list.isEmpty) {
                return EmptyState(
                  icon: Icons.science_outlined,
                  text: query.isEmpty
                      ? 'لا مواد فعالة بعد'
                      : 'لا مادة بهذا الاسم',
                  hint: query.isEmpty
                      ? 'تُضاف من «تعديل الدواء» عند كتابة مادته الفعالة.'
                      : 'جرّب جزءًا من الاسم',
                );
              }
              return ShelfListView(
                bottom: 24,
                count: list.length,
                row: (i) {
                  final x = list[i];
                  final n = d.used[x.id] ?? 0;
                  return ListTile(
                    title: Text(bidi(x.name)),
                    subtitle: Text(
                      joinText([
                        n == 0
                            ? 'ليست في أي دواء'
                            : 'في ${afterWord(medicinesText(n))}',
                        ?x.aliases,
                      ]),
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => showSheet<void>(
                      context,
                      title: 'تعديل المادة الفعالة',
                      subtitle: n == 0
                          ? null
                          : 'يتغير الاسم في كل أدويتها وفواتيرها لا تتأثر.',
                      builder: (_) => _SubstanceForm(x),
                    ),
                  );
                },
              );
            },
          ),
    );
  }
}

class _SubstanceForm extends StatefulWidget {
  const _SubstanceForm(this.old);
  final Substance old;

  @override
  State<_SubstanceForm> createState() => _SubstanceFormState();
}

class _SubstanceFormState extends State<_SubstanceForm> {
  late final _name = TextEditingController(text: widget.old.name);
  late final _aliases = TextEditingController(text: widget.old.aliases);
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    _aliases.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    final ok = await runGuarded(
      context,
      () => AppScope.of(context).medical.saveSubstance(
        SessionScope.of(context),
        old: widget.old,
        name: _name.text,
        aliases: _aliases.text,
      ),
    );
    if (!mounted) return;
    if (!ok) return setState(() => _busy = false);
    showSuccess(context, 'حُفظ اسم المادة');
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      TextField(
        controller: _name,
        decoration: const InputDecoration(labelText: 'اسم المادة'),
      ),
      const SizedBox(height: 12),
      TextField(
        controller: _aliases,
        decoration: const InputDecoration(
          labelText: 'أسماؤها الأخرى (اختياري)',
          helperText: 'افصل بينها بفاصلة، مثل: Acetaminophen، باراسيتامول',
          helperMaxLines: 2,
        ),
      ),
      const SizedBox(height: 20),
      SaveButton(label: 'حفظ', busy: _busy, onPressed: _save),
    ],
  );
}
