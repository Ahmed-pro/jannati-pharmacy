import 'package:material_ui/material_ui.dart';

import '../../app_services.dart';
import '../../core/money.dart';
import '../../core/payment_methods.dart';
import '../theme.dart';
import 'design.dart';
import 'live.dart';

/// لون كل طريقة ثابت في كل الشاشات، فاتح ثم ليلي. فُحصت الأزواج المتجاورة
/// بهذا الترتيب لعمى الألوان.
const _methodColors = {
  'cash': (Color(0xFF33A33F), Color(0xFF3BA848)),
  'palpay': (Color(0xFF0B6FA4), Color(0xFF3F95D1)),
  'jawwal_pay': (Color(0xFFE08A1E), Color(0xFFCF8A2C)),
  'bank_transfer': (Color(0xFF7D5BC7), Color(0xFF9173DB)),
  'usdt': (Color(0xFF14A39C), Color(0xFF1C9F97)),
  'credit': (Color(0xFFC4453A), Color(0xFFDB6054)),
};

Color methodColor(BuildContext context, String method) {
  final c = _methodColors[method];
  if (c == null) return context.colors.outline;
  return context.colors.brightness == Brightness.dark ? c.$2 : c.$1;
}

/// المبالغ حسب طريقة الدفع، بترتيب ثابت وبلا الأصفار.
List<MeterPart> methodParts(BuildContext context, Map<String, Money> by) => [
  for (final m in _methodColors.keys)
    if (by[m] case final v? when v.isPositive)
      MeterPart(
        paymentMethodLabels[m]!,
        v.agorot,
        v.format(),
        methodColor(context, m),
      ),
];

/// طريقة دفع سجل محفوظ: علامة بلونها واسمها.
class MethodBadge extends StatelessWidget {
  const MethodBadge(this.method, {super.key});
  final String method;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Swatch(methodColor(context, method)),
      const SizedBox(width: 6),
      Text(
        paymentMethodLabels[method] ?? method,
        style: context.texts.labelMedium,
      ),
    ],
  );
}

/// من أين خرج المال. لا يُسأل عن اسم ورقم كما في القبض.
class PaidFrom extends StatelessWidget {
  const PaidFrom({
    super.key,
    required this.value,
    required this.onChanged,
    this.outside = false,
  });

  /// null = من خارج حسابات الصيدلية، فلا ينقص أي رصيد.
  final String? value;
  final ValueChanged<String?> onChanged;

  /// يعرض خيار «خارج الحسابات».
  final bool outside;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ChoiceGrid<String?>(
        options: {
          for (final m in paidMethods) m: paymentMethodLabels[m]!,
          if (outside) null: 'خارج الحسابات',
        },
        selected: value,
        onChanged: onChanged,
      ),
      if (value == 'cash')
        Live<Money>(
          watch: AppScope.of(context).cashbox.watchCashBalance,
          builder: (context, v) => Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              v == null ? '' : 'في الصندوق الآن ${v.format()}',
              style: context.texts.bodySmall,
            ),
          ),
        )
      else if (value == null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            'يُسجل في الحساب، ولا ينقص من الصندوق ولا من أي حساب',
            style: context.texts.bodySmall,
          ),
        ),
    ],
  );
}
