import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/widgets.dart' as pw;

/// خطوط ملفات PDF: Tajawal للعربية والإنجليزية + خط احتياطي لرمز ₪.
class PdfFonts {
  PdfFonts({
    required ByteData regular,
    required ByteData bold,
    required ByteData symbols,
  }) : regular = pw.Font.ttf(regular),
       bold = pw.Font.ttf(bold),
       symbols = pw.Font.ttf(symbols);

  final pw.Font regular;
  final pw.Font bold;
  final pw.Font symbols;

  static const regularAsset = 'assets/fonts/Tajawal-Regular.ttf';
  static const boldAsset = 'assets/fonts/Tajawal-Bold.ttf';
  static const symbolsAsset = 'assets/fonts/SymbolsFallback.ttf';

  static PdfFonts? _cached;

  /// يحمّل الخطوط من ملفات التطبيق مرة واحدة.
  static Future<PdfFonts> load() async => _cached ??= PdfFonts(
    regular: await rootBundle.load(regularAsset),
    bold: await rootBundle.load(boldAsset),
    symbols: await rootBundle.load(symbolsAsset),
  );

  pw.ThemeData theme({double fontSize = 10}) =>
      pw.ThemeData.withFont(
        base: regular,
        bold: bold,
        fontFallback: [symbols],
      ).copyWith(
        defaultTextStyle: pw.TextStyle(
          font: regular,
          fontBold: bold,
          fontSize: fontSize,
          fontFallback: [symbols],
        ),
      );
}
