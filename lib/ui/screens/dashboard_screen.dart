import 'package:material_ui/material_ui.dart';

import '../../data/db/database.dart';
import '../sections.dart';
import '../widgets/sync_status_card.dart';

class DashboardScreen extends StatelessWidget {
  const DashboardScreen({super.key, required this.user, required this.onOpen});

  final AppUser user;
  final void Function(Section) onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tiles = Section.values
        .where((s) => s != Section.dashboard)
        .toList(growable: false);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          'أهلًا ${user.displayName}',
          style: theme.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 12),
        const SyncStatusCard(),
        const SizedBox(height: 16),
        GridView.count(
          crossAxisCount: MediaQuery.sizeOf(context).width > 600 ? 4 : 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: 1.15,
          children: [
            for (final s in tiles)
              Card(
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: () => onOpen(s),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          s.icon,
                          size: 36,
                          color: s.isAvailable
                              ? theme.colorScheme.primary
                              : theme.colorScheme.outline,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          s.label,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.titleSmall,
                        ),
                        if (!s.isAvailable)
                          Text(
                            'المرحلة ${s.phase}',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.outline,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}
