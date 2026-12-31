import 'dart:async';

import 'package:drift/drift.dart' hide Column;
import 'package:material_ui/material_ui.dart';

import '../../app_services.dart';
import '../../core/permissions.dart';
import '../../data/db/database.dart';
import '../../data/db/schema_sql.dart';
import '../../data/repo/record_marks.dart';
import '../../sync/sync_pull.dart';
import '../widgets/common.dart';

const tableLabels = {
  'suppliers': 'مورد',
  'medicines': 'صنف',
  'substances': 'مادة فعالة',
  'medical_info': 'معلومة طبية',
  'customers': 'زبون',
  'expense_categories': 'تصنيف مصروف',
  'employees': 'موظف',
  'batches': 'تشغيلة',
  'stock_movements': 'حركة مخزون',
  'sales_invoices': 'فاتورة بيع',
  'sales_invoice_lines': 'بند فاتورة بيع',
  'sales_invoice_voids': 'إلغاء فاتورة بيع',
  'purchase_invoices': 'فاتورة شراء',
  'purchase_invoice_lines': 'بند فاتورة شراء',
  'purchase_invoice_voids': 'إلغاء فاتورة شراء',
  'payments': 'دفعة',
  'expenses': 'مصروف',
  'employee_pay_terms': 'شروط أجر',
  'attendance_events': 'حضور/انصراف',
  'employee_ledger': 'حركة حساب موظف',
  'audit_log': 'سجل تدقيق',
};

String _time(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms).toLocal();
  String two(int x) => x.toString().padLeft(2, '0');
  return '${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
}

/// تفاصيل طابور المزامنة: المعلّق، التعارضات، سجل الأخطاء.
class SyncQueueScreen extends StatelessWidget {
  const SyncQueueScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final db = s.db;
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('حالة المزامنة'),
          actions: [
            if (s.syncRunner != null)
              IconButton(
                tooltip: 'إعادة المحاولة الآن',
                icon: const Icon(Icons.sync),
                onPressed: () => s.syncRunner!.syncNow(force: true),
              ),
          ],
          bottom: const TabBar(
            tabs: [
              Tab(text: 'بانتظار الرفع'),
              Tab(text: 'تعارضات'),
              Tab(text: 'سجل الأخطاء'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            if (s.syncRunner == null)
              const Center(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Text(
                    'هذا الجهاز غير مربوط بأجهزة أخرى، فلا شيء بانتظار الرفع. '
                    'عند ربطه تُرفع بياناته مرة واحدة.',
                    textAlign: TextAlign.center,
                  ),
                ),
              )
            else
              _list<SyncOutboxData>(
                (db.select(db.syncOutbox)
                      ..where(
                        (t) =>
                            t.status.equals('pending') &
                            CustomExpression<bool>(
                              'NOT ${localOnlySql('sync_outbox')}',
                            ),
                      )
                      ..orderBy([(t) => OrderingTerm.asc(t.seq)])
                      ..limit(500))
                    .watch(),
                empty: 'لا توجد عمليات معلّقة',
                tile: (e) => ListTile(
                  leading: const Icon(Icons.schedule),
                  title: Text(tableLabels[e.entityTable] ?? e.entityTable),
                  subtitle: Text(
                    [
                      _time(e.createdAt),
                      if (e.attempts > 0) 'محاولات: ${e.attempts}',
                      if (e.lastError != null) e.lastError!,
                    ].join(' • '),
                  ),
                ),
              ),
            _list<SyncConflict>(
              (db.select(db.syncConflicts)
                    ..where((t) => t.resolvedAt.isNull())
                    ..orderBy([(t) => OrderingTerm.desc(t.detectedAt)]))
                  .watch(),
              empty: 'لا توجد تعارضات',
              tile: (c) => _ConflictTile(conflict: c),
            ),
            _list<SyncError>(
              (db.select(db.syncErrors)
                    ..orderBy([(t) => OrderingTerm.desc(t.id)])
                    ..limit(200))
                  .watch(),
              empty: 'لا توجد أخطاء',
              tile: (e) => ListTile(
                leading: const Icon(Icons.error_outline),
                title: Text(e.message, maxLines: 3),
                subtitle: Text(_time(e.at)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _list<T>(
    Stream<List<T>> stream, {
    required String empty,
    required Widget Function(T) tile,
  }) {
    return StreamBuilder<List<T>>(
      stream: stream,
      builder: (context, snap) {
        final items = snap.data;
        if (items == null) {
          return const Center(child: CircularProgressIndicator());
        }
        if (items.isEmpty) return Center(child: Text(empty));
        return ListView.separated(
          itemCount: items.length,
          separatorBuilder: (_, _) => const Divider(height: 1),
          itemBuilder: (_, i) => tile(items[i]),
        );
      },
    );
  }
}

class _ConflictTile extends StatelessWidget {
  const _ConflictTile({required this.conflict});
  final SyncConflict conflict;

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final c = conflict;
    final label = tableLabels[c.entityTable] ?? c.entityTable;
    final waiting = c.localPayload == waitingParentMarker;
    final badHash = c.localPayload == '"__bad_hash__"';
    final rejected = c.localPayload.startsWith(rejectedMarker);
    final master =
        masterTables.contains(c.entityTable) && !badHash && !rejected;
    final puller = s.syncRunner?.engine.puller;
    final canResolve =
        puller != null && can(ctx, Permission.reversePayments) && !waiting;
    final text = waiting
        ? 'وصل قبل سجل مرتبط به، ويُطبّق تلقائيًا عند وصوله'
        : badHash
        ? 'سجل على الخادم لا تطابق بصمته محتواه، فلم يُطبّق'
        : rejected
        ? 'سجل من جهاز آخر لم يُقبل على هذا الجهاز، ولم يتغير شيء هنا'
        : master
        ? 'عُدّل على جهازين: اختر النسخة المعتمدة'
        : 'سجل مختلف بنفس المعرّف: لم يُستبدل شيء، النسختان محفوظتان';
    Future<void> act(Future<void> Function() op, String done) async {
      final ok = await runGuarded(context, op);
      if (ok && context.mounted) {
        showSuccess(context, done);
        unawaited(s.syncRunner?.syncNow());
      }
    }

    return ListTile(
      isThreeLine: canResolve,
      leading: Icon(
        waiting ? Icons.hourglass_empty : Icons.warning_amber_rounded,
        color: waiting ? null : Theme.of(context).colorScheme.error,
      ),
      title: Text(label),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('${_time(c.detectedAt)} • $text'),
          if (canResolve)
            Wrap(
              spacing: 8,
              children: [
                if (master) ...[
                  TextButton(
                    onPressed: () => act(
                      () => puller.resolveMasterConflict(
                        ctx,
                        c.id,
                        keepLocal: true,
                      ),
                      'اعتُمدت نسختك',
                    ),
                    child: const Text('الإبقاء على نسختي'),
                  ),
                  TextButton(
                    onPressed: () => act(
                      () => puller.resolveMasterConflict(
                        ctx,
                        c.id,
                        keepLocal: false,
                      ),
                      'اعتُمدت نسخة الجهاز الآخر',
                    ),
                    child: const Text('اعتماد نسخة الجهاز الآخر'),
                  ),
                ] else ...[
                  if (rejected)
                    TextButton(
                      onPressed: () => act(
                        () => puller.retryRejected(ctx, c.id),
                        'حُفظ السجل على هذا الجهاز',
                      ),
                      child: const Text('إعادة المحاولة'),
                    ),
                  TextButton(
                    onPressed: () => act(
                      () => puller.acknowledge(ctx, c.id),
                      'تم التعليم كمراجَع',
                    ),
                    child: const Text('تمت المراجعة'),
                  ),
                ],
              ],
            ),
        ],
      ),
    );
  }
}
