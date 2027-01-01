import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import '../../app_services.dart';
import '../../core/dates.dart';
import '../../core/errors.dart';
import '../../core/ids.dart';
import '../../core/permissions.dart';
import '../../core/plural.dart';
import '../../data/backup/backup_merge.dart';
import '../../data/backup/backup_service.dart';
import '../theme.dart';
import '../widgets/brand.dart';
import '../widgets/common.dart';
import '../widgets/live.dart';
import '../widgets/sync_alerts.dart';

/// النسخ الاحتياطي: إرسال نسخة خارج الجوال، والرجوع لنسخة.
class BackupScreen extends StatefulWidget {
  const BackupScreen({super.key});

  @override
  State<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends State<BackupScreen> {
  late Future<List<File>> _files;
  bool _busy = false;

  BackupService get _backups => AppScope.of(context).backups!;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _files = _backups.list();
  }

  Future<void> _run(Future<void> Function() op) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await runGuarded(context, op);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// نسخة جديدة وإرسالها بخطوة واحدة. تبقى في القائمة ولو لم تُرسل.
  Future<void> _sendNow() => _run(() async {
    final info = await _backups.create(AppScope.of(context).db);
    if (!mounted) return;
    setState(() => _files = _backups.list());
    await _share(info.file);
  });

  Future<void> _share(File f) async {
    final db = AppScope.of(context).db;
    final r = await SharePlus.instance.share(
      ShareParams(
        files: [XFile(f.path)],
        subject: 'نسخة احتياطية – $brandName',
        text: 'احفظ هذا الملف في مكان آمن خارج الجوال.',
      ),
    );
    if (r.status == ShareResultStatus.dismissed) return;
    await _backups.markShared(db);
  }

  Future<void> _pickAndUse() async {
    final picked = await FilePicker.pickFile();
    if (picked == null || !mounted) return;
    // نسخ الملف المختار إلى مساحة التطبيق أولًا (قد يكون من Drive أو واتساب).
    final tmp = File(
      p.join(Directory.systemTemp.path, 'import-${newId()}$backupExtension'),
    );
    await tmp.writeAsBytes(await picked.readAsBytes(), flush: true);
    if (!mounted) return;
    await _use(tmp);
  }

  /// يسأل: تحديث (دمج بلا حذف) أم استبدال كامل؟ ثم ينفذ.
  Future<void> _use(File f) async {
    BackupInfo? info;
    await _run(() async => info = await _backups.inspect(f));
    if (info == null || !mounted) return;
    final mode = await askRestoreMode(
      context,
      info!,
      initial: _Copy(f).undo ? RestoreMode.replace : RestoreMode.update,
    );
    if (!mounted) return;
    switch (mode) {
      case RestoreMode.update:
        await _merge(f);
      case RestoreMode.replace:
        await _replace(f);
      case null:
    }
  }

  Future<void> _merge(File f) async {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    MergeResult? result;
    await _run(
      () async =>
          result = await _backups.merge(backup: f, liveDb: s.db, ctx: ctx),
    );
    if (result == null || !mounted) return;
    await _showResult(result!);
    // إعادة فتح التطبيق ليقرأ الحسابات والإعدادات الجديدة.
    await s.restart?.call();
  }

  Future<void> _showResult(MergeResult r) {
    int n(String t) => r.added[t] ?? 0;
    return showSheet<void>(
      context,
      title: r.nothingNew ? 'لا جديد في النسخة' : 'حُدّثت بياناتك',
      subtitle: r.nothingNew ? 'كل ما فيها موجود عندك.' : null,
      builder: (sheet) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!r.nothingNew) ...[
            InfoRow('أدوية جديدة', '${n('medicines')}'),
            InfoRow('فواتير بيع جديدة', '${n('sales_invoices')}'),
            InfoRow('فواتير شراء جديدة', '${n('purchase_invoices')}'),
            InfoRow('بيانات تحدّثت', '${r.updated}'),
          ],
          if (r.keptQty > 0)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                '${medicinesText(r.keptQty)} مسجل على الجهازين كل واحد لحاله، '
                'فبقيت كميته كما هي عندك.',
              ),
            ),
          if (r.keptCash)
            const Padding(
              padding: EdgeInsets.only(top: 12),
              child: Text('رصيد الصندوق بقي كما هو على هذا الجهاز.'),
            ),
          if (r.negativeBatches > 0)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                'كميات صارت بالسالب: ${r.negativeBatches}. صحّحها من الأدوية، '
                'المزيد، «فحص الأرباح والكميات».',
                style: TextStyle(color: sheet.colors.error),
              ),
            ),
          const SizedBox(height: 18),
          FilledButton(
            onPressed: () => Navigator.pop(sheet),
            child: const Text('حسنًا'),
          ),
        ],
      ),
    );
  }

  Future<void> _replace(File f) async {
    final s = AppScope.of(context);
    if (s.syncRunner != null) {
      await showErrorDialog(
        context,
        const BusinessException(
          'هذا الجهاز مربوط بأجهزة أخرى، والاستبدال يفصل بياناته عنها. اختر '
          '«تحديث بياناتي»، أو افصل الجهاز أولًا من الإعدادات، ثم «ربط الأجهزة»',
        ),
      );
      return;
    }
    var done = false;
    await _run(() async {
      await _backups.restore(backup: f, liveDb: s.db, liveFile: s.dbFile!);
      done = true;
    });
    // إعادة فتح التطبيق على القاعدة المستعادة.
    if (done) await s.restart!();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    if (s.backups == null || !can(ctx, Permission.backupData)) {
      return const Scaffold(
        appBar: BoxBar(title: 'النسخ الاحتياطي'),
        body: EmptyState(
          icon: Icons.lock_outline,
          text: 'النسخ الاحتياطي ليس من صلاحياتك',
          hint: 'اطلبه من مالك الصيدلية.',
        ),
      );
    }
    // النسخة التجريبية: تصدير فقط.
    final canUse = !s.isDemo && can(ctx, Permission.restoreData);
    return Scaffold(
      appBar: const BoxBar(title: 'النسخ الاحتياطي'),
      body: FutureBuilder<List<File>>(
        future: _files,
        builder: (context, snap) {
          final copies = [
            for (final f in snap.data ?? const <File>[]) _Copy(f),
          ];
          return ShelfListView(
            top: [
              _SendShelf(busy: _busy, onSend: _sendNow),
              if (canUse) ...[
                const SizedBox(height: 12),
                OutlinedButton(
                  onPressed: _busy ? null : _pickAndUse,
                  child: const Text('رفع ملف نسخة'),
                ),
              ],
              const SizedBox(height: 18),
              const Padding(
                padding: EdgeInsets.fromLTRB(4, 0, 4, 6),
                child: ShelfTitle('نسخ على هذا الجوال'),
              ),
            ],
            count: copies.length,
            row: (i) {
              final c = copies[i];
              return ListTile(
                title: Text(c.when),
                subtitle: Text(c.kind),
                trailing: IconButton(
                  tooltip: 'إرسال',
                  icon: const Icon(Icons.ios_share),
                  onPressed: () => _share(c.file),
                ),
                onTap: !canUse || _busy ? null : () => _use(c.file),
              );
            },
            end: [
              if (snap.hasData && copies.isEmpty)
                const Shelf(
                  margin: EdgeInsets.zero,
                  children: [ListTile(title: Text('لا توجد نسخ بعد'))],
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 10, 4, 0),
                child: Text(
                  canUse
                      ? 'البرنامج يحفظ نسخة كل يوم وحده، ويُبقي آخر 7. اضغط على '
                            'نسخة لترجع لها أو لتأخذ منها ما ينقصك.'
                      : 'البرنامج يحفظ نسخة كل يوم وحده، ويُبقي آخر 7.',
                  style: context.texts.bodySmall,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// متى خرجت آخر نسخة من الجوال، وزر إرسال نسخة الآن.
class _SendShelf extends StatelessWidget {
  const _SendShelf({required this.busy, required this.onSend});
  final bool busy;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return Live<({int? shared, int? since})>(
      watch: () => s.backups!.watchOutsideCopy(s.db),
      builder: (context, v) {
        final shared = v?.shared;
        final late =
            shared == null ||
            daysInclusive(localDateOf(shared), todayLocal()) > outsideCopyDays;
        final linked = s.syncRunner != null;
        return Shelf(
          margin: EdgeInsets.zero,
          divided: false,
          padding: const EdgeInsets.all(16),
          children: [
            Text('آخر نسخة خارج الجوال', style: context.texts.bodySmall),
            Text(
              shared == null
                  ? 'لم تُرسل بعد'
                  : nearDayText(localDateOf(shared)),
              style: context.texts.headlineMedium?.copyWith(
                color: late && !linked ? context.appColors.warning : null,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              linked
                  ? 'بياناتك مرفوعة أيضًا مع الأجهزة المربوطة.'
                  : 'إن ضاع الجوال لا يرجع إلا ما أرسلته خارجه. أرسل نسخة كل '
                        'أسبوع إلى Drive أو بريدك أو جهاز آخر.',
            ),
            const SizedBox(height: 14),
            SaveButton(label: 'إرسال نسخة الآن', busy: busy, onPressed: onSend),
          ],
        );
      },
    );
  }
}

/// نسخة محفوظة: متى ولماذا، من اسم ملفها.
class _Copy {
  _Copy(this.file) : _name = p.basenameWithoutExtension(file.path);
  final File file;
  final String _name;

  /// حُفظت قبل خطوة كبيرة، للرجوع عنها.
  bool get undo => _name.contains('-before-');

  String get kind => switch (RegExp(
    r'-(auto|before-clear|before-link|before-merge|before-restore)-',
  ).firstMatch(_name)?.group(1)) {
    'auto' => 'حفظها البرنامج',
    'before-clear' => 'قبل مسح البيانات',
    'before-link' => 'قبل ربط الأجهزة',
    'before-merge' => 'قبل تحديث البيانات',
    'before-restore' => 'قبل استبدال البيانات',
    _ => 'حفظتها أنت',
  };

  String get when {
    final m = RegExp(r'(\d{4})(\d\d)(\d\d)-(\d\d)(\d\d)\d\d$')
        .firstMatch(_name);
    if (m == null) return _name;
    return '${nearDayText('${m[1]}-${m[2]}-${m[3]}')}، ${m[4]}:${m[5]}';
  }
}

enum RestoreMode {
  update(
    'تحديث بياناتي',
    'يضيف ما ينقصك ويحدّث الأقدم. لا يحذف شيئًا ولا يكرر الكميات.',
  ),
  replace(
    'استبدال بياناتي بالكامل',
    'تُمسح بيانات هذا الجهاز وتحل محلها بيانات النسخة كما هي، ومنها حسابات '
        'الدخول وكلمات المرور.',
  );

  const RestoreMode(this.label, this.description);
  final String label;
  final String description;
}

/// محتوى النسخة، والاختيار بين التحديث والاستبدال. null عند الرجوع.
Future<RestoreMode?> askRestoreMode(
  BuildContext context,
  BackupInfo info, {
  required RestoreMode initial,
}) => showSheet<RestoreMode>(
  context,
  title: 'نسخة ${dateTimeText(info.createdAt)}',
  subtitle: joinText([
    medicinesText(info.counts['medicines'] ?? 0),
    'فواتير البيع ${info.counts['sales_invoices'] ?? 0}',
    'فواتير الشراء ${info.counts['purchase_invoices'] ?? 0}',
  ]),
  builder: (_) => _RestoreChoice(initial),
);

class _RestoreChoice extends StatefulWidget {
  const _RestoreChoice(this.initial);
  final RestoreMode initial;

  @override
  State<_RestoreChoice> createState() => _RestoreChoiceState();
}

class _RestoreChoiceState extends State<_RestoreChoice> {
  late RestoreMode _mode = widget.initial;

  @override
  Widget build(BuildContext context) {
    final replace = _mode == RestoreMode.replace;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final m in RestoreMode.values)
          SheetOption(
            title: m.label,
            subtitle: m.description,
            selected: m == _mode,
            onTap: () => setState(() => _mode = m),
          ),
        const SizedBox(height: 4),
        Text(
          'تُحفظ نسخة من بياناتك الحالية أولًا، وتقدر ترجع لها.',
          style: context.texts.bodySmall,
        ),
        const SizedBox(height: 16),
        FilledButton(
          style: replace ? dangerStyle(context) : null,
          onPressed: () => Navigator.pop(context, _mode),
          child: Text(replace ? 'استبدال' : 'تحديث'),
        ),
        const SizedBox(height: 4),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('إلغاء'),
        ),
      ],
    );
  }
}
