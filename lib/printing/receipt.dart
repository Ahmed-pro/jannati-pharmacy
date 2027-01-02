import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../core/format.dart';
import '../core/money.dart';
import '../core/payment_methods.dart';
import '../data/db/database.dart';
import '../data/reports/report.dart';
import '../data/repo/sales_service.dart';
import 'escpos.dart';
import 'pdf_fonts.dart';
import 'print_settings.dart';

class ReceiptLine {
  const ReceiptLine(
    this.name,
    this.qty,
    this.unitPrice,
    this.total, {
    this.unit,
  });
  final String name;
  final int qty;
  final Money unitPrice;
  final Money total;

  /// وحدة البيع: حبة، شريط، علبة...
  final String? unit;
}

/// كل ما يُطبع على فاتورة البيع، مأخوذ من الفاتورة المحفوظة فقط.
class ReceiptData {
  const ReceiptData({
    required this.invoiceNo,
    required this.createdAt,
    required this.method,
    required this.lines,
    required this.subtotal,
    required this.discount,
    required this.total,
    this.customerName,
    this.cashierName,
    this.voided = false,
  });

  final String invoiceNo;
  final int createdAt;
  final String method;
  final List<ReceiptLine> lines;
  final Money subtotal;
  final Money discount;
  final Money total;
  final String? customerName;
  final String? cashierName;
  final bool voided;
}

/// يقرأ الفاتورة من قاعدة البيانات. الأسطر التي صُرفت من أكثر من تشغيلة
/// تُدمج في سطر واحد للزبون.
Future<ReceiptData> loadReceipt(AppDatabase db, String invoiceId) async {
  final sales = SalesService(db);
  final inv = await sales.watchOne(invoiceId).first;
  final lines = await sales.lines(invoiceId);
  final merged = <String, (InvoiceLineView, int, int)>{};
  for (final l in lines) {
    final key =
        '${l.line.medicineId}|${l.line.unitPrice}'
        '|${l.line.saleUnit}|${l.line.saleUnitQty}';
    final prev = merged[key];
    merged[key] = (
      l,
      (prev?.$2 ?? 0) + l.line.qty,
      (prev?.$3 ?? 0) + l.line.lineTotal,
    );
  }
  final cashier = await (db.select(
    db.appUsers,
  )..where((u) => u.id.equals(inv.invoice.createdBy))).getSingleOrNull();
  return ReceiptData(
    invoiceNo: inv.invoice.invoiceNo,
    createdAt: inv.invoice.createdAt,
    method: inv.invoice.paymentMethod,
    lines: [
      for (final (l, baseQty, total) in merged.values)
        ReceiptLine(
          l.medicineName,
          baseQty ~/ (l.line.saleUnitQty ?? 1),
          Money(total * (l.line.saleUnitQty ?? 1) ~/ baseQty),
          Money(total),
          unit: l.line.saleUnit,
        ),
    ],
    subtotal: Money(inv.invoice.subtotal),
    discount: Money(inv.invoice.discount),
    total: inv.total,
    customerName: inv.customerName,
    cashierName: cashier == null
        ? null
        : (cashier.displayName.isEmpty ? cashier.email : cashier.displayName),
    voided: inv.voided,
  );
}

/// صيغة صفحة الفاتورة: عرض الجزء القابل للطباعة وطول حسب المحتوى.
PdfPageFormat receiptFormat(int paperMm) => PdfPageFormat(
  printableMmForPaper(paperMm) * PdfPageFormat.mm,
  double.infinity,
  marginAll: 1.5 * PdfPageFormat.mm,
);

/// يرسم الفاتورة PDF بعرض ورق الطابعة الحرارية. نفس الملف يُستخدم
/// لطباعة النظام، ولمشاركته، وتحويله صورة للطابعة الحرارية.
Future<Uint8List> receiptToPdf(
  ReceiptData d,
  PrintSettings s,
  PdfFonts fonts,
) async {
  final narrow = s.paperMm < 80;
  final base = narrow ? 8.5 : 9.5;
  final doc = pw.Document(
    title: 'فاتورة ${d.invoiceNo}',
    creator: 'PharmaFlow',
  );
  final small = pw.TextStyle(fontSize: base - 1);
  final bold = pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: base);

  pw.Widget pair(String a, String b, {pw.TextStyle? style}) => pw.Padding(
    padding: const pw.EdgeInsets.symmetric(vertical: 0.8),
    child: pw.Row(
      children: [
        pw.Expanded(child: pw.Text(a, style: style)),
        pw.Text(b, style: style, textDirection: textDirectionFor(b)),
      ],
    ),
  );
  pw.Widget divider() => pw.Padding(
    padding: const pw.EdgeInsets.symmetric(vertical: 3),
    child: pw.Divider(height: 1, thickness: 0.8, color: PdfColors.black),
  );

  doc.addPage(
    pw.Page(
      pageFormat: receiptFormat(s.paperMm),
      textDirection: pw.TextDirection.rtl,
      theme: fonts.theme(fontSize: base),
      build: (ctx) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          if (s.pharmacyName.isNotEmpty)
            pw.Text(
              s.pharmacyName,
              textAlign: pw.TextAlign.center,
              style: pw.TextStyle(
                fontWeight: pw.FontWeight.bold,
                fontSize: base + 3,
              ),
            ),
          if (s.pharmacyAddress.isNotEmpty)
            pw.Text(
              s.pharmacyAddress,
              textAlign: pw.TextAlign.center,
              style: small,
            ),
          if (s.pharmacyPhone.isNotEmpty)
            pw.Text(
              'هاتف: ${s.pharmacyPhone}',
              textAlign: pw.TextAlign.center,
              style: small,
            ),
          divider(),
          if (d.voided)
            pw.Container(
              padding: const pw.EdgeInsets.symmetric(vertical: 2),
              margin: const pw.EdgeInsets.only(bottom: 3),
              decoration: pw.BoxDecoration(border: pw.Border.all(width: 1.2)),
              child: pw.Text(
                'فاتورة ملغاة',
                textAlign: pw.TextAlign.center,
                style: pw.TextStyle(
                  fontWeight: pw.FontWeight.bold,
                  fontSize: base + 2,
                ),
              ),
            ),
          pair('فاتورة رقم', d.invoiceNo, style: bold),
          pair('التاريخ', dateTimeText(d.createdAt)),
          if (d.cashierName != null) pair('الموظف', d.cashierName!),
          if (d.customerName != null) pair('الزبون', d.customerName!),
          divider(),
          for (final l in d.lines) ...[
            // الأسماء الإنجليزية تُكتب من اليسار، والعربية من اليمين.
            _latin(l.name)
                ? pw.Text(
                    l.name,
                    style: bold,
                    textDirection: pw.TextDirection.ltr,
                    textAlign: pw.TextAlign.left,
                  )
                : pw.Text(l.name, style: bold),
            pair(
              '${l.qty}${l.unit == null ? '' : ' ${l.unit}'} × ${amountCell(l.unitPrice)}',
              amountCell(l.total),
            ),
            pw.SizedBox(height: 1.5),
          ],
          divider(),
          if (!d.discount.isZero) ...[
            pair('المجموع', d.subtotal.format()),
            pair('الخصم', d.discount.format()),
          ],
          pair(
            'الإجمالي',
            d.total.format(),
            style: pw.TextStyle(
              fontWeight: pw.FontWeight.bold,
              fontSize: base + 3,
            ),
          ),
          pair('طريقة الدفع', paymentMethodLabels[d.method] ?? d.method),
          if (d.method == 'credit')
            pw.Text('المبلغ مسجّل دينًا (آجل)', style: small),
          divider(),
          if (s.footer.isNotEmpty)
            pw.Text(s.footer, textAlign: pw.TextAlign.center, style: small),
        ],
      ),
    ),
  );
  return doc.save();
}

bool _latin(String s) => RegExp(r'^[\x00-\x7F]').hasMatch(s.trim());

/// مكتبة pdf لا تعكس الحروف العربية داخل نص من اليسار لليمين، فنختار
/// الاتجاه حسب المحتوى: أي حرف عربي ⇒ من اليمين.
pw.TextDirection textDirectionFor(String s) =>
    RegExp(r'[\u0600-\u06FF]').hasMatch(s)
    ? pw.TextDirection.rtl
    : pw.TextDirection.ltr;
