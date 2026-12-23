import 'package:material_ui/material_ui.dart';

import '../../app_services.dart';
import '../../core/errors.dart';
import '../../core/money.dart';
import '../../core/permissions.dart';
import '../../data/repo/medicines_repo.dart';
import 'box_split_fields.dart';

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
  final _input = BoxSplitInput();
  final _form = GlobalKey<FormState>();
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    if (!_form.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await s.stock.splitBox(
        ctx,
        medicineId: widget.stock.medicine.id,
        pieces: _input.pieceCount,
        piecePrice: Money.tryParse(_input.piecePrice.text),
        strips: _input.stripCount,
        stripPrice: Money.tryParse(_input.stripPrice.text),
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

  @override
  Widget build(BuildContext context) {
    final m = widget.stock;
    final price = Money(m.medicine.salePrice);
    final showCost = can(SessionScope.of(context), Permission.viewCosts);
    return AlertDialog(
      title: Text('تقسيم علبة ${m.medicine.tradeName}'),
      content: Form(
        key: _form,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'سعر العلبة ${price.format()}. '
                'اترك الحبة فارغة إن كنت تبيع بالشريط فقط.',
              ),
              const SizedBox(height: 12),
              BoxSplitFields(
                input: _input,
                salePrice: price,
                purchasePrice: showCost
                    ? Money(m.medicine.purchasePrice)
                    : null,
                onChanged: () => setState(() {}),
              ),
              if (_input.splits)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    'المخزون: ${m.totalQty} علبة = '
                    '${m.totalQty * _input.factor} ${_input.baseName}',
                  ),
                ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
            ],
          ),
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
