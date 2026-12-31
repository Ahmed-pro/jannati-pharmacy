import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../data/reports/report.dart';
import 'pdf_fonts.dart';
import 'receipt.dart' show textDirectionFor;

const _ink = PdfColor.fromInt(0xFF1F2933);
const _muted = PdfColor.fromInt(0xFF616E7C);
const _line = PdfColor.fromInt(0xFFCBD2D9);
const _headBg = PdfColor.fromInt(0xFFE3EEF6);
const _footBg = PdfColor.fromInt(0xFFF0F4F8);
const _accent = PdfColor.fromInt(0xFF015B8D);

/// يحوّل تقريرًا إلى PDF بحجم A4، عربي من اليمين لليسار.
///
/// الجداول في مكتبة pdf تُرسم من اليسار، فنعكس ترتيب الأعمدة يدويًا
/// ليظهر العمود الأول على اليمين.
Future<Uint8List> reportToPdf(
  Report report,
  PdfFonts fonts, {
  String? pharmacyName,
  Uint8List? logo,
}) async {
  final doc = pw.Document(
    title: '${report.title} - ${report.subtitle}',
    creator: 'PharmaFlow',
  );
  final generated =
      '${report.generatedAt.year}-${_two(report.generatedAt.month)}-${_two(report.generatedAt.day)} '
      '${_two(report.generatedAt.hour)}:${_two(report.generatedAt.minute)}';

  doc.addPage(
    pw.MultiPage(
      // جدول عريض (المخزون مع الباركود) يُطبع بالعرض.
      pageFormat: report.tables.any((t) => t.columns.length > 8)
          ? PdfPageFormat.a4.landscape
          : PdfPageFormat.a4,
      // الافتراضي 20 صفحة فقط، وقوائم الفواتير الطويلة تتجاوزها.
      maxPages: 200,
      margin: const pw.EdgeInsets.fromLTRB(28, 28, 28, 32),
      textDirection: pw.TextDirection.rtl,
      theme: fonts.theme(fontSize: 9.5),
      header: (ctx) => ctx.pageNumber == 1
          ? pw.SizedBox()
          : pw.Container(
              padding: const pw.EdgeInsets.only(bottom: 6),
              child: pw.Text(
                '${report.title} • ${report.subtitle}',
                style: const pw.TextStyle(color: _muted, fontSize: 8),
              ),
            ),
      footer: (ctx) => pw.Container(
        alignment: pw.Alignment.center,
        padding: const pw.EdgeInsets.only(top: 6),
        child: pw.Text(
          'صفحة ${ctx.pageNumber} من ${ctx.pagesCount}  •  أُنشئ في $generated',
          style: const pw.TextStyle(color: _muted, fontSize: 8),
        ),
      ),
      build: (ctx) => [
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Expanded(
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  if (pharmacyName != null && pharmacyName.trim().isNotEmpty)
                    pw.Text(
                      pharmacyName.trim(),
                      style: pw.TextStyle(
                        fontWeight: pw.FontWeight.bold,
                        fontSize: 12,
                        color: _accent,
                      ),
                    ),
                  pw.Text(
                    report.title,
                    style: pw.TextStyle(
                      fontWeight: pw.FontWeight.bold,
                      fontSize: 17,
                      color: _ink,
                    ),
                  ),
                  pw.SizedBox(height: 2),
                  pw.Text(
                    report.subtitle,
                    style: const pw.TextStyle(fontSize: 11, color: _muted),
                  ),
                ],
              ),
            ),
            if (logo != null) pw.Image(pw.MemoryImage(logo), height: 60),
          ],
        ),
        pw.SizedBox(height: 12),
        if (report.summary.isNotEmpty) _summary(report.summary),
        for (final t in report.tables) ..._table(t),
        if (report.notes.isNotEmpty) ...[
          pw.SizedBox(height: 14),
          for (final n in report.notes)
            pw.Padding(
              padding: const pw.EdgeInsets.only(bottom: 3),
              child: pw.Text(
                '• $n',
                style: const pw.TextStyle(fontSize: 8.5, color: _muted),
              ),
            ),
        ],
      ],
    ),
  );
  return doc.save();
}

String _two(int n) => n.toString().padLeft(2, '0');

pw.Widget _summary(List<ReportLine> lines) {
  return pw.Container(
    decoration: pw.BoxDecoration(
      border: pw.Border.all(color: _line, width: 0.7),
      borderRadius: const pw.BorderRadius.all(pw.Radius.circular(4)),
    ),
    padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    child: pw.Column(
      children: [
        for (final l in lines)
          pw.Padding(
            padding: const pw.EdgeInsets.symmetric(vertical: 2),
            child: pw.Row(
              children: [
                pw.Expanded(
                  child: pw.Text(
                    l.label,
                    style: pw.TextStyle(
                      fontWeight: l.emphasis
                          ? pw.FontWeight.bold
                          : pw.FontWeight.normal,
                    ),
                  ),
                ),
                pw.Text(
                  l.value,
                  textDirection: textDirectionFor(l.value),
                  style: pw.TextStyle(
                    fontWeight: l.emphasis
                        ? pw.FontWeight.bold
                        : pw.FontWeight.normal,
                    color: l.emphasis ? _accent : _ink,
                  ),
                ),
              ],
            ),
          ),
      ],
    ),
  );
}

List<pw.Widget> _table(ReportTable t) {
  final cols = t.columns.reversed.toList();
  pw.Widget cell(String text, ReportColumn c, {bool bold = false}) =>
      pw.Padding(
        padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 3),
        child: pw.Text(
          text,
          textAlign: c.numeric ? pw.TextAlign.center : pw.TextAlign.right,
          // إشارة الناقص تبقى قبل الرقم.
          textDirection: text.startsWith('-')
              ? pw.TextDirection.ltr
              : pw.TextDirection.rtl,
          style: pw.TextStyle(
            fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
          ),
        ),
      );
  pw.TableRow row(List<String> values, {bool bold = false, PdfColor? bg}) =>
      pw.TableRow(
        decoration: bg == null ? null : pw.BoxDecoration(color: bg),
        children: [
          for (var i = 0; i < cols.length; i++)
            cell(
              values.length == cols.length ? values[cols.length - 1 - i] : '',
              cols[i],
              bold: bold,
            ),
        ],
      );

  return [
    pw.SizedBox(height: 14),
    pw.Text(
      t.title,
      style: pw.TextStyle(
        fontWeight: pw.FontWeight.bold,
        fontSize: 11.5,
        color: _ink,
      ),
    ),
    pw.SizedBox(height: 5),
    if (t.rows.isEmpty)
      pw.Text(t.emptyText, style: const pw.TextStyle(color: _muted))
    else
      pw.Table(
        border: pw.TableBorder.all(color: _line, width: 0.5),
        columnWidths: {
          for (var i = 0; i < cols.length; i++)
            i: pw.FlexColumnWidth(cols[i].flex.toDouble()),
        },
        children: [
          row([for (final c in t.columns) c.title], bold: true, bg: _headBg),
          for (final r in t.rows) row(r),
          if (t.footer != null) row(t.footer!, bold: true, bg: _footBg),
        ],
      ),
  ];
}
