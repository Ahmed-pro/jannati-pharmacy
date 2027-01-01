import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../core/money.dart';
import '../../../core/payment_methods.dart';
import '../../../core/permissions.dart';
import '../../../core/units.dart';
import '../../../data/db/database.dart';
import '../../../data/repo/purchases_service.dart';
import '../../../data/repo/user_names.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/live.dart';
import 'purchase_form_screen.dart';

/// فاتورة شراء محفوظة: ما فيها، وما دُفع منها، وتعديلها أو إلغاؤها.
class PurchaseDetailScreen extends StatelessWidget {
  const PurchaseDetailScreen({super.key, required this.invoiceId});
  final String invoiceId;

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final cancel = can(ctx, Permission.voidInvoices);
    final edit = cancel && can(ctx, Permission.managePurchases);
    return Live<(PurchaseSummary, List<PurchaseLineView>, Payment?)>(
      on: invoiceId,
      watch: () => s.purchases
          .watchOne(invoiceId)
          .asyncMap(
            (p) async => (
              p,
              await s.purchases.lines(invoiceId),
              await s.purchases.paymentOf(invoiceId),
            ),
          ),
      builder: (context, data) {
        if (data == null) {
          return const Scaffold(
            appBar: BoxBar(title: ''),
            body: Center(child: CircularProgressIndicator()),
          );
        }
        final (p, lines, payment) = data;
        final inv = p.invoice;
        return Scaffold(
          appBar: BoxBar(
            entity: true,
            title: p.supplierName,
            strength: Strength(
              p.total.format(),
              tint: p.voided ? Tint.bad : Tint.info,
              label: p.edited
                  ? 'نسخة قديمة قبل التعديل'
                  : p.voided
                  ? 'فاتورة ملغاة'
                  : 'فاتورة ${fullDayText(inv.invoiceDate)}',
            ),
          ),
          bottomNavigationBar: !p.voided && edit
              ? BottomAction(
                  child: FilledButton(
                    onPressed: () => _edit(context, p, payment),
                    child: const Text('تعديل الفاتورة'),
                  ),
                )
              : null,
          body: ListView(
            padding: pagePadding(context),
            children: [
              if (p.voided)
                Padding(
                  padding: const EdgeInsets.only(top: 14),
                  child: Text(
                    joinText([
                      p.edited
                          ? 'حلّت محلها نسخة معدّلة، وهذه للمراجعة فقط'
                          : 'رجعت كمياتها ودفعاتها، ولا تُحسب في أي يوم',
                      if (p.voidedByName != null)
                        p.edited
                            ? 'عدّلها ${p.voidedByName}'
                            : 'ألغاها ${p.voidedByName}',
                    ]),
                    style: context.texts.bodyMedium,
                  ),
                ),
              Shelf(
                margin: const EdgeInsets.only(top: 14),
                divided: false,
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                children: [
                  if (inv.supplierInvoiceNo != null)
                    InfoRow('رقم فاتورة المورد', inv.supplierInvoiceNo!),
                  InfoRow(
                    'دُفع وقت الشراء',
                    p.paid.format(),
                    hint: payment == null || p.paid.isZero
                        ? null
                        : 'من ${paymentMethodLabels[payment.method]}',
                  ),
                  if (p.remaining.isPositive)
                    InfoRow('سُجل على الحساب', p.remaining.format()),
                  if (inv.note != null) InfoRow('ملاحظة', inv.note!),
                  InfoRow(
                    'أدخلها',
                    joinText([
                      p.createdByName ?? unknownUser,
                      dateTimeText(inv.createdAt),
                    ]),
                  ),
                ],
              ),
              Shelf(
                title: 'الأدوية',
                children: [
                  for (final l in lines)
                    ListTile(
                      title: Text(bidi(l.medicineName)),
                      subtitle: Text(
                        '${baseQtyLabel(l.line.qty, l.unit, l.packUnits)}'
                        ' بسعر ${Money(l.line.unitCost).format()}'
                        '\n${batchText(l.batchNo, l.expiry)}',
                      ),
                      trailing: Text(
                        Money(l.line.lineTotal).format(),
                        style: context.texts.titleSmall,
                      ),
                    ),
                ],
              ),
              if (!p.voided && cancel) ...[
                const SizedBox(height: 18),
                DangerButton('إلغاء الفاتورة', onPressed: () => _void(context)),
              ],
            ],
          ),
        );
      },
    );
  }

  /// بعد الحفظ تُفتح النسخة المعدّلة مكان هذه الشاشة.
  Future<void> _edit(
    BuildContext context,
    PurchaseSummary p,
    Payment? payment,
  ) async {
    final s = AppScope.of(context);
    late PurchaseEdit edit;
    if (!await runGuarded(context, () async {
      edit = PurchaseEdit(
        summary: p,
        lines: await s.purchases.editLines(invoiceId),
        payment: payment,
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
    final reason = await askReason(
      context,
      title: 'إلغاء فاتورة الشراء',
      message: 'تنقص كمياتها من المخزون وترجع دفعتها. لا يمكن التراجع بعدها.',
      reasons: const ['سُجلت بالخطأ', 'سُجلت مرتين', 'رجعت البضاعة للمورد'],
      confirm: 'إلغاء الفاتورة',
    );
    if (reason == null || !context.mounted) return;
    final ok = await runGuarded(
      context,
      () => s.purchases.voidInvoice(ctx, invoiceId, reason),
    );
    if (ok && context.mounted) showSuccess(context, 'أُلغيت الفاتورة');
  }
}
