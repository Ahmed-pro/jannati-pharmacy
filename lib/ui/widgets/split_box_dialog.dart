import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app_services.dart';
import '../../core/errors.dart';
import '../../core/money.dart';
import '../../core/units.dart';
import '../../data/repo/medicines_repo.dart';
import 'common.dart';

/// يسأل: كم حبة وكم شريط في العلبة وبكم؟ ثم يقسم الصنف ومخزونه.
/// يعيد true إن تم التقسيم.
Future<bool> showSplitBoxDialog(BuildContext context, MedicineStock m) async =>
    await showDialog<bool>(
      context: context,
      builder: (_) => _SplitBoxDialog(m),
    ) ??
    false;

class _SplitBoxDialog extends StatefulWidget {
  const _SplitBoxDialog(this.stock);
  final MedicineStock stock;

  @override
  State<_SplitBoxDialog> createState() => _SplitBoxDialogState();
}

class _SplitBoxDialogState extends State<_SplitBoxDialog> {
  final _pieces = TextEditingController();
  final _piecePrice = TextEditingController();
  final _strips = TextEditingController();
  final _stripPrice = TextEditingController();
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    for (final c in [_pieces, _piecePrice, _strips, _stripPrice]) {
      c.dispose();
    }
    super.dispose();
  }

  /// يقترح السعر من سعر العلبة، ويبقى قابلًا للتعديل.
  void _suggest(String count, TextEditingController price) => setState(() {
    final n = int.tryParse(count) ?? 0;
    price.text = n < 1
        ? ''
        : suggestPartPrice(
            Money(widget.stock.medicine.salePrice),
            n,
          ).toPlainString();
  });

  Future<void> _save() async {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await s.stock.splitBox(
        ctx,
        medicineId: widget.stock.medicine.id,
        pieces: int.tryParse(_pieces.text),
        piecePrice: Money.tryParse(_piecePrice.text),
        strips: int.tryParse(_strips.text),
        stripPrice: Money.tryParse(_stripPrice.text),
      );
      if (mounted) Navigator.pop(context, true);
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = userMessage(e);
        });
      }
    }
  }

  Widget _pair(
    String label,
    TextEditingController count,
    TextEditingController price,
    String priceLabel,
  ) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: Row(
      children: [
        Expanded(
          child: TextField(
            controller: count,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: InputDecoration(labelText: label),
            onChanged: (v) => _suggest(v, price),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: MoneyField(
            controller: price,
            label: priceLabel,
            required: false,
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final m = widget.stock;
    final n = int.tryParse(_pieces.text) ?? int.tryParse(_strips.text);
    final unit = _pieces.text.isEmpty ? 'شريط' : 'حبة';
    return AlertDialog(
      title: Text('تقسيم علبة ${m.medicine.tradeName}'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'سعر العلبة ${Money(m.medicine.salePrice).format()}. '
              'اترك الشريط أو الحبة فارغًا إن كنت لا تبيع به.',
            ),
            _pair('كم حبة بالعلبة؟', _pieces, _piecePrice, 'سعر الحبة'),
            _pair('كم شريط بالعلبة؟', _strips, _stripPrice, 'سعر الشريط'),
            if (n != null && n > 1)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  'المخزون: ${m.totalQty} علبة = ${m.totalQty * n} $unit',
                ),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context, false),
          child: const Text('إلغاء'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: const Text('حفظ'),
        ),
      ],
    );
  }
}
