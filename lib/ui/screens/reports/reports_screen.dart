import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../core/dates.dart';
import '../../../core/permissions.dart';
import '../../../data/reports/report.dart';
import '../../../data/reports/reports_service.dart';
import '../../widgets/common.dart';
import '../../widgets/date_field.dart';
import '../inventory/health_screen.dart';
import 'report_view_screen.dart';

const _icons = {
  ReportKind.sales: Icons.point_of_sale,
  ReportKind.profit: Icons.trending_up,
  ReportKind.inventory: Icons.inventory_2_outlined,
  ReportKind.stockAt: Icons.history,
  ReportKind.nearExpiry: Icons.schedule,
  ReportKind.expired: Icons.event_busy,
  ReportKind.debts: Icons.account_balance_outlined,
  ReportKind.customerStatement: Icons.person_outline,
  ReportKind.supplierStatement: Icons.store_outlined,
  ReportKind.expenses: Icons.receipt_long_outlined,
  ReportKind.cashbox: Icons.account_balance_wallet_outlined,
  ReportKind.employees: Icons.badge_outlined,
};

class ReportsScreen extends StatelessWidget {
  const ReportsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final ctx = SessionScope.of(context);
    if (!can(ctx, Permission.viewReports)) {
      return const EmptyState(
        icon: Icons.lock_outline,
        text: 'التقارير متاحة للمالك والصيدلي فقط.',
      );
    }
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        if (can(ctx, Permission.manageInventory) &&
            can(ctx, Permission.viewCosts))
          Card(
            child: ListTile(
              leading: const Icon(Icons.health_and_safety_outlined),
              title: const Text(
                'فحص الأرباح والمخزون',
                style: TextStyle(fontSize: 17),
              ),
              subtitle: const Text(
                'سبب الربح بالسالب، والكميات الغلط، وتصحيحها',
              ),
              trailing: const Icon(Icons.chevron_left),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const HealthScreen()),
              ),
            ),
          ),
        for (final k in ReportKind.values)
          Card(
            child: ListTile(
              leading: Icon(_icons[k]),
              title: Text(k.title, style: const TextStyle(fontSize: 17)),
              subtitle: Text(k.description),
              trailing: const Icon(Icons.chevron_left),
              onTap: () => openReport(context, k),
            ),
          ),
      ],
    );
  }
}

/// يسأل عن الفترة أو الحساب إن لزم، ثم يفتح التقرير.
Future<void> openReport(BuildContext context, ReportKind kind) async {
  ReportPeriod? period;
  String? entityId;
  if (kind.needsPeriod) {
    period = await pickPeriod(context);
    if (period == null) return;
  }
  if (!context.mounted) return;
  if (kind == ReportKind.stockAt) {
    final pick = await _pickStockDay(context);
    if (pick == null) return;
    period = pick.$1;
  }
  if (!context.mounted) return;
  if (kind.needsCustomer || kind.needsSupplier) {
    entityId = await _pickAccount(context, customers: kind.needsCustomer);
    if (entityId == null) return;
  }
  if (!context.mounted) return;
  await Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) =>
          ReportViewScreen(kind: kind, period: period, entityId: entityId),
    ),
  );
}

/// أول كمية (فترة فارغة) أو يوم محدد. null = أُلغي الاختيار.
Future<(ReportPeriod?,)?> _pickStockDay(BuildContext context) {
  final today = DateTime.now();
  return showModalBottomSheet<(ReportPeriod?,)>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          ListTile(
            leading: const Icon(Icons.flag_outlined),
            title: const Text('أول ما رفعت الأدوية'),
            subtitle: const Text('أول كمية سُجلت لكل صنف، قبل البيع'),
            onTap: () => Navigator.pop(ctx, (null,)),
          ),
          ListTile(
            leading: const Icon(Icons.calendar_month_outlined),
            title: const Text('يوم محدد…'),
            subtitle: const Text('الكمية في نهاية ذلك اليوم'),
            onTap: () async {
              final d = await showDatePicker(
                context: ctx,
                initialDate: today,
                firstDate: DateTime(2020),
                lastDate: today,
              );
              if (d != null && ctx.mounted) {
                Navigator.pop(ctx, (ReportPeriod.day(formatDate(d)),));
              }
            },
          ),
        ],
      ),
    ),
  );
}

/// اختيار فترة التقرير: اليوم، أمس، هذا الشهر، الشهر الماضي، أو مخصص.
Future<ReportPeriod?> pickPeriod(BuildContext context) {
  final today = todayLocal();
  final lastMonth = addDays(monthStart(today), -1);
  return showModalBottomSheet<ReportPeriod>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          for (final (label, p) in [
            ('اليوم', ReportPeriod.day(today)),
            ('أمس', ReportPeriod.day(addDays(today, -1))),
            ('هذا الشهر', ReportPeriod.month(today)),
            ('الشهر الماضي', ReportPeriod.month(lastMonth)),
          ])
            ListTile(
              title: Text(label),
              subtitle: Text(p.label, textDirection: TextDirection.ltr),
              onTap: () => Navigator.pop(ctx, p),
            ),
          ListTile(
            leading: const Icon(Icons.date_range),
            title: const Text('فترة مخصصة…'),
            onTap: () async {
              final p = await showDialog<ReportPeriod>(
                context: ctx,
                builder: (_) => const _CustomPeriodDialog(),
              );
              if (p != null && ctx.mounted) Navigator.pop(ctx, p);
            },
          ),
        ],
      ),
    ),
  );
}

class _CustomPeriodDialog extends StatefulWidget {
  const _CustomPeriodDialog();

  @override
  State<_CustomPeriodDialog> createState() => _CustomPeriodDialogState();
}

class _CustomPeriodDialogState extends State<_CustomPeriodDialog> {
  late String _from = monthStart(todayLocal());
  late String _to = todayLocal();

  @override
  Widget build(BuildContext context) {
    final valid = _from.compareTo(_to) <= 0;
    return AlertDialog(
      title: const Text('فترة مخصصة'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DateField(
            label: 'من',
            value: _from,
            onChanged: (v) => setState(() => _from = v),
          ),
          const SizedBox(height: 12),
          DateField(
            label: 'إلى',
            value: _to,
            onChanged: (v) => setState(() => _to = v),
          ),
          if (!valid)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                'تاريخ البداية بعد النهاية',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('إلغاء'),
        ),
        FilledButton(
          onPressed: valid
              ? () => Navigator.pop(context, ReportPeriod.days(_from, _to))
              : null,
          child: const Text('عرض'),
        ),
      ],
    );
  }
}

/// اختيار زبون أو مورد للكشف.
Future<String?> _pickAccount(BuildContext context, {required bool customers}) {
  final s = AppScope.of(context);
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => SizedBox(
      height: MediaQuery.of(ctx).size.height * 0.75,
      child: _AccountPicker(services: s, customers: customers),
    ),
  );
}

class _AccountPicker extends StatefulWidget {
  const _AccountPicker({required this.services, required this.customers});
  final AppServices services;
  final bool customers;

  @override
  State<_AccountPicker> createState() => _AccountPickerState();
}

class _AccountPickerState extends State<_AccountPicker> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final s = widget.services;
    final Stream<List<(String, String, String)>> items = widget.customers
        ? s.customers
              .watchAll(query: _q, includeArchived: true)
              .map(
                (l) => [
                  for (final c in l)
                    (c.customer.id, c.customer.name, c.balance.format()),
                ],
              )
        : s.suppliers
              .watchAll(query: _q, includeArchived: true)
              .map(
                (l) => [
                  for (final c in l)
                    (c.supplier.id, c.supplier.name, c.balance.format()),
                ],
              );
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: TextField(
            autofocus: true,
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search),
              hintText: widget.customers ? 'ابحث عن زبون' : 'ابحث عن مورد',
            ),
            onChanged: (v) => setState(() => _q = v),
          ),
        ),
        Expanded(
          child: StreamBuilder<List<(String, String, String)>>(
            stream: items,
            builder: (context, snap) {
              final list = snap.data ?? const [];
              if (snap.hasData && list.isEmpty) {
                return const EmptyState(
                  icon: Icons.search_off,
                  text: 'لا نتائج',
                );
              }
              return ListView(
                children: [
                  for (final (id, name, balance) in list)
                    ListTile(
                      title: Text(name),
                      trailing: Text(balance),
                      onTap: () => Navigator.pop(context, id),
                    ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}
