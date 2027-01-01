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
import '../purchases/purchase_detail_screen.dart';
import '../purchases/purchase_form_screen.dart';
import 'supplier_form_screen.dart';

/// صفحة المورد: المستحق له، وفاتورة شراء منه أو دفعة له، وكشف حسابه.
class SupplierDetailScreen extends StatelessWidget {
  const SupplierDetailScreen({super.key, required this.supplierId});
  final String supplierId;

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final manage = can(ctx, Permission.managePurchases);
    final db = s.db;
    void push(Widget screen) =>
        Navigator.of(context)
            .push(MaterialPageRoute<void>(builder: (_) => screen));
    return Live<(Supplier, Money, List<StatementEntry>)>(
      on: supplierId,
      watch: () => liveQuery(
        db,
        [
          db.suppliers,
          db.purchaseInvoices,
          db.purchaseInvoiceVoids,
          db.payments,
        ],
        () async => (
          await s.suppliers.get(supplierId),
          await s.suppliers.balance(supplierId),
          await s.suppliers.statement(supplierId),
        ),
      ),
      builder: (context, data) {
        if (data == null) {
          return const Scaffold(
            appBar: BoxBar(title: ''),
            body: Center(child: CircularProgressIndicator()),
          );
        }
        final (sup, balance, statement) = data;
        return Scaffold(
          appBar: BoxBar(
            entity: true,
            title: sup.name,
            strength: Strength(
              (balance.isNegative ? -balance : balance).format(),
              label: balance.isZero
                  ? 'لا حساب بينكما'
                  : balance.isNegative
                  ? 'لك عنده'
                  : 'المستحق له',
            ),
            actions: [
              if (manage)
                TextButton(
                  onPressed: () => push(SupplierFormScreen(existing: sup)),
                  child: const Text('تعديل'),
                ),
            ],
          ),
          bottomNavigationBar: manage
              ? BottomAction(
                  child: Row(
                    children: [
                      Expanded(
                        child: FilledButton(
                          onPressed: () =>
                              push(PurchaseFormScreen(supplierId: sup.id)),
                          child: const Text('فاتورة شراء'),
                        ),
                      ),
                      if (balance.isPositive) ...[
                        const SizedBox(width: 10),
                        Expanded(
                          child: MoneyButton(
                            label: 'تسجيل دفعة',
                            onPressed: () => _pay(context, sup, balance),
                          ),
                        ),
                      ],
                    ],
                  ),
                )
              : null,
          body: ListView(
            padding: pagePadding(context),
            children: [
              if (sup.phone != null || sup.address != null || sup.notes != null)
                Shelf(
                  margin: const EdgeInsets.only(top: 12),
                  divided: false,
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                  children: [
                    if (sup.phone != null) InfoRow('الهاتف', sup.phone!),
                    if (sup.address != null) InfoRow('العنوان', sup.address!),
                    if (sup.notes != null) InfoRow('ملاحظات', sup.notes!),
                  ],
                ),
              StatementList(
                entries: statement,
                onTap: (e) {
                  if (e.kind == 'purchase' || e.kind == 'void') {
                    push(PurchaseDetailScreen(invoiceId: e.sourceId!));
                    return;
                  }
                  openStatementPayment(
                    context,
                    e,
                    party: sup.name,
                    // دفعة داخل فاتورة تتغير بتعديل الفاتورة.
                    remove: e.own && can(ctx, Permission.reversePayments)
                        ? (why) =>
                              s.suppliers.reversePayment(ctx, e.sourceId!, why)
                        : null,
                  );
                },
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _pay(BuildContext context, Supplier sup, Money due) async {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    // المعرّف يُحجز قبل الحفظ: الضغط المزدوج لا يكرر الدفعة.
    final id = newId();
    final p = await askPayment(
      context,
      title: 'دفعة إلى ${sup.name}',
      action: 'دفع',
      due: due,
      dueLabel: 'المستحق له',
      prefill: true,
      incoming: false,
    );
    if (p == null || !context.mounted) return;
    final ok = await runGuarded(
      context,
      () => s.suppliers.recordPayment(
        ctx,
        id: id,
        supplierId: sup.id,
        amount: p.amount,
        method: p.method,
        note: p.note,
      ),
    );
    if (ok && context.mounted) {
      showSuccess(context, 'سُجلت دفعة ${p.amount.format()}');
    }
  }
}
