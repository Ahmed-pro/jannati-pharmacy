import 'package:material_ui/material_ui.dart';

import 'app_services.dart';
import 'core/session.dart';
import 'core/permissions.dart';
import 'license/license_service.dart';
import 'ui/screens/activation_screen.dart';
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
              : _LicenseGate(
                  license: services.license,
                  child: SignedInGate(
                    signedOut: services.isLocal
                        ? const LocalSignedOutGate()
                        : const LoginScreen(),
                  ),
                ),
        ),
      ),
    );
  }
}

/// تثبيت جديد بلا كود لا يصل إلى أي شاشة أخرى.
class _LicenseGate extends StatelessWidget {
  const _LicenseGate({required this.license, required this.child});
  final LicenseService? license;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final l = license;
    if (l == null) return child;
    return ListenableBuilder(
      listenable: l,
      builder: (context, _) =>
          l.state == LicenseState.none ? ActivationScreen(service: l) : child,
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
    final auth = widget.services.auth!;
    final license = widget.services.license;
    return ListenableBuilder(
      listenable: Listenable.merge([auth.current, license]),
      builder: (context, _) {
        final user = auth.current.value;
        return SessionScope(
          session: user == null || _deviceId == null
              ? null
              : SessionContext(
                  userId: user.id,
                  deviceId: _deviceId!,
                  role: user.role,
                  permissions: parsePermissions(user.permissions),
                  readOnly: license?.isReadOnly ?? false,
                ),
          child: widget.child,
        );
      },
    );
  }
}
