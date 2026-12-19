import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../core/money.dart';
import '../../../core/sfx.dart';
import '../../../core/units.dart';
import '../../../data/db/database.dart';
import '../../../data/repo/medicines_repo.dart';
import '../../../data/repo/suppliers_repo.dart';
import '../../widgets/common.dart';
import '../barcode_scanner_screen.dart';

class MedicineFormScreen extends StatefulWidget {
  const MedicineFormScreen({super.key, this.existing});
  final Medicine? existing;

  @override
  State<MedicineFormScreen> createState() => _MedicineFormScreenState();
}

const _otherUnit = '\u0000other';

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
  late String? _unit = widget.existing?.unit;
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

  Future<void> _scan() async {
    final code = await scanBarcode(context, title: 'امسح باركود الصنف');
    if (code == null || !mounted) return;
    final s = AppScope.of(context);
    final other = await s.medicines.findByBarcode(code);
    if (!mounted) return;
    if (other != null && other.id != widget.existing?.id) {
      Sounds.instance.play(Sfx.error);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('هذا الباركود مسجل لصنف آخر: ${other.tradeName}'),
        ),
      );
      return;
    }
    setState(() => _barcode.text = code);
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
      unit: _unit,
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
              decoration: InputDecoration(
                labelText: 'الباركود',
                helperText: 'اضغط زر الكاميرا لمسح باركود العلبة',
                prefixIcon: const Icon(Icons.qr_code),
                suffixIcon: IconButton(
                  tooltip: 'مسح بالكاميرا',
                  icon: const Icon(Icons.photo_camera_outlined),
                  onPressed: _scan,
                ),
              ),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String?>(
              key: ValueKey(_unit),
              initialValue: _unit,
              decoration: const InputDecoration(
                labelText: 'نوع الوحدة',
                prefixIcon: Icon(Icons.medication_outlined),
              ),
              items: [
                const DropdownMenuItem(value: null, child: Text('—')),
                for (final u in {...medicineUnits, ?_unit})
                  DropdownMenuItem(value: u, child: Text(u)),
                const DropdownMenuItem(
                  value: _otherUnit,
                  child: Text('نوع آخر… (اكتبه)'),
                ),
              ],
              onChanged: (v) async {
                if (v != _otherUnit) {
                  setState(() => _unit = v);
                  return;
                }
                final typed = (await askText(
                  context,
                  title: 'نوع الوحدة',
                  label: 'مثال: علبة 3 أمبولات',
                  confirm: 'موافق',
                ))?.trim();
                if (!mounted) return;
                setState(
                  () =>
                      _unit = (typed == null || typed.isEmpty) ? _unit : typed,
                );
              },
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
