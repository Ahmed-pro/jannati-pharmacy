import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/dates.dart';
import '../../core/format.dart';
import '../theme.dart';

/// حقل يُضغط فيفتح نافذة اختيار، بنفس شكل حقول الكتابة.
class PickField extends StatelessWidget {
  const PickField({
    super.key,
    required this.label,
    required this.text,
    this.icon = Icons.expand_more,
    this.error,
    required this.onTap,
  });
  final String label;

  /// null = لم يُختر شيء بعد.
  final String? text;
  final IconData icon;
  final String? error;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    child: InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: InputDecorator(
        isEmpty: text == null,
        decoration: InputDecoration(
          labelText: label,
          errorText: error,
          suffixIcon: Icon(icon),
        ),
        child: text == null
            ? null
            : Text(
                text!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.texts.bodyLarge,
              ),
      ),
    ),
  );
}

/// حقل تاريخ: يعرض اليوم والتاريخ، والضغط يفتح التقويم. القيمة YYYY-MM-DD.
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
  Widget build(BuildContext context) => PickField(
    label: label,
    text: fullDayText(value),
    icon: Icons.calendar_month_outlined,
    onTap: () async {
      final d = await pickDay(
        context,
        value,
        title: label,
        first: first,
        last: last,
      );
      if (d != null) onChanged(d);
    },
  );
}

/// تقويم لاختيار يوم. التاريخ الحالي خارج المدى لا يمنع فتحه.
Future<String?> pickDay(
  BuildContext context,
  String value, {
  String? title,
  DateTime? first,
  DateTime? last,
}) async {
  final from = first ?? DateTime(2020);
  final to = last ?? DateTime(DateTime.now().year + 1, 12, 31);
  final now = DateTime.parse(value);
  final d = await showDatePicker(
    context: context,
    helpText: title,
    initialDate: now.isBefore(from)
        ? from
        : now.isAfter(to)
        ? to
        : now,
    firstDate: from,
    lastDate: to,
  );
  return d == null ? null : formatDate(d);
}

/// حقل وقت بنظام 24 ساعة.
class TimeField extends StatelessWidget {
  const TimeField({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
  });
  final String label;
  final TimeOfDay value;
  final ValueChanged<TimeOfDay> onChanged;

  @override
  Widget build(BuildContext context) => PickField(
    label: label,
    text: clockText(value.hour, value.minute),
    icon: Icons.schedule,
    onTap: () async {
      final t = await showTimePicker(
        context: context,
        helpText: label,
        initialTime: value,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
          child: child!,
        ),
      );
      if (t != null) onChanged(t);
    },
  );
}

/// تاريخ صلاحية كما هو على العلبة: 0328 تصير 03/28 وقت الكتابة، أو يوم كامل
/// من التقويم.
class ExpiryField extends StatelessWidget {
  const ExpiryField({
    super.key,
    required this.controller,
    this.label = 'الصلاحية *',
    this.saved,
    this.onChanged,
  });
  final TextEditingController controller;
  final String label;

  /// صلاحية محفوظة من قبل، تبقى مقبولة ولو انتهت.
  final String? saved;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) => TextFormField(
    controller: controller,
    keyboardType: TextInputType.datetime,
    textDirection: TextDirection.ltr,
    textAlign: TextAlign.right,
    inputFormatters: const [_MonthYear()],
    onChanged: onChanged,
    decoration: InputDecoration(
      labelText: label,
      hintText: '03/2028',
      hintTextDirection: TextDirection.ltr,
      suffixIcon: IconButton(
        tooltip: 'اختيار من التقويم',
        icon: const Icon(Icons.calendar_month_outlined),
        onPressed: () async {
          final now = DateTime.now();
          final d = await pickDay(
            context,
            parseExpiry(controller.text) ?? todayLocal(),
            title: 'تاريخ الصلاحية',
            last: DateTime(now.year + 15, 12, 31),
          );
          if (d == null) return;
          controller.text = dateText(d);
          onChanged?.call(controller.text);
        },
      ),
    ),
    validator: (v) {
      final d = parseExpiry(v ?? '');
      if (d == null) return 'شهر وسنة، مثل 03/2028';
      if (d.compareTo(todayLocal()) < 0 && d != saved) return 'منتهية الصلاحية';
      return null;
    },
  );
}

/// يضع / بعد الشهر وقت كتابة الأرقام وحدها، وبعد اليوم والشهر إن كان الأول
/// أكبر من 12. المسح لا يُغيّر شيئًا.
class _MonthYear extends TextInputFormatter {
  const _MonthYear();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final t = newValue.text;
    if (t.length <= oldValue.text.length) return newValue;
    var out = t;
    if (RegExp(r'^\d{3,}$').hasMatch(t)) {
      out = '${t.substring(0, 2)}/${t.substring(2)}';
    }
    final full = RegExp(r'^(\d{2})/(\d{2})(\d+)$').firstMatch(out);
    if (full != null && int.parse(full[1]!) > 12) {
      out = '${full[1]}/${full[2]}/${full[3]}';
    }
    return out == t
        ? newValue
        : TextEditingValue(
            text: out,
            selection: TextSelection.collapsed(offset: out.length),
          );
  }
}
