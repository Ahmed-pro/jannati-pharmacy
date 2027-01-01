import 'package:material_ui/material_ui.dart';

import '../../app_services.dart';
import '../widgets/common.dart';
import 'cloud_link_screen.dart';
import 'login_screen.dart';
import '../../core/session.dart';
import '../../data/demo/demo_data.dart';
import '../widgets/entry_page.dart';

/// في النسخة المحلية: إنشاء حساب المالك عند أول تشغيل، ثم شاشة الدخول.
class LocalSignedOutGate extends StatefulWidget {
  const LocalSignedOutGate({super.key});

  @override
  State<LocalSignedOutGate> createState() => _LocalSignedOutGateState();
}

class _LocalSignedOutGateState extends State<LocalSignedOutGate> {
  late Future<bool> _has = AppScope.of(context).localGateway!.hasAccounts();

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<bool>(
      future: _has,
      builder: (context, snap) {
        if (!snap.hasData) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }
        if (snap.data!) return const LoginScreen();
        return _OwnerSetupScreen(
          onDone: () {
            if (!mounted) return;
            setState(() {
              _has = Future.value(true);
            });
          },
        );
      },
    );
  }
}

class _OwnerSetupScreen extends StatefulWidget {
  const _OwnerSetupScreen({required this.onDone});
  final VoidCallback onDone;

  @override
  State<_OwnerSetupScreen> createState() => _OwnerSetupScreenState();
}

class _OwnerSetupScreenState extends State<_OwnerSetupScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _pass = TextEditingController();
  final _pass2 = TextEditingController();
  bool _busy = false;

  /// بيانات تجريبية للتعرّف على التطبيق، لمن يختارها فقط.
  bool _demo = false;

  Future<void> _create() async {
    if (!_form.currentState!.validate()) return;
    final s = AppScope.of(context);
    setState(() => _busy = true);
    final ok = await runGuarded(context, () async {
      await s.localGateway!.createOwner(
        name: _name.text,
        email: _email.text,
        password: _pass.text,
      );
      final u = await s.auth.signIn(
        _email.text.trim().toLowerCase(),
        _pass.text,
      );
      if (_demo) {
        await loadDemoData(
          s.db,
          SessionContext(
            userId: u.id,
            deviceId: await s.db.deviceId(),
            role: u.role,
          ),
        );
      }
    });
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) widget.onDone();
  }

  @override
  void dispose() {
    for (final c in [_name, _email, _pass, _pass2]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => EntryPage(
    logo: 104,
    title: 'إعداد أول مرة',
    message: 'أنشئ حساب المالك. بياناتك تُحفظ على هذا الجهاز.',
    children: [
      Form(
        key: _form,
        child: Shelf(
          margin: EdgeInsets.zero,
          divided: false,
          padding: const EdgeInsets.all(16),
          children: [
            TextFormField(
              controller: _name,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(labelText: 'اسمك'),
              validator: (v) => (v ?? '').trim().isEmpty ? 'اكتب اسمك' : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              textInputAction: TextInputAction.next,
              textDirection: TextDirection.ltr,
              textAlign: TextAlign.right,
              decoration: const InputDecoration(
                labelText: 'اسم الدخول أو البريد',
                helperText: 'تدخل به كل مرة، مثل ahmad',
              ),
              validator: (v) =>
                  (v ?? '').trim().length < 3 ? '3 أحرف على الأقل' : null,
            ),
            const SizedBox(height: 12),
            PasswordField(
              controller: _pass,
              label: 'كلمة المرور',
              newPassword: true,
              validator: (v) =>
                  (v ?? '').length < 6 ? '6 أحرف على الأقل' : null,
            ),
            const SizedBox(height: 12),
            PasswordField(
              controller: _pass2,
              label: 'كلمة المرور مرة أخرى',
              newPassword: true,
              validator: (v) => v != _pass.text ? 'لا تطابق كلمة المرور' : null,
            ),
            const SizedBox(height: 8),
            CheckboxListTile(
              value: _demo,
              onChanged: (v) => setState(() => _demo = v ?? false),
              contentPadding: EdgeInsets.zero,
              title: const Text('ابدأ ببيانات تجريبية'),
              subtitle: const Text(
                '20 دواء وفواتير وزبائن، لتجرب البرنامج. تُمسح لاحقًا من '
                'الإعدادات.',
              ),
            ),
            const SizedBox(height: 12),
            SaveButton(
              label: 'إنشاء الحساب والدخول',
              busy: _busy,
              onPressed: _create,
            ),
          ],
        ),
      ),
      if (AppScope.of(context).cloud != null) ...[
        const SizedBox(height: 12),
        OutlinedButton(
          onPressed: _busy
              ? null
              : () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const CloudLinkScreen(),
                  ),
                ),
          child: const Text('الصيدلية موجودة على جهاز آخر'),
        ),
      ],
    ],
  );
}
