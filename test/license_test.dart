import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pharmaflow/app.dart';
import 'package:pharmaflow/app_services.dart';
import 'package:pharmaflow/auth/auth_service.dart';
import 'package:pharmaflow/core/errors.dart';
import 'package:pharmaflow/core/permissions.dart';
import 'package:pharmaflow/core/session.dart';
import 'package:pharmaflow/license/license.dart';
import 'package:pharmaflow/license/license_service.dart';

import 'fake_auth.dart';
import 'helpers.dart';
import 'license_codes.dart';

void main() {
  const device = testDevice;
  late Directory dir;
  late TestCodes codes;
  var now = DateTime(2027, 1, 10, 12);

  Future<String> issue({String d = device, String? e}) =>
      codes.issue(device: d, until: e);

  Future<LicenseService> open({
    bool existing = false,
    Future<DateTime?> Function()? trueTime,
  }) async {
    final s = LicenseService(
      file: File('${dir.path}/license.json'),
      deviceCode: device,
      publicKey: codes.publicKey,
      trueTime: trueTime,
      now: () => now,
    );
    await s.load(existingInstall: existing);
    return s;
  }

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('pf-lic');
    codes = await TestCodes.create();
    now = DateTime(2027, 1, 10, 12);
  });
  tearDown(() => dir.delete(recursive: true));

  test('كود من أداة إصدار الأكواد يقبله التطبيق بمفتاحه الحقيقي', () async {
    const code =
        'JN1.eyJkIjoiSzdRWE0tNEQyUEEiLCJuIjoi2LXZitiv2YTZitipINin2YTYtNmB2KfYoSIsImUiOiIyMDI3LTEyLTIzIn0.0H0V8VHG2ku2xLCBOBIyineyBJpVZaq70nuJT4qh0JK_F6GDytQ7kWeydXxlNiQvoVovkj2G2DXnchV8bFjvAg';
    final l = await readLicense(code);
    expect(l.device, device);
    expect(l.name, 'صيدلية الشفاء');
  });

  test('رقم الجهاز ثابت ومختلف بين الأجهزة', () {
    expect(deviceCodeFrom('a'), deviceCodeFrom('a'));
    expect(deviceCodeFrom('a'), isNot(deviceCodeFrom('b')));
    expect(deviceCodeFrom('a'), matches(RegExp(r'^[2-9A-Z]{5}-[2-9A-Z]{5}$')));
  });

  test('تثبيت جديد مقفل، ويُفتح بكود من رسالة كاملة ويبقى مفعّلًا', () async {
    var s = await open();
    expect(s.state, LicenseState.none);
    await s.activate('كود التفعيل\nالشفاء\n\n${await issue()}\n');
    expect(s.state, LicenseState.active);
    s = await open();
    expect(s.state, LicenseState.active);
    expect(s.daysLeft, isNull);
  });

  test('كود جهاز آخر أو معدّل أو منتهٍ يُرفض', () async {
    final s = await open();
    final other = await issue(d: 'AAAAA-BBBBB');
    final good = await issue(e: '2027-02-01');
    final p = good.split('.');
    final forged = TestCodes.encode(
      utf8.encode(jsonEncode({'d': device, 'n': 'x', 'e': '2099-01-01'})),
    );
    for (final bad in [
      'PH-1234',
      other,
      'JN1.$forged.${p[2]}',
      await issue(e: '2027-01-09'),
    ]) {
      await expectLater(s.activate(bad), throwsA(isA<LicenseException>()));
    }
    expect(s.state, LicenseState.none);
  });

  test('الانتهاء يحوّل للقراءة فقط، وإرجاع الساعة لا يفيد', () async {
    final s = await open();
    await s.activate(await issue(e: '2027-01-20'));
    expect(s.daysLeft, 10);
    now = DateTime(2027, 1, 20, 23);
    await s.refresh();
    expect(s.state, LicenseState.active);
    now = DateTime(2027, 1, 21, 1);
    await s.refresh();
    expect(s.isReadOnly, isTrue);
    now = DateTime(2027, 1, 1);
    final again = await open();
    expect(again.isReadOnly, isTrue);
    await again.activate(await issue(e: '2028-01-01'));
    expect(again.state, LicenseState.active);
  });

  test(
    'ساعة أُرجعت قبل الانتهاء وتُركت: تُكشف، ووقت الإنترنت يُنهي المدة',
    () async {
      DateTime? internet;
      final s = await open(trueTime: () async => internet);
      await s.activate(await issue(e: '2027-01-17'));
      var notified = 0;
      s.addListener(() => notified++);

      now = DateTime(2026, 1, 10);
      await s.refresh();
      expect(s.clockBehind, isTrue);
      expect(notified, 1);
      // بلا شبكة: لا تنتهي المدة، لكن الساعة الخاطئة معروفة.
      await s.syncClock();
      expect(s.state, LicenseState.active);
      internet = DateTime(2027, 1, 20);
      await s.syncClock();
      expect(s.isReadOnly, isTrue);

      // ومن صحّح ساعته لا يُحسب عليه شيء.
      now = DateTime(2027, 1, 20, 1);
      await s.refresh();
      expect(s.clockBehind, isFalse);
      expect(s.isReadOnly, isTrue);
    },
  );

  test('ساعة سبقت الوقت ثم صُحّحت: وقت الإنترنت يعيد المدة', () async {
    final s = await open(trueTime: () async => DateTime(2027, 1, 11));
    await s.activate(await issue(e: '2027-01-17'));
    now = DateTime(2027, 3, 1);
    await s.refresh();
    expect(s.isReadOnly, isTrue);
    now = DateTime(2027, 1, 11);
    await s.refresh();
    expect(s.clockBehind, isTrue);
    await s.syncClock();
    expect(s.clockBehind, isFalse);
    expect(s.state, LicenseState.active);
    expect(s.daysLeft, 6);
  });

  test('صيدلية تعمل من قبل: مهلة 14 يومًا ثم قراءة فقط', () async {
    var s = await open(existing: true);
    expect(s.state, LicenseState.grace);
    expect(s.daysLeft, 14);
    now = now.add(const Duration(days: 13));
    s = await open(existing: true);
    expect(s.state, LicenseState.grace);
    now = now.add(const Duration(days: 2));
    s = await open(existing: true);
    expect(s.isReadOnly, isTrue);
  });

  test('القراءة فقط تمنع التسجيل حتى للمالك وتسمح بالعرض والنسخ', () {
    const ctx = SessionContext(
      userId: 'u',
      deviceId: 'd',
      role: 'owner',
      readOnly: true,
    );
    for (final p in [Permission.sell, Permission.manageInventory]) {
      expect(
        () => requirePermission(ctx, p),
        throwsA(isA<BusinessException>()),
      );
    }
    requirePermission(ctx, Permission.viewReports);
    requirePermission(ctx, Permission.backupData);
  });

  testWidgets('شاشة التفعيل قبل أي شيء، وبعد الكود تظهر شاشة الدخول', (
    tester,
  ) async {
    final db = memoryDb();
    late LicenseService s;
    late String code;
    await tester.runAsync(() async {
      s = await open();
      code = await issue();
    });
    await tester.pumpWidget(
      PharmaApp(
        services: AppServices(
          db: db,
          auth: AuthService(db, FakeAuthGateway()),
          syncRunner: null,
          license: s,
        ),
      ),
    );
    await tester.pump();
    expect(find.text(device), findsOneWidget);
    await tester.enterText(find.byType(TextField), code);
    await tester.ensureVisible(find.text('تفعيل'));
    await tester.tap(find.text('تفعيل'));
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(s.state, LicenseState.active);
    expect(find.text(device), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
    await tester.runAsync(db.close);
  });
}
