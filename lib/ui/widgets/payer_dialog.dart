import 'package:material_ui/material_ui.dart';

/// اسم ورقم جوال صاحب الدفعة الإلكترونية. كلاهما اختياري.
class PayerInfo {
  const PayerInfo({this.name = '', this.phone = ''});
  final String name;
  final String phone;

  bool get isEmpty => name.isEmpty && phone.isEmpty;

  /// كما يُحفظ مع الدفعة ويُعرض: "محمد – 0599123456"، أو null.
  String? get text =>
      isEmpty ? null : [name, phone].where((e) => e.isNotEmpty).join(' – ');

  /// يضيف بيانات الدافع إلى ملاحظة موجودة.
  static String? join(String? note, PayerInfo? payer) {
    final parts = [
      if (note != null && note.trim().isNotEmpty) note.trim(),
      ?payer?.text,
    ];
    return parts.isEmpty ? null : parts.join(' • ');
  }
}

/// نافذة صغيرة تظهر عند اختيار دفع إلكتروني. «تخطي» يتركها فارغة.
Future<PayerInfo?> askPayer(
  BuildContext context, {
  required String methodLabel,
  PayerInfo? initial,
}) => showDialog<PayerInfo>(
  context: context,
  builder: (_) => _PayerDialog(methodLabel, initial ?? const PayerInfo()),
);

class _PayerDialog extends StatefulWidget {
  const _PayerDialog(this.methodLabel, this.initial);
  final String methodLabel;
  final PayerInfo initial;

  @override
  State<_PayerDialog> createState() => _PayerDialogState();
}

class _PayerDialogState extends State<_PayerDialog> {
  late final _name = TextEditingController(text: widget.initial.name);
  late final _phone = TextEditingController(text: widget.initial.phone);

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  void _done() => Navigator.pop(
    context,
    PayerInfo(name: _name.text.trim(), phone: _phone.text.trim()),
  );

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('الدفع عبر ${widget.methodLabel}'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _name,
            autofocus: true,
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(
              labelText: 'الاسم (اختياري)',
              prefixIcon: Icon(Icons.person_outline),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _phone,
            keyboardType: TextInputType.phone,
            textDirection: TextDirection.ltr,
            onSubmitted: (_) => _done(),
            decoration: const InputDecoration(
              labelText: 'رقم الجوال (اختياري)',
              prefixIcon: Icon(Icons.phone_outlined),
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context, const PayerInfo()),
        child: const Text('تخطي'),
      ),
      FilledButton(
        style: FilledButton.styleFrom(minimumSize: const Size(100, 44)),
        onPressed: _done,
        child: const Text('تم'),
      ),
    ],
  );
}
