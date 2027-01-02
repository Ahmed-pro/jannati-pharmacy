import '../../auth/auth_service.dart';
import '../../auth/local_auth_gateway.dart';
import '../../core/demo_build.dart';
import '../db/database.dart';
import 'demo_data.dart' show databaseHasBusinessData;
import 'trial_data.dart';

const _seededKey = 'demo_seeded';

/// يجهّز النسخة التجريبية بعد أول كود: حساب جاهز وبيانات وهمية، ثم تظهر شاشة
/// الدخول. إن انقطع التجهيز يُكمل في الفتح التالي.
Future<void> prepareDemo(
  AppDatabase db,
  LocalAuthGateway gateway,
  AuthService auth,
) async {
  if (await db.getSetting(_seededKey) != null) return;
  if (!await gateway.hasAccounts()) {
    await gateway.createOwner(
      name: 'مستخدم تجريبي',
      email: demoLogin,
      password: demoPassword,
    );
  }
  if (!await databaseHasBusinessData(db)) {
    final user = await auth.signIn(demoLogin, demoPassword);
    await loadTrialData(db, await auth.sessionFor(user));
    await auth.signOut();
  }
  await db.setSetting(_seededKey, '1');
}
