import 'package:material_ui/material_ui.dart';

import '../../app_services.dart';
import '../../auth/auth_service.dart';
import '../../data/db/database.dart';
import '../sections.dart';
import '../widgets/sync_badge.dart';
import 'dashboard_screen.dart';
import 'section_pending_screen.dart';
import 'settings_screen.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.user});

  final AppUser user;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  Section _section = Section.dashboard;

  void _open(Section s) => setState(() => _section = s);

  Widget _body() => switch (_section) {
    Section.dashboard => DashboardScreen(user: widget.user, onOpen: _open),
    Section.settings => SettingsScreen(user: widget.user),
    _ => SectionPendingScreen(section: _section),
  };

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _section == Section.dashboard,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _open(Section.dashboard);
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(_section.label),
          actions: const [SyncBadge(), SizedBox(width: 8)],
        ),
        drawer: Drawer(
          child: SafeArea(
            child: ListView(
              children: [
                ListTile(
                  leading: const CircleAvatar(child: Icon(Icons.person)),
                  title: Text(
                    widget.user.displayName.isEmpty
                        ? widget.user.email
                        : widget.user.displayName,
                  ),
                  subtitle: Text(widget.user.roleLabel),
                ),
                const Divider(),
                for (final s in Section.values)
                  ListTile(
                    leading: Icon(s.icon),
                    title: Text(s.label),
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
              ],
            ),
          ),
        ),
        body: _body(),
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
    final auth = AppScope.of(context).auth!;
    return ValueListenableBuilder<AppUser?>(
      valueListenable: auth.current,
      builder: (context, user, _) => user == null
          ? signedOut
          : HomeShell(key: ValueKey(user.id), user: user),
    );
  }
}
