import 'package:drift/drift.dart' show TableUpdateQuery;
import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../core/money.dart';
import '../../../core/payment_methods.dart';
import '../../../core/permissions.dart';
import '../../../data/db/database.dart';
import '../../../data/repo/suppliers_repo.dart';
import '../../widgets/common.dart';
import '../../widgets/method_picker.dart';
import '../../widgets/payer_dialog.dart';
import '../purchases/purchase_form_screen.dart';
import 'supplier_form_screen.dart';

class SupplierDetailScreen extends StatelessWidget {
  const SupplierDetailScreen({super.key, required this.supplierId});
  final String supplierId;

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final manage = can(ctx, Permission.managePurchases);
    final db = s.db;
    final changes = db
        .tableUpdates(
          TableUpdateQuery.onAllTables([
            db.suppliers,
            db.purchaseInvoices,
            db.purchaseInvoiceVoids,
            db.payments,
          ]),
        )
        .map((_) => null);

    Stream<T> live<T>(Future<T> Function() load) async* {
      yield await load();
      await for (final _ in changes) {
        yield await load();
      }
    }

    return StreamBuilder<(Supplier, Money, List<StatementEntry>)>(
      stream: live(
        () async => (
          await s.suppliers.get(supplierId),
          await s.suppliers.balance(supplierId),
          await s.suppliers.statement(supplierId),
        ),
      ),
      builder: (context, snap) {
        final data = snap.data;
        if (data == null) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }
        final (sup, balance, statement) = data;
        return Scaffold(
          appBar: AppBar(
            title: Text(sup.name),
            actions: [
              if (manage)
                IconButton(
                  icon: const Icon(Icons.edit_outlined),
                  tooltip: 'تعديل',
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => SupplierFormScreen(existing: sup),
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
                        'المستحق للمورد',
                        balance.format(),
                        bold: true,
                        color: balance.isPositive
                            ? Theme.of(context).colorScheme.error
                            : null,
                      ),
                      if (sup.phone != null) InfoRow('الهاتف', sup.phone!),
                      if (sup.address != null) InfoRow('العنوان', sup.address!),
                      if (sup.notes != null) InfoRow('ملاحظات', sup.notes!),
                    ],
                  ),
                ),
              ),
              if (manage) ...[
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) =>
                                PurchaseFormScreen(supplierId: sup.id),
                          ),
                        ),
                        icon: const Icon(Icons.add_shopping_cart),
                        label: const Text('فاتورة شراء'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: balance.isPositive
                            ? () => _pay(context, sup, balance)
                            : null,
                        icon: const Icon(Icons.payments_outlined),
                        label: const Text('تسجيل دفعة'),
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 16),
              Text(
                'كشف الحساب',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              if (statement.isEmpty)
                const Card(child: ListTile(title: Text('لا توجد حركات')))
              else
                Card(
                  child: Column(
                    children: [
                      for (final e in statement.reversed)
                        ListTile(
                          dense: true,
                          title: Text(e.description),
                          subtitle: Text(formatDateTime(e.at)),
                          trailing: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(
                                e.debit.isPositive
                                    ? '+${e.debit.format()}'
                                    : '-${e.credit.format()}',
                                textDirection: TextDirection.ltr,
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              Text(
                                'الرصيد: ${e.balance.format()}',
                                style: const TextStyle(fontSize: 12),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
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
    final result = await showDialog<(Money, String, String?)>(
      context: context,
      builder: (_) => _PaymentDialog(due: due),
    );
    if (result == null || !context.mounted) return;
    final (amount, method, note) = result;
    if (!await confirmDialog(
      context,
      title: 'تأكيد الدفعة',
      message:
          'دفع ${amount.format()} للمورد ${sup.name} '
          '(${paymentMethodLabels[method]})؟',
    )) {
      return;
    }
    if (!context.mounted) return;
    final ok = await runGuarded(
      context,
      () => s.suppliers.recordPayment(
        ctx,
        supplierId: sup.id,
        amount: amount,
        method: method,
        note: note,
      ),
    );
    if (ok && context.mounted) showSuccess(context, 'تم تسجيل الدفعة');
  }
}

class _PaymentDialog extends StatefulWidget {
  const _PaymentDialog({required this.due});
  final Money due;

  @override
  State<_PaymentDialog> createState() => _PaymentDialogState();
}

class _PaymentDialogState extends State<_PaymentDialog> {
  final _form = GlobalKey<FormState>();
  late final _amount = TextEditingController(text: widget.due.toPlainString());
  String _method = 'cash';
  PayerInfo? _payer;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('دفعة للمورد'),
      content: Form(
        key: _form,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('المستحق: ${widget.due.format()}'),
              const SizedBox(height: 12),
              MoneyField(
                controller: _amount,
                label: 'المبلغ',
                allowZero: false,
              ),
              const SizedBox(height: 12),
              MethodPicker(
                methods: paidMethods,
                selected: _method,
                onChanged: (m) => setState(() => _method = m),
                payer: _payer,
                onPayer: (p) => setState(() => _payer = p),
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
          style: FilledButton.styleFrom(minimumSize: const Size(100, 44)),
          onPressed: () {
            if (!_form.currentState!.validate()) return;
            Navigator.pop(context, (
              Money.parse(_amount.text),
              _method,
              _payer?.text,
            ));
          },
          child: const Text('متابعة'),
        ),
      ],
    );
  }
}
