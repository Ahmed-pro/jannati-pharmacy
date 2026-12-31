import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import '../../../app_services.dart';
import '../../../core/medical.dart';
import '../../../core/permissions.dart';
import '../../../data/db/database.dart';
import '../../../data/import/medical_import.dart';
import '../../../data/import/xlsx.dart';
import '../../../data/repo/medical_repo.dart';
import '../../widgets/common.dart';
import '../../widgets/live.dart';
import '../../widgets/medical_widgets.dart';
import 'record_card.dart';
import 'record_editors.dart';
import 'subject_screen.dart';

enum _Tab { substances, pending, interactions }

typedef _Data = ({
  List<Substance> substances,
  List<MedicalRecord> records,
  Map<String, String> names,
});

/// كتابة المعلومات الطبية ومراجعتها: المواد، وما ينتظر الاعتماد، والتداخلات.
class MedicalScreen extends StatefulWidget {
  const MedicalScreen({super.key});

  @override
  State<MedicalScreen> createState() => _MedicalScreenState();
}

class _MedicalScreenState extends State<MedicalScreen> {
  final _q = TextEditingController();
  _Tab _tab = _Tab.substances;
  Stream<_Data>? _data;
  bool _busy = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final s = AppScope.of(context);
    _data ??= liveQuery(
      s.db,
      [s.db.substances, s.db.medicalInfo, s.db.medicines],
      () async => (
        substances: await s.medical.substances(),
        records: await s.medical.all(),
        names: await s.medical.names(),
      ),
    );
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Future<void> _addSubstance() async {
    final s = await pickSubstance(context);
    if (s != null && mounted) _openSubstance(s);
  }

  void _openSubstance(Substance s) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => MedicalSubjectScreen(
        subject: MedicalSubject.substance(s.id),
        title: s.name,
      ),
    ),
  );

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
      if (ok) _tab = _Tab.pending;
    });
    if (ok) showSuccess(context, 'دخلت $n معلومة، وتنتظر اعتماد الصيدلي');
  }

  Future<bool> _preview(MedicalImportPlan plan) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(plan.errors.isEmpty ? 'قبل الحفظ' : 'صحّح الملف وارفعه'),
        content: SizedBox(
          width: double.maxFinite,
          child: ListView(
            shrinkWrap: true,
            children: [
              if (plan.errors.isNotEmpty) ...[
                for (final e in plan.errors.take(30)) Text('• $e'),
                if (plan.errors.length > 30)
                  Text('… و${plan.errors.length - 30} أخطاء أخرى'),
              ] else ...[
                InfoRow('معلومات جديدة', '${plan.added}'),
                InfoRow('معلومات تتغير', '${plan.changed}'),
                if (plan.unapproved > 0)
                  InfoRow('منها معتمدة وترجع مسودة', '${plan.unapproved}'),
                InfoRow('بلا تغيير', '${plan.unchanged}'),
                if (plan.newSubstances.isNotEmpty)
                  Text(
                    'مواد جديدة، تأكد من كتابتها:\n'
                    '${plan.newSubstances.join('، ')}',
                  ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d, false),
            child: Text(plan.ok ? 'إلغاء' : 'حسنًا'),
          ),
          if (plan.ok)
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(100, 44)),
              onPressed: () => Navigator.pop(d, true),
              child: const Text('حفظ كمسودات'),
            ),
        ],
      ),
    );
    return ok == true;
  }

  @override
  Widget build(BuildContext context) {
    final edit = can(SessionScope.of(context), Permission.editMedical);
    return Scaffold(
      floatingActionButton: !edit
          ? null
          : FloatingActionButton.extended(
              onPressed: _tab == _Tab.interactions
                  ? () => openInteractionEditor(context)
                  : _addSubstance,
              icon: const Icon(Icons.add),
              label: Text(
                _tab == _Tab.interactions ? 'تداخل جديد' : 'مادة فعالة',
              ),
            ),
      body: StreamBuilder<_Data>(
        stream: _data,
        builder: (context, snap) {
          final d = snap.data;
          if (d == null) {
            return const Center(child: CircularProgressIndicator());
          }
          final pending = [
            for (final r in d.records)
              if (!r.isApproved) r,
          ];
          return Column(
            children: [
              if (_busy) const LinearProgressIndicator(),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _q,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(
                          hintText: 'ابحث باسم المادة أو الدواء',
                          prefixIcon: Icon(Icons.search),
                        ),
                      ),
                    ),
                    if (edit)
                      PopupMenuButton<bool>(
                        tooltip: 'ملف Excel',
                        icon: const Icon(Icons.table_view_outlined),
                        enabled: !_busy,
                        onSelected: (v) => v ? _export() : _import(),
                        itemBuilder: (_) => const [
                          PopupMenuItem(
                            value: true,
                            child: Text('تنزيل ملف المعلومات (Excel)'),
                          ),
                          PopupMenuItem(
                            value: false,
                            child: Text('رفع ملف المعلومات'),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: SegmentedButton<_Tab>(
                  showSelectedIcon: false,
                  segments: [
                    const ButtonSegment(
                      value: _Tab.substances,
                      label: Text('المواد'),
                    ),
                    ButtonSegment(
                      value: _Tab.pending,
                      label: Text('للاعتماد (${pending.length})'),
                    ),
                    const ButtonSegment(
                      value: _Tab.interactions,
                      label: Text('التداخلات'),
                    ),
                  ],
                  selected: {_tab},
                  onSelectionChanged: (s) => setState(() => _tab = s.first),
                ),
              ),
              Expanded(
                child: switch (_tab) {
                  _Tab.substances => _substances(d),
                  _Tab.pending => _cards(
                    pending,
                    d.names,
                    'لا شيء ينتظر الاعتماد',
                    approve: true,
                  ),
                  _Tab.interactions => _cards(
                    [
                      for (final r in d.records)
                        if (r.kind == 'interaction') r,
                    ],
                    d.names,
                    'لا توجد تداخلات مكتوبة بعد',
                  ),
                },
              ),
            ],
          );
        },
      ),
    );
  }

  bool _hit(String text) => nameKey(text).contains(nameKey(_q.text));

  Widget _substances(_Data d) {
    final list = [
      for (final s in d.substances)
        if (_hit('${s.name} ${s.aliases ?? ''}')) s,
    ];
    if (list.isEmpty) {
      return const EmptyState(
        icon: Icons.science_outlined,
        text:
            'لا توجد مواد فعالة بعد\nأضفها من هنا، أو من بطاقة الدواء، أو من '
            'ملف تصنيف الأدوية',
      );
    }
    final total = Topic.values.where((t) => !t.product).length;
    return ListView.separated(
      padding: const EdgeInsets.only(bottom: 88),
      itemCount: list.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (_, i) {
        final s = list[i];
        final mine = [
          for (final r in d.records)
            if (r.subjectId == s.id || r.otherId == s.id) r,
        ];
        final done = {
          for (final r in mine)
            if (r.kind == 'fact' && r.isApproved) r.topic,
        }.length;
        final waiting = mine.where((r) => !r.isApproved).length;
        return ListTile(
          title: Text(
            s.name,
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          subtitle: Text(
            [
              ?s.aliases,
              'معتمد $done من $total خاصية',
              if (mine.any((r) => r.kind == 'dose' && r.isApproved))
                'فيها جرعة أطفال',
            ].join(' • '),
          ),
          trailing: waiting == 0
              ? const Icon(Icons.chevron_right)
              : ToneTag('مسودة $waiting', toneColor(context, Tone.warn)),
          onTap: () => _openSubstance(s),
        );
      },
    );
  }

  Widget _cards(
    List<MedicalRecord> records,
    Map<String, String> names,
    String empty, {
    bool approve = false,
  }) {
    final list = [
      for (final r in records)
        if (_hit('${names[r.subjectId]} ${names[r.otherId] ?? ''}')) r,
    ];
    if (list.isEmpty) {
      return EmptyState(icon: Icons.fact_check_outlined, text: empty);
    }
    // دفعات صغيرة: لا يعتمد أحد مئة معلومة بضغطة واحدة دون قراءتها.
    final batch = list.take(20).toList();
    final canApprove =
        approve && can(SessionScope.of(context), Permission.approveMedical);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 88),
      children: [
        if (canApprove)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: FilledButton.icon(
              onPressed: () => approveRecords(context, batch, names),
              icon: const Icon(Icons.verified_outlined),
              label: Text(
                list.length > batch.length
                    ? 'مراجعة واعتماد أول ${batch.length}'
                    : 'مراجعة واعتماد (${batch.length})',
              ),
            ),
          ),
        for (final r in list)
          MedicalRecordCard(
            r,
            key: ValueKey(r.id),
            names: names,
            showSubject: true,
          ),
      ],
    );
  }
}
