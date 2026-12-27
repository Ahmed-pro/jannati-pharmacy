import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../core/money.dart';
import '../../../core/sfx.dart';
import '../../../core/units.dart';
import '../../../data/db/database.dart';
import '../../../data/repo/medicines_repo.dart';
import '../../../data/repo/suppliers_repo.dart';
import '../../widgets/box_split_fields.dart';
import '../../widgets/common.dart';
import '../barcode_scanner_screen.dart';

class MedicineFormScreen extends StatefulWidget {
  const MedicineFormScreen({super.key, this.existing});
  final Medicine? existing;

  @override
  State<MedicineFormScreen> createState() => _MedicineFormScreenState();
}

class _PackRow {
  _PackRow(this.name, String qty, String price)
    : qty = TextEditingController(text: qty),
      price = TextEditingController(text: price);
  String name;
  final TextEditingController qty;
  final TextEditingController price;

  void dispose() {
    qty.dispose();
    price.dispose();
  }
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
        : widget.existing!.costOf(_from).toPlainString(),
  );
  late final _price = TextEditingController(
    text: widget.existing == null
        ? ''
        : (_resplit
                  ? widget.existing!.splitBoxUnit!.price
                  : Money(widget.existing!.salePrice))
              .toPlainString(),
  );
  late final _min = TextEditingController(
    text: '${(widget.existing?.minStock ?? 0) ~/ (_minInBoxes ? _from : 1)}',
  );

  /// صنف مقسّم من علبة: يُعدل بنفس خانات الصنف الجديد (سعر العلبة، كم
  /// شريط، كم حبة) بدل أرقام الوحدة الصغيرة.
  late final bool _resplit = widget.existing?.canResplitBox ?? false;

  /// كم وحدة صغيرة في العلبة قبل التعديل.
  late final int _from = _resplit ? widget.existing!.splitBoxUnit!.factor : 1;
  late final bool _minInBoxes = (widget.existing?.minStock ?? 0) % _from == 0;

  /// صنف جديد يُدخل بسعر العلبة غالبًا، فيُسأل كم شريط وحبة فيها.
  late String? _unit = widget.existing == null || _resplit
      ? 'علبة'
      : widget.existing!.unit;
  final _box = BoxSplitInput();
  bool get _asksSplit =>
      _unit == 'علبة' &&
      (widget.existing == null || _resplit || widget.existing!.canSplitBox);
  late bool _allowDiscount = widget.existing?.allowDiscount ?? true;
  late String? _supplierId = widget.existing?.supplierId;
  late final List<_PackRow> _packs = [
    if (!_resplit)
      for (final p in decodePackUnits(widget.existing?.packUnits))
        _PackRow(p.name, '${p.factor}', p.price.toPlainString()),
  ];
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    if (!_resplit) return;
    _box
      ..pieceName = widget.existing!.pieceName
      ..load(widget.existing!.saleUnits, _from);
  }

  /// تغيّر عدد الشرائط أو الحبات، فالمخزون يتحول معه. يعرض النتيجة أولًا.
  Future<bool> _confirmConversion(Medicine old, List<SaleUnit> units) async {
    final factor = units.last.factor;
    final batches = await AppScope.of(context).medicines.batches(old.id);
    if (!mounted) return false;
    var before = 0;
    var after = 0;
    for (final b in batches.where((b) => b.qty > 0)) {
      before += b.qty;
      after += resplitQty(
        b.qty,
        _from,
        factor,
        sameBase: _resplit && units.first.name == old.unit,
      );
    }
    if (before == 0) return true;
    return confirmDialog(
      context,
      title: 'تحويل الكمية',
      message:
          'الموجود ${describeQty(before, old.saleUnits)} '
          'يصير ${describeQty(after, units)} (${units.last.name} = '
          '$factor ${units.first.name}).\n'
          'إن كان على الرف غير هيك، صححه بعدها من زر «تعديل الكمية».',
      confirm: 'حفظ',
    );
  }

  @override
  void dispose() {
    for (final c in [_trade, _sci, _barcode, _maker, _cost, _price, _min]) {
      c.dispose();
    }
    for (final p in _packs) {
      p.dispose();
    }
    _box.dispose();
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
    final cost = Money.parse(_cost.text);
    final price = Money.parse(_price.text);
    final split = _asksSplit && _box.splits;
    final factor = split ? _box.factor : 1;
    final units = split ? _box.units(price) : const <SaleUnit>[];
    final old = widget.existing;
    if (_resplit && !split) {
      await showErrorDialog(context, 'اكتب كم شريط بالعلبة أو كم حبة بالشريط');
      return;
    }
    // هل تغيّر العدد أو نوع الوحدات، لا الأسعار فقط؟
    String shape(List<SaleUnit> l) =>
        l.map((u) => '${u.name}${u.factor}').join('|');
    final converts =
        split && old != null && shape(units) != shape(old.saleUnits);
    final min = int.parse(_min.text);
    final input = MedicineInput(
      tradeName: _trade.text,
      scientificName: _sci.text,
      barcode: _barcode.text,
      manufacturer: _maker.text,
      unit: split ? units.first.name : _unit,
      packs: [
        ...units.skip(1),
        for (final p in _packs)
          SaleUnit(
            name: p.name,
            factor: int.parse(p.qty.text),
            price: Money.parse(p.price.text),
          ),
      ],
      supplierId: _supplierId,
      // السعران للعلبة: يُحفظان للوحدة الأصغر، وسعر العلبة يبقى كما كُتب.
      purchasePrice: old != null && !converts && cost == old.costOf(factor)
          ? Money(old.purchasePrice)
          : Money((cost.agorot * 2 + factor) ~/ (factor * 2)),
      salePrice: split ? units.first.price : price,
      minStock: _minInBoxes
          ? min * factor
          : (min * factor * 2 + _from) ~/ (_from * 2),
      allowDiscount: _allowDiscount,
    );
    if (price < cost &&
        !await confirmDialog(
          context,
          title: 'سعر البيع أقل من الشراء',
          message: 'سعر البيع أقل من سعر الشراء. هل تريد المتابعة؟',
        )) {
      return;
    }
    if (!mounted) return;
    if (converts && !await _confirmConversion(old, units)) return;
    if (!mounted) return;
    if (old != null &&
        !_resplit &&
        old.splitBoxUnit != null &&
        (old.unit != input.unit ||
            input.packs.where((u) => u.name == 'علبة').firstOrNull?.factor !=
                old.splitBoxUnit!.factor) &&
        (await s.medicines.stockOf(old.id)).totalQty != 0) {
      if (!mounted ||
          !await confirmDialog(
            context,
            title: 'الكمية لن تتغير',
            message:
                'غيّرت عدد الوحدات في العلبة، والمخزون سيبقى بالعدد القديم. '
                'ليتحول لحاله ارجع واستعمل زر «إعادة التقسيم» من صفحة الصنف. '
                'هل تريد الحفظ رغم ذلك؟',
            confirm: 'حفظ رغم ذلك',
          )) {
        return;
      }
    }
    if (!mounted) return;
    setState(() => _saving = true);
    final ok = await runGuarded(context, () async {
      if (old == null) {
        await s.medicines.create(ctx, input);
      } else if (converts) {
        await s.stock.updateWithSplit(
          ctx,
          old,
          input,
          pieces: _box.pieceCount,
          strips: _box.stripCount,
        );
      } else {
        await s.medicines.update(ctx, old.id, old.rev, input);
      }
    });
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) {
      showSuccess(context, 'تم الحفظ');
      Navigator.pop(context);
    }
  }

  /// يوزع سعر أكبر وحدة على الشريط والحبة.
  void _spreadPrice() {
    final rows = _packs.where((p) => (int.tryParse(p.qty.text) ?? 0) > 1);
    if (rows.isEmpty) return;
    final box = rows.reduce(
      (a, b) => int.parse(b.qty.text) > int.parse(a.qty.text) ? b : a,
    );
    final price = Money.tryParse(box.price.text);
    if (price == null || !price.isPositive) return;
    final n = int.parse(box.qty.text);
    setState(() {
      _price.text = suggestPartPrice(price, n).toPlainString();
      for (final p in rows.where((p) => p != box)) {
        final q = int.parse(p.qty.text);
        if (n % q == 0) {
          p.price.text = suggestPartPrice(price, n ~/ q).toPlainString();
        }
      }
    });
  }

  Widget _packRow(_PackRow p) => Padding(
    key: ObjectKey(p),
    padding: const EdgeInsets.only(top: 12),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          flex: 4,
          child: DropdownButtonFormField<String>(
            initialValue: p.name,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'الوحدة'),
            items: [
              for (final u in {...medicineUnits, p.name})
                DropdownMenuItem(value: u, child: Text(u)),
            ],
            onChanged: (v) => p.name = v!,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          flex: 3,
          child: TextFormField(
            controller: p.qty,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: InputDecoration(labelText: 'كم $_unit؟'),
            validator: (v) =>
                (int.tryParse(v ?? '') ?? 0) < 2 ? 'أكبر من 1' : null,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          flex: 3,
          child: MoneyField(controller: p.price, label: 'سعر البيع'),
        ),
        IconButton(
          tooltip: 'حذف الوحدة',
          icon: const Icon(Icons.delete_outline),
          onPressed: () => setState(() => _packs.remove(p)),
        ),
      ],
    ),
  );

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
              isExpanded: true,
              decoration: InputDecoration(
                labelText: _asksSplit
                    ? 'نوع الوحدة'
                    : 'نوع الوحدة (أصغر وحدة تبيعها)',
                prefixIcon: const Icon(Icons.medication_outlined),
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
              onChanged: _resplit
                  ? null
                  : (v) async {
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
                        () => _unit = (typed == null || typed.isEmpty)
                            ? _unit
                            : typed,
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
                  child: MoneyField(
                    controller: _cost,
                    label: _asksSplit ? 'شراء العلبة *' : 'سعر الشراء *',
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: MoneyField(
                    controller: _price,
                    label: _asksSplit ? 'بيع العلبة *' : 'سعر البيع *',
                    onChanged: (v) =>
                        setState(() => _box.recalc(Money.tryParse(v))),
                  ),
                ),
              ],
            ),
            if (_asksSplit) ...[
              const SizedBox(height: 12),
              BoxSplitFields(
                input: _box,
                salePrice: Money.tryParse(_price.text),
                purchasePrice: Money.tryParse(_cost.text),
                onChanged: () => setState(() {}),
              ),
              if (widget.existing != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    'كل الأسعار من سعر العلبة، وتغيير سعر البيع هنا يسري على '
                    'كل الكمية الموجودة.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
            ] else if (_unit != null) ...[
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  'السعران والكمية والحد الأدنى لكل «$_unit». '
                  'تغيير سعر البيع هنا يسري على كل الكمية الموجودة.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              for (final p in _packs) _packRow(p),
              if (_packs.isNotEmpty)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton.icon(
                    onPressed: _spreadPrice,
                    icon: const Icon(Icons.calculate_outlined),
                    label: const Text('احسب الأسعار الأصغر من سعر العلبة'),
                  ),
                ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  onPressed: () => setState(
                    () => _packs.add(
                      _PackRow(
                        ['شريط', 'علبة'].firstWhere(
                          (u) => u != _unit && _packs.every((p) => p.name != u),
                          orElse: () => 'علبة',
                        ),
                        '',
                        '',
                      ),
                    ),
                  ),
                  icon: const Icon(Icons.add),
                  label: const Text('إضافة وحدة بيع أكبر (شريط، علبة)'),
                ),
              ),
            ],
            const SizedBox(height: 12),
            TextFormField(
              controller: _min,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: InputDecoration(
                labelText: _asksSplit
                    ? 'الحد الأدنى للمخزون '
                          '${_minInBoxes ? 'بالعلبة' : 'بال${widget.existing!.unit}'} (للتنبيه)'
                    : 'الحد الأدنى للمخزون (للتنبيه)',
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
