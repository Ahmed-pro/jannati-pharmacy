import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../core/categories.dart';
import '../../../core/medical.dart';
import '../../../core/money.dart';
import '../../../core/sfx.dart';
import '../../../core/units.dart';
import '../../../data/db/database.dart';
import '../../../data/repo/medical_index.dart';
import '../../../data/repo/medicines_repo.dart';
import '../../../data/repo/stock_service.dart';
import '../../../data/repo/suppliers_repo.dart';
import '../../theme.dart';
import '../../widgets/box_split_fields.dart';
import '../../widgets/category_picker.dart';
import '../../widgets/common.dart';
import '../../widgets/date_field.dart';
import '../../widgets/live.dart';
import '../../widgets/composition_fields.dart';
import '../../widgets/supplier_picker.dart';
import '../barcode_scanner_screen.dart';

/// كل ما يخص الدواء في مكان واحد: اسمه وسعره، وكم شريط وحبة في العلبة، وكمية
/// كل صلاحية، ثم ما هو اختياري. يعيد true عند الحفظ.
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

/// كمية بصلاحية واحدة، بخانة لكل وحدة بيع.
class _StockRow {
  _StockRow(this.batch)
    : expiry = TextEditingController(
        text: batch == null ? '' : expiryText(batch.expiryDate),
      ),
      batchNo = TextEditingController(text: batch?.batchNo),
      showNo = batch != null && knownBatchNo(batch.batchNo);

  /// null = كمية جديدة.
  final BatchStock? batch;
  final TextEditingController expiry;
  final TextEditingController batchNo;

  /// رقم التشغيلة اختياري: تظهر خانته إن كان مكتوبًا أو طلبها المستخدم.
  bool showNo;
  List<SaleUnit> units = const [];
  Map<String, TextEditingController> counts = {};

  /// يعرض [qty] بالوحدات [next]، من الأكبر للأصغر.
  void show(List<SaleUnit> next, int qty) {
    units = [...next]..sort((a, b) => b.factor - a.factor);
    final old = counts;
    counts = {};
    var left = qty < 0 ? 0 : qty;
    for (final u in units) {
      counts[u.name] = (old.remove(u.name) ?? TextEditingController())
        ..text = '${left ~/ u.factor}';
      left %= u.factor;
    }
    // تُستعمل حتى نهاية الإطار الحالي.
    final gone = old.values.toList();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final c in gone) {
        c.dispose();
      }
    });
  }

  int get qty => units.fold(
    0,
    (s, u) => s + (int.tryParse(counts[u.name]!.text) ?? 0) * u.factor,
  );

  void dispose() {
    for (final c in [expiry, batchNo, ...counts.values]) {
      c.dispose();
    }
  }
}

/// أكثر ما يُباع به، بضغطة. الباقي في نافذة «غيرها».
const _mainUnits = ['علبة', 'شريط'];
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
        : widget.existing!.costOf(_from).toInput(),
  );
  late final _price = TextEditingController(
    text: widget.existing == null
        ? ''
        : (_top == null
                  ? Money(widget.existing!.salePrice)
                  : widget.existing!.saleUnits.last.price)
              .toInput(),
  );
  late final _min = TextEditingController(
    text: switch (widget.existing?.minStock ?? 0) {
      0 => '',
      final n => '${n ~/ (_minInTop ? _from : 1)}',
    },
  );

  /// الصنف يُعرض بسعر العلبة (كم شريط وحبة فيها) أو الشريط (كم حبة فيه).
  /// null = وحدات أخرى تُكتب واحدة واحدة.
  late final String? _top = _topOf(widget.existing);
  static String? _topOf(Medicine? m) {
    if (m == null) return 'علبة';
    if (m.canResplitBox) return 'علبة';
    if (m.packUnits == null) {
      return m.unit == 'علبة' || m.unit == 'شريط' ? m.unit : null;
    }
    final packs = decodePackUnits(m.packUnits);
    return packs.length == 1 && packs.single.name == 'شريط' ? 'شريط' : null;
  }

  /// كم وحدة صغيرة في العلبة (أو الشريط) قبل التعديل.
  late final int _from = widget.existing == null || _top == null
      ? 1
      : widget.existing!.saleUnits.last.factor;
  late final bool _minInTop = (widget.existing?.minStock ?? 0) % _from == 0;

  late String? _unit = _top ?? widget.existing!.unit;
  final _box = BoxSplitInput();
  bool get _asksSplit => (_unit == 'علبة' || _unit == 'شريط') && _packs.isEmpty;

  /// الكميات الموجودة والمضافة.
  final List<_StockRow> _rows = [];
  late bool _loaded = widget.existing == null;
  String _shown = '';
  List<LossLine> _losses = const [];

  /// اختيار المستخدم، أو null ما لم يلمسه.
  bool? _applyCost;
  bool _fixSales = true;
  late bool _allowDiscount = widget.existing?.allowDiscount ?? true;
  late String? _supplierId = widget.existing?.supplierId;
  late String? _category = widget.existing?.category;
  late DrugForm? _drugForm = widget.existing?.drugForm;
  late List<Ingredient> _ingredients =
      widget.existing?.ingredientList ?? const [];
  final Map<String, String> _substances = {};
  late final List<_PackRow> _packs = [
    if (_top == null)
      for (final p in decodePackUnits(widget.existing?.packUnits))
        _PackRow(p.name, '${p.factor}', p.price.toInput()),
  ];
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final m = widget.existing;
    if (m == null) return;
    _loadBox();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final s = AppScope.of(context);
      if (_ingredients.isNotEmpty) {
        for (final x in await s.medical.substances()) {
          _substances[x.id] = x.name;
        }
      }
      final batches = await s.medicines.batches(m.id);
      final losses = await s.stock.lossLines(medicineId: m.id);
      if (!mounted) return;
      setState(() {
        _rows.insertAll(0, [
          for (final b in batches)
            if (b.qty != 0) _StockRow(b),
        ]);
        _losses = losses;
        _loaded = true;
        _shown = '';
        _sync();
        _opened = _typed;
      });
    });
  }

  /// كل ما في الشاشة نصًا واحدًا، فيُعرف عند الخروج إن تغيّر شيء.
  String get _typed => [
    for (final c in [
      _trade,
      _sci,
      _barcode,
      _maker,
      _cost,
      _price,
      _min,
      _box.strips,
      _box.perStrip,
      _box.stripPrice,
      _box.piecePrice,
      for (final p in _packs) ...[p.qty, p.price],
      for (final r in _rows) ...[r.expiry, r.batchNo, ...r.counts.values],
    ])
      c.text,
    for (final v in [
      _unit,
      _category,
      _supplierId,
      _drugForm?.name,
      _allowDiscount,
      _applyCost,
      _fixSales,
      for (final i in _ingredients) ...[i.substanceId, i.amount, i.unit, i.per],
    ])
      '$v',
  ].join('\u0000');
  late String _opened = _typed;

  void _loadBox() {
    if (_top == null) return;
    final m = widget.existing!;
    _box
      ..top = _top
      ..pieceName = m.unit == null || m.unit == 'علبة' || m.unit == 'شريط'
          ? 'حبة'
          : m.unit!
      ..load(m.saleUnits, _from);
  }

  /// وحدات البيع كما هي مكتوبة الآن.
  List<SaleUnit> get _units {
    final price = Money.tryParse(_price.text) ?? const Money.zero();
    if (_asksSplit) return _box.units(price);
    return [
      SaleUnit(name: _unit ?? '', factor: 1, price: price),
      for (final p in _packs)
        if ((int.tryParse(p.qty.text) ?? 0) > 1)
          SaleUnit(
            name: p.name,
            factor: int.parse(p.qty.text),
            price: Money.tryParse(p.price.text) ?? const Money.zero(),
          ),
    ];
  }

  UnitLink? get _link => widget.existing == null
      ? null
      : linkUnits(widget.existing!.saleUnits, _units);

  /// سعر شراء أصغر وحدة كما سيُحفظ، أو null إن لم يُكتب.
  Money? get _baseCost {
    final cost = Money.tryParse(_cost.text);
    if (cost == null) return null;
    final f = _asksSplit ? _box.factor : 1;
    final old = widget.existing;
    if (old != null && f == _from && cost == old.costOf(f)) {
      return Money(old.purchasePrice);
    }
    return Money((cost.agorot * 2 + f) ~/ (f * 2));
  }

  /// تغيّرت الوحدات: خانات الكمية تتحول معها.
  void _sync() {
    final units = _units;
    final shape = units.map((u) => '${u.name}${u.factor}').join('|');
    if (shape == _shown ||
        units.map((u) => u.name).toSet().length < units.length) {
      return;
    }
    _shown = shape;
    final link = _link;
    for (final r in _rows) {
      r.show(units, r.batch == null ? r.qty : link!.convert(r.batch!.qty));
    }
  }

  void _refresh() => setState(_sync);

  void _addRow() => setState(() {
    _rows.add(_StockRow(null)..show(_units, 0));
  });

  /// وحدة أخرى: السعران يصيران لها. وحدة كانت في البطاقة ترجع بسعرها.
  void _setUnit(String? v) {
    if (v == _unit) return;
    _unit = v;
    final m = widget.existing;
    if (v == 'علبة' || v == 'شريط') {
      _box.top = v!;
      if (v == 'شريط') _box.strips.clear();
      if (m != null && v == _top) _loadBox();
    }
    final was = m?.saleUnits.where((u) => u.name == v).firstOrNull;
    if (was != null) {
      _cost.text = m!.costOf(was.factor).toInput();
      _price.text = was.price.toInput();
    } else if (m != null && m.unit != null) {
      _cost.clear();
      _price.clear();
    }
    _box.recalc(Money.tryParse(_price.text));
    _sync();
  }

  /// كميات موجودة تكلفتها غير سعر الشراء المكتوب.
  Iterable<BatchStock> get _otherCost {
    final cost = _baseCost;
    final link = _link;
    if (cost == null || link == null) return const [];
    return [
      for (final r in _rows)
        if (r.batch != null &&
            r.batch!.qty > 0 &&
            rescaleCost(r.batch!.unitCost, link.from.factor, link.to.factor) !=
                cost)
          r.batch!,
    ];
  }

  /// يُختار لحاله إن غيّر المستخدم سعر الشراء أو كانت الكمية تُباع بخسارة.
  bool get _applies {
    if (_otherCost.isEmpty) return false;
    if (_applyCost != null) return _applyCost!;
    final old = widget.existing!;
    final link = _link!;
    return rescaleCost(
              Money(old.purchasePrice),
              link.from.factor,
              link.to.factor,
            ) !=
            _baseCost ||
        _otherCost.any(
          (b) =>
              b.unitCost.times(link.from.factor) >= link.from.price &&
              b.unitCost > Money(old.purchasePrice),
        );
  }

  /// تغيّر عدد الشرائط أو الحبات، فالمخزون يتحول معه. يعرض النتيجة أولًا.
  Future<bool> _confirmConversion(Medicine old, List<SaleUnit> units) async {
    final link = _link!;
    final renamed = !old.saleUnits.any(
      (a) => units.any((b) => a.name == b.name),
    );
    if (!link.converts && !(renamed && old.unit != null)) return true;
    var before = 0;
    var after = 0;
    for (final r in _rows.where((r) => r.batch != null)) {
      before += r.batch!.qty;
      after += r.qty;
    }
    if (before <= 0) return true;
    return confirmDialog(
      context,
      title: 'تحويل الكمية',
      message:
          'الموجود ${describeQty(before, old.saleUnits)} '
          'يصير ${describeQty(after, units)}'
          '${units.length > 1 ? ' (${units.last.name} = ${units.last.factor} ${units.first.name})' : ''}.\n'
          'إن كان الموجود على الرف غير ذلك، ارجع وصحّح الكمية في نفس الشاشة.',
      confirm: 'حفظ',
    );
  }

  /// الاسم العلمي يُكتب وحده من المواد ما لم يكتب المستخدم غيره.
  void _setIngredients(List<Ingredient> list, Map<String, String> names) {
    String joined(List<Ingredient> l) =>
        [for (final i in l) ?_substances[i.substanceId]].join(' + ');
    final before = joined(_ingredients);
    setState(() {
      _substances.addAll(names);
      _ingredients = list;
      final sci = _sci.text.trim();
      if (sci.isEmpty || sci == before || sci == _trade.text.trim()) {
        _sci.text = joined(list);
      }
    });
  }

  @override
  void dispose() {
    for (final c in [_trade, _sci, _barcode, _maker, _cost, _price, _min]) {
      c.dispose();
    }
    for (final p in _packs) {
      p.dispose();
    }
    for (final r in _rows) {
      r.dispose();
    }
    _box.dispose();
    super.dispose();
  }

  Future<void> _scan() async {
    final code = await scanBarcode(context, title: 'امسح باركود الدواء');
    if (code == null || !mounted) return;
    final s = AppScope.of(context);
    final other = (await s.medicines.findByBarcode(code))
        .where((m) => m.id != widget.existing?.id)
        .firstOrNull;
    if (!mounted) return;
    if (other != null) {
      Sounds.instance.play(Sfx.error);
      showNote(context, 'هذا الباركود لدواء آخر: ${bidi(other.tradeName)}');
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
    final factor = _asksSplit ? _box.factor : 1;
    final units = _units;
    final old = widget.existing;
    final link = _link;
    // الحد الأدنى مكتوب بالعلبة (أو بالوحدة الصغيرة القديمة).
    final min =
        (int.tryParse(_min.text) ?? 0) *
        (old == null ? factor : (_minInTop ? _from : 1));
    final input = MedicineInput(
      tradeName: _trade.text,
      scientificName: _sci.text,
      barcode: _barcode.text,
      manufacturer: _maker.text,
      unit: _unit == null ? null : units.first.name,
      packs: units.skip(1).toList(),
      supplierId: _supplierId,
      // السعران للعلبة: يُحفظان للوحدة الأصغر، وسعر العلبة يبقى كما كُتب.
      purchasePrice: _baseCost!,
      salePrice: units.first.price,
      minStock: link == null
          ? min
          : (min * link.to.factor * 2 + link.from.factor) ~/
                (link.from.factor * 2),
      allowDiscount: _allowDiscount,
      category: _category,
      form: _drugForm,
      ingredients: _ingredients,
    );
    final loss = [
      if (price < cost) units.last.name.isEmpty ? 'الدواء' : units.last.name,
      for (final u in units.reversed.skip(1))
        if (u.price.times(factor) < cost.times(u.factor)) u.name,
    ];
    if (loss.isNotEmpty &&
        !await confirmDialog(
          context,
          title: 'سعر البيع أقل من الشراء',
          message:
              'بيع ${loss.join(' و')} بخسارة، فيظهر الربح بالسالب. '
              'هل تريد المتابعة؟',
        )) {
      return;
    }
    if (!mounted) return;
    if (old != null && !await _confirmConversion(old, units)) return;
    if (!mounted) return;
    setState(() => _saving = true);
    final ok = await runGuarded(
      context,
      () => s.stock.saveCard(
        ctx,
        old,
        input,
        batches: [
          for (final r in _rows)
            BatchEdit(
              batchId: r.batch?.batchId,
              seenQty: r.batch?.qty ?? 0,
              batchNo: r.batchNo.text.trim().isEmpty ? 'رصيد' : r.batchNo.text,
              expiry: r.expiry.text,
              qty: r.qty,
            ),
        ],
        applyCost: _applies,
        fixSales: old != null && _losses.isNotEmpty && _fixSales,
      ),
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) {
      showSuccess(
        context,
        old == null
            ? 'أُضيف ${bidi(_trade.text.trim())}'
            : 'حُفظ ${bidi(_trade.text.trim())}',
      );
      Navigator.pop(context, true);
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
      _price.text = suggestPartPrice(price, n).toInput();
      for (final p in rows.where((p) => p != box)) {
        final q = int.parse(p.qty.text);
        if (n % q == 0) {
          p.price.text = suggestPartPrice(price, n ~/ q).toInput();
        }
      }
    });
  }

  /// اختيار وحدة من القائمة أو كتابتها.
  Future<String?> _pickUnit(String? selected, Iterable<String> units) async {
    final picked = await showSheet<String>(
      context,
      title: 'الوحدة',
      builder: (sheet) => ChoiceRow<String?>(
        options: {
          for (final u in {...units, ?selected}) u: u,
          _otherUnit: 'اكتب غيرها',
        },
        selected: selected,
        onChanged: (u) => Navigator.pop(sheet, u),
      ),
    );
    if (picked != _otherUnit || !mounted) return picked;
    final typed = (await askText(
      context,
      title: 'الوحدة',
      label: 'مثال: علبة 3 أمبولات',
      confirm: 'اختيار',
    ))?.trim();
    return typed == null || typed.isEmpty ? null : typed;
  }

  Future<void> _pickMainUnit(String? v) async {
    final unit = v == _otherUnit
        ? await _pickUnit(
            _mainUnits.contains(_unit) ? null : _unit,
            medicineUnits.where((u) => !_mainUnits.contains(u)),
          )
        : v;
    if (unit != null && mounted) setState(() => _setUnit(unit));
  }

  Widget _packRow(_PackRow p) => Padding(
    key: ObjectKey(p),
    padding: const EdgeInsets.only(top: 14),
    child: Column(
      children: [
        Row(
          children: [
            Expanded(
              child: PickField(
                label: 'الوحدة الأكبر',
                text: p.name,
                onTap: () async {
                  final u = await _pickUnit(p.name, medicineUnits);
                  if (u == null || !mounted) return;
                  p.name = u;
                  _refresh();
                },
              ),
            ),
            IconButton(
              tooltip: 'حذف الوحدة',
              icon: const Icon(Icons.delete_outline),
              onPressed: () {
                _packs.remove(p);
                _refresh();
              },
            ),
          ],
        ),
        const SizedBox(height: 10),
        FieldPair(
          TextFormField(
            controller: p.qty,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: InputDecoration(labelText: 'كم $_unit فيها؟'),
            onChanged: (_) => _refresh(),
            validator: (v) =>
                (int.tryParse(v ?? '') ?? 0) < 2 ? 'أكبر من 1' : null,
          ),
          MoneyField(controller: p.price, label: 'سعر البيع'),
        ),
      ],
    ),
  );

  List<Widget> _prices() => [
    const FieldLabel('السعر والكمية لكل', top: 4),
    ChoiceRow<String?>(
      options: {
        for (final u in _mainUnits) u: u,
        if (_unit == null || _mainUnits.contains(_unit))
          _otherUnit: 'غيرها'
        else
          _unit: _unit!,
      },
      selected: _unit,
      onChanged: (v) =>
          _pickMainUnit(v == _unit && !_mainUnits.contains(v) ? _otherUnit : v),
    ),
    const SizedBox(height: 14),
    FieldPair(
      MoneyField(
        controller: _cost,
        label: _asksSplit ? 'شراء ال$_unit *' : 'سعر الشراء *',
        onChanged: (_) => setState(() {}),
      ),
      MoneyField(
        controller: _price,
        label: _asksSplit ? 'بيع ال$_unit *' : 'سعر البيع *',
        onChanged: (v) => setState(() => _box.recalc(Money.tryParse(v))),
      ),
    ),
    if (_asksSplit) ...[
      const SizedBox(height: 14),
      BoxSplitFields(
        input: _box,
        salePrice: Money.tryParse(_price.text),
        purchasePrice: Money.tryParse(_cost.text),
        onChanged: _refresh,
      ),
    ] else if (_unit != null) ...[
      for (final p in _packs) _packRow(p),
      if (_packs.isNotEmpty)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton(
            onPressed: _spreadPrice,
            child: const Text('احسب الأسعار الأصغر من سعر العلبة'),
          ),
        ),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton.icon(
          onPressed: () {
            _packs.add(
              _PackRow(
                ['شريط', 'علبة'].firstWhere(
                  (u) => u != _unit && _packs.every((p) => p.name != u),
                  orElse: () => 'علبة',
                ),
                '',
                '',
              ),
            );
            _refresh();
          },
          icon: const Icon(Icons.add),
          label: const Text('إضافة وحدة بيع أكبر (شريط، علبة)'),
        ),
      ),
    ],
    if (widget.existing != null)
      Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(
          'تغيير سعر البيع هنا يسري على كل الكمية الموجودة.',
          style: context.texts.bodySmall,
        ),
      ),
  ];

  List<Widget> _stock() {
    final t = context.texts;
    return [
      if (!_loaded)
        const Padding(
          padding: EdgeInsets.all(16),
          child: Center(child: CircularProgressIndicator()),
        )
      else if (_rows.isEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
          child: Text(
            'لا كمية بعد. أضف الموجود على الرف مع صلاحيته.',
            style: t.bodyMedium,
          ),
        ),
      for (final (i, r) in _rows.indexed) ...[
        if (i > 0) const Divider(indent: 16, endIndent: 16),
        _stockRow(r),
      ],
      Padding(
        padding: const EdgeInsets.all(14),
        child: OutlinedButton.icon(
          onPressed: _addRow,
          icon: const Icon(Icons.add),
          label: Text(_rows.isEmpty ? 'إضافة كمية' : 'كمية بصلاحية أخرى'),
        ),
      ),
      if (_otherCost.isNotEmpty) ...[
        const Divider(indent: 16, endIndent: 16),
        CheckboxListTile(
          value: _applies,
          controlAffinity: ListTileControlAffinity.leading,
          onChanged: (v) => setState(() => _applyCost = v),
          title: const Text('طبّق سعر الشراء على الكمية الموجودة'),
          subtitle: const Text('تكلفتها المسجلة مختلفة عن السعر المكتوب فوق'),
        ),
      ],
      if (_losses.isNotEmpty) ...[
        const Divider(indent: 16, endIndent: 16),
        CheckboxListTile(
          value: _fixSales,
          controlAffinity: ListTileControlAffinity.leading,
          onChanged: (v) => setState(() => _fixSales = v!),
          title: const Text('صحّح أرباح المبيعات السابقة'),
          subtitle: Text(
            'مبيعات ظهرت بخسارة: ${_losses.length}. تُحسب تكلفتها من سعر '
            'الشراء المكتوب فوق',
          ),
        ),
      ],
    ];
  }

  Widget _stockRow(_StockRow r) {
    final t = context.texts;
    return Padding(
      key: ObjectKey(r),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final (i, u) in r.units.indexed) ...[
                if (i > 0) const SizedBox(width: 8),
                Expanded(
                  child: TextFormField(
                    key: ValueKey('qty-${u.name}'),
                    controller: r.counts[u.name],
                    keyboardType: TextInputType.number,
                    style: t.titleMedium,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(6),
                    ],
                    decoration: InputDecoration(
                      labelText: u.name.isEmpty ? 'الكمية' : u.name,
                    ),
                    onTap: () => r.counts[u.name]!.selection = TextSelection(
                      baseOffset: 0,
                      extentOffset: r.counts[u.name]!.text.length,
                    ),
                    onChanged: (_) => setState(() {}),
                    validator: (_) => r.batch == null && r.qty == 0 && i == 0
                        ? 'اكتب الكمية'
                        : null,
                  ),
                ),
              ],
              if (r.batch == null)
                IconButton(
                  tooltip: 'حذف الكمية الجديدة',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => setState(() => _rows.remove(r)),
                ),
            ],
          ),
          if ((r.batch?.qty ?? 0) < 0)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                'بيع منها أكثر من المسجل بـ ${-r.batch!.qty}. اكتب الموجود '
                'على الرف.',
                style: t.bodyMedium?.copyWith(color: context.colors.error),
              ),
            ),
          const SizedBox(height: 10),
          ExpiryField(controller: r.expiry, saved: r.batch?.expiryDate),
          if (r.showNo) ...[
            const SizedBox(height: 10),
            TextFormField(
              controller: r.batchNo,
              textDirection: TextDirection.ltr,
              textAlign: TextAlign.right,
              decoration: const InputDecoration(
                labelText: 'رقم التشغيلة (اختياري)',
              ),
            ),
          ],
          Row(
            children: [
              Expanded(
                child: Text(
                  r.units.length > 1 ? '= ${r.qty} ${r.units.last.name}' : '',
                  style: t.bodySmall,
                ),
              ),
              if (!r.showNo)
                TextButton(
                  onPressed: () => setState(() => r.showNo = true),
                  child: const Text('رقم التشغيلة'),
                )
              else
                const SizedBox(height: 10),
            ],
          ),
        ],
      ),
    );
  }

  List<Widget> _extra() {
    final category = MedicineCategory.parse(_category);
    return [
      PickField(
        label: 'التصنيف',
        text: category?.subLabel ?? category?.mainLabel,
        onTap: () async {
          final v = await pickCategory(context, selected: _category);
          if (v != null && mounted) setState(() => _category = v.$1);
        },
      ),
      const SizedBox(height: 12),
      CompositionFields(
        form: _drugForm,
        ingredients: _ingredients,
        names: _substances,
        onForm: (v) => setState(() => _drugForm = v),
        onIngredients: _setIngredients,
      ),
      const SizedBox(height: 4),
      TextFormField(
        controller: _sci,
        decoration: const InputDecoration(labelText: 'الاسم العلمي'),
      ),
      const SizedBox(height: 12),
      TextFormField(
        controller: _maker,
        decoration: const InputDecoration(labelText: 'الشركة المصنعة'),
      ),
      const SizedBox(height: 12),
      Live<List<SupplierSummary>>(
        watch: () => AppScope.of(context).suppliers.watchAll(),
        builder: (context, list) => PickField(
          label: 'المورد المعتاد',
          text: list
              ?.where((x) => x.supplier.id == _supplierId)
              .firstOrNull
              ?.supplier
              .name,
          onTap: () async {
            final v = await pickSupplier(
              context,
              selected: _supplierId,
              optional: true,
            );
            if (v != null && mounted) setState(() => _supplierId = v.$1);
          },
        ),
      ),
      const SizedBox(height: 12),
      TextFormField(
        controller: _min,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        decoration: InputDecoration(
          labelText: 'نبّهني عندما تبقى كمية',
          hintText: 'بلا تنبيه',
          suffixText: _minInTop || widget.existing == null
              ? (_asksSplit ? _unit : _units.first.name)
              : widget.existing!.unit,
        ),
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        value: _allowDiscount,
        onChanged: (v) => setState(() => _allowDiscount = v),
        title: const Text('يسمح بالخصم على هذا الدواء'),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final edit = widget.existing != null;
    final total = _rows.fold(0, (s, r) => s + r.qty);
    return LeaveGuard(
      dirty: _loaded && !_saving && _typed != _opened,
      child: Scaffold(
        appBar: BoxBar(title: edit ? 'تعديل الدواء' : 'دواء جديد'),
        bottomNavigationBar: BottomAction(
          child: SaveButton(
            label: edit ? 'حفظ التعديل' : 'إضافة الدواء',
            busy: _saving,
            onPressed: _loaded ? _save : null,
          ),
        ),
        body: Form(
          key: _form,
          onChanged: () => setState(() {}),
          // ليست ListView: الخانات خارج الشاشة يجب أن تُفحص عند الحفظ أيضًا.
          child: SingleChildScrollView(
            padding: pagePadding(context, top: 14),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Shelf(
                  margin: EdgeInsets.zero,
                  divided: false,
                  padding: const EdgeInsets.all(16),
                  children: [
                    TextFormField(
                      controller: _trade,
                      autofocus: !edit,
                      textInputAction: TextInputAction.next,
                      decoration: const InputDecoration(
                        labelText: 'اسم الدواء *',
                      ),
                      validator: (v) =>
                          (v ?? '').trim().isEmpty ? 'اكتب اسم الدواء' : null,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _barcode,
                      textDirection: TextDirection.ltr,
                      textAlign: TextAlign.right,
                      decoration: InputDecoration(
                        labelText: 'الباركود',
                        suffixIcon: IconButton(
                          tooltip: 'مسح الباركود بالكاميرا',
                          icon: const Icon(Icons.qr_code_scanner),
                          onPressed: _scan,
                        ),
                      ),
                    ),
                  ],
                ),
                Shelf(
                  title: 'السعر',
                  divided: false,
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
                  children: _prices(),
                ),
                Shelf(
                  title: 'الكمية والصلاحية',
                  trailing: _rows.length < 2
                      ? null
                      : Text(
                          'المجموع ${describeQty(total, _units)}',
                          style: context.texts.bodyMedium,
                        ),
                  divided: false,
                  children: _stock(),
                ),
                Shelf(
                  title: 'معلومات إضافية (اختيارية)',
                  divided: false,
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                  children: _extra(),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
