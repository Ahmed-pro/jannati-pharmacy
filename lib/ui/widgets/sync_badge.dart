import 'package:material_ui/material_ui.dart';

import '../theme.dart';

import '../../app_services.dart';
import '../screens/sync_queue_screen.dart';

/// أيقونة صغيرة في الشريط العلوي تبيّن حالة المزامنة دائمًا.
class SyncBadge extends StatelessWidget {
  const SyncBadge({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    // نسخة العرض لا ترتبط بأجهزة أخرى.
    if (s.isDemo) return const SizedBox.shrink();
    // غير مربوط: لا شيء يُرفع، فلا معنى لعدد العمليات.
    if (s.syncRunner == null) {
      return IconButton(
        tooltip: 'غير مربوط بأجهزة أخرى',
        onPressed: () => Navigator.of(context)
            .push(MaterialPageRoute(builder: (_) => const SyncQueueScreen())),
        icon: Icon(
          Icons.cloud_off_outlined,
          color: Theme.of(context).colorScheme.outline,
        ),
      );
    }
    return StreamBuilder<SyncCounts>(
      stream: s.watchSyncCounts(),
      builder: (context, snap) {
        final c = snap.data ?? const SyncCounts();
        final cs = Theme.of(context).colorScheme;
        final (icon, color, tip) = c.conflicts > 0
            ? (Icons.warning_amber_rounded, cs.error, 'يوجد تعارض')
            : c.pending > 0
            ? (
                Icons.cloud_upload_outlined,
                context.appColors.warning,
                '${c.pending} بانتظار المزامنة',
              )
            : (Icons.cloud_done_outlined, context.appColors.success, 'متزامن');
        return IconButton(
          tooltip: tip,
          onPressed: () => Navigator.of(context)
              .push(MaterialPageRoute(builder: (_) => const SyncQueueScreen())),
          icon: Badge(
            isLabelVisible: c.pending > 0,
            label: Text('${c.pending}'),
            child: Icon(icon, color: color),
          ),
        );
      },
    );
  }
}
