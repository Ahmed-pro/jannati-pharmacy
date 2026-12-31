import 'package:material_ui/material_ui.dart';

import '../theme.dart';

import '../../app_services.dart';
import '../../core/dates.dart';
import '../../core/permissions.dart';
import '../../sync/sync_engine.dart';
import '../../sync/sync_runner.dart';
import '../screens/backup_screen.dart';
import '../screens/sync_queue_screen.dart';

/// حالة المزامنة بوضوح: كم عملية تنتظر، هل هناك أخطاء أو تعارضات.
class SyncStatusCard extends StatelessWidget {
  const SyncStatusCard({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    if (s.isDemo) return const SizedBox.shrink();
    final runner = s.syncRunner;
    return StreamBuilder<SyncCounts>(
      stream: s.watchSyncCounts(),
      builder: (context, snap) {
        final c = snap.data ?? const SyncCounts();
        return ValueListenableBuilder<SyncRunnerState>(
          valueListenable:
              runner?.state ?? ValueNotifier(const SyncRunnerState()),
          builder: (context, rs, _) {
            final (icon, color, title) = _describe(
              context,
              c,
              rs,
              runner,
              s.isLocal,
            );
            return Card(
              child: InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const SyncQueueScreen()),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(icon, color: color, size: 32),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              title,
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                          ),
                          if (rs.running)
                            const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      if (runner == null &&
                          s.backups != null &&
                          can(SessionScope.of(context), Permission.backupData))
                        const _OutsideCopy(),
                      if (runner != null)
                        Text('عمليات بانتظار الرفع: ${c.pending}'),
                      if (c.conflicts > 0)
                        Text(
                          'تعارضات تحتاج مراجعة: ${c.conflicts}',
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      if (c.failing > 0 && c.lastError != null)
                        Text(
                          'آخر خطأ: ${c.lastError}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      if (runner != null) ...[
                        const SizedBox(height: 12),
                        OutlinedButton.icon(
                          onPressed: rs.running ? null : runner.syncNow,
                          icon: const Icon(Icons.sync),
                          label: const Text('مزامنة الآن'),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  (IconData, Color, String) _describe(
    BuildContext context,
    SyncCounts c,
    SyncRunnerState rs,
    SyncRunner? runner,
    bool isLocal,
  ) {
    final cs = Theme.of(context).colorScheme;
    if (isLocal && runner == null) {
      return (
        Icons.phone_android,
        cs.outline,
        'البيانات على هذا الجهاز فقط (غير مربوط بأجهزة أخرى)',
      );
    }
    if (runner == null) {
      return (Icons.cloud_off, cs.outline, 'المزامنة غير مفعلة');
    }
    if (c.conflicts > 0) {
      return (Icons.warning_amber_rounded, cs.error, 'يوجد تعارض في المزامنة');
    }
    if (rs.last?.status == SyncRunStatus.offline && c.pending > 0) {
      return (
        Icons.cloud_off,
        context.appColors.warning,
        'لا يوجد إنترنت – البيانات محفوظة على الجهاز',
      );
    }
    if (c.pending > 0) {
      return (
        Icons.cloud_upload_outlined,
        context.appColors.warning,
        'بانتظار المزامنة',
      );
    }
    return (
      Icons.cloud_done_outlined,
      context.appColors.success,
      'كل البيانات متزامنة',
    );
  }
}

/// الجهاز غير المربوط تضيع بياناته بضياعه، والنسخة التلقائية عليه هو نفسه:
/// تذكير بإرسال نسخة خارجه كل أسبوع.
class _OutsideCopy extends StatelessWidget {
  const _OutsideCopy();

  static const _days = 7;

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return StreamBuilder<({int? shared, int? since})>(
      stream: s.backups!.watchOutsideCopy(s.db),
      builder: (context, snap) {
        final shared = snap.data?.shared;
        final from = shared ?? snap.data?.since;
        if (from == null) return const SizedBox.shrink();
        final due = daysInclusive(localDateOf(from), todayLocal()) > _days;
        if (!due && shared == null) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              shared == null
                  ? 'لم ترسل أي نسخة احتياطية خارج الجوال. إن ضاع الجوال '
                        'ضاعت بياناتك.'
                  : 'آخر نسخة أرسلتها خارج الجوال: ${localDateOf(shared)}',
              style: due ? TextStyle(color: context.appColors.warning) : null,
            ),
            if (due) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const BackupScreen()),
                ),
                icon: const Icon(Icons.share_outlined),
                label: const Text('إرسال نسخة'),
              ),
            ],
          ],
        );
      },
    );
  }
}
