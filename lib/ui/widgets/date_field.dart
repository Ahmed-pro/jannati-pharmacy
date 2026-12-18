import 'package:material_ui/material_ui.dart';

import '../../core/dates.dart';

/// حقل تاريخ: يعرض YYYY-MM-DD ويفتح التقويم عند الضغط.
class DateField extends StatelessWidget {
  const DateField({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.first,
    this.last,
  });

  final String label;
  final String value;
  final ValueChanged<String> onChanged;
  final DateTime? first;
  final DateTime? last;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () async {
        final now = DateTime.now();
        final picked = await showDatePicker(
          context: context,
          initialDate: DateTime.parse(value),
          firstDate: first ?? DateTime(2020),
          lastDate: last ?? DateTime(now.year + 1, 12, 31),
        );
        if (picked != null) onChanged(formatDate(picked));
      },
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: label,
          suffixIcon: const Icon(Icons.calendar_month_outlined),
        ),
        child: Text(value, textDirection: TextDirection.ltr),
      ),
    );
  }
}
