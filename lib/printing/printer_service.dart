import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:printing/printing.dart';
import 'package:print_bluetooth_thermal/print_bluetooth_thermal.dart';

import '../core/errors.dart';
import '../core/money.dart';
import '../data/db/database.dart';
import 'escpos.dart';
import 'pdf_fonts.dart';
import 'print_settings.dart';
import 'receipt.dart';

/// يحوّل الصفحة الأولى من PDF إلى صورة RGBA بدقة [dpi].
typedef Rasterizer = Future<({Uint8List rgba, int width, int height})> Function(
  Uint8List pdf,
  double dpi,
);

/// قناة إرسال البايتات إلى الطابعة الحرارية.
abstract interface class PrinterTransport {
  Future<void> send(Uint8List bytes);
}

/// طابعة على الشبكة (Wi-Fi/Ethernet) عبر منفذ RAW (غالبًا 9100).
class NetworkTransport implements PrinterTransport {
  const NetworkTransport(
    this.host,
    this.port, {
    this.timeout = const Duration(seconds: 6),
  });
  final String host;
  final int port;
  final Duration timeout;

  @override
  Future<void> send(Uint8List bytes) async {
    final Socket socket;
    try {
      socket = await Socket.connect(host, port, timeout: timeout);
    } on SocketException {
      throw BusinessException(
        'تعذر الاتصال بالطابعة على $host:$port. تأكد أن الطابعة تعمل '
        'وأن الجهاز على نفس شبكة Wi-Fi.',
      );
    }
    try {
      socket.add(bytes);
      await socket.flush().timeout(timeout);
    } on Object {
      throw const BusinessException('انقطع الاتصال بالطابعة أثناء الطباعة');
    } finally {
      await socket.close().timeout(timeout, onTimeout: () => socket.destroy());
    }
  }
}

/// طابعة Bluetooth مقترنة بالجهاز.
class BluetoothTransport implements PrinterTransport {
  const BluetoothTransport(this.address);
  final String address;

  @override
  Future<void> send(Uint8List bytes) async {
    if (!await PrintBluetoothThermal.isPermissionBluetoothGranted) {
      throw const BusinessException(
        'اسمح للتطبيق باستخدام Bluetooth (الأجهزة القريبة) من إعدادات الجهاز',
      );
    }
    if (!await PrintBluetoothThermal.bluetoothEnabled) {
      throw const BusinessException('شغّل Bluetooth ثم أعد المحاولة');
    }
    if (!await PrintBluetoothThermal.connectionStatus) {
      final ok = await PrintBluetoothThermal.connect(
        macPrinterAddress: address,
      );
      if (!ok) {
        throw const BusinessException(
          'تعذر الاتصال بطابعة Bluetooth. تأكد أنها مشغّلة وقريبة.',
        );
      }
    }
    if (!await PrintBluetoothThermal.writeBytes(bytes)) {
      throw const BusinessException('تعذر إرسال الفاتورة إلى الطابعة');
    }
  }

  /// الطابعات المقترنة بالجهاز.
  static Future<List<BluetoothInfo>> paired() async {
    if (!await PrintBluetoothThermal.isPermissionBluetoothGranted) {
      throw const BusinessException(
        'اسمح للتطبيق باستخدام Bluetooth (الأجهزة القريبة) من إعدادات الجهاز',
      );
    }
    return PrintBluetoothThermal.pairedBluetooths;
  }
}

Future<({Uint8List rgba, int width, int height})> _platformRaster(
  Uint8List pdf,
  double dpi,
) async {
  final page = await Printing.raster(pdf, pages: const [0], dpi: dpi).first;
  return (rgba: page.pixels, width: page.width, height: page.height);
}

/// يطبع فواتير البيع حسب إعدادات الجهاز.
///
/// الطباعة لا تمس الفاتورة: البيع محفوظ قبلها، وفشل الطباعة يُعرض
/// للمستخدم ويمكن إعادة الطباعة من شاشة الفاتورة.
class ReceiptPrinter {
  ReceiptPrinter(
    this.db, {
    Rasterizer? rasterizer,
    Future<PdfFonts> Function()? fonts,
    PrinterTransport Function(PrintSettings)? transport,
  }) : _raster = rasterizer ?? _platformRaster,
       _fonts = fonts ?? PdfFonts.load,
       _transport = transport ?? defaultTransport;

  final AppDatabase db;
  final Rasterizer _raster;
  final Future<PdfFonts> Function() _fonts;
  final PrinterTransport Function(PrintSettings) _transport;

  static PrinterTransport defaultTransport(PrintSettings s) => switch (s.kind) {
    PrinterKind.bluetooth => BluetoothTransport(s.btAddress),
    PrinterKind.network => NetworkTransport(s.host, s.port),
    PrinterKind.system => throw StateError(
      'طباعة النظام لا تستخدم قناة مباشرة',
    ),
  };

  Future<Uint8List> receiptPdf(
    String invoiceId, {
    PrintSettings? settings,
  }) async {
    final s = settings ?? await PrintSettings.load(db);
    return receiptToPdf(await loadReceipt(db, invoiceId), s, await _fonts());
  }

  Future<void> printInvoice(String invoiceId) async {
    final s = await PrintSettings.load(db);
    await _print(await loadReceipt(db, invoiceId), s);
  }

  /// فاتورة تجريبية لاختبار الطابعة (لا تُحفظ).
  Future<void> printTest(PrintSettings s) => _print(
    ReceiptData(
      invoiceNo: 'تجربة',
      createdAt: DateTime.now().millisecondsSinceEpoch,
      method: 'cash',
      lines: [
        ReceiptLine('Test Item', 2, Money(1250), Money(2500)),
        ReceiptLine('دواء تجريبي', 1, Money(990), Money(990)),
      ],
      subtotal: Money(3490),
      discount: Money.zero(),
      total: Money(3490),
    ),
    s,
  );

  Future<void> _print(ReceiptData d, PrintSettings s) async {
    s.validate();
    final pdf = await receiptToPdf(d, s, await _fonts());
    if (s.kind == PrinterKind.system) {
      await Printing.layoutPdf(
        name: 'فاتورة ${d.invoiceNo}',
        format: receiptFormat(s.paperMm),
        onLayout: (_) async => pdf,
      );
      return;
    }
    await _transport(s).send(await thermalBytes(pdf, s.paperMm));
  }

  /// PDF ⇐ صورة بعرض رأس الطابعة ⇐ أوامر ESC/POS.
  Future<Uint8List> thermalBytes(Uint8List pdf, int paperMm) async {
    final dots = dotsForPaper(paperMm);
    final dpi = dots * 25.4 / printableMmForPaper(paperMm);
    final img = await _raster(pdf, dpi);
    final mono = toMono(img.rgba, img.width, img.height, maxWidth: dots);
    if (mono.height == 0) {
      throw const BusinessException(
        'صورة الفاتورة فارغة، لم يُرسل شيء للطابعة',
      );
    }
    return escPosRaster(mono);
  }
}
