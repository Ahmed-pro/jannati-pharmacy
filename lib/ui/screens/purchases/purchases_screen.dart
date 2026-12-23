import 'package:material_ui/material_ui.dart';

import '../../theme.dart';

import '../../../app_services.dart';
import '../../../core/permissions.dart';
import '../../../data/repo/purchases_service.dart';
import '../../widgets/common.dart';
import 'purchase_detail_screen.dart';
import 'purchase_form_screen.dart';

class PurchasesScreen extends StatelessWidget {
  const PurchasesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    return Scaffold(
      floatingActionButton: can(ctx, Permission.managePurchases)
          ? FloatingActionButton.extended(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const PurchaseFormScreen()),
              ),
              icon: const Icon(Icons.add),
              label: const Text('فاتورة شراء'),
            )
          : null,
      body: StreamBuilder<List<PurchaseSummary>>(
        stream: s.purchases.watchAll(),
        builder: (context, snap) {
          final list = snap.data;
          if (list == null) {
            return const Center(child: CircularProgressIndicator());
          }
          if (list.isEmpty) {
            return const EmptyState(
              icon: Icons.local_shipping_outlined,
              text: 'لا توجد فواتير شراء',
            );
          }
          return ListView.separated(
            padding: const EdgeInsets.only(bottom: 88),
            itemCount: list.length,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (_, i) => PurchaseTile(list[i]),
          );
        },
      ),
    );
  }
}

class PurchaseTile extends StatelessWidget {
  const PurchaseTile(this.p, {super.key});
  final PurchaseSummary p;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return ListTile(
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => PurchaseDetailScreen(invoiceId: p.invoice.id),
        ),
      ),
      title: Text(p.supplierName),
      subtitle: Text(
        [
          p.invoice.invoiceDate,
          if (p.invoice.supplierInvoiceNo != null)
            'رقم ${p.invoice.supplierInvoiceNo}',
          if (p.createdByName != null) 'أدخلها ${p.createdByName}',
        ].join(' • '),
      ),
      trailing: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(
            p.total.format(),
            style: TextStyle(
              fontWeight: FontWeight.bold,
              decoration: p.voided ? TextDecoration.lineThrough : null,
            ),
          ),
          if (p.voided)
            Text(
              'ملغاة',
              style: TextStyle(color: t.colorScheme.error, fontSize: 12),
            )
          else if (p.remaining.isPositive)
            Text(
              'المتبقي ${p.remaining.format()}',
              style: TextStyle(color: t.colorScheme.error, fontSize: 12),
            )
          else
            Text(
              'مدفوعة',
              style: TextStyle(color: context.appColors.success, fontSize: 12),
            ),
        ],
      ),
    );
  }
}
