import 'package:flutter_test/flutter_test.dart';
import 'package:pharmaflow/auth/auth_gateway.dart';
import 'package:pharmaflow/auth/auth_service.dart';
import 'package:pharmaflow/auth/local_auth_gateway.dart';
import 'package:pharmaflow/core/errors.dart';

import 'helpers.dart';

void main() {
  test(
    'النسخة المحلية: إنشاء المالك، الدخول، الخروج، واستعادة الجلسة',
    () async {
      final db = memoryDb();
      final gw = LocalAuthGateway(db);
      await gw.init();
      expect(await gw.hasAccounts(), isFalse);
      expect(
        () => gw.createOwner(name: 'أحمد', email: 'a@ph.ps', password: '123'),
        throwsA(isA<BusinessException>()),
      );
      await gw.createOwner(
        name: 'أحمد',
        email: 'A@ph.ps ',
        password: 'secret1',
      );
      expect(await gw.hasAccounts(), isTrue);
      expect(
        () => gw.createOwner(name: 'x', email: 'b@ph.ps', password: 'secret1'),
        throwsA(isA<BusinessException>()),
      );

      final auth = AuthService(db, gw);
      expect(
        () => auth.signIn('a@ph.ps', 'wrong!!'),
        throwsA(isA<AuthFailure>()),
      );
      final u = await auth.signIn('a@ph.ps', 'secret1');
      expect(u.role, 'owner');
      expect(u.displayName, 'أحمد');

      // إعادة تشغيل التطبيق: الجلسة محفوظة
      final gw2 = LocalAuthGateway(db);
      await gw2.init();
      expect((await AuthService(db, gw2).restoreSession())?.id, u.id);

      await auth.signOut();
      final gw3 = LocalAuthGateway(db);
      await gw3.init();
      expect(gw3.currentUid, isNull);
      // كلمة المرور غير مخزنة كنص
      final raw = await db.getSetting('local_accounts');
      expect(raw, isNot(contains('secret1')));
      await db.close();
    },
  );
}
