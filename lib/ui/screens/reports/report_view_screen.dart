import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

import '../../../app_services.dart';
import '../../../core/dates.dart';
import '../../../core/payment_methods.dart';
import '../../../data/reports/report.dart';
import '../../../data/reports/report_xlsx.dart';
import '../../../data/reports/reports_service.dart';
import '../../../printing/pdf_fonts.dart';
import '../../../printing/print_settings.dart';
import '../../../printing/report_pdf.dart';
import '../../theme.dart';
import '../../widgets/brand.dart';
import '../../widgets/common.dart';
import '../../widgets/date_field.dart';
import '../../widgets/demo_stop.dart';
import '../../widgets/live.dart';
import '../../widgets/method_picker.dart';
import '../../widgets/period_picker.dart';

/// تقرير على الشاشة، يتحدث وحده مع كل بيع. الفترة تُغيّر من أعلاه، ومنه
/// الطباعة والمشاركة PDF أو Excel.
class ReportViewScreen extends StatefulWidget {
  const ReportViewScreen({
    super.key,
    required this.kind,
    this.period,
    this.entityId,
  });

  final ReportKind kind;

  /// الفترة التي يُفتح عليها. بدونها: اليوم للمبيعات والصندوق، وهذا الشهر
  /// لغيرهما.
  final ReportPeriod? period;
  final String? entityId;

  @override
  State<ReportViewScreen> createState() => _ReportViewScreenState();
}

class _ReportViewScreenState extends State<ReportViewScreen> {
  late PeriodChoice _choice = widget.period != null
      ? PeriodChoice.of(widget.period!)
      : PeriodChoice(
          widget.kind == ReportKind.sales || widget.kind == ReportKind.cashbox
              ? Preset.today
              : Preset.thisMonth,
        );

  /// «المخزون بتاريخ»: يوم محدد، أو null لأول كمية.
  late String? _stockDay = widget.period?.toDate;
  bool _busy = false;

  Future<Uint8List> _pdf(Report r) async {
    final s = AppScope.of(context);
    final settings = await PrintSettings.load(s.db);
    final logo = await rootBundle.load(pharmacyLogoAsset);
    return reportToPdf(
      r,
      await PdfFonts.load(),
      pharmacyName: settings.pharmacyName,
      logo: Uint8List.sublistView(logo),
    );
  }

  Future<void> _run(Future<void> Function() op) async {
    setState(() => _busy = true);
    await runGuarded(context, op);
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _print(Report r) => _run(() async {
    final bytes = await _pdf(r);
    await Printing.layoutPdf(name: r.fileName, onLayout: (_) async => bytes);
  });

  Future<void> _sharePdf(Report r) => _run(
    () async => Printing.sharePdf(bytes: await _pdf(r), filename: r.fileName),
  );

  Future<void> _shareExcel(Report r) => _run(() async {
    final f = File(p.join(Directory.systemTemp.path, r.xlsxName));
    await f.writeAsBytes(reportToXlsx(r), flush: true);
    await SharePlus.instance.share(
      ShareParams(files: [XFile(f.path)], subject: r.title),
    );
  });

  void _export(Report r) => showSheet<void>(
    context,
    title: 'مشاركة ${widget.kind.title}',
    builder: (sheet) {
      Widget option(
        String title,
        String hint,
        IconData icon,
        VoidCallback go,
      ) => SheetOption(
        title: title,
        subtitle: hint,
        icon: icon,
        onTap: () {
          Navigator.pop(sheet);
          go();
        },
      );
      return Column(
        children: [
          option(
            'طباعة',
            'على أي طابعة متصلة بالجهاز',
            Icons.print_outlined,
            () => _print(r),
          ),
          option(
            'ملف PDF',
            'جاهز للإرسال أو الحفظ',
            Icons.picture_as_pdf_outlined,
            () => _sharePdf(r),
          ),
          option(
            'ملف Excel',
            'لفتحه على الكمبيوتر والحساب فيه',
            Icons.table_view_outlined,
            () => _shareExcel(r),
          ),
        ],
      );
    },
  );

  Widget? _period() {
    if (widget.kind.needsPeriod) {
      return PeriodPicker(
        value: _choice,
        onChanged: (v) => setState(() => _choice = v),
      );
    }
    if (widget.kind != ReportKind.stockAt) return null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ChoiceRow<bool>(
          options: const {false: 'أول كمية مسجلة', true: 'يوم محدد'},
          selected: _stockDay != null,
          onChanged: (v) =>
              setState(() => _stockDay = v ? addDays(todayLocal(), -1) : null),
        ),
        if (_stockDay != null) ...[
          const SizedBox(height: 12),
          DateField(
            label: 'الكمية في نهاية يوم',
            value: _stockDay!,
            last: DateTime.now(),
            onChanged: (d) => setState(() => _stockDay = d),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final db = s.db;
    final today = TodayScope.of(context);
    final period = widget.kind.needsPeriod
        ? _choice.on(today)
        : _stockDay == null
        ? null
        : ReportPeriod.day(_stockDay!);
    return Live<Report>(
      on: (period?.fromMs, period?.toMs, today),
      watch: () => liveQuery(
        db,
        [
          db.salesInvoices,
          db.salesInvoiceVoids,
          db.purchaseInvoices,
          db.payments,
          db.expenses,
          db.employeeLedger,
          db.stockMovements,
          db.medicines,
          db.customers,
          db.suppliers,
          db.employees,
          db.auditLog,
        ],
        () => s.reports.build(
          widget.kind,
          period: period,
          entityId: widget.entityId,
        ),
      ),
      builder: (context, r) {
        final key = r?.summary.where((l) => l.emphasis).lastOrNull;
        return Scaffold(
          appBar: BoxBar(
            title: widget.kind.title,
            strength: r == null
                ? null
                : key == null
                ? null
                : Strength(
                    key.value,
                    // «مستحقات الموردين (علينا)»: التوضيح في الملخص تحته.
                    label: key.label.split(' (').first,
                    tint: key.value.startsWith('-') ? Tint.bad : Tint.info,
                  ),
            actions: [
              if (r != null)
                TextButton(
                  onPressed: _busy
                      ? null
                      : () {
                          if (widget.kind.listsStock &&
                              stoppedInDemo(context, 'مشاركة قائمة الأدوية')) {
                            return;
                          }
                          _export(r);
                        },
                  child: const Text('مشاركة'),
                ),
              const SizedBox(width: 4),
            ],
          ),
          body: ReportBody(report: r, top: _period()),
        );
      },
    );
  }
}

class ReportBody extends StatelessWidget {
  const ReportBody({super.key, required this.report, this.top});

  /// null = ما زال يُحسب.
  final Report? report;

  /// اختيار الفترة.
  final Widget? top;

  @override
  Widget build(BuildContext context) {
    final r = report;
    final side = pagePadding(context);
    final t = context.texts;
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: side.copyWith(top: 12, bottom: 0),
          sliver: SliverList.list(
            children: [
              ?top,
              if (r == null)
                const Padding(
                  padding: EdgeInsets.all(40),
                  child: Center(child: CircularProgressIndicator()),
                )
              else ...[
                // الفترة ظاهرة في أعلى الشاشة، وهذا لمن لا فترة له.
                if (top == null)
                  Text(friendlyDates(r.subtitle), style: t.titleSmall),
                if (r.shares.isNotEmpty) _Shares(r.shares),
                if (r.summary.isNotEmpty)
                  Shelf(
                    title: 'الملخص',
                    divided: false,
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                    children: [
                      for (final l in r.summary)
                        InfoRow(
                          l.label,
                          friendlyDates(l.value),
                          bold: l.emphasis,
                        ),
                    ],
                  ),
              ],
            ],
          ),
        ),
        if (r != null)
          // جدول طرق الدفع هو نفس الأسطر الملوّنة فوق.
          for (final table in r.tables.skip(r.shares.isEmpty ? 0 : 1))
            ..._table(context, table, side),
        SliverPadding(
          padding: side.copyWith(top: 18),
          sliver: SliverList.list(
            children: [
              for (final n in r?.notes ?? const <String>[])
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(n, style: t.bodySmall),
                ),
            ],
          ),
        ),
      ],
    );
  }

  List<Widget> _table(BuildContext context, ReportTable x, EdgeInsets side) => [
    SliverPadding(
      padding: side.copyWith(top: 18, bottom: 0),
      sliver: SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(4, 0, 4, 6),
          child: Row(
            children: [
              Expanded(child: ShelfTitle(x.title)),
              if (x.rows.isNotEmpty)
                Text(
                  x.columns[x.main].title.replaceAll(' ₪', ''),
                  style: context.texts.bodySmall,
                ),
            ],
          ),
        ),
      ),
    ),
    SliverPadding(
      padding: side.copyWith(top: 0, bottom: 0),
      sliver: DecoratedSliver(
        decoration: BoxDecoration(
          color: context.colors.surface,
          borderRadius: BorderRadius.circular(16),
        ),
        sliver: x.rows.isEmpty
            ? SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Text(
                    x.emptyText,
                    style: context.texts.bodyMedium?.copyWith(
                      color: context.appColors.muted,
                    ),
                  ),
                ),
              )
            : SliverList.separated(
                itemCount: x.rows.length + (x.footer == null ? 0 : 1),
                itemBuilder: (_, i) => i == x.rows.length
                    ? _Row(x, x.footer!, total: true)
                    : _Row(x, x.rows[i]),
                separatorBuilder: (_, _) =>
                    const Divider(indent: 16, endIndent: 16),
              ),
      ),
    ),
  ];
}

/// صف من جدول: اسمه وقيمته، وتحته بقية الأعمدة بعناوينها.
class _Row extends StatelessWidget {
  const _Row(this.table, this.cells, {this.total = false});
  final ReportTable table;
  final List<String> cells;
  final bool total;

  static const _nothing = {'', '—', '0', '0.00', '0.0%'};

  @override
  Widget build(BuildContext context) {
    final t = context.texts;
    final rest = joinText([
      for (final (i, c) in table.columns.indexed)
        if (i != table.main && i != (total ? 0 : table.lead))
          if (!_nothing.contains(cells[i]))
            c.named
                ? '${c.title.replaceAll(' ₪', '')} '
                      '${bidi(friendlyDates(cells[i]))}'
                      '${c.title.endsWith('₪') ? ' ₪' : ''}'
                : friendlyDates(cells[i]),
    ]);
    final unit = table.columns[table.main].title.endsWith('₪') ? ' ₪' : '';
    final value = cells[table.main];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  friendlyDates(cells[total ? 0 : table.lead]),
                  style: total ? t.titleSmall : t.bodyLarge,
                ),
                if (rest.isNotEmpty) Text(rest, style: t.bodySmall),
              ],
            ),
          ),
          const SizedBox(width: 12),
          ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.sizeOf(context).width * 0.4,
            ),
            child: Text(
              value.isEmpty ? '' : '${bidi(friendlyDates(value))}$unit',
              textAlign: TextAlign.end,
              style: t.titleSmall,
            ),
          ),
        ],
      ),
    );
  }
}

/// المبيعات مقسومة على طرق الدفع: الكبسولة، ثم مجموع كل طريقة وتفاصيله.
class _Shares extends StatelessWidget {
  const _Shares(this.shares);
  final List<ReportShare> shares;

  @override
  Widget build(BuildContext context) => Shelf(
    title: 'حسب طريقة الدفع',
    divided: false,
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
    children: [
      CapsuleMeter(
        parts: [
          for (final x in shares)
            MeterPart(
              paymentMethodLabels[x.method] ?? x.method,
              x.amount.agorot,
              x.amount.format(),
              methodColor(context, x.method),
            ),
        ],
      ),
      const SizedBox(height: 8),
      for (final x in shares)
        InfoRow(
          paymentMethodLabels[x.method] ?? x.method,
          x.amount.format(),
          swatch: methodColor(context, x.method),
          hint: x.detail,
        ),
    ],
  );
}
