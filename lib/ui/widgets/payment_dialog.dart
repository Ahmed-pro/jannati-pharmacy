import 'package:material_ui/material_ui.dart';

import '../theme.dart';

import '../../core/money.dart';
import '../../core/payment_methods.dart';
import 'common.dart';
import 'method_picker.dart';
import 'payer_dialog.dart';

/// نتيجة نموذج الدفعة.
class PaymentInput {
  const PaymentInput(this.amount, this.method, this.note);
  final Money amount;
  final String method;
  final String? note;
}

/// نموذج مبلغ + طريقة دفع (+ ملاحظة). [due] للعرض والتعبئة المسبقة.
Future<PaymentInput?> askPayment(
  BuildContext context, {
  required String title,
  Money? due,
  String dueLabel = 'المستحق',
  bool prefillDue = true,
  List<String> methods = paidMethods,
  bool withNote = false,
  bool noteRequired = false,
  String noteLabel = 'ملاحظة',
}) {
  return showDialog<PaymentInput>(
    context: context,
    builder: (_) => _PaymentDialog(
      title: title,
      due: due,
      dueLabel: dueLabel,
      prefillDue: prefillDue,
      methods: methods,
      withNote: withNote,
      noteRequired: noteRequired,
      noteLabel: noteLabel,
    ),
  );
}

class _PaymentDialog extends StatefulWidget {
  const _PaymentDialog({
    required this.title,
    required this.due,
    required this.dueLabel,
    required this.prefillDue,
    required this.methods,
    required this.withNote,
    required this.noteRequired,
    required this.noteLabel,
  });
  final String title;
  final Money? due;
  final String dueLabel;
  final bool prefillDue;
  final List<String> methods;
  final bool withNote;
  final bool noteRequired;
  final String noteLabel;

  @override
  State<_PaymentDialog> createState() => _PaymentDialogState();
}

class _PaymentDialogState extends State<_PaymentDialog> {
  final _form = GlobalKey<FormState>();
  late final _amount = TextEditingController(
    text: widget.prefillDue && (widget.due?.isPositive ?? false)
        ? widget.due!.toPlainString()
        : '',
  );
  final _note = TextEditingController();
  late String _method = widget.methods.first;
  PayerInfo? _payer;

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: Form(
        key: _form,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.due != null)
                Text('${widget.dueLabel}: ${widget.due!.format()}'),
              const SizedBox(height: 12),
              MoneyField(
                controller: _amount,
                label: 'المبلغ',
                allowZero: false,
              ),
              if (widget.methods.length > 1) ...[
                const SizedBox(height: 12),
                MethodPicker(
                  methods: widget.methods,
                  selected: _method,
                  onChanged: (m) => setState(() => _method = m),
                  payer: _payer,
                  onPayer: (p) => setState(() => _payer = p),
                ),
              ],
              if (widget.withNote) ...[
                const SizedBox(height: 12),
                TextFormField(
                  controller: _note,
                  maxLines: 2,
                  decoration: InputDecoration(
                    labelText: widget.noteRequired
                        ? '${widget.noteLabel} *'
                        : widget.noteLabel,
                  ),
                  validator: (v) =>
                      widget.noteRequired && (v ?? '').trim().isEmpty
                      ? 'مطلوب'
                      : null,
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('إلغاء'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size(100, 44)),
          onPressed: () {
            if (!_form.currentState!.validate()) return;
            final note = _note.text.trim();
            Navigator.pop(
              context,
              PaymentInput(
                Money.parse(_amount.text),
                _method,
                PayerInfo.join(note, _payer),
              ),
            );
          },
          child: const Text('متابعة'),
        ),
      ],
    );
  }
}

/// تأكيد وصول إشعار الدفع الإلكتروني. لا يُعتبر الدفع مكتملًا قبل الضغط.
Future<bool> confirmElectronicPayment(
  BuildContext context, {
  required String method,
  required Money amount,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (dctx) => AlertDialog(
      title: Text('الدفع عبر ${paymentMethodLabels[method]}'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            amount.format(),
            style: Theme.of(dctx).textTheme.headlineMedium
                ?.copyWith(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 12),
          const Text(
            'تأكد بنفسك من وصول إشعار الدفع بالمبلغ الصحيح، ثم اضغط الزر.',
            textAlign: TextAlign.center,
          ),
        ],
      ),
      actionsAlignment: MainAxisAlignment.center,
      actionsOverflowDirection: VerticalDirection.up,
      actions: [
        FilledButton.icon(
          style: FilledButton.styleFrom(
            backgroundColor: context.appColors.success,
          ),
          onPressed: () => Navigator.pop(dctx, true),
          icon: const Icon(Icons.verified_outlined),
          label: const Text('وصلني الإشعار – إتمام الدفع'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(dctx, false),
          child: const Text('لم يصل بعد – رجوع'),
        ),
      ],
    ),
  );
  return ok == true;
}
