import 'package:material_ui/material_ui.dart';

/// تظهر عندما لا يكون Firebase مُعدًّا في نسخة التطبيق.
class FirebaseSetupScreen extends StatelessWidget {
  const FirebaseSetupScreen({super.key, this.error});

  final String? error;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Icon(Icons.cloud_off, size: 64, color: theme.colorScheme.error),
              const SizedBox(height: 16),
              Text(
                'إعداد Firebase غير مكتمل',
                textAlign: TextAlign.center,
                style: theme.textTheme.headlineSmall,
              ),
              const SizedBox(height: 12),
              const Text(
                'هذه النسخة من التطبيق بُنيت دون ملف google-services.json '
                'الخاص بمشروع Firebase للصيدلية، لذلك لا يمكن تسجيل الدخول.\n\n'
                'قاعدة البيانات المحلية جاهزة وسليمة. أعد بناء التطبيق بعد إضافة '
                'الملف إلى android/app ثم ثبّته من جديد.',
                textAlign: TextAlign.center,
              ),
              if (error != null) ...[
                const SizedBox(height: 16),
                Text(
                  error!,
                  textAlign: TextAlign.center,
                  textDirection: TextDirection.ltr,
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
