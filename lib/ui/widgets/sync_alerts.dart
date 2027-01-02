import 'package:material_ui/material_ui.dart';

import '../../app_services.dart';
import '../../core/dates.dart';
import '../../core/permissions.dart';
import '../../sync/remote_store.dart';
import '../../sync/sync_engine.dart';
import '../../sync/sync_runner.dart';
import '../screens/backup_screen.dart';
import '../screens/sync_queue_screen.dart';
import 'common.dart';
import 'live.dart';

/// ما ينتظر المستخدم في المزامنة والنسخ الاحتياطي: تعارض، توقف، أو نسخة لم
/// تُرسل خارج الجوال. لا يعطي شيئًا إن كان كل شيء بخير.
class SyncAlerts extends StatelessWidget {
  const SyncAlerts({super.key, required this.builder});
  final Widget Function(BuildContext context, List<Widget> rows) builder;

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    // نسخة العرض لا ترتبط ولا تُنسخ.
    if (s.isDemo) return builder(context, const []);
    final runner = s.syncRunner;
    if (runner == null) return _backup(context);
    void open() => Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => const SyncQueueScreen()));
    return Live<SyncCounts>(
      watch: s.watchSyncCounts,
      builder: (context, v) => ValueListenableBuilder<SyncRunnerState>(
        valueListenable: runner.state,
        builder: (context, run, _) {
          final c = v ?? const SyncCounts();
          final offline = run.last?.status == SyncRunStatus.offline;
          final quota = isQuotaError(run.last?.error);
          return builder(context, [
            if (c.conflicts > 0 && canResolveConflicts(context))
              AttentionRow(
                icon: Icons.warning_amber_rounded,
                tint: Tint.bad,
                text: '$conflictsText: ${c.conflicts}',
                onTap: open,
              ),
            if (offline && c.pending > 0)
              AttentionRow(
                icon: Icons.cloud_off_outlined,
                tint: Tint.warn,
                text: quota
                    ? quotaText
                    : 'لا يوجد إنترنت. بياناتك محفوظة على الجهاز',
                hint: quota
                    ? 'بياناتك محفوظة على الجهاز، وتُرفع وحدها غدًا: ${c.pending}'
                    : 'تُرفع وحدها عند رجوع الاتصال: ${c.pending}',
                onTap: open,
              )
            else if (c.failing > 0 && c.lastError != null)
              AttentionRow(
                icon: Icons.sync_problem,
                tint: Tint.warn,
                text: 'لم تُرفع بعض البيانات بعد',
                hint: syncErrorText(c.lastError!),
                onTap: open,
              ),
          ]);
        },
      ),
    );
  }

  /// الجهاز غير المربوط تضيع بياناته بضياعه، والنسخة التلقائية عليه هو نفسه:
  /// تذكير بإرسال نسخة خارجه كل أسبوع.
  Widget _backup(BuildContext context) {
    final s = AppScope.of(context);
    final backups = s.backups;
    if (backups == null ||
        !can(SessionScope.of(context), Permission.backupData)) {
      return builder(context, const []);
    }
    return Live<({int? shared, int? since})>(
      watch: () => backups.watchOutsideCopy(s.db),
      builder: (context, v) {
        final from = v?.shared ?? v?.since;
        final due =
            from != null &&
            daysInclusive(localDateOf(from), todayLocal()) > outsideCopyDays;
        return builder(context, [
          if (due)
            AttentionRow(
              icon: Icons.ios_share,
              tint: Tint.warn,
              text: 'أرسل نسخة احتياطية خارج الجوال',
              hint: v!.shared == null
                  ? 'لم تُرسل أي نسخة بعد. إن ضاع الجوال ضاعت بياناتك'
                  : 'آخر نسخة أرسلتها يوم ${dateText(localDateOf(v.shared!))}',
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const BackupScreen()),
              ),
            ),
        ]);
      },
    );
  }
}

/// كل كم يوم يُطلب إرسال نسخة خارج الجوال.
const outsideCopyDays = 7;
