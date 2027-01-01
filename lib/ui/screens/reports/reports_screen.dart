import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../core/money.dart';
import '../../../core/permissions.dart';
import '../../../data/reports/reports_service.dart';
import '../../widgets/common.dart';
import '../../widgets/live.dart';
import '../inventory/health_screen.dart';
import 'report_view_screen.dart';

const _groups = {
  'البيع والربح': [
    (ReportKind.sales, Icons.point_of_sale),
    (ReportKind.profit, Icons.trending_up),
    (ReportKind.expenses, Icons.receipt_long_outlined),
    (ReportKind.cashbox, Icons.account_balance_wallet_outlined),
  ],
  'المخزون': [
    (ReportKind.inventory, Icons.inventory_2_outlined),
    (ReportKind.stockAt, Icons.history),
    (ReportKind.nearExpiry, Icons.hourglass_bottom),
    (ReportKind.expired, Icons.event_busy_outlined),
  ],
  'الحسابات': [
    (ReportKind.debts, Icons.balance),
    (ReportKind.customerStatement, Icons.person_outline),
    (ReportKind.supplierStatement, Icons.store_outlined),
    (ReportKind.employees, Icons.badge_outlined),
  ],
};

class ReportsScreen extends StatelessWidget {
  const ReportsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final ctx = SessionScope.of(context);
    if (!can(ctx, Permission.viewReports)) {
      return const Scaffold(
        appBar: BoxBar(title: 'التقارير'),
        body: EmptyState(
          icon: Icons.lock_outline,
          text: 'التقارير غير متاحة لحسابك',
          hint: 'صاحب الصيدلية يقدر يفتحها لك من الإعدادات، المستخدمون',
        ),
      );
    }
    final health =
        can(ctx, Permission.manageInventory) && can(ctx, Permission.viewCosts);
    return Scaffold(
      appBar: const BoxBar(title: 'التقارير'),
      body: ListView(
        padding: pagePadding(context),
        children: [
          for (final g in _groups.entries)
            Shelf(
              title: g.key,
              children: [
                for (final (kind, icon) in g.value)
                  ListTile(
                    leading: Icon(icon),
                    title: Text(kind.title),
                    subtitle: Text(kind.description),
                    onTap: () => openReport(context, kind),
                  ),
                if (g.key == 'المخزون' && health)
                  ListTile(
                    leading: const Icon(Icons.health_and_safety_outlined),
                    title: const Text('فحص الأرباح والكميات'),
                    subtitle: const Text(
                      'سبب الربح بالسالب والكميات الغلط، وتصحيحها',
                    ),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const HealthScreen(),
                      ),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

/// يفتح التقرير مباشرة، وكشف الحساب بعد اختيار صاحبه. الفترة تُغيّر داخله.
Future<void> openReport(BuildContext context, ReportKind kind) async {
  String? entityId;
  if (kind.needsCustomer || kind.needsSupplier) {
    entityId = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => _AccountPicker(customers: kind.needsCustomer),
      ),
    );
    if (entityId == null) return;
  }
  if (!context.mounted) return;
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => ReportViewScreen(kind: kind, entityId: entityId),
    ),
  );
}

/// اختيار زبون أو مورد لكشف حسابه.
class _AccountPicker extends StatefulWidget {
  const _AccountPicker({required this.customers});
  final bool customers;

  @override
  State<_AccountPicker> createState() => _AccountPickerState();
}

class _AccountPickerState extends State<_AccountPicker> {
  final _q = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Stream<List<(String, String, Money)>> _watch() {
    final s = AppScope.of(context);
    return widget.customers
        ? s.customers
              .watchAll(query: _query, includeArchived: true)
              .map(
                (l) => [
                  for (final c in l)
                    (c.customer.id, c.customer.name, c.balance),
                ],
              )
        : s.suppliers
              .watchAll(query: _query, includeArchived: true)
              .map(
                (l) => [
                  for (final c in l)
                    (c.supplier.id, c.supplier.name, c.balance),
                ],
              );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: BoxBar(
      title: widget.customers ? 'كشف حساب أي زبون؟' : 'كشف حساب أي مورد؟',
      bottom: SearchCapsule(
        hint: 'ابحث بالاسم أو الهاتف',
        controller: _q,
        onChanged: (v) => setState(() => _query = v.trim()),
      ),
    ),
    body: Live<List<(String, String, Money)>>(
      on: _query,
      watch: _watch,
      builder: (context, list) {
        if (list == null) {
          return const Center(child: CircularProgressIndicator());
        }
        if (list.isEmpty) {
          return EmptyState(
            icon: Icons.search_off,
            text: _query.isNotEmpty
                ? 'لا أحد بهذا الاسم أو الرقم'
                : widget.customers
                ? 'لا زبائن بعد'
                : 'لا موردين بعد',
          );
        }
        return ShelfListView(
          count: list.length,
          row: (i) {
            final (id, name, balance) = list[i];
            return ListTile(
              title: Text(name),
              trailing: balance.isZero ? null : Text(bidi(balance.format())),
              onTap: () => Navigator.pop(context, id),
            );
          },
        );
      },
    ),
  );
}
