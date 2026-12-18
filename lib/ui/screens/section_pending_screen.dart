import 'package:material_ui/material_ui.dart';

import '../sections.dart';

/// قسم لم يُبنَ بعد حسب خطة المراحل. لا يعرض أي وظيفة شكلية.
class SectionPendingScreen extends StatelessWidget {
  const SectionPendingScreen({super.key, required this.section});

  final Section section;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(section.icon, size: 64, color: theme.colorScheme.outline),
            const SizedBox(height: 16),
            Text(section.label, style: theme.textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(
              'هذا القسم يُبنى في المرحلة ${section.phase} من خطة التنفيذ.',
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}
