import 'package:material_ui/material_ui.dart';

import '../../app_services.dart';
import '../../cloud/cloud_link.dart';
import '../../sync/sync_runner.dart';
import '../widgets/common.dart';

/// ربط أجهزة الصيدلية ببعضها: الدخول بحساب الصيدلية، أو حالة الربط.
class CloudLinkScreen extends StatefulWidget {
  const CloudLinkScreen({super.key});

  @override
  State<CloudLinkScreen> createState() => _CloudLinkScreenState();
}

class _CloudLinkScreenState extends State<CloudLinkScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  static (String, String) _explain(LinkKind kind) => switch (kind) {
    LinkKind.first => (
      'هذا أول جهاز في الصيدلية',
      'بيانات هذا الجهاز ستُرفع وتصير بيانات الصيدلية على كل الأجهزة. '
          'لا يُحذف منها شيء. تأكد أنه الجهاز الذي عليه البيانات الصحيحة.',
    ),
    LinkKind.join => (
      'الصيدلية مربوطة من جهاز آخر',
      'ستنزل بيانات الصيدلية إلى هذا الجهاز وتحل محل الموجود عليه، ومنه '
          'حسابات الدخول.\n\n'
          'إذا على هذا الجهاز بيانات ليست على الجهاز الأول، اضغط إلغاء، وصدّر '
          'منه نسخة احتياطية، وارفعها على الجهاز الأول باختيار «تحديث بياناتي»، '
          'ثم ارجع واربط.\n\n'
          'تُحفظ نسخة احتياطية من هذا الجهاز قبل الربط.',
    ),
    LinkKind.resume => (
      'إعادة الربط',
      'يكمل هذا الجهاز المزامنة من حيث توقف، ولا يُحذف شيء.',
    ),
  };

  Future<void> _link() async {
    final s = AppScope.of(context);
    final cloud = s.cloud!;
    final nav = Navigator.of(context);
    setState(() => _busy = true);
    var linked = false;
    await runGuarded(context, () async {
      final (id, kind) = await cloud.connect(_email.text, _password.text);
      if (!mounted) return;
      final (title, message) = _explain(kind);
      final ok = await confirmDialog(
        context,
        title: title,
        message: message,
        confirm: 'ربط',
        danger: kind == LinkKind.join,
      );
      if (!ok) {
        if (!cloud.isLinked) await cloud.backend.signOut();
        return;
      }
      await cloud.finish(id, kind, backups: s.backups, dbFile: s.dbFile);
      linked = true;
    });
    if (linked) {
      if (mounted) nav.popUntil((r) => r.isFirst);
      await s.restart!();
    } else if (mounted) {
      setState(() => _busy = false);
    }
  }

  Future<void> _unlink() async {
    final s = AppScope.of(context);
    final nav = Navigator.of(context);
    if (!await confirmDialog(
      context,
      title: 'فصل هذا الجهاز',
      message:
          'تبقى البيانات على هذا الجهاز، لكنه لا يرى عمليات الأجهزة الأخرى ولا '
          'تراه حتى تربطه من جديد.',
      confirm: 'فصل',
      danger: true,
    )) {
      return;
    }
    if (!mounted) return;
    if (!await runGuarded(context, s.cloud!.unlink)) return;
    if (mounted) nav.popUntil((r) => r.isFirst);
    await s.restart!();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final cloud = s.cloud!;
    final t = Theme.of(context);
    final form = !cloud.isLinked || cloud.needsSignIn;
    return Scaffold(
      appBar: AppBar(title: const Text('ربط الأجهزة')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            !cloud.isLinked
                ? 'اربط كل أجهزة الصيدلية بنفس الحساب، فيرى كل جهاز بيع ومخزون '
                      'الأجهزة الأخرى. ابدأ بالجهاز الذي عليه البيانات.'
                : cloud.needsSignIn
                ? 'انتهى الربط على هذا الجهاز. بياناته محفوظة عليه. أدخل حساب '
                      'الصيدلية ليكمل.'
                : 'هذا الجهاز مربوط. البيع يعمل دون إنترنت، وتنتقل العمليات بين '
                      'الأجهزة خلال دقيقة تقريبًا من وجود الإنترنت.',
          ),
          const SizedBox(height: 16),
          if (form) ...[
            TextField(
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              textDirection: TextDirection.ltr,
              textAlign: TextAlign.right,
              decoration: const InputDecoration(
                labelText: 'بريد حساب الصيدلية',
                prefixIcon: Icon(Icons.email_outlined),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _password,
              obscureText: true,
              textDirection: TextDirection.ltr,
              textAlign: TextAlign.right,
              decoration: const InputDecoration(
                labelText: 'كلمة مرور حساب الصيدلية',
                prefixIcon: Icon(Icons.lock_outline),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'هذا الحساب للربط فقط. الموظفون يدخلون بأسمائهم كالعادة.',
              style: t.textTheme.bodySmall,
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _busy ? null : _link,
              icon: const Icon(Icons.link),
              label: const Text('ربط هذا الجهاز'),
            ),
            if (_busy)
              const Padding(
                padding: EdgeInsets.all(12),
                child: LinearProgressIndicator(),
              ),
          ] else if (s.syncRunner case final runner?)
            ValueListenableBuilder<SyncRunnerState>(
              valueListenable: runner.state,
              builder: (context, rs, _) => FilledButton.icon(
                onPressed: rs.running
                    ? null
                    : () => runner.syncNow(force: true),
                icon: const Icon(Icons.sync),
                label: Text(rs.running ? 'جارٍ المزامنة…' : 'مزامنة الآن'),
              ),
            ),
          if (cloud.isLinked) ...[
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _busy ? null : _unlink,
              icon: const Icon(Icons.link_off),
              label: const Text('فصل هذا الجهاز'),
            ),
          ],
        ],
      ),
    );
  }
}
