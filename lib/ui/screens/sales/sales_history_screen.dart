import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../core/dates.dart';
import '../../../core/money.dart';
import '../../../core/payment_methods.dart';
import '../../../core/permissions.dart';
import '../../../data/repo/cart.dart';
import '../../../data/repo/period_sales.dart';
import '../../../data/repo/sales_service.dart';
import '../../widgets/common.dart';
import '../../widgets/method_picker.dart';
import '../../widgets/period_sales_rows.dart';
import 'invoice_detail_screen.dart';
import 'pos_screen.dart';

class SalesHistoryScreen extends StatefulWidget {
  const SalesHistoryScreen({super.key});

  @override
  State<SalesHistoryScreen> createState() => _SalesHistoryScreenState();
}

class _SalesHistoryScreenState extends State<SalesHistoryScreen> {
  DateTime _day = DateTime.now();
  final _q = TextEditingController();

  /// طريقة الدفع المعروضة، أو null للكل.
  String? _method;

  Future<void> _pickDay() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _day,
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
    );
    if (d != null) setState(() => _day = d);
  }

  /// تسجيل فاتورة لليوم المعروض.
  Future<void> _addOld() async {
    final cart = Cart()..soldOn = formatDate(_day);
    final saved = await Navigator.of(context).push<SaleResult>(
      MaterialPageRoute(
        builder: (_) => SaleEntryScreen(title: 'فاتورة قديمة', cart: cart),
      ),
    );
    cart.dispose();
    if (saved == null || !mounted) return;
    showSuccess(context, 'تم التسجيل – فاتورة رقم ${saved.invoiceNo}');
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final (from, to) = dayRangeMs(_day);
    final searching = _q.text.trim().isNotEmpty;
    final isToday = formatDate(_day) == todayLocal();
    return Scaffold(
      appBar: AppBar(title: const Text('فواتير البيع')),
      floatingActionButton:
          !isToday &&
              can(SessionScope.of(context), Permission.sell) &&
              can(SessionScope.of(context), Permission.voidInvoices)
          ? FloatingActionButton.extended(
              onPressed: _addOld,
              icon: const Icon(Icons.add),
              label: const Text('فاتورة بهذا التاريخ'),
            )
          : null,
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
            child: Row(
              children: [
                IconButton(
                  tooltip: 'اليوم السابق',
                  icon: const Icon(Icons.chevron_right),
                  onPressed: () => setState(
                    () => _day = DateTime(_day.year, _day.month, _day.day - 1),
                  ),
                ),
                Expanded(
                  child: TextButton.icon(
                    onPressed: _pickDay,
                    icon: const Icon(Icons.calendar_month_outlined),
                    label: Text(
                      isToday
                          ? 'اليوم – ${formatDate(_day)}'
                          : formatDate(_day),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'اليوم التالي',
                  icon: const Icon(Icons.chevron_left),
                  onPressed: isToday
                      ? null
                      : () => setState(
                          () => _day = DateTime(
                            _day.year,
                            _day.month,
                            _day.day + 1,
                          ),
                        ),
                ),
              ],
            ),
          ),
          if (!searching)
            StreamBuilder<PeriodSales>(
              stream: s.sales.watchSummary(from, to),
              builder: (context, snap) {
                final d = snap.data;
                if (d == null) return const SizedBox(height: 8);
                return Card(
                  margin: const EdgeInsets.all(12),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      children: [
                        ...salesCountRows(d),
                        InfoRow(
                          'إجمالي المبيعات',
                          d.total.format(),
                          bold: true,
                        ),
                        for (final e in d.byMethod.entries)
                          InfoRow(
                            paymentMethodLabels[e.key] ?? e.key,
                            e.value.format(),
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: TextField(
              controller: _q,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                hintText: 'اسم الدواء أو رقم الفاتورة أو الزبون',
                helperText: searching ? 'البحث في كل الأيام' : null,
                prefixIcon: const Icon(Icons.search),
              ),
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: Row(
              children: [
                for (final m in [null, ...saleMethods])
                  Padding(
                    padding: const EdgeInsetsDirectional.only(end: 8),
                    child: ChoiceChip(
                      label: Text(m == null ? 'الكل' : paymentMethodLabels[m]!),
                      selected: _method == m,
                      showCheckmark: false,
                      onSelected: (_) => setState(() => _method = m),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: StreamBuilder<List<InvoiceSummary>>(
              stream: s.sales.watchBetween(
                from,
                to,
                query: _q.text,
                withVoids: true,
              ),
              builder: (context, snap) {
                final list = snap.data
                    ?.where(
                      (x) =>
                          _method == null || x.invoice.paymentMethod == _method,
                    )
                    .toList();
                if (list == null) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (list.isEmpty) {
                  return const EmptyState(
                    icon: Icons.receipt_long_outlined,
                    text: 'لا توجد فواتير',
                  );
                }
                return ListView.separated(
                  itemCount: list.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (_, i) {
                    final inv = list[i];
                    // البحث يشمل كل الأيام، فالملغاة ملغاة بلا حساب يوم.
                    final amount = searching
                        ? (inv.voided ? const Money.zero() : inv.total)
                        : inv.countedIn(from, to);
                    final back = amount.isNegative;
                    final error = Theme.of(context).colorScheme.error;
                    return ListTile(
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) =>
                              InvoiceDetailScreen(invoiceId: inv.invoice.id),
                        ),
                      ),
                      title: Text(
                        inv.items.isEmpty ? 'بدون أصناف' : inv.items,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            [
                              formatDateTime(
                                back ? inv.voidedAt! : inv.invoice.createdAt,
                              ).substring(searching ? 0 : 11),
                              if (inv.customerName != null) inv.customerName!,
                              if (inv.invoice.note != null) inv.invoice.note!,
                              if (inv.sellerName != null)
                                'البائع: ${inv.sellerName}',
                            ].join(' • '),
                          ),
                          const SizedBox(height: 4),
                          MethodBadge(inv.invoice.paymentMethod),
                        ],
                      ),
                      trailing: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            back ? amount.format() : inv.total.format(),
                            textDirection: back ? TextDirection.ltr : null,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                              color: back ? error : null,
                              decoration: amount.isZero && inv.voided
                                  ? TextDecoration.lineThrough
                                  : null,
                            ),
                          ),
                          Text(
                            inv.invoice.invoiceNo,
                            textDirection: TextDirection.ltr,
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(
                                  color: Theme.of(context).colorScheme.outline,
                                ),
                          ),
                          if (inv.voided)
                            Text(
                              back
                                  ? 'إلغاء فاتورة '
                                        '${localDateOf(inv.invoice.createdAt)}'
                                  : amount.isZero
                                  ? 'ملغاة'
                                  : 'أُلغيت ${localDateOf(inv.voidedAt!)}',
                              style: TextStyle(color: error, fontSize: 12),
                            ),
                        ],
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
