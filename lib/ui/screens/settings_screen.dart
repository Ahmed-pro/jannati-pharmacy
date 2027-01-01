import 'package:material_ui/material_ui.dart';

import '../theme.dart';

import '../../app_services.dart';
import '../../auth/auth_service.dart';
import '../../core/sfx.dart';
import '../../data/db/database.dart';
import '../../data/demo/demo_data.dart';
import '../../core/permissions.dart';
import '../../data/integrity.dart';
import '../../data/repo/price_tiers.dart';
import '../widgets/brand.dart';
import '../widgets/common.dart';
import 'activation_screen.dart';
import 'backup_screen.dart';
import 'cloud_link_screen.dart';
import 'printer_settings_screen.dart';
import 'sync_queue_screen.dart';
import 'users_screen.dart';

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
    if (ok == true) await s.auth.signOut();
  }

  Future<void> _loadDemo(BuildContext context) async {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final ok = await confirmDialog(
      context,
      title: 'تحميل بيانات تجريبية',
      message:
          'هذه بيانات للتجربة فقط، وتُسجَّل كأنها عمليات حقيقية '
          '(مشتريات ومبيعات ودفعات). لحذفها لاحقًا استعمل «مسح كل البيانات» '
          'من هذه الصفحة. هل تريد المتابعة؟',
      confirm: 'تحميل',
    );
    if (!ok || !context.mounted) return;
    final done = await runGuarded(context, () => loadDemoData(s.db, ctx));
    if (done && context.mounted) {
      showSuccess(context, 'تم تحميل البيانات التجريبية');
    }
  }

  static const _clearWord = 'مسح';

  Future<void> _clearData(BuildContext context) async {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    if (!await confirmDialog(
      context,
      title: 'مسح كل البيانات',
      message:
          'سيُمسح كل شيء: الأدوية والكميات، الفواتير، الزبائن والديون، '
          'الموردون، الصندوق، المصروفات والموظفون ورواتبهم.\n\n'
          'يبقى: حسابات الدخول، الإعدادات، والتفعيل.\n\n'
          'تُحفظ نسخة احتياطية أولًا، وتقدر ترجع لها من «النسخ الاحتياطي».',
      confirm: 'متابعة',
      danger: true,
    )) {
      return;
    }
    if (!context.mounted) return;
    final typed = await askText(
      context,
      title: 'للتأكيد اكتب كلمة: $_clearWord',
      label: _clearWord,
      confirm: 'مسح نهائي',
    );
    if (typed == null || !context.mounted) return;
    if (typed.trim() != _clearWord) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('لم تُكتب الكلمة صحيحة، ولم يُمسح شيء')),
      );
      return;
    }
    final done = await runGuarded(
      context,
      () => s.backups!.clear(liveDb: s.db, liveFile: s.dbFile!, ctx: ctx),
    );
    if (done) await s.restart!();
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
                subtitle: Text(
                  user.email,
                  textDirection: TextDirection.ltr,
                  textAlign: TextAlign.right,
                ),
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
                    textAlign: TextAlign.right,
                  ),
                ),
              ),
            ],
          ),
        ),
        if (s.license case final l? when !s.isDemo) ...[
          const SizedBox(height: 12),
          Card(
            child: ListenableBuilder(
              listenable: l,
              builder: (context, _) => ListTile(
                leading: const Icon(Icons.key_outlined),
                title: const Text('تفعيل التطبيق'),
                subtitle: Text(licenseStatusText(l)),
                trailing: const Icon(Icons.chevron_left),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => ActivationScreen(service: l),
                  ),
                ),
              ),
            ),
          ),
        ],
        if (s.isLocal && user.role == 'owner') ...[
          const SizedBox(height: 12),
          Card(
            child: ListTile(
              leading: const Icon(Icons.manage_accounts_outlined),
              title: const Text('المستخدمون والصلاحيات'),
              subtitle: const Text('إضافة موظفين وتحديد ما يسمح لكل واحد'),
              trailing: const Icon(Icons.chevron_left),
              onTap: () => Navigator.of(context)
                  .push(MaterialPageRoute(builder: (_) => const UsersScreen())),
            ),
          ),
        ],
        if (s.cloud case final cloud? when user.role == 'owner') ...[
          const SizedBox(height: 12),
          Card(
            child: ListTile(
              leading: const Icon(Icons.devices_outlined),
              title: const Text('ربط الأجهزة'),
              subtitle: Text(
                !cloud.isLinked
                    ? 'ليرى كل جهاز بيع ومخزون الأجهزة الأخرى'
                    : cloud.needsSignIn
                    ? 'انتهى الربط. افتحها لتعيد الربط'
                    : 'هذا الجهاز مربوط',
              ),
              trailing: const Icon(Icons.chevron_left),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const CloudLinkScreen(),
                ),
              ),
            ),
          ),
        ],
        if (!s.isDemo) ...[
          const SizedBox(height: 12),
          Card(
            child: ListTile(
              leading: const Icon(Icons.sync),
              title: const Text('حالة المزامنة وسجل الأخطاء'),
              trailing: const Icon(Icons.chevron_left),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const SyncQueueScreen()),
              ),
            ),
          ),
        ],
        const SizedBox(height: 12),
        Card(
          child: ListTile(
            leading: const Icon(Icons.health_and_safety_outlined),
            title: const Text('فحص سلامة البيانات'),
            subtitle: const Text('الملف، الروابط، الفواتير ودفعاتها'),
            trailing: const Icon(Icons.chevron_left),
            onTap: () => _runIntegrityCheck(context),
          ),
        ),
        if (can(SessionScope.of(context), Permission.manageInventory)) ...[
          const SizedBox(height: 12),
          Card(child: _PricePolicyTile(db: s.db)),
        ],
        const SizedBox(height: 12),
        const Card(child: ThemeModeTile()),
        const SizedBox(height: 12),
        Card(child: _SoundsTile(db: s.db)),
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
        if (s.isLocal && s.syncRunner == null && user.role == 'owner')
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
        // المربوط لا يُمسح: بياناته ترجع من السحابة. يُفصل أولًا.
        if (s.isLocal &&
            s.syncRunner == null &&
            user.role == 'owner' &&
            s.backups != null &&
            s.dbFile != null) ...[
          const SizedBox(height: 12),
          Card(
            child: ListTile(
              leading: Icon(
                Icons.delete_sweep_outlined,
                color: Theme.of(context).colorScheme.error,
              ),
              title: const Text('مسح كل البيانات'),
              subtitle: const Text(
                'لحذف البيانات التجريبية والبدء من جديد. الحسابات والتفعيل تبقى',
              ),
              trailing: const Icon(Icons.chevron_left),
              onTap: () => _clearData(context),
            ),
          ),
        ],
        const SizedBox(height: 24),
        OutlinedButton.icon(
          onPressed: () => _confirmSignOut(context),
          icon: const Icon(Icons.logout),
          label: const Text('تسجيل الخروج'),
        ),
        const SizedBox(height: 8),
        const DeveloperCredit(),
      ],
    );
  }
}

Future<void> _runIntegrityCheck(BuildContext context) async {
  final db = AppScope.of(context).db;
  IntegrityReport? r;
  final ok = await runGuarded(
    context,
    () async => r = await checkIntegrity(db),
  );
  if (!ok || !context.mounted) return;
  final rep = r!;
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: Icon(
        rep.ok ? Icons.verified_outlined : Icons.report_problem_outlined,
        color: rep.ok
            ? context.appColors.success
            : Theme.of(ctx).colorScheme.error,
      ),
      title: Text(rep.ok ? 'البيانات سليمة' : 'وُجدت مشاكل'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final p in rep.problems) Text('• $p'),
          if (rep.ok)
            const Text('الملف سليم، والفواتير تطابق بنودها ودفعاتها.'),
          const SizedBox(height: 8),
          if (AppScope.of(context).syncRunner != null)
            Text('عمليات بانتظار المزامنة: ${rep.pendingSync}'),
          Text('تعارضات بانتظار المراجعة: ${rep.openConflicts}'),
          if (rep.negativeBatches > 0)
            Text(
              'تشغيلات رصيدها سالب (بيع من جهازين دون إنترنت): '
              '${rep.negativeBatches}. سجّل تسوية جرد من شاشة الصنف.',
            ),
          if (!rep.ok) ...[
            const SizedBox(height: 8),
            const Text(
              'لا تحذف شيئًا. خذ نسخة احتياطية وتواصل مع الدعم الفني.',
            ),
          ],
        ],
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('حسنًا'),
        ),
      ],
    ),
  );
}

class _SoundsTile extends StatefulWidget {
  const _SoundsTile({required this.db});
  final AppDatabase db;

  @override
  State<_SoundsTile> createState() => _SoundsTileState();
}

class _SoundsTileState extends State<_SoundsTile> {
  @override
  Widget build(BuildContext context) => SwitchListTile(
    secondary: const Icon(Icons.volume_up_outlined),
    title: const Text('الأصوات'),
    subtitle: const Text('بيب المسح، نغمة البيع، الحفظ والأخطاء'),
    value: Sounds.instance.enabled,
    onChanged: (v) async {
      await Sounds.instance.setEnabled(widget.db, v);
      if (mounted) setState(() {});
    },
  );
}

/// بأي سعر يُباع دواء موجود منه كمية قديمة وكمية بسعر جديد.
class _PricePolicyTile extends StatefulWidget {
  const _PricePolicyTile({required this.db});
  final AppDatabase db;

  @override
  State<_PricePolicyTile> createState() => _PricePolicyTileState();
}

class _PricePolicyTileState extends State<_PricePolicyTile> {
  PricePolicy? _policy;

  @override
  void initState() {
    super.initState();
    PricePolicy.load(widget.db).then((p) {
      if (mounted) setState(() => _policy = p);
    });
  }

  Future<void> _choose() async {
    final p = await showDialog<PricePolicy>(
      context: context,
      builder: (dctx) => SimpleDialog(
        title: const Text('دواء له أكثر من سعر: بأي سعر أبيع؟'),
        children: [
          for (final p in PricePolicy.values)
            ListTile(
              leading: Icon(
                p == _policy
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked,
              ),
              title: Text(p.label),
              subtitle: Text(p.description),
              onTap: () => Navigator.pop(dctx, p),
            ),
        ],
      ),
    );
    if (p == null) return;
    await p.save(widget.db);
    if (mounted) setState(() => _policy = p);
  }

  @override
  Widget build(BuildContext context) => ListTile(
    leading: const Icon(Icons.price_change_outlined),
    title: const Text('دواء له أكثر من سعر'),
    subtitle: Text(_policy?.label ?? '…'),
    trailing: const Icon(Icons.chevron_left),
    onTap: _policy == null ? null : _choose,
  );
}
