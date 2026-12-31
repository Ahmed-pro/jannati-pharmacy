import 'package:material_ui/material_ui.dart';

import '../theme.dart';

import '../../app_services.dart';
import '../../core/money.dart';
import '../../core/permissions.dart';
import '../../data/db/database.dart';
import '../../data/repo/medicines_repo.dart';
import '../../data/repo/period_sales.dart';
import '../../data/repo/sales_service.dart';
import '../sections.dart';
import '../widgets/common.dart';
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
        .where((x) => x != Section.dashboard && sectionAllowed(x, ctx))
        .toList(growable: false);
    final day = DateTime.parse(TodayScope.of(context));
    final (from, to) = dayRangeMs(day);
    final c = context.appColors;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        StreamBuilder<PeriodSales>(
          stream: s.sales.watchSummary(from, to),
          builder: (context, snap) => _Hero(
            day: day,
            greeting: 'أهلًا ${user.displayName}',
            summary: snap.data,
            onSell: can(ctx, Permission.sell)
                ? () => onOpen(Section.sales)
                : null,
          ),
        ),
        const SizedBox(height: 12),
        if (can(ctx, Permission.viewCashbox))
          Row(
            children: [
              Expanded(
                child: StreamBuilder<Money>(
                  stream: s.cashbox.watchCashBalance(),
                  builder: (context, snap) => _Stat(
                    icon: Icons.account_balance_wallet_outlined,
                    color: c.success,
                    label: 'الصندوق النقدي',
                    value: snap.data?.format() ?? '—',
                    onTap: () => onOpen(Section.cashbox),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: StreamBuilder<(Money, int)>(
                  stream: s.customers.watchTotalDebts(),
                  builder: (context, snap) => _Stat(
                    icon: Icons.people_alt_outlined,
                    color: c.warning,
                    label: 'ديون الزبائن',
                    value: snap.data?.$1.format() ?? '—',
                    onTap: () => onOpen(Section.customers),
                  ),
                ),
              ),
            ],
          ),
        StreamBuilder<AlertCounts>(
          stream: s.medicines.watchAlertCounts(),
          builder: (context, snap) {
            final a = snap.data;
            if (a == null || !a.any) return const SizedBox.shrink();
            Widget item(
              String label,
              int n,
              Color color,
              IconData icon,
              StockFilter f,
            ) => n == 0
                ? const SizedBox.shrink()
                : ListTile(
                    leading: _IconBubble(icon: icon, color: color, size: 40),
                    title: Text(label),
                    trailing: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        '$n',
                        style: TextStyle(
                          color: color,
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                        ),
                      ),
                    ),
                    onTap: () => onOpen(Section.inventory, filter: f),
                  );
            return Card(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 6, 16, 2),
                      child: Text(
                        'تنبيهات المخزون',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    item(
                      'أصناف منتهية الصلاحية في المخزون',
                      a.expired,
                      theme.colorScheme.error,
                      Icons.event_busy_outlined,
                      StockFilter.expired,
                    ),
                    item(
                      'أصناف قريبة الانتهاء (90 يومًا)',
                      a.nearExpiry,
                      c.warning,
                      Icons.hourglass_bottom_rounded,
                      StockFilter.nearExpiry,
                    ),
                    item(
                      'أصناف وصلت الحد الأدنى',
                      a.lowStock,
                      c.warning,
                      Icons.trending_down_rounded,
                      StockFilter.lowStock,
                    ),
                    if (a.negative > 0)
                      ListTile(
                        leading: _IconBubble(
                          icon: Icons.sync_problem,
                          color: theme.colorScheme.error,
                          size: 40,
                        ),
                        title: const Text(
                          'تشغيلات برصيد سالب (بيع متزامن من جهازين) تحتاج تسوية جرد',
                        ),
                        trailing: Text('${a.negative}'),
                      ),
                  ],
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 4),
        const SyncStatusCard(),
        const SizedBox(height: 16),
        Padding(
          padding: const EdgeInsetsDirectional.only(start: 4, bottom: 8),
          child: Text(
            'الأقسام',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
        GridView.count(
          crossAxisCount: MediaQuery.sizeOf(context).width > 600 ? 4 : 3,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: 0.95,
          children: [
            for (final x in tiles)
              _SectionTile(section: x, onTap: () => onOpen(x)),
          ],
        ),
      ],
    );
  }
}

/// لون مميز لكل قسم.
Color sectionAccent(Section s, Brightness b) {
  final dark = b == Brightness.dark;
  return switch (s) {
    Section.sales => dark ? const Color(0xFF7EDB82) : const Color(0xFF1B7F20),
    Section.inventory =>
      dark ? const Color(0xFF7CC8F2) : const Color(0xFF015B8D),
    Section.purchases =>
      dark ? const Color(0xFFC4B5FD) : const Color(0xFF7C3AED),
    Section.customers =>
      dark ? const Color(0xFFFDBA74) : const Color(0xFFEA580C),
    Section.suppliers =>
      dark ? const Color(0xFFA5B4FC) : const Color(0xFF4F46E5),
    Section.cashbox => dark ? const Color(0xFF5EEAD4) : const Color(0xFF0F766E),
    Section.expenses =>
      dark ? const Color(0xFFFDA4AF) : const Color(0xFFE11D48),
    Section.employees =>
      dark ? const Color(0xFF67E8F9) : const Color(0xFF0891B2),
    Section.medical => dark ? const Color(0xFF86EFAC) : const Color(0xFF047857),
    Section.reports => dark ? const Color(0xFFF9A8D4) : const Color(0xFFDB2777),
    _ => dark ? const Color(0xFFCBD5E1) : const Color(0xFF475569),
  };
}

class _IconBubble extends StatelessWidget {
  const _IconBubble({required this.icon, required this.color, this.size = 48});
  final IconData icon;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.13),
      borderRadius: BorderRadius.circular(size * 0.32),
    ),
    child: Icon(icon, color: color, size: size * 0.52),
  );
}

class _SectionTile extends StatelessWidget {
  const _SectionTile({required this.section, required this.onTap});
  final Section section;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final color = section.isAvailable
        ? sectionAccent(section, t.brightness)
        : t.colorScheme.outline;
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _IconBubble(icon: section.icon, color: color, size: 52),
              const SizedBox(height: 10),
              Text(
                section.label,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: t.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                  height: 1.2,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// بطاقة الترحيب بتدرج الهوية: مبيعات اليوم وزر البيع.
class _Hero extends StatelessWidget {
  const _Hero({
    required this.day,
    required this.greeting,
    required this.summary,
    this.onSell,
  });
  final DateTime day;
  final String greeting;
  final PeriodSales? summary;
  final VoidCallback? onSell;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final t = Theme.of(context).textTheme;
    const months = [
      'كانون الثاني',
      'شباط',
      'آذار',
      'نيسان',
      'أيار',
      'حزيران',
      'تموز',
      'آب',
      'أيلول',
      'تشرين الأول',
      'تشرين الثاني',
      'كانون الأول',
    ];
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: LinearGradient(
          begin: AlignmentDirectional.topStart,
          end: AlignmentDirectional.bottomEnd,
          colors: [c.heroStart, c.heroEnd],
        ),
        boxShadow: [
          BoxShadow(
            color: c.heroStart.withValues(alpha: 0.25),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Stack(
        children: [
          PositionedDirectional(
            end: -30,
            top: -30,
            child: Container(
              width: 140,
              height: 140,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white.withValues(alpha: 0.08),
              ),
            ),
          ),
          PositionedDirectional(
            end: 40,
            bottom: -50,
            child: Container(
              width: 110,
              height: 110,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white.withValues(alpha: 0.06),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  greeting,
                  style: t.titleLarge?.copyWith(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${day.day} ${months[day.month - 1]} ${day.year}',
                  style: t.bodyMedium?.copyWith(
                    color: Colors.white.withValues(alpha: 0.8),
                  ),
                ),
                const SizedBox(height: 18),
                Text(
                  'مبيعات اليوم',
                  style: t.bodyMedium?.copyWith(
                    color: Colors.white.withValues(alpha: 0.85),
                  ),
                ),
                const SizedBox(height: 2),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: AlignmentDirectional.centerStart,
                        child: Text(
                          summary?.total.format() ?? '—',
                          textDirection: amountDirection(
                            summary?.total.format() ?? '',
                          ),
                          style: t.headlineMedium?.copyWith(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Container(
                      margin: const EdgeInsets.only(bottom: 6),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        '${summary?.count ?? 0} فاتورة',
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                if (summary case final x? when x.earlierVoids > 0)
                  Text(
                    'بعد طرح فواتير سابقة أُلغيت اليوم: '
                    '${x.earlierVoided.format()}',
                    style: t.bodySmall?.copyWith(
                      color: Colors.white.withValues(alpha: 0.85),
                    ),
                  ),
                if (onSell != null) ...[
                  const SizedBox(height: 18),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.white,
                      foregroundColor: c.heroStart,
                      minimumSize: const Size.fromHeight(52),
                    ),
                    onPressed: onSell,
                    icon: const Icon(Icons.point_of_sale),
                    label: const Text('بيع جديد'),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({
    required this.icon,
    required this.color,
    required this.label,
    required this.value,
    required this.onTap,
  });
  final IconData icon;
  final Color color;
  final String label;
  final String value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _IconBubble(icon: icon, color: color, size: 40),
              const SizedBox(height: 10),
              Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: t.textTheme.bodyMedium?.copyWith(
                  color: t.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 2),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerStart,
                child: Text(
                  value,
                  style: t.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
