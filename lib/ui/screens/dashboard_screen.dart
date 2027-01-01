import 'package:material_ui/material_ui.dart';

import '../../app_services.dart';
import '../../auth/auth_service.dart';
import '../../core/money.dart';
import '../../core/permissions.dart';
import '../../data/db/database.dart';
import '../../data/repo/employees_service.dart';
import '../../data/repo/medicines_repo.dart';
import '../../data/repo/period_sales.dart';
import '../../data/repo/sales_service.dart';
import '../sections.dart';
import '../theme.dart';
import '../widgets/brand.dart';
import '../widgets/common.dart';
import '../widgets/live.dart';
import '../widgets/method_picker.dart';
import '../widgets/sync_alerts.dart';
import '../widgets/sync_badge.dart';
import 'guide_screen.dart';
import 'inventory/health_screen.dart';
import 'sales/pos_screen.dart';
import 'sales/sales_history_screen.dart';

typedef OpenSection = void Function(
  Section s, {
  StockFilter filter,
  PosStart start,
});

/// الرئيسية: البيع أولًا، ثم اليوم، ثم ما يحتاج انتباهًا، ثم بقية الأقسام.
class DashboardScreen extends StatelessWidget {
  const DashboardScreen({super.key, required this.user, required this.onOpen});

  final AppUser user;
  final OpenSection onOpen;

  @override
  Widget build(BuildContext context) {
    final ctx = SessionScope.of(context);
    final sections = [
      for (final s in Section.values)
        if (!tabSections.contains(s) && sectionAllowed(s, ctx)) s,
    ];
    final sell = can(ctx, Permission.sell);
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 72,
        title: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.2,
          child: Row(
            children: [
              const BrandLogo(size: 48),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      brandName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.texts.titleLarge?.copyWith(fontSize: 20),
                    ),
                    Text(
                      '${user.displayName.isEmpty ? user.email : user.displayName}، '
                      '${user.roleLabel}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.texts.bodySmall,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        actions: const [SyncBadge(), SizedBox(width: 8)],
        bottom: sell
            ? SearchCapsule(
                strong: true,
                hint: 'ابحث عن دواء لبيعه',
                onTap: () => onOpen(Section.sales, start: PosStart.search),
                scanLabel: 'بيع بمسح الباركود',
                onScan: () => onOpen(Section.sales, start: PosStart.scan),
              )
            : null,
      ),
      body: ListView(
        padding: pagePadding(context, top: 4),
        children: [
          _Today(onInvoices: () => _push(context, const SalesHistoryScreen())),
          _Attention(onOpen: onOpen),
          if (can(ctx, Permission.viewCashbox)) _Money(onOpen: onOpen),
          Shelf(
            title: 'الأقسام',
            divided: false,
            children: [
              _SectionGrid([
                for (final s in sections) (s.label, s.icon, () => onOpen(s)),
                if (sell)
                  (
                    'فواتير البيع',
                    Icons.receipt_long_outlined,
                    () => _push(context, const SalesHistoryScreen()),
                  ),
              ]),
            ],
          ),
          Shelf(
            children: [
              ListTile(
                leading: const Icon(Icons.menu_book_outlined),
                title: const Text('دليل الاستخدام'),
                subtitle: const Text('شرح مختصر لكل صفحة في البرنامج'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _push(context, GuideScreen(onOpen: onOpen)),
              ),
            ],
          ),
          const SizedBox(height: 12),
          const DeveloperCredit(),
        ],
      ),
    );
  }
}

void _push(BuildContext context, Widget screen) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));

/// مبيعات اليوم مقسومة حسب طريقة الدفع.
class _Today extends StatelessWidget {
  const _Today({required this.onInvoices});
  final VoidCallback onInvoices;

  @override
  Widget build(BuildContext context) {
    final today = TodayScope.of(context);
    final (from, to) = dayRangeMs(DateTime.parse(today));
    final sales = AppScope.of(context).sales;
    final t = context.texts;
    return Live<PeriodSales>(
      on: today,
      watch: () => sales.watchSummary(from, to),
      builder: (context, v) {
        final s = v ?? const PeriodSales();
        final parts = methodParts(context, s.byMethod);
        return Shelf(
          margin: const EdgeInsets.only(top: 12),
          divided: false,
          children: [
            InkWell(
              onTap: onInvoices,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 14, 18, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text('مبيعات اليوم', style: t.titleSmall),
                        ),
                        Text(weekdayText(today), style: t.bodySmall),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Expanded(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: AlignmentDirectional.centerStart,
                            child: Text(
                              v == null ? '—' : s.total.format(),
                              style: t.displaySmall,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Text(
                          s.count == 0
                              ? 'لا فواتير بعد'
                              : invoicesText(s.count),
                          style: t.bodyLarge,
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    CapsuleMeter(parts: parts),
                    if (parts.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      MeterLegend(parts),
                    ],
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// ما ينتظر فعلًا من المستخدم. لا يظهر إن لم يوجد شيء.
class _Attention extends StatelessWidget {
  const _Attention({required this.onOpen});
  final OpenSection onOpen;

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final today = TodayScope.of(context);
    return Live<AlertCounts>(
      on: today,
      watch: s.medicines.watchAlertCounts,
      builder: (context, alerts) => Live<List<EmployeeSummary>>(
        on: today,
        watch: () => can(ctx, Permission.managePayroll)
            ? s.employees.watchAll()
            : Stream.value(const []),
        builder: (context, employees) => SyncAlerts(
          builder: (context, sync) {
            final a = alerts ?? const AlertCounts();
            final owed = [
              for (final e in employees ?? const <EmployeeSummary>[])
                if (e.due.isPositive) e,
            ];
            void stock(StockFilter f) => onOpen(Section.inventory, filter: f);
            final rows = <Widget>[
              ...sync,
              if (a.expired > 0)
                AttentionRow(
                  icon: Icons.event_busy_outlined,
                  tint: Tint.bad,
                  text: 'أدوية منتهية الصلاحية: ${a.expired}',
                  onTap: () => stock(StockFilter.expired),
                ),
              if (a.negative > 0)
                AttentionRow(
                  icon: Icons.sync_problem,
                  tint: Tint.bad,
                  text: 'كميات سالبة تحتاج تصحيحًا: ${a.negative}',
                  onTap: () => _push(context, const HealthScreen()),
                ),
              if (a.nearExpiry > 0)
                AttentionRow(
                  icon: Icons.hourglass_bottom,
                  tint: Tint.warn,
                  text:
                      'أدوية تنتهي خلال $defaultNearExpiryDays يومًا: '
                      '${a.nearExpiry}',
                  onTap: () => stock(StockFilter.nearExpiry),
                ),
              if (a.lowStock > 0)
                AttentionRow(
                  icon: Icons.trending_down,
                  tint: Tint.warn,
                  text: 'أدوية كميتها قليلة: ${a.lowStock}',
                  onTap: () => stock(StockFilter.lowStock),
                ),
              if (owed.isNotEmpty)
                AttentionRow(
                  icon: Icons.badge_outlined,
                  tint: Tint.info,
                  text:
                      'رواتب مستحقة: '
                      '${owed.fold(const Money.zero(), (x, e) => x + e.due).format()}',
                  onTap: () => onOpen(Section.employees),
                ),
            ];
            if (rows.isEmpty) return const SizedBox.shrink();
            return Shelf(title: 'يحتاج انتباهك', children: rows);
          },
        ),
      ),
    );
  }
}

/// ما في الصندوق وما على الزبائن.
class _Money extends StatelessWidget {
  const _Money({required this.onOpen});
  final OpenSection onOpen;

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    Widget cell(String label, String value, Section to) => Expanded(
      child: InkWell(
        onTap: () => onOpen(to),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.texts.bodyMedium?.copyWith(
                  color: context.appColors.muted,
                ),
              ),
              const SizedBox(height: 2),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerStart,
                child: Text(
                  bidi(value),
                  style: context.texts.titleMedium?.copyWith(fontSize: 21),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return Shelf(
      divided: false,
      children: [
        IntrinsicHeight(
          child: Row(
            children: [
              Live<Money>(
                watch: s.cashbox.watchCashBalance,
                builder: (_, v) => cell(
                  'النقد في الصندوق',
                  v?.format() ?? '—',
                  Section.cashbox,
                ),
              ),
              const VerticalDivider(indent: 12, endIndent: 12),
              Live<(Money, int)>(
                watch: s.customers.watchTotalDebts,
                builder: (_, v) => cell(
                  'ديون على الزبائن',
                  v?.$1.format() ?? '—',
                  Section.customers,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// الأقسام في عمودين: أيقونة واسم، بلا زينة.
class _SectionGrid extends StatelessWidget {
  const _SectionGrid(this.items);
  final List<(String, IconData, VoidCallback)> items;

  @override
  Widget build(BuildContext context) {
    final cols = MediaQuery.sizeOf(context).width > 600 ? 3 : 2;
    final line = BorderSide(color: context.colors.outlineVariant);
    Widget cell((String, IconData, VoidCallback) x) => InkWell(
      onTap: x.$3,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
        child: Row(
          children: [
            Icon(x.$2, color: context.colors.primary, size: 23),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                x.$1,
                style: context.texts.bodyLarge?.copyWith(fontSize: 15.5),
              ),
            ),
          ],
        ),
      ),
    );
    return Column(
      children: [
        for (var i = 0; i < items.length; i += cols)
          IntrinsicHeight(
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: i == 0 ? null : Border(top: line),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (k, x) in items.skip(i).take(cols).indexed)
                    Expanded(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          border: k == 0
                              ? null
                              : BorderDirectional(start: line),
                        ),
                        child: cell(x),
                      ),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
