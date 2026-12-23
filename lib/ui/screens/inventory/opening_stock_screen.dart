import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../core/dates.dart';
import '../../../core/money.dart';
import '../../../core/units.dart';
import '../../../data/db/database.dart';
import '../../../data/repo/medicines_repo.dart';
import '../../../data/repo/price_tiers.dart';
import '../../widgets/common.dart';

/// إدخال كمية موجودة فعلًا في الصيدلية (عند بدء استخدام التطبيق).
/// الكميات الجديدة من الموردين تُدخل عبر فاتورة شراء.
class OpeningStockScreen extends StatefulWidget {
  const OpeningStockScreen({super.key, required this.medicine});
  final Medicine medicine;

  @override
  State<OpeningStockScreen> createState() => _OpeningStockScreenState();
}

class _OpeningStockScreenState extends State<OpeningStockScreen> {
  final _form = GlobalKey<FormState>();
  final _batch = TextEditingController();
  final _expiry = TextEditingController();
  final _qty = TextEditingController();
  late final List<SaleUnit> _units = widget.medicine.saleUnits;

  /// الكمية والسعران بهذه الوحدة. العلبة أولًا، والمخزون يُحسب بالأصغر.
  late SaleUnit _pick = _units.last;
  late final _cost = TextEditingController(text: _costOf(_pick));
  late final _sale = TextEditingController(text: _pick.price.toPlainString());
  bool _saving = false;

  String get _unit => _pick.name.isEmpty ? 'الوحدة' : _pick.name;
  String _costOf(SaleUnit u) =>
      Money(widget.medicine.purchasePrice).times(u.factor).toPlainString();

  @override
  void dispose() {
    for (final c in [_batch, _expiry, _qty, _cost, _sale]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final f = _pick.factor;
    final cost = Money.parse(_cost.text);
    final sale = Money.parse(_sale.text);
    setState(() => _saving = true);
    final ok = await runGuarded(
      context,
      () => s.stock.addOpeningStock(
        ctx,
        medicineId: widget.medicine.id,
        batchNo: _batch.text,
        expiryInput: _expiry.text,
        qty: int.parse(_qty.text) * f,
        unitCost: Money((cost.agorot * 2 + f) ~/ (f * 2)),
        saleUnits: sale == _pick.price
            ? null
            : repriceUnits(_units, _pick.name, sale),
      ),
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) {
      showSuccess(context, 'تم إدخال الرصيد');
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('رصيد افتتاحي – ${widget.medicine.tradeName}'),
      ),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text(
              'للكميات الموجودة حاليًا في الصيدلية. البضاعة الجديدة من '
              'المورد تُدخل عبر فاتورة شراء.',
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _batch,
              textDirection: TextDirection.ltr,
              decoration: const InputDecoration(
                labelText: 'رقم التشغيلة (Batch) *',
              ),
              validator: (v) => (v ?? '').trim().isEmpty ? 'مطلوب' : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _expiry,
              textDirection: TextDirection.ltr,
              keyboardType: TextInputType.datetime,
              decoration: const InputDecoration(
                labelText: 'تاريخ الانتهاء *',
                hintText: '03/2027',
              ),
              validator: (v) {
                final d = parseExpiry(v ?? '');
                if (d == null) return 'تاريخ غير صحيح. مثال: 03/2027';
                if (d.compareTo(todayLocal()) < 0) return 'هذا التاريخ منتهٍ';
                return null;
              },
            ),
            const SizedBox(height: 12),
            if (_units.length > 1) ...[
              DropdownButtonFormField<SaleUnit>(
                initialValue: _pick,
                decoration: const InputDecoration(labelText: 'الكمية بوحدة'),
                items: [
                  for (final u in _units)
                    DropdownMenuItem(
                      value: u,
                      child: Text(
                        u.factor == 1
                            ? u.name
                            : '${u.name} (${u.factor} ${_units.first.name})',
                      ),
                    ),
                ],
                onChanged: (u) => setState(() {
                  _pick = u!;
                  _cost.text = _costOf(u);
                  _sale.text = u.price.toPlainString();
                }),
              ),
              const SizedBox(height: 12),
            ],
            TextFormField(
              controller: _qty,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: InputDecoration(
                labelText: widget.medicine.unit == null
                    ? 'الكمية *'
                    : 'الكمية بوحدة ($_unit) *',
              ),
              validator: (v) =>
                  (int.tryParse(v ?? '') ?? 0) <= 0 ? 'أدخل كمية صحيحة' : null,
            ),
            const SizedBox(height: 12),
            MoneyField(
              controller: _cost,
              label: widget.medicine.unit == null
                  ? 'تكلفة الوحدة *'
                  : 'تكلفة الواحدة ($_unit) *',
            ),
            const SizedBox(height: 12),
            MoneyField(
              controller: _sale,
              label: widget.medicine.unit == null
                  ? 'سعر البيع *'
                  : 'سعر البيع ($_unit) *',
              allowZero: false,
            ),
            const SizedBox(height: 24),
            FilledButton(
              onPressed: _saving ? null : _save,
              child: const Text('حفظ'),
            ),
          ],
        ),
      ),
    );
  }
}
