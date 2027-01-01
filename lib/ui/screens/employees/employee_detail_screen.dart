import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../core/dates.dart';
import '../../../core/payment_methods.dart';
import '../../../core/permissions.dart';
import '../../../data/repo/employees_service.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/live.dart';
import 'employee_attendance.dart';
import 'employee_entry_sheet.dart';
import 'employee_form_screen.dart';
import 'employee_pay_screen.dart';
import 'employees_screen.dart';

/// صفحة الموظف: الراتب والمستحق وحركاته، وتقويم دوامه.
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
      if (payroll) const Tab(text: 'الراتب'),
      if (attendance) const Tab(text: 'الدوام'),
    ];
    return Live<EmployeeAccount>(
      on: (employeeId, TodayScope.of(context)),
      watch: () => s.employees.watchAccount(employeeId),
      builder: (context, a) {
        if (a == null) {
          return const Scaffold(
            appBar: BoxBar(title: ''),
            body: Center(child: CircularProgressIndicator()),
          );
        }
        final due = a.due;
        return DefaultTabController(
          length: tabs.length,
          child: Scaffold(
            appBar: BoxBar(
              title: a.employee.name,
              entity: true,
              strength: a.employee.archived
                  ? const Strength(
                      'سابق',
                      label: 'انتهى عمله',
                      tint: Tint.quiet,
                    )
                  : !payroll
                  ? Strength(
                      a.onShift ? 'في الدوام' : 'خارج الدوام',
                      tint: a.onShift ? Tint.info : Tint.quiet,
                    )
                  : Strength(
                      (due.isNegative ? -due : due).format(),
                      label: due.isNegative ? 'على الموظف' : 'المستحق الآن',
                      tint: due.isNegative ? Tint.bad : Tint.info,
                    ),
              actions: [
                if (payroll)
                  TextButton(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => EmployeeFormScreen(existing: a),
                      ),
                    ),
                    child: const Text('تعديل'),
                  ),
                const SizedBox(width: 8),
              ],
              bottom: tabs.length > 1 ? TabBar(tabs: tabs) : null,
            ),
            body: TabBarView(
              children: [
                if (payroll) _PayTab(a),
                if (attendance) AttendanceTab(account: a),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _PayTab extends StatefulWidget {
  const _PayTab(this.a);
  final EmployeeAccount a;

  @override
  State<_PayTab> createState() => _PayTabState();
}

class _PayTabState extends State<_PayTab> {
  bool _removed = false;

  @override
  Widget build(BuildContext context) {
    final a = widget.a;
    return ListView(
      padding: pagePadding(context),
      children: [
        _Dues(a),
        if (!a.employee.archived) ...[
          const SizedBox(height: 12),
          Row(
            children: [
              for (final (i, k) in const [
                EntryKind.advance,
                EntryKind.deduction,
                EntryKind.bonus,
              ].indexed) ...[
                if (i > 0) const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      backgroundColor: context.colors.surface,
                      padding: EdgeInsets.zero,
                    ),
                    onPressed: () => openEntry(context, a, k),
                    child: Text(k.label),
                  ),
                ),
              ],
            ],
          ),
        ],
        if (a.entries.isEmpty)
          const Shelf(
            title: 'الحركات',
            children: [
              ListTile(
                title: Text('لا حركات بعد'),
                subtitle: Text('تظهر هنا الرواتب والسلف والخصومات'),
              ),
            ],
          )
        else
          Shelf(
            title: 'الحركات',
            children: [for (final e in a.entries.reversed) _EntryRow(a, e)],
          ),
        if (a.removed.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: TextButton(
              onPressed: () => setState(() => _removed = !_removed),
              child: Text(
                _removed
                    ? 'إخفاء المحذوف'
                    : 'عرض المحذوف والمعدّل (${a.removed.length})',
              ),
            ),
          ),
        if (_removed)
          Shelf(
            margin: EdgeInsets.zero,
            children: [
              for (final e in a.removed) _EntryRow(a, e, removed: true),
            ],
          ),
      ],
    );
  }
}

/// من ماذا يتكوّن المستحق، وزر صرفه.
class _Dues extends StatelessWidget {
  const _Dues(this.a);
  final EmployeeAccount a;

  @override
  Widget build(BuildContext context) {
    final t = context.texts;
    final d = a.dues;
    final term = a.term;
    final run = d.running;
    final segments = d.whole.isEmpty
        ? const <SettlementSegment>[]
        : paySegments(a.terms, a.shifts, d.start, d.wholeEnd!);
    final payable =
        a.balance.isPositive || d.whole.isNotEmpty || d.running != null;
    return Shelf(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      divided: false,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                term == null ? 'بلا راتب مسجل' : 'الراتب ${payText(term)}',
                style: t.titleSmall,
              ),
            ),
            if (a.settled case final s?)
              Text('محسوب حتى ${dayText(s)}', style: t.bodySmall),
          ],
        ),
        const SizedBox(height: 6),
        for (final x in segments)
          if (!x.amount.isZero)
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
        if (segments.every((x) => x.amount.isZero) && a.balance.isZero)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Text(
              a.employee.archived ? 'الحساب مغلق' : 'كل المستحق مصروف',
              style: t.bodyMedium?.copyWith(color: context.appColors.muted),
            ),
          )
        else if (segments.length + (a.balance.isZero ? 0 : 1) > 1)
          InfoRow(
            a.due.isNegative ? 'على الموظف' : 'المستحق الآن',
            (a.due.isNegative ? -a.due : a.due).format(),
            bold: true,
          ),
        if (run != null) ...[
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Text(
                  run.term.payType == 'weekly'
                      ? 'الأسبوع الجاري، ينتهي ${weekdayText(d.runningEnd!)}'
                      : 'الشهر الجاري، ينتهي ${weekdayText(d.runningEnd!)}',
                  style: t.bodyMedium?.copyWith(color: context.appColors.muted),
                ),
              ),
              Text(
                '${run.days} من ${daysInclusive(run.from, d.runningEnd!)}',
                style: t.bodyMedium,
              ),
            ],
          ),
          const SizedBox(height: 8),
          BlisterStrip(
            done: run.days,
            total: daysInclusive(run.from, d.runningEnd!),
          ),
        ],
        if (!a.employee.archived && payable) ...[
          const SizedBox(height: 16),
          FilledButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => EmployeePayScreen(account: a),
              ),
            ),
            child: const Text('صرف الراتب'),
          ),
        ],
      ],
    );
  }
}

class _EntryRow extends StatelessWidget {
  const _EntryRow(this.a, this.e, {this.removed = false});
  final EmployeeAccount a;
  final PayEntry e;
  final bool removed;

  @override
  Widget build(BuildContext context) {
    final t = context.texts;
    final struck = removed
        ? TextStyle(
            decoration: TextDecoration.lineThrough,
            color: context.appColors.muted,
          )
        : null;
    return ListTile(
      onTap: () => openEntryDetails(context, a, e, removed: removed),
      title: Text(
        e.isSalary ? 'راتب ${rangeText(e.from!, e.to!)}' : e.title,
        style: struck,
      ),
      subtitle: Text(
        joinText([
          dayText(localDateOf(e.at)),
          if (e.isPaid)
            e.method == null
                ? 'من خارج الحسابات'
                : paymentMethodLabels[e.method],
          if (!e.isSalary) e.note,
          if (removed) e.edited ? 'عُدّلت' : 'حُذفت',
        ]),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(
            bidi('${e.adds ? '+' : '-'}${e.amount.format()}'),
            style: t.titleMedium?.copyWith(fontSize: 16).merge(struck),
          ),
          if (!removed)
            Text(
              'الرصيد ${bidi(e.balance.format())}',
              style: t.bodySmall?.copyWith(height: 1.3),
            ),
        ],
      ),
    );
  }
}
