import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../core/money.dart';
import '../../../core/payment_methods.dart';
import '../../../core/permissions.dart';
import '../../../data/db/database.dart';
import '../../../data/repo/cart.dart';
import '../../../data/repo/sales_service.dart';
import '../../../data/repo/user_names.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/live.dart';
import '../../widgets/method_picker.dart';
import '../../widgets/print_actions.dart';
import 'pos_screen.dart';

typedef _Loaded = ({
  InvoiceSummary inv,
  List<InvoiceLineView> lines,
  SalesInvoiceVoid? cancel,
  InvoiceEdit? edit,
});

/// فاتورة بيع: ما بيع فيها، وكيف دُفعت، وطباعتها وتعديلها وإلغاؤها.
class InvoiceDetailScreen extends StatelessWidget {
  const InvoiceDetailScreen({super.key, required this.invoiceId});
  final String invoiceId;

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final fix = can(ctx, Permission.voidInvoices);
    return Live<_Loaded>(
      on: invoiceId,
      watch: () => s.sales
          .watchOne(invoiceId)
          .asyncMap(
            (inv) async => (
              inv: inv,
              lines: await s.sales.lines(invoiceId),
              cancel: await s.sales.voidOf(invoiceId),
              edit: await s.sales.editOf(invoiceId),
            ),
          ),
      builder: (context, data) {
        if (data == null) {
          return const Scaffold(
            appBar: BoxBar(title: ''),
            body: Center(child: CircularProgressIndicator()),
          );
        }
        final inv = data.inv;
        final i = inv.invoice;
        if (inv.edited) return _OpenLatest(invoiceId);
        return Scaffold(
          appBar: BoxBar(
            entity: true,
            title: 'فاتورة ${i.invoiceNo}',
            strength: Strength(
              inv.total.format(),
              tint: inv.voided ? Tint.bad : Tint.info,
              label: inv.deleted
                  ? 'محذوفة'
                  : inv.voided
                  ? 'ملغاة'
                  : dateTimeText(i.createdAt),
            ),
            actions: [
              IconButton(
                tooltip: 'مشاركة PDF',
                icon: const Icon(Icons.ios_share),
                onPressed: () =>
                    shareInvoicePdf(context, invoiceId, i.invoiceNo),
              ),
              IconButton(
                tooltip: 'طباعة',
                icon: const Icon(Icons.print_outlined),
                onPressed: () => printInvoice(context, invoiceId),
              ),
              const SizedBox(width: 4),
            ],
          ),
          bottomNavigationBar: !inv.voided && fix && can(ctx, Permission.sell)
              ? BottomAction(
                  child: FilledButton(
                    onPressed: () => _edit(context, i),
                    child: const Text('تعديل الفاتورة'),
                  ),
                )
              : null,
          body: ListView(
            padding: pagePadding(context),
            children: [
              if (inv.voided)
                Shelf(
                  title: inv.deleted ? 'فاتورة محذوفة' : 'فاتورة ملغاة',
                  divided: false,
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                  children: [
                    Text(
                      'رجعت كمياتها ومبلغها، ولا تُحسب في أي يوم',
                      style: context.texts.bodyMedium,
                    ),
                    if (data.cancel case final v? when !inv.deleted) ...[
                      InfoRow('السبب', v.reason),
                      InfoRow(
                        'ألغاها',
                        joinText([
                          inv.voidedByName ?? unknownUser,
                          dateTimeText(v.createdAt),
                        ]),
                      ),
                    ],
                  ],
                ),
              Shelf(
                margin: const EdgeInsets.only(top: 14),
                children: [for (final l in data.lines) _line(context, l)],
              ),
              _Payment(
                data: data,
                showCost: can(ctx, Permission.viewCosts) && !inv.voided,
              ),
              if (fix && !inv.deleted) ...[
                const SizedBox(height: 18),
                if (!inv.voided)
                  DangerButton(
                    'إلغاء الفاتورة',
                    onPressed: () => _void(context, inv),
                  ),
                DangerButton(
                  'حذف الفاتورة نهائيًا',
                  onPressed: () => _delete(context, inv),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _line(BuildContext context, InvoiceLineView l) => ListTile(
    title: Text(bidi(l.medicineName)),
    subtitle: Text('${l.qtyAndPrice}\n${batchText(l.batchNo, l.expiry)}'),
    trailing: Text(
      Money(l.line.lineTotal).format(),
      style: context.texts.titleSmall,
    ),
  );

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
    showSuccess(context, 'حُفظ تعديل الفاتورة رقم ${saved.invoiceNo}');
    await Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => InvoiceDetailScreen(invoiceId: saved.invoiceId),
      ),
    );
  }

  /// ما يرجع مع إلغاء الفاتورة أو حذفها.
  String _back(InvoiceSummary inv) {
    final method = inv.invoice.paymentMethod;
    return method == 'credit'
        ? 'ترجع كمياتها للمخزون، ويُشطب دينها عن الزبون.'
        : 'ترجع كمياتها للمخزون، وينقص ${inv.paid.format()} من '
              '${paymentMethodLabels[method]}.';
  }

  Future<void> _void(BuildContext context, InvoiceSummary inv) async {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final reason = await askReason(
      context,
      title: 'إلغاء الفاتورة ${inv.invoice.invoiceNo}',
      message: '${_back(inv)} تبقى في القائمة ومكتوب عليها ملغاة.',
      reasons: const ['رجّع الزبون الدواء', 'سُجلت بالخطأ', 'سُجلت مرتين'],
      confirm: 'إلغاء الفاتورة',
    );
    if (reason == null || !context.mounted) return;
    final ok = await runGuarded(
      context,
      () => s.sales.voidInvoice(ctx, invoiceId, reason),
    );
    if (ok && context.mounted) showSuccess(context, 'أُلغيت الفاتورة');
  }

  Future<void> _delete(BuildContext context, InvoiceSummary inv) async {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    if (!await confirmDialog(
      context,
      title: 'حذف الفاتورة نهائيًا',
      message:
          '${inv.voided ? '' : '${_back(inv)}\n'}'
          'لن تظهر في القوائم ولا في التقارير، ولا يمكن استرجاعها.',
      confirm: 'حذف الفاتورة',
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
    showSuccess(context, 'حُذفت الفاتورة');
    Navigator.pop(context);
  }
}

/// كيف دُفعت الفاتورة، ومن باعها.
class _Payment extends StatelessWidget {
  const _Payment({required this.data, required this.showCost});
  final _Loaded data;
  final bool showCost;

  @override
  Widget build(BuildContext context) {
    final inv = data.inv;
    final i = inv.invoice;
    final credit = i.paymentMethod == 'credit';
    final edit = data.edit;
    return Shelf(
      children: [
        _group([
          if (i.discount > 0) ...[
            InfoRow('المجموع', Money(i.subtotal).format()),
            InfoRow('الخصم', Money(i.discount).format()),
          ],
          InfoRow('الإجمالي', inv.total.format(), bold: true),
          InfoRow(
            'طريقة الدفع',
            paymentMethodLabels[i.paymentMethod] ?? i.paymentMethod,
            swatch: methodColor(context, i.paymentMethod),
          ),
          if (inv.customerName != null) InfoRow('الزبون', inv.customerName!),
          if (i.note != null)
            InfoRow(credit ? 'ملاحظة' : 'صاحب الدفعة', i.note!),
        ]),
        if (showCost)
          _group([
            InfoRow('تكلفة الأدوية', inv.cost.format()),
            InfoRow(
              'الربح',
              inv.profit.format(),
              bold: true,
              color: inv.profit.isNegative ? context.colors.error : null,
            ),
          ]),
        _group([
          InfoRow('التاريخ', dateTimeText(i.createdAt)),
          InfoRow('البائع', inv.sellerName ?? unknownUser),
          if (edit != null)
            InfoRow(
              'آخر تعديل',
              joinText([edit.byName ?? unknownUser, dateTimeText(edit.at)]),
            ),
        ]),
      ],
    );
  }

  Widget _group(List<Widget> rows) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
    child: Column(children: rows),
  );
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
    appBar: const BoxBar(title: 'فاتورة'),
    body: _missing
        ? const EmptyState(
            icon: Icons.sync,
            text: 'عُدّلت هذه الفاتورة على جهاز آخر',
            hint: 'النسخة الجديدة لم تصل بعد. تظهر بعد المزامنة.',
          )
        : const Center(child: CircularProgressIndicator()),
  );
}
