import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../core/dosing.dart';
import '../../../core/medical.dart';
import '../../../data/db/database.dart';
import '../../../data/repo/medical_repo.dart';
import '../../../data/repo/medicines_repo.dart';
import '../../widgets/common.dart';
import '../../widgets/medical_widgets.dart';

/// جرعة طفل من القواعد المعتمدة لهذا الدواء. لا رقم بلا قاعدة موثقة، ولا رقم
/// بالعمر وحده إن كانت القاعدة حسب الوزن (core/dosing.dart).
class ChildDoseScreen extends StatefulWidget {
  const ChildDoseScreen({super.key, required this.medicineId});
  final String medicineId;

  @override
  State<ChildDoseScreen> createState() => _ChildDoseScreenState();
}

class _ChildDoseScreenState extends State<ChildDoseScreen> {
  final _age = TextEditingController();
  final _weight = TextEditingController();
  AgeUnit _unit = AgeUnit.year;
  Stream<MedicineStock>? _med;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _med ??= AppScope.of(context).medicines.watchStockOf(widget.medicineId);
  }

  @override
  void dispose() {
    _age.dispose();
    _weight.dispose();
    super.dispose();
  }

  static double? _number(String s) =>
      double.tryParse(latinDigits(s.trim()).replaceAll(',', '.'));

  @override
  Widget build(BuildContext context) => MedicalIndexBuilder(
    builder: (context, index) => StreamBuilder<MedicineStock>(
      stream: _med,
      builder: (context, snap) {
        final m = snap.data?.medicine;
        return Scaffold(
          appBar: AppBar(title: const Text('حساب جرعة طفل')),
          body: m == null || index == null
              ? const Center(child: CircularProgressIndicator())
              : ListView(
                  padding: const EdgeInsets.all(16),
                  children: _body(context, m, index),
                ),
        );
      },
    ),
  );

  List<Widget> _body(BuildContext context, Medicine m, MedicalIndex index) {
    final t = Theme.of(context);
    final found = index.doseRecords(m);
    return [
      Text(m.tradeName, style: t.textTheme.titleLarge),
      Text(
        [?index.composition(m), ?m.drugForm?.label].join(' • '),
        style: t.textTheme.bodyMedium,
      ),
      const SizedBox(height: 16),
      if (found.records.isEmpty)
        _message(
          Tone.warn,
          'لا يمكن حساب الجرعة',
          '${found.why ?? 'لا توجد جرعة أطفال موثقة ومعتمدة لهذا الدواء.'}\n'
              'اسأل الصيدلي أو الطبيب.',
        )
      else ...[
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: TextField(
                controller: _age,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(labelText: 'العمر'),
                onChanged: (_) => setState(() {}),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: DropdownButtonFormField<AgeUnit>(
                initialValue: _unit,
                decoration: const InputDecoration(labelText: 'وحدة العمر'),
                items: [
                  for (final u in AgeUnit.values)
                    DropdownMenuItem(value: u, child: Text(u.label)),
                ],
                onChanged: (v) => setState(() => _unit = v!),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _weight,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(
            labelText: 'الوزن الآن (كغ)',
            helperText: 'زِن الطفل إن أمكن، ولا تخمّن وزنه',
          ),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 16),
        ..._result(m, index, found.records),
      ],
    ];
  }

  List<Widget> _result(
    Medicine m,
    MedicalIndex index,
    List<MedicalRecord> records,
  ) {
    final age = _number(_age.text);
    final weight = _number(_weight.text);
    if (_age.text.trim().isEmpty) return const [Text('اكتب عمر الطفل.')];
    if (age == null || age < 0) {
      return [_message(Tone.bad, 'العمر غير صحيح', null)];
    }
    if (_weight.text.trim().isNotEmpty &&
        (weight == null || weight < 0.4 || weight > 200)) {
      return [_message(Tone.bad, 'الوزن غير صحيح', 'اكتبه بالكيلوغرام')];
    }
    final who = Age(age, _unit);
    if (who.days >= AgeUnit.year.days * 18) {
      return [
        _message(Tone.warn, 'هذه الحاسبة للأطفال أقل من 18 سنة فقط', null),
      ];
    }
    final a = index.childDoseOf(m, who, weight);
    final sources = {for (final r in records) r.source: r}.values;
    return [
      for (final r in a.stops)
        _message(
          r.verdict == DoseVerdict.forbidden ? Tone.bad : Tone.warn,
          [
            r.verdict == DoseVerdict.forbidden
                ? 'ممنوع لهذا العمر أو الوزن'
                : 'بإشراف طبيب فقط',
            if (r.indication != null) '(${r.indication})',
          ].join(' '),
          [r.band, ?r.note].join('\n'),
        ),
      if (a.askWeight)
        _message(
          Tone.warn,
          'اكتب وزن الطفل',
          'الجرعة هنا تعتمد على الوزن، ولا تُحسب بالعمر وحده.',
        ),
      for (final d in a.doses) _dose(d),
      if (a.nothing)
        _message(
          Tone.warn,
          'لا توجد جرعة موثقة لهذا العمر والوزن',
          'اسأل الصيدلي أو الطبيب.',
        ),
      const SizedBox(height: 12),
      for (final r in sources)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: SourceLine(r),
        ),
    ];
  }

  Widget _message(Tone tone, String title, String? text) {
    final color = toneColor(context, tone);
    return Card(
      color: color.withValues(alpha: 0.12),
      child: ListTile(
        leading: Icon(
          tone == Tone.bad ? Icons.block : Icons.warning_amber_rounded,
          color: color,
        ),
        title: Text(
          title,
          style: TextStyle(color: color, fontWeight: FontWeight.bold),
        ),
        subtitle: text == null || text.trim().isEmpty ? null : Text(text),
      ),
    );
  }

  Widget _dose(ChildDose d) {
    final t = Theme.of(context);
    final r = d.rule;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              r.indication ?? 'الجرعة للمرة الواحدة',
              style: t.textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            Text(
              d.measure ?? d.amount,
              style: t.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.bold,
                color: t.colorScheme.primary,
              ),
            ),
            if (d.measure != null) Text('= ${d.amount} للمرة الواحدة'),
            if (d.measureNote != null)
              Text(
                d.measureNote!,
                style: TextStyle(color: toneColor(context, Tone.warn)),
              ),
            const SizedBox(height: 8),
            InfoRow('كم مرة باليوم', d.times),
            if (r.gapHours != null)
              InfoRow(
                'بين المرة والمرة',
                '${plainNumber(r.gapHours!)} ساعات على الأقل',
              ),
            InfoRow(
              'الحد الأقصى باليوم',
              '${doseText(d.dailyMax)} ${doseUnitLabels[r.unit]}',
              bold: true,
            ),
            if (r.duration != null) InfoRow('المدة', r.duration!),
            if (d.capped)
              Text(
                'حساب الوزن تجاوز الحد الأقصى، فالرقم أعلاه هو الحد الأقصى.',
                style: TextStyle(color: toneColor(context, Tone.warn)),
              ),
            if (r.note != null) Text(r.note!),
          ],
        ),
      ),
    );
  }
}
