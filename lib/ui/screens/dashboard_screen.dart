import 'package:material_ui/material_ui.dart';

import '../../app_services.dart';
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

/// الرئيسية: بطاقة اليوم والبيع، ثم الصندوق والديون، ثم ما يحتاج انتباهًا، ثم بقية الأقسام.
class DashboardScreen extends StatelessWidget {
  const DashboardScreen({super.key, required this.user, required this.onOpen});

  final AppUser user;
  final OpenSection onOpen;

  @override
  Widget build(BuildContext context) {
    final ctx = SessionScope.of(context);
    final sections = [
      for (final s in Section.values)
        if (s != Section.dashboard && sectionAllowed(s, ctx)) s,
    ];
    final sell = can(ctx, Permission.sell);
    return Scaffold(
      appBar: AppBar(
        leading: SectionsButton(onPressed: ShellScope.maybeOf(context)!.onMenu),
        titleSpacing: 4,
        title: const BrandLogo.word(width: 84),
        actions: const [SyncBadge(), SizedBox(width: 8)],
      ),
      body: ListView(
        padding: pagePadding(context, top: 4),
        children: [
          _Hero(
            name: user.displayName.isEmpty ? user.email : user.displayName,
            onInvoices: () => _push(context, const SalesHistoryScreen()),
            onSell: sell ? () => onOpen(Section.sales) : null,
            onScan: () => onOpen(Section.sales, start: PosStart.scan),
          ),
          if (can(ctx, Permission.viewCashbox)) _Money(onOpen: onOpen),
          _Attention(onOpen: onOpen),
          const Padding(
            padding: EdgeInsetsDirectional.fromSTEB(4, 20, 0, 8),
            child: ShelfTitle('الأقسام'),
          ),
          _SectionGrid([
            for (final s in sections)
              (s.label, s.icon, _tone(s), () => onOpen(s)),
            if (sell)
              (
                'فواتير البيع',
                Icons.receipt_long_outlined,
                Tint.good,
                () => _push(context, const SalesHistoryScreen()),
              ),
          ]),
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

/// لون أيقونة القسم من ألوان الهوية: أخضر لما يُقبض، وبرتقالي لما يُدفع أو
/// يُطلب، وأزرق للباقي.
Tint _tone(Section s) => switch (s) {
  Section.sales || Section.cashbox => Tint.good,
  Section.customers || Section.expenses => Tint.warn,
  _ => Tint.info,
};

/// بطاقة اليوم بتدرج الهوية: المبيعات، وزر البيع، والبيع بالباركود.
class _Hero extends StatelessWidget {
  const _Hero({
    required this.name,
    required this.onInvoices,
    required this.onSell,
    required this.onScan,
  });
  final String name;
  final VoidCallback onInvoices;

  /// null لمن لا يبيع.
  final VoidCallback? onSell;
  final VoidCallback onScan;

  @override
  Widget build(BuildContext context) {
    final today = TodayScope.of(context);
    final (from, to) = dayRangeMs(DateTime.parse(today));
    final sales = AppScope.of(context).sales;
    final x = context.appColors;
    final t = context.texts;
    final soft = Colors.white.withValues(alpha: 0.85);
    Widget circle(double size, double alpha) => Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: Colors.white.withValues(alpha: alpha),
      ),
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
            color: x.heroStart.withValues(alpha: 0.22),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Material(
        clipBehavior: Clip.antiAlias,
        borderRadius: BorderRadius.circular(24),
        color: x.heroStart,
        child: Ink(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: AlignmentDirectional.topStart,
              end: AlignmentDirectional.bottomEnd,
              colors: [x.heroStart, x.heroEnd],
            ),
          ),
          child: Stack(
            children: [
              PositionedDirectional(
                end: -30,
                top: -30,
                child: circle(140, 0.08),
              ),
              PositionedDirectional(
                end: 40,
                bottom: -50,
                child: circle(110, 0.06),
              ),
              InkWell(
                onTap: onInvoices,
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Live<PeriodSales>(
                    on: today,
                    watch: () => sales.watchSummary(from, to),
                    builder: (context, v) {
                      final count = v?.count ?? 0;
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            'أهلًا $name',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: t.titleLarge?.copyWith(color: Colors.white),
                          ),
                          Text(
                            weekdayText(today),
                            style: t.bodyMedium?.copyWith(color: soft),
                          ),
                          const SizedBox(height: 16),
                          Text(
                            'مبيعات اليوم',
                            style: t.bodyMedium?.copyWith(color: soft),
                          ),
                          Row(
                            children: [
                              Flexible(
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: AlignmentDirectional.centerStart,
                                  child: Text(
                                    bidi(v == null ? '—' : v.total.format()),
                                    style: t.displaySmall?.copyWith(
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 11,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.18),
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                child: Text(
                                  count == 0
                                      ? 'لا فواتير بعد'
                                      : invoicesText(count),
                                  style: t.labelMedium?.copyWith(
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          if (onSell != null) ...[
                            const SizedBox(height: 18),
                            Row(
                              children: [
                                Expanded(
                                  child: FilledButton.icon(
                                    style: FilledButton.styleFrom(
                                      backgroundColor: Colors.white,
                                      foregroundColor: brandNavy,
                                    ),
                                    onPressed: onSell,
                                    icon: const Icon(Icons.point_of_sale),
                                    label: const Text('بيع جديد'),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                IconButton(
                                  tooltip: 'بيع بمسح الباركود',
                                  style: IconButton.styleFrom(
                                    backgroundColor: Colors.white.withValues(
                                      alpha: 0.18,
                                    ),
                                    foregroundColor: Colors.white,
                                    fixedSize: const Size(56, 54),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(14),
                                    ),
                                  ),
                                  onPressed: onScan,
                                  icon: const Icon(Icons.qr_code_scanner),
                                ),
                              ],
                            ),
                          ],
                        ],
                      );
                    },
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
    Widget cell(
      String label,
      String value,
      Section to,
      IconData icon,
      Color color,
    ) => Card(
      margin: EdgeInsets.zero,
      child: InkWell(
        onTap: () => onOpen(to),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              IconBubble(icon, color: color),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.texts.bodySmall,
                    ),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: AlignmentDirectional.centerStart,
                      child: Text(
                        bidi(value),
                        style: context.texts.titleMedium?.copyWith(
                          fontSize: 19,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Row(
        children: [
          Expanded(
            child: Live<Money>(
              watch: s.cashbox.watchCashBalance,
              builder: (_, v) => cell(
                'نقد الصندوق',
                v?.format() ?? '—',
                Section.cashbox,
                Icons.account_balance_wallet_outlined,
                context.appColors.success,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Live<(Money, int)>(
              watch: s.customers.watchTotalDebts,
              builder: (_, v) => cell(
                'ديون الزبائن',
                v?.$1.format() ?? '—',
                Section.customers,
                Icons.people_alt_outlined,
                context.appColors.warning,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// الأقسام بطاقات: أيقونة ملونة واسم تحتها.
class _SectionGrid extends StatelessWidget {
  const _SectionGrid(this.items);
  final List<(String, IconData, Tint, VoidCallback)> items;

  @override
  Widget build(BuildContext context) {
    final big = MediaQuery.textScalerOf(context).scale(10) > 13;
    final cols = MediaQuery.sizeOf(context).width > 600
        ? 4
        : big
        ? 2
        : 3;
    Widget cell((String, IconData, Tint, VoidCallback) x) => Card(
      margin: EdgeInsets.zero,
      child: InkWell(
        onTap: x.$4,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(6, 16, 6, 12),
          child: Column(
            children: [
              IconBubble(
                x.$2,
                color: tintColors(context, x.$3).solid,
                size: 50,
              ),
              const SizedBox(height: 9),
              Text(
                x.$1,
                textAlign: TextAlign.center,
                style: context.texts.labelLarge?.copyWith(
                  fontSize: 15,
                  height: 1.25,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return Column(
      children: [
        for (var i = 0; i < items.length; i += cols)
          Padding(
            padding: EdgeInsets.only(top: i == 0 ? 0 : 10),
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var k = i; k < i + cols; k++) ...[
                    if (k > i) const SizedBox(width: 10),
                    Expanded(
                      child: k < items.length
                          ? cell(items[k])
                          : const SizedBox.shrink(),
                    ),
                  ],
                ],
              ),
            ),
          ),
      ],
    );
  }
}
