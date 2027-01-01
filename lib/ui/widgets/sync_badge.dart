import 'package:material_ui/material_ui.dart';

import '../../app_services.dart';
import '../screens/sync_queue_screen.dart';
import '../theme.dart';
import 'live.dart';

/// أيقونة صغيرة أعلى الرئيسية تبيّن إن وصلت بيانات هذا الجهاز للأجهزة الأخرى.
/// العدد والتفاصيل في شاشتها.
class SyncBadge extends StatelessWidget {
  const SyncBadge({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    // غير مربوط أو نسخة عرض: لا شيء يُرفع.
    if (s.syncRunner == null) return const SizedBox.shrink();
    return Live<SyncCounts>(
      watch: s.watchSyncCounts,
      builder: (context, v) {
        final c = v ?? const SyncCounts();
        final (icon, color, tip) = c.conflicts > 0
            ? (
                Icons.warning_amber_rounded,
                context.colors.error,
                'تعديل على جهازين يحتاج مراجعتك',
              )
            : c.pending > 0
            ? (
                Icons.cloud_upload_outlined,
                context.appColors.warning,
                'بانتظار الرفع: ${c.pending}',
              )
            : (
                Icons.cloud_done_outlined,
                context.appColors.success,
                'كل البيانات مرفوعة',
              );
        return IconButton(
          tooltip: tip,
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const SyncQueueScreen()),
          ),
          icon: Icon(icon, color: color),
        );
      },
    );
  }
}
