import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../core/dates.dart';
import '../../../core/payment_methods.dart';
import '../../../data/repo/sales_service.dart';
import '../../widgets/common.dart';
import 'invoice_detail_screen.dart';

class SalesHistoryScreen extends StatefulWidget {
  const SalesHistoryScreen({super.key});

  @override
  State<SalesHistoryScreen> createState() => _SalesHistoryScreenState();
}

class _SalesHistoryScreenState extends State<SalesHistoryScreen> {
  DateTime _day = DateTime.now();
  final _q = TextEditingController();

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final (from, to) = dayRangeMs(_day);
    final isToday = formatDate(_day) == todayLocal();
    return Scaffold(
      appBar: AppBar(title: const Text('فواتير البيع')),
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
                  child: Center(
                    child: Text(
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
          StreamBuilder<DaySummary>(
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
                      InfoRow('عدد الفواتير', '${d.count}'),
                      InfoRow('إجمالي المبيعات', d.total.format(), bold: true),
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
              decoration: const InputDecoration(
                hintText: 'رقم الفاتورة أو اسم الزبون أو الموظف',
                prefixIcon: Icon(Icons.search),
              ),
            ),
          ),
          Expanded(
            child: StreamBuilder<List<InvoiceSummary>>(
              stream: s.sales.watchBetween(from, to, query: _q.text),
              builder: (context, snap) {
                final list = snap.data;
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
                    return ListTile(
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) =>
                              InvoiceDetailScreen(invoiceId: inv.invoice.id),
                        ),
                      ),
                      title: Text(
                        inv.invoice.invoiceNo,
                        textDirection: TextDirection.ltr,
                        textAlign: TextAlign.start,
                      ),
                      subtitle: Text(
                        [
                          formatDateTime(inv.invoice.createdAt).substring(11),
                          paymentMethodLabels[inv.invoice.paymentMethod]!,
                          if (inv.customerName != null) inv.customerName!,
                          if (inv.sellerName != null)
                            'البائع: ${inv.sellerName}',
                        ].join(' • '),
                      ),
                      trailing: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            inv.total.format(),
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              decoration: inv.voided
                                  ? TextDecoration.lineThrough
                                  : null,
                            ),
                          ),
                          if (inv.voided)
                            Text(
                              'ملغاة',
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                                fontSize: 12,
                              ),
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
