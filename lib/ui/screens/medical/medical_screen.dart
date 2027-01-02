import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import '../../../app_services.dart';
import '../../../core/medical.dart';
import '../../../core/permissions.dart';
import '../../../core/plural.dart';
import '../../../data/import/medical_import.dart';
import '../../../data/import/xlsx.dart';
import '../../../data/repo/medicine_sheet.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/demo_stop.dart';
import '../../widgets/live.dart';
import '../../widgets/search_scaffold.dart';
import 'interactions_screen.dart';
import 'medicine_sheet_screen.dart';
import 'substances_screen.dart';

enum _More {
  interactions('التداخلات بين الأدوية'),
  substances('المواد الفعالة'),
  export('تنزيل ملف Excel'),
  import('رفع ملف Excel');

  const _More(this.label);
  final String label;
}

/// المعلومات الطبية دواءً دواءً: ما ينتظر المراجعة، وما بلا معلومات. الضغط على
/// دواء يفتح صفحته.
class MedicalScreen extends StatefulWidget {
  const MedicalScreen({super.key});

  @override
  State<MedicalScreen> createState() => _MedicalScreenState();
}

class _MedicalScreenState extends State<MedicalScreen> {
  SheetStatus? _status;
  bool _busy = false;

  Future<void> _push(Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  /// يفتح أول دواء ينتظر المراجعة، وكل حفظ يفتح الذي بعده.
  void _review(List<MedicineSheet> waiting, [int from = 0]) => _push(
    MedicineSheetScreen(
      medicineId: waiting[from].medicine.id,
      queue: [for (final s in waiting.skip(from + 1)) s.medicine.id],
    ),
  );

  Future<void> _more(_More v) async {
    switch (v) {
      case _More.interactions:
        await _push(const InteractionsScreen());
      case _More.substances:
        await _push(const SubstancesScreen());
      case _More.export || _More.import:
        if (stoppedInDemo(context, v.label)) return;
        await (v == _More.export ? _export() : _import());
    }
  }

  Future<void> _export() async {
    setState(() => _busy = true);
    await runGuarded(context, () async {
      final bytes = await MedicalImporter(AppScope.of(context).db).export();
      final f = File(
        p.join(Directory.systemTemp.path, 'المعلومات-الطبية.xlsx'),
      );
      await f.writeAsBytes(bytes, flush: true);
      await SharePlus.instance.share(
        ShareParams(files: [XFile(f.path)], subject: 'المعلومات الطبية'),
      );
    });
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _import() async {
    final picked = await FilePicker.pickFile();
    if (picked == null || !mounted) return;
    final ctx = SessionScope.of(context);
    final importer = MedicalImporter(AppScope.of(context).db);
    setState(() => _busy = true);
    MedicalImportPlan? plan;
    await runGuarded(context, () async {
      final List<List<String>> sheet;
      try {
        sheet = readXlsx(await picked.readAsBytes());
      } on XlsxException catch (e) {
        throw e.message;
      }
      if (!MedicalImporter.matches(sheet)) {
        throw 'هذا ليس ملف المعلومات الطبية. نزّل الملف من هنا واكتب فيه';
      }
      plan = await importer.plan(sheet);
    });
    if (!mounted) return;
    setState(() => _busy = false);
    if (plan == null || !await _preview(plan!) || !mounted) return;
    setState(() => _busy = true);
    var n = 0;
    final ok = await runGuarded(
      context,
      () async => n = await importer.apply(ctx, plan!),
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (ok) _status = SheetStatus.review;
    });
    if (ok) showSuccess(context, 'دخلت ${_facts(n)}، وتنتظر المراجعة');
  }

  static String _facts(int n) =>
      arabicCount(n, 'معلومة واحدة', 'معلومتان', 'معلومات', 'معلومة', 'معلومة');

  Future<bool> _preview(MedicalImportPlan plan) async {
    final bad = plan.errors.isNotEmpty;
    final ok = await showSheet<bool>(
      context,
      title: bad
          ? 'صحّح الملف وارفعه من جديد'
          : plan.ok
          ? 'قبل الحفظ'
          : 'لا جديد في الملف',
      builder: (sheet) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (bad) ...[
            for (final e in plan.errors.take(30))
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(e),
              ),
            if (plan.errors.length > 30)
              Text('وأخطاء أخرى: ${plan.errors.length - 30}'),
          ] else ...[
            InfoRow('معلومات جديدة', '${plan.added}'),
            InfoRow('معلومات تتغير', '${plan.changed}'),
            if (plan.unapproved > 0)
              InfoRow('منها معتمدة وترجع للمراجعة', '${plan.unapproved}'),
            InfoRow('بلا تغيير', '${plan.unchanged}'),
            if (plan.skipped > 0)
              InfoRow(
                'لا يعرضها البرنامج، وتُترك',
                '${plan.skipped}',
                hint: 'مثل الكبد والكلى والطعام',
              ),
            if (plan.newSubstances.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  'مواد فعالة جديدة، تأكد من كتابتها: '
                  '${plan.newSubstances.map(bidi).join('، ')}',
                ),
              ),
          ],
          const SizedBox(height: 20),
          if (plan.ok)
            FilledButton(
              onPressed: () => Navigator.pop(sheet, true),
              child: const Text('حفظ للمراجعة'),
            )
          else
            FilledButton(
              onPressed: () => Navigator.pop(sheet, false),
              child: const Text('حسنًا'),
            ),
        ],
      ),
    );
    return ok == true;
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final edit = can(SessionScope.of(context), Permission.editMedical);
    return Live<List<MedicineSheet>>(
      watch: s.medical.watchSheets,
      builder: (context, all) {
        final ready = all
            ?.where((x) => x.status == SheetStatus.approved)
            .length;
        return SearchScaffold(
          title: 'المعلومات الطبية',
          strength: Strength(
            ready == null ? '—' : '$ready',
            label: all == null ? '' : 'معتمدة من ${medicinesText(all.length)}',
          ),
          actions: [
            PopupMenuButton<_More>(
              tooltip: 'المزيد',
              enabled: !_busy,
              onSelected: _more,
              itemBuilder: (_) => [
                for (final m in _More.values)
                  if (edit || m == _More.interactions)
                    PopupMenuItem(value: m, child: Text(m.label)),
              ],
            ),
          ],
          hint: 'ابحث باسم الدواء أو مادته',
          builder: (context, query) => all == null
              ? const Center(child: CircularProgressIndicator())
              : Column(
                  children: [
                    if (_busy) const LinearProgressIndicator(),
                    Expanded(child: _list(all, query)),
                  ],
                ),
        );
      },
    );
  }

  Widget _list(List<MedicineSheet> all, String query) {
    final key = nameKey(query);
    final waiting = [
      for (final x in all)
        if (x.status == SheetStatus.review) x,
    ];
    final list = [
      for (final x in all)
        if (_status == null || x.status == _status)
          if (key.isEmpty ||
              nameKey(
                '${x.medicine.tradeName} '
                '${x.index.composition(x.medicine) ?? ''}',
              ).contains(key))
            x,
    ];
    return ShelfListView(
      bottom: 24,
      top: [
        if (query.isEmpty || _status != null) _filters(all),
        if (waiting.isNotEmpty && query.isEmpty && _status == null)
          Shelf(
            children: [
              AttentionRow(
                icon: Icons.fact_check_outlined,
                tint: Tint.warn,
                text:
                    'معلومات ${afterWord(medicinesText(waiting.length))} '
                    'تنتظر المراجعة',
                hint: 'لا تظهر للموظفين قبل اعتمادها. اضغط لتبدأ',
                onTap: () => _review(waiting),
              ),
            ],
          ),
        if (list.isEmpty)
          _empty(query)
        else if (query.isNotEmpty || _status != null)
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(4, 12, 0, 8),
            child: Text(
              medicinesText(list.length),
              style: context.texts.bodyMedium,
            ),
          )
        else
          const SizedBox(height: 14),
      ],
      count: list.length,
      row: (i) => _SheetRow(
        list[i],
        onTap: () => _status == SheetStatus.review
            ? _review(list, i)
            : _push(MedicineSheetScreen(medicineId: list[i].medicine.id)),
      ),
    );
  }

  Widget _filters(List<MedicineSheet> all) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    clipBehavior: Clip.none,
    child: Row(
      spacing: 8,
      children: [
        for (final v in SheetStatus.values)
          ChoiceChip(
            label: Text(
              '${v.label} (${all.where((x) => x.status == v).length})',
            ),
            selected: _status == v,
            showCheckmark: false,
            onSelected: (on) => setState(() => _status = on ? v : null),
          ),
      ],
    ),
  );

  Widget _empty(String query) => query.isNotEmpty
      ? EmptyState(
          icon: Icons.search_off,
          text: _status == null
              ? 'لا دواء بهذا الاسم'
              : 'لا دواء بهذا الاسم ضمن اختيارك',
          hint: 'جرّب جزءًا من الاسم',
        )
      : switch (_status) {
          SheetStatus.review => const EmptyState(
            icon: Icons.verified_outlined,
            text: 'لا شيء ينتظر المراجعة',
          ),
          SheetStatus.empty => const EmptyState(
            icon: Icons.verified_outlined,
            text: 'كل الأدوية فيها معلومات',
          ),
          SheetStatus.approved => const EmptyState(
            icon: Icons.fact_check_outlined,
            text: 'لم تُعتمد معلومات أي دواء بعد',
            hint: 'افتح دواءً من القائمة، واختر معلوماته، ثم «حفظ واعتماد».',
          ),
          null => const EmptyState(
            icon: Icons.medication_outlined,
            text: 'لا أدوية بعد',
            hint: 'أضف أدويتك أولًا من صفحة الأدوية.',
          ),
        };
}

class _SheetRow extends StatelessWidget {
  const _SheetRow(this.s, {required this.onTap});
  final MedicineSheet s;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final made = s.index.composition(s.medicine);
    final missing = s.missing;
    return ListTile(
      title: Text(bidi(s.medicine.tradeName)),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(made == null ? 'المادة الفعالة غير مكتوبة' : bidi(made)),
          if (s.status != SheetStatus.empty && missing.isNotEmpty)
            Text('ينقصها: ${missing.map((p) => p.label).join('، ')}'),
        ],
      ),
      trailing: switch (s.status) {
        SheetStatus.review => Tag(s.status.label, tint: Tint.warn),
        SheetStatus.approved => Tag(s.status.label, tint: Tint.good),
        SheetStatus.empty => const Icon(Icons.chevron_right),
      },
      onTap: onTap,
    );
  }
}
