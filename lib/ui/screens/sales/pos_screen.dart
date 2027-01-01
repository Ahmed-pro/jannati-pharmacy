import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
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
import '../../../printing/print_settings.dart';
import '../../../core/sfx.dart';
import '../../../core/units.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/date_field.dart';
import '../../widgets/medical_widgets.dart';
import '../../widgets/payment_dialog.dart';
import '../../widgets/print_actions.dart';
import '../barcode_scanner_screen.dart';
import '../inventory/medicine_form_screen.dart';
import 'checkout_panel.dart';
import 'customer_picker.dart';
import 'sale_unit_sheet.dart';
import 'sales_history_screen.dart';

/// كيف تبدأ شاشة البيع: كما هي، أو بالكتابة في البحث، أو بمسح باركود.
enum PosStart { none, search, scan }

/// نقطة البيع: بحث بالاسم أو الباركود (يدعم قارئ الباركود الذي يعمل كلوحة مفاتيح)،
/// سلة، خصم، طريقة دفع، إتمام.
class PosScreen extends StatefulWidget {
  const PosScreen({
    super.key,
    required this.cart,
    this.title,
    this.editing,
    this.onSaved,
    this.start = PosStart.none,
  });

  /// اسم الشاشة لغير البيع العادي: تعديل فاتورة، أو فاتورة ليوم سابق.
  final String? title;

  /// ما طلبه المستخدم قبل فتح الشاشة.
  final PosStart start;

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
  Widget build(BuildContext context) => PosScreen(
    title: title,
    cart: cart,
    editing: editing,
    onSaved: (r) => Navigator.pop(context, r),
  );
}

class _PosScreenState extends State<PosScreen> with WidgetsBindingObserver {
  final _search = TextEditingController();
  final _focus = FocusNode();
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
    if (widget.start == PosStart.none) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.start == PosStart.scan) {
        _scanToCart();
      } else {
        _focus.requestFocus();
      }
    });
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
      _note('الباركود $code غير مسجل لأي دواء. ابحث بالاسم.');
      return;
    }
    _add(await s.medicines.stockOf(found.single.id));
  }

  /// نفس الباركود لأكثر من دواء (أُضيف على جهازين): يختار البائع من النتائج.
  void _chooseSame(String code) {
    _search.text = code.trim();
    _onQuery(code);
    _note('الباركود مسجل لأكثر من دواء. اختر الدواء من القائمة.');
  }

  /// [details]: ضغط على الدواء نفسه، فتُعرض تفاصيله دائمًا. المسح بالباركود
  /// يضيف مباشرة ما له وحدة واحدة.
  Future<void> _add(MedicineStock found, {bool details = false}) async {
    final m = _withFreed(found);
    if (m.sellableQty <= 0 && !details) {
      Sounds.instance.play(Sfx.error);
      _note('"${m.medicine.tradeName}" غير متوفر الآن');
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
        : await pickSaleUnit(
            context,
            m,
            units,
            onSplit: canSplit ? () => _split(m) : null,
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
      _note(
        'الكمية المتوفرة من "${med.tradeName}" هي '
        '${describeQty(m.sellableQty, med.saleUnits)} فقط',
      );
    } else if (moved != null) {
      _note(
        'خلصت كمية "${med.tradeName}" على سعر ${moved.$1.format()}، '
        'والباقي بسعر ${moved.$2.format()}',
      );
    }
  }

  /// تقسيم العلبة من صفحة البيع، ثم سؤال الوحدة من جديد.
  Future<void> _split(MedicineStock m) async {
    if (cart.lines.any((l) => l.medicineId == m.medicine.id)) {
      _note('احذف "${m.medicine.tradeName}" من السلة أولًا ثم قسّم العلبة');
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

  void _note(String msg) => showNote(context, msg);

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
      _note('الكمية المتوفرة ${cart.maxQty(l)}${_unitOf(l)} فقط');
      return;
    }
    // أكثر مما بقي بهذا السعر: يكمل بالسعر التالي.
    final max = cart.maxQty(l);
    cart.setQty(l.key, max);
    await _addUnits(l.medicineId, l.unit ?? '', l.factor, q - max);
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
      if (mounted) _note('تعذر فحص تداخلات الأدوية: ${userMessage(e)}');
      return (true, const <CartAlert>[]);
    }
    if (stops.isEmpty || !mounted) return (true, stops);
    return (await confirmAlerts(context, stops), stops);
  }

  Future<void> _checkout() async {
    if (cart.isEmpty || _saving) return;
    final method = cart.method;
    if (method == 'credit' && cart.customerId == null) {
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
        was.paymentMethod == method &&
        was.total == cart.total.agorot &&
        was.customerId == cart.customerId;
    // الملاحظة هي صاحب الدفعة الإلكترونية، وما كُتب قبلها يبقى إن بقيت الطريقة.
    var note = was?.paymentMethod == method ? was?.note : null;
    if (confirmed) {
      note = cart.payer?.text ?? note;
    } else if (electronicMethods.contains(method)) {
      final payer = await confirmElectronicPayment(
        context,
        method: method,
        amount: cart.total,
        payer: cart.payer,
        onTyped: (p) => cart.payer = p.isEmpty ? null : p,
      );
      if (payer == null) {
        // لم يصل الإشعار بعد: اسم صاحب الدفعة يبقى ظاهرًا في السلة.
        if (mounted) setState(() {});
        return;
      }
      confirmed = true;
      note = payer.text;
    } else if (method == 'credit') {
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
        method: method,
        discount: cart.discount,
        extra: cart.extra,
        customerId: cart.customerId,
        electronicConfirmed: confirmed,
        note: note,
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
      if (!_touchTyping) _focus.requestFocus();
      await _afterSale(result!);
      if (mounted && result!.priceNotices.isNotEmpty) {
        await _showPriceNotices(result!.priceNotices);
      }
    }
  }

  /// خلصت كمية بسعر وصار البيع بسعر آخر.
  Future<void> _showPriceNotices(List<String> notices) => showSheet<void>(
    context,
    title: 'تغيّر سعر البيع',
    builder: (sheet) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(notices.join('\n\n')),
        const SizedBox(height: 18),
        FilledButton(
          onPressed: () => Navigator.pop(sheet),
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
    showSuccess(
      context,
      message,
      sound: false,
      action: 'طباعة',
      onAction: () {
        if (mounted) printInvoice(context, r.invoiceId);
      },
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
    final day = await pickDay(
      context,
      _day,
      title: 'تاريخ البيع',
      last: DateTime.now(),
    );
    if (day == null) return;
    cart.soldOn = widget.editing == null && day == todayLocal() ? null : day;
  }

  /// وقت البحث: السلة في سطر واحد فوق لوحة المفاتيح.
  Widget _compactBar(BuildContext context) => BottomAction(
    child: Row(
      children: [
        Expanded(
          child: Text(
            'السلة (${cart.lines.length}): ${cart.total.format()}',
            style: context.texts.titleMedium,
          ),
        ),
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size(120, 46)),
          onPressed: _closeSearch,
          child: const Text('السلة والدفع'),
        ),
      ],
    ),
  );

  Widget _resultList() => FutureBuilder<List<MedicineStock>>(
    future: _results,
    builder: (context, snap) {
      final list = snap.data ?? const <MedicineStock>[];
      if (snap.connectionState == ConnectionState.done && list.isEmpty) {
        return const EmptyState(
          icon: Icons.search_off,
          text: 'لا نتائج',
          hint: 'جرّب جزءًا من الاسم التجاري أو العلمي',
        );
      }
      return ListView(
        padding: pagePadding(context, top: 12),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        children: [
          if (list.isNotEmpty)
            Shelf(
              margin: EdgeInsets.zero,
              children: [for (final m in list) _result(context, m)],
            ),
        ],
      );
    },
  );

  Widget _result(BuildContext context, MedicineStock m) {
    final out = m.sellableQty <= 0;
    final faint = out ? Theme.of(context).disabledColor : null;
    return ListTile(
      title: Text(
        m.medicine.tradeName,
        style: context.texts.titleMedium?.copyWith(fontSize: 16, color: faint),
      ),
      subtitle: Text(
        joinText([
          out
              ? 'غير متوفر'
              : 'المتوفر ${describeQty(m.sellableQty, m.medicine.saleUnits)}',
          m.medicine.scientificName,
        ]),
        style: out ? TextStyle(color: faint) : null,
      ),
      trailing: Text(
        m.hasPriceTiers ? 'أكثر من سعر' : Money(m.medicine.salePrice).format(),
        style: context.texts.titleMedium?.copyWith(fontSize: 16, color: faint),
      ),
      onTap: () => _add(m, details: true),
    );
  }

  Widget _cartList(BuildContext context) => ListView(
    padding: pagePadding(context, top: 12),
    children: [
      Shelf(
        margin: EdgeInsets.zero,
        children: [
          for (final l in cart.lines)
            _CartRow(
              key: ValueKey(l.key),
              line: l,
              onOpen: () => _details(l.medicineId),
              onLess: () => cart.setQty(l.key, l.qty - 1),
              onMore: () {
                if (!cart.setQty(l.key, l.qty + 1)) {
                  _addUnits(l.medicineId, l.unit ?? '', l.factor, 1);
                }
              },
              onQty: () => _editQty(l),
            ),
        ],
      ),
      CartAlertStrip(medicineIds: {for (final l in cart.lines) l.medicineId}),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final ctx = SessionScope.of(context);
    final canDate = can(ctx, Permission.voidInvoices);
    return ListenableBuilder(
      listenable: cart,
      builder: (context, _) {
        final old = _day != todayLocal();
        return Scaffold(
          appBar: BoxBar(
            title: widget.title ?? 'البيع',
            collapsed: _searching,
            actions: [
              if (canDate && !old)
                IconButton(
                  tooltip: 'بيع بتاريخ سابق',
                  icon: const Icon(Icons.event_outlined),
                  onPressed: _pickDay,
                ),
              if (widget.onSaved == null)
                TextButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const SalesHistoryScreen(),
                    ),
                  ),
                  child: const Text('فواتير البيع'),
                ),
              const SizedBox(width: 4),
            ],
            bottom: SearchCapsule(
              strong: true,
              hint: 'ابحث بالاسم أو امسح الباركود',
              controller: _search,
              focusNode: _focus,
              onChanged: _onQuery,
              onSubmitted: _onSubmitted,
              onClose: _touchTyping ? _closeSearch : null,
              onScan: _scanToCart,
            ),
          ),
          body: Column(
            children: [
              // تاريخ قديم يبقى ظاهرًا كي لا تُسجل فاتورة اليوم فيه.
              if (old)
                _DayStrip(
                  day: _day,
                  onChange: canDate ? _pickDay : null,
                  onToday: widget.onSaved == null
                      ? () => cart.soldOn = null
                      : null,
                ),
              Expanded(
                child: _results != null
                    ? _resultList()
                    : cart.isEmpty
                    ? EmptyState(
                        icon: Icons.shopping_cart_outlined,
                        text: 'السلة فارغة',
                        hint: widget.editing == null
                            ? 'ابحث عن دواء أو امسح الباركود'
                            : 'أضف دواء ثم احفظ، أو ارجع بلا تعديل',
                      )
                    : _cartList(context),
              ),
              if (_searching && !cart.isEmpty) _compactBar(context),
            ],
          ),
          bottomNavigationBar: _searching || cart.isEmpty
              ? null
              : CheckoutPanel(
                  cart: cart,
                  canDiscount: can(ctx, Permission.giveDiscount),
                  action: widget.editing == null
                      ? 'إتمام البيع'
                      : 'حفظ التعديل',
                  busy: _saving,
                  onDone: _checkout,
                  onProblem: _note,
                ),
        );
      },
    );
  }
}

/// سطر في السلة: الاسم ومجموعه، ثم سعر الواحدة وعددها.
class _CartRow extends StatelessWidget {
  const _CartRow({
    super.key,
    required this.line,
    required this.onOpen,
    required this.onLess,
    required this.onMore,
    required this.onQty,
  });
  final CartLine line;
  final VoidCallback onOpen;
  final VoidCallback onLess;
  final VoidCallback onMore;
  final VoidCallback onQty;

  @override
  Widget build(BuildContext context) {
    final t = context.texts;
    final unit = line.unit;
    return InkWell(
      onTap: onOpen,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: Text(bidi(line.name), style: t.titleMedium)),
                const SizedBox(width: 12),
                Text(line.total.format(), style: t.titleMedium),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: Text(
                    // سعر الواحدة يُكتب حين يختلف عن مجموع السطر.
                    line.qty == 1
                        ? ''
                        : unit == null
                        ? 'الواحد ${line.unitPrice.format()}'
                        : 'ال$unit ${line.unitPrice.format()}',
                    style: t.bodyMedium?.copyWith(
                      color: context.appColors.muted,
                    ),
                  ),
                ),
                QtyStepper(
                  text: unit == null ? '${line.qty}' : '${line.qty} $unit',
                  last: line.qty == 1,
                  onLess: onLess,
                  onMore: onMore,
                  onText: onQty,
                  minWidth: 72,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// البيع يُسجل بتاريخ غير اليوم.
class _DayStrip extends StatelessWidget {
  const _DayStrip({required this.day, this.onChange, this.onToday});
  final String day;
  final VoidCallback? onChange;
  final VoidCallback? onToday;

  @override
  Widget build(BuildContext context) {
    final x = context.appColors;
    return Material(
      color: x.warningContainer,
      child: Padding(
        padding: pagePadding(context, top: 4, bottom: 4),
        child: Row(
          children: [
            Icon(Icons.event_outlined, size: 20, color: x.onWarningContainer),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'تاريخ البيع: ${fullDayText(day)}',
                style: context.texts.titleSmall?.copyWith(
                  color: x.onWarningContainer,
                ),
              ),
            ),
            if (onChange != null)
              TextButton(onPressed: onChange, child: const Text('تغيير')),
            if (onToday != null)
              TextButton(onPressed: onToday, child: const Text('رجوع لليوم')),
          ],
        ),
      ),
    );
  }
}
