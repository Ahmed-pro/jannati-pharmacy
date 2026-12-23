import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../core/dates.dart';
import '../../../core/ids.dart';
import '../../../core/money.dart';
import '../../../core/units.dart';
import '../../../core/payment_methods.dart';
import '../../../data/repo/medicines_repo.dart';
import '../../../data/repo/purchases_service.dart';
import '../../../data/repo/suppliers_repo.dart';
import '../../widgets/common.dart';
import '../../widgets/medicine_picker.dart';
import '../../widgets/method_picker.dart';
import '../../widgets/payer_dialog.dart';
import '../../../data/repo/price_tiers.dart';

class _Line {
  const _Line(this.medicine, this.inputs);
  final MedicineStock medicine;

  /// سطر واحد عادةً، أو سطران إن لم ينقسم سعر العلبة على حباتها.
  final List<PurchaseLineInput> inputs;

  int get baseQty => inputs.fold(0, (s, l) => s + l.qty);
  Money get total => inputs.fold(const Money.zero(), (s, l) => s + l.total);
}

class PurchaseFormScreen extends StatefulWidget {
  const PurchaseFormScreen({super.key, this.supplierId});
  final String? supplierId;

  @override
  State<PurchaseFormScreen> createState() => _PurchaseFormScreenState();
}

class _PurchaseFormScreenState extends State<PurchaseFormScreen> {
  /// معرّف الفاتورة محجوز من فتح الشاشة (منع التكرار).
  final _draftId = newId();
  final _form = GlobalKey<FormState>();
  late String? _supplierId = widget.supplierId;
  final _invNo = TextEditingController();
  final _date = TextEditingController(text: todayLocal());
  final _paid = TextEditingController(text: '0');
  String _method = 'cash';
  PayerInfo? _payer;
  final _lines = <_Line>[];
  bool _saving = false;

  Money get _total => _lines.fold(const Money.zero(), (s, l) => s + l.total);

  Future<void> _addLine() async {
    final m = await pickMedicine(context);
    if (m == null || !mounted) return;
    final input = await showModalBottomSheet<List<PurchaseLineInput>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _LineSheet(medicine: m),
    );
    if (input != null) setState(() => _lines.add(_Line(m, input)));
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    if (_supplierId == null) {
      await showErrorDialog(context, 'اختر المورد');
      return;
    }
    if (_lines.isEmpty) {
      await showErrorDialog(context, 'أضف صنفًا واحدًا على الأقل');
      return;
    }
    final paid = Money.parse(_paid.text);
    final remaining = _total - paid;
    if (!await confirmDialog(
      context,
      title: 'ترحيل فاتورة الشراء',
      message:
          'الإجمالي: ${_total.format()}\n'
          'المدفوع: ${paid.format()}'
          '${paid.isPositive ? ' (${paymentMethodLabels[_method]})' : ''}\n'
          'المتبقي دين للمورد: ${remaining.format()}\n\n'
          'بعد الترحيل لا يمكن تعديل الفاتورة، ويمكن إلغاؤها بقيد موثق.',
      confirm: 'ترحيل',
    )) {
      return;
    }
    if (!mounted) return;
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    setState(() => _saving = true);
    final ok = await runGuarded(
      context,
      () => s.purchases.post(
        ctx,
        PurchaseDraft(
          id: _draftId,
          supplierId: _supplierId!,
          supplierInvoiceNo: _invNo.text,
          invoiceDate: _date.text,
          lines: [for (final l in _lines) ...l.inputs],
          paidAmount: paid,
          paidMethod: _method,
          note: paid.isPositive ? _payer?.text : null,
        ),
      ),
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) {
      showSuccess(context, 'تم ترحيل الفاتورة وإضافة الكميات للمخزون');
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('فاتورة شراء جديدة')),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            StreamBuilder<List<SupplierSummary>>(
              stream: s.suppliers.watchAll(),
              builder: (context, snap) {
                final list = snap.data ?? const <SupplierSummary>[];
                return DropdownButtonFormField<String>(
                  initialValue: list.any((x) => x.supplier.id == _supplierId)
                      ? _supplierId
                      : null,
                  decoration: const InputDecoration(labelText: 'المورد *'),
                  items: [
                    for (final x in list)
                      DropdownMenuItem(
                        value: x.supplier.id,
                        child: Text(x.supplier.name),
                      ),
                  ],
                  onChanged: (v) => setState(() => _supplierId = v),
                  validator: (v) => v == null ? 'اختر المورد' : null,
                );
              },
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _invNo,
                    textDirection: TextDirection.ltr,
                    decoration: const InputDecoration(
                      labelText: 'رقم فاتورة المورد',
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextFormField(
                    controller: _date,
                    textDirection: TextDirection.ltr,
                    decoration: const InputDecoration(labelText: 'التاريخ *'),
                    validator: (v) =>
                        parseExpiry(v ?? '') == null ? 'تاريخ غير صحيح' : null,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Text(
                  'الأصناف (${_lines.length})',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const Spacer(),
                TextButton.icon(
                  onPressed: _addLine,
                  icon: const Icon(Icons.add),
                  label: const Text('إضافة صنف'),
                ),
              ],
            ),
            if (_lines.isEmpty)
              const Card(child: ListTile(title: Text('لم تُضف أصناف بعد')))
            else
              Card(
                child: Column(
                  children: [
                    for (final (i, l) in _lines.indexed)
                      ListTile(
                        title: Text(l.medicine.medicine.tradeName),
                        subtitle: Text(
                          'تشغيلة ${l.inputs.first.batchNo} • صلاحية ${parseExpiry(l.inputs.first.expiryInput)}\n'
                          '${describeQty(l.baseQty, l.medicine.medicine.saleUnits)} = ${l.total.format()}',
                        ),
                        isThreeLine: true,
                        trailing: IconButton(
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () => setState(() => _lines.removeAt(i)),
                        ),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: 16),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    InfoRow('الإجمالي', _total.format(), bold: true),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: MoneyField(
                            controller: _paid,
                            label: 'المدفوع الآن',
                            onChanged: (_) => setState(() {}),
                          ),
                        ),
                        const SizedBox(width: 8),
                        TextButton(
                          onPressed: () => setState(
                            () => _paid.text = _total.toPlainString(),
                          ),
                          child: const Text('دفع كامل'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    MethodPicker(
                      methods: paidMethods,
                      selected: _method,
                      onChanged: (m) => setState(() => _method = m),
                      payer: _payer,
                      onPayer: (p) => setState(() => _payer = p),
                    ),
                    const SizedBox(height: 8),
                    Builder(
                      builder: (context) {
                        final paid = Money.tryParse(_paid.text);
                        if (paid == null) return const SizedBox.shrink();
                        final rem = _total - paid;
                        return InfoRow(
                          rem.isNegative
                              ? 'المدفوع أكبر من الإجمالي'
                              : 'المتبقي (دين للمورد)',
                          rem.format(),
                          color: rem.isNegative
                              ? Theme.of(context).colorScheme.error
                              : null,
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _saving ? null : _save,
              icon: const Icon(Icons.check),
              label: const Text('ترحيل الفاتورة'),
            ),
          ],
        ),
      ),
    );
  }
}

class _LineSheet extends StatefulWidget {
  const _LineSheet({required this.medicine});
  final MedicineStock medicine;

  @override
  State<_LineSheet> createState() => _LineSheetState();
}

class _LineSheetState extends State<_LineSheet> {
  final _form = GlobalKey<FormState>();
  final _batch = TextEditingController();
  final _expiry = TextEditingController();
  final _qty = TextEditingController();
  late final _cost = TextEditingController(text: _costOf(_unit));
  late final _sale = TextEditingController(text: _unit.price.toPlainString());
  late final List<SaleUnit> _units = widget.medicine.medicine.saleUnits;

  /// الشراء غالبًا بالعلبة، فتُختار أكبر وحدة أولًا.
  late SaleUnit _unit = _units.last;

  String _costOf(SaleUnit u) =>
      Money(widget.medicine.medicine.purchasePrice)
          .times(u.factor)
          .toPlainString();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.viewInsetsOf(context).bottom,
        left: 16,
        right: 16,
        top: 16,
      ),
      child: Form(
        key: _form,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                widget.medicine.medicine.tradeName,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _batch,
                      autofocus: true,
                      textDirection: TextDirection.ltr,
                      decoration: const InputDecoration(
                        labelText: 'رقم التشغيلة *',
                      ),
                      validator: (v) =>
                          (v ?? '').trim().isEmpty ? 'مطلوب' : null,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextFormField(
                      controller: _expiry,
                      textDirection: TextDirection.ltr,
                      decoration: const InputDecoration(
                        labelText: 'الصلاحية *',
                        hintText: '03/2027',
                      ),
                      validator: (v) {
                        final d = parseExpiry(v ?? '');
                        if (d == null) return 'غير صحيح';
                        if (d.compareTo(todayLocal()) < 0) return 'منتهٍ';
                        return null;
                      },
                    ),
                  ),
                ],
              ),
              if (_units.length > 1) ...[
                const SizedBox(height: 12),
                DropdownButtonFormField<SaleUnit>(
                  initialValue: _unit,
                  decoration: const InputDecoration(labelText: 'الشراء بوحدة'),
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
                    _unit = u!;
                    _cost.text = _costOf(u);
                    _sale.text = u.price.toPlainString();
                  }),
                ),
              ],
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _qty,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      decoration: const InputDecoration(labelText: 'الكمية *'),
                      validator: (v) => (int.tryParse(v ?? '') ?? 0) <= 0
                          ? 'غير صحيحة'
                          : null,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: MoneyField(
                      controller: _cost,
                      label: 'تكلفة الوحدة الصافية *',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              MoneyField(
                controller: _sale,
                label: _unit.name.isEmpty
                    ? 'سعر البيع'
                    : 'سعر البيع (${_unit.name})',
                allowZero: false,
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () {
                  if (!_form.currentState!.validate()) return;
                  final sale = Money.parse(_sale.text);
                  final qty = int.parse(_qty.text);
                  // المخزون بالوحدة الأساسية، والمجموع يبقى مطابقًا لفاتورة
                  // المورد بالأغورة حتى لو لم ينقسم سعر العلبة على حباتها.
                  Navigator.pop(context, [
                    for (final (q, c) in splitCost(
                      Money.parse(_cost.text).times(qty),
                      qty * _unit.factor,
                    ))
                      PurchaseLineInput(
                        medicineId: widget.medicine.medicine.id,
                        batchNo: _batch.text.trim(),
                        expiryInput: _expiry.text,
                        qty: q,
                        unitCost: c,
                        saleUnits: sale == _unit.price
                            ? null
                            : repriceUnits(_units, _unit.name, sale),
                      ),
                  ]);
                },
                child: const Text('إضافة'),
              ),
              const SizedBox(height: 16),
            ],
          ),
        ),
      ),
    );
  }
}
