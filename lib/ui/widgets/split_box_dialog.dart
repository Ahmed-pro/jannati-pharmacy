import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app_services.dart';
import '../../core/errors.dart';
import '../../core/money.dart';
import '../../core/permissions.dart';
import '../../core/units.dart';
import '../../data/db/database.dart';
import '../../data/repo/medicines_repo.dart';
import 'box_split_fields.dart';

/// يسأل: كم حبة وكم شريط في العلبة وبكم؟ ثم يقسم الصنف ومخزونه.
/// صنف مقسّم من قبل: يعرض تقسيمه الحالي ليُغيّر، والكمية بعد التحويل.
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

  Medicine get _m => widget.stock.medicine;
  bool get _again => _m.canResplitBox;
  int get _from => _again ? _m.splitBoxUnit!.factor : 1;
  Money get _boxPrice => _again ? _m.splitBoxUnit!.price : Money(_m.salePrice);

  /// كمية كل تشغيلة بعد إعادة التقسيم، يعدلها المستخدم إن لم تطابق الرف.
  List<BatchStock> _batches = const [];
  final _qty = <String, TextEditingController>{};
  final _qtyEdited = <String>{};

  @override
  void initState() {
    super.initState();
    if (!_again) return;
    _input
      ..pieceName = _m.pieceName
      ..load(_m.saleUnits, _from);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final list = await AppScope.of(context).medicines.batches(_m.id);
      if (!mounted) return;
      setState(() {
        _batches = [
          for (final b in list)
            if (b.qty > 0) b,
        ];
        for (final b in _batches) {
          _qty[b.batchId] = TextEditingController();
        }
        _fillQty();
      });
    });
  }

  void _fillQty() {
    for (final b in _batches) {
      if (_qtyEdited.contains(b.batchId)) continue;
      _qty[b.batchId]!.text = _input.splits
          ? '${resplitQty(b.qty, _from, _input.factor, sameBase: _input.baseName == _m.unit)}'
          : '';
    }
  }

  /// تغيّر العدد: تُحسب الكميات من جديد.
  void _changed() => setState(() {
    if (!_again) return;
    if (_input.factor != _lastFactor || _input.baseName != _lastBase) {
      _lastFactor = _input.factor;
      _lastBase = _input.baseName;
      _qtyEdited.clear();
      _fillQty();
    }
  });
  late int _lastFactor = _from;
  late String _lastBase = _m.unit ?? '';

  @override
  void dispose() {
    _input.dispose();
    for (final c in _qty.values) {
      c.dispose();
    }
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
      final piece = Money.tryParse(_input.piecePrice.text);
      final strip = Money.tryParse(_input.stripPrice.text);
      if (_again) {
        await s.stock.resplitBox(
          ctx,
          medicineId: _m.id,
          pieces: _input.pieceCount,
          piecePrice: piece,
          strips: _input.stripCount,
          stripPrice: strip,
          counted: {
            for (final e in _qty.entries) e.key: int.parse(e.value.text),
          },
        );
      } else {
        await s.stock.splitBox(
          ctx,
          medicineId: _m.id,
          pieces: _input.pieceCount,
          piecePrice: piece,
          strips: _input.stripCount,
          stripPrice: strip,
        );
      }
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
    final price = _boxPrice;
    final showCost = can(
      SessionScope.of(context),
      Permission.viewPurchasePrice,
    );
    return AlertDialog(
      title: Text(
        '${_again ? 'إعادة تقسيم' : 'تقسيم'} علبة ${m.medicine.tradeName}',
      ),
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
                purchasePrice: showCost ? _m.costOf(_from) : null,
                onChanged: _changed,
              ),
              if (_again && _input.splits && _batches.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text(
                  'الكمية بعد التقسيم (${_input.baseName})',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const Text('محسوبة لحالها. عدّلها إن كان على الرف غيرها.'),
                for (final b in _batches)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: TextFormField(
                      controller: _qty[b.batchId],
                      keyboardType: TextInputType.number,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(7),
                      ],
                      validator: (v) =>
                          int.tryParse(v ?? '') == null ? 'اكتب الكمية' : null,
                      onChanged: (_) => _qtyEdited.add(b.batchId),
                      decoration: InputDecoration(
                        labelText: 'صلاحية ${b.expiryDate}',
                        helperText: 'كانت ${describeQty(b.qty, _m.saleUnits)}',
                      ),
                    ),
                  ),
              ],
              if (!_again && _input.splits)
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
