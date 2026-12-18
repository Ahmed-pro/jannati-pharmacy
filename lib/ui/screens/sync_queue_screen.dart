import 'package:drift/drift.dart' hide Column;
import 'package:material_ui/material_ui.dart';

import '../../app_services.dart';
import '../../data/db/database.dart';

const tableLabels = {
  'suppliers': 'مورد',
  'medicines': 'صنف',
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
                onPressed: () => s.syncRunner!.syncNow(),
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
            _list<SyncOutboxData>(
              (db.select(db.syncOutbox)
                    ..where((t) => t.status.equals('pending'))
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
              tile: (c) => ListTile(
                leading: Icon(
                  Icons.warning_amber_rounded,
                  color: Theme.of(context).colorScheme.error,
                ),
                title: Text(tableLabels[c.entityTable] ?? c.entityTable),
                subtitle: Text(
                  '${_time(c.detectedAt)} • النسختان محفوظتان ولم يُستبدل أي شيء',
                ),
              ),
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
