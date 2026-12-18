import 'package:flutter_test/flutter_test.dart';
import 'package:pharmaflow/auth/auth_gateway.dart';
import 'package:pharmaflow/auth/auth_service.dart';
import 'package:pharmaflow/data/db/database.dart';

import 'fake_auth.dart';
import 'helpers.dart';

void main() {
  late AppDatabase db;
  late FakeAuthGateway gw;
  late AuthService auth;

  setUp(() {
    db = memoryDb();
    gw = FakeAuthGateway()..addAccount('a@ph.ps', 'secret1');
    auth = AuthService(db, gw);
  });
  tearDown(() => db.close());

  test('تسجيل الدخول يحفظ العضوية محليًا ويسجل في سجل التدقيق', () async {
    final u = await auth.signIn('a@ph.ps', 'secret1');
    expect(u.role, 'owner');
    expect(auth.current.value?.id, u.id);
    final audit = await db.select(db.auditLog).get();
    expect(audit.single.action, 'login');
    expect(audit.single.createdBy, u.id);
    // سجل التدقيق يدخل طابور المزامنة
    expect((await outbox(db)).single.entityTable, 'audit_log');
  });

  test('كلمة مرور خاطئة ⇒ رسالة واضحة', () async {
    expect(
      () => auth.signIn('a@ph.ps', 'x'),
      throwsA(
        isA<AuthFailure>().having((e) => e.message, 'm', contains('غير صحيحة')),
      ),
    );
  });

  test('حساب غير مفعّل أو ليس عضوًا ⇒ رفض وتسجيل خروج', () async {
    gw.addAccount('b@ph.ps', 'p', active: false);
    gw.addAccount('c@ph.ps', 'p', member: false);
    for (final e in ['b@ph.ps', 'c@ph.ps']) {
      await expectLater(
        auth.signIn(e, 'p'),
        throwsA(
          isA<AuthFailure>().having(
            (x) => x.message,
            'm',
            contains('غير مفعّل'),
          ),
        ),
      );
      expect(gw.currentUid, isNull);
    }
  });

  test('أول دخول دون إنترنت ⇒ رسالة أن الإنترنت مطلوب', () async {
    gw.online = false;
    expect(
      () => auth.signIn('a@ph.ps', 'secret1'),
      throwsA(
        isA<AuthFailure>().having((e) => e.message, 'm', contains('إنترنت')),
      ),
    );
  });

  test('إعادة فتح التطبيق دون إنترنت بعد دخول سابق ⇒ يعمل', () async {
    final u = await auth.signIn('a@ph.ps', 'secret1');
    // إعادة تشغيل التطبيق
    gw.online = false;
    final auth2 = AuthService(db, gw);
    final restored = await auth2.restoreSession();
    expect(restored?.id, u.id);
    await auth2.refreshMembership(); // لا يفشل دون إنترنت
    expect(auth2.current.value?.id, u.id);
  });

  test('إلغاء العضوية من المالك ⇒ خروج عند أول اتصال', () async {
    final u = await auth.signIn('a@ph.ps', 'secret1');
    gw.members[u.id] = MemberProfile(
      uid: u.id,
      email: 'a@ph.ps',
      displayName: '',
      role: 'owner',
      active: false,
    );
    await auth.refreshMembership();
    expect(auth.current.value, isNull);
    expect(gw.currentUid, isNull);
    // ولا يمكن استعادة الجلسة دون إنترنت بعدها
    gw.persistedUid = u.id;
    expect(await AuthService(db, gw).restoreSession(), isNull);
  });

  test('تسجيل الخروج يُسجل في التدقيق', () async {
    await auth.signIn('a@ph.ps', 'secret1');
    await auth.signOut();
    final actions = (await db.select(db.auditLog).get())
        .map((a) => a.action)
        .toList();
    expect(actions, ['login', 'logout']);
    expect(roleLabels['owner'], 'مالك');
  });
}
