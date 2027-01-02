import 'package:material_ui/material_ui.dart';

import '../../app_services.dart';
import '../../cloud/cloud_link.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'sync_queue_screen.dart';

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
  bool _hide = true;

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
          'إذا على هذا الجهاز بيانات ليست على الجهاز الأول، اضغط إلغاء، وأرسل '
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
    final form = !cloud.isLinked || cloud.needsSignIn;
    return Scaffold(
      appBar: const BoxBar(title: 'ربط الأجهزة'),
      body: ListView(
        padding: pagePadding(context, top: 14),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 14),
            child: Text(
              !cloud.isLinked
                  ? 'اربط كل أجهزة الصيدلية بنفس الحساب، فيرى كل جهاز بيع وكميات '
                        'الأجهزة الأخرى. ابدأ بالجهاز الذي عليه البيانات.'
                  : cloud.needsSignIn
                  ? 'انتهى الربط على هذا الجهاز، وبياناته محفوظة عليه. اكتب حساب '
                        'الصيدلية ليكمل.'
                  : 'هذا الجهاز مربوط. البيع يعمل دون إنترنت، وتنتقل العمليات بين '
                        'الأجهزة خلال دقيقة تقريبًا من وجود الإنترنت.',
            ),
          ),
          if (form)
            Shelf(
              margin: EdgeInsets.zero,
              divided: false,
              padding: const EdgeInsets.all(16),
              children: [
                TextField(
                  controller: _email,
                  keyboardType: TextInputType.emailAddress,
                  textDirection: TextDirection.ltr,
                  textAlign: TextAlign.right,
                  decoration: const InputDecoration(
                    labelText: 'بريد حساب الصيدلية',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _password,
                  obscureText: _hide,
                  textDirection: TextDirection.ltr,
                  textAlign: TextAlign.right,
                  decoration: InputDecoration(
                    labelText: 'كلمة مرور حساب الصيدلية',
                    suffixIcon: IconButton(
                      tooltip: _hide ? 'إظهار' : 'إخفاء',
                      icon: Icon(
                        _hide
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                      ),
                      onPressed: () => setState(() => _hide = !_hide),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  'هذا الحساب للربط فقط. الموظفون يدخلون بأسمائهم كالعادة.',
                  style: context.texts.bodySmall,
                ),
                const SizedBox(height: 16),
                SaveButton(
                  label: 'ربط هذا الجهاز',
                  busy: _busy,
                  onPressed: _link,
                ),
              ],
            )
          else if (s.syncRunner != null)
            const SyncStatusShelf(),
          if (cloud.isLinked) ...[
            const SizedBox(height: 12),
            DangerButton('فصل هذا الجهاز', onPressed: _busy ? null : _unlink),
          ],
        ],
      ),
    );
  }
}
