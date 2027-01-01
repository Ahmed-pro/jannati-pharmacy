import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../core/dates.dart';
import '../../../core/money.dart';
import '../../../core/payment_methods.dart';
import '../../../core/permissions.dart';
import '../../../data/repo/expenses_service.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/live.dart';
import 'expense_form_screen.dart';

/// مصروفات شهر: مجموعها، وكم لكل تصنيف، وكل مصروف يُفتح لتعديله أو حذفه.
class ExpensesScreen extends StatefulWidget {
  const ExpensesScreen({super.key});

  @override
  State<ExpensesScreen> createState() => _ExpensesScreenState();
}

class _ExpensesScreenState extends State<ExpensesScreen> {
  /// أول يوم في الشهر المعروض، أو null للشهر الحالي.
  String? _picked;

  void _add() => Navigator.of(context)
      .push(MaterialPageRoute<void>(builder: (_) => const ExpenseFormScreen()));

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    if (!can(ctx, Permission.manageExpenses)) {
      return const Scaffold(
        appBar: BoxBar(title: 'المصروفات'),
        body: EmptyState(
          icon: Icons.lock_outline,
          text: 'المصروفات غير متاحة لحسابك',
          hint: 'صاحب الصيدلية يقدر يفتحها لك من الإعدادات، المستخدمون',
        ),
      );
    }
    final now = monthStart(TodayScope.of(context));
    final month = _picked ?? now;
    final end = monthEnd(month);
    return Live<List<ExpenseView>>(
      on: month,
      watch: () => s.expenses.watchBetween(month, end),
      builder: (context, all) {
        final list = [
          for (final x in all ?? const <ExpenseView>[])
            if (!x.reversed) x,
        ];
        final by = <String, Money>{};
        for (final x in list) {
          by[x.categoryName] =
              (by[x.categoryName] ?? const Money.zero()) +
              Money(x.expense.amount);
        }
        final cats = by.entries.toList()
          ..sort((a, b) => b.value.compareTo(a.value));
        final total = by.values.fold(const Money.zero(), (a, b) => a + b);
        return Scaffold(
          appBar: BoxBar(
            title: 'المصروفات',
            strength: Strength(
              all == null ? '—' : total.format(),
              label: month == now ? 'هذا الشهر' : 'في ${monthText(month)}',
            ),
          ),
          floatingActionButton: FloatingActionButton.extended(
            onPressed: _add,
            icon: const Icon(Icons.add),
            label: const Text('مصروف جديد'),
          ),
          body: ListView(
            padding: pagePadding(context, top: 12, bottom: 96),
            children: [
              Shelf(
                margin: EdgeInsets.zero,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                children: [
                  PeriodBar(
                    unit: 'الشهر',
                    label: monthText(month),
                    onPrevious: () =>
                        setState(() => _picked = addMonths(month, -1)),
                    onNext: month.compareTo(now) < 0
                        ? () => setState(() {
                            final next = addMonths(month, 1);
                            _picked = next == now ? null : next;
                          })
                        : null,
                  ),
                ],
              ),
              if (all == null)
                const Padding(
                  padding: EdgeInsets.all(32),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (list.isEmpty)
                EmptyState(
                  icon: Icons.receipt_long_outlined,
                  text: 'لا مصروفات في ${monthText(month)}',
                  hint: 'سجّل الإيجار والكهرباء وغيرها ليظهر الربح الصحيح',
                )
              else ...[
                if (cats.length > 1)
                  Shelf(
                    title: 'حسب التصنيف',
                    divided: false,
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                    children: [
                      for (final e in cats) InfoRow(e.key, e.value.format()),
                    ],
                  ),
                Shelf(
                  title: 'كل المصروفات',
                  children: [for (final x in list) _row(x)],
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _row(ExpenseView x) => ListTile(
    title: Text(x.categoryName),
    subtitle: Text(
      joinText([dayText(x.expense.expenseDate), x.expense.description]),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    ),
    trailing: Text(
      Money(x.expense.amount).format(),
      style: context.texts.titleSmall,
    ),
    onTap: () => openExpense(context, x),
  );
}

/// تفاصيل مصروف، ومنها تعديله أو حذفه.
Future<void> openExpense(BuildContext context, ExpenseView x) {
  final s = AppScope.of(context);
  final fix = can(SessionScope.of(context), Permission.reversePayments);
  final e = x.expense;
  return showSheet<void>(
    context,
    title: '${x.categoryName} ${Money(e.amount).format()}',
    subtitle: e.description,
    builder: (sheet) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InfoRow('التاريخ', fullDayText(e.expenseDate)),
        InfoRow('دُفع من', paymentMethodLabels[x.method] ?? 'غير معروف'),
        if (x.createdByName != null) InfoRow('سجّله', x.createdByName!),
        if (fix) ...[
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: FilledButton(
                  onPressed: () {
                    Navigator.pop(sheet);
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => ExpenseFormScreen(existing: x),
                      ),
                    );
                  },
                  child: const Text('تعديل'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(54),
                    foregroundColor: sheet.colors.error,
                  ),
                  onPressed: () async {
                    final why = await askReason(
                      sheet,
                      title: 'حذف المصروف',
                      message: 'لا يُحسب بعدها في أي يوم، ويرجع مبلغه لمكانه',
                      reasons: const ['مبلغ خاطئ', 'سُجل مرتين'],
                      confirm: 'حذف المصروف',
                    );
                    if (why == null || !sheet.mounted) return;
                    final ok = await runGuarded(
                      sheet,
                      () => s.expenses.reverse(
                        SessionScope.of(context),
                        e.id,
                        why,
                      ),
                    );
                    if (!ok || !sheet.mounted) return;
                    Navigator.pop(sheet);
                    showSuccess(context, 'حُذف المصروف');
                  },
                  child: const Text('حذف'),
                ),
              ),
            ],
          ),
        ],
      ],
    ),
  );
}
