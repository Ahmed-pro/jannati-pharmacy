import 'package:material_ui/material_ui.dart';

import '../../core/dates.dart';
import '../../data/reports/report.dart';
import '../theme.dart';
import 'common.dart';
import 'date_field.dart';

/// «اليوم» يبقى اليوم ولو تغيّر التاريخ والشاشة مفتوحة.
enum Preset {
  today('اليوم'),
  yesterday('أمس'),
  thisMonth('هذا الشهر'),
  custom('فترة أخرى');

  const Preset(this.label);
  final String label;
}

@immutable
class PeriodChoice {
  const PeriodChoice(this.preset) : from = null, to = null;
  const PeriodChoice.between(String this.from, String this.to)
    : preset = Preset.custom;

  factory PeriodChoice.of(ReportPeriod p) =>
      PeriodChoice.between(p.fromDate, p.toDate);

  final Preset preset;
  final String? from;
  final String? to;

  /// الفترة نفسها حين يكون اليوم هو [today].
  ReportPeriod on(String today) => switch (preset) {
    Preset.today => ReportPeriod.day(today),
    Preset.yesterday => ReportPeriod.day(addDays(today, -1)),
    Preset.thisMonth => ReportPeriod.month(today),
    Preset.custom => ReportPeriod.days(from!, to!),
  };
}

/// اختيار الفترة بضغطة. «فترة أخرى» فيها الشهر الماضي وآخر أسبوع ومن يوم
/// إلى يوم.
class PeriodPicker extends StatelessWidget {
  const PeriodPicker({super.key, required this.value, required this.onChanged});
  final PeriodChoice value;
  final ValueChanged<PeriodChoice> onChanged;

  Future<void> _custom(BuildContext context) async {
    final today = todayLocal();
    final last = addMonths(monthStart(today), -1);
    final picked = await showSheet<PeriodChoice>(
      context,
      title: 'فترة أخرى',
      builder: (sheet) {
        Widget quick(String label, String from, String to) => SheetOption(
          title: label,
          subtitle: rangeText(from, to),
          onTap: () => Navigator.pop(sheet, PeriodChoice.between(from, to)),
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            quick('الشهر الماضي', last, monthEnd(last)),
            quick('آخر 7 أيام', addDays(today, -6), today),
            const FieldLabel('أو من يوم إلى يوم', top: 10),
            _Between(
              from: value.from ?? monthStart(today),
              to: value.to ?? today,
            ),
          ],
        );
      },
    );
    if (picked != null) onChanged(picked);
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      ChoiceRow<Preset>(
        options: {for (final p in Preset.values) p: p.label},
        selected: value.preset,
        onChanged: (p) =>
            p == Preset.custom ? _custom(context) : onChanged(PeriodChoice(p)),
      ),
      if (value.preset == Preset.custom)
        Padding(
          padding: const EdgeInsetsDirectional.only(top: 10, start: 4),
          child: Text(
            value.on(todayLocal()).label,
            style: context.texts.titleSmall,
          ),
        ),
    ],
  );
}

class _Between extends StatefulWidget {
  const _Between({required this.from, required this.to});
  final String from;
  final String to;

  @override
  State<_Between> createState() => _BetweenState();
}

class _BetweenState extends State<_Between> {
  late String _from = widget.from;
  late String _to = widget.to;

  @override
  Widget build(BuildContext context) {
    final bad = _from.compareTo(_to) > 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DateField(
          label: 'من',
          value: _from,
          onChanged: (v) => setState(() => _from = v),
        ),
        const SizedBox(height: 12),
        DateField(
          label: 'إلى',
          value: _to,
          onChanged: (v) => setState(() => _to = v),
        ),
        if (bad)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'البداية بعد النهاية. بدّل أحد التاريخين.',
              style: context.texts.bodyMedium?.copyWith(
                color: context.colors.error,
              ),
            ),
          ),
        const SizedBox(height: 18),
        FilledButton(
          onPressed: bad
              ? null
              : () => Navigator.pop(context, PeriodChoice.between(_from, _to)),
          child: const Text('عرض'),
        ),
      ],
    );
  }
}
