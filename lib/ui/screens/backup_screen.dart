import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import '../../app_services.dart';
import '../../core/errors.dart';
import '../../core/ids.dart';
import '../../core/permissions.dart';
import '../../data/backup/backup_merge.dart';
import '../../data/backup/backup_service.dart';
import '../widgets/brand.dart';
import '../widgets/common.dart';

/// النسخ الاحتياطي والاستعادة.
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

  void _reload() => setState(() => _files = _backups.list());

  Future<void> _run(Future<void> Function() op) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await runGuarded(context, op);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _createNow() => _run(() async {
    final s = AppScope.of(context);
    final info = await _backups.create(s.db);
    if (!mounted) return;
    _reload();
    showSuccess(
      context,
      'تم إنشاء النسخة والتحقق منها (${info.businessRecords} سجل)',
    );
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
    if (r.status != ShareResultStatus.dismissed) await _backups.markShared(db);
  }

  Future<void> _pickAndRestore() async {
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
    await _run(() async {
      info = await _backups.inspect(f);
    });
    if (info == null || !mounted) return;
    final mode = await showDialog<RestoreMode>(
      context: context,
      builder: (_) => RestoreDialog(
        info: info!,
        initial: _isUndo(f) ? RestoreMode.replace : RestoreMode.update,
      ),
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
    await _run(() async {
      result = await _backups.merge(backup: f, liveDb: s.db, ctx: ctx);
    });
    if (result == null || !mounted) return;
    final r = result!;
    int n(String t) => r.added[t] ?? 0;
    await showDialog<void>(
      context: context,
      builder: (dctx) => AlertDialog(
        title: Text(r.nothingNew ? 'لا جديد في النسخة' : 'تم تحديث البيانات'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (r.nothingNew)
                const Text('كل ما في النسخة موجود عندك.')
              else ...[
                InfoRow('أصناف جديدة', '${n('medicines')}'),
                InfoRow('فواتير بيع جديدة', '${n('sales_invoices')}'),
                InfoRow('فواتير شراء جديدة', '${n('purchase_invoices')}'),
                InfoRow('بطاقات تحدّثت', '${r.updated}'),
              ],
              if (r.keptQty > 0)
                Text(
                  '\n${r.keptQty} صنف مسجل على الجهازين كل واحد لحاله، '
                  'فبقيت كميته كما هي عندك.',
                ),
              if (r.keptCash)
                const Text('\nرصيد الصندوق بقي كما هو على هذا الجهاز.'),
              if (r.negativeBatches > 0)
                Text(
                  '\n${r.negativeBatches} تشغيلة رصيدها بالسالب، '
                  'صحّحها بتسوية جرد من صفحة الصنف.',
                  style: TextStyle(color: Theme.of(dctx).colorScheme.error),
                ),
            ],
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(dctx),
            child: const Text('تم'),
          ),
        ],
      ),
    );
    // إعادة فتح التطبيق ليقرأ الحسابات والإعدادات الجديدة.
    await s.restart?.call();
  }

  Future<void> _replace(File f) async {
    final s = AppScope.of(context);
    if (s.syncRunner != null) {
      await showErrorDialog(
        context,
        const BusinessException(
          'هذا الجهاز مربوط بأجهزة أخرى، والاستبدال يفصل بياناته عنها. اختر '
          '«تحديث بياناتي»، أو افصل الجهاز أولًا من الإعدادات ← ربط الأجهزة',
        ),
      );
      return;
    }
    var done = false;
    await _run(() async {
      await _backups.restore(backup: f, liveDb: s.db, liveFile: s.dbFile!);
      done = true;
    });
    if (done) {
      // إعادة فتح التطبيق على القاعدة المستعادة.
      await s.restart!();
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final t = Theme.of(context);
    if (s.backups == null || !can(ctx, Permission.backupData)) {
      return Scaffold(
        appBar: AppBar(title: const Text('النسخ الاحتياطي')),
        body: const EmptyState(
          icon: Icons.lock_outline,
          text: 'ليس لديك صلاحية النسخ الاحتياطي',
        ),
      );
    }
    // النسخة التجريبية: تصدير فقط.
    final canRestore = !s.isDemo && can(ctx, Permission.restoreData);
    return Scaffold(
      appBar: AppBar(title: const Text('النسخ الاحتياطي')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Card(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'تُنشأ نسخة تلقائيًا مرة يوميًا على هذا الجهاز (آخر 7 نسخ). '
                'لحماية بياناتك من ضياع الجوال، صدّر نسخة بانتظام واحفظها خارجه '
                '(Drive، إيميل، أو جهاز آخر).',
              ),
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _busy ? null : _createNow,
            icon: const Icon(Icons.backup_outlined),
            label: const Text('إنشاء نسخة الآن'),
          ),
          if (canRestore) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _busy ? null : _pickAndRestore,
              icon: const Icon(Icons.restore),
              label: const Text('رفع ملف نسخة (تحديث أو استبدال)'),
            ),
          ],
          if (_busy)
            const Padding(
              padding: EdgeInsets.all(12),
              child: LinearProgressIndicator(),
            ),
          const SizedBox(height: 16),
          Text('النسخ على هذا الجهاز', style: t.textTheme.titleMedium),
          const SizedBox(height: 8),
          FutureBuilder<List<File>>(
            future: _files,
            builder: (context, snap) {
              final files = snap.data;
              if (files == null) {
                return const Center(child: CircularProgressIndicator());
              }
              if (files.isEmpty) {
                return const Card(
                  child: ListTile(title: Text('لا توجد نسخ بعد')),
                );
              }
              return Card(
                child: Column(
                  children: [
                    for (final f in files)
                      ListTile(
                        leading: Icon(
                          p.basename(f.path).contains('-auto-')
                              ? Icons.schedule
                              : Icons.save_outlined,
                        ),
                        title: Text(_title(f)),
                        subtitle: Text(
                          '${(f.lengthSync() / 1024).toStringAsFixed(0)} KB',
                          textDirection: TextDirection.ltr,
                          textAlign: TextAlign.right,
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: 'تصدير / مشاركة',
                              icon: const Icon(Icons.share_outlined),
                              onPressed: () => _share(f),
                            ),
                            if (canRestore)
                              IconButton(
                                tooltip: _isUndo(f)
                                    ? 'الرجوع لهذه النسخة'
                                    : 'تحديث أو استبدال',
                                icon: Icon(
                                  _isUndo(f) ? Icons.undo : Icons.restore,
                                ),
                                onPressed: _busy ? null : () => _use(f),
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  static bool _isUndo(File f) => p.basename(f.path).contains('-before-');

  static String _title(File f) {
    final n = p.basenameWithoutExtension(f.path);
    final kind = n.contains('-auto-')
        ? 'تلقائية'
        : n.contains('-before-clear-')
        ? 'قبل مسح البيانات'
        : n.contains('-before-link-')
        ? 'قبل ربط الأجهزة'
        : n.contains('-before-merge-')
        ? 'قبل تحديث'
        : n.contains('-before-restore-')
        ? 'قبل استعادة'
        : 'يدوية';
    final m = RegExp(r'(\d{8})-(\d{6})$').firstMatch(n);
    if (m == null) return kind;
    final d = m.group(1)!;
    final h = m.group(2)!;
    return '$kind · ${d.substring(0, 4)}-${d.substring(4, 6)}-${d.substring(6)} '
        '${h.substring(0, 2)}:${h.substring(2, 4)}';
  }
}

enum RestoreMode {
  update(
    'تحديث بياناتي',
    'يضيف غير الموجود ويحدّث الأقدم. لا يحذف شيئًا ولا يكرر الكميات.',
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

/// محتوى النسخة، والاختيار بين التحديث والاستبدال.
class RestoreDialog extends StatefulWidget {
  const RestoreDialog({super.key, required this.info, required this.initial});
  final BackupInfo info;
  final RestoreMode initial;

  @override
  State<RestoreDialog> createState() => _RestoreDialogState();
}

class _RestoreDialogState extends State<RestoreDialog> {
  late RestoreMode _mode = widget.initial;

  @override
  Widget build(BuildContext context) {
    final i = widget.info;
    final error = Theme.of(context).colorScheme.error;
    final replace = _mode == RestoreMode.replace;
    return AlertDialog(
      title: const Text('ماذا نفعل بهذه النسخة؟'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InfoRow('تاريخ النسخة', formatDateTime(i.createdAt)),
            InfoRow('الأصناف', '${i.counts['medicines']}'),
            InfoRow('فواتير البيع', '${i.counts['sales_invoices']}'),
            InfoRow('فواتير الشراء', '${i.counts['purchase_invoices']}'),
            const SizedBox(height: 8),
            for (final m in RestoreMode.values)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  m == _mode
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                ),
                title: Text(m.label),
                subtitle: Text(m.description),
                onTap: () => setState(() => _mode = m),
              ),
            const SizedBox(height: 8),
            Text(
              'تُحفظ نسخة من بياناتك الحالية أولًا، وتقدر ترجع لها.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('إلغاء'),
        ),
        FilledButton(
          style: replace
              ? FilledButton.styleFrom(backgroundColor: error)
              : null,
          onPressed: () => Navigator.pop(context, _mode),
          child: Text(replace ? 'استبدال' : 'تحديث'),
        ),
      ],
    );
  }
}
