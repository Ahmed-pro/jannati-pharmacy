import 'package:material_ui/material_ui.dart';

import '../../core/categories.dart';
import 'common.dart';

const _write = '\u0000write';

/// اختيار التصنيف الرئيسي ثم الفرعي، والفرعي يمكن كتابته إن لم يكن في القائمة.
class CategoryFields extends StatelessWidget {
  const CategoryFields({
    super.key,
    required this.value,
    required this.onChanged,
  });

  /// رمز التصنيف (core/categories.dart)، أو null.
  final String? value;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = MedicineCategory.parse(value);
    final main = medicineCategories.where((m) => m.code == c?.main).firstOrNull;
    return Column(
      children: [
        DropdownButtonFormField<String?>(
          key: ValueKey('main ${c?.main}'),
          initialValue: c?.main,
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: mainCategoryLabel,
            prefixIcon: Icon(Icons.category_outlined),
          ),
          items: [
            const DropdownMenuItem(value: null, child: Text('—')),
            for (final m in medicineCategories)
              DropdownMenuItem(value: m.code, child: Text(m.label)),
            // تصنيف من إصدار أحدث: يبقى كما هو ما لم يغيّره المستخدم.
            if (c != null && main == null)
              DropdownMenuItem(value: c.main, child: Text(c.mainLabel)),
          ],
          onChanged: (v) {
            if (v != c?.main) onChanged(v);
          },
        ),
        if (main != null) ...[
          const SizedBox(height: 12),
          DropdownButtonFormField<String?>(
            key: ValueKey('sub ${c?.code}'),
            initialValue: c?.sub,
            isExpanded: true,
            decoration: const InputDecoration(labelText: subCategoryLabel),
            items: [
              const DropdownMenuItem(value: null, child: Text('—')),
              for (final s in main.subs.entries)
                DropdownMenuItem(value: s.key, child: Text(s.value)),
              if (c?.sub case final s? when !main.subs.containsKey(s))
                DropdownMenuItem(value: s, child: Text(c!.subLabel!)),
              const DropdownMenuItem(
                value: _write,
                child: Text('تصنيف آخر… (اكتبه)'),
              ),
            ],
            onChanged: (v) async {
              if (v != _write) {
                onChanged(MedicineCategory(main.code, v).code);
                return;
              }
              final typed = (await askText(
                context,
                title: subCategoryLabel,
                label: 'اسم التصنيف',
                confirm: 'موافق',
              ))?.trim();
              if (!context.mounted) return;
              if (typed == null || typed.isEmpty) {
                onChanged(value);
                return;
              }
              // كُتب اسم موجود في القائمة: يُستعمل نفسه ولا يتكرر.
              onChanged(
                readCategory(main.label, typed).code ??
                    MedicineCategory(
                      main.code,
                      MedicineCategory.customSub(typed),
                    ).code,
              );
            },
          ),
        ],
      ],
    );
  }
}
