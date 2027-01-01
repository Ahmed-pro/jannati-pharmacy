import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../core/ids.dart';
import '../../../core/money.dart';
import '../../../core/permissions.dart';
import '../../../data/db/database.dart';
import '../../../data/repo/statement.dart';
import '../../widgets/common.dart';
import '../../widgets/live.dart';
import '../../widgets/payment_dialog.dart';
import '../../widgets/statement_list.dart';
import '../sales/invoice_detail_screen.dart';
import 'customer_form_screen.dart';

/// صفحة الزبون: ما عليه، وتسجيل دفعته، وكشف حسابه.
class CustomerDetailScreen extends StatelessWidget {
  const CustomerDetailScreen({super.key, required this.customerId});
  final String customerId;

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final db = s.db;
    return Live<(Customer, Money, List<StatementEntry>)>(
      on: customerId,
      watch: () => liveQuery(
        db,
        [
          db.customers,
          db.salesInvoices,
          db.salesInvoiceVoids,
          db.payments,
          db.auditLog,
        ],
        () async => (
          await s.customers.get(customerId),
          await s.customers.balance(customerId),
          await s.customers.statement(customerId),
        ),
      ),
      builder: (context, data) {
        if (data == null) {
          return const Scaffold(
            appBar: BoxBar(title: ''),
            body: Center(child: CircularProgressIndicator()),
          );
        }
        final (c, balance, statement) = data;
        final collect = balance.isPositive && can(ctx, Permission.collectDebts);
        return Scaffold(
          appBar: BoxBar(
            entity: true,
            title: c.name,
            strength: Strength(
              (balance.isNegative ? -balance : balance).format(),
              label: balance.isZero
                  ? 'لا دين عليه'
                  : balance.isNegative
                  ? 'رصيد له عندك'
                  : 'الدين عليه',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => CustomerFormScreen(existing: c),
                  ),
                ),
                child: const Text('تعديل'),
              ),
            ],
          ),
          bottomNavigationBar: collect
              ? BottomAction(
                  child: MoneyButton(
                    label: 'تسجيل دفعة',
                    onPressed: () => _collect(context, c, balance),
                  ),
                )
              : null,
          body: ListView(
            padding: pagePadding(context),
            children: [
              if (c.phone != null || c.creditLimit != null || c.notes != null)
                Shelf(
                  margin: const EdgeInsets.only(top: 12),
                  divided: false,
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                  children: [
                    if (c.phone != null) InfoRow('الهاتف', c.phone!),
                    if (c.creditLimit != null)
                      InfoRow('سقف الدين', Money(c.creditLimit!).format()),
                    if (c.notes != null) InfoRow('ملاحظات', c.notes!),
                  ],
                ),
              StatementList(
                entries: statement,
                onTap: (e) => _open(context, c, e),
              ),
            ],
          ),
        );
      },
    );
  }

  void _open(BuildContext context, Customer c, StatementEntry e) {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    if (e.kind != 'collection') {
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => InvoiceDetailScreen(invoiceId: e.sourceId!),
        ),
      );
      return;
    }
    openStatementPayment(
      context,
      e,
      party: c.name,
      remove: can(ctx, Permission.reversePayments)
          ? (why) => s.customers.reverseCollection(ctx, e.sourceId!, why)
          : null,
    );
  }

  Future<void> _collect(BuildContext context, Customer c, Money due) async {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    // المعرّف يُحجز قبل الحفظ: الضغط المزدوج لا يكرر الدفعة.
    final id = newId();
    final p = await askPayment(
      context,
      title: 'دفعة من ${c.name}',
      action: 'تسجيل دفعة',
      due: due,
      dueLabel: 'الدين',
    );
    if (p == null || !context.mounted) return;
    final ok = await runGuarded(
      context,
      () => s.customers.recordCollection(
        ctx,
        id: id,
        customerId: c.id,
        amount: p.amount,
        method: p.method,
        note: p.note,
        electronicConfirmed: p.confirmed,
      ),
    );
    if (ok && context.mounted) {
      showSuccess(context, 'سُجلت دفعة ${p.amount.format()}');
    }
  }
}
