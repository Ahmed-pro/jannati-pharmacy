import 'package:material_ui/material_ui.dart';

import '../../core/money.dart';
import '../../core/payment_methods.dart';
import '../theme.dart';
import 'common.dart';
import 'method_picker.dart';

/// نتيجة نموذج الدفعة.
class PaymentInput {
  const PaymentInput(
    this.amount,
    this.method,
    this.note, {
    this.confirmed = false,
  });
  final Money amount;
  final String method;
  final String? note;

  /// ضغط المستخدم «وصلني الإشعار» لدفعة إلكترونية.
  final bool confirmed;
}

const _checkNotice =
    'تأكد بنفسك من وصول إشعار الدفع بالمبلغ الصحيح، ثم اضغط الزر.';
const _noticeArrived = 'وصلني الإشعار – إتمام الدفع';

/// دفعة في نافذة واحدة: المبلغ، وطريقة الدفع، والزر يقول ما سيُسجل. [due]
/// أكبر مبلغ مقبول.
///
/// [reasons]: أسباب جاهزة تُختار بضغطة بدل كتابة ملاحظة.
Future<PaymentInput?> askPayment(
  BuildContext context, {
  required String title,
  required String action,
  Money? due,
  String dueLabel = 'المستحق',
  bool prefill = false,
  bool incoming = true,
  bool withMethod = true,
  List<String> reasons = const [],
}) => showSheet<PaymentInput>(
  context,
  title: title,
  subtitle: due == null ? null : '$dueLabel ${due.format()}',
  builder: (_) => _PaymentForm(
    action: action,
    due: due,
    dueLabel: dueLabel,
    prefill: prefill,
    incoming: incoming,
    withMethod: withMethod,
    reasons: reasons,
  ),
);

class _PaymentForm extends StatefulWidget {
  const _PaymentForm({
    required this.action,
    required this.due,
    required this.dueLabel,
    required this.prefill,
    required this.incoming,
    required this.withMethod,
    required this.reasons,
  });
  final String action;
  final Money? due;
  final String dueLabel;
  final bool prefill;
  final bool incoming;
  final bool withMethod;
  final List<String> reasons;

  @override
  State<_PaymentForm> createState() => _PaymentFormState();
}

class _PaymentFormState extends State<_PaymentForm> {
  static const _other = 'سبب آخر';
  late final _amount = TextEditingController(
    text: widget.prefill ? widget.due?.toInput() ?? '' : '',
  );
  final _note = TextEditingController();
  late String? _reason = widget.reasons.firstOrNull;
  String _method = 'cash';
  String? _error;
  String? _noteError;

  bool get _typed => widget.reasons.isEmpty || _reason == _other;
  bool get _notice => widget.incoming && electronicMethods.contains(_method);

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  void _done() {
    final amount = Money.tryParse(_amount.text);
    final note = _note.text.trim();
    setState(() {
      _error = amount == null || !amount.isPositive
          ? 'اكتب مبلغًا أكبر من صفر'
          : widget.due != null && amount > widget.due!
          ? 'أكبر من ${widget.dueLabel}، وهو ${widget.due!.format()}'
          : null;
      _noteError = _reason == _other && note.isEmpty
          ? 'اكتب السبب، أو اختر واحدًا من فوق'
          : null;
    });
    if (_error != null || _noteError != null) return;
    Navigator.pop(
      context,
      PaymentInput(
        amount!,
        _method,
        _typed ? (note.isEmpty ? null : note) : _reason,
        confirmed: _notice,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final amount = Money.tryParse(_amount.text);
    final due = widget.due;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _amount,
          autofocus: !widget.prefill,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          textDirection: TextDirection.ltr,
          textAlign: TextAlign.right,
          style: context.texts.headlineMedium?.copyWith(height: 1.2),
          onChanged: (_) => setState(() => _error = null),
          decoration: InputDecoration(
            labelText: 'المبلغ',
            suffixText: '₪',
            errorText: _error,
          ),
        ),
        if (due != null && amount != due)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              onPressed: () => setState(() {
                _amount.text = due.toInput();
                _error = null;
              }),
              child: Text('كل المبلغ ${due.format()}'),
            ),
          ),
        if (widget.withMethod) ...[
          FieldLabel(widget.incoming ? 'طريقة الدفع' : 'دُفع من', top: 12),
          if (widget.incoming)
            ChoiceGrid<String>(
              options: {
                for (final m in paidMethods) m: paymentMethodLabels[m]!,
              },
              selected: _method,
              onChanged: (m) => setState(() => _method = m),
            )
          else
            PaidFrom(
              value: _method,
              onChanged: (m) => setState(() => _method = m!),
            ),
        ],
        if (widget.reasons.isNotEmpty) ...[
          const FieldLabel('السبب', top: 14),
          ChoiceRow<String>(
            options: {for (final r in widget.reasons) r: r, _other: _other},
            selected: _reason!,
            onChanged: (v) => setState(() => _reason = v),
          ),
        ],
        if (_typed) ...[
          const SizedBox(height: 14),
          TextField(
            controller: _note,
            decoration: InputDecoration(
              labelText: widget.reasons.isEmpty ? 'ملاحظة (اختياري)' : 'السبب',
              errorText: _noteError,
            ),
          ),
        ],
        if (_notice) ...[
          const SizedBox(height: 14),
          Text(_checkNotice, style: context.texts.bodyMedium),
        ],
        const SizedBox(height: 18),
        MoneyButton(
          label: _notice
              ? _noticeArrived
              : amount == null || !amount.isPositive
              ? widget.action
              : '${widget.action} ${amount.format()}',
          onPressed: _done,
        ),
      ],
    );
  }
}

/// تأكيد وصول إشعار الدفع الإلكتروني، ومعه اسم صاحب الدفعة ورقمه إن أراد
/// البائع كتابتهما. null = لم يصل بعد، فلا يُعتبر الدفع مكتملًا، وما كُتب يصل
/// في [onTyped] ليبقى للمحاولة التالية.
Future<PayerInfo?> confirmElectronicPayment(
  BuildContext context, {
  required String method,
  required Money amount,
  PayerInfo? payer,
  ValueChanged<PayerInfo>? onTyped,
}) => showSheet<PayerInfo>(
  context,
  dismissible: false,
  title: 'الدفع عبر ${paymentMethodLabels[method]}',
  builder: (sheet) => _PayerForm(
    payer: payer,
    onTyped: onTyped,
    top: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(amount.format(), style: sheet.texts.displaySmall),
        const SizedBox(height: 4),
        Text(_checkNotice, style: sheet.texts.bodyMedium),
      ],
    ),
    button: (done) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MoneyButton(
          label: _noticeArrived,
          icon: Icons.verified_outlined,
          onPressed: done,
        ),
        const SizedBox(height: 6),
        TextButton(
          onPressed: () => Navigator.pop(sheet),
          child: const Text('لم يصل بعد – رجوع'),
        ),
      ],
    ),
  ),
);

/// تعديل صاحب الدفعة في فاتورة مسجلة.
Future<PayerInfo?> askPayer(BuildContext context, PayerInfo? payer) =>
    showSheet<PayerInfo>(
      context,
      title: 'صاحب الدفعة',
      builder: (_) => _PayerForm(
        payer: payer,
        button: (done) =>
            FilledButton(onPressed: done, child: const Text('تم')),
      ),
    );

class _PayerForm extends StatefulWidget {
  const _PayerForm({
    required this.payer,
    this.onTyped,
    this.top,
    required this.button,
  });
  final PayerInfo? payer;
  final ValueChanged<PayerInfo>? onTyped;
  final Widget? top;
  final Widget Function(VoidCallback done) button;

  @override
  State<_PayerForm> createState() => _PayerFormState();
}

class _PayerFormState extends State<_PayerForm> {
  late final _name = TextEditingController(text: widget.payer?.name);
  late final _phone = TextEditingController(text: widget.payer?.phone);

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  PayerInfo get _info =>
      PayerInfo(name: _name.text.trim(), phone: _phone.text.trim());

  void _done() => Navigator.pop(context, _info);

  void _typed(String _) => widget.onTyped?.call(_info);

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (widget.top != null) ...[widget.top!, const SizedBox(height: 16)],
      TextField(
        controller: _name,
        onChanged: _typed,
        textInputAction: TextInputAction.next,
        decoration: const InputDecoration(
          labelText: 'اسم صاحب الدفعة (اختياري)',
        ),
      ),
      const SizedBox(height: 12),
      TextField(
        controller: _phone,
        onChanged: _typed,
        keyboardType: TextInputType.phone,
        textDirection: TextDirection.ltr,
        textAlign: TextAlign.right,
        onSubmitted: (_) => _done(),
        decoration: const InputDecoration(labelText: 'رقم الجوال (اختياري)'),
      ),
      const SizedBox(height: 18),
      widget.button(_done),
    ],
  );
}
