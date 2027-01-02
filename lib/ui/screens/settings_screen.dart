import 'package:material_ui/material_ui.dart';

import '../../app_services.dart';
import '../../auth/auth_service.dart';
import '../../core/permissions.dart';
import '../../core/sfx.dart';
import '../../data/db/database.dart';
import '../../data/demo/demo_data.dart';
import '../../data/integrity.dart';
import '../../data/repo/price_tiers.dart';
import '../theme.dart';
import '../widgets/brand.dart';
import '../widgets/common.dart';
import '../widgets/demo_stop.dart';
import '../widgets/live.dart';
import 'activation_screen.dart';
import 'backup_screen.dart';
import 'cloud_link_screen.dart';
import 'printer_settings_screen.dart';
import 'sync_queue_screen.dart';
import 'users_screen.dart';

/// إعدادات الصيدلية وهذا الجهاز.
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key, required this.user});

  final AppUser user;

  Future<void> _signOut(BuildContext context) async {
    final s = AppScope.of(context);
    final pending = (await s.watchSyncCounts().first).pending;
    if (!context.mounted) return;
    final ok = await confirmDialog(
      context,
      title: 'تسجيل الخروج',
      message: s.isLocal
          ? 'بياناتك محفوظة على هذا الجهاز، وتدخل مرة أخرى بكلمة المرور.'
          : pending > 0
          ? 'عمليات لم تُرفع بعد: $pending. تبقى محفوظة على هذا الجهاز وتُرفع '
                'عند الدخول من جديد. الدخول مرة أخرى يحتاج إنترنت.'
          : 'الدخول مرة أخرى يحتاج إنترنت.',
      confirm: 'خروج',
    );
    if (ok) await s.auth.signOut();
  }

  Future<void> _loadDemo(BuildContext context) async {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final ok = await confirmDialog(
      context,
      title: 'تحميل بيانات تجريبية',
      message:
          'مشتريات ومبيعات ودفعات للتجربة، تُسجَّل كأنها حقيقية. لحذفها لاحقًا '
          'استعمل «مسح كل البيانات» من هذه الصفحة.',
      confirm: 'تحميل',
    );
    if (!ok || !context.mounted) return;
    final done = await runGuarded(context, () => loadDemoData(s.db, ctx));
    if (done && context.mounted) {
      showSuccess(context, 'حُمّلت البيانات التجريبية');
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
      showNote(context, 'لم تُكتب الكلمة صحيحة، ولم يُمسح شيء');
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
    final ctx = SessionScope.of(context);
    final owner = user.role == 'owner';
    final alone = s.isLocal && s.syncRunner == null;
    Widget link(IconData icon, String title, Widget page, {String? subtitle}) =>
        ListTile(
          leading: Icon(icon),
          title: Text(title),
          subtitle: subtitle == null ? null : Text(subtitle),
          trailing: const Icon(Icons.chevron_right),
          onTap: () =>
              Navigator.of(context)
                  .push(MaterialPageRoute<void>(builder: (_) => page)),
        );
    return Scaffold(
      appBar: const BoxBar(title: 'الإعدادات'),
      body: ListView(
        padding: pagePadding(context, top: 14),
        children: [
          Shelf(
            margin: EdgeInsets.zero,
            children: [
              ListTile(
                leading: const Icon(Icons.person_outline),
                title: Text(
                  user.displayName.isEmpty ? user.email : user.displayName,
                ),
                subtitle: user.displayName.isEmpty
                    ? null
                    : Text(bidi(user.email)),
                trailing: Tag(user.roleLabel, tint: Tint.info),
              ),
            ],
          ),
          Shelf(
            title: 'الصيدلية',
            children: [
              if (s.isLocal && owner)
                link(
                  Icons.manage_accounts_outlined,
                  'المستخدمون والصلاحيات',
                  const UsersScreen(),
                  subtitle: 'من يدخل البرنامج، وما يُسمح له به',
                ),
              if (can(ctx, Permission.printerSettings))
                link(
                  Icons.print_outlined,
                  'الطباعة وبيانات الفاتورة',
                  const PrinterSettingsScreen(),
                  subtitle: 'اسم الصيدلية وهاتفها، والطابعة',
                ),
              if (can(ctx, Permission.manageInventory))
                const _PricePolicyTile(),
              if (s.license case final l? when !s.isDemo)
                ListenableBuilder(
                  listenable: l,
                  builder: (context, _) => link(
                    Icons.key_outlined,
                    'تفعيل التطبيق',
                    ActivationScreen(service: l),
                    subtitle: licenseStatusText(l),
                  ),
                ),
            ],
          ),
          Shelf(
            title: 'البيانات والأجهزة',
            children: [
              if (s.isDemo)
                ListTile(
                  leading: const Icon(Icons.backup_outlined),
                  title: const Text('النسخ الاحتياطي'),
                  subtitle: const Text('موقوف في النسخة التجريبية'),
                  trailing: const Icon(Icons.lock_outline),
                  onTap: () => stoppedInDemo(context, 'النسخ الاحتياطي'),
                )
              else if (s.backups != null && can(ctx, Permission.backupData))
                link(
                  Icons.backup_outlined,
                  'النسخ الاحتياطي',
                  const BackupScreen(),
                  subtitle: 'إرسال نسخة خارج الجوال، أو الرجوع لنسخة',
                ),
              if (s.cloud case final cloud? when owner)
                link(
                  Icons.devices_outlined,
                  'ربط الأجهزة',
                  const CloudLinkScreen(),
                  subtitle: !cloud.isLinked
                      ? 'ليرى كل جهاز بيع وكميات الأجهزة الأخرى'
                      : cloud.needsSignIn
                      ? 'انتهى الربط. افتحها لتعيده'
                      : 'هذا الجهاز مربوط',
                ),
              if (s.syncRunner != null)
                link(Icons.sync, 'حالة المزامنة', const SyncQueueScreen()),
              ListTile(
                leading: const Icon(Icons.health_and_safety_outlined),
                title: const Text('فحص سلامة البيانات'),
                subtitle: const Text('يقرأ فقط، ولا يغيّر شيئًا'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _runIntegrityCheck(context),
              ),
            ],
          ),
          const Shelf(
            title: 'الشكل والصوت',
            children: [_ThemeTile(), _SoundsTile()],
          ),
          if (alone && owner)
            Live<bool>(
              watch: () => watchHasBusinessData(s.db),
              builder: (context, hasData) => hasData != false
                  ? const SizedBox.shrink()
                  : Shelf(
                      children: [
                        ListTile(
                          leading: const Icon(Icons.science_outlined),
                          title: const Text('تحميل بيانات تجريبية'),
                          subtitle: const Text(
                            '20 دواء وفواتير وزبائن، لتجرب البرنامج',
                          ),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => _loadDemo(context),
                        ),
                      ],
                    ),
            ),
          const SizedBox(height: 18),
          OutlinedButton(
            onPressed: () => _signOut(context),
            child: const Text('تسجيل الخروج'),
          ),
          // المربوط لا يُمسح: بياناته ترجع من السحابة. يُفصل أولًا.
          if (alone && owner && s.backups != null && s.dbFile != null)
            DangerButton(
              'مسح كل البيانات',
              onPressed: () => _clearData(context),
            ),
          const SizedBox(height: 8),
          const DeveloperCredit(),
          FutureBuilder<String>(
            future: s.db.deviceId(),
            builder: (context, snap) => SelectableText(
              'معرّف هذا الجهاز: ${snap.data ?? '…'}',
              textAlign: TextAlign.center,
              style: context.texts.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}

Future<void> _runIntegrityCheck(BuildContext context) async {
  final s = AppScope.of(context);
  IntegrityReport? r;
  final ok = await runGuarded(
    context,
    () async => r = await checkIntegrity(s.db),
  );
  if (!ok || !context.mounted) return;
  final rep = r!;
  await showSheet<void>(
    context,
    title: rep.ok ? 'البيانات سليمة' : 'وُجدت مشاكل في البيانات',
    subtitle: rep.ok
        ? 'الملف سليم، والفواتير تطابق بنودها ودفعاتها.'
        : 'لا تحذف شيئًا. أرسل نسخة احتياطية وتواصل مع المطوّر.',
    builder: (sheet) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final p in rep.problems)
          Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(p)),
        if (s.syncRunner != null) ...[
          InfoRow('بانتظار الرفع', '${rep.pendingSync}'),
          InfoRow('تعديلات على جهازين تحتاج مراجعة', '${rep.openConflicts}'),
        ],
        if (rep.negativeBatches > 0)
          InfoRow(
            'كميات سالبة',
            '${rep.negativeBatches}',
            hint: 'تُصحح من الأدوية، المزيد، فحص الأرباح والكميات',
          ),
        const SizedBox(height: 14),
        FilledButton(
          onPressed: () => Navigator.pop(sheet),
          child: const Text('حسنًا'),
        ),
      ],
    ),
  );
}

class _ThemeTile extends StatelessWidget {
  const _ThemeTile();

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<ThemeMode>(
    valueListenable: ThemeController.instance,
    builder: (context, mode, _) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('شكل البرنامج', style: context.texts.bodyLarge),
          const SizedBox(height: 6),
          ChoiceRow<ThemeMode>(
            options: const {
              ThemeMode.system: 'مثل الجوال',
              ThemeMode.light: 'فاتح',
              ThemeMode.dark: 'ليلي',
            },
            selected: mode,
            onChanged: ThemeController.instance.set,
          ),
        ],
      ),
    ),
  );
}

class _SoundsTile extends StatefulWidget {
  const _SoundsTile();

  @override
  State<_SoundsTile> createState() => _SoundsTileState();
}

class _SoundsTileState extends State<_SoundsTile> {
  @override
  Widget build(BuildContext context) => SwitchListTile(
    title: const Text('الأصوات'),
    subtitle: const Text('عند المسح والبيع والحفظ والخطأ'),
    value: Sounds.instance.enabled,
    onChanged: (v) async {
      await Sounds.instance.setEnabled(AppScope.of(context).db, v);
      if (mounted) setState(() {});
    },
  );
}

/// بأي سعر يُباع دواء موجود منه كمية قديمة وكمية بسعر جديد.
class _PricePolicyTile extends StatefulWidget {
  const _PricePolicyTile();

  @override
  State<_PricePolicyTile> createState() => _PricePolicyTileState();
}

class _PricePolicyTileState extends State<_PricePolicyTile> {
  PricePolicy? _policy;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_policy != null) return;
    PricePolicy.load(AppScope.of(context).db).then((p) {
      if (mounted) setState(() => _policy = p);
    });
  }

  Future<void> _choose() async {
    final db = AppScope.of(context).db;
    final p = await showSheet<PricePolicy>(
      context,
      title: 'دواء له أكثر من سعر',
      subtitle: 'بأي سعر تبيع إذا بقيت كمية قديمة ووصلت كمية بسعر جديد؟',
      builder: (sheet) => Column(
        children: [
          for (final p in PricePolicy.values)
            SheetOption(
              title: p.label,
              subtitle: p.description,
              selected: p == _policy,
              onTap: () => Navigator.pop(sheet, p),
            ),
        ],
      ),
    );
    if (p == null) return;
    await p.save(db);
    if (mounted) setState(() => _policy = p);
  }

  @override
  Widget build(BuildContext context) => ListTile(
    leading: const Icon(Icons.price_change_outlined),
    title: const Text('دواء له أكثر من سعر'),
    subtitle: Text(_policy?.label ?? '…'),
    trailing: const Icon(Icons.chevron_right),
    onTap: _policy == null ? null : _choose,
  );
}
