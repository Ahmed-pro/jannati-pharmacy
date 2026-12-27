import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pharmaflow/license/license.dart';
import 'package:pharmaflow/license/license_service.dart';
import 'package:pharmaflow/license/revocation.dart';

class _FakeRevocation implements RevocationSource {
  _FakeRevocation(this.answer);
  bool? answer;
  bool throws = false;

  @override
  Future<bool?> isRevoked(String deviceCode) async {
    if (throws) throw Exception('offline');
    return answer;
  }
}

void main() {
  const device = 'K7QXM-4D2PA';
  late Directory dir;
  late SimpleKeyPair keys;
  late String pub;
  final now = DateTime(2027, 1, 10, 12);

  String b64(List<int> b) => base64Url.encode(b).replaceAll('=', '');
  Future<String> issue() async {
    final head =
        'JN1.${b64(utf8.encode(jsonEncode({'d': device, 'n': 'الشفاء', 'e': '2027-12-31'})))}';
    final sig = await Ed25519().sign(utf8.encode(head), keyPair: keys);
    return '$head.${b64(sig.bytes)}';
  }

  Future<LicenseService> open() async {
    final s = LicenseService(
      file: File('${dir.path}/license.json'),
      deviceCode: device,
      publicKey: pub,
      now: () => now,
    );
    await s.load(existingInstall: false);
    return s;
  }

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('pf-rev');
    keys = await Ed25519().newKeyPair();
    pub = b64((await keys.extractPublicKey()).bytes);
  });
  tearDown(() => dir.delete(recursive: true));

  test('الإيقاف من السيرفر يقفل التطبيق، ويبقى مقفلًا دون شبكة', () async {
    final s = await open();
    await s.activate(await issue());
    expect(s.state, LicenseState.active);
    s.attachRevocation(_FakeRevocation(true));
    await s.checkRevocation();
    expect(s.state, LicenseState.readOnly);
    expect(s.revoked, isTrue);

    final again = await open();
    expect(again.revoked, isTrue);
    expect(again.state, LicenseState.readOnly);
    await expectLater(
      again.activate(await issue()),
      throwsA(isA<LicenseException>()),
    );
  });

  test('لا شبكة أو خطأ لا يغيّر شيئًا', () async {
    final s = await open();
    await s.activate(await issue());
    final rev = _FakeRevocation(null);
    s.attachRevocation(rev);
    await s.checkRevocation();
    expect(s.state, LicenseState.active);
    rev.throws = true;
    await s.checkRevocation();
    expect(s.state, LicenseState.active);
    expect(s.revoked, isFalse);
  });

  test('رفع الإيقاف من السيرفر يعيد التفعيل', () async {
    final s = await open();
    await s.activate(await issue());
    final rev = _FakeRevocation(true);
    s.attachRevocation(rev);
    await s.checkRevocation();
    rev.answer = false;
    await s.checkRevocation();
    expect(s.state, LicenseState.active);
    expect(s.revoked, isFalse);
  });
}
