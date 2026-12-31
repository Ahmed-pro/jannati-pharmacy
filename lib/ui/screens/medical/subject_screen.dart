import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../core/medical.dart';
import '../../../core/permissions.dart';
import '../../../data/db/database.dart';
import '../../../data/repo/medical_repo.dart';
import '../../widgets/common.dart';
import 'record_card.dart';
import 'record_editors.dart';

/// كل ما كُتب عن مادة فعالة أو دواء، وما لم يُكتب بعد.
class MedicalSubjectScreen extends StatefulWidget {
  const MedicalSubjectScreen({
    super.key,
    required this.subject,
    required this.title,
  });
  final MedicalSubject subject;
  final String title;

  @override
  State<MedicalSubjectScreen> createState() => _MedicalSubjectScreenState();
}

class _MedicalSubjectScreenState extends State<MedicalSubjectScreen> {
  Stream<(List<MedicalRecord>, Map<String, String>)>? _data;
  late String _title = widget.title;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final repo = AppScope.of(context).medical;
    _data ??= repo
        .watchSubject(widget.subject)
        .asyncMap((r) async => (r, await repo.names()));
  }

  Future<void> _rename() async {
    final s = AppScope.of(context).medical;
    final ctx = SessionScope.of(context);
    final old = (await s.substances())
        .where((x) => x.id == widget.subject.id)
        .firstOrNull;
    if (old == null || !mounted) return;
    final name = TextEditingController(text: old.name);
    final aliases = TextEditingController(text: old.aliases);
    final ok = await showDialog<bool>(
      context: context,
      builder: (dctx) => AlertDialog(
        title: const Text('اسم المادة الفعالة'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: name,
              decoration: const InputDecoration(labelText: 'الاسم'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: aliases,
              decoration: const InputDecoration(
                labelText: 'أسماء أخرى (اختياري)',
                helperText: 'افصل بينها بفاصلة',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dctx, false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(100, 44)),
            onPressed: () => Navigator.pop(dctx, true),
            child: const Text('حفظ'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    if (await runGuarded(
      context,
      () => s.saveSubstance(
        ctx,
        old: old,
        name: name.text,
        aliases: aliases.text,
      ),
    )) {
      if (mounted) setState(() => _title = name.text.trim());
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctx = SessionScope.of(context);
    final edit = can(ctx, Permission.editMedical);
    return Scaffold(
      appBar: AppBar(
        title: Text(_title),
        actions: [
          if (edit && !widget.subject.isMedicine)
            IconButton(
              tooltip: 'تعديل الاسم',
              icon: const Icon(Icons.edit_outlined),
              onPressed: _rename,
            ),
        ],
      ),
      body: StreamBuilder<(List<MedicalRecord>, Map<String, String>)>(
        stream: _data,
        builder: (context, snap) {
          if (snap.data == null) {
            return const Center(child: CircularProgressIndicator());
          }
          final (records, names) = snap.data!;
          return _list(context, records, names, edit);
        },
      ),
    );
  }

  Widget _list(
    BuildContext context,
    List<MedicalRecord> records,
    Map<String, String> names,
    bool edit,
  ) {
    final t = Theme.of(context);
    final medicine = widget.subject.isMedicine;
    final pending = [
      for (final r in records)
        if (!r.isApproved) r,
    ];
    final written = {for (final r in records) r.topic};
    final missing = [
      for (final topic in Topic.values)
        if (!written.contains(topic.name) && topic.product == medicine) topic,
    ];
    void add(Topic topic) =>
        openFactEditor(context, widget.subject, topic, title: _title);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          medicine
              ? 'اكتب هنا ما يخص هذا الدواء وحده، مثل السكر والتبريد. باقي '
                    'المعلومات تُكتب مرة واحدة على المادة الفعالة وتظهر على كل '
                    'أدويتها، وما تكتبه هنا يحل محلها لهذا الدواء.'
              : 'ما تكتبه هنا يظهر على كل الأدوية التي فيها هذه المادة، بعد '
                    'اعتماد الصيدلي.',
        ),
        if (pending.isNotEmpty &&
            can(SessionScope.of(context), Permission.approveMedical)) ...[
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: () => approveRecords(context, pending, names),
            icon: const Icon(Icons.verified_outlined),
            label: Text('مراجعة واعتماد (${pending.length})'),
          ),
        ],
        const SizedBox(height: 8),
        for (final r in records)
          MedicalRecordCard(r, key: ValueKey(r.id), names: names),
        if (edit) ...[
          const SizedBox(height: 16),
          Text('أضف معلومة', style: t.textTheme.titleMedium),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final topic in missing)
                ActionChip(
                  label: Text(topic.label),
                  onPressed: () => add(topic),
                ),
              ActionChip(
                avatar: const Icon(Icons.child_care, size: 18),
                label: const Text('جرعة أطفال'),
                onPressed: () =>
                    openDoseEditor(context, widget.subject, title: _title),
              ),
              if (!medicine)
                ActionChip(
                  avatar: const Icon(Icons.compare_arrows, size: 18),
                  label: const Text('تداخل مع مادة أخرى'),
                  onPressed: () => openInteractionEditor(
                    context,
                    first: (widget.subject.id, _title),
                  ),
                ),
              ActionChip(
                avatar: const Icon(Icons.more_horiz, size: 18),
                label: const Text('خاصية أخرى'),
                onPressed: () async {
                  final topic = await _pickTopic(medicine);
                  if (topic != null && mounted) add(topic);
                },
              ),
            ],
          ),
        ],
      ],
    );
  }

  /// كل المواضيع: لكتابة الخاصية نفسها لطريقة استعمال أخرى، أو على الدواء.
  Future<Topic?> _pickTopic(bool medicine) => showModalBottomSheet<Topic>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (sheet) => ListView(
      children: [
        for (final topic in Topic.values)
          if (medicine || !topic.product)
            ListTile(
              title: Text(topic.label),
              subtitle: Text(topic.group.label),
              onTap: () => Navigator.pop(sheet, topic),
            ),
      ],
    ),
  );
}
