import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../core/dates.dart';
import '../../../core/ids.dart';
import '../../../core/money.dart';
import '../../../core/units.dart';
import '../../../core/payment_methods.dart';
import '../../../data/db/database.dart';
import '../../../data/repo/medicines_repo.dart';
import '../../../data/repo/purchases_service.dart';
import '../../../data/repo/suppliers_repo.dart';
import '../../widgets/common.dart';
import '../../widgets/medicine_picker.dart';
import '../../widgets/method_picker.dart';
import '../../widgets/payer_dialog.dart';
import '../../../data/repo/price_tiers.dart';

class _Line {
  const _Line(
    this.medicine,
    this.inputs, {
    this.units,
    this.batches = const [],
    this.used = 0,
    this.locked = false,
  });
  final MedicineStock medicine;

  /// أسعار بيع كمية سطر محفوظ، أو null لأسعار بطاقة الصنف.
  final List<SaleUnit>? units;

  /// تشغيلات السطر في الفاتورة المحفوظة، وما خرج من كميته بعدها.
  final List<String> batches;
  final int used;

  /// قُسمت علبة الصنف بعد الفاتورة، فلا يُعدل السطر.
  final bool locked;

  _Line edited(List<PurchaseLineInput> next) => _Line(
    medicine,
    [for (final (i, l) in next.indexed) l.forBatch(batches.elementAtOrNull(i))],
    units: units,
    batches: batches,
    used: used,
  );

  /// سطر واحد عادةً، أو سطران إن لم ينقسم سعر العلبة على حباتها.
  final List<PurchaseLineInput> inputs;

  int get baseQty => inputs.fold(0, (s, l) => s + l.qty);
  Money get total => inputs.fold(const Money.zero(), (s, l) => s + l.total);
}

/// فاتورة محفوظة تُفتح للتعديل.
class PurchaseEdit {
  const PurchaseEdit({
    required this.summary,
    required this.lines,
    required this.payment,
  });
  final PurchaseSummary summary;
  final List<PurchaseEditLine> lines;
  final Payment? payment;
}

class PurchaseFormScreen extends StatefulWidget {
  const PurchaseFormScreen({super.key, this.supplierId, this.edit});
  final String? supplierId;

  /// null = فاتورة جديدة. وإلا يُعيد إغلاق الشاشة معرّف النسخة المعدّلة.
  final PurchaseEdit? edit;

  @override
  State<PurchaseFormScreen> createState() => _PurchaseFormScreenState();
}

class _PurchaseFormScreenState extends State<PurchaseFormScreen> {
  /// معرّف الفاتورة محجوز من فتح الشاشة (منع التكرار).
  final _draftId = newId();
  final _form = GlobalKey<FormState>();
  late final _old = widget.edit?.summary.invoice;
  late String? _supplierId = _old?.supplierId ?? widget.supplierId;
  late final _invNo = TextEditingController(text: _old?.supplierInvoiceNo);
  late final _date = TextEditingController(
    text: _old?.invoiceDate ?? todayLocal(),
  );
  late final _paid = TextEditingController(
    text: widget.edit?.summary.paid.toPlainString() ?? '0',
  );
  late String _method = widget.edit?.payment?.method ?? 'cash';
  late PayerInfo? _payer = _old?.note == null
      ? null
      : PayerInfo(name: _old!.note!);
  late final List<_Line> _lines = _savedLines();
  bool _saving = false;

  /// أسطر الفاتورة المحفوظة. سعر علبة لم ينقسم على حباتها محفوظ بسطرين
  /// الفرق بينهما أغورة، فيُعرضان سطرًا واحدًا كما أُدخل.
  List<_Line> _savedLines() {
    final out = <_Line>[];
    PurchaseEditLine? prev;
    for (final e in widget.edit?.lines ?? const <PurchaseEditLine>[]) {
      final input = PurchaseLineInput(
        medicineId: e.line.medicineId,
        batchNo: e.batch.batchNo,
        expiryInput: e.batch.expiryDate,
        qty: e.line.qty,
        unitCost: e.batch.unitCost,
        batchId: e.batch.batchId,
      );
      final pair =
          prev != null &&
          out.last.inputs.length == 1 &&
          prev.line.medicineId == e.line.medicineId &&
          prev.batch.batchNo == e.batch.batchNo &&
          prev.batch.expiryDate == e.batch.expiryDate &&
          e.line.unitCost - prev.line.unitCost == 1;
      final first = pair ? out.removeLast() : null;
      out.add(
        _Line(
          e.medicine,
          [...?first?.inputs, input],
          units: unitsOfBatch(e.medicine.medicine, e.batch),
          batches: [...?first?.batches, e.batch.batchId],
          used: (first?.used ?? 0) + e.used,
          locked: e.locked,
        ),
      );
      prev = e;
    }
    return out;
  }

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

  Future<void> _editLine(int i) async {
    final l = _lines[i];
    if (l.locked) {
      await showErrorDialog(
        context,
        '"${l.medicine.medicine.tradeName}" قُسمت علبته بعد هذه الفاتورة، '
        'فيبقى كما هو. صحّح كميته من شاشة الصنف',
      );
      return;
    }
    final input = await showModalBottomSheet<List<PurchaseLineInput>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _LineSheet(medicine: l.medicine, line: l),
    );
    if (input != null) setState(() => _lines[i] = l.edited(input));
  }

  void _removeLine(int i) {
    final l = _lines[i];
    final name = l.medicine.medicine.tradeName;
    if (l.locked || l.used > 0) {
      showErrorDialog(
        context,
        l.locked
            ? '"$name" قُسمت علبته بعد هذه الفاتورة، فلا يُحذف منها'
            : 'لا يمكن حذف "$name": خرج من كميته '
                  '${describeQty(l.used, l.medicine.medicine.saleUnits)} '
                  '(بيع أو تلف). عدّل الكمية بدل الحذف',
      );
      return;
    }
    setState(() => _lines.removeAt(i));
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
      title: _old == null ? 'ترحيل فاتورة الشراء' : 'حفظ التعديل',
      message:
          'الإجمالي: ${_total.format()}\n'
          'المدفوع: ${paid.format()}'
          '${paid.isPositive ? ' (${paymentMethodLabels[_method]})' : ''}\n'
          'المتبقي دين للمورد: ${remaining.format()}\n\n'
          '${_old == null ? 'تقدر تعدل الفاتورة أو تلغيها بعد الحفظ.' : 'ستتعدل كمية المخزون وحساب المورد والصندوق حسب الفاتورة الجديدة.'}',
      confirm: _old == null ? 'ترحيل' : 'حفظ',
    )) {
      return;
    }
    if (!mounted) return;
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    setState(() => _saving = true);
    final draft = PurchaseDraft(
      id: _draftId,
      supplierId: _supplierId!,
      supplierInvoiceNo: _invNo.text,
      invoiceDate: _date.text,
      lines: [for (final l in _lines) ...l.inputs],
      paidAmount: paid,
      paidMethod: _method,
      note: paid.isPositive ? _payer?.text : null,
    );
    final ok = await runGuarded(
      context,
      () => _old == null
          ? s.purchases.post(ctx, draft)
          : s.purchases.edit(ctx, _old.id, draft),
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) {
      showSuccess(
        context,
        _old == null
            ? 'تم ترحيل الفاتورة وإضافة الكميات للمخزون'
            : 'تم تعديل الفاتورة والمخزون',
      );
      Navigator.pop(context, _draftId);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(_old == null ? 'فاتورة شراء جديدة' : 'تعديل فاتورة الشراء'),
      ),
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
                          '${l.locked ? '${l.baseQty}' : describeQty(l.baseQty, l.medicine.medicine.saleUnits)} = ${l.total.format()}'
                          '${l.locked ? '\nقُسمت علبته بعد الفاتورة، يبقى كما هو' : ''}',
                        ),
                        isThreeLine: true,
                        onTap: () => _editLine(i),
                        leading: Icon(
                          l.locked ? Icons.lock_outline : Icons.edit_outlined,
                        ),
                        trailing: IconButton(
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () => _removeLine(i),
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
              label: Text(_old == null ? 'ترحيل الفاتورة' : 'حفظ التعديل'),
            ),
          ],
        ),
      ),
    );
  }
}

class _LineSheet extends StatefulWidget {
  const _LineSheet({required this.medicine, this.line});
  final MedicineStock medicine;

  /// سطر موجود يُعدل، أو null لسطر جديد.
  final _Line? line;

  @override
  State<_LineSheet> createState() => _LineSheetState();
}

class _LineSheetState extends State<_LineSheet> {
  final _form = GlobalKey<FormState>();
  late final _first = widget.line?.inputs.first;
  late final _batch = TextEditingController(text: _first?.batchNo);
  late final _expiry = TextEditingController(text: _first?.expiryInput);
  late final _qty = TextEditingController(
    text: _first == null ? '' : '${widget.line!.baseQty ~/ _unit.factor}',
  );
  late final _cost = TextEditingController(
    text: _first == null
        ? _costOf(_unit)
        : Money(
            widget.line!.total.agorot ~/ (widget.line!.baseQty ~/ _unit.factor),
          ).toPlainString(),
  );
  late final _sale = TextEditingController(
    text: _priceNow(_unit).toPlainString(),
  );

  /// أسعار الكمية قبل فتح النافذة: أي سعر غيرها يُحفظ سعرًا جديدًا.
  late final List<SaleUnit> _units =
      widget.line?.units ?? widget.medicine.medicine.saleUnits;

  /// سعر البيع المكتوب في السطر سابقًا، أو السعر الحالي.
  Money _priceNow(SaleUnit u) =>
      _first?.saleUnits
          ?.firstWhere((x) => x.name == u.name && x.factor == u.factor)
          .price ??
      u.price;

  /// الشراء غالبًا بالعلبة، فتُختار أكبر وحدة أولًا. والسطر الموجود بأكبر
  /// وحدة تنقسم عليها كميته ومبلغه بلا كسر.
  late SaleUnit _unit = _first == null
      ? _units.last
      : _units.lastWhere((u) {
          final n = widget.line!.baseQty ~/ u.factor;
          return widget.line!.baseQty % u.factor == 0 &&
              widget.line!.total.agorot % n == 0;
        }, orElse: () => _units.first);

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
                        // انتهت بعد شرائها: تبقى كما كانت في الفاتورة.
                        if (d.compareTo(todayLocal()) < 0 &&
                            d != parseExpiry(_first?.expiryInput ?? '')) {
                          return 'منتهٍ';
                        }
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
                    _sale.text = _priceNow(u).toPlainString();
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
                child: Text(_first == null ? 'إضافة' : 'حفظ'),
              ),
              const SizedBox(height: 16),
            ],
          ),
        ),
      ),
    );
  }
}
