import 'package:flutter/services.dart';

import '../theme.dart';

import 'package:material_ui/material_ui.dart';

import '../../core/errors.dart';
import '../../core/money.dart';
import '../../core/sfx.dart';

/// رسالة خطأ واضحة في نافذة.
Future<void> showErrorDialog(BuildContext context, Object error) {
  Sounds.instance.play(Sfx.error);
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: Icon(Icons.error_outline, color: Theme.of(ctx).colorScheme.error),
      title: const Text('تعذر إتمام العملية'),
      content: Text(userMessage(error)),
      actions: [
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size(100, 44)),
          onPressed: () => Navigator.pop(ctx),
          child: const Text('حسنًا'),
        ),
      ],
    ),
  );
}

void showSuccess(BuildContext context, String message, {bool sound = true}) {
  if (sound) Sounds.instance.play(Sfx.saved);
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(message, style: const TextStyle(fontSize: 16)),
        backgroundColor: context.appColors.success,
        behavior: SnackBarBehavior.floating,
      ),
    );
}

/// تنفيذ عملية مع إظهار الخطأ إن فشلت. يعيد true عند النجاح.
Future<bool> runGuarded(
  BuildContext context,
  Future<void> Function() op,
) async {
  try {
    await op();
    return true;
  } catch (e) {
    if (context.mounted) await showErrorDialog(context, e);
    return false;
  }
}

Future<bool> confirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  String confirm = 'تأكيد',
  bool danger = false,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('إلغاء'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            minimumSize: const Size(110, 44),
            backgroundColor: danger ? Theme.of(ctx).colorScheme.error : null,
          ),
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(confirm),
        ),
      ],
    ),
  );
  return ok == true;
}

/// يطلب نصًا إلزاميًا (سبب الإلغاء، سبب التلف...).
Future<String?> askText(
  BuildContext context, {
  required String title,
  required String label,
  String confirm = 'حفظ',
}) {
  final c = TextEditingController();
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: c,
        autofocus: true,
        decoration: InputDecoration(labelText: label),
        maxLines: 2,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('إلغاء'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size(100, 44)),
          onPressed: () {
            if (c.text.trim().isEmpty) return;
            Navigator.pop(ctx, c.text.trim());
          },
          child: Text(confirm),
        ),
      ],
    ),
  );
}

/// يطلب عددًا صحيحًا.
Future<int?> askInt(
  BuildContext context, {
  required String title,
  required String label,
  int? initial,
  int min = 0,
}) {
  final c = TextEditingController(text: initial?.toString() ?? '');
  String? error;
  return showDialog<int>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: c,
          autofocus: true,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: InputDecoration(labelText: label, errorText: error),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(100, 44)),
            onPressed: () {
              final v = int.tryParse(c.text);
              if (v == null || v < min) {
                setState(() => error = 'أدخل رقمًا صحيحًا ($min أو أكثر)');
                return;
              }
              Navigator.pop(ctx, v);
            },
            child: const Text('موافق'),
          ),
        ],
      ),
    ),
  );
}

/// حقل مبلغ بالشيكل مع التحقق (لا يقبل أكثر من خانتين عشريتين).
class MoneyField extends StatelessWidget {
  const MoneyField({
    super.key,
    required this.controller,
    required this.label,
    this.required = true,
    this.allowZero = true,
    this.onChanged,
  });

  final TextEditingController controller;
  final String label;
  final bool required;
  final bool allowZero;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      controller: controller,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      textDirection: TextDirection.ltr,
      onChanged: onChanged,
      decoration: InputDecoration(labelText: label, suffixText: '₪'),
      validator: (v) {
        if ((v ?? '').trim().isEmpty) return required ? 'مطلوب' : null;
        final m = Money.tryParse(v!);
        if (m == null) return 'مبلغ غير صحيح (مثال: 12.50)';
        if (!allowZero && m.isZero) return 'يجب أن يكون أكبر من صفر';
        return null;
      },
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 56, color: t.colorScheme.outline),
            const SizedBox(height: 12),
            Text(
              text,
              textAlign: TextAlign.center,
              style: t.textTheme.bodyLarge,
            ),
          ],
        ),
      ),
    );
  }
}

/// المبلغ السالب يُكتب من اليسار، وإلا تظهر إشارة الناقص بعد الرقم.
TextDirection? amountDirection(String v) =>
    v.startsWith('-') ? TextDirection.ltr : null;

/// سطر "عنوان: قيمة".
class InfoRow extends StatelessWidget {
  const InfoRow(
    this.label,
    this.value, {
    super.key,
    this.bold = false,
    this.color,
  });
  final String label;
  final String value;
  final bool bold;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      fontWeight: bold ? FontWeight.bold : FontWeight.normal,
      fontSize: bold ? 17 : 15,
      color: color,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(child: Text(label, style: style)),
          Text(value, style: style, textDirection: amountDirection(value)),
        ],
      ),
    );
  }
}

String formatDateTime(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms).toLocal();
  String two(int x) => x.toString().padLeft(2, '0');
  return '${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
}

/// لون تاريخ الصلاحية: أحمر منتهي، برتقالي قريب.
Color? expiryColor(
  BuildContext context,
  String expiry,
  String today,
  String near,
) {
  if (expiry.compareTo(today) < 0) return Theme.of(context).colorScheme.error;
  if (expiry.compareTo(near) <= 0) return context.appColors.warning;
  return null;
}
