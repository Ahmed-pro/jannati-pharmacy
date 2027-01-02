import 'package:material_ui/material_ui.dart';

import '../../core/demo_build.dart';
import '../widgets/demo_stop.dart';
import '../widgets/design.dart';
import '../widgets/entry_page.dart';

/// تغطي كل شاشات نسخة العرض بعد انتهاء مدتها.
class DemoEndedScreen extends StatelessWidget {
  const DemoEndedScreen({super.key, this.contact = demoContact});
  final String contact;

  @override
  Widget build(BuildContext context) => EntryPage(
    title: 'انتهت الفترة التجريبية',
    children: [
      Shelf(
        margin: EdgeInsets.zero,
        divided: false,
        padding: const EdgeInsets.all(20),
        children: [
          const Text(
            'أعجبك البرنامج؟ تواصل معنا لتحصل على نسخة كاملة باسم صيدليتك '
            'وشعارها.',
          ),
          // فوق كل الشاشات، فلا طبقة لتحديد النص هنا.
          DemoContact(contact: contact),
        ],
      ),
      const SizedBox(height: 8),
    ],
  );
}
