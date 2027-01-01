import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../core/money.dart';
import '../../../core/permissions.dart';
import '../../../data/db/database.dart';
import '../../../data/repo/employees_service.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/live.dart';
import 'employee_attendance.dart';
import 'employee_detail_screen.dart';
import 'employee_form_screen.dart';

/// الموظفون: لكل واحد راتبه والمستحق له الآن، وزر حضوره وانصرافه.
class EmployeesScreen extends StatefulWidget {
  const EmployeesScreen({super.key});

  @override
  State<EmployeesScreen> createState() => _EmployeesScreenState();
}

class _EmployeesScreenState extends State<EmployeesScreen> {
  bool _former = false;

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final payroll = can(SessionScope.of(context), Permission.managePayroll);
    void add() => Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => const EmployeeFormScreen()));
    // المستحق يزيد مع كل أسبوع أو شهر ينتهي، فيُقرأ من جديد كل يوم.
    return Live<List<EmployeeSummary>>(
      on: TodayScope.of(context),
      watch: () => s.employees.watchAll(includeArchived: true),
      builder: (context, all) {
        final list = [...?all?.where((e) => !e.employee.archived)];
        final former = [...?all?.where((e) => e.employee.archived)];
        final due = list.fold(
          const Money.zero(),
          (a, e) => e.due.isPositive ? a + e.due : a,
        );
        final present = list.where((e) => e.onShift).length;
        return Scaffold(
          appBar: BoxBar(
            title: 'الموظفون',
            strength: payroll
                ? Strength(
                    all == null ? '—' : due.format(),
                    label: 'مستحق للموظفين',
                  )
                : Strength('$present', label: 'في الدوام الآن'),
          ),
          floatingActionButton: payroll && list.isNotEmpty
              ? FloatingActionButton.extended(
                  onPressed: add,
                  icon: const Icon(Icons.person_add_alt),
                  label: const Text('موظف جديد'),
                )
              : null,
          body: all == null
              ? const Center(child: CircularProgressIndicator())
              : list.isEmpty && former.isEmpty
              ? EmptyState(
                  icon: Icons.badge_outlined,
                  text: 'لا موظفين بعد',
                  hint: 'أضف موظفًا وراتبه، والتطبيق يحسب المستحق له',
                  action: payroll ? 'موظف جديد' : null,
                  onAction: add,
                )
              : ListView(
                  padding: pagePadding(context, bottom: 96),
                  children: [
                    Shelf(
                      margin: const EdgeInsets.only(top: 12),
                      children: [
                        for (final e in list) EmployeeRow(e, payroll: payroll),
                      ],
                    ),
                    if (former.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: TextButton(
                          onPressed: () => setState(() => _former = !_former),
                          child: Text(
                            _former
                                ? 'إخفاء الموظفين السابقين'
                                : 'الموظفون السابقون (${former.length})',
                          ),
                        ),
                      ),
                    if (_former)
                      Shelf(
                        margin: EdgeInsets.zero,
                        children: [
                          for (final e in former)
                            ListTile(
                              title: Text(e.employee.name),
                              onTap: () => openEmployee(context, e.employee.id),
                            ),
                        ],
                      ),
                  ],
                ),
        );
      },
    );
  }
}

void openEmployee(BuildContext context, String id) => Navigator.of(context)
    .push(
      MaterialPageRoute<void>(
        builder: (_) => EmployeeDetailScreen(employeeId: id),
      ),
    );

/// "150.00 ₪ للأسبوع"
String payText(EmployeePayTerm t) =>
    '${Money(t.rate).format()} ${payTypeUnit[t.payType]}';

class EmployeeRow extends StatelessWidget {
  const EmployeeRow(this.e, {super.key, required this.payroll});
  final EmployeeSummary e;
  final bool payroll;

  @override
  Widget build(BuildContext context) {
    final t = context.texts;
    final muted = t.bodyMedium?.copyWith(color: context.appColors.muted);
    final term = e.term;
    return InkWell(
      onTap: () => openEmployee(context, e.employee.id),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Column(
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(e.employee.name, style: t.titleMedium),
                      if (payroll && term != null)
                        Text(payText(term), style: muted),
                    ],
                  ),
                ),
                if (payroll) ...[
                  const SizedBox(width: 12),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        (e.due.isNegative ? -e.due : e.due).format(),
                        style: t.titleMedium?.copyWith(
                          color: e.due.isNegative ? context.colors.error : null,
                        ),
                      ),
                      Text(
                        e.due.isNegative
                            ? 'على الموظف'
                            : e.due.isZero
                            ? 'لا مستحقات'
                            : 'المستحق',
                        style: muted,
                      ),
                    ],
                  ),
                ],
              ],
            ),
            if (can(SessionScope.of(context), Permission.manageAttendance)) ...[
              const SizedBox(height: 8),
              ShiftBar(e),
            ],
          ],
        ),
      ),
    );
  }
}

/// حالة الدوام الآن وزر الحضور أو الانصراف.
class ShiftBar extends StatefulWidget {
  const ShiftBar(this.e, {super.key});
  final EmployeeSummary e;

  @override
  State<ShiftBar> createState() => _ShiftBarState();
}

class _ShiftBarState extends State<ShiftBar> {
  bool _busy = false;

  Future<void> _tap({required bool leaving}) async {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final id = widget.e.employee.id;
    final name = widget.e.employee.name;
    final open = widget.e.openShift;
    if (shiftForgotten(open)) {
      final a = await s.employees.account(id);
      if (mounted) await openDay(context, a, open!.day);
      return;
    }
    setState(() => _busy = true);
    final ok = await runGuarded(
      context,
      () => leaving
          ? s.employees.checkOut(ctx, id)
          : s.employees.checkIn(ctx, id),
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) {
      showSuccess(context, leaving ? 'سُجل انصراف $name' : 'سُجل حضور $name');
    }
  }

  @override
  Widget build(BuildContext context) {
    final open = widget.e.openShift;
    final forgotten = shiftForgotten(open);
    final t = context.texts;
    final text = open == null
        ? 'خارج الدوام'
        : forgotten
        ? 'حضور ${dayText(open.day)} بلا انصراف'
        : 'في الدوام منذ ${timeText(open.checkIn.at)}';
    return Row(
      children: [
        Pill(
          full: open != null,
          width: 24,
          height: 12,
          color: forgotten ? context.appColors.warning : null,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: t.bodyMedium?.copyWith(
              color: forgotten
                  ? context.appColors.warning
                  : open == null
                  ? context.appColors.muted
                  : null,
            ),
          ),
        ),
        const SizedBox(width: 8),
        OutlinedButton(
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(96, 42),
            padding: const EdgeInsets.symmetric(horizontal: 14),
          ),
          onPressed: _busy ? null : () => _tap(leaving: open != null),
          child: Text(
            open == null
                ? 'حضور'
                : forgotten
                ? 'متى انصرف؟'
                : 'انصراف',
          ),
        ),
      ],
    );
  }
}
