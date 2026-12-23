import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../core/money.dart';
import '../../../core/units.dart';
import '../../../core/permissions.dart';
import '../../../data/repo/purchases_service.dart';
import '../../../data/repo/user_names.dart';
import '../../widgets/common.dart';

class PurchaseDetailScreen extends StatelessWidget {
  const PurchaseDetailScreen({super.key, required this.invoiceId});
  final String invoiceId;

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    return StreamBuilder<PurchaseSummary>(
      stream: s.purchases.watchOne(invoiceId),
      builder: (context, snap) {
        final p = snap.data;
        if (p == null) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }
        return Scaffold(
          appBar: AppBar(title: const Text('فاتورة شراء')),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (p.voided)
                Card(
                  color: Theme.of(context).colorScheme.errorContainer,
                  child: ListTile(
                    leading: const Icon(Icons.block),
                    title: const Text('هذه الفاتورة ملغاة'),
                    subtitle: Text(
                      'أُعيدت الكميات وعُكست الدفعات بقيود موثقة'
                      '${p.voidedByName == null ? '' : '\nألغاها: ${p.voidedByName}'}',
                    ),
                  ),
                ),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      InfoRow('المورد', p.supplierName, bold: true),
                      InfoRow('التاريخ', p.invoice.invoiceDate),
                      if (p.invoice.supplierInvoiceNo != null)
                        InfoRow(
                          'رقم فاتورة المورد',
                          p.invoice.supplierInvoiceNo!,
                        ),
                      InfoRow('الإجمالي', p.total.format(), bold: true),
                      InfoRow('المدفوع', p.paid.format()),
                      if (p.invoice.note != null)
                        InfoRow('الدفع باسم', p.invoice.note!),
                      if (!p.voided)
                        InfoRow('المتبقي', p.remaining.format(), bold: true),
                      InfoRow('أُدخلت في', formatDateTime(p.invoice.createdAt)),
                      InfoRow('أدخلها', p.createdByName ?? unknownUser),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              FutureBuilder<List<PurchaseLineView>>(
                future: s.purchases.lines(invoiceId),
                builder: (context, snap) => Card(
                  child: Column(
                    children: [
                      for (final l in snap.data ?? const <PurchaseLineView>[])
                        ListTile(
                          title: Text(l.medicineName),
                          subtitle: Text(
                            'تشغيلة ${l.batchNo} • صلاحية ${l.expiry}',
                          ),
                          trailing: Text(
                            '${baseQtyLabel(l.line.qty, l.unit, l.packUnits)} × ${Money(l.line.unitCost).format()}\n'
                            '${Money(l.line.lineTotal).format()}',
                            textAlign: TextAlign.end,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              if (!p.voided && can(ctx, Permission.voidInvoices)) ...[
                const SizedBox(height: 16),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Theme.of(context).colorScheme.error,
                  ),
                  onPressed: () => _void(context),
                  icon: const Icon(Icons.block),
                  label: const Text('إلغاء الفاتورة'),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Future<void> _void(BuildContext context) async {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final reason = await askText(
      context,
      title: 'إلغاء فاتورة الشراء',
      label: 'سبب الإلغاء',
      confirm: 'متابعة',
    );
    if (reason == null || !context.mounted) return;
    if (!await confirmDialog(
      context,
      title: 'تأكيد الإلغاء',
      message:
          'ستُعاد كميات الفاتورة من المخزون وتُعكس دفعاتها. '
          'الفاتورة الأصلية تبقى محفوظة. متابعة؟',
      confirm: 'إلغاء الفاتورة',
      danger: true,
    )) {
      return;
    }
    if (!context.mounted) return;
    final ok = await runGuarded(
      context,
      () => s.purchases.voidInvoice(ctx, invoiceId, reason),
    );
    if (ok && context.mounted) showSuccess(context, 'تم إلغاء الفاتورة');
  }
}
