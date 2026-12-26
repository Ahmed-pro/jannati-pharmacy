import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart' as c;

/// المفتاح العام للمطوّر. الأكواد تُوقّع بالمفتاح الخاص المقابل، وهو خارج
/// التطبيق وخارج المستودع، فلا يستطيع أحد صنع كود من التطبيق نفسه.
const licensePublicKey = String.fromEnvironment(
  'LICENSE_PUBLIC_KEY',
  defaultValue: 'tYHCgTGswqjltI3m4Lh0DCkJKw2HxH0toc9jzDAA_Lc',
);

const licensePrefix = 'JN1';

/// رقم الجهاز كما يظهر للصيدلية: "K7QXM-4D2PA". مشتق من معرّف الجهاز نفسه
/// وليس من قاعدة البيانات، فنسخ البيانات لجهاز آخر لا ينقل التفعيل.
String deviceCodeFrom(String hardwareId) {
  // بلا حروف تلتبس (0/O و1/I/L).
  const alphabet = '23456789ABCDEFGHJKMNPQRSTUVWXYZ';
  final bytes = sha256.convert(utf8.encode('jannati:$hardwareId')).bytes;
  final s = [for (final b in bytes.take(10)) alphabet[b % 31]].join();
  return '${s.substring(0, 5)}-${s.substring(5)}';
}

/// محتوى كود التفعيل.
class License {
  const License({required this.device, required this.name, this.expiry});
  final String device;

  /// اسم الصيدلية المرخّص لها.
  final String name;

  /// آخر يوم صالح YYYY-MM-DD، أو null لترخيص دائم.
  final String? expiry;
}

class LicenseException implements Exception {
  const LicenseException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// يستخرج الكود من نص ملصوق (رسالة واتساب كاملة مثلًا).
String? extractCode(String text) {
  final re = RegExp('$licensePrefix\\.[A-Za-z0-9_-]+\\.[A-Za-z0-9_-]{86}');
  return re.firstMatch(text)?.group(0) ??
      re.firstMatch(text.replaceAll(RegExp(r'\s'), ''))?.group(0);
}

/// يتحقق من توقيع الكود ويقرأه، دون إنترنت.
Future<License> readLicense(
  String code, {
  String publicKey = licensePublicKey,
}) async {
  const bad = LicenseException('الكود غير صحيح. انسخه كاملًا والصقه من جديد');
  final parts = code.split('.');
  if (parts.length != 3 || parts.first != licensePrefix) throw bad;
  try {
    List<int> dec(String s) => base64Url.decode(base64Url.normalize(s));
    final ok = await c.Ed25519().verify(
      utf8.encode('${parts[0]}.${parts[1]}'),
      signature: c.Signature(
        dec(parts[2]),
        publicKey: c.SimplePublicKey(
          dec(publicKey),
          type: c.KeyPairType.ed25519,
        ),
      ),
    );
    if (!ok) throw bad;
    final j = jsonDecode(utf8.decode(dec(parts[1]))) as Map<String, dynamic>;
    return License(
      device: j['d'] as String,
      name: j['n'] as String,
      expiry: j['e'] as String?,
    );
  } on LicenseException {
    rethrow;
  } catch (_) {
    throw bad;
  }
}
