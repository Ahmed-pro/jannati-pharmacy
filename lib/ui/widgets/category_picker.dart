import 'package:material_ui/material_ui.dart';

import '../../app_services.dart';
import '../../core/categories.dart';
import '../../core/medical.dart' show nameKey;
import 'common.dart';

/// صفحة التصنيفات: كل تصنيف رئيسي وتحته فروعه كبسولات، وبحث فوقها.
///
/// يعيد `(رمز,)`، والرمز null = بلا تصنيف، أو null إن رجع المستخدم.
/// [filter] لتصفية القائمة: «كل التصنيفات» بدل الكتابة.
Future<(String?,)?> pickCategory(
  BuildContext context, {
  String? selected,
  bool filter = false,
}) async {
  final used = await AppScope.of(context).medicines.usedCategories();
  if (!context.mounted) return null;
  return Navigator.of(context).push<(String?,)>(
    MaterialPageRoute(
      builder: (_) =>
          _CategoryPage(selected: selected, filter: filter, used: used),
    ),
  );
}

class _CategoryPage extends StatefulWidget {
  const _CategoryPage({
    required this.selected,
    required this.filter,
    required this.used,
  });
  final String? selected;
  final bool filter;

  /// تصنيفات كتبها المستخدم على أدويته، فتظهر مع الجاهزة.
  final List<String> used;

  @override
  State<_CategoryPage> createState() => _CategoryPageState();
}

class _CategoryPageState extends State<_CategoryPage> {
  final _q = TextEditingController();

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  void _done(String? code) => Navigator.pop(context, (code,));

  /// تصنيف فرعي غير موجود في القائمة.
  Future<void> _write(MainCategory main) async {
    final typed = (await askText(
      context,
      title: main.label,
      label: 'اسم التصنيف الفرعي',
      confirm: 'اختيار',
    ))?.trim();
    if (typed == null || typed.isEmpty || !mounted) return;
    // كُتب اسم موجود في القائمة: يُستعمل نفسه ولا يتكرر.
    _done(
      readCategory(main.label, typed).code ??
          MedicineCategory(main.code, MedicineCategory.customSub(typed)).code,
    );
  }

  Widget _chip(String label, bool on, VoidCallback onTap) => ChoiceChip(
    label: Text(label),
    selected: on,
    showCheckmark: false,
    onSelected: (_) => onTap(),
  );

  @override
  Widget build(BuildContext context) {
    final q = nameKey(_q.text);
    bool hit(String s) => nameKey(s).contains(q);
    final picked = widget.selected;
    final shelves = <Widget>[];
    for (final m in medicineCategories) {
      final whole = q.isEmpty || hit(m.label);
      final subs = {
        for (final s in m.subs.entries) '${m.code}/${s.key}': s.value,
        for (final code in widget.used)
          if (MedicineCategory.parse(code) case final c?
              when c.main == m.code &&
                  c.sub != null &&
                  !m.subs.containsKey(c.sub))
            code: c.subLabel!,
      };
      final shown = [
        for (final s in subs.entries)
          if (whole || hit(s.value)) s,
      ];
      if (!whole && shown.isEmpty) continue;
      shelves.add(
        Shelf(
          title: m.label,
          divided: false,
          padding: const EdgeInsets.all(12),
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _chip(
                  widget.filter ? 'كلها' : 'عام',
                  picked == m.code,
                  () => _done(m.code),
                ),
                for (final s in shown)
                  _chip(s.value, picked == s.key, () => _done(s.key)),
                if (!widget.filter)
                  ActionChip(
                    avatar: const Icon(Icons.add),
                    label: const Text('غيرها'),
                    onPressed: () => _write(m),
                  ),
              ],
            ),
          ],
        ),
      );
    }
    return Scaffold(
      appBar: BoxBar(
        title: 'التصنيف',
        bottom: SearchCapsule(
          hint: 'ابحث: ضغط، سعال، فيتامين',
          controller: _q,
          onChanged: (_) => setState(() {}),
        ),
      ),
      body: shelves.isEmpty
          ? const EmptyState(
              icon: Icons.search_off,
              text: 'لا تصنيف بهذا الاسم',
              hint: 'امسح البحث واختر أقرب تصنيف، ومنه «غيرها» لكتابة اسم جديد',
            )
          : ListView(
              padding: pagePadding(context, top: 14),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              children: [
                if (q.isEmpty)
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (widget.filter)
                        _chip(
                          'كل التصنيفات',
                          picked == null,
                          () => _done(null),
                        ),
                      _chip(
                        'بلا تصنيف',
                        widget.filter
                            ? picked == uncategorized
                            : picked == null,
                        () => _done(widget.filter ? uncategorized : null),
                      ),
                    ],
                  ),
                ...shelves,
              ],
            ),
    );
  }
}
