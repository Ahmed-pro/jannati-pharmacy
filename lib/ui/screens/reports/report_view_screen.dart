import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

import '../../../app_services.dart';
import '../../../core/payment_methods.dart';
import '../../../data/reports/report.dart';
import '../../../data/reports/report_xlsx.dart';
import '../../../data/reports/reports_service.dart';
import '../../../printing/pdf_fonts.dart';
import '../../../printing/print_settings.dart';
import '../../../printing/report_pdf.dart';
import '../../widgets/brand.dart';
import '../../widgets/common.dart';
import '../../widgets/method_picker.dart';

/// يعرض التقرير على الشاشة، مع تصديره PDF أو طباعته.
class ReportViewScreen extends StatefulWidget {
  const ReportViewScreen({
    super.key,
    required this.kind,
    this.period,
    this.entityId,
  });

  final ReportKind kind;
  final ReportPeriod? period;
  final String? entityId;

  @override
  State<ReportViewScreen> createState() => _ReportViewScreenState();
}

class _ReportViewScreenState extends State<ReportViewScreen> {
  late Future<Report> _report;
  bool _busy = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _report = _load();
  }

  Future<Report> _load() =>
      AppScope.of(context).reports
          .build(widget.kind, period: widget.period, entityId: widget.entityId);

  Future<Uint8List> _pdf(Report r) async {
    final s = AppScope.of(context);
    final settings = await PrintSettings.load(s.db);
    final logo = await rootBundle.load(brandEmblemAsset);
    return reportToPdf(
      r,
      await PdfFonts.load(),
      pharmacyName: settings.pharmacyName,
      logo: Uint8List.sublistView(logo),
    );
  }

  Future<void> _export(Report r, {required bool print}) async {
    setState(() => _busy = true);
    await runGuarded(context, () async {
      final bytes = await _pdf(r);
      if (print) {
        await Printing.layoutPdf(
          name: r.fileName,
          onLayout: (_) async => bytes,
        );
      } else {
        await Printing.sharePdf(bytes: bytes, filename: r.fileName);
      }
    });
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _excel(Report r) async {
    setState(() => _busy = true);
    await runGuarded(context, () async {
      final f = File(p.join(Directory.systemTemp.path, r.xlsxName));
      await f.writeAsBytes(reportToXlsx(r), flush: true);
      await SharePlus.instance.share(
        ShareParams(files: [XFile(f.path)], subject: r.title),
      );
    });
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Report>(
      future: _report,
      builder: (context, snap) {
        final r = snap.data;
        return Scaffold(
          appBar: AppBar(
            title: Text(widget.kind.title),
            actions: [
              if (r != null) ...[
                IconButton(
                  tooltip: 'تحديث',
                  icon: const Icon(Icons.refresh),
                  onPressed: _busy
                      ? null
                      : () => setState(() => _report = _load()),
                ),
                IconButton(
                  tooltip: 'مشاركة PDF',
                  icon: const Icon(Icons.picture_as_pdf_outlined),
                  onPressed: _busy ? null : () => _export(r, print: false),
                ),
                IconButton(
                  tooltip: 'مشاركة Excel',
                  icon: const Icon(Icons.table_view_outlined),
                  onPressed: _busy ? null : () => _excel(r),
                ),
                IconButton(
                  tooltip: 'طباعة',
                  icon: const Icon(Icons.print_outlined),
                  onPressed: _busy ? null : () => _export(r, print: true),
                ),
              ],
            ],
          ),
          body: switch (snap) {
            AsyncSnapshot(hasError: true) => EmptyState(
              icon: Icons.error_outline,
              text: 'تعذر إنشاء التقرير:\n${snap.error}',
            ),
            AsyncSnapshot(data: final Report r) => ReportBody(report: r),
            _ => const Center(child: CircularProgressIndicator()),
          },
        );
      },
    );
  }
}

class ReportBody extends StatelessWidget {
  const ReportBody({super.key, required this.report});
  final Report report;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = report;
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Text(r.subtitle, style: t.textTheme.titleMedium),
        const SizedBox(height: 8),
        if (r.summary.isNotEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Column(
                children: [
                  for (final l in r.summary)
                    InfoRow(
                      l.label,
                      l.value,
                      bold: l.emphasis,
                      color: l.emphasis ? t.colorScheme.primary : null,
                    ),
                ],
              ),
            ),
          ),
        if (r.shares.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text('مجموع كل طريقة دفع', style: t.textTheme.titleMedium),
          const SizedBox(height: 4),
          Card(
            child: Column(children: [for (final x in r.shares) _ShareTile(x)]),
          ),
        ],
        for (final table in r.tables) ...[
          const SizedBox(height: 12),
          Text(table.title, style: t.textTheme.titleMedium),
          const SizedBox(height: 4),
          if (table.rows.isEmpty)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(table.emptyText),
            )
          else
            Card(
              clipBehavior: Clip.antiAlias,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: DataTable(
                  columnSpacing: 18,
                  headingRowHeight: 40,
                  dataRowMinHeight: 36,
                  dataRowMaxHeight: 56,
                  headingRowColor: WidgetStatePropertyAll(
                    t.colorScheme.surfaceContainerHighest,
                  ),
                  columns: [
                    for (final c in table.columns)
                      DataColumn(
                        label: Text(
                          c.title,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        numeric: c.numeric,
                      ),
                  ],
                  rows: [
                    for (final row in table.rows)
                      DataRow(
                        cells: [
                          for (final v in row)
                            DataCell(
                              Text(v, textDirection: amountDirection(v)),
                            ),
                        ],
                      ),
                    if (table.footer != null)
                      DataRow(
                        color: WidgetStatePropertyAll(
                          t.colorScheme.secondaryContainer,
                        ),
                        cells: [
                          for (final v in table.footer!)
                            DataCell(
                              Text(
                                v,
                                textDirection: amountDirection(v),
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
        ],
        if (r.notes.isNotEmpty) ...[
          const SizedBox(height: 12),
          for (final n in r.notes)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text('• $n', style: t.textTheme.bodySmall),
            ),
        ],
        const SizedBox(height: 24),
      ],
    );
  }
}

/// طريقة دفع: مجموعها وعدد فواتيرها وحصتها من المبيعات.
class _ShareTile extends StatelessWidget {
  const _ShareTile(this.x);
  final ReportShare x;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          CircleAvatar(child: Icon(methodIcons[x.method], size: 20)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        paymentMethodLabels[x.method] ?? x.method,
                        style: t.textTheme.titleMedium,
                      ),
                    ),
                    Text(
                      x.amount.format(),
                      style: t.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                LinearProgressIndicator(
                  value: x.share,
                  minHeight: 6,
                  borderRadius: BorderRadius.circular(3),
                ),
                const SizedBox(height: 4),
                Text(x.detail, style: t.textTheme.bodySmall),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
