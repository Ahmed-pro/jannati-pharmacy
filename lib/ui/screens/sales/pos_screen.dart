import 'package:material_ui/material_ui.dart';

import '../../theme.dart';

import '../../../app_services.dart';
import '../../../core/categories.dart';
import '../../../core/dates.dart';
import '../../../core/errors.dart';
import '../../../core/money.dart';
import '../../../core/payment_methods.dart';
import '../../../core/permissions.dart';
import '../../../data/db/database.dart';
import '../../../data/repo/cart.dart';
import '../../../data/repo/medical_index.dart';
import '../../../data/repo/medicines_repo.dart';
import '../../../data/repo/price_tiers.dart';
import '../../../data/repo/sales_service.dart';
import '../../widgets/common.dart';
import '../../widgets/medical_widgets.dart';
import '../../widgets/method_picker.dart';
import '../../widgets/payer_dialog.dart';
import 'customer_picker.dart';
import '../../../printing/print_settings.dart';
import '../../widgets/print_actions.dart';
import '../../../core/sfx.dart';
import '../../../core/units.dart';
import '../barcode_scanner_screen.dart';
import '../inventory/medicine_form_screen.dart';
import '../medical/medicine_info_screen.dart';

/// نقطة البيع: بحث بالاسم أو الباركود (يدعم قارئ الباركود الذي يعمل كلوحة مفاتيح)،
/// سلة، خصم، طريقة دفع، إتمام.
class PosScreen extends StatefulWidget {
  const PosScreen({super.key, required this.cart, this.editing, this.onSaved});

  /// الفاتورة التي تُعدّل، أو null لبيع جديد.
  final SalesInvoice? editing;

  /// يُستدعى بعد الحفظ بدل البدء ببيع جديد في نفس الشاشة.
  final void Function(SaleResult result)? onSaved;

  /// السلة محفوظة خارج الشاشة فلا تضيع عند التنقل بين الأقسام.
  final Cart cart;

  @override
  State<PosScreen> createState() => _PosScreenState();
}

/// شاشة البيع كصفحة مستقلة: تعديل فاتورة، أو تسجيل فاتورة ليوم سابق.
/// تعيد [SaleResult] بعد الحفظ.
class SaleEntryScreen extends StatelessWidget {
  const SaleEntryScreen({
    super.key,
    required this.title,
    required this.cart,
    this.editing,
  });
  final String title;
  final Cart cart;
  final SalesInvoice? editing;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title)),
    body: PosScreen(
      cart: cart,
      editing: editing,
      onSaved: (r) => Navigator.pop(context, r),
    ),
  );
}

class _PosScreenState extends State<PosScreen> with WidgetsBindingObserver {
  final _search = TextEditingController();
  final _focus = FocusNode();
  late String _method = widget.editing?.paymentMethod ?? 'cash';
  late PayerInfo? _payer = widget.editing?.note == null
      ? null
      : PayerInfo(name: widget.editing!.note!);
  bool _saving = false;
  Future<List<MedicineStock>>? _results;

  Cart get cart => widget.cart;

  /// لوحة مفاتيح الشاشة ظاهرة الآن، وهل ظهرت من قبل. قارئ الباركود
  /// الخارجي لا يظهرها، فيبقى البحث جاهزًا له دائمًا.
  bool _keyboard = false;
  bool _touchTyping = false;

  /// وقت الكتابة والبحث ينطوي قسم الدفع لسطر واحد، فتبقى الشاشة للنتائج.
  bool get _searching => _results != null || (_keyboard && _focus.hasFocus);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _focus.addListener(_refresh);
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeMetrics() {
    if (!mounted) return;
    final open = View.of(context).viewInsets.bottom > 0;
    if (open == _keyboard) return;
    setState(() {
      _keyboard = open;
      _touchTyping |= open;
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _focus.removeListener(_refresh);
    _search.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onQuery(String q) {
    final s = AppScope.of(context);
    setState(() {
      _results = q.trim().isEmpty
          ? null
          : s.medicines.searchStock(q, limit: 25);
    });
  }

  void _clearSearch() {
    _search.clear();
    setState(() => _results = null);
    _focus.requestFocus();
  }

  /// ينهي البحث ويعرض السلة والدفع.
  void _closeSearch() {
    _search.clear();
    if (_touchTyping) {
      _focus.unfocus();
    } else {
      _focus.requestFocus();
    }
    setState(() => _results = null);
  }

  Future<void> _onSubmitted(String q) async {
    if (q.trim().isEmpty) return;
    final s = AppScope.of(context);
    final byCode = await s.medicines.findByBarcode(q);
    if (byCode.length == 1) {
      final st = await s.medicines.stockOf(byCode.single.id);
      if (!mounted) return;
      _add(st);
      return;
    }
    if (byCode.isNotEmpty) {
      if (mounted) _chooseSame(q);
      return;
    }
    final list = await s.medicines.searchStock(q, limit: 2);
    if (!mounted) return;
    if (list.length == 1) _add(list.single);
  }

  /// مسح باركود بالكاميرا وإضافة الصنف للسلة مباشرة.
  Future<void> _scanToCart() async {
    final code = await scanBarcode(context, title: 'امسح باركود الدواء');
    if (code == null || !mounted) return;
    final s = AppScope.of(context);
    final found = await s.medicines.findByBarcode(code);
    if (!mounted) return;
    if (found.length > 1) {
      _chooseSame(code);
      return;
    }
    if (found.isEmpty) {
      Sounds.instance.play(Sfx.error);
      _toast(
        'الباركود $code غير مسجل لأي صنف. ابحث بالاسم أو سجّله من المخزون.',
      );
      return;
    }
    _add(await s.medicines.stockOf(found.single.id));
  }

  /// نفس الباركود لأكثر من دواء (أُضيف على جهازين): يختار البائع من النتائج.
  void _chooseSame(String code) {
    _search.text = code.trim();
    _onQuery(code);
    _toast('الباركود مسجل لأكثر من دواء. اختر الدواء من القائمة.');
  }

  /// [details]: ضغط على الدواء نفسه، فتُعرض تفاصيله دائمًا. المسح بالباركود
  /// يضيف مباشرة ما له وحدة واحدة.
  Future<void> _add(MedicineStock found, {bool details = false}) async {
    final m = _withFreed(found);
    if (m.sellableQty <= 0 && !details) {
      Sounds.instance.play(Sfx.error);
      _toast('"${m.medicine.tradeName}" غير متوفر (لا توجد كمية صالحة للبيع)');
      return;
    }
    final (tiers, quote) = await _prices(m.medicine);
    if (!mounted) return;
    // الأسعار المعروضة هي ما سيُباع به الآن (قديم، جديد، أو متوسط).
    final units = [
      for (final u in m.medicine.saleUnits)
        SaleUnit(
          name: u.name,
          factor: u.factor,
          price: quote(u.name, u.factor)?.price ?? u.price,
        ),
    ];
    final canSplit =
        m.medicine.unit == 'علبة' &&
        m.medicine.canSplitBox &&
        can(SessionScope.of(context), Permission.manageInventory);
    final u = units.length == 1 && !canSplit && !details
        ? units.single
        : await _pickUnit(
            m,
            units,
            canSplit: canSplit,
            tiers: tiers,
            showCost: can(
              SessionScope.of(context),
              Permission.viewPurchasePrice,
            ),
            showProfit: can(SessionScope.of(context), Permission.viewCosts),
          );
    if (u == null || !mounted) return;
    await _addUnits(m.medicine.id, u.name, u.factor, 1);
    if (mounted) _closeSearch();
  }

  /// عند تعديل فاتورة: ما فيها أصلًا متاح لها من جديد.
  MedicineStock _withFreed(MedicineStock m) {
    final freed = cart.freed[m.medicine.id];
    if (freed == null) return m;
    return MedicineStock(
      medicine: m.medicine,
      totalQty: m.totalQty,
      sellableQty: m.sellableQty + freed.values.fold(0, (s, q) => s + q),
      expiredQty: m.expiredQty,
      nearExpiryQty: m.nearExpiryQty,
      nearestExpiry: m.nearestExpiry,
      hasPriceTiers: m.hasPriceTiers,
    );
  }

  Future<void> _details(String medicineId) async {
    final m = await AppScope.of(context).medicines.stockOf(medicineId);
    if (mounted) await _add(m, details: true);
  }

  /// أسعار الصنف المتوفرة الآن، ودالة تعطي سعر وحدة بعد حساب ما في السلة.
  Future<(List<PriceTier>, PriceQuote? Function(String unit, int factor))>
  _prices(Medicine m) async {
    final s = AppScope.of(context);
    final policy = await PricePolicy.load(s.db);
    final today = todayLocal();
    final freed = cart.freed[m.id] ?? const {};
    final batches = await s.medicines.batches(m.id);
    final tiers = priceTiers(m, [
      for (final b in batches)
        if (b.expiryDate.compareTo(today) >= 0)
          b.withQty(b.qty + (freed[b.batchId] ?? 0)),
    ], policy);
    return (
      tiers,
      (String unit, int factor) => quotePrice(
        tiers,
        unit: unit,
        factor: factor,
        reserved: (key) => cart.reservedAt(m.id, key),
        reservedAll: cart.reservedOf(m.id),
      ),
    );
  }

  /// يضيف [count] للسلة. إن خلصت الكمية على سعر يكمل بالسعر التالي في سطر
  /// مستقل ويخبر البائع.
  Future<void> _addUnits(
    String medicineId,
    String unit,
    int factor,
    int count,
  ) async {
    if (cart.addToOriginal(
      medicineId,
      unit.isEmpty ? null : unit,
      factor,
      count,
    )) {
      return;
    }
    final m = _withFreed(
      await AppScope.of(context).medicines.stockOf(medicineId),
    );
    if (!mounted) return;
    final med = m.medicine;
    final (tiers, quote) = await _prices(med);
    if (!mounted) return;
    final before = cart.lines
        .where(
          (l) =>
              l.medicineId == medicineId &&
              l.factor == factor &&
              (l.unit ?? '') == unit,
        )
        .lastOrNull
        ?.unitPrice;
    var last = before;
    (Money, Money)? moved;
    var left = count;
    while (left > 0) {
      final q = quote(unit, factor);
      if (q == null) break;
      final n = left < q.count ? left : q.count;
      final ok = cart.add(
        medicineId: medicineId,
        name: med.tradeName,
        unitPrice: q.price,
        unit: unit.isEmpty ? null : unit,
        factor: factor,
        allowDiscount: med.allowDiscount,
        available: m.sellableQty,
        qty: n,
        priceKey: q.key,
        tierQty: q.tierQty,
      );
      if (!ok) break;
      if (tiers.length > 1 && last != null && last != q.price) {
        moved = (last, q.price);
      }
      last = q.price;
      left -= n;
    }
    if (left > 0) {
      Sounds.instance.play(Sfx.error);
      _toast(
        'الكمية المتوفرة من "${med.tradeName}" هي '
        '${describeQty(m.sellableQty, med.saleUnits)} فقط',
      );
    } else if (moved != null) {
      _toast(
        'خلصت كمية "${med.tradeName}" على سعر ${moved.$1.format()}، '
        'والباقي بسعر ${moved.$2.format()}',
      );
    }
  }

  /// نافذة: حبة أم شريط أم علبة؟ ما لا تكفيه الكمية يظهر معطّلًا.
  Future<SaleUnit?> _pickUnit(
    MedicineStock m,
    List<SaleUnit> units, {
    bool canSplit = false,
    List<PriceTier> tiers = const [],
    bool showCost = false,
    bool showProfit = false,
  }) => showModalBottomSheet<SaleUnit>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (sheet) => ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.symmetric(vertical: 16),
      children: [
        ListTile(
          title: Text(
            m.medicine.tradeName,
            style: Theme.of(sheet).textTheme.titleLarge,
          ),
          subtitle: Text(
            [
              if (m.medicine.scientificName != null) m.medicine.scientificName!,
              ?categoryLabel(m.medicine.category),
              if (m.medicine.manufacturer != null)
                'الشركة: ${m.medicine.manufacturer}',
              if (m.medicine.barcode != null) 'الباركود: ${m.medicine.barcode}',
              m.isOutOfStock
                  ? 'غير متوفر'
                  : 'المتوفر: ${describeQty(m.sellableQty, units)}',
              if (m.nearestExpiry != null) 'أقرب صلاحية: ${m.nearestExpiry}',
              if (m.hasExpired)
                'منتهي الصلاحية: ${describeQty(m.expiredQty, units)}',
              if (!m.medicine.allowDiscount) 'الخصم غير مسموح',
              if (tiers.length > 1)
                for (final t in tiers)
                  'بسعر ${t.label}: ${describeQty(t.qty, t.units)}',
            ].join('\n'),
          ),
        ),
        ListTile(
          leading: const Icon(Icons.medical_information_outlined),
          title: const Text('المعلومات والبدائل وجرعة الطفل'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(sheet).push(
            MaterialPageRoute<void>(
              builder: (_) => MedicineInfoScreen(medicineId: m.medicine.id),
            ),
          ),
        ),
        for (final u in units)
          ListTile(
            enabled: m.sellableQty >= u.factor,
            leading: const Icon(Icons.medication_outlined),
            title: Text(u.name.isEmpty ? 'إضافة للسلة' : u.name),
            subtitle: u.factor == 1 && !showCost
                ? null
                : Text(
                    [
                      if (u.factor > 1) '${u.factor} ${units.first.name}',
                      if (showCost)
                        'سعر الشراء ${m.medicine.costOf(u.factor).format()}',
                      if (showProfit)
                        'الربح ${(u.price - m.medicine.costOf(u.factor)).format()}',
                    ].join(' • '),
                  ),
            trailing: Text(
              u.price.format(),
              style: Theme.of(sheet).textTheme.titleMedium,
            ),
            onTap: () => Navigator.pop(sheet, u),
          ),
        if (canSplit)
          ListTile(
            leading: const Icon(Icons.call_split),
            title: const Text('حبة أو شريط'),
            subtitle: const Text('حدد العدد والسعر مرة واحدة لهذا الدواء'),
            onTap: () {
              Navigator.pop(sheet);
              _split(m);
            },
          ),
      ],
    ),
  );

  /// تقسيم العلبة من صفحة البيع، ثم سؤال الوحدة من جديد.
  Future<void> _split(MedicineStock m) async {
    if (cart.lines.any((l) => l.medicineId == m.medicine.id)) {
      _toast('احذف "${m.medicine.tradeName}" من السلة أولًا ثم قسّم العلبة');
      return;
    }
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => MedicineFormScreen(existing: m.medicine),
      ),
    );
    if (saved != true || !mounted) return;
    final fresh = await AppScope.of(context).medicines.stockOf(m.medicine.id);
    if (mounted) await _add(fresh);
  }

  void _toast(String msg) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(msg)));

  String _unitOf(CartLine l) => l.unit == null ? '' : ' ${l.unit}';

  Future<void> _editQty(CartLine l) async {
    final q = await askInt(
      context,
      title: l.name,
      label: 'الكمية (المتوفر ${cart.maxQty(l)}${_unitOf(l)})',
      initial: l.qty,
    );
    if (q == null) return;
    if (cart.setQty(l.key, q)) return;
    if (l.tierQty == null) {
      _toast('الكمية المتوفرة ${cart.maxQty(l)}${_unitOf(l)} فقط');
      return;
    }
    // أكثر مما بقي بهذا السعر: يكمل بالسعر التالي.
    final max = cart.maxQty(l);
    cart.setQty(l.key, max);
    await _addUnits(l.medicineId, l.unit ?? '', l.factor, q - max);
  }

  Future<void> _editDiscount() async {
    final c = TextEditingController(
      text: cart.discount.isZero ? '' : cart.discount.toPlainString(),
    );
    final v = await showDialog<Money>(
      context: context,
      builder: (dctx) => AlertDialog(
        title: const Text('خصم بالشيكل'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'الحد الأقصى: ${cart.discountable.format()} '
              '(الأصناف التي تسمح بالخصم فقط)',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: c,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              textDirection: TextDirection.ltr,
              decoration: const InputDecoration(
                labelText: 'كم شيكل الخصم؟',
                suffixText: '₪',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dctx, const Money.zero()),
            child: const Text('بدون خصم'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(100, 44)),
            onPressed: () {
              final m = Money.tryParse(c.text.isEmpty ? '0' : c.text);
              if (m != null) Navigator.pop(dctx, m);
            },
            child: const Text('تطبيق'),
          ),
        ],
      ),
    );
    if (v == null) return;
    if (!cart.setDiscount(v)) {
      _toast('الخصم أكبر من المسموح (${cart.discountable.format()})');
    }
  }

  void _step({required bool up}) {
    if (cart.stepTotal(up: up)) return;
    _toast(
      cart.total <= Money.shekels(1)
          ? 'لا يمكن إنقاص المبلغ أكثر'
          : 'الخصم أكبر من المسموح (${cart.discountable.format()})',
    );
  }

  Future<bool> _confirmElectronic() async {
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dctx) => AlertDialog(
        title: Text('الدفع عبر ${paymentMethodLabels[_method]}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              cart.total.format(),
              style: Theme.of(dctx).textTheme.headlineMedium
                  ?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            const Text(
              'تأكد بنفسك من وصول إشعار الدفع بالمبلغ الصحيح، ثم اضغط الزر.',
              textAlign: TextAlign.center,
            ),
          ],
        ),
        actionsAlignment: MainAxisAlignment.center,
        actionsOverflowDirection: VerticalDirection.up,
        actions: [
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: context.appColors.success,
            ),
            onPressed: () => Navigator.pop(dctx, true),
            icon: const Icon(Icons.verified_outlined),
            label: const Text('وصلني الإشعار – إتمام الدفع'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dctx, false),
            child: const Text('لم يصل بعد – رجوع'),
          ),
        ],
      ),
    );
    return ok == true;
  }

  /// (أكمل البيع؟، التنبيهات التي تجاوزها البائع). فاتورة تُعدّل بنفس
  /// أدويتها سُئل عنها وقت البيع.
  Future<(bool, List<CartAlert>)> _checkAlerts() async {
    final ids = {for (final l in cart.lines) l.medicineId};
    if (widget.editing != null && ids.every(cart.freed.containsKey)) {
      return (true, const <CartAlert>[]);
    }
    final List<CartAlert> stops;
    try {
      stops = [
        for (final a in await AppScope.of(context).medical.cartAlerts(ids))
          if (a.blocks) a,
      ];
    } catch (e) {
      // لا يوقف البيع، لكن البائع يعرف أن الفحص لم يتم.
      if (mounted) _toast('تعذر فحص تداخلات الأدوية: ${userMessage(e)}');
      return (true, const <CartAlert>[]);
    }
    if (stops.isEmpty || !mounted) return (true, stops);
    return (await confirmAlerts(context, stops), stops);
  }

  Future<void> _checkout() async {
    if (cart.isEmpty || _saving) return;
    if (_method == 'credit' && cart.customerId == null) {
      final c = await pickCustomer(context);
      if (c == null) return;
      cart.setCustomer(c.$1, c.$2);
    }
    if (!mounted) return;
    final was = widget.editing;
    // نفس الطريقة والمبلغ (والزبون في الدين): أُكّدت وقت البيع.
    // الزر مقفول أثناء الفحص، فلا تُحفظ الفاتورة مرتين بضغطتين.
    setState(() => _saving = true);
    final (go, warned) = await _checkAlerts();
    if (!mounted) return;
    setState(() => _saving = false);
    if (!go) return;
    var confirmed =
        was != null &&
        was.paymentMethod == _method &&
        was.total == cart.total.agorot &&
        was.customerId == cart.customerId;
    if (confirmed) {
      // لا سؤال.
    } else if (electronicMethods.contains(_method)) {
      confirmed = await _confirmElectronic();
      if (!confirmed) return;
    } else if (_method == 'credit') {
      if (!await confirmDialog(
        context,
        title: 'بيع آجل',
        message: 'تسجيل ${cart.total.format()} دينًا على ${cart.customerName}؟',
        confirm: 'تسجيل الدين',
      )) {
        return;
      }
    }
    if (!mounted) return;
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    setState(() => _saving = true);
    SaleResult? result;
    final ok = await runGuarded(context, () async {
      final request = SaleRequest(
        id: cart.id,
        lines: [
          for (final l in cart.lines)
            SaleLineRequest(
              medicineId: l.medicineId,
              qty: l.qty,
              unitPrice: l.unitPrice,
              saleUnit: l.unit,
              factor: l.factor,
              priceKey: l.priceKey,
            ),
        ],
        method: _method,
        discount: cart.discount,
        extra: cart.extra,
        customerId: cart.customerId,
        electronicConfirmed: confirmed,
        note: _payer?.text,
        soldAt: _soldAt,
      );
      result = was == null
          ? await s.sales.post(ctx, request)
          : await s.sales.edit(ctx, was.id, request);
    });
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) {
      Sounds.instance.play(Sfx.sale);
      if (warned.isNotEmpty) {
        await runGuarded(
          context,
          () => s.medical.logOverride(ctx, result!.invoiceId, [
            for (final a in warned) a.title,
          ]),
        );
        if (!mounted) return;
      }
      if (widget.onSaved != null) {
        widget.onSaved!(result!);
        return;
      }
      cart.reset();
      setState(() {
        _method = 'cash';
        _payer = null;
      });
      if (!_touchTyping) _focus.requestFocus();
      await _afterSale(result!);
      if (mounted && result!.priceNotices.isNotEmpty) {
        await _showPriceNotices(result!.priceNotices);
      }
    }
  }

  /// خلصت كمية بسعر وصار البيع بسعر آخر.
  Future<void> _showPriceNotices(List<String> notices) => showDialog<void>(
    context: context,
    builder: (dctx) => AlertDialog(
      icon: const Icon(Icons.price_change_outlined),
      title: const Text('تغيّر سعر البيع'),
      content: SingleChildScrollView(child: Text(notices.join('\n\n'))),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(dctx),
          child: const Text('فهمت'),
        ),
      ],
    ),
  );

  /// بعد حفظ البيع: طباعة تلقائية أو زر «طباعة» في الإشعار.
  Future<void> _afterSale(SaleResult r) async {
    final settings = await PrintSettings.load(AppScope.of(context).db);
    if (!mounted) return;
    final message = 'تم البيع – فاتورة رقم ${r.invoiceNo}';
    if (settings.autoPrint) {
      showSuccess(context, message, sound: false);
      await printInvoice(context, r.invoiceId);
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message, style: const TextStyle(fontSize: 16)),
          backgroundColor: context.appColors.success,
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 6),
          // بدونها يبقى الشريط ظاهرًا ويغطي الأزرار حتى يُضغط.
          persist: false,
          action: SnackBarAction(
            label: 'طباعة',
            textColor: Colors.white,
            onPressed: () {
              if (mounted) printInvoice(context, r.invoiceId);
            },
          ),
        ),
      );
  }

  /// اليوم المعروض: المختار، أو يوم الفاتورة التي تُعدّل، أو اليوم.
  String get _day =>
      cart.soldOn ??
      (widget.editing == null
          ? todayLocal()
          : formatDate(
              DateTime.fromMillisecondsSinceEpoch(widget.editing!.createdAt),
            ));

  /// اليوم المختار مع ساعة الفاتورة الأصلية، أو الساعة الآن.
  int? get _soldAt {
    if (cart.soldOn == null) return null;
    final d = DateTime.parse(cart.soldOn!);
    final t = widget.editing == null
        ? DateTime.now()
        : DateTime.fromMillisecondsSinceEpoch(widget.editing!.createdAt);
    return DateTime(
      d.year,
      d.month,
      d.day,
      t.hour,
      t.minute,
      t.second,
    ).millisecondsSinceEpoch;
  }

  Future<void> _pickDay() async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      helpText: 'تاريخ البيع',
      initialDate: DateTime.parse(_day),
      firstDate: DateTime(2020),
      lastDate: now,
    );
    if (d == null) return;
    final day = formatDate(d);
    cart.soldOn = widget.editing == null && day == todayLocal() ? null : day;
  }

  Widget _compactBar(ThemeData t) => cart.isEmpty
      ? const SizedBox.shrink()
      : Material(
          elevation: 8,
          color: t.colorScheme.surface,
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'السلة (${cart.lines.length}): ${cart.total.format()}',
                      style: t.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(100, 40),
                    ),
                    onPressed: _closeSearch,
                    child: const Text('السلة والدفع'),
                  ),
                ],
              ),
            ),
          ),
        );

  @override
  Widget build(BuildContext context) {
    final ctx = SessionScope.of(context);
    final canDiscount = can(ctx, Permission.giveDiscount);
    final canDate = can(ctx, Permission.voidInvoices);
    final t = Theme.of(context);
    return ListenableBuilder(
      listenable: cart,
      builder: (context, _) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _search,
                    focusNode: _focus,
                    onChanged: _onQuery,
                    onSubmitted: _onSubmitted,
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(
                      hintText: 'ابحث بالاسم أو امسح الباركود',
                      prefixIcon: const Icon(Icons.qr_code_scanner),
                      suffixIcon: _search.text.isEmpty
                          ? null
                          : IconButton(
                              icon: const Icon(Icons.clear),
                              onPressed: _clearSearch,
                            ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
                  tooltip: 'مسح الباركود بالكاميرا',
                  iconSize: 28,
                  style: IconButton.styleFrom(minimumSize: const Size(56, 56)),
                  onPressed: _scanToCart,
                  icon: const Icon(Icons.photo_camera_outlined),
                ),
              ],
            ),
          ),
          Expanded(
            child: _results != null
                ? FutureBuilder<List<MedicineStock>>(
                    future: _results,
                    builder: (context, snap) {
                      final list = snap.data ?? const <MedicineStock>[];
                      if (snap.connectionState == ConnectionState.done &&
                          list.isEmpty) {
                        return const EmptyState(
                          icon: Icons.search_off,
                          text: 'لا نتائج',
                        );
                      }
                      return ListView.separated(
                        itemCount: list.length,
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemBuilder: (_, i) {
                          final m = list[i];
                          final out = m.sellableQty <= 0;
                          return ListTile(
                            title: Text(
                              m.medicine.tradeName,
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                color: out ? t.disabledColor : null,
                              ),
                            ),
                            subtitle: Text(
                              out
                                  ? 'غير متوفر'
                                  : 'المتوفر: ${describeQty(m.sellableQty, m.medicine.saleUnits)}'
                                        '${m.medicine.scientificName == null ? '' : ' • ${m.medicine.scientificName}'}',
                            ),
                            trailing: Text(
                              m.hasPriceTiers
                                  ? 'أكثر من سعر'
                                  : Money(m.medicine.salePrice).format(),
                              style: t.textTheme.titleMedium,
                            ),
                            onTap: () => _add(m, details: true),
                          );
                        },
                      );
                    },
                  )
                : cart.isEmpty
                ? const EmptyState(
                    icon: Icons.shopping_cart_outlined,
                    text: 'السلة فارغة\nابحث عن دواء أو امسح الباركود',
                  )
                : ListView.separated(
                    itemCount: cart.lines.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (_, i) {
                      final l = cart.lines[i];
                      return ListTile(
                        onTap: () => _details(l.medicineId),
                        title: Text(
                          l.name,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        subtitle: Text(
                          '${l.unitPrice.format()} × ${l.qty}${_unitOf(l)} = ${l.total.format()}',
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              icon: const Icon(Icons.remove_circle_outline),
                              onPressed: () => cart.setQty(l.key, l.qty - 1),
                            ),
                            InkWell(
                              onTap: () => _editQty(l),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                ),
                                child: Text(
                                  '${l.qty}',
                                  style: t.textTheme.titleLarge,
                                ),
                              ),
                            ),
                            IconButton(
                              icon: const Icon(Icons.add_circle_outline),
                              onPressed: () {
                                if (!cart.setQty(l.key, l.qty + 1)) {
                                  _addUnits(
                                    l.medicineId,
                                    l.unit ?? '',
                                    l.factor,
                                    1,
                                  );
                                }
                              },
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
          if (cart.lines.isNotEmpty && !_searching)
            CartAlertStrip(
              medicineIds: {for (final l in cart.lines) l.medicineId},
            ),
          if (_searching)
            _compactBar(t)
          else
            Material(
              elevation: 8,
              color: t.colorScheme.surface,
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // تاريخ قديم يبقى ظاهرًا كي لا تُسجل فاتورة اليوم فيه.
                      if (_day != todayLocal())
                        Material(
                          color: t.colorScheme.tertiaryContainer,
                          borderRadius: BorderRadius.circular(8),
                          child: ListTile(
                            dense: true,
                            leading: const Icon(Icons.event_outlined),
                            title: Text('تاريخ البيع: $_day'),
                            onTap: canDate ? _pickDay : null,
                            trailing: widget.onSaved != null
                                ? const Icon(Icons.edit_outlined, size: 18)
                                : TextButton(
                                    onPressed: () => cart.soldOn = null,
                                    child: const Text('رجوع لليوم'),
                                  ),
                          ),
                        ),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'المجموع: ${cart.subtotal.format()}'
                              '${cart.discount.isZero ? '' : '  • خصم: ${cart.discount.format()}'}'
                              '${cart.extra.isZero ? '' : '  • زيادة: ${cart.extra.format()}'}',
                            ),
                          ),
                          if (canDate && _day == todayLocal())
                            TextButton.icon(
                              onPressed: _pickDay,
                              icon: const Icon(Icons.event_outlined, size: 18),
                              label: const Text('اليوم'),
                            ),
                          if (canDiscount && !cart.isEmpty)
                            TextButton.icon(
                              onPressed: _editDiscount,
                              icon: const Icon(Icons.sell_outlined, size: 18),
                              label: const Text('خصم ₪'),
                            ),
                        ],
                      ),
                      Row(
                        children: [
                          Text('الإجمالي', style: t.textTheme.titleMedium),
                          const Spacer(),
                          if (canDiscount && !cart.isEmpty)
                            IconButton.filledTonal(
                              tooltip: 'إنقاص لعدد صحيح',
                              icon: const Icon(Icons.remove),
                              onPressed: () => _step(up: false),
                            ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            child: Text(
                              cart.total.format(),
                              style: t.textTheme.headlineSmall?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          if (canDiscount && !cart.isEmpty)
                            IconButton.filledTonal(
                              tooltip: 'زيادة لعدد صحيح',
                              icon: const Icon(Icons.add),
                              onPressed: () => _step(up: true),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      SizedBox(
                        width: double.infinity,
                        child: MethodPicker(
                          methods: saleMethods,
                          selected: _method,
                          onChanged: (m) => setState(() => _method = m),
                          payer: _payer,
                          onPayer: (p) => setState(() => _payer = p),
                        ),
                      ),
                      if (_method == 'credit' || cart.customerId != null)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          leading: const Icon(Icons.person_outline),
                          title: Text(cart.customerName ?? 'اختر الزبون'),
                          trailing: cart.customerId == null
                              ? null
                              : IconButton(
                                  icon: const Icon(Icons.clear),
                                  onPressed: () => cart.setCustomer(null, null),
                                ),
                          onTap: () async {
                            final c = await pickCustomer(context);
                            if (c != null) cart.setCustomer(c.$1, c.$2);
                          },
                        ),
                      const SizedBox(height: 8),
                      FilledButton.icon(
                        onPressed: cart.isEmpty || _saving ? null : _checkout,
                        icon: _saving
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.check_circle_outline),
                        label: Text(
                          widget.editing == null
                              ? 'إتمام البيع'
                              : 'حفظ التعديل',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
