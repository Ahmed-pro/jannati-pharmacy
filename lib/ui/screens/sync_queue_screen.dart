import 'dart:async';

import 'package:drift/drift.dart' hide Column, Table;
import 'package:material_ui/material_ui.dart';

import '../../app_services.dart';
import '../../core/permissions.dart';
import '../../core/plural.dart';
import '../../data/db/database.dart';
import '../../data/db/schema_sql.dart';
import '../../data/repo/record_marks.dart';
import '../../sync/conflict_diff.dart';
import '../../sync/remote_store.dart';
import '../../sync/sync_engine.dart';
import '../../sync/sync_pull.dart';
import '../../sync/sync_runner.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/live.dart';

/// اسم السجل كما يعرفه المستخدم.
const _labels = {
  'suppliers': 'مورد',
  'medicines': 'دواء',
  'substances': 'مادة فعالة',
  'medical_info': 'معلومة طبية',
  'customers': 'زبون',
  'expense_categories': 'تصنيف مصروف',
  'employees': 'موظف',
  'batches': 'تشغيلة',
  'stock_movements': 'حركة كمية',
  'sales_invoices': 'فاتورة بيع',
  'sales_invoice_lines': 'سطر فاتورة بيع',
  'sales_invoice_voids': 'إلغاء فاتورة بيع',
  'purchase_invoices': 'فاتورة شراء',
  'purchase_invoice_lines': 'سطر فاتورة شراء',
  'purchase_invoice_voids': 'إلغاء فاتورة شراء',
  'payments': 'دفعة',
  'expenses': 'مصروف',
  'employee_pay_terms': 'راتب موظف',
  'attendance_events': 'دوام',
  'employee_ledger': 'حركة راتب',
  'audit_log': 'سجل العمليات',
};

String _label(String table) => _labels[table] ?? table;

const conflictsText = 'بيانات من جهاز آخر تحتاج مراجعتك';

/// اختيار النسخة التي تبقى: للمالك والصيدلي.
bool canResolveConflicts(BuildContext context) =>
    can(SessionScope.of(context), Permission.reversePayments);

/// وصل قبل سجل يرتبط به، ويُضاف وحده: لا قرار فيه.
bool _waits(SyncConflict c) => c.localPayload == waitingParentMarker;

/// هل وصلت بيانات هذا الجهاز لبقية الأجهزة؟ وما يحتاج قرارًا.
class SyncQueueScreen extends StatelessWidget {
  const SyncQueueScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final db = s.db;
    if (s.syncRunner == null) {
      return const Scaffold(
        appBar: BoxBar(title: 'حالة المزامنة'),
        body: EmptyState(
          icon: Icons.cloud_off_outlined,
          text: 'هذا الجهاز غير مربوط بأجهزة أخرى',
          hint: 'كل بياناته محفوظة عليه. تربطه من الإعدادات، ثم «ربط الأجهزة».',
        ),
      );
    }
    return Scaffold(
      appBar: const BoxBar(title: 'حالة المزامنة'),
      body: ListView(
        padding: pagePadding(context, top: 14),
        children: [
          const SyncStatusShelf(),
          Live<List<SyncConflict>>(
            watch: () =>
                (db.select(db.syncConflicts)
                      ..where((t) => t.resolvedAt.isNull())
                      ..orderBy([(t) => OrderingTerm.desc(t.detectedAt)]))
                    .watch(),
            builder: (context, list) {
              final review = [...?list?.where((c) => !_waits(c))];
              final waiting = [...?list?.where(_waits)];
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (review.isNotEmpty)
                    Shelf(
                      title: 'تحتاج مراجعتك',
                      children: [for (final c in review) _ConflictTile(c)],
                    ),
                  if (waiting.isNotEmpty)
                    Shelf(
                      title: 'بانتظار جهاز آخر',
                      children: [for (final c in waiting) _ConflictTile(c)],
                    ),
                ],
              );
            },
          ),
          Live<List<(String, int)>>(
            watch: () => _pendingByKind(db),
            builder: (context, list) => list == null || list.isEmpty
                ? const SizedBox.shrink()
                : Shelf(
                    title: 'بانتظار الرفع',
                    divided: false,
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                    children: [
                      for (final (table, n) in list)
                        InfoRow(_label(table), '$n'),
                    ],
                  ),
          ),
          Live<List<({String message, int at, int n})>>(
            watch: () => _errors(db),
            builder: (context, list) => list == null || list.isEmpty
                ? const SizedBox.shrink()
                : Shelf(
                    title: 'أخطاء سابقة',
                    children: [
                      for (final e in list)
                        ListTile(
                          title: Text(
                            e.message,
                            maxLines: 4,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            joinText([
                              'آخر مرة ${dateTimeText(e.at)}',
                              if (e.n > 1) 'تكرر ${timesCount(e.n)}',
                            ]),
                          ),
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  /// عدد ما لم يُرفع من كل نوع. عدة تعديلات على السجل نفسه تُرفع مرة.
  static Stream<List<(String, int)>> _pendingByKind(AppDatabase db) => db
      .customSelect(
        'SELECT entity_table AS t, COUNT(DISTINCT entity_id) AS n '
        "FROM sync_outbox WHERE status = 'pending' "
        'AND NOT ${localOnlySql('sync_outbox')} '
        'GROUP BY entity_table ORDER BY n DESC',
        readsFrom: {db.syncOutbox, db.auditLog},
      )
      .watch()
      .map(
        (rows) => [
          for (final r in rows) (r.read<String>('t'), r.read<int>('n')),
        ],
      );

  /// الخطأ نفسه يتكرر كل محاولة، والانقطاع الواحد يأتي بنصوص كثيرة: سطر واحد
  /// لكل سبب، بآخر مرة وعدد المرات.
  static Stream<List<({String message, int at, int n})>> _errors(
    AppDatabase db,
  ) => db
      .customSelect(
        'SELECT message, MAX(at) AS at, COUNT(*) AS n FROM sync_errors '
        'GROUP BY message ORDER BY at DESC',
        readsFrom: {db.syncErrors},
      )
      .watch()
      .map((rows) {
        final out = <String, ({String message, int at, int n})>{};
        for (final r in rows) {
          final text = syncErrorText(r.read<String>('message'));
          final old = out[text];
          out[text] = (
            message: text,
            at: old?.at ?? r.read<int>('at'),
            n: (old?.n ?? 0) + r.read<int>('n'),
          );
        }
        return out.values.take(10).toList();
      });
}

/// حالة الرفع الآن، وزر «مزامنة الآن».
class SyncStatusShelf extends StatelessWidget {
  const SyncStatusShelf({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final runner = s.syncRunner!;
    return Live<SyncCounts>(
      watch: s.watchSyncCounts,
      builder: (context, v) => ValueListenableBuilder<SyncRunnerState>(
        valueListenable: runner.state,
        builder: (context, run, _) {
          final pending = v?.pending ?? 0;
          final offline = run.last?.status == SyncRunStatus.offline;
          final failed = run.last?.status == SyncRunStatus.failed;
          final error = run.last?.error ?? '';
          final t = tintColors(context, pending == 0 ? Tint.good : Tint.warn);
          return Shelf(
            margin: EdgeInsets.zero,
            divided: false,
            padding: const EdgeInsets.all(16),
            children: [
              Row(
                children: [
                  Container(
                    width: 52,
                    height: 36,
                    decoration: ShapeDecoration(
                      color: t.soft,
                      shape: const StadiumBorder(),
                    ),
                    child: Icon(
                      pending == 0
                          ? Icons.cloud_done_outlined
                          : offline
                          ? Icons.cloud_off_outlined
                          : Icons.cloud_upload_outlined,
                      color: t.onSoft,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          pending == 0
                              ? 'كل بيانات هذا الجهاز مرفوعة'
                              : 'بانتظار الرفع: $pending',
                          style: context.texts.titleMedium,
                        ),
                        Text(
                          offline
                              ? isQuotaError(error)
                                    ? syncErrorText(error)
                                    : 'لا يوجد إنترنت. تُرفع وحدها عند رجوعه.'
                              : failed
                              ? syncErrorText(error)
                              : run.lastRunAt == null
                              ? 'جارٍ الاتصال…'
                              : 'آخر مزامنة ${clockText(run.lastRunAt!.hour, run.lastRunAt!.minute)}',
                          style: context.texts.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              SaveButton(
                label: 'مزامنة الآن',
                busy: run.running,
                onPressed: () => runner.syncNow(force: true),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _ConflictTile extends StatelessWidget {
  const _ConflictTile(this.c);
  final SyncConflict c;

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final waiting = _waits(c);
    final badHash = c.localPayload == '"__bad_hash__"';
    final rejected = c.localPayload.startsWith(rejectedMarker);
    final master =
        masterTables.contains(c.entityTable) && !badHash && !rejected;
    final puller = s.syncRunner?.engine.puller;
    final canResolve =
        puller != null && canResolveConflicts(context) && !waiting;
    final text = waiting
        ? 'وصل قبل سجل مرتبط به، ويُضاف وحده عند وصوله'
        : badHash
        ? 'وصل من جهاز آخر ناقصًا أو متغيرًا، فلم يُضف'
        : rejected
        ? 'من جهاز آخر، ولم يُقبل على هذا الجهاز. لم يتغير شيء هنا'
        : master
        ? 'عُدّل على جهازين. أي نسخة تبقى؟'
        : 'وصل من جهاز آخر بقيم مختلفة. لم يُستبدل شيء، والنسختان محفوظتان';
    Future<void> act(Future<void> Function() op, String done) async {
      final ok = await runGuarded(context, op);
      if (ok && context.mounted) {
        showSuccess(context, done);
        unawaited(s.syncRunner?.syncNow());
      }
    }

    Widget button(String label, Future<void> Function() op, String done) =>
        TextButton(onPressed: () => act(op, done), child: Text(label));

    final title = context.texts.bodyLarge;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (master) _Diff(c) else Text(_label(c.entityTable), style: title),
          Text(text),
          Text(dateTimeText(c.detectedAt), style: context.texts.bodySmall),
          if (canResolve)
            Wrap(
              children: [
                if (master) ...[
                  button(
                    'إبقاء نسخة هذا الجهاز',
                    () => puller.resolveMasterConflict(
                      ctx,
                      c.id,
                      keepLocal: true,
                    ),
                    'بقيت نسخة هذا الجهاز',
                  ),
                  button(
                    'أخذ نسخة الجهاز الآخر',
                    () => puller.resolveMasterConflict(
                      ctx,
                      c.id,
                      keepLocal: false,
                    ),
                    'أُخذت نسخة الجهاز الآخر',
                  ),
                ] else ...[
                  if (rejected)
                    button(
                      'إعادة المحاولة',
                      () => puller.retryRejected(ctx, c.id),
                      'حُفظ على هذا الجهاز',
                    ),
                  button(
                    'تمت المراجعة',
                    () => puller.acknowledge(ctx, c.id),
                    'تمت المراجعة',
                  ),
                ],
              ],
            ),
        ],
      ),
    );
  }
}

/// اسم السجل، وكل قيمة مختلفة: هنا وعلى الجهاز الآخر.
class _Diff extends StatefulWidget {
  const _Diff(this.c);
  final SyncConflict c;

  @override
  State<_Diff> createState() => _DiffState();
}

class _DiffState extends State<_Diff> {
  late final _diff = conflictDiff(AppScope.of(context).db, widget.c);

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _diff,
    builder: (context, snap) {
      final d = snap.data;
      final small = context.texts.bodySmall;
      Widget cell(String v, {TextStyle? style}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Text(bidi(v), style: style),
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            d?.name == null
                ? _label(widget.c.entityTable)
                : '${_label(widget.c.entityTable)}: ${bidi(d!.name!)}',
            style: context.texts.bodyLarge,
          ),
          if (d != null && d.fields.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Table(
                columnWidths: const {0: FlexColumnWidth(0.8)},
                children: [
                  TableRow(
                    children: [
                      cell(''),
                      cell('هذا الجهاز', style: small),
                      cell('الجهاز الآخر', style: small),
                    ],
                  ),
                  for (final f in d.fields)
                    TableRow(
                      children: [
                        cell(f.label, style: small),
                        cell(f.here),
                        cell(f.there),
                      ],
                    ),
                ],
              ),
            ),
        ],
      );
    },
  );
}
