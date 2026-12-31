import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../core/medical.dart';
import '../../../core/permissions.dart';
import '../../../data/db/database.dart';
import '../../../data/repo/medical_repo.dart';
import '../../widgets/common.dart';
import '../../widgets/medical_widgets.dart';
import 'record_editors.dart';

/// معلومة كما كُتبت، بمصدرها وحالة اعتمادها، للكاتب وللصيدلي.
class MedicalRecordCard extends StatelessWidget {
  const MedicalRecordCard(
    this.r, {
    super.key,
    required this.names,
    this.showSubject = false,
    this.actions = true,
  });
  final MedicalRecord r;
  final Map<String, String> names;
  final bool showSubject;
  final bool actions;

  String _name(String? id) => names[id] ?? 'غير موجود';

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final ctx = SessionScope.of(context);
    final (title, value, tone) = switch (r.kind) {
      'interaction' => (
        '${_name(r.subjectId)} مع ${_name(r.otherId)}',
        Severity.of(r.value)?.label,
        Severity.of(r.value)?.tone,
      ),
      'dose' => ('جرعة أطفال', null, null),
      _ => (
        r.topicOf?.label ?? 'معلومة من إصدار أحدث',
        r.topicOf?.value(r.value)?.label,
        r.topicOf?.value(r.value)?.tone,
      ),
    };
    final dose = r.kind == 'dose' ? r.doseRule : null;
    final route = DrugRoute.of(r.route);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (showSubject && r.kind != 'interaction')
              Text(_name(r.subjectId), style: t.textTheme.labelLarge),
            Row(
              children: [
                Expanded(child: Text(title, style: t.textTheme.titleMedium)),
                if (value != null) ToneTag(value, toneColor(context, tone!)),
              ],
            ),
            if (route != null) Text('طريقة الاستعمال: ${route.label}'),
            if (dose != null) ...[
              if (dose.indication != null) Text('لحالة: ${dose.indication}'),
              Text(dose.band),
              Text(
                dose.summary,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              if (dose.note != null) Text(dose.note!),
            ],
            if (r.detail != null) Text(r.detail!),
            const SizedBox(height: 4),
            SourceLine(r),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                r.isApproved
                    ? ToneTag('معتمدة', toneColor(context, Tone.good))
                    : ToneTag(
                        'بانتظار الاعتماد',
                        toneColor(context, Tone.warn),
                      ),
                if (actions && can(ctx, Permission.editMedical))
                  TextButton(
                    onPressed: () => openRecordEditor(context, r, names),
                    child: const Text('تعديل'),
                  ),
                if (actions && can(ctx, Permission.approveMedical))
                  r.isApproved
                      ? TextButton(
                          onPressed: () => _withdraw(context),
                          child: const Text('سحب الاعتماد'),
                        )
                      : TextButton(
                          onPressed: () => approveRecords(context, [r], names),
                          child: const Text('اعتماد'),
                        ),
                if (actions &&
                    can(
                      ctx,
                      r.isApproved
                          ? Permission.approveMedical
                          : Permission.editMedical,
                    ))
                  TextButton(
                    onPressed: () => _remove(context),
                    child: Text(
                      'حذف',
                      style: TextStyle(color: t.colorScheme.error),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _withdraw(BuildContext context) async {
    final repo = AppScope.of(context).medical;
    final ctx = SessionScope.of(context);
    if (!await confirmDialog(
      context,
      title: 'سحب الاعتماد',
      message: 'تختفي المعلومة عن الموظفين حتى تُعتمد من جديد.',
      confirm: 'سحب',
    )) {
      return;
    }
    if (context.mounted) {
      await runGuarded(context, () => repo.withdraw(ctx, r));
    }
  }

  Future<void> _remove(BuildContext context) async {
    final repo = AppScope.of(context).medical;
    final ctx = SessionScope.of(context);
    if (!await confirmDialog(
      context,
      title: 'حذف المعلومة',
      message: 'تصبح «غير معروف» عند الموظفين.',
      confirm: 'حذف',
      danger: true,
    )) {
      return;
    }
    if (context.mounted) {
      await runGuarded(context, () => repo.remove(ctx, r));
    }
  }
}

/// آخر اسم صيدلي كُتب، حتى لا يعيد كتابته مع كل مادة.
String _lastPharmacist = '';

/// يعرض المعلومات كاملة بمصادرها ثم يطلب اسم الصيدلي الذي راجعها.
Future<void> approveRecords(
  BuildContext context,
  List<MedicalRecord> records,
  Map<String, String> names,
) async {
  final repo = AppScope.of(context).medical;
  final ctx = SessionScope.of(context);
  final name = await Navigator.of(context).push<String>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => _ApproveScreen(records, names),
    ),
  );
  if (name == null || !context.mounted) return;
  final ok = await runGuarded(
    context,
    () => repo.approve(ctx, records, pharmacist: name),
  );
  if (!ok || !context.mounted) return;
  _lastPharmacist = name;
  showSuccess(context, 'تم الاعتماد، وصارت تظهر للموظفين');
}

class _ApproveScreen extends StatefulWidget {
  const _ApproveScreen(this.records, this.names);
  final List<MedicalRecord> records;
  final Map<String, String> names;

  @override
  State<_ApproveScreen> createState() => _ApproveScreenState();
}

class _ApproveScreenState extends State<_ApproveScreen> {
  final _name = TextEditingController(text: _lastPharmacist);
  bool _read = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text('اعتماد ${widget.records.length} معلومة')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        for (final r in widget.records)
          MedicalRecordCard(
            r,
            names: widget.names,
            showSubject: true,
            actions: false,
          ),
        const SizedBox(height: 16),
        TextField(
          controller: _name,
          decoration: const InputDecoration(
            labelText: 'اسم الصيدلي الذي راجع المعلومات',
            helperText: 'يظهر الاسم تحت كل معلومة',
          ),
          onChanged: (_) => setState(() {}),
        ),
        CheckboxListTile(
          value: _read,
          controlAffinity: ListTileControlAffinity.leading,
          contentPadding: EdgeInsets.zero,
          title: const Text('راجعت كل ما فوق مع مصدره'),
          onChanged: (v) => setState(() => _read = v!),
        ),
        FilledButton.icon(
          onPressed: !_read || _name.text.trim().isEmpty
              ? null
              : () => Navigator.pop(context, _name.text.trim()),
          icon: const Icon(Icons.verified_outlined),
          label: const Text('اعتماد'),
        ),
      ],
    ),
  );
}
