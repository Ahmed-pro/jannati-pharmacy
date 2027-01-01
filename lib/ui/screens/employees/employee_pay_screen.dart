import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../core/dates.dart';
import '../../../core/ids.dart';
import '../../../core/money.dart';
import '../../../data/repo/employees_service.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/date_field.dart';
import '../../widgets/method_picker.dart';
import 'employee_entry_sheet.dart';

/// صرف الراتب بخطوة واحدة: الأسابيع أو الشهور المستحقة محسوبة، والمبلغ
/// مكتوب، والزر يسجل الراتب ويصرفه معًا.
class EmployeePayScreen extends StatefulWidget {
  const EmployeePayScreen({super.key, required this.account});
  final EmployeeAccount account;

  @override
  State<EmployeePayScreen> createState() => _EmployeePayScreenState();
}

class _EmployeePayScreenState extends State<EmployeePayScreen> {
  final _id = newId();
  final _amount = TextEditingController();
  final _note = TextEditingController();
  late final List<PayPeriod> _periods = [
    ..._dues.whole,
    if (_dues.running case final r?)
      PayPeriod(r.from, _dues.runningEnd!, r.term),
  ];

  /// كم فترة تُصرف من الراتب الثابت. صفر = من الرصيد المسجل فقط.
  late int _count = _dues.whole.isNotEmpty
      ? _dues.whole.length
      : widget.account.balance.isPositive
      ? 0
      : _periods.length.clamp(0, 1);

  /// أيام يحددها المستخدم بدل الفترات.
  late bool _byDates = !_fixed;
  late String _from = _dues.start;
  String _to = todayLocal();

  late String? _method = _lastMethod();
  String _day = todayLocal();
  bool _saving = false;
  String? _error;

  PayDues get _dues => widget.account.dues;

  /// راتبه محسوب حتى اليوم أو بعده، فلا فترة جديدة تُصرف.
  late final bool _ahead = _dues.start.compareTo(todayLocal()) > 0;

  /// كما دُفع آخر مرة.
  String? _lastMethod() {
    final paid = widget.account.entries.where((e) => e.isPaid).lastOrNull;
    return paid == null ? 'cash' : paid.method;
  }

  /// راتب ثابت بفترات كاملة، لا من الدوام.
  bool get _fixed =>
      _periods.isNotEmpty &&
      _periods.every((p) => !paidByAttendance(p.term.payType));

  (String, String)? get _range => _ahead
      ? null
      : _byDates
      ? (_from, _to)
      : _count == 0
      ? null
      : (_dues.start, _periods[_count - 1].to);

  List<SettlementSegment> get _segments {
    final r = _range;
    if (r == null || r.$1.compareTo(r.$2) > 0) return const [];
    return paySegments(widget.account.terms, widget.account.shifts, r.$1, r.$2);
  }

  Money get _net => sumSegments(_segments) + widget.account.balance;

  @override
  void initState() {
    super.initState();
    _fill();
  }

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  /// المبلغ يتبع الفترة المختارة.
  void _fill() {
    _amount.text = _net.isPositive ? _net.toInput() : '0';
    _error = null;
  }

  Future<void> _save() async {
    final amount = Money.tryParse(_amount.text);
    final salary = sumSegments(_segments);
    setState(
      () => _error = amount == null
          ? 'اكتب المبلغ بالأرقام، مثل 150'
          : amount > (_net.isNegative ? const Money.zero() : _net)
          ? 'أكثر من المستحق. اصرف ${_net.isPositive ? _net.format() : 'صفر'} '
                'هنا، وسجّل الزيادة سلفة'
          : amount.isZero && !salary.isPositive
          ? 'اكتب المبلغ الذي دفعته'
          : null,
    );
    if (_error != null) return;
    final s = AppScope.of(context).employees;
    final ctx = SessionScope.of(context);
    final id = widget.account.employee.id;
    // فترة بلا أجر (لا دوام فيها) لا تُسجل، ويُصرف من الرصيد فقط.
    final range = salary.isPositive ? _range : null;
    setState(() => _saving = true);
    final ok = await runGuarded(
      context,
      () => s.paySalary(
        ctx,
        id: _id,
        employeeId: id,
        from: range?.$1,
        to: range?.$2,
        amount: amount!,
        method: _method,
        at: stampFor(_day),
        note: _note.text,
      ),
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (!ok) return;
    final page = Navigator.of(context)..pop();
    await showEmployeeDone(
      page.context,
      id,
      amount!.isZero ? 'سُجل الراتب' : 'صُرف ${amount.format()}',
    );
  }

  String _periodName(int n) {
    final types = {for (final p in _periods.take(n)) p.term.payType};
    return types.length == 1 && types.single == 'weekly'
        ? weeksText(n)
        : types.length == 1 && types.single == 'monthly'
        ? monthsText(n)
        : arabicCount(n, 'فترة واحدة', 'فترتان', 'فترات', 'فترة', 'فترة');
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.account;
    final t = context.texts;
    final segments = _segments;
    final range = _range;
    final amount = Money.tryParse(_amount.text);
    final left = amount == null ? null : _net - amount;
    final early =
        !_byDates && _count > _dues.whole.length && _dues.running != null;
    final skipped = _byDates && _from.compareTo(_dues.start) > 0;
    return Scaffold(
      appBar: BoxBar(title: 'صرف راتب ${a.employee.name}', entity: true),
      bottomNavigationBar: BottomAction(
        child: MoneyButton(
          label: amount == null
              ? 'صرف الراتب'
              : amount.isZero
              ? 'تسجيل الراتب بلا صرف'
              : 'صرف ${amount.format()}',
          busy: _saving,
          onPressed: _save,
        ),
      ),
      body: ListView(
        padding: pagePadding(context),
        children: [
          Shelf(
            title: 'عن أي فترة؟',
            margin: const EdgeInsets.only(top: 14),
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
            divided: false,
            children: [
              if (_ahead)
                Text(
                  'الراتب محسوب حتى ${weekdayText(addDays(_dues.start, -1))}. '
                  'هنا تصرف من الرصيد السابق.',
                )
              else if (!_byDates) ...[
                CountStepper(
                  value: _count,
                  min: a.balance.isPositive ? 0 : 1,
                  max: _periods.length,
                  text: _count == 0 ? 'الرصيد السابق فقط' : _periodName(_count),
                  onChanged: (n) => setState(() {
                    _count = n;
                    _fill();
                  }),
                ),
                if (range != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    'من ${weekdayText(range.$1)} إلى ${weekdayText(range.$2)}',
                    textAlign: TextAlign.center,
                    style: t.bodyMedium,
                  ),
                ],
                if (early)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      'آخرها لم ينتهِ بعد، ويُصرف كاملًا مقدمًا.',
                      textAlign: TextAlign.center,
                      style: t.bodyMedium?.copyWith(
                        color: context.appColors.warning,
                      ),
                    ),
                  ),
              ] else ...[
                DateField(
                  label: 'من يوم',
                  value: _from,
                  first: DateTime.parse(_dues.start),
                  last: DateTime.now(),
                  onChanged: (d) => setState(() {
                    _from = d;
                    _fill();
                  }),
                ),
                const SizedBox(height: 12),
                DateField(
                  label: 'إلى يوم',
                  value: _to,
                  first: DateTime.parse(_dues.start),
                  last: DateTime.now(),
                  onChanged: (d) => setState(() {
                    _to = d;
                    _fill();
                  }),
                ),
                if (_from.compareTo(_to) > 0)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      'يوم النهاية قبل يوم البداية',
                      style: t.bodyMedium?.copyWith(
                        color: context.colors.error,
                      ),
                    ),
                  )
                else if (skipped)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      'الأيام قبل ${dayText(_from)} لن تُحسب.',
                      style: t.bodyMedium?.copyWith(
                        color: context.appColors.warning,
                      ),
                    ),
                  ),
              ],
              if (_fixed)
                Align(
                  child: TextButton(
                    onPressed: () => setState(() {
                      _byDates = !_byDates;
                      _fill();
                    }),
                    child: Text(
                      _byDates
                          ? 'حساب بالأسابيع أو الشهور الكاملة'
                          : 'تحديد الأيام بالتاريخ',
                    ),
                  ),
                ),
            ],
          ),
          Shelf(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
            divided: false,
            children: [
              for (final x in segments)
                InfoRow(
                  'راتب ${rangeText(x.from, x.to)}',
                  x.amount.format(),
                  hint: x.description,
                ),
              if (!a.balance.isZero)
                InfoRow(
                  a.balance.isPositive ? 'رصيد سابق لم يُصرف' : 'سلف وخصومات',
                  a.balance.format(),
                ),
              if (segments.isEmpty && a.balance.isZero)
                const InfoRow('لا راتب في هذه الفترة', '0 ₪'),
              if (a.onShift && a.term != null && !_fixed)
                Text(
                  'الدوام الجاري الآن يُضاف بعد تسجيل الانصراف.',
                  style: t.bodySmall,
                ),
              const Divider(height: 14),
              InfoRow('المستحق', _net.format(), bold: true),
            ],
          ),
          const SizedBox(height: 20),
          TextField(
            controller: _amount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            textDirection: TextDirection.ltr,
            textAlign: TextAlign.right,
            style: t.headlineMedium?.copyWith(height: 1.2),
            onChanged: (_) => setState(() => _error = null),
            decoration: InputDecoration(
              labelText: 'المبلغ الذي تصرفه الآن',
              suffixText: '₪',
              errorText: _error,
              helperText: left == null || left.isNegative || left.isZero
                  ? null
                  : 'الباقي بعدها ${left.format()}',
            ),
          ),
          const FieldLabel('دُفع من'),
          PaidFrom(
            value: _method,
            outside: true,
            onChanged: (m) => setState(() => _method = m),
          ),
          const SizedBox(height: 18),
          DateField(
            label: 'تاريخ الصرف',
            value: _day,
            last: DateTime.now(),
            onChanged: (d) => setState(() => _day = d),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _note,
            decoration: const InputDecoration(labelText: 'ملاحظة (اختياري)'),
          ),
        ],
      ),
    );
  }
}
