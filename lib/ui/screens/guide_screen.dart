import 'package:material_ui/material_ui.dart';

import '../../app_services.dart';
import '../../core/permissions.dart';
import '../guide.dart';
import '../sections.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'sales/sales_history_screen.dart';

/// دليل الاستخدام: خطوات البداية، ثم كل صفحة يراها هذا المستخدم.
class GuideScreen extends StatelessWidget {
  const GuideScreen({super.key, required this.onOpen});

  /// فتح قسم من الرئيسية.
  final ValueChanged<Section> onOpen;

  @override
  Widget build(BuildContext context) {
    final ctx = SessionScope.of(context);
    final pages = [
      for (final p in guidePages)
        if (sectionAllowed(p.section ?? Section.sales, ctx)) p,
    ];
    return Scaffold(
      appBar: const BoxBar(title: 'دليل الاستخدام'),
      body: ListView(
        padding: pagePadding(context, top: 14),
        children: [
          if (can(ctx, Permission.manageInventory))
            Shelf(
              title: 'أول مرة؟ ابدأ من هنا',
              margin: const EdgeInsets.only(bottom: 18),
              divided: false,
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
              children: [
                for (final (i, s) in guideStart.indexed) _Step(i + 1, s),
              ],
            ),
          Shelf(
            title: 'صفحات البرنامج',
            margin: EdgeInsets.zero,
            children: [for (final p in pages) _Page(p, onOpen)],
          ),
          Shelf(
            title: 'في كل البرنامج',
            divided: false,
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
            children: [for (final t in guideGeneral) _Task(t)],
          ),
        ],
      ),
    );
  }
}

/// خطوة من خطوات البداية برقمها.
class _Step extends StatelessWidget {
  const _Step(this.n, this.step);
  final int n;
  final (String, String) step;

  @override
  Widget build(BuildContext context) {
    final t = tintColors(context, Tint.info);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 38,
          height: 26,
          alignment: Alignment.center,
          decoration: ShapeDecoration(
            color: t.soft,
            shape: const StadiumBorder(),
          ),
          child: Text(
            '$n',
            style: context.texts.titleSmall?.copyWith(
              color: t.onSoft,
              height: 1.2,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(child: _Task(step)),
      ],
    );
  }
}

/// صفحة واحدة: اسمها وما فيها، وتُفتح لترى ما يُعمل فيها.
class _Page extends StatelessWidget {
  const _Page(this.page, this.onOpen);
  final GuidePage page;
  final ValueChanged<Section> onOpen;

  @override
  Widget build(BuildContext context) {
    final section = page.section;
    final name = section?.label ?? 'فواتير البيع';
    return ExpansionTile(
      shape: const Border(),
      collapsedShape: const Border(),
      leading: Icon(section?.icon ?? Icons.receipt_long_outlined),
      title: Text(name, style: context.texts.titleMedium),
      subtitle: Text(page.about, style: context.texts.bodySmall),
      childrenPadding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final t in page.tasks) _Task(t),
        if (section != Section.dashboard)
          OutlinedButton(
            onPressed: () {
              final nav = Navigator.of(context);
              if (section == null) {
                nav.push(
                  MaterialPageRoute<void>(
                    builder: (_) => const SalesHistoryScreen(),
                  ),
                );
                return;
              }
              nav.pop();
              onOpen(section);
            },
            child: Text('فتح $name'),
          ),
      ],
    );
  }
}

/// ماذا تريد، وكيف. أسماء الأزرار بخط أوضح لتجدها في الشاشة.
class _Task extends StatelessWidget {
  const _Task(this.task);
  final (String, String) task;

  @override
  Widget build(BuildContext context) {
    final t = context.texts;
    final name = TextStyle(
      fontWeight: FontWeight.w700,
      color: context.colors.primary,
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(task.$1, style: t.titleSmall),
          Text.rich(
            TextSpan(
              children: [
                for (final (i, part) in task.$2.split(RegExp('[«»]')).indexed)
                  TextSpan(text: part, style: i.isOdd ? name : null),
              ],
            ),
            style: t.bodyMedium,
          ),
        ],
      ),
    );
  }
}
