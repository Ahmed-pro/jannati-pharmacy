import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app_services.dart';
import '../../auth/auth_service.dart';
import '../../core/clock.dart';
import '../../data/db/database.dart';
import '../../data/repo/cart.dart';
import '../../data/repo/medicines_repo.dart';
import '../sections.dart';
import '../theme.dart';
import '../widgets/brand.dart';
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

  final _drawer = GlobalKey<DrawerControllerState>();
  bool _drawerOpen = false;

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
    // تنبيه التفعيل أسفل الأقسام، عدا البيع ووقت الكتابة.
    final license = AppScope.of(context).license;
    final banner =
        license != null &&
        _section != Section.sales &&
        MediaQuery.viewInsetsOf(context).bottom == 0;
    return PopScope(
      canPop: _section == Section.dashboard,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _drawerOpen ? _drawer.currentState!.close() : _home();
      },
      // بلا Scaffold هنا: رسائل الحفظ تظهر فوق أزرار شاشة القسم لا عليها.
      child: Stack(
        children: [
          ColoredBox(
            color: context.appColors.shelf,
            child: Column(
              children: [
                Expanded(
                  child: MediaQuery.removePadding(
                    context: context,
                    removeBottom: banner,
                    child: ShellScope(
                      onMenu: () {
                        FocusManager.instance.primaryFocus?.unfocus();
                        _drawer.currentState!.open();
                      },
                      child: TodayScope(today: _today, child: _body()),
                    ),
                  ),
                ),
                if (banner)
                  SafeArea(
                    top: false,
                    child: LicenseBanner(
                      service: license,
                      demo: AppScope.of(context).isDemo,
                    ),
                  ),
              ],
            ),
          ),
          DrawerController(
            key: _drawer,
            alignment: DrawerAlignment.start,
            drawerCallback: (open) => _drawerOpen = open,
            child: _SectionsDrawer(
              user: widget.user,
              sections: [
                for (final s in Section.values)
                  if (sectionAllowed(s, session)) s,
              ],
              current: _section,
              onOpen: _open,
            ),
          ),
        ],
      ),
    );
  }
}

/// قائمة كل الأقسام: رأس بتدرج الهوية فيه الشعار والمستخدم، وتحته الأقسام.
class _SectionsDrawer extends StatelessWidget {
  const _SectionsDrawer({
    required this.user,
    required this.sections,
    required this.current,
    required this.onOpen,
  });
  final AppUser user;
  final List<Section> sections;
  final Section current;
  final void Function(Section) onOpen;

  @override
  Widget build(BuildContext context) {
    final x = context.appColors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Drawer(
      child: SafeArea(
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          children: [
            Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsetsDirectional.fromSTEB(18, 16, 8, 14),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                gradient: LinearGradient(
                  begin: AlignmentDirectional.topStart,
                  end: AlignmentDirectional.bottomEnd,
                  colors: [x.heroStart, x.heroEnd],
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const BrandLogo.word(width: 92, onDark: true),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              user.displayName.isEmpty
                                  ? user.email
                                  : user.displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.texts.titleMedium?.copyWith(
                                color: Colors.white,
                              ),
                            ),
                            Text(
                              user.roleLabel,
                              style: context.texts.bodySmall?.copyWith(
                                color: Colors.white.withValues(alpha: 0.85),
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: dark ? 'الوضع الفاتح' : 'الوضع الليلي',
                        color: Colors.white,
                        icon: Icon(
                          dark
                              ? Icons.light_mode_outlined
                              : Icons.dark_mode_outlined,
                        ),
                        onPressed: () => ThemeController.instance.set(
                          dark ? ThemeMode.light : ThemeMode.dark,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            for (final s in sections)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 1),
                child: ListTile(
                  leading: Icon(s.icon),
                  title: Text(s.label),
                  selected: s == current,
                  onTap: () {
                    Navigator.of(context).pop();
                    onOpen(s);
                  },
                ),
              ),
          ],
        ),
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
