import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../core/dates.dart';
import '../../../core/money.dart';
import '../../../core/permissions.dart';
import '../../../data/repo/purchases_service.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/live.dart';
import '../../widgets/search_scaffold.dart';
import 'purchase_detail_screen.dart';
import 'purchase_form_screen.dart';

/// فواتير الشراء، شهرًا بعد شهر.
class PurchasesScreen extends StatelessWidget {
  const PurchasesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final manage = can(SessionScope.of(context), Permission.managePurchases);
    final month = monthStart(TodayScope.of(context));
    void add() => Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => const PurchaseFormScreen()));

    return Live<List<PurchaseSummary>>(
      watch: s.purchases.watchAll,
      builder: (context, recent) => SearchScaffold(
        title: 'المشتريات',
        strength: Strength(
          recent == null
              ? '—'
              : [
                  for (final p in recent)
                    if (!p.voided && monthStart(p.invoice.invoiceDate) == month)
                      p.total,
                ].fold(const Money.zero(), (a, b) => a + b).format(),
          label: 'هذا الشهر',
        ),
        hint: 'ابحث بالمورد أو الدواء أو رقم الفاتورة',
        floatingActionButton: manage && recent != null && recent.isNotEmpty
            ? FloatingActionButton.extended(
                onPressed: add,
                icon: const Icon(Icons.add),
                label: const Text('فاتورة شراء'),
              )
            : null,
        builder: (context, query) => Live<List<PurchaseSummary>>(
          on: query,
          watch: () => s.purchases.watchAll(query: query),
          builder: (context, list) {
            if (list == null) {
              return const Center(child: CircularProgressIndicator());
            }
            if (list.isEmpty) {
              return query.isEmpty
                  ? EmptyState(
                      icon: Icons.local_shipping_outlined,
                      text: 'لا فواتير شراء بعد',
                      hint: 'الفاتورة تزيد الكميات وتسجل ما عليك للمورد',
                      action: manage ? 'فاتورة شراء' : null,
                      onAction: add,
                    )
                  : const EmptyState(
                      icon: Icons.search_off,
                      text: 'لا فاتورة بهذا البحث',
                      hint: 'جرّب جزءًا من اسم المورد أو الدواء',
                    );
            }
            final months = <String, List<PurchaseSummary>>{};
            for (final p in list) {
              months
                  .putIfAbsent(monthStart(p.invoice.invoiceDate), () => [])
                  .add(p);
            }
            return ListView(
              padding: pagePadding(context, bottom: 96),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              children: [
                for (final e in months.entries)
                  Shelf(
                    title: monthText(e.key),
                    children: [for (final p in e.value) PurchaseTile(p)],
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class PurchaseTile extends StatelessWidget {
  const PurchaseTile(this.p, {super.key});
  final PurchaseSummary p;

  @override
  Widget build(BuildContext context) => ListTile(
    onTap: () => Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PurchaseDetailScreen(invoiceId: p.invoice.id),
      ),
    ),
    title: Text(bidi(p.supplierName)),
    subtitle: Text(
      joinText([
        dayText(p.invoice.invoiceDate),
        if (p.invoice.supplierInvoiceNo != null)
          'رقم ${p.invoice.supplierInvoiceNo}',
        p.createdByName,
      ]),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    ),
    trailing: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text(
          p.total.format(),
          style: context.texts.titleSmall?.copyWith(
            decoration: p.voided ? TextDecoration.lineThrough : null,
          ),
        ),
        const SizedBox(height: 2),
        p.voided
            ? const Tag('ملغاة', tint: Tint.bad)
            : p.remaining.isPositive
            ? const Tag('على الحساب', tint: Tint.warn)
            : const Tag('مدفوعة', tint: Tint.good),
      ],
    ),
  );
}
