import 'package:material_ui/material_ui.dart';

import 'app_services.dart';
import 'ui/screens/firebase_setup_screen.dart';
import 'ui/screens/home_shell.dart';
import 'ui/screens/login_screen.dart';
import 'ui/theme.dart';

class PharmaApp extends StatelessWidget {
  const PharmaApp({super.key, required this.services});

  final AppServices services;

  @override
  Widget build(BuildContext context) {
    return AppScope(
      services: services,
      child: MaterialApp(
        title: 'إدارة الصيدلية',
        debugShowCheckedModeBanner: false,
        theme: buildTheme(),
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        builder: (context, child) =>
            Directionality(textDirection: TextDirection.rtl, child: child!),
        home: services.auth == null
            ? FirebaseSetupScreen(error: services.firebaseError)
            : const SignedInGate(signedOut: LoginScreen()),
      ),
    );
  }
}
