import 'dart:convert';

import 'package:cryptography/cryptography.dart';

const testDevice = 'K7QXM-4D2PA';

/// أكواد تفعيل موقّعة بمفتاح للاختبار.
class TestCodes {
  TestCodes._(this._keys, this.publicKey);
  final SimpleKeyPair _keys;
  final String publicKey;

  static String encode(List<int> b) => base64Url.encode(b).replaceAll('=', '');

  static Future<TestCodes> create() async {
    final keys = await Ed25519().newKeyPair();
    return TestCodes._(keys, encode((await keys.extractPublicKey()).bytes));
  }

  /// [until] آخر يوم صالح YYYY-MM-DD، أو null لكود دائم.
  Future<String> issue({String device = testDevice, String? until}) async {
    final body = jsonEncode({'d': device, 'n': 'الشفاء', 'e': ?until});
    final head = 'JN1.${encode(utf8.encode(body))}';
    final sig = await Ed25519().sign(utf8.encode(head), keyPair: _keys);
    return '$head.${encode(sig.bytes)}';
  }
}
