import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app_services.dart';
import '../../core/clock.dart';
import '../../data/db/database.dart';
import '../../data/repo/cart.dart';
import '../../data/repo/medicines_repo.dart';
import '../sections.dart';
import '../theme.dart';
import '../widgets/design.dart';
import 'activation_screen.dart';
import 'cashbox/cashbox_screen.dart';
import 'customers/customers_screen.dart';
import 'dashboard_screen.dart';
import 'employees/employees_screen.dart';
import 'expenses/expenses_screen.dart';
import 'inventory/inventory_screen.dart';
import 'medical/medical_screen.dart';
import 'purchases/purchases_screen.dart';
import 'reports/reports_screen.dart';
import 'sales/pos_screen.dart';
import 'settings_screen.dart';
import 'suppliers/suppliers_screen.dart';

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
  PosStart _posStart = PosStart.none;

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

  void _open(
    Section s, {
    StockFilter filter = StockFilter.all,
    PosStart start = PosStart.none,
  }) => setState(() {
    _section = s;
    _inventoryFilter = filter;
    _posStart = start;
  });

  void _home() => _open(Section.dashboard);

  Widget _body() => switch (_section) {
    Section.dashboard => DashboardScreen(user: widget.user, onOpen: _open),
    Section.sales => PosScreen(cart: _cart, start: _posStart),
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

  @override
  Widget build(BuildContext context) {
    final session = context
        .dependOnInheritedWidgetOfExactType<SessionScope>()
        ?.session;
    if (session == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    // البيع يأخذ الشاشة كاملة، ووقت الكتابة لا يبقى إلا ما يُكتب.
    final bar =
        _section != Section.sales &&
        MediaQuery.viewInsetsOf(context).bottom == 0;
    final license = AppScope.of(context).license;
    return PopScope(
      canPop: _section == Section.dashboard,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _home();
      },
      child: ColoredBox(
        color: context.colors.surface,
        child: Column(
          children: [
            Expanded(
              child: MediaQuery.removePadding(
                context: context,
                removeBottom: bar,
                child: ShellScope(
                  onBack:
                      _section == Section.sales ||
                          !tabSections.contains(_section)
                      ? _home
                      : null,
                  child: TodayScope(today: _today, child: _body()),
                ),
              ),
            ),
            if (bar) ...[
              if (license != null)
                LicenseBanner(
                  service: license,
                  demo: AppScope.of(context).isDemo,
                ),
              _TabBar(
                sections: [
                  for (final s in tabSections)
                    if (sectionAllowed(s, session)) s,
                ],
                current: _section,
                onOpen: _open,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// الشريط السفلي: الأقسام اليومية بجانب الإبهام، والبيع كبسولة خضراء بينها.
class _TabBar extends StatelessWidget {
  const _TabBar({
    required this.sections,
    required this.current,
    required this.onOpen,
  });
  final List<Section> sections;
  final Section current;
  final void Function(Section) onOpen;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final x = context.appColors;
    // قسم مفتوح من الرئيسية يبقى ضمنها.
    final at = sections.contains(current) ? current : Section.dashboard;
    return Material(
      color: c.surface,
      shape: Border(top: BorderSide(color: c.outlineVariant)),
      child: SafeArea(
        top: false,
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.15,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Row(
              children: [
                for (final s in sections)
                  Expanded(
                    flex: s == Section.sales ? 12 : 10,
                    child: Semantics(
                      button: true,
                      selected: s == at,
                      child: s == Section.sales
                          ? Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                                vertical: 9,
                              ),
                              child: Material(
                                color: x.success,
                                shape: const StadiumBorder(),
                                clipBehavior: Clip.antiAlias,
                                child: InkWell(
                                  onTap: () => onOpen(s),
                                  child: SizedBox(
                                    height: 50,
                                    child: Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        Icon(
                                          s.icon,
                                          size: 21,
                                          color: x.onSuccess,
                                        ),
                                        const SizedBox(width: 6),
                                        Text(
                                          s.label,
                                          style: context.texts.labelLarge
                                              ?.copyWith(color: x.onSuccess),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            )
                          : InkResponse(
                              onTap: () => onOpen(s),
                              radius: 44,
                              child: _tab(context, s, s == at),
                            ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _tab(BuildContext context, Section s, bool on) {
    final c = context.colors;
    final color = on ? c.primary : c.onSurfaceVariant;
    return SizedBox(
      height: 68,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 54,
            height: 30,
            decoration: ShapeDecoration(
              color: on ? c.primaryContainer : Colors.transparent,
              shape: const StadiumBorder(),
            ),
            child: Icon(s.icon, size: 23, color: color),
          ),
          const SizedBox(height: 3),
          Text(
            s.label,
            maxLines: 1,
            style: context.texts.labelMedium?.copyWith(
              fontSize: 12.5,
              height: 1.3,
              fontWeight: on ? FontWeight.w700 : FontWeight.w500,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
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
