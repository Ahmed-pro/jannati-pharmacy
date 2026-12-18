import 'package:material_ui/material_ui.dart';

import '../../core/payment_methods.dart';

const methodIcons = {
  'cash': Icons.payments_outlined,
  'palpay': Icons.phone_iphone,
  'jawwal_pay': Icons.phone_android,
  'bank_transfer': Icons.account_balance_outlined,
  'usdt': Icons.currency_bitcoin,
  'credit': Icons.person_outline,
};

/// اختيار طريقة الدفع بأزرار كبيرة.
class MethodPicker extends StatelessWidget {
  const MethodPicker({
    super.key,
    required this.methods,
    required this.selected,
    required this.onChanged,
  });

  final List<String> methods;
  final String selected;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return Wrap(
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
            onSelected: (_) => onChanged(m),
          ),
      ],
    );
  }
}
