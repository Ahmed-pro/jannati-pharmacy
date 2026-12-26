import 'package:flutter_test/flutter_test.dart';
import 'package:pharmaflow/auth/auth_gateway.dart';
import 'package:pharmaflow/auth/auth_service.dart';
import 'package:pharmaflow/auth/local_auth_gateway.dart';
import 'package:pharmaflow/core/errors.dart';
import 'package:pharmaflow/core/permissions.dart';
import 'package:pharmaflow/core/session.dart';

import 'helpers.dart';

void main() {
  test(
    'المالك يضيف موظفين بصلاحيات مخصصة، يوقفهم، ويغير كلمة المرور',
    () async {
      final db = memoryDb();
      final gw = LocalAuthGateway(db);
      await gw.init();
      await gw.createOwner(name: 'أحمد', email: 'ahmed', password: 'secret1');
      final auth = AuthService(db, gw);

      final perms = encodePermissions([
        Permission.sell,
        Permission.viewReports,
      ]);
      final uid = await gw.addMember(
        name: 'علي',
        login: 'Ali',
        password: 'pass123',
        role: 'cashier',
        permissions: perms,
      );
      expect(
        () => gw.addMember(
          name: 'x',
          login: 'ali',
          password: 'pass123',
          role: 'cashier',
          permissions: '',
        ),
        throwsA(isA<BusinessException>()),
      );
      expect(
        () => gw.addMember(
          name: 'x',
          login: 'boss2',
          password: 'pass123',
          role: 'owner',
          permissions: '',
        ),
        throwsA(isA<BusinessException>()),
      );

      final u = await auth.signIn('ali', 'pass123');
      expect(u.role, 'cashier');
      final ctx = await auth.sessionFor(u);
      expect(can(ctx, Permission.sell), isTrue);
      expect(can(ctx, Permission.viewReports), isTrue); // مخصص: مسموح
      expect(can(ctx, Permission.collectDebts), isFalse); // مخصص: ممنوع
      expect(
        () => requirePermission(ctx, Permission.manageCash),
        throwsA(isA<BusinessException>()),
      );
      await auth.signOut();

      // تعديل الصلاحيات والدور يظهر في الدخول التالي
      await gw.updateMember(
        uid,
        role: 'pharmacist',
        permissions: encodePermissions([Permission.manageInventory]),
      );
      final u2 = await auth.signIn('ali', 'pass123');
      final ctx2 = await auth.sessionFor(u2);
      expect(u2.role, 'pharmacist');
      expect(can(ctx2, Permission.manageInventory), isTrue);
      expect(can(ctx2, Permission.sell), isFalse);
      await auth.signOut();

      // كلمة مرور جديدة
      await gw.setPassword(uid, 'newpass');
      expect(() => auth.signIn('ali', 'pass123'), throwsA(isA<AuthFailure>()));
      await auth.signIn('ali', 'newpass');
      await auth.signOut();

      // الإيقاف يمنع الدخول
      await gw.updateMember(uid, active: false);
      expect(() => auth.signIn('ali', 'newpass'), throwsA(isA<AuthFailure>()));

      // المالك لا يُوقف ولا يتغير دوره
      final owner = (await gw.listMembers()).first;
      expect(owner.role, 'owner');
      expect(
        () => gw.updateMember(owner.uid, active: false),
        throwsA(isA<BusinessException>()),
      );
      expect(
        () => gw.updateMember(owner.uid, role: 'cashier'),
        throwsA(isA<BusinessException>()),
      );
      final o = await auth.signIn('ahmed', 'secret1');
      final octx = await auth.sessionFor(o);
      for (final p in Permission.values) {
        expect(can(octx, p), isTrue);
      }
    },
  );

  test('دون تخصيص تُطبق صلاحيات الدور الافتراضية', () {
    const c = SessionContext(userId: 'u', deviceId: 'd', role: 'cashier');
    expect(can(c, Permission.sell), isTrue);
    expect(can(c, Permission.viewPurchasePrice), isTrue);
    expect(can(c, Permission.viewCosts), isFalse);
    const p = SessionContext(userId: 'u', deviceId: 'd', role: 'pharmacist');
    expect(can(p, Permission.manageInventory), isTrue);
    expect(can(p, Permission.managePayroll), isFalse);
  });
}
