import 'package:material_ui/material_ui.dart';

import '../../app_services.dart';
import '../widgets/common.dart';
import 'cloud_link_screen.dart';
import 'login_screen.dart';
import '../../core/session.dart';
import '../../data/demo/demo_data.dart';
import '../widgets/brand.dart';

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
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Scaffold(
      body: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            stops: const [0, 0.55],
            colors: [
              Theme.of(context).colorScheme.primary.withValues(alpha: 0.12),
              Theme.of(context).scaffoldBackgroundColor,
            ],
          ),
        ),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Form(
                  key: _form,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const BrandHeader(size: 140),
                      const SizedBox(height: 16),
                      Text(
                        'إعداد أول مرة',
                        textAlign: TextAlign.center,
                        style: t.textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'أنشئ حساب المالك. بياناتك تُحفظ على هذا الجهاز.',
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 24),
                      TextFormField(
                        controller: _name,
                        decoration: const InputDecoration(labelText: 'اسمك'),
                        validator: (v) =>
                            (v ?? '').trim().isEmpty ? 'مطلوب' : null,
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _email,
                        keyboardType: TextInputType.emailAddress,
                        textDirection: TextDirection.ltr,
                        textAlign: TextAlign.right,
                        decoration: const InputDecoration(
                          labelText: 'البريد الإلكتروني (للدخول)',
                        ),
                        validator: (v) =>
                            (v ?? '').trim().length < 3 ? 'مطلوب' : null,
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _pass,
                        obscureText: true,
                        textDirection: TextDirection.ltr,
                        textAlign: TextAlign.right,
                        decoration: const InputDecoration(
                          labelText: 'كلمة المرور',
                        ),
                        validator: (v) =>
                            (v ?? '').length < 6 ? '6 أحرف على الأقل' : null,
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _pass2,
                        obscureText: true,
                        textDirection: TextDirection.ltr,
                        textAlign: TextAlign.right,
                        decoration: const InputDecoration(
                          labelText: 'تأكيد كلمة المرور',
                        ),
                        validator: (v) =>
                            v != _pass.text ? 'غير متطابقة' : null,
                      ),
                      const SizedBox(height: 12),
                      CheckboxListTile(
                        value: _demo,
                        onChanged: (v) => setState(() => _demo = v ?? false),
                        contentPadding: EdgeInsets.zero,
                        title: const Text('ابدأ ببيانات تجريبية'),
                        subtitle: const Text(
                          '20 دواء وفواتير وزبائن للتجربة فقط. '
                          'تُمسح لاحقًا من الإعدادات.',
                        ),
                      ),
                      const SizedBox(height: 12),
                      FilledButton(
                        onPressed: _busy ? null : _create,
                        child: const Text('إنشاء الحساب والدخول'),
                      ),
                      if (AppScope.of(context).cloud != null) ...[
                        const SizedBox(height: 8),
                        OutlinedButton.icon(
                          onPressed: _busy
                              ? null
                              : () => Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) => const CloudLinkScreen(),
                                  ),
                                ),
                          icon: const Icon(Icons.link),
                          label: const Text('الصيدلية موجودة على جهاز آخر'),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
