import 'package:material_ui/material_ui.dart';

import '../../app_services.dart';
import '../../auth/auth_gateway.dart';
import '../../core/demo_build.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/entry_page.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  String? _error;

  bool _filled = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_filled || !AppScope.of(context).isDemo) return;
    _filled = true;
    _email.text = demoLogin;
    _password.text = demoPassword;
  }

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final auth = AppScope.of(context).auth;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await auth.signIn(_email.text, _password.text);
    } on AuthFailure catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = 'حدث خطأ غير متوقع: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return EntryPage(
      message: s.isDemo
          ? 'نسخة تجريبية ببيانات وهمية. اضغط «تسجيل الدخول».'
          : null,
      children: [
        AutofillGroup(
          child: Shelf(
            margin: EdgeInsets.zero,
            divided: false,
            padding: const EdgeInsets.all(16),
            children: [
              TextField(
                controller: _email,
                keyboardType: TextInputType.emailAddress,
                textInputAction: TextInputAction.next,
                textDirection: TextDirection.ltr,
                textAlign: TextAlign.right,
                autofillHints: const [AutofillHints.username],
                decoration: InputDecoration(
                  labelText: s.isLocal
                      ? 'اسم الدخول أو البريد'
                      : 'البريد الإلكتروني',
                ),
              ),
              const SizedBox(height: 12),
              PasswordField(
                controller: _password,
                label: 'كلمة المرور',
                onSubmitted: (_) => _submit(),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.error_outline,
                        size: 20,
                        color: context.colors.error,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _error!,
                          style: TextStyle(color: context.colors.error),
                        ),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 16),
              SaveButton(
                label: 'تسجيل الدخول',
                busy: _busy,
                onPressed: _submit,
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Text(
          s.syncRunner != null
              ? 'هذا الجهاز مربوط بأجهزة الصيدلية.'
              : s.isLocal
              ? 'الحسابات والبيانات محفوظة على هذا الجهاز.'
              : 'أول دخول على هذا الجهاز يحتاج إنترنت، وبعده يعمل البرنامج '
                    'كله بدونه.',
          textAlign: TextAlign.center,
          style: context.texts.bodySmall,
        ),
      ],
    );
  }
}
