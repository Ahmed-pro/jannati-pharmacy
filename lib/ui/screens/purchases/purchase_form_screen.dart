import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../core/dates.dart';
import '../../../core/ids.dart';
import '../../../core/money.dart';
import '../../../core/units.dart';
import '../../../data/db/database.dart';
import '../../../data/repo/medicines_repo.dart';
import '../../../data/repo/price_tiers.dart';
import '../../../data/repo/purchases_service.dart';
import '../../../data/repo/suppliers_repo.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/date_field.dart';
import '../../widgets/live.dart';
import '../../widgets/medicine_picker.dart';
import '../../widgets/method_picker.dart';
import '../suppliers/supplier_form_screen.dart';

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

/// كم دُفع الآن. «كلها» تتبع المجموع مهما تغيّرت الأصناف.
enum _Pay { all, part, none }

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
  late final _old = widget.edit?.summary;
  late String? _supplierId = _old?.invoice.supplierId ?? widget.supplierId;
  late final _invNo = TextEditingController(
    text: _old?.invoice.supplierInvoiceNo,
  );
  late String _date = _old?.invoice.invoiceDate ?? todayLocal();
  late _Pay _pay = _old == null || _old.paid.isZero
      ? _Pay.none
      : _old.remaining.isZero
      ? _Pay.all
      : _Pay.part;
  late final _part = TextEditingController(
    text: _pay == _Pay.part ? _old!.paid.toInput() : '',
  );
  late String _method = widget.edit?.payment?.method ?? 'cash';
  late final _note = TextEditingController(text: _old?.invoice.note);
  late final List<_Line> _lines = _savedLines();
  bool _saving = false;
  bool _noSupplier = false;
  String? _partError;

  @override
  void dispose() {
    for (final c in [_invNo, _part, _note]) {
      c.dispose();
    }
    super.dispose();
  }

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
        unitCost: e.batch.enteredCost,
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

  Future<List<PurchaseLineInput>?> _askLine(MedicineStock m, {_Line? line}) =>
      showSheet<List<PurchaseLineInput>>(
        context,
        title: m.medicine.tradeName,
        builder: (_) => _LineForm(medicine: m, line: line),
      );

  Future<void> _addLine() async {
    final m = await pickMedicine(context, title: 'أي دواء اشتريت؟');
    if (m == null || !mounted) return;
    final input = await _askLine(m);
    if (input != null) setState(() => _lines.add(_Line(m, input)));
  }

  Future<void> _editLine(int i) async {
    final l = _lines[i];
    if (l.locked) {
      await showErrorDialog(
        context,
        '"${l.medicine.medicine.tradeName}" قُسمت علبته بعد هذه الفاتورة، '
        'فلا تتغير كميته هنا. لتغييره احذفه من الفاتورة وأضفه من جديد '
        'بالوحدة الحالية',
      );
      return;
    }
    final input = await _askLine(l.medicine, line: l);
    if (input != null) setState(() => _lines[i] = l.edited(input));
  }

  void _removeLine(int i) {
    final l = _lines[i];
    final name = l.medicine.medicine.tradeName;
    if (!l.locked && l.used > 0) {
      showErrorDialog(
        context,
        'لا يمكن حذف "$name": خرج من كميته '
        '${describeQty(l.used, l.medicine.medicine.saleUnits)} '
        '(بيع أو تلف). عدّل الكمية بدل الحذف',
      );
      return;
    }
    setState(() => _lines.removeAt(i));
  }

  Future<void> _pickSupplier() async {
    final id = await showSheet<String>(
      context,
      title: 'المورد',
      builder: (sheet) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Live<List<SupplierSummary>>(
            watch: AppScope.of(context).suppliers.watchAll,
            builder: (context, list) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final x in list ?? const <SupplierSummary>[])
                  SheetOption(
                    title: x.supplier.name,
                    icon: x.supplier.id == _supplierId ? Icons.check : null,
                    onTap: () => Navigator.pop(sheet, x.supplier.id),
                  ),
              ],
            ),
          ),
          SheetOption(
            title: 'مورد جديد',
            icon: Icons.add,
            onTap: () => Navigator.of(sheet).push(
              MaterialPageRoute<void>(
                builder: (_) => const SupplierFormScreen(),
              ),
            ),
          ),
        ],
      ),
    );
    if (id == null) return;
    setState(() {
      _supplierId = id;
      _noSupplier = false;
    });
  }

  Future<void> _save() async {
    final part = Money.tryParse(_part.text);
    setState(() {
      _noSupplier = _supplierId == null;
      _partError = _pay != _Pay.part
          ? null
          : part == null || !part.isPositive
          ? 'اكتب كم دفعت الآن'
          : part > _total
          ? 'أكبر من مجموع الفاتورة، وهو ${_total.format()}'
          : null;
    });
    if (_noSupplier || _partError != null) return;
    if (_lines.isEmpty) {
      await showErrorDialog(context, 'أضف دواءً واحدًا على الأقل');
      return;
    }
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final draft = PurchaseDraft(
      id: _draftId,
      supplierId: _supplierId!,
      supplierInvoiceNo: _invNo.text,
      invoiceDate: _date,
      lines: [for (final l in _lines) ...l.inputs],
      paidAmount: switch (_pay) {
        _Pay.all => _total,
        _Pay.part => part!,
        _Pay.none => const Money.zero(),
      },
      paidMethod: _method,
      note: _note.text,
    );
    setState(() => _saving = true);
    final ok = await runGuarded(
      context,
      () => _old == null
          ? s.purchases.post(ctx, draft)
          : s.purchases.edit(ctx, _old.invoice.id, draft),
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (!ok) return;
    showSuccess(
      context,
      _old == null
          ? 'حُفظت الفاتورة وزادت الكميات في المخزون'
          : 'حُفظ التعديل، وتغيّر معه المخزون والحساب',
    );
    Navigator.pop(context, _draftId);
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final part = Money.tryParse(_part.text) ?? const Money.zero();
    final rest = switch (_pay) {
      _Pay.all => const Money.zero(),
      _Pay.part => _total - part,
      _Pay.none => _total,
    };
    return Scaffold(
      appBar: BoxBar(
        title: _old == null ? 'فاتورة شراء جديدة' : 'تعديل فاتورة الشراء',
      ),
      bottomNavigationBar: BottomAction(
        child: MoneyButton(
          label: _lines.isEmpty
              ? 'حفظ الفاتورة'
              : 'حفظ الفاتورة ${_total.format()}',
          busy: _saving,
          onPressed: _save,
        ),
      ),
      body: ListView(
        padding: pagePadding(context, top: 16),
        children: [
          Live<List<SupplierSummary>>(
            watch: () => s.suppliers.watchAll(includeArchived: true),
            builder: (context, list) => PickField(
              label: 'المورد *',
              text: list
                  ?.where((x) => x.supplier.id == _supplierId)
                  .firstOrNull
                  ?.supplier
                  .name,
              error: _noSupplier ? 'اختر المورد' : null,
              onTap: _pickSupplier,
            ),
          ),
          const SizedBox(height: 12),
          DateField(
            label: 'تاريخ الفاتورة',
            value: _date,
            last: DateTime.now(),
            onChanged: (d) => setState(() => _date = d),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _invNo,
            textDirection: TextDirection.ltr,
            textAlign: TextAlign.right,
            decoration: const InputDecoration(
              labelText: 'رقم فاتورة المورد (اختياري)',
            ),
          ),
          Shelf(
            title: _lines.isEmpty ? 'الأدوية' : 'الأدوية (${_lines.length})',
            children: [
              for (final (i, l) in _lines.indexed) _lineRow(i, l),
              Padding(
                padding: const EdgeInsets.all(12),
                child: OutlinedButton.icon(
                  onPressed: _addLine,
                  icon: const Icon(Icons.add),
                  label: const Text('إضافة دواء'),
                ),
              ),
            ],
          ),
          Shelf(
            title: 'الدفع',
            divided: false,
            padding: const EdgeInsets.all(16),
            children: [
              ChoiceRow<_Pay>(
                options: const {
                  _Pay.none: 'على الحساب',
                  _Pay.all: 'دفعتها كلها',
                  _Pay.part: 'دفعت جزءًا',
                },
                selected: _pay,
                onChanged: (v) => setState(() => _pay = v),
              ),
              if (_pay == _Pay.part) ...[
                const SizedBox(height: 14),
                TextField(
                  controller: _part,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  textDirection: TextDirection.ltr,
                  textAlign: TextAlign.right,
                  style: context.texts.titleMedium,
                  onChanged: (_) => setState(() => _partError = null),
                  decoration: InputDecoration(
                    labelText: 'كم دفعت الآن؟',
                    suffixText: '₪',
                    errorText: _partError,
                  ),
                ),
              ],
              if (_pay != _Pay.none) ...[
                const FieldLabel('دُفع من', top: 14),
                PaidFrom(
                  value: _method,
                  onChanged: (m) => setState(() => _method = m!),
                ),
              ],
              if (_lines.isNotEmpty && rest.isPositive) ...[
                const SizedBox(height: 10),
                InfoRow('يُسجل على حسابك للمورد', rest.format(), bold: true),
              ],
            ],
          ),
          const SizedBox(height: 18),
          TextField(
            controller: _note,
            decoration: const InputDecoration(labelText: 'ملاحظة (اختياري)'),
          ),
        ],
      ),
    );
  }

  Widget _lineRow(int i, _Line l) {
    final med = l.medicine.medicine;
    final qty = l.locked
        ? '${l.baseQty}'
        : describeQty(l.baseQty, med.saleUnits);
    return ListTile(
      title: Text(bidi(med.tradeName)),
      subtitle: Text(
        '$qty، ${l.total.format()}\n'
        '${batchText(l.inputs.first.batchNo, parseExpiry(l.inputs.first.expiryInput)!)}'
        '${l.locked ? '\nقُسمت علبته بعد الفاتورة. لتغييره احذفه وأضفه من جديد' : ''}',
      ),
      onTap: () => _editLine(i),
      trailing: IconButton(
        tooltip: 'حذف ${med.tradeName}',
        icon: const Icon(Icons.delete_outline),
        onPressed: () => _removeLine(i),
      ),
    );
  }
}

/// كمية دواء في الفاتورة: كم، وبكم، وصلاحيتها.
class _LineForm extends StatefulWidget {
  const _LineForm({required this.medicine, this.line});
  final MedicineStock medicine;

  /// سطر موجود يُعدل، أو null لسطر جديد.
  final _Line? line;

  @override
  State<_LineForm> createState() => _LineFormState();
}

class _LineFormState extends State<_LineForm> {
  final _form = GlobalKey<FormState>();
  late final _first = widget.line?.inputs.first;
  late final _saved = parseExpiry(_first?.expiryInput ?? '');
  late final _batch = TextEditingController(
    text: _first == null || _first.batchNo == unknownBatchNo
        ? ''
        : _first.batchNo,
  );
  late final _expiry = TextEditingController(
    text: _saved == null ? '' : expiryText(_saved),
  );
  late final _qty = TextEditingController(
    text: _first == null ? '' : '${widget.line!.baseQty ~/ _unit.factor}',
  );
  late final _cost = TextEditingController(
    text: _first == null
        ? _costOf(_unit)
        : Money(
            widget.line!.total.agorot ~/ (widget.line!.baseQty ~/ _unit.factor),
          ).toInput(),
  );
  late final _sale = TextEditingController(text: _priceNow(_unit).toInput());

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
      Money(widget.medicine.medicine.purchasePrice).times(u.factor).toInput();

  @override
  void dispose() {
    for (final c in [_batch, _expiry, _qty, _cost, _sale]) {
      c.dispose();
    }
    super.dispose();
  }

  void _done() {
    if (!_form.currentState!.validate()) return;
    final sale = Money.parse(_sale.text);
    final qty = int.parse(_qty.text);
    final no = _batch.text.trim();
    // المخزون بالوحدة الأساسية، والمجموع يبقى مطابقًا لفاتورة المورد
    // بالأغورة حتى لو لم ينقسم سعر العلبة على حباتها.
    Navigator.pop(context, [
      for (final (q, c) in splitCost(
        Money.parse(_cost.text).times(qty),
        qty * _unit.factor,
      ))
        PurchaseLineInput(
          medicineId: widget.medicine.medicine.id,
          batchNo: no.isEmpty ? unknownBatchNo : no,
          expiryInput: _expiry.text,
          qty: q,
          unitCost: c,
          saleUnits: sale == _unit.price
              ? null
              : repriceUnits(_units, _unit.name, sale),
        ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final of = _unit.name.isEmpty ? '' : ' (${_unit.name})';
    final cost = Money.tryParse(_cost.text);
    final qty = int.tryParse(_qty.text) ?? 0;
    final total = cost == null || qty <= 0 ? null : cost.times(qty);
    void refresh(String _) => setState(() {});
    return Form(
      key: _form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_units.length > 1) ...[
            ChoiceRow<SaleUnit>(
              options: {
                for (final u in _units.reversed)
                  u: u.factor == 1
                      ? u.name
                      : '${u.name} (${u.factor} ${_units.first.name})',
              },
              selected: _unit,
              onChanged: (u) => setState(() {
                _unit = u;
                _cost.text = _costOf(u);
                _sale.text = _priceNow(u).toInput();
              }),
            ),
            const SizedBox(height: 14),
          ],
          TextFormField(
            controller: _qty,
            autofocus: _first == null,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            style: context.texts.titleMedium,
            onChanged: refresh,
            decoration: InputDecoration(labelText: 'الكمية$of *'),
            validator: (v) =>
                (int.tryParse(v ?? '') ?? 0) <= 0 ? 'اكتب كم اشتريت' : null,
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: MoneyField(
                  controller: _cost,
                  label: 'سعر الشراء$of *',
                  onChanged: refresh,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: MoneyField(
                  controller: _sale,
                  label: 'سعر البيع$of *',
                  allowZero: false,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ExpiryField(controller: _expiry, saved: _saved),
          const SizedBox(height: 12),
          TextFormField(
            controller: _batch,
            textDirection: TextDirection.ltr,
            textAlign: TextAlign.right,
            decoration: const InputDecoration(
              labelText: 'رقم التشغيلة (اختياري)',
            ),
          ),
          const SizedBox(height: 18),
          FilledButton(
            onPressed: _done,
            child: Text(
              '${_first == null ? 'إضافة للفاتورة' : 'حفظ التعديل'}'
              '${total == null ? '' : ' ${total.format()}'}',
            ),
          ),
        ],
      ),
    );
  }
}
