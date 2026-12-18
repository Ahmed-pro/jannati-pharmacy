import 'package:material_ui/material_ui.dart';

import '../../app_services.dart';
import '../../core/permissions.dart';
import '../../data/db/database.dart';
import '../../data/repo/medicines_repo.dart';
import '../../data/repo/sales_service.dart';
import '../sections.dart';
import '../widgets/sync_status_card.dart';

class DashboardScreen extends StatelessWidget {
  const DashboardScreen({super.key, required this.user, required this.onOpen});

  final AppUser user;
  final void Function(Section, {StockFilter filter}) onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final tiles = Section.values
        .where((x) => x != Section.dashboard)
        .toList(growable: false);
    final (from, to) = dayRangeMs(DateTime.now());
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          'أهلًا ${user.displayName}',
          style: theme.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 12),
        if (can(ctx, Permission.sell))
          FilledButton.icon(
            onPressed: () => onOpen(Section.sales),
            icon: const Icon(Icons.point_of_sale),
            label: const Text('بيع جديد'),
          ),
        const SizedBox(height: 12),
        StreamBuilder<DaySummary>(
          stream: s.sales.watchSummary(from, to),
          builder: (context, snap) {
            final d = snap.data;
            return Card(
              child: ListTile(
                leading: const Icon(Icons.today_outlined, size: 32),
                title: const Text('مبيعات اليوم'),
                subtitle: Text('${d?.count ?? 0} فاتورة'),
                trailing: Text(
                  d?.total.format() ?? '—',
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            );
          },
        ),
        StreamBuilder<AlertCounts>(
          stream: s.medicines.watchAlertCounts(),
          builder: (context, snap) {
            final a = snap.data;
            if (a == null || !a.any) return const SizedBox.shrink();
            Widget item(String label, int n, Color color, StockFilter f) =>
                n == 0
                ? const SizedBox.shrink()
                : ListTile(
                    dense: true,
                    leading: Icon(Icons.warning_amber_rounded, color: color),
                    title: Text(label),
                    trailing: Text(
                      '$n',
                      style: TextStyle(
                        color: color,
                        fontWeight: FontWeight.bold,
                        fontSize: 18,
                      ),
                    ),
                    onTap: () => onOpen(Section.inventory, filter: f),
                  );
            return Card(
              child: Column(
                children: [
                  item(
                    'أصناف منتهية الصلاحية في المخزون',
                    a.expired,
                    theme.colorScheme.error,
                    StockFilter.expired,
                  ),
                  item(
                    'أصناف قريبة الانتهاء (90 يومًا)',
                    a.nearExpiry,
                    Colors.orange.shade800,
                    StockFilter.nearExpiry,
                  ),
                  item(
                    'أصناف وصلت الحد الأدنى',
                    a.lowStock,
                    Colors.orange.shade800,
                    StockFilter.lowStock,
                  ),
                  if (a.negative > 0)
                    ListTile(
                      dense: true,
                      leading: Icon(
                        Icons.sync_problem,
                        color: theme.colorScheme.error,
                      ),
                      title: const Text(
                        'تشغيلات برصيد سالب (بيع متزامن من جهازين) تحتاج تسوية جرد',
                      ),
                      trailing: Text('${a.negative}'),
                    ),
                ],
              ),
            );
          },
        ),
        const SizedBox(height: 4),
        const SyncStatusCard(),
        const SizedBox(height: 16),
        GridView.count(
          crossAxisCount: MediaQuery.sizeOf(context).width > 600 ? 4 : 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: 1.15,
          children: [
            for (final x in tiles)
              Card(
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: () => onOpen(x),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          x.icon,
                          size: 36,
                          color: x.isAvailable
                              ? theme.colorScheme.primary
                              : theme.colorScheme.outline,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          x.label,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.titleSmall,
                        ),
                        if (!x.isAvailable)
                          Text(
                            'المرحلة ${x.phase}',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.outline,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}
