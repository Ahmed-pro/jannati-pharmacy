import 'package:material_ui/material_ui.dart';

import '../../../core/money.dart';
import '../../../core/payment_methods.dart';
import '../../../data/repo/cart.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/payment_dialog.dart';
import 'customer_picker.dart';

/// أسفل شاشة البيع: الإجمالي، وطريقة الدفع، وزر الإتمام.
class CheckoutPanel extends StatelessWidget {
  const CheckoutPanel({
    super.key,
    required this.cart,
    required this.canDiscount,
    required this.action,
    required this.busy,
    required this.onDone,
    required this.onProblem,
  });
  final Cart cart;
  final bool canDiscount;
  final String action;
  final bool busy;
  final VoidCallback onDone;
  final ValueChanged<String> onProblem;

  void _step({required bool up}) {
    if (cart.stepTotal(up: up)) return;
    onProblem(
      cart.total <= Money.shekels(1)
          ? 'لا يمكن إنقاص المبلغ أكثر'
          : 'الخصم أكبر من المسموح (${cart.discountable.format()})',
    );
  }

  Future<void> _customer(BuildContext context) async {
    final c = await pickCustomer(context);
    if (c != null) cart.setCustomer(c.$1, c.$2);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.texts;
    final off = cart.discount.isZero ? null : 'خصم ${cart.discount.format()}';
    final changed = joinText([
      if (off != null || !cart.extra.isZero)
        'المجموع ${cart.subtotal.format()}',
      if (!canDiscount) off,
      if (!cart.extra.isZero) 'زيادة ${cart.extra.format()}',
    ]);
    final credit = cart.method == 'credit';
    return BottomAction(
      top: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('الإجمالي', style: t.titleSmall),
                    if (changed.isNotEmpty) Text(changed, style: t.bodySmall),
                    if (canDiscount)
                      InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: () => _askDiscount(context, cart),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: Text(
                            off ?? 'كتابة خصم',
                            semanticsLabel: off == null ? null : 'تعديل: $off',
                            style: t.labelLarge?.copyWith(
                              color: context.colors.primary,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              if (canDiscount)
                QtyStepper(
                  text: cart.total.format(),
                  style: t.headlineMedium?.copyWith(fontSize: 25, height: 1.3),
                  minWidth: 104,
                  lessLabel: 'إنقاص لعدد صحيح',
                  moreLabel: 'زيادة لعدد صحيح',
                  onLess: () => _step(up: false),
                  onMore: () => _step(up: true),
                )
              else
                Text(cart.total.format(), style: t.headlineMedium),
            ],
          ),
          const SizedBox(height: 10),
          ChoiceGrid<String>(
            options: {for (final m in saleMethods) m: paymentMethodLabels[m]!},
            selected: cart.method,
            onChanged: (m) => cart.method = m,
          ),
          if (credit || cart.customerId != null)
            _Line(
              icon: Icons.person_outline,
              label: 'الزبون',
              value: cart.customerName ?? 'اختر الزبون',
              onTap: () => _customer(context),
              onClear: cart.customerId == null
                  ? null
                  : () => cart.setCustomer(null, null),
            )
          else if (cart.payer case final payer?
              when electronicMethods.contains(cart.method))
            _Line(
              icon: Icons.phone_iphone,
              label: 'صاحب الدفعة',
              value: payer.text ?? 'غير مكتوب',
              onTap: () async {
                final p = await askPayer(context, payer);
                if (p != null) cart.payer = p;
              },
            ),
        ],
      ),
      child: MoneyButton(label: action, busy: busy, onPressed: onDone),
    );
  }
}

/// سطر يخص الدفعة: من هو الزبون أو صاحب الدفعة. الضغط يغيّره.
class _Line extends StatelessWidget {
  const _Line({
    required this.icon,
    required this.label,
    required this.value,
    required this.onTap,
    this.onClear,
  });
  final IconData icon;
  final String label;
  final String value;
  final VoidCallback onTap;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) => InkWell(
    borderRadius: BorderRadius.circular(12),
    onTap: onTap,
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 50),
      child: Row(
        children: [
          Icon(icon, size: 21),
          const SizedBox(width: 10),
          Text(
            label,
            style: context.texts.bodyMedium?.copyWith(
              color: context.appColors.muted,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.texts.titleSmall?.copyWith(
                color: context.colors.primary,
              ),
            ),
          ),
          if (onClear != null)
            IconButton(
              tooltip: 'بلا زبون',
              icon: const Icon(Icons.close, size: 20),
              onPressed: onClear,
            ),
        ],
      ),
    ),
  );
}

/// خصم بالشيكل على الأدوية التي تسمح به.
Future<void> _askDiscount(BuildContext context, Cart cart) => showSheet<void>(
  context,
  title: 'خصم',
  subtitle:
      'أكبر خصم ${cart.discountable.format()}، على الأدوية التي تسمح به فقط',
  builder: (_) => _DiscountForm(cart),
);

class _DiscountForm extends StatefulWidget {
  const _DiscountForm(this.cart);
  final Cart cart;

  @override
  State<_DiscountForm> createState() => _DiscountFormState();
}

class _DiscountFormState extends State<_DiscountForm> {
  late final _amount = TextEditingController(
    text: widget.cart.discount.isZero ? '' : widget.cart.discount.toInput(),
  );
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  void _apply(Money? v) {
    if (v != null && widget.cart.setDiscount(v)) {
      Navigator.pop(context);
      return;
    }
    setState(
      () => _error = v == null
          ? 'اكتب الخصم بالشيكل، مثل 2.50'
          : 'أكبر خصم مسموح ${widget.cart.discountable.format()}',
    );
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      TextField(
        controller: _amount,
        autofocus: true,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        textDirection: TextDirection.ltr,
        textAlign: TextAlign.right,
        style: context.texts.headlineMedium?.copyWith(height: 1.2),
        onChanged: (_) => setState(() => _error = null),
        onSubmitted: (v) => _apply(Money.tryParse(v)),
        decoration: InputDecoration(
          labelText: 'كم شيكل الخصم؟',
          suffixText: '₪',
          errorText: _error,
        ),
      ),
      const SizedBox(height: 18),
      FilledButton(
        onPressed: () => _apply(Money.tryParse(_amount.text)),
        child: const Text('تطبيق الخصم'),
      ),
      if (!widget.cart.discount.isZero) ...[
        const SizedBox(height: 6),
        TextButton(
          onPressed: () => _apply(const Money.zero()),
          child: const Text('بلا خصم'),
        ),
      ],
    ],
  );
}
