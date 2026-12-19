import 'package:material_ui/material_ui.dart';

import '../../theme.dart';

import '../../../app_services.dart';
import '../../../core/dates.dart';
import '../../../core/ids.dart';
import '../../../core/money.dart';
import '../../../core/payment_methods.dart';
import '../../../core/permissions.dart';
import '../../../data/db/database.dart';
import '../../../data/repo/employees_service.dart';
import '../../../data/repo/statement.dart';
import '../../widgets/common.dart';
import '../../widgets/date_field.dart';
import '../../widgets/live.dart';
import '../../widgets/payment_dialog.dart';
import '../../widgets/statement_list.dart';
import 'employee_form_screen.dart';

class EmployeeDetailScreen extends StatelessWidget {
  const EmployeeDetailScreen({super.key, required this.employeeId});
  final String employeeId;

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final payroll = can(ctx, Permission.managePayroll);
    final attendance = can(ctx, Permission.manageAttendance);
    final tabs = [
      if (payroll) const Tab(text: 'الحساب'),
      if (attendance) const Tab(text: 'الحضور'),
      if (payroll) const Tab(text: 'طريقة الأجر'),
    ];
    return StreamBuilder<Employee>(
      stream: s.employees.watchOne(employeeId),
      builder: (context, snap) {
        final e = snap.data;
        if (e == null) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }
        return DefaultTabController(
          length: tabs.length,
          child: Scaffold(
            appBar: AppBar(
              title: Text(e.name),
              actions: [
                if (payroll)
                  IconButton(
                    icon: const Icon(Icons.edit_outlined),
                    tooltip: 'تعديل',
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => EmployeeFormScreen(existing: e),
                      ),
                    ),
                  ),
              ],
              bottom: TabBar(tabs: tabs),
            ),
            body: TabBarView(
              children: [
                if (payroll) _AccountTab(employee: e),
                if (attendance) _AttendanceTab(employee: e),
                if (payroll) _TermsTab(employee: e),
              ],
            ),
          ),
        );
      },
    );
  }
}

// ------------------------------------------------------------------ الحساب

class _AccountTab extends StatelessWidget {
  const _AccountTab({required this.employee});
  final Employee employee;

  String get id => employee.id;

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final t = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        StreamBuilder<(Money, String?)>(
          stream: liveQuery(s.db, [s.db.employeeLedger], () async {
            return (
              await s.employees.balance(id),
              await s.employees.settledThrough(id),
            );
          }),
          builder: (context, snap) {
            final (bal, settled) = snap.data ?? (const Money.zero(), null);
            return Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    InfoRow(
                      bal.isNegative
                          ? 'على الموظف (سلف زائدة)'
                          : 'المستحق للموظف',
                      bal.format(),
                      bold: true,
                      color: bal.isNegative ? t.colorScheme.error : null,
                    ),
                    InfoRow('تاريخ التوظيف', employee.hireDate),
                    InfoRow('محتسب حتى', settled ?? 'لم يُحتسب بعد'),
                    if (employee.phone != null)
                      InfoRow('الهاتف', employee.phone!),
                  ],
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: () => _settle(context),
          icon: const Icon(Icons.calculate_outlined),
          label: const Text('احتساب المستحقات'),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          children: [
            OutlinedButton.icon(
              onPressed: () => _pay(context, advance: false),
              icon: const Icon(Icons.payments_outlined),
              label: const Text('صرف راتب'),
            ),
            OutlinedButton.icon(
              onPressed: () => _pay(context, advance: true),
              icon: const Icon(Icons.request_quote_outlined),
              label: const Text('سلفة'),
            ),
            OutlinedButton.icon(
              onPressed: () => _adjust(context, deduction: true),
              icon: const Icon(Icons.remove_circle_outline),
              label: const Text('خصم'),
            ),
            OutlinedButton.icon(
              onPressed: () => _adjust(context, deduction: false),
              icon: const Icon(Icons.card_giftcard_outlined),
              label: const Text('مكافأة'),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Text('كشف حساب الموظف', style: t.textTheme.titleMedium),
        const SizedBox(height: 8),
        StreamBuilder<List<StatementEntry>>(
          stream: s.employees.watchStatement(id),
          builder: (context, snap) => StatementList(
            entries: snap.data ?? const [],
            onReverse: (e) => _reverse(context, e),
          ),
        ),
      ],
    );
  }

  Future<void> _settle(BuildContext context) async {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final to = await showDialog<String>(
      context: context,
      builder: (_) => const _SettleDateDialog(),
    );
    if (to == null || !context.mounted) return;
    SettlementPreview? p;
    final ok = await runGuarded(context, () async {
      p = await s.employees.preview(id, to);
    });
    if (!ok || !context.mounted) return;
    final preview = p!;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dctx) => AlertDialog(
        title: const Text('معاينة الاحتساب'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('الفترة: ${preview.from} إلى ${preview.to}'),
              const Divider(),
              for (final seg in preview.segments) ...[
                Text(
                  '${payTypeLabels[seg.term.payType]} (${seg.from} إلى ${seg.to})',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                InfoRow(seg.description, seg.amount.format()),
              ],
              const Divider(),
              InfoRow('الإجمالي', preview.total.format(), bold: true),
              const SizedBox(height: 8),
              const Text(
                'بعد الاحتساب تُقفل هذه الفترة: لا يُضاف إليها حضور ولا تُغيّر طريقة أجرها.',
                style: TextStyle(fontSize: 12),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dctx, false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: preview.total.isPositive
                ? () => Navigator.pop(dctx, true)
                : null,
            child: const Text('ترحيل الاحتساب'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    final done = await runGuarded(
      context,
      () => s.employees.settle(
        ctx,
        id,
        toDate: preview.to,
        expectedFrom: preview.from,
      ),
    );
    if (done && context.mounted) showSuccess(context, 'تم احتساب المستحقات');
  }

  Future<void> _pay(BuildContext context, {required bool advance}) async {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final opId = newId();
    final due = await s.employees.balance(id);
    if (!context.mounted) return;
    final p = await askPayment(
      context,
      title: advance
          ? 'سلفة لـ ${employee.name}'
          : 'صرف راتب لـ ${employee.name}',
      due: due,
      dueLabel: 'المستحق حاليًا',
      prefillDue: !advance,
      withNote: true,
    );
    if (p == null || !context.mounted) return;
    if (!await confirmDialog(
      context,
      title: advance ? 'تأكيد السلفة' : 'تأكيد الصرف',
      message:
          '${advance ? 'سلفة' : 'صرف'} ${p.amount.format()} '
          '(${paymentMethodLabels[p.method]}) لـ ${employee.name}؟',
    )) {
      return;
    }
    if (!context.mounted) return;
    final ok = await runGuarded(
      context,
      () => s.employees.pay(
        ctx,
        id: opId,
        employeeId: id,
        amount: p.amount,
        method: p.method,
        advance: advance,
        note: p.note,
      ),
    );
    if (ok && context.mounted) showSuccess(context, 'تم التسجيل');
  }

  Future<void> _adjust(BuildContext context, {required bool deduction}) async {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final opId = newId();
    final p = await askPayment(
      context,
      title: deduction
          ? 'خصم من ${employee.name}'
          : 'مكافأة لـ ${employee.name}',
      methods: const ['cash'],
      withNote: true,
      noteRequired: true,
      noteLabel: deduction ? 'سبب الخصم' : 'سبب المكافأة',
    );
    if (p == null || !context.mounted) return;
    final ok = await runGuarded(
      context,
      () => s.employees.adjust(
        ctx,
        id: opId,
        employeeId: id,
        amount: p.amount,
        deduction: deduction,
        note: p.note ?? '',
      ),
    );
    if (ok && context.mounted) showSuccess(context, 'تم التسجيل');
  }

  Future<void> _reverse(BuildContext context, StatementEntry e) async {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final why = await askText(
      context,
      title: 'عكس قيد ${(e.debit.isPositive ? e.debit : e.credit).format()}',
      label: 'سبب العكس (يبقى القيد الأصلي محفوظًا)',
      confirm: 'عكس القيد',
    );
    if (why == null || !context.mounted) return;
    final ok = await runGuarded(
      context,
      () => s.employees.reverseEntry(ctx, e.sourceId!, why),
    );
    if (ok && context.mounted) showSuccess(context, 'تم عكس القيد');
  }
}

class _SettleDateDialog extends StatefulWidget {
  const _SettleDateDialog();

  @override
  State<_SettleDateDialog> createState() => _SettleDateDialogState();
}

class _SettleDateDialogState extends State<_SettleDateDialog> {
  String _to = todayLocal();

  @override
  Widget build(BuildContext context) {
    final today = todayLocal();
    final lastMonthEnd = addDays(monthStart(today), -1);
    return AlertDialog(
      title: const Text('احتساب حتى تاريخ'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('يبدأ الاحتساب تلقائيًا من بعد آخر فترة محتسبة.'),
          const SizedBox(height: 12),
          DateField(
            label: 'نهاية الفترة',
            value: _to,
            last: DateTime.now(),
            onChanged: (d) => setState(() => _to = d),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              ActionChip(
                label: const Text('حتى اليوم'),
                onPressed: () => setState(() => _to = today),
              ),
              ActionChip(
                label: const Text('حتى نهاية الشهر الماضي'),
                onPressed: () => setState(() => _to = lastMonthEnd),
              ),
            ],
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('إلغاء'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _to),
          child: const Text('معاينة'),
        ),
      ],
    );
  }
}

// ------------------------------------------------------------------ الحضور

class _AttendanceTab extends StatelessWidget {
  const _AttendanceTab({required this.employee});
  final Employee employee;

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final t = Theme.of(context);
    return StreamBuilder<List<Shift>>(
      stream: s.employees.watchShifts(employee.id),
      builder: (context, snap) {
        final shifts = snap.data;
        if (shifts == null) {
          return const Center(child: CircularProgressIndicator());
        }
        final open = shifts.isNotEmpty && shifts.last.open ? shifts.last : null;
        final recent = shifts.reversed.take(60).toList();
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              color: open != null
                  ? context.appColors.successContainer
                  : t.colorScheme.surfaceContainerHighest,
              child: ListTile(
                leading: Icon(open != null ? Icons.login : Icons.logout),
                title: Text(open != null ? 'في الدوام' : 'خارج الدوام'),
                subtitle: open != null
                    ? Text('منذ ${formatDateTime(open.checkIn.at)}')
                    : null,
              ),
            ),
            const SizedBox(height: 8),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: open != null ? t.colorScheme.error : null,
              ),
              onPressed: () => _toggle(context, open != null),
              icon: Icon(open != null ? Icons.logout : Icons.login),
              label: Text(open != null ? 'تسجيل انصراف' : 'تسجيل حضور'),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () => _manual(context),
              icon: const Icon(Icons.edit_calendar_outlined),
              label: const Text('تسجيل دوام سابق يدويًا'),
            ),
            const SizedBox(height: 16),
            Text('الدوامات', style: t.textTheme.titleMedium),
            const SizedBox(height: 8),
            if (recent.isEmpty)
              const Card(child: ListTile(title: Text('لا توجد دوامات')))
            else
              Card(
                child: Column(
                  children: [
                    for (final sh in recent)
                      ListTile(
                        dense: true,
                        title: Text(sh.day),
                        subtitle: Text(
                          '${_time(sh.checkIn.at)} ← '
                          '${sh.checkOut == null ? 'مفتوح' : _time(sh.checkOut!.at)}',
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (!sh.open)
                              Text('${sh.minutes ~/ 60}س ${sh.minutes % 60}د'),
                            IconButton(
                              tooltip: 'عكس الدوام',
                              icon: const Icon(Icons.undo, size: 20),
                              onPressed: () => _reverse(context, sh),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }

  static String _time(int ms) {
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    String two(int x) => x.toString().padLeft(2, '0');
    return '${two(d.hour)}:${two(d.minute)}';
  }

  Future<void> _toggle(BuildContext context, bool isOpen) async {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final ok = await runGuarded(
      context,
      () => isOpen
          ? s.employees.checkOut(ctx, employee.id)
          : s.employees.checkIn(ctx, employee.id),
    );
    if (ok && context.mounted) {
      showSuccess(context, isOpen ? 'تم تسجيل الانصراف' : 'تم تسجيل الحضور');
    }
  }

  Future<void> _manual(BuildContext context) async {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final r = await showDialog<(int, int)>(
      context: context,
      builder: (_) => const _ManualShiftDialog(),
    );
    if (r == null || !context.mounted) return;
    final ok = await runGuarded(
      context,
      () =>
          s.employees.addManualShift(ctx, employee.id, start: r.$1, end: r.$2),
    );
    if (ok && context.mounted) showSuccess(context, 'تم تسجيل الدوام');
  }

  Future<void> _reverse(BuildContext context, Shift sh) async {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final why = await askText(
      context,
      title: 'عكس دوام ${sh.day}',
      label: 'سبب العكس',
      confirm: 'عكس',
    );
    if (why == null || !context.mounted) return;
    final ok = await runGuarded(
      context,
      () => s.employees.reverseShift(ctx, employee.id, sh.checkIn.id, why),
    );
    if (ok && context.mounted) showSuccess(context, 'تم عكس الدوام');
  }
}

class _ManualShiftDialog extends StatefulWidget {
  const _ManualShiftDialog();

  @override
  State<_ManualShiftDialog> createState() => _ManualShiftDialogState();
}

class _ManualShiftDialogState extends State<_ManualShiftDialog> {
  String _day = addDays(todayLocal(), -1);
  TimeOfDay _start = const TimeOfDay(hour: 9, minute: 0);
  TimeOfDay _end = const TimeOfDay(hour: 17, minute: 0);

  String _fmt(TimeOfDay t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  Future<void> _pick(bool start) async {
    final v = await showTimePicker(
      context: context,
      initialTime: start ? _start : _end,
    );
    if (v != null) setState(() => start ? _start = v : _end = v);
  }

  @override
  Widget build(BuildContext context) {
    final overnight =
        _end.hour * 60 + _end.minute <= _start.hour * 60 + _start.minute;
    return AlertDialog(
      title: const Text('دوام سابق'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DateField(
            label: 'اليوم',
            value: _day,
            last: DateTime.now(),
            onChanged: (d) => setState(() => _day = d),
          ),
          const SizedBox(height: 8),
          ListTile(
            title: const Text('الحضور'),
            trailing: Text(_fmt(_start)),
            onTap: () => _pick(true),
          ),
          ListTile(
            title: const Text('الانصراف'),
            trailing: Text(_fmt(_end)),
            onTap: () => _pick(false),
          ),
          if (overnight)
            const Text(
              'الانصراف في اليوم التالي',
              style: TextStyle(fontSize: 12),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('إلغاء'),
        ),
        FilledButton(
          onPressed: () {
            final d = DateTime.parse(_day);
            final a = DateTime(
              d.year,
              d.month,
              d.day,
              _start.hour,
              _start.minute,
            );
            var b = DateTime(d.year, d.month, d.day, _end.hour, _end.minute);
            if (overnight) b = b.add(const Duration(days: 1));
            Navigator.pop(context, (
              a.millisecondsSinceEpoch,
              b.millisecondsSinceEpoch,
            ));
          },
          child: const Text('حفظ'),
        ),
      ],
    );
  }
}

// ------------------------------------------------------------ طريقة الأجر

class _TermsTab extends StatelessWidget {
  const _TermsTab({required this.employee});
  final Employee employee;

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final today = todayLocal();
    return StreamBuilder<List<EmployeePayTerm>>(
      stream: s.employees.watchTerms(employee.id),
      builder: (context, snap) {
        final terms = snap.data ?? const [];
        final current = terms
            .where((x) => x.effectiveFrom.compareTo(today) <= 0)
            .firstOrNull;
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text(
              'تغيير طريقة الأجر يسري من تاريخ تختاره، وكل الفترات السابقة '
              'تبقى محسوبة بطريقتها القديمة.',
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: () => _change(context),
              icon: const Icon(Icons.swap_horiz),
              label: const Text('تغيير طريقة الأجر'),
            ),
            const SizedBox(height: 12),
            Card(
              child: Column(
                children: [
                  for (final x in terms)
                    ListTile(
                      leading: Icon(
                        x == current
                            ? Icons.check_circle
                            : x.effectiveFrom.compareTo(today) > 0
                            ? Icons.schedule
                            : Icons.history,
                      ),
                      title: Text(
                        '${payTypeLabels[x.payType]}: '
                        '${Money(x.rate).format()} ${payTypeUnit[x.payType]}',
                      ),
                      subtitle: Text(
                        'يسري من ${x.effectiveFrom}'
                        '${x == current ? ' (الحالية)' : ''}',
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Future<void> _change(BuildContext context) async {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final r = await showDialog<(String, Money, String)>(
      context: context,
      builder: (_) => const _ChangeTermsDialog(),
    );
    if (r == null || !context.mounted) return;
    final (type, rate, from) = r;
    if (!await confirmDialog(
      context,
      title: 'تغيير طريقة الأجر',
      message:
          '${payTypeLabels[type]}: ${rate.format()} ${payTypeUnit[type]} '
          'اعتبارًا من $from؟',
    )) {
      return;
    }
    if (!context.mounted) return;
    final ok = await runGuarded(
      context,
      () => s.employees.changePayTerms(
        ctx,
        employeeId: employee.id,
        payType: type,
        rate: rate,
        effectiveFrom: from,
      ),
    );
    if (ok && context.mounted) showSuccess(context, 'تم حفظ طريقة الأجر');
  }
}

class _ChangeTermsDialog extends StatefulWidget {
  const _ChangeTermsDialog();

  @override
  State<_ChangeTermsDialog> createState() => _ChangeTermsDialogState();
}

class _ChangeTermsDialogState extends State<_ChangeTermsDialog> {
  final _form = GlobalKey<FormState>();
  final _rate = TextEditingController();
  String _type = 'monthly';
  String _from = todayLocal();

  @override
  void dispose() {
    _rate.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('طريقة أجر جديدة'),
      content: Form(
        key: _form,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              PayTypePicker(
                selected: _type,
                onChanged: (v) => setState(() => _type = v),
              ),
              const SizedBox(height: 12),
              MoneyField(
                controller: _rate,
                label: 'الأجر ${payTypeUnit[_type]}',
                allowZero: false,
              ),
              const SizedBox(height: 12),
              DateField(
                label: 'يسري من',
                value: _from,
                onChanged: (d) => setState(() => _from = d),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('إلغاء'),
        ),
        FilledButton(
          onPressed: () {
            if (!_form.currentState!.validate()) return;
            Navigator.pop(context, (_type, Money.parse(_rate.text), _from));
          },
          child: const Text('متابعة'),
        ),
      ],
    );
  }
}
