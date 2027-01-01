import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../core/dates.dart';
import '../../../data/repo/employees_service.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/date_field.dart';
import 'employees_screen.dart';

/// دوام بقي بلا انصراف أكثر من هذا: نُسي، وليس دوامًا ليليًا جاريًا.
const _forgottenAfter = Duration(hours: 16);

bool shiftForgotten(Shift? s) =>
    s != null &&
    s.open &&
    DateTime.now().millisecondsSinceEpoch - s.checkIn.at >
        _forgottenAfter.inMilliseconds;

/// وقت [t] في يوم [day]، أو في اليوم الذي بعده.
int _at(String day, TimeOfDay t, {bool nextDay = false}) {
  final d = DateTime.parse(day);
  return DateTime(
    d.year,
    d.month,
    d.day + (nextDay ? 1 : 0),
    t.hour,
    t.minute,
  ).millisecondsSinceEpoch;
}

/// نهاية لا تأتي بعد البداية تعني دوامًا انتهى بعد منتصف الليل.
({int start, int end}) _span(String day, TimeOfDay from, TimeOfDay to) =>
    (start: _at(day, from), end: _at(day, to, nextDay: !to.isAfter(from)));

TimeOfDay _timeOf(int ms) =>
    TimeOfDay.fromDateTime(DateTime.fromMillisecondsSinceEpoch(ms));

/// آخر ساعات دوام سُجلت لهذا الموظف، فلا تُكتب كل مرة.
(TimeOfDay, TimeOfDay) _usual(EmployeeAccount a) {
  final last = a.shifts.where((s) => !s.open).lastOrNull;
  return last == null
      ? (
          const TimeOfDay(hour: 8, minute: 0),
          const TimeOfDay(hour: 16, minute: 0),
        )
      : (_timeOf(last.checkIn.at), _timeOf(last.checkOut!.at));
}

/// تقويم الدوام: كل يوم جيب، ويوم الدوام كبسولة. الضغط على أيام فارغة يحددها
/// لتسجيلها دفعة واحدة، وعلى يوم دوام يفتحه للتعديل.
class AttendanceTab extends StatefulWidget {
  const AttendanceTab({super.key, required this.account});
  final EmployeeAccount account;

  @override
  State<AttendanceTab> createState() => _AttendanceTabState();
}

class _AttendanceTabState extends State<AttendanceTab> {
  late String _month = monthStart(todayLocal());
  final _picked = <String>{};
  late TimeOfDay _from = _usual(widget.account).$1;
  late TimeOfDay _to = _usual(widget.account).$2;
  bool _saving = false;

  Future<void> _add() async {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final days = _picked.toList()..sort();
    setState(() => _saving = true);
    final ok = await runGuarded(
      context,
      () => s.employees.addShifts(ctx, widget.account.employee.id, [
        for (final d in days) _span(d, _from, _to),
      ], recalc: true),
    );
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (ok) _picked.clear();
    });
    if (ok) {
      showSuccess(context, 'أُضيف دوام ${afterWord(daysText(days.length))}');
    }
  }

  void _tap(String day, List<Shift> shifts) {
    if (shifts.isNotEmpty) {
      openDay(context, widget.account, day);
      return;
    }
    setState(() => _picked.remove(day) ? null : _picked.add(day));
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.account;
    final today = todayLocal();
    final end = monthEnd(_month);
    final byDay = <String, List<Shift>>{};
    for (final x in a.shifts) {
      (byDay[x.day] ??= []).add(x);
    }
    final month = [
      for (final x in a.shifts)
        if (!x.open && x.day.startsWith(_month.substring(0, 7))) x,
    ];
    final minutes = month.fold(0, (m, x) => m + x.minutes);
    final days = month.map((x) => x.day).toSet().length;
    final fixed = a.term != null && !paidByAttendance(a.term!.payType);
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: pagePadding(context),
            children: [
              if (!a.employee.archived)
                Shelf(
                  margin: const EdgeInsets.only(top: 12),
                  padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
                  children: [ShiftBar(a)],
                ),
              Shelf(
                margin: const EdgeInsets.only(top: 12),
                padding: const EdgeInsets.fromLTRB(8, 6, 8, 14),
                divided: false,
                children: [
                  PeriodBar(
                    unit: 'الشهر',
                    label: monthText(_month),
                    onPrevious:
                        _month.compareTo(monthStart(a.employee.hireDate)) > 0
                        ? () => setState(() => _month = addMonths(_month, -1))
                        : null,
                    onNext: end.compareTo(today) < 0
                        ? () => setState(() => _month = addMonths(_month, 1))
                        : null,
                  ),
                  const SizedBox(height: 4),
                  _MonthGrid(
                    month: _month,
                    first: a.employee.hireDate,
                    last: today,
                    shifts: byDay,
                    picked: _picked,
                    onTap: _tap,
                  ),
                  const SizedBox(height: 10),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Text(
                      days == 0
                          ? 'لا دوام مسجل في هذا الشهر'
                          : '${daysText(days)}، ${minutesText(minutes)}',
                      style: context.texts.titleSmall,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Text(
                      'اضغط على الأيام الفارغة لتسجيل دوامها معًا، وعلى يوم '
                      'مسجل لتعديله',
                      style: context.texts.bodySmall,
                    ),
                  ),
                ],
              ),
              if (fixed)
                Padding(
                  padding: const EdgeInsets.fromLTRB(6, 14, 6, 0),
                  child: Text(
                    'الراتب ${payTypeLabels[a.term!.payType]} ثابت، فلا يتغير '
                    'بالدوام. لخصم يوم غياب استخدم «خصم» في صفحة الراتب.',
                    style: context.texts.bodySmall,
                  ),
                ),
            ],
          ),
        ),
        if (_picked.isNotEmpty)
          BottomAction(
            top: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'المحدد: ${daysText(_picked.length)}',
                        style: context.texts.titleSmall,
                      ),
                    ),
                    TextButton(
                      onPressed: () => setState(_picked.clear),
                      child: const Text('إلغاء التحديد'),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                _Hours(
                  from: _from,
                  to: _to,
                  onChanged: (f, t) => setState(() {
                    _from = f;
                    _to = t;
                  }),
                ),
              ],
            ),
            child: FilledButton(
              onPressed: _saving ? null : _add,
              child: Text('إضافة دوام ${afterWord(daysText(_picked.length))}'),
            ),
          ),
      ],
    );
  }
}

class _Hours extends StatelessWidget {
  const _Hours({required this.from, required this.to, required this.onChanged});
  final TimeOfDay from;
  final TimeOfDay to;
  final void Function(TimeOfDay from, TimeOfDay to) onChanged;

  @override
  Widget build(BuildContext context) {
    final next = !to.isAfter(from);
    final minutes =
        (to.hour * 60 + to.minute) -
        (from.hour * 60 + from.minute) +
        (next ? 24 * 60 : 0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: TimeField(
                label: 'من الساعة',
                value: from,
                onChanged: (v) => onChanged(v, to),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TimeField(
                label: 'إلى الساعة',
                value: to,
                onChanged: (v) => onChanged(from, v),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          'المدة ${minutesText(minutes)}${next ? '، وينتهي اليوم التالي' : ''}',
          style: context.texts.bodySmall,
        ),
      ],
    );
  }
}

class _MonthGrid extends StatelessWidget {
  const _MonthGrid({
    required this.month,
    required this.first,
    required this.last,
    required this.shifts,
    required this.picked,
    required this.onTap,
  });
  final String month;
  final String first;
  final String last;
  final Map<String, List<Shift>> shifts;
  final Set<String> picked;
  final void Function(String day, List<Shift> shifts) onTap;

  /// الأسبوع يبدأ السبت.
  static const _names = ['س', 'ح', 'ن', 'ث', 'ر', 'خ', 'ج'];

  @override
  Widget build(BuildContext context) {
    final lead = (DateTime.parse(month).weekday + 1) % 7;
    final count = daysInclusive(month, monthEnd(month));
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: Column(
        children: [
          Row(
            children: [
              for (final n in _names)
                Expanded(
                  child: Text(
                    n,
                    textAlign: TextAlign.center,
                    style: context.texts.labelSmall?.copyWith(
                      color: context.appColors.muted,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          for (var i = -lead; i < count; i += 7)
            Row(
              children: [
                for (var k = i; k < i + 7; k++)
                  Expanded(
                    child: k < 0 || k >= count
                        ? const SizedBox(height: 60)
                        : _cell(context, addDays(month, k), k + 1),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _cell(BuildContext context, String day, int n) {
    final c = context.colors;
    final t = context.texts;
    final list = shifts[day] ?? const <Shift>[];
    final off = day.compareTo(first) < 0 || day.compareTo(last) > 0;
    final on = picked.contains(day);
    final open = list.any((s) => s.open);
    final minutes = list.fold(0, (m, s) => m + s.minutes);
    final under = open
        ? 'مفتوح'
        : list.isEmpty
        ? ''
        : minutes % 60 == 0
        ? '${minutes ~/ 60} س'
        : '${minutes ~/ 60}:${(minutes % 60).toString().padLeft(2, '0')}';
    return Semantics(
      button: !off,
      selected: on,
      label: [
        fullDayText(day),
        if (open)
          'بلا انصراف'
        else if (list.isNotEmpty)
          'دوام ${minutesText(minutes)}',
      ].join('، '),
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: off ? null : () => onTap(day, list),
        child: Container(
          height: 60,
          margin: const EdgeInsets.all(1.5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            color: on ? c.primary : null,
            border: day == last && !on
                ? Border.all(color: c.primary, width: 1.5)
                : null,
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                '$n',
                style: t.labelLarge?.copyWith(
                  height: 1.2,
                  fontWeight: list.isEmpty ? FontWeight.w400 : FontWeight.w700,
                  color: on
                      ? c.onPrimary
                      : off
                      ? c.onSurface.withValues(alpha: 0.35)
                      : null,
                ),
              ),
              const SizedBox(height: 3),
              if (on)
                Icon(Icons.check, size: 14, color: c.onPrimary)
              else
                Opacity(
                  opacity: off ? 0.4 : 1,
                  child: Pill(
                    full: list.isNotEmpty,
                    width: 26,
                    height: 12,
                    color: open ? context.appColors.warning : null,
                  ),
                ),
              if (under.isNotEmpty)
                Text(
                  under,
                  maxLines: 1,
                  style: t.labelSmall?.copyWith(
                    fontSize: 11,
                    height: 1.35,
                    color: context.appColors.muted,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// دوام يوم مسجل: تعديل وقته أو حذفه، أو إضافة دوام ثانٍ لنفس اليوم.
Future<void> openDay(
  BuildContext context,
  EmployeeAccount account,
  String day,
) async {
  final list = [
    for (final s in account.shifts)
      if (s.day == day) s,
  ];
  final done = await showSheet<String>(
    context,
    title: fullDayText(day),
    subtitle: account.employee.name,
    builder: (_) => _DaySheet(account: account, day: day, shifts: list),
  );
  if (done != null && context.mounted) showSuccess(context, done);
}

class _DaySheet extends StatefulWidget {
  const _DaySheet({
    required this.account,
    required this.day,
    required this.shifts,
  });
  final EmployeeAccount account;
  final String day;
  final List<Shift> shifts;

  @override
  State<_DaySheet> createState() => _DaySheetState();
}

class _DaySheetState extends State<_DaySheet> {
  /// الدوام المفتوح للتعديل. null = دوام جديد.
  late Shift? _shift = widget.shifts.firstOrNull;
  late TimeOfDay _from;
  late TimeOfDay _to;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load(_shift);
  }

  void _load(Shift? s) {
    final (from, to) = _usual(widget.account);
    _shift = s;
    _from = s == null ? from : _timeOf(s.checkIn.at);
    _to = s?.checkOut == null ? to : _timeOf(s!.checkOut!.at);
  }

  Future<void> _do(Future<void> Function() op, String done) async {
    setState(() => _busy = true);
    final ok = await runGuarded(context, op);
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) Navigator.pop(context, done);
  }

  void _save() {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final id = widget.account.employee.id;
    final span = _span(widget.day, _from, _to);
    _do(
      () => _shift == null
          ? s.employees.addShifts(ctx, id, [span], recalc: true)
          : s.employees.editShift(
              ctx,
              id,
              _shift!.checkIn.id,
              start: span.start,
              end: span.end,
            ),
      'حُفظ دوام ${dayText(widget.day)}',
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.shifts.length > 1 || _shift == null) ...[
          ChoiceRow<Shift?>(
            options: {
              for (final x in widget.shifts)
                x: x.open
                    ? 'من ${timeText(x.checkIn.at)}'
                    : '${timeText(x.checkIn.at)} إلى ${timeText(x.checkOut!.at)}',
              if (_shift == null) null: 'دوام جديد',
            },
            selected: _shift,
            onChanged: (x) => setState(() => _load(x)),
          ),
          const SizedBox(height: 14),
        ],
        if (_shift?.open ?? false)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              'لم يُسجل الانصراف. حدد وقته ليُحسب هذا الدوام.',
              style: context.texts.bodyMedium?.copyWith(
                color: context.appColors.warning,
              ),
            ),
          ),
        _Hours(
          from: _from,
          to: _to,
          onChanged: (f, t) => setState(() {
            _from = f;
            _to = t;
          }),
        ),
        const SizedBox(height: 16),
        FilledButton(onPressed: _busy ? null : _save, child: const Text('حفظ')),
        if (_shift != null) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextButton(
                  onPressed: _busy ? null : () => setState(() => _load(null)),
                  child: const Text('دوام ثانٍ لليوم'),
                ),
              ),
              Expanded(
                child: TextButton(
                  style: TextButton.styleFrom(
                    foregroundColor: context.colors.error,
                  ),
                  onPressed: _busy
                      ? null
                      : () => _do(
                          () => s.employees.reverseShift(
                            ctx,
                            widget.account.employee.id,
                            _shift!.checkIn.id,
                          ),
                          'حُذف دوام ${dayText(widget.day)}',
                        ),
                  child: const Text('حذف الدوام'),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}
