import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../core/dates.dart';
import '../../../core/payment_methods.dart';
import '../../../core/permissions.dart';
import '../../../core/plural.dart';
import '../../../data/repo/cart.dart';
import '../../../data/repo/period_sales.dart';
import '../../../data/repo/sales_service.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/date_field.dart';
import '../../widgets/live.dart';
import '../../widgets/method_picker.dart';
import '../../widgets/search_scaffold.dart';
import 'invoice_detail_screen.dart';
import 'pos_screen.dart';

/// فواتير البيع يومًا بيوم. البحث في كل الأيام.
class SalesHistoryScreen extends StatefulWidget {
  const SalesHistoryScreen({super.key});

  @override
  State<SalesHistoryScreen> createState() => _SalesHistoryScreenState();
}

class _SalesHistoryScreenState extends State<SalesHistoryScreen> {
  /// اليوم المعروض، أو null لليوم الحالي.
  String? _picked;

  /// طريقة الدفع المعروضة، أو null للكل.
  String? _method;

  /// تسجيل فاتورة لليوم المعروض.
  Future<void> _addOld(String day) async {
    final cart = Cart()..soldOn = day;
    final saved = await Navigator.of(context).push<SaleResult>(
      MaterialPageRoute(
        builder: (_) => SaleEntryScreen(title: 'فاتورة قديمة', cart: cart),
      ),
    );
    cart.dispose();
    if (saved == null || !mounted) return;
    showSuccess(context, 'سُجلت فاتورة رقم ${saved.invoiceNo}');
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final today = TodayScope.of(context);
    final day = _picked ?? today;
    final (from, to) = dayRangeMs(DateTime.parse(day));
    void show(String d) => setState(() => _picked = d == today ? null : d);

    final bar = PeriodBar(
      unit: 'اليوم',
      label: day == today ? 'اليوم، ${dateText(day)}' : fullDayText(day),
      onTap: () async {
        final d = await pickDay(
          context,
          day,
          title: 'فواتير أي يوم؟',
          last: DateTime.now(),
        );
        if (d != null) show(d);
      },
      onPrevious: () => show(addDays(day, -1)),
      onNext: day == today ? null : () => show(addDays(day, 1)),
    );

    return Live<PeriodSales>(
      on: day,
      watch: () => s.sales.watchSummary(from, to),
      builder: (context, sum) => SearchScaffold(
        title: 'فواتير البيع',
        strength: Strength(
          sum == null ? '—' : sum.total.format(),
          label: sum == null || sum.count == 0
              ? nearDayText(day)
              : joinText([nearDayText(day), invoicesText(sum.count)]),
        ),
        hint: 'ابحث بالدواء أو رقم الفاتورة أو الزبون',
        floatingActionButton:
            day != today &&
                can(ctx, Permission.sell) &&
                can(ctx, Permission.voidInvoices)
            ? FloatingActionButton.extended(
                onPressed: () => _addOld(day),
                icon: const Icon(Icons.add),
                label: const Text('فاتورة بهذا التاريخ'),
              )
            : null,
        builder: (context, query) => Live<List<InvoiceSummary>>(
          on: (day, query),
          watch: () => s.sales.watchBetween(from, to, query: query),
          builder: (context, all) {
            final searching = query.isNotEmpty;
            // الطرق الموجودة في القائمة فقط، فلا تُعرض كبسولة بلا فواتير.
            final used = [
              for (final m in saleMethods)
                if (all != null && all.any((x) => x.invoice.paymentMethod == m))
                  m,
            ];
            final method = used.contains(_method) ? _method : null;
            final list = [
              for (final x in all ?? const <InvoiceSummary>[])
                if (method == null || x.invoice.paymentMethod == method) x,
            ];
            return ShelfListView(
              bottom: 96,
              top: [
                if (!searching) _DayCard(bar: bar, sum: sum),
                if (used.length > 1)
                  Padding(
                    padding: const EdgeInsets.only(top: 14),
                    child: ChoiceRow<String?>(
                      options: {
                        null: 'الكل',
                        for (final m in used) m: paymentMethodLabels[m]!,
                      },
                      selected: method,
                      onChanged: (m) => setState(() => _method = m),
                    ),
                  ),
                if (all != null && list.isEmpty)
                  EmptyState(
                    icon: searching
                        ? Icons.search_off
                        : Icons.receipt_long_outlined,
                    text: searching ? 'لا فاتورة بهذا البحث' : 'لا فواتير',
                    hint: searching
                        ? 'البحث في كل الأيام. جرّب جزءًا من الاسم'
                        : null,
                  )
                else
                  const SizedBox(height: 14),
              ],
              count: list.length,
              row: (i) => _InvoiceRow(list[i], withDate: searching),
            );
          },
        ),
      ),
    );
  }
}

/// اليوم المعروض، ومبيعاته مقسومة حسب طريقة الدفع.
class _DayCard extends StatelessWidget {
  const _DayCard({required this.bar, required this.sum});
  final Widget bar;
  final PeriodSales? sum;

  @override
  Widget build(BuildContext context) {
    final parts = methodParts(context, sum?.byMethod ?? const {});
    final voided = sum?.voided ?? 0;
    final off = sum?.discounts;
    return Shelf(
      margin: EdgeInsets.zero,
      children: [
        Padding(padding: const EdgeInsets.all(4), child: bar),
        if (parts.isNotEmpty || voided > 0)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (parts.isNotEmpty) ...[
                  CapsuleMeter(parts: parts),
                  const SizedBox(height: 12),
                  MeterLegend(parts),
                ],
                if (voided > 0 || (off != null && off.isPositive))
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      joinText([
                        if (off != null && off.isPositive)
                          'خصومات ${off.format()}',
                        if (voided > 0)
                          '${invoicesText(voided)} ملغاة (غير محسوبة)',
                      ]),
                      style: context.texts.bodySmall,
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

class _InvoiceRow extends StatelessWidget {
  const _InvoiceRow(this.x, {required this.withDate});
  final InvoiceSummary x;

  /// نتائج البحث من أيام مختلفة.
  final bool withDate;

  @override
  Widget build(BuildContext context) {
    final inv = x.invoice;
    final t = context.texts;
    return ListTile(
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => InvoiceDetailScreen(invoiceId: inv.id),
        ),
      ),
      title: Text(
        x.items.isEmpty ? 'بلا أدوية' : x.items,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            joinText([
              withDate ? dateTimeText(inv.createdAt) : timeText(inv.createdAt),
              x.customerName,
              inv.note,
              x.sellerName,
            ]),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 4),
          MethodBadge(inv.paymentMethod),
        ],
      ),
      trailing: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(
            x.total.format(),
            style: t.titleSmall?.copyWith(
              decoration: x.voided ? TextDecoration.lineThrough : null,
            ),
          ),
          const SizedBox(height: 2),
          if (x.voided)
            const Tag('ملغاة', tint: Tint.bad)
          else
            Text(
              inv.invoiceNo,
              textDirection: TextDirection.ltr,
              textAlign: TextAlign.right,
              style: t.bodySmall,
            ),
        ],
      ),
    );
  }
}
