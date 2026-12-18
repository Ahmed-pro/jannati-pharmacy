import 'package:material_ui/material_ui.dart';

import '../../app_services.dart';
import '../../auth/auth_service.dart';
import '../../data/db/database.dart';
import '../../data/demo/demo_data.dart';
import '../widgets/common.dart';
import 'backup_screen.dart';
import 'printer_settings_screen.dart';
import 'sync_queue_screen.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key, required this.user});

  final AppUser user;

  Future<void> _confirmSignOut(BuildContext context) async {
    final s = AppScope.of(context);
    final pending = (await s.watchSyncCounts().first).pending;
    if (!context.mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تسجيل الخروج'),
        content: Text(
          s.isLocal
              ? 'بياناتك محفوظة على هذا الجهاز، وتدخل مرة أخرى بكلمة المرور.'
              : pending > 0
              ? 'يوجد $pending عملية لم تُرفع بعد. ستبقى محفوظة على هذا الجهاز '
                    'وتُرفع عند الدخول مجددًا. تسجيل الدخول مرة أخرى يحتاج إنترنت.'
              : 'تسجيل الدخول مرة أخرى يحتاج إنترنت. هل تريد المتابعة؟',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(100, 44)),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('خروج'),
          ),
        ],
      ),
    );
    if (ok == true) await s.auth!.signOut();
  }

  Future<void> _loadDemo(BuildContext context) async {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final ok = await confirmDialog(
      context,
      title: 'تحميل بيانات تجريبية',
      message:
          'هذه بيانات للتجربة فقط، وتُسجَّل كأنها عمليات حقيقية '
          '(مشتريات ومبيعات ودفعات). لا يمكن حذفها لاحقًا إلا بمسح بيانات '
          'التطبيق من إعدادات الجوال. هل تريد المتابعة؟',
      confirm: 'تحميل',
    );
    if (!ok || !context.mounted) return;
    final done = await runGuarded(context, () => loadDemoData(s.db, ctx));
    if (done && context.mounted) {
      showSuccess(context, 'تم تحميل البيانات التجريبية');
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Column(
            children: [
              ListTile(
                leading: const Icon(Icons.person_outline),
                title: Text(user.displayName.isEmpty ? '—' : user.displayName),
                subtitle: Text(user.email, textDirection: TextDirection.ltr),
                trailing: Chip(label: Text(user.roleLabel)),
              ),
              FutureBuilder<String>(
                future: s.db.deviceId(),
                builder: (context, snap) => ListTile(
                  leading: const Icon(Icons.phone_android),
                  title: const Text('معرّف هذا الجهاز'),
                  subtitle: SelectableText(
                    snap.data ?? '…',
                    textDirection: TextDirection.ltr,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: ListTile(
            leading: const Icon(Icons.sync),
            title: const Text('حالة المزامنة وسجل الأخطاء'),
            trailing: const Icon(Icons.chevron_left),
            onTap: () => Navigator.of(
              context,
            ).push(MaterialPageRoute(builder: (_) => const SyncQueueScreen())),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: ListTile(
            leading: const Icon(Icons.print_outlined),
            title: const Text('الطباعة وبيانات الفاتورة'),
            subtitle: const Text('اسم الصيدلية، الطابعة الحرارية أو Wi-Fi'),
            trailing: const Icon(Icons.chevron_left),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const PrinterSettingsScreen()),
            ),
          ),
        ),
        if (s.backups != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Card(
              child: ListTile(
                leading: const Icon(Icons.backup_outlined),
                title: const Text('النسخ الاحتياطي والاستعادة'),
                trailing: const Icon(Icons.chevron_left),
                onTap: () => Navigator.of(
                  context,
                ).push(MaterialPageRoute(builder: (_) => const BackupScreen())),
              ),
            ),
          ),
        if (s.isLocal && user.role == 'owner')
          StreamBuilder<bool>(
            stream: watchHasBusinessData(s.db),
            builder: (context, snap) {
              if (snap.data != false) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Card(
                  child: ListTile(
                    leading: const Icon(Icons.science_outlined),
                    title: const Text('تحميل بيانات تجريبية'),
                    subtitle: const Text(
                      '20 دواء بأسماء إنجليزية، موردون، زبائن، مشتريات ومبيعات',
                    ),
                    trailing: const Icon(Icons.chevron_left),
                    onTap: () => _loadDemo(context),
                  ),
                ),
              );
            },
          ),
        const SizedBox(height: 24),
        OutlinedButton.icon(
          onPressed: () => _confirmSignOut(context),
          icon: const Icon(Icons.logout),
          label: const Text('تسجيل الخروج'),
        ),
      ],
    );
  }
}
