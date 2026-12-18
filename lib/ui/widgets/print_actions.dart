import 'package:material_ui/material_ui.dart';
import 'package:printing/printing.dart';

import '../../app_services.dart';
import '../../printing/print_settings.dart';
import 'common.dart';

/// يطبع فاتورة بيع حسب إعدادات هذا الجهاز ويعرض أي خطأ بوضوح.
/// البيع محفوظ مسبقًا؛ فشل الطباعة لا يغيّر شيئًا ويمكن إعادتها.
Future<void> printInvoice(BuildContext context, String invoiceId) async {
  final s = AppScope.of(context);
  final kind = (await PrintSettings.load(s.db)).kind;
  if (!context.mounted) return;
  final ok = await runGuarded(context, () => s.printer.printInvoice(invoiceId));
  if (ok && context.mounted && kind != PrinterKind.system) {
    showSuccess(context, 'أُرسلت الفاتورة للطابعة');
  }
}

/// مشاركة الفاتورة PDF (واتساب، بريد...).
Future<void> shareInvoicePdf(
  BuildContext context,
  String invoiceId,
  String invoiceNo,
) async {
  final s = AppScope.of(context);
  await runGuarded(context, () async {
    final pdf = await s.printer.receiptPdf(invoiceId);
    await Printing.sharePdf(bytes: pdf, filename: 'فاتورة-$invoiceNo.pdf');
  });
}
