import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../core/ids.dart';
import '../../../core/money.dart';
import '../../../core/payment_methods.dart';
import '../../../core/permissions.dart';
import '../../../data/db/database.dart';
import '../../../data/repo/statement.dart';
import '../../widgets/common.dart';
import '../../widgets/live.dart';
import '../../widgets/payment_dialog.dart';
import '../../widgets/statement_list.dart';
import 'customer_form_screen.dart';

class CustomerDetailScreen extends StatelessWidget {
  const CustomerDetailScreen({super.key, required this.customerId});
  final String customerId;

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final db = s.db;
    final t = Theme.of(context);
    return StreamBuilder<(Customer, Money, List<StatementEntry>)>(
      stream: liveQuery(
        db,
        [db.customers, db.salesInvoices, db.salesInvoiceVoids, db.payments],
        () async => (
          await s.customers.get(customerId),
          await s.customers.balance(customerId),
          await s.customers.statement(customerId),
        ),
      ),
      builder: (context, snap) {
        final data = snap.data;
        if (data == null) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }
        final (c, balance, statement) = data;
        return Scaffold(
          appBar: AppBar(
            title: Text(c.name),
            actions: [
              IconButton(
                icon: const Icon(Icons.edit_outlined),
                tooltip: 'تعديل',
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => CustomerFormScreen(existing: c),
                  ),
                ),
              ),
            ],
          ),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      InfoRow(
                        'الدين المتبقي',
                        balance.format(),
                        bold: true,
                        color: balance.isPositive ? t.colorScheme.error : null,
                      ),
                      if (c.creditLimit != null)
                        InfoRow('سقف الدين', Money(c.creditLimit!).format()),
                      if (c.phone != null) InfoRow('الهاتف', c.phone!),
                      if (c.notes != null) InfoRow('ملاحظات', c.notes!),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed:
                    balance.isPositive && can(ctx, Permission.collectDebts)
                    ? () => _collect(context, c, balance)
                    : null,
                icon: const Icon(Icons.payments_outlined),
                label: const Text('تحصيل دفعة'),
              ),
              const SizedBox(height: 16),
              Text('كشف الحساب', style: t.textTheme.titleMedium),
              const SizedBox(height: 8),
              StatementList(
                entries: statement,
                debitColor: t.colorScheme.error,
                onReverse: can(ctx, Permission.reversePayments)
                    ? (e) => _reverse(context, e)
                    : null,
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _collect(BuildContext context, Customer c, Money due) async {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    // المعرّف يُحجز قبل الحفظ: الضغط المزدوج لا يكرر الدفعة.
    final id = newId();
    final p = await askPayment(
      context,
      title: 'تحصيل من ${c.name}',
      due: due,
      dueLabel: 'الدين المتبقي',
      prefillDue: false,
    );
    if (p == null || !context.mounted) return;
    var confirmed = false;
    if (electronicMethods.contains(p.method)) {
      confirmed = await confirmElectronicPayment(
        context,
        method: p.method,
        amount: p.amount,
      );
      if (!confirmed) return;
    } else if (!await confirmDialog(
      context,
      title: 'تأكيد التحصيل',
      message: 'استلام ${p.amount.format()} نقدًا من ${c.name}؟',
      confirm: 'استلمت المبلغ',
    )) {
      return;
    }
    if (!context.mounted) return;
    final ok = await runGuarded(
      context,
      () => s.customers.recordCollection(
        ctx,
        id: id,
        customerId: c.id,
        amount: p.amount,
        method: p.method,
        note: p.note,
        electronicConfirmed: confirmed,
      ),
    );
    if (ok && context.mounted) showSuccess(context, 'تم تسجيل الدفعة');
  }

  Future<void> _reverse(BuildContext context, StatementEntry e) async {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final why = await askText(
      context,
      title: 'عكس دفعة ${e.credit.format()}',
      label: 'سبب العكس (يبقى السجل الأصلي محفوظًا)',
      confirm: 'عكس الدفعة',
    );
    if (why == null || !context.mounted) return;
    final ok = await runGuarded(
      context,
      () => s.customers.reverseCollection(ctx, e.sourceId!, why),
    );
    if (ok && context.mounted) showSuccess(context, 'تم عكس الدفعة');
  }
}
