import 'package:material_ui/material_ui.dart';

import '../../core/payment_methods.dart';
import 'payer_dialog.dart';

const methodIcons = {
  'cash': Icons.payments_outlined,
  'palpay': Icons.phone_iphone,
  'jawwal_pay': Icons.phone_android,
  'bank_transfer': Icons.account_balance_outlined,
  'usdt': Icons.currency_bitcoin,
  'credit': Icons.person_outline,
};

/// طريقة دفع فاتورة محفوظة: أيقونة واسم بلون يميزها.
class MethodBadge extends StatelessWidget {
  const MethodBadge(this.method, {super.key});
  final String method;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final (bg, fg) = switch (method) {
      'cash' => (c.secondaryContainer, c.onSecondaryContainer),
      'credit' => (c.errorContainer, c.onErrorContainer),
      _ => (c.primaryContainer, c.onPrimaryContainer),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(methodIcons[method], size: 16, color: fg),
          const SizedBox(width: 4),
          Text(
            paymentMethodLabels[method] ?? method,
            style: TextStyle(
              color: fg,
              fontSize: 13,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
    );
  }
}

/// اختيار طريقة الدفع بأزرار كبيرة. الدفع الإلكتروني يفتح نافذة صغيرة
/// للاسم ورقم الجوال (اختياري) وتصل النتيجة إلى [onPayer].
class MethodPicker extends StatelessWidget {
  const MethodPicker({
    super.key,
    required this.methods,
    required this.selected,
    required this.onChanged,
    required this.payer,
    required this.onPayer,
  });

  final List<String> methods;
  final String selected;
  final ValueChanged<String> onChanged;
  final PayerInfo? payer;
  final ValueChanged<PayerInfo?> onPayer;

  Future<void> _select(BuildContext context, String m) async {
    onChanged(m);
    if (!electronicMethods.contains(m)) {
      onPayer(null);
      return;
    }
    final p = await askPayer(
      context,
      methodLabel: paymentMethodLabels[m]!,
      initial: payer,
    );
    // إغلاق النافذة بالضغط خارجها يُبقي ما كُتب قبلها.
    if (p != null && context.mounted) onPayer(p);
  }

  @override
  Widget build(BuildContext context) {
    final who = payer?.text;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final m in methods)
              ChoiceChip(
                avatar: Icon(methodIcons[m], size: 18),
                label: Text(paymentMethodLabels[m]!),
                selected: selected == m,
                showCheckmark: false,
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                labelStyle: const TextStyle(fontSize: 15),
                onSelected: (_) => _select(context, m),
              ),
          ],
        ),
        if (who != null)
          TextButton.icon(
            onPressed: () => _select(context, selected),
            icon: const Icon(Icons.edit_outlined, size: 18),
            label: Text(who),
          ),
      ],
    );
  }
}
