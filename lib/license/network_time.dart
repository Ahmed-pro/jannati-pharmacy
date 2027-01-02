import 'dart:io';

/// الوقت الحقيقي من رأس `Date`، أو null بلا شبكة. لا يُرسل أي بيانات.
///
/// العنوان هو الذي يفحص به أندرويد الاتصال. بلا https عمدًا: ساعة جهاز خاطئة
/// ترفض الشهادات، وهي الحالة المطلوب كشفها.
Future<DateTime?> networkTime([
  String url = 'http://connectivitycheck.gstatic.com/generate_204',
]) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
  try {
    final response = await client
        .getUrl(Uri.parse(url))
        .then((request) => request.close())
        .timeout(const Duration(seconds: 10));
    // غير 204: صفحة دخول لشبكة عامة، ولا يُعتمد على ساعتها.
    return response.statusCode == HttpStatus.noContent
        ? response.headers.date
        : null;
  } catch (_) {
    return null;
  } finally {
    client.close(force: true);
  }
}
