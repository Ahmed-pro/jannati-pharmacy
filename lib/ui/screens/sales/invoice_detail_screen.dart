import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../core/money.dart';
import '../../../core/payment_methods.dart';
import '../../../core/permissions.dart';
import '../../../data/db/database.dart';
import '../../../data/repo/cart.dart';
import '../../../data/repo/sales_service.dart';
import '../../../data/repo/user_names.dart';
import '../../widgets/common.dart';
import '../../widgets/method_picker.dart';
import '../../widgets/print_actions.dart';
import 'pos_screen.dart';

class InvoiceDetailScreen extends StatelessWidget {
  const InvoiceDetailScreen({super.key, required this.invoiceId});
  final String invoiceId;

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final showCost = can(ctx, Permission.viewCosts);
    return StreamBuilder<InvoiceSummary>(
      stream: s.sales.watchOne(invoiceId),
      builder: (context, snap) {
        final inv = snap.data;
        if (inv == null) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }
        final i = inv.invoice;
        if (inv.edited) return _OpenLatest(invoiceId);
        return Scaffold(
          appBar: AppBar(
            title: Text('فاتورة ${i.invoiceNo}'),
            actions: [
              IconButton(
                tooltip: 'مشاركة PDF',
                icon: const Icon(Icons.picture_as_pdf_outlined),
                onPressed: () =>
                    shareInvoicePdf(context, invoiceId, i.invoiceNo),
              ),
              IconButton(
                tooltip: 'طباعة',
                icon: const Icon(Icons.print_outlined),
                onPressed: () => printInvoice(context, invoiceId),
              ),
            ],
          ),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (inv.voided)
                FutureBuilder<SalesInvoiceVoid?>(
                  future: s.sales.voidOf(invoiceId),
                  builder: (context, v) => Card(
                    color: Theme.of(context).colorScheme.errorContainer,
                    child: ListTile(
                      leading: const Icon(Icons.block),
                      title: Text(
                        inv.deleted
                            ? 'هذه الفاتورة محذوفة'
                            : 'هذه الفاتورة ملغاة',
                      ),
                      subtitle: Text(
                        v.data == null || inv.deleted
                            ? ''
                            : 'السبب: ${v.data!.reason}\n'
                                  'ألغاها: ${inv.voidedByName ?? unknownUser}'
                                  ' • ${formatDateTime(v.data!.createdAt)}',
                      ),
                    ),
                  ),
                ),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      InfoRow('التاريخ', formatDateTime(i.createdAt)),
                      InfoRow('البائع', inv.sellerName ?? unknownUser),
                      FutureBuilder<InvoiceEdit?>(
                        future: s.sales.editOf(invoiceId),
                        builder: (context, e) => e.data == null
                            ? const SizedBox.shrink()
                            : InfoRow(
                                'آخر تعديل',
                                '${e.data!.byName ?? unknownUser}'
                                    ' • ${formatDateTime(e.data!.at)}',
                              ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        child: Row(
                          children: [
                            const Expanded(
                              child: Text(
                                'طريقة الدفع',
                                style: TextStyle(fontSize: 15),
                              ),
                            ),
                            MethodBadge(i.paymentMethod),
                          ],
                        ),
                      ),
                      if (i.note != null) InfoRow('صاحب الدفعة', i.note!),
                      if (inv.customerName != null)
                        InfoRow('الزبون', inv.customerName!),
                      InfoRow('المجموع', Money(i.subtotal).format()),
                      if (i.discount > 0)
                        InfoRow('الخصم', Money(i.discount).format()),
                      InfoRow('الإجمالي', inv.total.format(), bold: true),
                      if (i.paymentMethod == 'credit')
                        const InfoRow('المحصّل عند البيع', 'لا شيء (آجل)')
                      else
                        InfoRow('المحصّل', inv.paid.format()),
                      if (showCost && !inv.voided) ...[
                        InfoRow('تكلفة البضاعة', inv.cost.format()),
                        InfoRow('الربح', inv.profit.format()),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              FutureBuilder<List<InvoiceLineView>>(
                future: s.sales.lines(invoiceId),
                builder: (context, snap) => Card(
                  child: Column(
                    children: [
                      for (final l in snap.data ?? const <InvoiceLineView>[])
                        ListTile(
                          title: Text(l.medicineName),
                          subtitle: Text(
                            'تشغيلة ${l.batchNo} • صلاحية ${l.expiry}',
                          ),
                          trailing: Text(
                            '${l.qtyAndPrice}\n'
                            '${Money(l.line.lineTotal).format()}',
                            textAlign: TextAlign.end,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              if (!inv.voided && can(ctx, Permission.voidInvoices)) ...[
                const SizedBox(height: 16),
                if (can(ctx, Permission.sell)) ...[
                  FilledButton.icon(
                    onPressed: () => _edit(context, i),
                    icon: const Icon(Icons.edit_outlined),
                    label: const Text('تعديل الفاتورة'),
                  ),
                  const SizedBox(height: 8),
                ],
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Theme.of(context).colorScheme.error,
                  ),
                  onPressed: () => _void(context, inv),
                  icon: const Icon(Icons.block),
                  label: const Text('إلغاء الفاتورة'),
                ),
              ],
              if (!inv.deleted && can(ctx, Permission.voidInvoices)) ...[
                const SizedBox(height: 8),
                TextButton.icon(
                  style: TextButton.styleFrom(
                    foregroundColor: Theme.of(context).colorScheme.error,
                  ),
                  onPressed: () => _delete(context, inv),
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('حذف الفاتورة نهائيًا'),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Future<void> _edit(BuildContext context, SalesInvoice inv) async {
    final s = AppScope.of(context);
    Cart? cart;
    if (!await runGuarded(
          context,
          () async => cart = await s.sales.editCart(inv.id),
        ) ||
        !context.mounted) {
      return;
    }
    final saved = await Navigator.of(context).push<SaleResult>(
      MaterialPageRoute(
        builder: (_) => SaleEntryScreen(
          title: 'تعديل ${inv.invoiceNo}',
          cart: cart!,
          editing: inv,
        ),
      ),
    );
    cart!.dispose();
    if (saved == null || !context.mounted) return;
    showSuccess(context, 'تم حفظ التعديل – فاتورة رقم ${saved.invoiceNo}');
    await Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => InvoiceDetailScreen(invoiceId: saved.invoiceId),
      ),
    );
  }

  Future<void> _void(BuildContext context, InvoiceSummary inv) async {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final reason = await askText(
      context,
      title: 'إلغاء الفاتورة ${inv.invoice.invoiceNo}',
      label: 'سبب الإلغاء',
      confirm: 'متابعة',
    );
    if (reason == null || !context.mounted) return;
    final refund = inv.invoice.paymentMethod == 'credit'
        ? 'سيُشطب الدين من حساب الزبون.'
        : 'سيُسجل رد ${inv.paid.format()} (${paymentMethodLabels[inv.invoice.paymentMethod]}).';
    if (!await confirmDialog(
      context,
      title: 'تأكيد الإلغاء',
      message: 'ستُعاد الكميات للمخزون. $refund\nالفاتورة الأصلية تبقى محفوظة.',
      confirm: 'إلغاء الفاتورة',
      danger: true,
    )) {
      return;
    }
    if (!context.mounted) return;
    final ok = await runGuarded(
      context,
      () => s.sales.voidInvoice(ctx, invoiceId, reason),
    );
    if (ok && context.mounted) showSuccess(context, 'تم إلغاء الفاتورة');
  }

  Future<void> _delete(BuildContext context, InvoiceSummary inv) async {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final back = inv.voided
        ? ''
        : 'ستُعاد الكميات للمخزون. '
              '${inv.invoice.paymentMethod == 'credit' ? 'ويُشطب الدين من حساب الزبون. ' : 'ويُخصم ${inv.paid.format()} (${paymentMethodLabels[inv.invoice.paymentMethod]}). '}';
    if (!await confirmDialog(
      context,
      title: 'حذف الفاتورة',
      message:
          '$backلن تظهر الفاتورة في القوائم ولا التقارير، ولا يمكن استرجاعها.',
      confirm: 'حذف',
      danger: true,
    )) {
      return;
    }
    if (!context.mounted) return;
    final ok = await runGuarded(
      context,
      () => s.sales.deleteInvoice(ctx, invoiceId),
    );
    if (!ok || !context.mounted) return;
    showSuccess(context, 'تم حذف الفاتورة');
    Navigator.pop(context);
  }
}

/// فاتورة عُدّلت: تُفتح آخر نسخة منها مباشرة بدل القديمة.
class _OpenLatest extends StatefulWidget {
  const _OpenLatest(this.invoiceId);
  final String invoiceId;

  @override
  State<_OpenLatest> createState() => _OpenLatestState();
}

class _OpenLatestState extends State<_OpenLatest> {
  bool _missing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final id = await AppScope.of(context).sales
          .latestVersion(widget.invoiceId);
      if (!mounted) return;
      if (id == widget.invoiceId) {
        setState(() => _missing = true);
        return;
      }
      // قد تكون شاشة التعديل مفتوحة فوقها، وهي تفتح النسخة الجديدة بنفسها.
      if (ModalRoute.of(context)?.isCurrent ?? false) {
        await Navigator.of(context).pushReplacement(
          MaterialPageRoute<void>(
            builder: (_) => InvoiceDetailScreen(invoiceId: id),
          ),
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(),
    body: _missing
        ? const EmptyState(
            icon: Icons.sync,
            text:
                'عُدّلت هذه الفاتورة على جهاز آخر، والنسخة الجديدة لم تصل بعد',
          )
        : const Center(child: CircularProgressIndicator()),
  );
}
