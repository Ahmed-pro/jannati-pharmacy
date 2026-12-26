import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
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

void main() {
  const device = 'K7QXM-4D2PA';
  late Directory dir;
  late SimpleKeyPair keys;
  late String pub;
  var now = DateTime(2027, 1, 10, 12);

  String b64(List<int> b) => base64Url.encode(b).replaceAll('=', '');
  Future<String> issue({String d = device, String? e}) async {
    final head =
        'JN1.${b64(utf8.encode(jsonEncode({'d': d, 'n': 'الشفاء', 'e': ?e})))}';
    final sig = await Ed25519().sign(utf8.encode(head), keyPair: keys);
    return '$head.${b64(sig.bytes)}';
  }

  Future<LicenseService> open({bool existing = false}) async {
    final s = LicenseService(
      file: File('${dir.path}/license.json'),
      deviceCode: device,
      publicKey: pub,
      now: () => now,
    );
    await s.load(existingInstall: existing);
    return s;
  }

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('pf-lic');
    keys = await Ed25519().newKeyPair();
    pub = b64((await keys.extractPublicKey()).bytes);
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
    final forged = b64(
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
