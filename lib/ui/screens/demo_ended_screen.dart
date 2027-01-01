import 'package:material_ui/material_ui.dart';

import '../../core/demo_build.dart';
import '../widgets/brand.dart';

/// تغطي كل شاشات نسخة العرض بعد انتهاء مدتها.
class DemoEndedScreen extends StatelessWidget {
  const DemoEndedScreen({super.key, this.contact = demoContact});
  final String contact;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              children: [
                const BrandHeader(size: 140),
                const SizedBox(height: 24),
                Text(
                  'انتهت الفترة التجريبية',
                  textAlign: TextAlign.center,
                  style: t.headlineSmall?.copyWith(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 12),
                const Text(
                  'أعجبك البرنامج؟ تواصل معنا لتحصل على نسخة كاملة '
                  'باسم صيدليتك وشعارها.',
                  textAlign: TextAlign.center,
                ),
                if (contact.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Text(
                    contact,
                    textDirection: TextDirection.ltr,
                    textAlign: TextAlign.right,
                    style: t.headlineMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                const DeveloperCredit(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
