import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pharmaflow/core/errors.dart';
import 'package:pharmaflow/core/ids.dart';
import 'package:pharmaflow/core/money.dart';
import 'package:pharmaflow/data/repo/customers_repo.dart';
import 'package:pharmaflow/printing/escpos.dart';
import 'package:pharmaflow/printing/print_settings.dart';
import 'package:pharmaflow/printing/printer_service.dart';
import 'package:pharmaflow/printing/receipt.dart';

import 'phase2_helpers.dart';
import 'reports_test.dart' show testFonts;

/// صورة RGBA بيضاء شفافة مع نقاط سوداء محددة.
Uint8List image(int w, int h, List<(int, int)> black) {
  final px = Uint8List(w * h * 4);
  for (var i = 0; i < w * h; i++) {
    px[i * 4] = 255;
    px[i * 4 + 1] = 255;
    px[i * 4 + 2] = 255;
    px[i * 4 + 3] = 255;
  }
  for (final (x, y) in black) {
    final i = (y * w + x) * 4;
    px[i] = 0;
    px[i + 1] = 0;
    px[i + 2] = 0;
  }
  return px;
}

/// خادم يحاكي طابعة شبكة ويجمع ما يصله.
Future<(ServerSocket, Future<Uint8List>)> fakePrinter() async {
  final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final received = server.first.then((socket) async {
    final b = BytesBuilder();
    await for (final chunk in socket) {
      b.add(chunk);
    }
    return b.toBytes();
  });
  return (server, received);
}

void main() {
  group('ESC/POS', () {
    test('تحويل الصورة لأبيض وأسود وقص الأسطر البيضاء في النهاية', () {
      final mono = toMono(image(10, 4, [(0, 0), (9, 1)]), 10, 4, maxWidth: 384);
      expect(mono.width, 10);
      expect(mono.height, 2); // السطران الأخيران أبيضان
      expect(mono.bytesPerRow, 2);
      expect(mono.isBlack(0, 0), isTrue);
      expect(mono.isBlack(1, 0), isFalse);
      expect(mono.isBlack(9, 1), isTrue);
      expect(mono.bits, [0x80, 0x00, 0x00, 0x40]);
    });

    test('الشفاف يُعامل كورق أبيض، والعرض يُقص لعرض رأس الطابعة', () {
      final px = image(400, 1, [(0, 0), (5, 0), (399, 0)]);
      px[3] = 0; // النقطة الأولى شفافة
      final mono = toMono(px, 400, 1, maxWidth: 384);
      expect(mono.width, 384);
      expect(mono.height, 1);
      expect(mono.isBlack(0, 0), isFalse);
      expect(mono.isBlack(5, 0), isTrue);
      // نقطة خارج العرض فقط ⇒ لا حبر ⇒ صورة فارغة.
      expect(
        toMono(image(400, 1, [(399, 0)]), 400, 1, maxWidth: 384).height,
        0,
      );
    });

    test('أوامر الطباعة: تهيئة، دفعات GS v 0، تقديم، قص', () {
      final mono = toMono(
        image(16, 300, [for (var y = 0; y < 300; y++) (y % 16, y)]),
        16,
        300,
        maxWidth: 384,
      );
      final bytes = escPosRaster(mono, bandRows: 128);
      expect(bytes.sublist(0, 2), [0x1B, 0x40]);
      // الدفعة الأولى: عرض 2 بايت، 128 سطرًا.
      expect(bytes.sublist(2, 10), [0x1D, 0x76, 0x30, 0x00, 2, 0, 128, 0]);
      // 3 دفعات: 128 + 128 + 44.
      var headers = 0;
      for (var i = 0; i + 3 < bytes.length; i++) {
        if (bytes[i] == 0x1D && bytes[i + 1] == 0x76 && bytes[i + 2] == 0x30) {
          headers++;
        }
      }
      expect(headers, 3);
      expect(bytes.length, 2 + 3 * 8 + 300 * 2 + 3 + 4);
      expect(bytes.sublist(bytes.length - 7), [
        0x1B,
        0x64,
        4,
        0x1D,
        0x56,
        0x42,
        0x00,
      ]);
    });

    test('عرض الورق', () {
      expect(dotsForPaper(58), 384);
      expect(dotsForPaper(80), 576);
    });
  });

  group('طابعة الشبكة', () {
    test('ترسل البايتات كاملة', () async {
      final (server, received) = await fakePrinter();
      final data = Uint8List.fromList(List.generate(100000, (i) => i % 251));
      await NetworkTransport('127.0.0.1', server.port).send(data);
      expect(await received, data);
      await server.close();
    });

    test('رسالة واضحة إذا كانت الطابعة غير متاحة', () async {
      final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = s.port;
      await s.close();
      await expectLater(
        NetworkTransport('127.0.0.1', port).send(Uint8List(1)),
        throwsA(
          isA<BusinessException>().having(
            (e) => e.message,
            'message',
            contains('تعذر الاتصال بالطابعة'),
          ),
        ),
      );
    });
  });

  group('فاتورة البيع', () {
    late Env e;
    setUp(() async => e = await Env.create());
    tearDown(() => e.db.close());

    test('الإعدادات تُحفظ وتُقرأ، والخاطئة تُرفض', () async {
      expect((await PrintSettings.load(e.db)).kind, PrinterKind.system);
      const bad = PrintSettings(kind: PrinterKind.network, host: '');
      expect(() => bad.save(e.db), throwsA(isA<BusinessException>()));
      await const PrintSettings(
        pharmacyName: 'صيدلية الشفاء',
        kind: PrinterKind.network,
        host: '192.168.1.50',
        paperMm: 80,
        autoPrint: true,
      ).save(e.db);
      final s = await PrintSettings.load(e.db);
      expect(s.pharmacyName, 'صيدلية الشفاء');
      expect(s.kind, PrinterKind.network);
      expect(s.host, '192.168.1.50');
      expect(s.port, 9100);
      expect(s.paperMm, 80);
      expect(s.autoPrint, isTrue);
    });

    test('الصنف المصروف من تشغيلتين يظهر سطرًا واحدًا', () async {
      final med = await e.medicine('Panadol', sale: '12.50');
      await e.opening(med, 2, expiry: '01/2099', batch: 'A');
      await e.opening(med, 5, expiry: '06/2099', batch: 'B');
      final c = await e.customers.create(
        e.ctx,
        const CustomerInput(name: 'أبو سامي'),
      );
      final r = await e.sales.post(
        e.ctx,
        e.sale(newId(), [(med, 4, '12.50')], method: 'credit', customerId: c),
      );
      final d = await loadReceipt(e.db, r.invoiceId);
      expect(d.lines.length, 1);
      expect(d.lines.single.qty, 4);
      expect(d.lines.single.total, Money.parse('50'));
      expect(d.total, Money.parse('50'));
      expect(d.customerName, 'أبو سامي');
      expect(d.method, 'credit');
    });

    test('الطباعة على طابعة شبكة من البداية للنهاية', () async {
      final med = await e.medicine('Brufen 400mg', sale: '9');
      final med2 = await e.medicine('فيتامين سي', sale: '15');
      await e.opening(med, 10);
      await e.opening(med2, 10);
      final r = await e.sales.post(
        e.ctx,
        e.sale(newId(), [(med, 2, '9'), (med2, 1, '15')], discount: '1'),
      );
      final (server, received) = await fakePrinter();
      await PrintSettings(
        pharmacyName: 'صيدلية الشفاء',
        pharmacyPhone: '0599000000',
        kind: PrinterKind.network,
        host: '127.0.0.1',
        port: server.port,
      ).save(e.db);

      double? usedDpi;
      final printer = ReceiptPrinter(
        e.db,
        fonts: () async => testFonts(),
        // محاكاة التحويل لصورة (يحتاج Android): صورة أعرض من الرأس.
        rasterizer: (pdf, dpi) async {
          expect(String.fromCharCodes(pdf.take(5)), '%PDF-');
          usedDpi = dpi;
          return (
            rgba: image(390, 50, [(0, 0), (200, 49)]),
            width: 390,
            height: 50,
          );
        },
      );
      await printer.printInvoice(r.invoiceId);
      final bytes = await received;
      await server.close();

      expect(usedDpi, closeTo(203.2, 0.01)); // 384 نقطة على 48 ملم
      expect(bytes.sublist(0, 2), [0x1B, 0x40]);
      // العرض 384 نقطة = 48 بايت، 50 سطرًا.
      expect(bytes.sublist(2, 10), [0x1D, 0x76, 0x30, 0x00, 48, 0, 50, 0]);

      // ملف PDF الحقيقي للفاتورة (للمراجعة البصرية).
      final pdf = await printer.receiptPdf(r.invoiceId);
      Directory('build/report_samples').createSync(recursive: true);
      File('build/report_samples/receipt58.pdf').writeAsBytesSync(pdf);
      await e.sales.voidInvoice(e.ctx, r.invoiceId, 'خطأ');
      final voided = await printer.receiptPdf(
        r.invoiceId,
        settings: (await PrintSettings.load(e.db)).copyWith(paperMm: 80),
      );
      File('build/report_samples/receipt80_void.pdf').writeAsBytesSync(voided);
    });
  });
}
