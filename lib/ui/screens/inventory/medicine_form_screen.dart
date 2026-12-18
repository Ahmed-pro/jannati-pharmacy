import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../core/money.dart';
import '../../../data/db/database.dart';
import '../../../data/repo/medicines_repo.dart';
import '../../../data/repo/suppliers_repo.dart';
import '../../widgets/common.dart';

class MedicineFormScreen extends StatefulWidget {
  const MedicineFormScreen({super.key, this.existing});
  final Medicine? existing;

  @override
  State<MedicineFormScreen> createState() => _MedicineFormScreenState();
}

class _MedicineFormScreenState extends State<MedicineFormScreen> {
  final _form = GlobalKey<FormState>();
  late final _trade = TextEditingController(text: widget.existing?.tradeName);
  late final _sci = TextEditingController(
    text: widget.existing?.scientificName,
  );
  late final _barcode = TextEditingController(text: widget.existing?.barcode);
  late final _maker = TextEditingController(
    text: widget.existing?.manufacturer,
  );
  late final _cost = TextEditingController(
    text: widget.existing == null
        ? ''
        : Money(widget.existing!.purchasePrice).toPlainString(),
  );
  late final _price = TextEditingController(
    text: widget.existing == null
        ? ''
        : Money(widget.existing!.salePrice).toPlainString(),
  );
  late final _min = TextEditingController(
    text: '${widget.existing?.minStock ?? 0}',
  );
  late bool _allowDiscount = widget.existing?.allowDiscount ?? true;
  late String? _supplierId = widget.existing?.supplierId;
  bool _saving = false;

  @override
  void dispose() {
    for (final c in [_trade, _sci, _barcode, _maker, _cost, _price, _min]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final input = MedicineInput(
      tradeName: _trade.text,
      scientificName: _sci.text,
      barcode: _barcode.text,
      manufacturer: _maker.text,
      supplierId: _supplierId,
      purchasePrice: Money.parse(_cost.text),
      salePrice: Money.parse(_price.text),
      minStock: int.parse(_min.text),
      allowDiscount: _allowDiscount,
    );
    if (input.salePrice < input.purchasePrice &&
        !await confirmDialog(
          context,
          title: 'سعر البيع أقل من الشراء',
          message: 'سعر البيع أقل من سعر الشراء. هل تريد المتابعة؟',
        )) {
      return;
    }
    setState(() => _saving = true);
    if (!mounted) return;
    final ok = await runGuarded(context, () async {
      final e = widget.existing;
      if (e == null) {
        await s.medicines.create(ctx, input);
      } else {
        await s.medicines.update(ctx, e.id, e.rev, input);
      }
    });
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) {
      showSuccess(context, 'تم الحفظ');
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.existing == null ? 'صنف جديد' : 'تعديل الصنف'),
      ),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            TextFormField(
              controller: _trade,
              decoration: const InputDecoration(labelText: 'الاسم التجاري *'),
              validator: (v) => (v ?? '').trim().isEmpty ? 'مطلوب' : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _sci,
              decoration: const InputDecoration(labelText: 'الاسم العلمي'),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _barcode,
              textDirection: TextDirection.ltr,
              decoration: const InputDecoration(
                labelText: 'الباركود',
                prefixIcon: Icon(Icons.qr_code),
              ),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _maker,
              decoration: const InputDecoration(labelText: 'الشركة المصنعة'),
            ),
            const SizedBox(height: 12),
            StreamBuilder<List<SupplierSummary>>(
              stream: s.suppliers.watchAll(),
              builder: (context, snap) {
                final list = snap.data ?? const [];
                return DropdownButtonFormField<String?>(
                  initialValue: list.any((x) => x.supplier.id == _supplierId)
                      ? _supplierId
                      : null,
                  decoration: const InputDecoration(
                    labelText: 'المورد المعتاد',
                  ),
                  items: [
                    const DropdownMenuItem(value: null, child: Text('—')),
                    for (final x in list)
                      DropdownMenuItem(
                        value: x.supplier.id,
                        child: Text(x.supplier.name),
                      ),
                  ],
                  onChanged: (v) => setState(() => _supplierId = v),
                );
              },
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: MoneyField(controller: _cost, label: 'سعر الشراء *'),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: MoneyField(controller: _price, label: 'سعر البيع *'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _min,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: const InputDecoration(
                labelText: 'الحد الأدنى للمخزون (للتنبيه)',
              ),
              validator: (v) =>
                  int.tryParse(v ?? '') == null ? 'أدخل رقمًا' : null,
            ),
            SwitchListTile(
              value: _allowDiscount,
              onChanged: (v) => setState(() => _allowDiscount = v),
              title: const Text('يسمح بالخصم على هذا الصنف'),
            ),
            const SizedBox(height: 16),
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
