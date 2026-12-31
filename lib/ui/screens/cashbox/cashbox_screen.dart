import 'package:material_ui/material_ui.dart';

import '../../theme.dart';

import '../../../app_services.dart';
import '../../../core/money.dart';
import '../../../core/payment_methods.dart';
import '../../../core/permissions.dart';
import '../../../data/repo/cashbox_service.dart';
import '../../widgets/common.dart';
import '../../widgets/method_picker.dart';
import '../../widgets/payment_dialog.dart';
import '../../widgets/period_sales_rows.dart';

enum Period {
  today('اليوم'),
  yesterday('أمس'),
  thisMonth('هذا الشهر'),
  lastMonth('الشهر الماضي');

  const Period(this.label);
  final String label;

  /// [بداية، نهاية) بالملّي ثانية، واليوم هو [n].
  (int, int) range(DateTime n) {
    final (a, b) = switch (this) {
      Period.today => (
        DateTime(n.year, n.month, n.day),
        DateTime(n.year, n.month, n.day + 1),
      ),
      Period.yesterday => (
        DateTime(n.year, n.month, n.day - 1),
        DateTime(n.year, n.month, n.day),
      ),
      Period.thisMonth => (
        DateTime(n.year, n.month),
        DateTime(n.year, n.month + 1),
      ),
      Period.lastMonth => (
        DateTime(n.year, n.month - 1),
        DateTime(n.year, n.month),
      ),
    };
    return (a.millisecondsSinceEpoch, b.millisecondsSinceEpoch);
  }
}

class CashboxScreen extends StatefulWidget {
  const CashboxScreen({super.key});

  @override
  State<CashboxScreen> createState() => _CashboxScreenState();
}

class _CashboxScreenState extends State<CashboxScreen> {
  Period _period = Period.today;

  Future<void> _operation(String kind) async {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final title = switch (kind) {
      'opening' => 'رصيد افتتاحي للصندوق',
      'deposit' => 'إيداع في الصندوق',
      _ => 'سحب من الصندوق',
    };
    final p = await askPayment(
      context,
      title: title,
      methods: const ['cash'],
      withNote: true,
      noteRequired: kind == 'withdrawal',
      noteLabel: kind == 'withdrawal' ? 'سبب السحب' : 'ملاحظة',
    );
    if (p == null || !mounted) return;
    if (!await confirmDialog(
      context,
      title: title,
      message: '$title: ${p.amount.format()}؟',
    )) {
      return;
    }
    if (!mounted) return;
    final ok = await runGuarded(
      context,
      () => s.cashbox.recordCashOperation(
        ctx,
        kind: kind,
        amount: p.amount,
        note: p.note,
      ),
    );
    if (ok && mounted) showSuccess(context, 'تم التسجيل');
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final t = Theme.of(context);
    if (!can(ctx, Permission.viewCashbox)) {
      return const EmptyState(
        icon: Icons.lock_outline,
        text: 'ليس لديك صلاحية عرض الصندوق',
      );
    }
    final (from, to) = _period.range(DateTime.parse(TodayScope.of(context)));
    final manage = can(ctx, Permission.manageCash);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        StreamBuilder<Map<String, Money>>(
          stream: s.cashbox.watchBalancesByMethod(),
          builder: (context, snap) {
            final by = snap.data ?? const {};
            final cash = by['cash'] ?? const Money.zero();
            return Card(
              color: t.colorScheme.primaryContainer,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text('رصيد الصندوق النقدي'),
                    Text(
                      cash.format(),
                      style: t.textTheme.headlineMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: cash.isNegative ? t.colorScheme.error : null,
                      ),
                    ),
                    const Divider(),
                    const Text(
                      'أرصدة الدفع الإلكتروني (صافي الوارد والصادر، منفصلة عن النقد)',
                      style: TextStyle(fontSize: 12),
                    ),
                    for (final m in electronicMethods)
                      if (by[m] != null && !by[m]!.isZero)
                        Row(
                          children: [
                            Icon(methodIcons[m], size: 18),
                            const SizedBox(width: 8),
                            Expanded(child: Text(paymentMethodLabels[m]!)),
                            Text(by[m]!.format()),
                          ],
                        ),
                  ],
                ),
              ),
            );
          },
        ),
        if (manage) ...[
          const SizedBox(height: 8),
          FutureBuilder<bool>(
            future: s.cashbox.hasOpeningBalance(),
            builder: (context, snap) => Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (snap.data == false)
                  FilledButton.icon(
                    onPressed: () async {
                      await _operation('opening');
                      if (mounted) setState(() {});
                    },
                    icon: const Icon(Icons.flag_outlined),
                    label: const Text('رصيد افتتاحي'),
                  ),
                OutlinedButton.icon(
                  onPressed: () => _operation('deposit'),
                  icon: const Icon(Icons.add),
                  label: const Text('إيداع'),
                ),
                OutlinedButton.icon(
                  onPressed: () => _operation('withdrawal'),
                  icon: const Icon(Icons.remove),
                  label: const Text('سحب'),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 16),
        SegmentedButton<Period>(
          segments: [
            for (final p in Period.values)
              ButtonSegment(value: p, label: Text(p.label)),
          ],
          selected: {_period},
          showSelectedIcon: false,
          onSelectionChanged: (v) => setState(() => _period = v.first),
        ),
        const SizedBox(height: 12),
        StreamBuilder<PeriodSummary>(
          key: ValueKey(_period),
          stream: s.cashbox.watchSummary(from, to),
          builder: (context, snap) {
            final x = snap.data;
            if (x == null) {
              return const Center(child: CircularProgressIndicator());
            }
            return SummaryCard(
              summary: x,
              showProfit: can(ctx, Permission.viewCosts),
            );
          },
        ),
        const SizedBox(height: 16),
        Text('حركات الصندوق النقدي', style: t.textTheme.titleMedium),
        const SizedBox(height: 8),
        StreamBuilder<List<CashMovement>>(
          key: ValueKey('m$_period'),
          stream: s.cashbox.watchCashMovements(from, to),
          builder: (context, snap) {
            final list = snap.data ?? const [];
            if (list.isEmpty) {
              return const Card(
                child: ListTile(title: Text('لا توجد حركات نقدية')),
              );
            }
            return Card(
              child: Column(
                children: [
                  for (final m in list)
                    ListTile(
                      dense: true,
                      leading: Icon(
                        m.signedAmount.isNegative
                            ? Icons.arrow_upward
                            : Icons.arrow_downward,
                        color: m.signedAmount.isNegative
                            ? t.colorScheme.error
                            : context.appColors.success,
                      ),
                      title: Text(m.description),
                      subtitle: Text(
                        [
                          formatDateTime(m.payment.createdAt),
                          ?m.createdByName,
                        ].join(' • '),
                      ),
                      trailing: Text(
                        m.signedAmount.format(),
                        textDirection: TextDirection.ltr,
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ],
    );
  }
}

/// ملخص الفترة مفصولًا: المبيعات، المحصّل، الآجل، المصروفات، الربح.
class SummaryCard extends StatelessWidget {
  const SummaryCard({
    super.key,
    required this.summary,
    required this.showProfit,
  });
  final PeriodSummary summary;
  final bool showProfit;

  @override
  Widget build(BuildContext context) {
    final x = summary;
    final t = Theme.of(context);
    Widget head(String s) => Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 2),
      child: Text(
        s,
        style: t.textTheme.titleSmall?.copyWith(color: t.colorScheme.primary),
      ),
    );
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            head('المبيعات'),
            ...salesCountRows(x.sales),
            if (x.sales.discounts.isPositive)
              InfoRow('الخصومات', x.sales.discounts.format()),
            InfoRow('إجمالي المبيعات', x.netSales.format(), bold: true),
            InfoRow('منها آجل (غير محصّل)', x.creditSales.format()),
            head('المبالغ المحصّلة'),
            InfoRow('مبيعات نقدًا', x.saleCash.format()),
            InfoRow('مبيعات إلكترونيًا', x.saleElectronic.format()),
            InfoRow('تحصيل ديون نقدًا', x.collectionsCash.format()),
            InfoRow('تحصيل ديون إلكترونيًا', x.collectionsElectronic.format()),
            InfoRow('إجمالي المحصّل', x.collectedTotal.format(), bold: true),
            head('المصروفات والمدفوعات'),
            InfoRow('المصروفات', x.expenses.format()),
            InfoRow('رواتب مستحقة', x.salaries.format()),
            InfoRow('مدفوع للموردين', x.purchasesPaid.format()),
            head('الصندوق النقدي في الفترة'),
            InfoRow('دخل', x.cashIn.format()),
            InfoRow('خرج', x.cashOut.format()),
            if (showProfit) ...[
              head('الأرباح'),
              InfoRow('تكلفة البضاعة المباعة', x.cogs.format()),
              InfoRow('مجمل الربح', x.grossProfit.format()),
              if (!x.damage.isZero)
                InfoRow('التالف والمنتهي', x.damage.format()),
              InfoRow(
                'صافي الربح (بعد المصروفات والرواتب والتالف)',
                x.netProfit.format(),
                bold: true,
                color: x.netProfit.isNegative ? t.colorScheme.error : null,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
