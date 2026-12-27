import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../core/money.dart';
import '../../../core/units.dart';
import '../../../core/permissions.dart';
import '../../../data/repo/purchases_service.dart';
import '../../../data/repo/user_names.dart';
import '../../widgets/common.dart';
import 'purchase_form_screen.dart';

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
                    title: Text(
                      p.edited ? 'نسخة قبل التعديل' : 'هذه الفاتورة ملغاة',
                    ),
                    subtitle: Text(
                      p.edited
                          ? 'حلّت محلها النسخة المعدّلة'
                                '${p.voidedByName == null ? '' : '\nعدّلها: ${p.voidedByName}'}'
                          : 'أُعيدت الكميات وعُكست الدفعات بقيود موثقة'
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
                if (can(ctx, Permission.managePurchases)) ...[
                  FilledButton.icon(
                    onPressed: () => _edit(context, p),
                    icon: const Icon(Icons.edit_outlined),
                    label: const Text('تعديل الفاتورة'),
                  ),
                  const SizedBox(height: 12),
                ],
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

  /// بعد الحفظ تُفتح النسخة المعدّلة مكان هذه الشاشة.
  Future<void> _edit(BuildContext context, PurchaseSummary p) async {
    final s = AppScope.of(context);
    late PurchaseEdit edit;
    if (!await runGuarded(context, () async {
      edit = PurchaseEdit(
        summary: p,
        lines: await s.purchases.editLines(invoiceId),
        payment: await s.purchases.paymentOf(invoiceId),
      );
    })) {
      return;
    }
    if (!context.mounted) return;
    final id = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => PurchaseFormScreen(edit: edit)),
    );
    if (id == null || !context.mounted) return;
    await Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => PurchaseDetailScreen(invoiceId: id),
      ),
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
