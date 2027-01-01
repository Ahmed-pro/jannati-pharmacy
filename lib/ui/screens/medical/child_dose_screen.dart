import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../core/dosing.dart';
import '../../../core/medical.dart';
import '../../../data/db/database.dart';
import '../../../data/repo/medical_repo.dart';
import '../../../data/repo/medicines_repo.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/live.dart';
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
    builder: (context, index) => Live<MedicineStock>(
      watch: () =>
          AppScope.of(context).medicines.watchStockOf(widget.medicineId),
      builder: (context, stock) => Scaffold(
        appBar: const BoxBar(title: 'حساب جرعة طفل'),
        body: stock == null || index == null
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: pagePadding(context, top: 14),
                children: _body(context, stock.medicine, index),
              ),
      ),
    ),
  );

  List<Widget> _body(BuildContext context, Medicine m, MedicalIndex index) {
    final t = context.texts;
    final (:lines, :why) = index.doses(m);
    final made = index.composition(m);
    return [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(bidi(m.tradeName), style: t.titleLarge),
            Text(
              joinText([if (made != null) bidi(made), ?m.drugForm?.label]),
              style: t.bodyMedium,
            ),
          ],
        ),
      ),
      if (lines.isEmpty)
        _message(
          Tint.warn,
          'لا يمكن حساب الجرعة',
          '${why!} اسأل الصيدلي أو الطبيب.',
        )
      else ...[
        Shelf(
          divided: false,
          padding: const EdgeInsets.all(16),
          children: [
            TextField(
              controller: _age,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(
                labelText: 'عمر الطفل',
                suffixText: _unit.label,
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 10),
            ChoiceRow<AgeUnit>(
              options: {
                AgeUnit.year: 'بالسنوات',
                AgeUnit.month: 'بالأشهر',
                AgeUnit.day: 'بالأيام',
              },
              selected: _unit,
              onChanged: (v) => setState(() => _unit = v),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _weight,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: 'وزنه الآن',
                suffixText: 'كغ',
                helperText: 'زِن الطفل إن أمكن، ولا تخمّن وزنه',
              ),
              onChanged: (_) => setState(() {}),
            ),
          ],
        ),
        ..._result(m, index, lines),
      ],
    ];
  }

  List<Widget> _result(Medicine m, MedicalIndex index, List<DoseLine> lines) {
    if (_age.text.trim().isEmpty) return const [];
    final age = _number(_age.text);
    final weight = _number(_weight.text);
    if (age == null || age < 0) {
      return [_message(Tint.bad, 'العمر غير صحيح', 'اكتب رقمًا، مثل 3')];
    }
    if (_weight.text.trim().isNotEmpty &&
        (weight == null || weight < 0.4 || weight > 200)) {
      return [
        _message(Tint.bad, 'الوزن غير صحيح', 'اكتبه بالكيلوغرام، مثل 12.5'),
      ];
    }
    final who = Age(age, _unit);
    if (who.days >= AgeUnit.year.days * 18) {
      return [
        _message(Tint.warn, 'هذا الحساب للأطفال أقل من 18 سنة فقط', null),
      ];
    }
    final a = index.childDoseOf(m, who, weight);
    return [
      for (final r in a.stops)
        _message(
          r.verdict == DoseVerdict.forbidden ? Tint.bad : Tint.warn,
          joinText([
            r.verdict == DoseVerdict.forbidden
                ? 'ممنوع لهذا العمر أو الوزن'
                : 'بإشراف طبيب فقط',
            ?r.indication,
          ]),
          [r.band, ?r.note].join('\n'),
        ),
      if (a.askWeight)
        _message(
          Tint.warn,
          'اكتب وزن الطفل',
          'الجرعة هنا تعتمد على الوزن، ولا تُحسب بالعمر وحده.',
        ),
      for (final d in a.doses) _dose(d),
      if (a.nothing)
        _message(
          Tint.warn,
          'لا توجد جرعة موثقة لهذا العمر والوزن',
          'اسأل الصيدلي أو الطبيب.',
        ),
      const SizedBox(height: 18),
      for (final s in {for (final l in lines) SourceLine.textOf(l.record)})
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
          child: SelectableText(s, style: context.texts.bodySmall),
        ),
    ];
  }

  Widget _message(Tint tint, String title, String? text) {
    final t = tintColors(context, tint);
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Material(
        color: t.soft,
        borderRadius: BorderRadius.circular(20),
        child: ListTile(
          leading: Icon(
            tint == Tint.bad ? Icons.block : Icons.warning_amber_rounded,
            color: t.onSoft,
          ),
          title: Text(
            title,
            style: context.texts.titleMedium?.copyWith(color: t.onSoft),
          ),
          subtitle: text == null || text.trim().isEmpty
              ? null
              : Text(text, style: TextStyle(color: t.onSoft)),
        ),
      ),
    );
  }

  Widget _dose(ChildDose d) {
    final t = context.texts;
    final r = d.rule;
    final warn = TextStyle(color: tintColors(context, Tint.warn).solid);
    return Shelf(
      title: r.indication,
      divided: false,
      padding: const EdgeInsets.all(16),
      children: [
        Text('للمرة الواحدة', style: t.bodyMedium),
        Text(
          d.measure ?? d.amount,
          style: t.headlineMedium?.copyWith(fontWeight: FontWeight.w700),
        ),
        if (d.measure != null) Text('فيها ${d.amount}', style: t.bodyMedium),
        if (d.measureNote != null) Text(d.measureNote!, style: warn),
        const SizedBox(height: 10),
        InfoRow('كم مرة', d.times),
        if (r.gapHours != null)
          InfoRow('بين المرة والمرة', '${hoursText(r.gapHours!)} على الأقل'),
        InfoRow('أقصى حد باليوم', d.dailyMaxText, bold: true),
        if (r.duration != null) InfoRow('المدة', r.duration!),
        if (d.capped)
          Text(
            'حساب الوزن تجاوز الحد الأقصى، فالكمية فوق هي الحد الأقصى.',
            style: warn,
          ),
        if (r.note != null) Text(r.note!),
      ],
    );
  }
}
