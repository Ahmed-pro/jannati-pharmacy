import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pharmaflow/license/network_time.dart';

// ملف مستقل: اختبارات الشاشات تمنع HttpClient الحقيقي في ملفها كله.
void main() {
  test(
    'وقت الإنترنت من رأس الرد، ولا يُؤخذ من صفحة دخول أو بلا شبكة',
    () async {
      final real = DateTime.utc(2027, 1, 10, 12, 30);
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) {
        request.response
          ..statusCode = request.uri.path == '/204' ? 204 : 200
          ..headers.date = real;
        request.response.close();
      });
      final at = 'http://127.0.0.1:${server.port}';
      expect(await networkTime('$at/204'), real);
      expect(await networkTime('$at/login'), isNull);
      await server.close(force: true);
      expect(await networkTime('$at/204'), isNull);
    },
  );
}
