import 'package:material_ui/material_ui.dart';

import '../../theme.dart';

import '../../../app_services.dart';
import '../../../core/permissions.dart';
import '../../../data/repo/employees_service.dart';
import '../../widgets/common.dart';
import 'employee_detail_screen.dart';
import 'employee_form_screen.dart';

class EmployeesScreen extends StatelessWidget {
  const EmployeesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final t = Theme.of(context);
    TodayScope.of(context); // الأجر الساري يُقرأ من جديد كل يوم.
    final payroll = can(ctx, Permission.managePayroll);
    final attendance = can(ctx, Permission.manageAttendance);
    if (!attendance && !payroll) {
      return const EmptyState(
        icon: Icons.lock_outline,
        text: 'ليس لديك صلاحية الموظفين',
      );
    }
    return Scaffold(
      floatingActionButton: payroll
          ? FloatingActionButton.extended(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const EmployeeFormScreen()),
              ),
              icon: const Icon(Icons.person_add_alt),
              label: const Text('موظف جديد'),
            )
          : null,
      body: StreamBuilder<List<EmployeeSummary>>(
        stream: s.employees.watchAll(),
        builder: (context, snap) {
          final list = snap.data;
          if (list == null) {
            return const Center(child: CircularProgressIndicator());
          }
          if (list.isEmpty) {
            return const EmptyState(
              icon: Icons.badge_outlined,
              text: 'لا يوجد موظفون',
            );
          }
          return ListView.separated(
            padding: const EdgeInsets.only(bottom: 88, top: 8),
            itemCount: list.length,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (_, i) {
              final x = list[i];
              return ListTile(
                leading: CircleAvatar(
                  backgroundColor: x.onShift
                      ? context.appColors.successContainer
                      : t.colorScheme.surfaceContainerHighest,
                  child: Icon(
                    x.onShift ? Icons.login : Icons.person,
                    color: x.onShift ? context.appColors.success : null,
                  ),
                ),
                title: Text(x.employee.name),
                subtitle: Text(
                  [
                    if (x.payType != null)
                      '${payTypeLabels[x.payType]}: ${x.rate.format()} ${payTypeUnit[x.payType]}',
                    if (x.onShift) 'في الدوام الآن',
                  ].join(' · '),
                ),
                trailing: payroll
                    ? Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          const Text(
                            'المستحق له',
                            style: TextStyle(fontSize: 12),
                          ),
                          Text(
                            x.balance.format(),
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: x.balance.isNegative
                                  ? t.colorScheme.error
                                  : null,
                            ),
                          ),
                        ],
                      )
                    : null,
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) =>
                        EmployeeDetailScreen(employeeId: x.employee.id),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
