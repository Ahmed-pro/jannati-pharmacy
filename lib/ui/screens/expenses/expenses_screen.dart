import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../core/dates.dart';
import '../../../core/money.dart';
import '../../../core/payment_methods.dart';
import '../../../core/permissions.dart';
import '../../../data/repo/expenses_service.dart';
import '../../widgets/common.dart';
import 'expense_form_screen.dart';

class ExpensesScreen extends StatefulWidget {
  const ExpensesScreen({super.key});

  @override
  State<ExpensesScreen> createState() => _ExpensesScreenState();
}

class _ExpensesScreenState extends State<ExpensesScreen> {
  /// 0 = هذا الشهر، 1 = الشهر الماضي.
  int _month = 0;

  (String, String) _range() {
    final today = TodayScope.of(context);
    final start = _month == 0
        ? monthStart(today)
        : monthStart(addDays(monthStart(today), -1));
    return (start, monthEnd(start));
  }

  Future<void> _reverse(ExpenseView x) async {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final why = await askText(
      context,
      title: 'عكس مصروف ${Money(x.expense.amount).format()}',
      label: 'سبب العكس (يبقى السجل الأصلي محفوظًا)',
      confirm: 'عكس المصروف',
    );
    if (why == null || !mounted) return;
    final ok = await runGuarded(
      context,
      () => s.expenses.reverse(ctx, x.expense.id, why),
    );
    if (ok && mounted) showSuccess(context, 'تم عكس المصروف');
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final t = Theme.of(context);
    if (!can(ctx, Permission.manageExpenses)) {
      return const EmptyState(
        icon: Icons.lock_outline,
        text: 'ليس لديك صلاحية المصروفات',
      );
    }
    final (from, to) = _range();
    final canReverse = can(ctx, Permission.reversePayments);
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => Navigator.of(context)
            .push(MaterialPageRoute(builder: (_) => const ExpenseFormScreen())),
        icon: const Icon(Icons.add),
        label: const Text('مصروف جديد'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 88),
        children: [
          SegmentedButton<int>(
            segments: const [
              ButtonSegment(value: 0, label: Text('هذا الشهر')),
              ButtonSegment(value: 1, label: Text('الشهر الماضي')),
            ],
            selected: {_month},
            showSelectedIcon: false,
            onSelectionChanged: (v) => setState(() => _month = v.first),
          ),
          const SizedBox(height: 12),
          StreamBuilder<Map<String, Money>>(
            key: ValueKey('t$_month'),
            stream: s.expenses.watchTotalsByCategory(from, to),
            builder: (context, snap) {
              final m = snap.data ?? const {};
              final total = m.values.fold(const Money.zero(), (a, b) => a + b);
              return Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      InfoRow('إجمالي المصروفات', total.format(), bold: true),
                      for (final e in m.entries)
                        InfoRow(e.key, e.value.format()),
                    ],
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 12),
          StreamBuilder<List<ExpenseView>>(
            key: ValueKey('l$_month'),
            stream: s.expenses.watchBetween(from, to),
            builder: (context, snap) {
              final list = snap.data;
              if (list == null) {
                return const Center(child: CircularProgressIndicator());
              }
              if (list.isEmpty) {
                return const EmptyState(
                  icon: Icons.receipt_long_outlined,
                  text: 'لا توجد مصروفات في هذه الفترة',
                );
              }
              return Card(
                child: Column(
                  children: [
                    for (final x in list)
                      ListTile(
                        title: Text(
                          [
                            x.categoryName,
                            if (x.expense.description != null)
                              x.expense.description!,
                          ].join(' – '),
                          style: x.reversed
                              ? const TextStyle(
                                  decoration: TextDecoration.lineThrough,
                                )
                              : null,
                        ),
                        subtitle: Text(
                          '${x.expense.expenseDate} · '
                          '${paymentMethodLabels[x.method] ?? ''}'
                          '${x.createdByName == null ? '' : ' · ${x.createdByName}'}'
                          '${x.reversed ? ' · معكوس' : ''}',
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              Money(x.expense.amount).format(),
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                color: x.reversed ? t.disabledColor : null,
                              ),
                            ),
                            if (canReverse && !x.reversed)
                              IconButton(
                                tooltip: 'عكس',
                                icon: const Icon(Icons.undo, size: 20),
                                onPressed: () => _reverse(x),
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}
