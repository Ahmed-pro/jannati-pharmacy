import 'package:material_ui/material_ui.dart';

import 'app_services.dart';
import 'core/session.dart';
import 'core/permissions.dart';
import 'data/db/database.dart';
import 'ui/screens/firebase_setup_screen.dart';
import 'ui/screens/home_shell.dart';
import 'ui/screens/local_setup_screen.dart';
import 'ui/screens/login_screen.dart';
import 'ui/theme.dart';

class PharmaApp extends StatelessWidget {
  const PharmaApp({super.key, required this.services});

  final AppServices services;

  @override
  Widget build(BuildContext context) {
    return AppScope(
      services: services,
      child: ValueListenableBuilder<ThemeMode>(
        valueListenable: ThemeController.instance,
        builder: (context, mode, _) => MaterialApp(
          title: 'صيدلية جنتي',
          debugShowCheckedModeBanner: false,
          theme: buildTheme(),
          darkTheme: buildTheme(Brightness.dark),
          themeMode: mode,
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          builder: (context, child) => Directionality(
            textDirection: TextDirection.rtl,
            child: services.auth == null
                ? child!
                : _SessionHost(services: services, child: child!),
          ),
          home: services.auth == null
              ? FirebaseSetupScreen(error: services.firebaseError)
              : SignedInGate(
                  signedOut: services.isLocal
                      ? const LocalSignedOutGate()
                      : const LoginScreen(),
                ),
        ),
      ),
    );
  }
}

/// يوفّر SessionScope فوق كل الشاشات حسب المستخدم المسجّل حاليًا.
class _SessionHost extends StatefulWidget {
  const _SessionHost({required this.services, required this.child});
  final AppServices services;
  final Widget child;

  @override
  State<_SessionHost> createState() => _SessionHostState();
}

class _SessionHostState extends State<_SessionHost> {
  String? _deviceId;

  @override
  void initState() {
    super.initState();
    widget.services.db.deviceId().then((id) {
      if (mounted) setState(() => _deviceId = id);
    });
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<AppUser?>(
      valueListenable: widget.services.auth!.current,
      builder: (context, user, _) => SessionScope(
        session: user == null || _deviceId == null
            ? null
            : SessionContext(
                userId: user.id,
                deviceId: _deviceId!,
                role: user.role,
                permissions: parsePermissions(user.permissions),
              ),
        child: widget.child,
      ),
    );
  }
}
