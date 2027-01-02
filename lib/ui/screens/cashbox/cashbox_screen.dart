import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../core/dates.dart';
import '../../../core/money.dart';
import '../../../core/payment_methods.dart';
import '../../../core/permissions.dart';
import '../../../data/repo/cashbox_service.dart';
import '../../../data/repo/record_marks.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/live.dart';
import '../../widgets/method_picker.dart';
import '../../widgets/payment_dialog.dart';
import '../../widgets/period_picker.dart';
import '../../widgets/period_sales_rows.dart';
import '../customers/customer_detail_screen.dart';
import '../employees/employees_screen.dart' show openEmployee;
import '../purchases/purchase_detail_screen.dart';
import '../sales/invoice_detail_screen.dart';
import '../suppliers/supplier_detail_screen.dart';

/// الصندوق: النقد الآن، والإيداع والسحب، وملخص الفترة وحركاتها.
class CashboxScreen extends StatefulWidget {
  const CashboxScreen({super.key});

  @override
  State<CashboxScreen> createState() => _CashboxScreenState();
}

class _CashboxScreenState extends State<CashboxScreen> {
  PeriodChoice _period = const PeriodChoice(Preset.today);

  Future<void> _operation(String kind) async {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final (title, action, done) = switch (kind) {
      'opening' => (
        'كم في الصندوق الآن؟',
        'تسجيل الرصيد الافتتاحي',
        'سُجل الرصيد الافتتاحي',
      ),
      'deposit' => ('إيداع في الصندوق', 'إيداع', 'سُجل الإيداع'),
      _ => ('سحب من الصندوق', 'سحب', 'سُجل السحب'),
    };
    final p = await askPayment(
      context,
      title: title,
      action: action,
      withMethod: false,
      reasons: kind == 'withdrawal'
          ? const ['سحب شخصي', 'إيداع في البنك', 'فكّة']
          : const [],
    );
    if (p == null || !mounted) return;
    final ok = await runGuarded(
      context,
      () => s.cashbox.recordCashOperation(
        ctx,
        kind: kind,
        amount: p.amount,
        note: p.note,
      ),
    );
    if (ok && mounted) showSuccess(context, '$done ${p.amount.format()}');
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    if (!can(ctx, Permission.viewCashbox)) {
      return const Scaffold(
        appBar: BoxBar(title: 'الصندوق'),
        body: EmptyState(
          icon: Icons.lock_outline,
          text: 'الصندوق غير متاح لحسابك',
          hint: 'صاحب الصيدلية يقدر يفتحه لك من الإعدادات، المستخدمون',
        ),
      );
    }
    final today = TodayScope.of(context);
    final period = _period.on(today);
    final (from, to) = (period.fromMs, period.toMs);
    final manage = can(ctx, Permission.manageCash);
    return Live<(Map<String, Money>, bool)>(
      watch: () => liveQuery(
        s.db,
        [s.db.payments],
        () async => (
          await s.cashbox.watchBalancesByMethod().first,
          await s.cashbox.hasOpeningBalance(),
        ),
      ),
      builder: (context, data) {
        final cash = data?.$1['cash'] ?? const Money.zero();
        final electronic = [
          for (final m in electronicMethods)
            if (data?.$1[m] case final v? when !v.isZero) (m, v),
        ];
        return Scaffold(
          appBar: BoxBar(
            title: 'الصندوق',
            strength: Strength(
              data == null ? '—' : cash.format(),
              label: 'نقد في الصندوق',
              tint: cash.isNegative ? Tint.bad : Tint.info,
            ),
          ),
          body: ListView(
            padding: pagePadding(context, top: 12),
            children: [
              if (manage) ...[
                if (data?.$2 == false)
                  _Opening(onTap: () => _operation('opening')),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => _operation('deposit'),
                        child: const Text('إيداع'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => _operation('withdrawal'),
                        child: const Text('سحب'),
                      ),
                    ),
                  ],
                ),
              ],
              if (electronic.isNotEmpty)
                Shelf(
                  title: 'حسابات الدفع الإلكتروني',
                  divided: false,
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                  children: [
                    for (final (m, v) in electronic)
                      InfoRow(
                        paymentMethodLabels[m]!,
                        v.format(),
                        swatch: methodColor(context, m),
                      ),
                  ],
                ),
              const SizedBox(height: 22),
              PeriodPicker(
                value: _period,
                onChanged: (v) => setState(() => _period = v),
              ),
              Live<PeriodSummary>(
                on: (from, to),
                watch: () => s.cashbox.watchSummary(from, to),
                builder: (context, x) => x == null
                    ? const Padding(
                        padding: EdgeInsets.all(32),
                        child: Center(child: CircularProgressIndicator()),
                      )
                    : SummaryShelf(
                        summary: x,
                        showProfit: can(ctx, Permission.viewCosts),
                      ),
              ),
              Live<List<CashMovement>>(
                on: (from, to),
                watch: () => s.cashbox.watchCashMovements(from, to),
                builder: (context, list) => Shelf(
                  title: 'حركات النقد',
                  children: [
                    if (list != null && list.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(18),
                        child: Text(
                          'لا حركات نقدية في هذه الفترة',
                          style: context.texts.bodyMedium?.copyWith(
                            color: context.appColors.muted,
                          ),
                        ),
                      ),
                    for (final m in list ?? const <CashMovement>[])
                      ListTile(
                        title: Text(
                          m.description,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          joinText([
                            if (!period.isSingleDay)
                              dayText(localDateOf(m.payment.createdAt)),
                            timeText(m.payment.createdAt),
                            m.createdByName,
                          ]),
                        ),
                        trailing: Text(
                          bidi(
                            m.signedAmount.isNegative
                                ? m.signedAmount.format()
                                : '+${m.signedAmount.format()}',
                          ),
                          style: context.texts.titleSmall,
                        ),
                        onTap: () => _openMovement(context, m),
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
}

/// أول مرة: كم في الصندوق قبل أن يبدأ التطبيق بالحساب.
class _Opening extends StatelessWidget {
  const _Opening({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Shelf(
      margin: EdgeInsets.zero,
      children: [
        AttentionRow(
          icon: Icons.flag_outlined,
          tint: Tint.info,
          text: 'سجّل الرصيد الافتتاحي',
          hint: 'عُدّ النقد الموجود الآن واكتبه مرة واحدة ليصح الحساب',
          onTap: onTap,
        ),
      ],
    ),
  );
}

/// مصدر الحركة: فاتورتها أو صفحة صاحبها. حركة الصندوق نفسها تُفتح للحذف.
void _openMovement(BuildContext context, CashMovement m) {
  final ctx = SessionScope.of(context);
  final p = m.payment;
  void push(Widget screen) =>
      Navigator.of(context)
          .push(MaterialPageRoute<void>(builder: (_) => screen));
  final id = p.sourceId;
  final buys = can(ctx, Permission.managePurchases);
  switch (p.sourceTable) {
    case 'sales_invoices' when id != null:
      push(InvoiceDetailScreen(invoiceId: id));
    case 'purchase_invoices' when id != null && buys:
      push(PurchaseDetailScreen(invoiceId: id));
    case 'customers' when id != null:
      push(CustomerDetailScreen(customerId: id));
    case 'suppliers' when id != null && buys:
      push(SupplierDetailScreen(supplierId: id));
    case 'employee_ledger'
        when p.partyId != null && can(ctx, Permission.managePayroll):
      openEmployee(context, p.partyId!);
    default:
      _movementSheet(context, m);
  }
}

Future<void> _movementSheet(BuildContext context, CashMovement m) {
  final s = AppScope.of(context);
  final ctx = SessionScope.of(context);
  final p = m.payment;
  final own = p.sourceTable == null && loosePayments.contains(p.purpose);
  return showSheet<void>(
    context,
    title: '${purposeLabels[p.purpose] ?? ''} ${Money(p.amount).format()}',
    builder: (sheet) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InfoRow('التاريخ', dateTimeText(p.createdAt)),
        if (m.createdByName != null) InfoRow('سجّلها', m.createdByName!),
        if (p.note != null) InfoRow('ملاحظة', p.note!),
        if (own && can(ctx, Permission.manageCash)) ...[
          const SizedBox(height: 14),
          OutlinedButton(
            style: OutlinedButton.styleFrom(
              foregroundColor: sheet.colors.error,
            ),
            onPressed: () async {
              final why = await askReason(
                sheet,
                title: 'حذف الحركة',
                message: 'لا تُحسب بعدها في أي يوم',
                reasons: const ['مبلغ خاطئ', 'سُجلت مرتين'],
                confirm: 'حذف الحركة',
              );
              if (why == null || !sheet.mounted) return;
              final ok = await runGuarded(
                sheet,
                () => s.cashbox.removeCashOperation(ctx, p.id, why),
              );
              if (!ok || !sheet.mounted) return;
              Navigator.pop(sheet);
              showSuccess(context, 'حُذفت الحركة');
            },
            child: const Text('حذف الحركة'),
          ),
        ],
      ],
    ),
  );
}

/// ملخص الفترة مفصولًا: المبيعات، المحصّل، المدفوع، النقد، الربح. السطر الذي
/// قيمته صفر لا يظهر.
class SummaryShelf extends StatelessWidget {
  const SummaryShelf({
    super.key,
    required this.summary,
    required this.showProfit,
  });
  final PeriodSummary summary;
  final bool showProfit;

  @override
  Widget build(BuildContext context) {
    final x = summary;
    Widget group(String title, List<Widget> rows) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              title,
              style: context.texts.titleSmall?.copyWith(
                color: context.colors.primary,
              ),
            ),
          ),
          ...rows,
        ],
      ),
    );
    List<Widget> some(Map<String, Money> rows) => [
      for (final e in rows.entries)
        if (!e.value.isZero) InfoRow(e.key, e.value.format()),
    ];
    final paid = some({
      'المصروفات': x.expenses,
      'رواتب الموظفين': x.salaries,
      'للموردين': x.purchasesPaid,
    });
    return Shelf(
      margin: const EdgeInsets.only(top: 14),
      children: [
        group('المبيعات', [
          ...salesCountRows(x.sales),
          ...some({
            'الخصومات': x.sales.discounts,
            'منها بالدين': x.creditSales,
          }),
          InfoRow('إجمالي المبيعات', x.netSales.format(), bold: true),
        ]),
        group('ما وصل من الزبائن', [
          ...some({
            'مبيعات نقدًا': x.saleCash,
            'مبيعات إلكترونيًا': x.saleElectronic,
            'دفعات ديون نقدًا': x.collectionsCash,
            'دفعات ديون إلكترونيًا': x.collectionsElectronic,
          }),
          InfoRow('إجمالي المقبوض', x.collectedTotal.format(), bold: true),
        ]),
        if (paid.isNotEmpty) group('ما دُفع واستُحق', paid),
        group('النقد في الصندوق', [
          InfoRow('دخل', x.cashIn.format()),
          InfoRow('خرج', x.cashOut.format()),
        ]),
        if (showProfit)
          group('الربح', [
            InfoRow('تكلفة ما بيع', x.cogs.format()),
            InfoRow('ربح البيع', x.grossProfit.format()),
            ...some({'تالف ومنتهي الصلاحية': x.damage}),
            InfoRow(
              'صافي الربح',
              x.netProfit.format(),
              hint: 'بعد المصروفات والرواتب والتالف',
              bold: true,
              color: x.netProfit.isNegative ? context.colors.error : null,
            ),
          ]),
      ],
    );
  }
}
