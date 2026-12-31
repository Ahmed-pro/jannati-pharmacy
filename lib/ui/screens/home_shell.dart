import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app_services.dart';
import '../../auth/auth_service.dart';
import '../../core/clock.dart';
import '../../data/db/database.dart';
import '../../data/repo/cart.dart';
import '../../data/repo/medicines_repo.dart';
import '../sections.dart';
import '../widgets/sync_badge.dart';
import 'activation_screen.dart';
import 'cashbox/cashbox_screen.dart';
import 'customers/customers_screen.dart';
import 'dashboard_screen.dart';
import 'employees/employees_screen.dart';
import 'expenses/expenses_screen.dart';
import 'inventory/inventory_screen.dart';
import 'medical/medical_screen.dart';
import 'purchases/purchases_screen.dart';
import 'sales/pos_screen.dart';
import 'sales/sales_history_screen.dart';
import '../../data/reports/reports_service.dart';
import 'reports/report_view_screen.dart';
import 'reports/reports_screen.dart';
import 'settings_screen.dart';
import 'suppliers/suppliers_screen.dart';
import '../widgets/brand.dart';
import 'inventory/import_medicines_screen.dart';
import '../../core/permissions.dart';
import '../theme.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.user, this.clock = const Clock()});

  final AppUser user;
  final Clock clock;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  /// يوم الأرقام المعروضة. التطبيق يبقى مفتوحًا بعد منتصف الليل، فتنتقل
  /// «مبيعات اليوم» وبقية الشاشات لليوم الجديد وحدها.
  late String _today = widget.clock.todayLocal();
  Timer? _midnight;

  Section _section = Section.dashboard;
  StockFilter _inventoryFilter = StockFilter.all;

  /// سلة البيع تبقى محفوظة أثناء التنقل بين الأقسام.
  final _cart = Cart();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _waitMidnight();
  }

  @override
  void dispose() {
    _midnight?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _cart.dispose();
    super.dispose();
  }

  void _waitMidnight() {
    _midnight?.cancel();
    final now = DateTime.fromMillisecondsSinceEpoch(widget.clock.nowMs());
    final next = DateTime(now.year, now.month, now.day + 1);
    _midnight = Timer(
      next.difference(now) + const Duration(seconds: 1),
      _checkDay,
    );
  }

  void _checkDay() {
    final day = widget.clock.todayLocal();
    if (day != _today) setState(() => _today = day);
    _waitMidnight();
  }

  /// المؤقت يتوقف والجوال نائم.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _checkDay();
  }

  void _open(Section s, {StockFilter filter = StockFilter.all}) => setState(() {
    _section = s;
    _inventoryFilter = filter;
  });

  Widget _body() => switch (_section) {
    Section.dashboard => DashboardScreen(user: widget.user, onOpen: _open),
    Section.sales => PosScreen(cart: _cart),
    Section.inventory => InventoryScreen(
      key: ValueKey(_inventoryFilter),
      initialFilter: _inventoryFilter,
    ),
    Section.purchases => const PurchasesScreen(),
    Section.suppliers => const SuppliersScreen(),
    Section.customers => const CustomersScreen(),
    Section.cashbox => const CashboxScreen(),
    Section.expenses => const ExpensesScreen(),
    Section.employees => const EmployeesScreen(),
    Section.medical => const MedicalScreen(),
    Section.reports => const ReportsScreen(),
    Section.settings => SettingsScreen(user: widget.user),
  };

  List<Widget> _actions() => [
    if (_section == Section.inventory &&
        can(SessionScope.of(context), Permission.manageInventory))
      IconButton(
        tooltip: 'استيراد من Excel',
        icon: const Icon(Icons.upload_file),
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const ImportMedicinesScreen()),
        ),
      ),
    if (_section == Section.inventory &&
        can(SessionScope.of(context), Permission.viewReports))
      IconButton(
        tooltip: 'طباعة المخزون (PDF أو Excel)',
        icon: const Icon(Icons.print_outlined),
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => const ReportViewScreen(kind: ReportKind.inventory),
          ),
        ),
      ),
    if (_section == Section.sales)
      IconButton(
        tooltip: 'فواتير البيع',
        icon: const Icon(Icons.receipt_long_outlined),
        onPressed: () => Navigator.of(
          context,
        ).push(MaterialPageRoute(builder: (_) => const SalesHistoryScreen())),
      ),
    const SyncBadge(),
    const SizedBox(width: 8),
  ];

  @override
  Widget build(BuildContext context) {
    final session = context
        .dependOnInheritedWidgetOfExactType<SessionScope>()
        ?.session;
    if (session == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    return PopScope(
      canPop: _section == Section.dashboard,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _open(Section.dashboard);
      },
      child: Scaffold(
        appBar: AppBar(title: Text(_section.label), actions: _actions()),
        drawer: _drawer(context),
        body: Column(
          children: [
            if (AppScope.of(context).license case final l?)
              LicenseBanner(service: l, demo: AppScope.of(context).isDemo),
            Expanded(
              child: TodayScope(today: _today, child: _body()),
            ),
          ],
        ),
      ),
    );
  }

  Widget _drawer(BuildContext context) => Drawer(
    child: SafeArea(
      child: ListView(
        children: [
          Container(
            margin: const EdgeInsets.fromLTRB(12, 12, 12, 8),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              gradient: LinearGradient(
                begin: AlignmentDirectional.topStart,
                end: AlignmentDirectional.bottomEnd,
                colors: [
                  context.appColors.heroStart,
                  context.appColors.heroEnd,
                ],
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    BrandLogo(size: 48),
                    SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        brandName,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 21,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    CircleAvatar(
                      radius: 18,
                      backgroundColor: Colors.white.withValues(alpha: 0.2),
                      child: const Icon(Icons.person, color: Colors.white),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.user.displayName.isEmpty
                                ? widget.user.email
                                : widget.user.displayName,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w600,
                              fontSize: 16,
                            ),
                          ),
                          Text(
                            widget.user.roleLabel,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.8),
                            ),
                          ),
                        ],
                      ),
                    ),
                    ValueListenableBuilder<ThemeMode>(
                      valueListenable: ThemeController.instance,
                      builder: (context, mode, _) {
                        final isDark =
                            Theme.of(context).brightness == Brightness.dark;
                        return IconButton(
                          tooltip: isDark ? 'الوضع الفاتح' : 'الوضع الليلي',
                          color: Colors.white,
                          icon: Icon(
                            isDark
                                ? Icons.light_mode_outlined
                                : Icons.dark_mode_outlined,
                          ),
                          onPressed: () => ThemeController.instance.set(
                            isDark ? ThemeMode.light : ThemeMode.dark,
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ],
            ),
          ),
          for (final s in Section.values)
            if (sectionAllowed(s, SessionScope.of(context)))
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 1,
                ),
                child: ListTile(
                  leading: Icon(s.icon),
                  title: Text(
                    s.label,
                    style: TextStyle(
                      fontWeight: s == _section ? FontWeight.bold : null,
                    ),
                  ),
                  selected: s == _section,
                  trailing: s.isAvailable
                      ? null
                      : Text(
                          'المرحلة ${s.phase}',
                          style: Theme.of(context).textTheme.labelSmall,
                        ),
                  onTap: () {
                    Navigator.of(context).pop();
                    _open(s);
                  },
                ),
              ),
          const Divider(),
          const DeveloperCredit(),
        ],
      ),
    ),
  );
}

/// غلاف يتحقق من المستخدم الحالي.
class SignedInGate extends StatelessWidget {
  const SignedInGate({super.key, required this.signedOut});

  final Widget signedOut;

  @override
  Widget build(BuildContext context) {
    final auth = AppScope.of(context).auth;
    return ValueListenableBuilder<AppUser?>(
      valueListenable: auth.current,
      builder: (context, user, _) => user == null
          ? signedOut
          : HomeShell(key: ValueKey(user.id), user: user),
    );
  }
}
