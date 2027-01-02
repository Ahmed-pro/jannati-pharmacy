import 'package:material_ui/material_ui.dart';

import '../../app_services.dart';
import '../../core/demo_build.dart';
import '../theme.dart';
import 'design.dart';

/// في النسخة التجريبية: يقول إن [what] موقوف ويعيد true، فلا يُكمل الزر.
bool stoppedInDemo(BuildContext context, String what) {
  if (!AppScope.of(context).isDemo) return false;
  showSheet<void>(
    context,
    title: what,
    builder: (_) => const Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('موقوف في النسخة التجريبية، ويعمل في النسخة الكاملة.'),
        DemoContact(),
      ],
    ),
  );
  return true;
}

/// رقم من يبيع البرنامج، أو لا شيء إن بُنيت النسخة بلا رقم.
class DemoContact extends StatelessWidget {
  const DemoContact({super.key, this.contact = demoContact});
  final String contact;

  @override
  Widget build(BuildContext context) => contact.isEmpty
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(top: 12),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: Text(
              contact,
              textDirection: TextDirection.ltr,
              style: context.texts.headlineMedium,
            ),
          ),
        );
}
