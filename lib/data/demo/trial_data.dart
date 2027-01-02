/// صيدلية وهمية للنسخة التجريبية وحدها: الأدوية التجريبية ومعها غيرها،
/// وكميات أكبر، وشهر كامل من المبيعات.
///
/// كل شيء يُسجل عبر الخدمات الحقيقية بالترتيب الزمني كأنه صار في يومه، فتتفق
/// أرقام الفواتير والتقارير والمخزون بأي تاريخ. لا يستدعيها إلا تجهيز النسخة
/// التجريبية، فلا تدخل التطبيق الكامل، ومنها عينة المعلومات الطبية.
library;

import 'dart:math';

import '../../core/clock.dart';
import '../../core/dates.dart';
import '../../core/dosing.dart';
import '../../core/ids.dart';
import '../../core/medical.dart';
import '../../core/money.dart';
import '../../core/payment_methods.dart';
import '../../core/session.dart';
import '../db/database.dart';
import '../repo/cashbox_service.dart';
import '../repo/customers_repo.dart';
import '../repo/employees_service.dart';
import '../repo/expenses_service.dart';
import '../repo/medical_repo.dart';
import '../repo/medicines_repo.dart';
import '../repo/purchases_service.dart';
import '../repo/sales_service.dart';
import '../repo/stock_service.dart';
import '../repo/suppliers_repo.dart';
import 'demo_data.dart';

const trialMeds = [
  ...demoMeds,
  DemoMed(
    'Adol 500mg 24 Tabs',
    'Paracetamol',
    '10.00',
    '7.00',
    'analgesic/simple',
    DrugForm.tablet,
  ),
  DemoMed(
    'Panadol Baby 120mg/5ml 100ml',
    'Paracetamol',
    '18.00',
    '12.00',
    'analgesic/simple',
    DrugForm.suspension,
    unit: 'قارورة',
  ),
  DemoMed(
    'Nurofen Children 100mg/5ml 150ml',
    'Ibuprofen',
    '28.00',
    '19.50',
    'analgesic/nsaid',
    DrugForm.suspension,
    unit: 'قارورة',
  ),
  DemoMed(
    'Ibuprofen 400mg 30 Tabs',
    'Ibuprofen',
    '11.00',
    '6.90',
    'analgesic/nsaid',
    DrugForm.tablet,
  ),
  DemoMed(
    'Cataflam 50mg 20 Tabs',
    'Diclofenac potassium',
    '1.50',
    '0.75',
    'analgesic/nsaid',
    DrugForm.tablet,
    min: 40,
    unit: 'حبة',
    packs: [('شريط', 10, '12.00'), ('علبة', 20, '22.00')],
  ),
  DemoMed(
    'Ponstan Forte 500mg 20 Tabs',
    'Mefenamic acid',
    '1.50',
    '0.80',
    'analgesic/nsaid',
    DrugForm.tablet,
    min: 40,
    unit: 'حبة',
    packs: [('شريط', 10, '13.00'), ('علبة', 20, '24.00')],
  ),
  DemoMed(
    'Voltaren Emulgel 1% 50g',
    'Diclofenac',
    '32.00',
    '22.00',
    'analgesic/topical',
    DrugForm.gel,
    unit: 'جل',
  ),
  DemoMed(
    'Arcoxia 90mg 14 Tabs',
    'Etoricoxib',
    '65.00',
    '47.00',
    'analgesic/nsaid',
    DrugForm.tablet,
    min: 5,
  ),
  DemoMed(
    'Augmentin 457mg/5ml 70ml',
    'Amoxicillin + Clavulanic acid',
    '42.00',
    '30.00',
    'antiinfective/antibiotic',
    DrugForm.suspension,
    min: 5,
    unit: 'قارورة',
  ),
  DemoMed(
    'Zithromax 250mg 6 Caps',
    'Azithromycin',
    '39.00',
    '28.00',
    'antiinfective/antibiotic',
    DrugForm.capsule,
  ),
  DemoMed(
    'Zithromax 200mg/5ml 15ml',
    'Azithromycin',
    '34.00',
    '24.00',
    'antiinfective/antibiotic',
    DrugForm.suspension,
    unit: 'قارورة',
  ),
  DemoMed(
    'Ciprobay 500mg 10 Tabs',
    'Ciprofloxacin',
    '42.00',
    '30.00',
    'antiinfective/antibiotic',
    DrugForm.tablet,
  ),
  DemoMed(
    'Flagyl 500mg 20 Tabs',
    'Metronidazole',
    '1.00',
    '0.50',
    'antiinfective/antibiotic',
    DrugForm.tablet,
    min: 40,
    unit: 'حبة',
    packs: [('شريط', 10, '9.00'), ('علبة', 20, '16.00')],
  ),
  DemoMed(
    'Centrum Adults 30 Tabs',
    'Multivitamins + Minerals',
    '65.00',
    '46.00',
    'supplement/multi',
    DrugForm.tablet,
    min: 5,
  ),
  DemoMed(
    'Vitamin D3 1000 IU 90 Caps',
    'Cholecalciferol',
    '45.00',
    '30.00',
    'supplement/vitamin',
    DrugForm.capsule,
  ),
  DemoMed(
    'Folic Acid 5mg 30 Tabs',
    'Folic acid',
    '12.00',
    '7.50',
    'supplement/vitamin',
    DrugForm.tablet,
  ),
  DemoMed(
    'Feroglobin 30 Caps',
    'Iron + Zinc + B vitamins',
    '42.00',
    '29.00',
    'supplement/mineral',
    DrugForm.capsule,
  ),
  DemoMed(
    'Omega-3 1000mg 60 Caps',
    'Fish oil',
    '70.00',
    '48.00',
    'supplement/herbal',
    DrugForm.capsule,
    min: 5,
  ),
  DemoMed(
    'Similac Gain 1 400g',
    'Infant formula',
    '42.00',
    '34.00',
    'supplement/milk',
    DrugForm.other,
    discount: false,
    unit: 'حليب أطفال',
  ),
  DemoMed(
    'Zyrtec Oral Solution 1mg/ml 75ml',
    'Cetirizine',
    '26.00',
    '18.00',
    'respiratory/allergy',
    DrugForm.syrup,
    unit: 'قارورة',
  ),
  DemoMed(
    'Cetirizine 10mg 20 Tabs',
    'Cetirizine',
    '14.00',
    '8.00',
    'respiratory/allergy',
    DrugForm.tablet,
  ),
  DemoMed(
    'Telfast 120mg 15 Tabs',
    'Fexofenadine',
    '36.00',
    '25.00',
    'respiratory/allergy',
    DrugForm.tablet,
    min: 5,
  ),
  DemoMed(
    'Symbicort Turbuhaler 160/4.5',
    'Budesonide + Formoterol',
    '135.00',
    '102.00',
    'respiratory/asthma',
    DrugForm.inhaler,
    min: 3,
    unit: 'بخاخ',
  ),
  DemoMed(
    'Singulair 10mg 28 Tabs',
    'Montelukast',
    '72.00',
    '52.00',
    'respiratory/asthma',
    DrugForm.tablet,
    min: 5,
  ),
  DemoMed(
    'Prospan Syrup 100ml',
    'Ivy leaf extract',
    '30.00',
    '20.00',
    'respiratory/cough',
    DrugForm.syrup,
    unit: 'قارورة',
  ),
  DemoMed(
    'Gaviscon Advance 150ml',
    'Sodium alginate + Potassium bicarbonate',
    '28.00',
    '19.00',
    'digestive/acid',
    DrugForm.suspension,
    unit: 'قارورة',
  ),
  DemoMed(
    'Motilium 10mg 30 Tabs',
    'Domperidone',
    '1.20',
    '0.60',
    'digestive/nausea',
    DrugForm.tablet,
    min: 60,
    unit: 'حبة',
    packs: [('شريط', 10, '10.00'), ('علبة', 30, '27.00')],
  ),
  DemoMed(
    'ORS Sachets 10',
    'Oral rehydration salts',
    '15.00',
    '9.00',
    'digestive/diarrhea',
    DrugForm.sachet,
  ),
  DemoMed(
    'Buscopan 10mg 20 Tabs',
    'Hyoscine butylbromide',
    '1.50',
    '0.85',
    'digestive/spasm',
    DrugForm.tablet,
    min: 40,
    unit: 'حبة',
    packs: [('شريط', 10, '13.00'), ('علبة', 20, '25.00')],
  ),
  DemoMed(
    'Duphalac Syrup 200ml',
    'Lactulose',
    '30.00',
    '21.00',
    'digestive/laxative',
    DrugForm.syrup,
    unit: 'قارورة',
  ),
  DemoMed(
    'Norvasc 5mg 30 Tabs',
    'Amlodipine',
    '45.00',
    '32.00',
    'cardiometabolic/pressure',
    DrugForm.tablet,
    discount: false,
  ),
  DemoMed(
    'Crestor 10mg 28 Tabs',
    'Rosuvastatin',
    '75.00',
    '55.00',
    'cardiometabolic/cholesterol',
    DrugForm.tablet,
    min: 5,
    discount: false,
  ),
  DemoMed(
    'Januvia 100mg 28 Tabs',
    'Sitagliptin',
    '130.00',
    '99.00',
    'cardiometabolic/diabetes_oral',
    DrugForm.tablet,
    min: 3,
    discount: false,
  ),
  DemoMed(
    'Lantus SoloStar 5 Pens',
    'Insulin glargine',
    '230.00',
    '180.00',
    'cardiometabolic/insulin',
    DrugForm.injection,
    min: 3,
    discount: false,
  ),
  DemoMed(
    'Plavix 75mg 28 Tabs',
    'Clopidogrel',
    '85.00',
    '62.00',
    'bone_blood_immune/clotting',
    DrugForm.tablet,
    min: 5,
    discount: false,
  ),
  DemoMed(
    'Lasix 40mg 20 Tabs',
    'Furosemide',
    '14.00',
    '9.00',
    'renal/diuretic',
    DrugForm.tablet,
  ),
  DemoMed(
    'Euthyrox 50mcg 100 Tabs',
    'Levothyroxine',
    '35.00',
    '24.00',
    'women_hormones/thyroid',
    DrugForm.tablet,
    min: 5,
  ),
  DemoMed(
    'Bepanthen Ointment 30g',
    'Dexpanthenol',
    '28.00',
    '19.00',
    'skin_eye_ent/skin',
    DrugForm.ointment,
    unit: 'مرهم',
  ),
  DemoMed(
    'Tobrex Eye Drops 5ml',
    'Tobramycin',
    '26.00',
    '18.00',
    'skin_eye_ent/eye',
    DrugForm.eyeDrops,
    unit: 'قطرة عين',
  ),
  DemoMed(
    'Systane Ultra Eye Drops 10ml',
    'Polyethylene glycol + Propylene glycol',
    '48.00',
    '34.00',
    'skin_eye_ent/eye',
    DrugForm.eyeDrops,
    min: 5,
    unit: 'قطرة عين',
  ),
  DemoMed(
    'Betadine Solution 10% 120ml',
    'Povidone-iodine',
    '22.00',
    '14.00',
    'supplies/antiseptic',
    DrugForm.lotion,
    unit: 'قارورة',
  ),
  DemoMed(
    'Digital Thermometer',
    null,
    '25.00',
    '14.00',
    'supplies/device',
    DrugForm.other,
    min: 5,
    unit: 'جهاز/أداة',
  ),
  DemoMed(
    'Accu-Chek Active 50 Strips',
    null,
    '78.00',
    '58.00',
    'supplies/device',
    DrugForm.other,
    min: 5,
  ),
  DemoMed(
    'Syringe 5ml 100 Pcs',
    null,
    '1.00',
    '0.40',
    'supplies/injection',
    DrugForm.other,
    min: 50,
    unit: 'قطعة',
    packs: [('علبة', 100, '70.00')],
  ),
];

/// كمية قليلة عن قصد، فتظهر في «نواقص»: اسم الدواء ← كميته.
const _low = {
  'Nexium 40mg 14 Tabs': 3,
  'Augmentin 457mg/5ml 70ml': 4,
  'Telfast 120mg 15 Tabs': 0,
  'Lantus SoloStar 5 Pens': 2,
};

/// قريبة الانتهاء: اسم الدواء ← بعد كم يوم.
const _near = {
  'Brufen 400mg 30 Tabs': 25,
  'Claritine 10mg 10 Tabs': 40,
  'Folic Acid 5mg 30 Tabs': 70,
};

/// منتهية: اسم الدواء ← (الكمية، منذ كم يوم).
const _expired = {'Panadol 500mg 24 Tabs': (4, 20), 'ORS Sachets 10': (6, 5)};

/// المادة، الملغ، لكل كم مل.
typedef _Strength = (String, double, double?);

/// تركيز ما له معلومات طبية في العينة، كما هو مكتوب على علبته.
const _strengths = <String, List<_Strength>>{
  'Panadol 500mg 24 Tabs': [('Paracetamol', 500.0, null)],
  'Panadol Extra 24 Tabs': [
    ('Paracetamol', 500.0, null),
    ('Caffeine', 65.0, null),
  ],
  'Adol 500mg 24 Tabs': [('Paracetamol', 500.0, null)],
  'Panadol Baby 120mg/5ml 100ml': [('Paracetamol', 120.0, 5.0)],
  'Brufen 400mg 30 Tabs': [('Ibuprofen', 400.0, null)],
  'Ibuprofen 400mg 30 Tabs': [('Ibuprofen', 400.0, null)],
  'Nurofen Children 100mg/5ml 150ml': [('Ibuprofen', 100.0, 5.0)],
  'Zyrtec 10mg 10 Tabs': [('Cetirizine', 10.0, null)],
  'Cetirizine 10mg 20 Tabs': [('Cetirizine', 10.0, null)],
  'Zyrtec Oral Solution 1mg/ml 75ml': [('Cetirizine', 1.0, 1.0)],
  'Aspirin Protect 100mg 30 Tabs': [('Aspirin', 100.0, null)],
};

const _suppliers = [
  SupplierInput(name: 'Pharma Care Co.', phone: '0599000111'),
  SupplierInput(name: 'Al-Quds Medical Supplies', phone: '0599000222'),
  SupplierInput(name: 'Nablus Drug Store', phone: '0599000333'),
  SupplierInput(name: 'Al-Amal Drug Store'),
  SupplierInput(name: 'Jericho Health Supplies'),
];

/// الاسم، الجوال، سقف الدين.
const _customers = [
  ('أبو محمد', '0598111222', '500'),
  ('أم خالد', '0598333444', null),
  ('عيادة د. سعيد', null, null),
  ('أبو أحمد', null, '400'),
  ('أم يوسف', null, null),
  ('أبو سامر', null, null),
  ('أم ليان', null, '300'),
  ('مركز النور الطبي', null, null),
  ('أبو علي', null, null),
];

/// لا يتجاوز دين زبون هذا المبلغ، فيبقى تحت كل السقوف.
final _maxDebt = Money.parse('250');

const _historyDays = 30;

/// وقت الحدث الذي يُسجل الآن.
class _EventClock extends Clock {
  DateTime at = DateTime.now();

  @override
  int nowMs() => at.millisecondsSinceEpoch;

  @override
  String todayLocal() => formatDate(at);
}

/// يملأ قاعدة فارغة. [ctx] للمالك.
Future<void> loadTrialData(AppDatabase db, SessionContext ctx) =>
    db.transaction(() => _Trial(db, ctx).load());

class _Trial {
  _Trial(this.db, this.ctx);

  final AppDatabase db;
  final SessionContext ctx;
  final clock = _EventClock();
  final now = DateTime.now();
  late final today = formatDate(now);

  /// نفس الأرقام في كل تحميل.
  final _random = Random(20);

  late final medicines = MedicinesRepo(db, clock: clock);
  late final stock = StockService(db, clock: clock);
  late final purchases = PurchasesService(db, clock: clock);
  late final sales = SalesService(db, clock: clock);
  late final customers = CustomersRepo(db, clock: clock);
  late final suppliers = SuppliersRepo(db, clock: clock);
  late final expenses = ExpensesService(db, clock: clock);
  late final employees = EmployeesService(db, clock: clock);

  final _events = <(DateTime, Future<void> Function())>[];
  final supplierIds = <String>[];
  final customerIds = <String>[];

  /// معرّف كل دواء في [trialMeds]، وما بقي منه صالحًا للبيع.
  final ids = <String>[];
  final left = <int>[];

  DateTime _day(int ago, [int hour = 9, int minute = 0]) =>
      DateTime(now.year, now.month, now.day - ago, hour, minute);

  void _on(DateTime at, Future<void> Function() run) => _events.add((at, run));

  /// وقت مضى من اليوم: [quarters] أرباع ساعة قبل الآن، وأقرب إن فُتح البرنامج
  /// بعد منتصف الليل بقليل.
  DateTime _earlier(num quarters) {
    final worked = now.difference(_day(0, 0));
    const span = Duration(hours: 2);
    return now.subtract((worked < span ? worked : span) * (quarters / 8));
  }

  Future<void> load() async {
    final lastMonth = monthStart(addDays(monthStart(today), -1));
    final opened = DateTime.parse('$lastMonth 08:00');
    final first = _day(_historyDays + 1, 8);
    clock.at = opened.isBefore(first) ? opened : first;

    await _stockUp();
    await _sampleMedicalInfo();
    await _staff(lastMonth);
    _tradingDays();
    _bills(lastMonth);
    _salesToday();

    _events.sort((a, b) => a.$1.compareTo(b.$1));
    for (final (at, run) in _events) {
      if (at.isAfter(now)) continue;
      clock.at = at;
      await run();
    }
  }

  // ───────────────────────── قبل أول يوم بيع ─────────────────────────

  Future<void> _stockUp() async {
    await CashboxService(db, clock: clock).recordCashOperation(
      ctx,
      kind: 'opening',
      amount: Money.parse('8000'),
      note: 'رصيد افتتاحي (بيانات تجريبية)',
    );
    for (final s in _suppliers) {
      supplierIds.add(await suppliers.create(ctx, s));
    }
    for (final (name, phone, limit) in _customers) {
      customerIds.add(
        await customers.create(
          ctx,
          CustomerInput(
            name: name,
            phone: phone,
            creditLimit: limit == null ? null : Money.parse(limit),
          ),
        ),
      );
    }

    final medical = MedicalRepo(db, clock: clock);
    for (final (i, m) in trialMeds.indexed) {
      final id = await medicines.create(
        ctx,
        m.input(
          i,
          supplierIds[i % supplierIds.length],
          ingredients: [
            for (final (name, amount, per)
                in _strengths[m.name] ?? const <_Strength>[])
              Ingredient(
                await medical.substanceId(ctx, name),
                amount: amount,
                unit: 'mg',
                per: per,
              ),
          ],
        ),
      );
      ids.add(id);
      final qty = _low[m.name] ?? _boxes(m) * m.units.last.factor;
      left.add(qty);
      if (qty > 0) {
        await stock.addOpeningStock(
          ctx,
          medicineId: id,
          batchNo: 'LOT${2400 + i}',
          expiryInput: switch (_near[m.name]) {
            final days? => formatDate(_day(-days)),
            null => monthsAhead(9 + i % 14),
          },
          qty: qty,
          unitCost: Money.parse(m.cost),
        );
      }
      if (_expired[m.name] case (final qty, final days)?) {
        await stock.addOpeningStock(
          ctx,
          medicineId: id,
          batchNo: 'LOT1999',
          expiryInput: formatDate(_day(days)),
          qty: qty,
          unitCost: Money.parse(m.cost),
        );
      }
    }
  }

  /// كم علبة منه: الأرخص أكثر.
  int _boxes(DemoMed m) {
    final price = m.units.last.price.agorot;
    return price < 2000
        ? 110
        : price < 4000
        ? 75
        : price < 8000
        ? 40
        : 14;
  }

  // ───────────────────────── المبيعات والمشتريات ─────────────────────────

  void _tradingDays() {
    for (var ago = _historyDays; ago >= 1; ago--) {
      final friday = _day(ago).weekday == DateTime.friday;
      final invoices = friday ? 4 : 7 + _random.nextInt(4);
      for (var n = 0; n < invoices; n++) {
        final minutes = friday
            ? 16 * 60 + _random.nextInt(5 * 60)
            : 8 * 60 + 30 + _random.nextInt(13 * 60);
        _on(_day(ago, 0, minutes), _randomSale);
      }
    }
    // فاتورة شراء كل بضعة أيام: كاش، أو نصفها، أو على الحساب.
    for (final (n, ago) in const [28, 25, 21, 17, 13, 10, 7, 3].indexed) {
      _on(_day(ago, 11, 20), () => _purchase(n));
    }
    _on(_earlier(5.5), () => _purchase(8));
    for (final ago in const [21, 13, 6]) {
      _on(_day(ago, 19, 10), _collectDebts);
      _on(_day(ago, 12, 40), _paySuppliers);
    }
  }

  /// مواقع الأدوية مكررة بقدر طلبها: الأرخص يُطلب أكثر.
  late final _demand = [
    for (final (i, m) in trialMeds.indexed)
      if (!_low.containsKey(m.name))
        for (var n = m.units.last.price.agorot; n < 32000; n *= 2) i,
  ];

  Future<void> _randomSale() async {
    final basket = <int>{};
    final wanted = 1 + _random.nextInt(4);
    while (basket.length < wanted) {
      basket.add(_demand[_random.nextInt(_demand.length)]);
    }
    final lines = <(int, int, int)>[];
    for (final i in basket) {
      final units = trialMeds[i].units;
      final unit = units.length == 1 ? 0 : _random.nextInt(units.length);
      final cheap = units[unit].price.agorot < 4000;
      final qty = unit == 0 && units.length > 1
          ? 2 + _random.nextInt(5)
          : cheap && _random.nextInt(3) == 0
          ? 2
          : 1;
      // تبقى الكمية فوق الحد الأدنى: النواقص محددة في [_low].
      if (left[i] - units[unit].factor * qty > trialMeds[i].min) {
        lines.add((i, unit, qty));
      }
    }
    if (lines.isEmpty) return;
    final total = _totalOf(lines);
    final allow = lines.every((l) => trialMeds[l.$1].discount);
    await _sell(
      lines,
      method: switch (_random.nextInt(100)) {
        < 60 => 'cash',
        < 73 => 'palpay',
        < 84 => 'jawwal_pay',
        < 89 => 'bank_transfer',
        _ => 'credit',
      },
      customer: _random.nextInt(customerIds.length),
      discount: allow && total.agorot > 6000 && _random.nextInt(5) == 0
          ? Money(total.agorot % 500 == 0 ? 500 : total.agorot % 500)
          : const Money.zero(),
    );
  }

  Money _totalOf(List<(int, int, int)> lines) => lines.fold(
    const Money.zero(),
    (sum, l) => sum + trialMeds[l.$1].units[l.$2].price.times(l.$3),
  );

  /// [lines]: الدواء، وحدة البيع، العدد. [customer] للدين وحده.
  Future<void> _sell(
    List<(int, int, int)> lines, {
    String method = 'cash',
    int customer = 0,
    Money discount = const Money.zero(),
  }) async {
    final owes = customerIds[customer];
    if (method == 'credit' &&
        await customers.balance(owes) + _totalOf(lines) > _maxDebt) {
      method = 'cash';
    }
    await sales.post(
      ctx,
      SaleRequest(
        id: newId(),
        lines: [
          for (final (i, unit, qty) in lines)
            SaleLineRequest(
              medicineId: ids[i],
              qty: qty,
              unitPrice: trialMeds[i].units[unit].price,
              saleUnit: trialMeds[i].units[unit].name,
              factor: trialMeds[i].units[unit].factor,
            ),
        ],
        method: method,
        customerId: method == 'credit' ? owes : null,
        discount: discount,
        electronicConfirmed: electronicMethods.contains(method),
      ),
    );
    for (final (i, unit, qty) in lines) {
      left[i] -= trialMeds[i].units[unit].factor * qty;
    }
  }

  Future<void> _purchase(int n) async {
    final supplier = n % supplierIds.length;
    final own = [
      for (final (i, m) in trialMeds.indexed)
        if (i % supplierIds.length == supplier && !_low.containsKey(m.name)) i,
    ]..shuffle(_random);
    final lines = [
      for (final i in own.take(6))
        PurchaseLineInput(
          medicineId: ids[i],
          batchNo: 'B${3100 + n * 10 + i % 10}',
          expiryInput: monthsAhead(24 + i % 9),
          qty:
              max(3, _boxes(trialMeds[i]) ~/ 8) *
              trialMeds[i].units.last.factor,
          unitCost: Money.parse(trialMeds[i].cost),
        ),
    ];
    final total = lines.fold(const Money.zero(), (sum, l) => sum + l.total);
    await purchases.post(
      ctx,
      PurchaseDraft(
        supplierId: supplierIds[supplier],
        supplierInvoiceNo: 'INV-${1001 + n}',
        invoiceDate: formatDate(clock.at),
        lines: lines,
        paidAmount: switch (n % 3) {
          0 => total,
          1 => Money(total.agorot ~/ 20000 * 10000),
          _ => const Money.zero(),
        },
      ),
    );
    for (final l in lines) {
      left[ids.indexOf(l.medicineId)] += l.qty;
    }
  }

  /// كل زبون عليه مبلغ يدفع نصفه تقريبًا.
  Future<void> _collectDebts() async {
    for (final (n, id) in customerIds.indexed) {
      final half = (await customers.balance(id)).agorot ~/ 2000 * 1000;
      if (half < 2000) continue;
      await customers.recordCollection(
        ctx,
        id: newId(),
        customerId: id,
        amount: Money(half),
        method: n.isEven ? 'cash' : 'palpay',
        electronicConfirmed: n.isOdd,
      );
    }
  }

  Future<void> _paySuppliers() async {
    for (final id in supplierIds) {
      final half = (await suppliers.balance(id)).agorot ~/ 20000 * 10000;
      if (half < 30000) continue;
      await suppliers.recordPayment(
        ctx,
        supplierId: id,
        amount: Money(half),
        method: 'cash',
      );
    }
  }

  /// فواتير اليوم نفسها في البيانات التجريبية: الدواء بترتيبه، ثم العدد.
  void _salesToday() {
    void sell(
      int n,
      List<(int, int)> items, {
      String method = 'cash',
      int customer = 0,
      String discount = '0',
    }) => _on(
      _earlier(8 - n),
      () => _sell(
        [for (final (i, qty) in items) (i, 0, qty)],
        method: method,
        customer: customer,
        discount: Money.parse(discount),
      ),
    );

    sell(1, [(0, 2), (4, 1)]);
    sell(2, [(2, 1)], method: 'palpay');
    sell(3, [(8, 1), (15, 2)], discount: '2');
    sell(4, [(11, 2), (14, 1)], method: 'credit');
    sell(5, [(3, 1), (16, 1)], method: 'jawwal_pay');
    sell(6, [(5, 1)], method: 'credit', customer: 1);
    sell(7, [(1, 3)]);
  }

  // ───────────────────────── المصروفات والموظفون ─────────────────────────

  void _bills(String lastMonth) {
    void bill(DateTime at, String category, String amount, String what) => _on(
      at,
      () => expenses.record(
        ctx,
        id: newId(),
        categoryId: defaultExpenseCategories.entries
            .firstWhere((e) => e.value == category)
            .key,
        amount: Money.parse(amount),
        date: formatDate(clock.at),
        method: 'cash',
        description: what,
      ),
    );

    for (final month in [lastMonth, monthStart(today)]) {
      final due = DateTime.parse('${addDays(month, 4)} 10:30');
      bill(due, 'إيجار', '1500', 'إيجار الشهر');
    }
    bill(_day(16, 12), 'مياه', '65', 'فاتورة المياه');
    bill(_day(9, 12), 'كهرباء', '320', 'فاتورة الكهرباء');
    bill(_earlier(2.5), 'مصروفات أخرى', '45', 'أدوات تنظيف');
  }

  Future<void> _staff(String lastMonth) async {
    final pays = <(String, String, String, String, String?)>[
      ('سارة أحمد', 'monthly', '3500', lastMonth, '0597000111'),
      ('محمد خليل', 'hourly', '25', formatDate(_day(12)), null),
      ('عمر ناصر', 'weekly', '280', formatDate(_day(24)), null),
    ];
    final [sara, mohammad, omar] = [
      for (final (name, type, rate, hired, phone) in pays)
        await employees.create(
          ctx,
          EmployeeInput(name: name, phone: phone, hireDate: hired),
          payType: type,
          rate: Money.parse(rate),
        ),
    ];

    void work(String id, int ago, int from, int to) {
      if (_day(ago).weekday == DateTime.friday) return;
      _on(
        _day(ago, to, 5),
        () => employees.addShifts(ctx, id, [
          (
            start: _day(ago, from).millisecondsSinceEpoch,
            end: _day(ago, to).millisecondsSinceEpoch,
          ),
        ]),
      );
    }

    for (var ago = 24; ago >= 1; ago--) {
      work(omar, ago, 9, 13);
      if (ago <= 11) work(mohammad, ago, 16, 21);
    }

    void salary(DateTime at, String id, String to, String amount) => _on(
      at,
      () => employees.paySalary(
        ctx,
        id: newId(),
        employeeId: id,
        to: to,
        amount: Money.parse(amount),
        method: 'cash',
      ),
    );

    // الشهر الماضي لسارة وباقي منه 500، وأول أسبوعين لعمر.
    final lastDay = monthEnd(lastMonth);
    salary(DateTime.parse('$lastDay 21:15'), sara, lastDay, '3000');
    for (final ago in const [18, 11]) {
      salary(_day(ago, 21, 20), omar, formatDate(_day(ago)), '280');
    }
    _on(
      _day(2, 14, 15),
      () => employees.pay(
        ctx,
        id: newId(),
        employeeId: sara,
        amount: Money.parse('200'),
        method: 'cash',
        advance: true,
        note: 'سلفة',
      ),
    );
    _on(
      _day(3, 20, 45),
      () => employees.adjust(
        ctx,
        id: newId(),
        employeeId: omar,
        amount: Money.parse('40'),
        deduction: true,
        note: 'غياب يوم',
      ),
    );
  }

  // ───────────────────────── عينة المعلومات الطبية ─────────────────────────

  /// أربع مواد مما كُتب من مصدره (النشرة أو دليل الأدوية)، ومكان اسم الصيدلي
  /// مكتوب فيه أنها مثال. لا تُضف هنا معلومة بلا مصدر.
  Future<void> _sampleMedicalInfo() async {
    final repo = MedicalRepo(db, clock: clock);
    Future<MedicalSubject> substance(String name, String aliases) async {
      final old = MedicalRepo.findIn(await repo.substances(), name);
      return MedicalSubject.substance(
        await repo.saveSubstance(ctx, old: old, name: name, aliases: aliases),
      );
    }

    Future<void> facts(
      MedicalSubject subject,
      (String, String) from,
      Map<Topic, (String?, String)> values,
    ) async {
      for (final MapEntry(key: topic, value: (value, detail))
          in values.entries) {
        await repo.saveFact(
          ctx,
          subject,
          topic,
          MedicalInput(
            value: value,
            detail: detail,
            route: DrugRoute.oral,
            source: from.$1,
            sourceUrl: from.$2,
          ),
        );
      }
    }

    Future<void> dose(
      MedicalSubject subject,
      (String, String) from,
      DoseRule rule,
    ) => repo.saveDose(
      ctx,
      subject,
      rule,
      MedicalInput(route: DrugRoute.oral, source: from.$1, sourceUrl: from.$2),
    );

    (String, String) label(String name, String id) => (
      'نشرة FDA لمادة $name',
      'https://dailymed.nlm.nih.gov/dailymed/drugInfo.cfm?setid=$id',
    );
    const years2 = Age(2, AgeUnit.year);
    const years12 = Age(12, AgeUnit.year);

    /// جرعات نشرة الأطفال: بالوزن من سنتين إلى 12 سنة، وما دونها للطبيب.
    Future<void> byWeight(
      MedicalSubject subject,
      (String, String) from,
      List<double> mg, {
      required int times,
      required double gap,
      String? note,
    }) async {
      const bands = [10.9, 16.4, 21.8, 27.3, 32.7, 43.5];
      await dose(
        subject,
        from,
        const DoseRule(
          verdict: DoseVerdict.doctor,
          ageTo: years2,
          note: 'تحت سنتين: اسأل الطبيب',
        ),
      );
      await dose(
        subject,
        from,
        DoseRule(
          verdict: DoseVerdict.doctor,
          ageFrom: years2,
          ageTo: years12,
          weightTo: bands.first,
          note: 'أقل من 10.9 كغ: اسأل الطبيب',
        ),
      );
      for (final (i, amount) in mg.indexed) {
        await dose(
          subject,
          from,
          DoseRule(
            verdict: DoseVerdict.dose,
            ageFrom: years2,
            ageTo: years12,
            weightFrom: bands[i],
            weightTo: bands[i + 1],
            byWeight: false,
            min: amount,
            max: amount,
            timesMin: 1,
            timesMax: times,
            gapHours: gap,
            maxSingle: amount,
            maxDaily: amount * times,
            note: note,
          ),
        );
      }
    }

    final paracetamol = await substance(
      'Paracetamol',
      'باراسيتامول، أسيتامينوفين، Acetaminophen',
    );
    final paracetamolChild = label(
      'Acetaminophen (Children’s)',
      '333f6231-3778-4c1f-9558-2afddca22c86',
    );
    const askFirst = ('caution', 'اسأل الطبيب أو الصيدلي قبل الاستعمال');
    await facts(
      paracetamol,
      label('Acetaminophen', '0005aafa-08f8-4990-a54d-cc097195708f'),
      {
        Topic.pregnancy1: askFirst,
        Topic.pregnancy2: askFirst,
        Topic.pregnancy3: askFirst,
        Topic.lactation: askFirst,
      },
    );
    await facts(paracetamol, paracetamolChild, {
      Topic.sideEffects: (
        null,
        'نادرًا تفاعلات جلدية شديدة. انتبه لأدوية ثانية فيها باراسيتامول',
      ),
    });
    await byWeight(
      paracetamol,
      paracetamolChild,
      [160, 240, 320, 400, 480],
      times: 5,
      gap: 4,
    );

    final ibuprofen = await substance('Ibuprofen', 'إيبوبروفين');
    final ibuprofenLabel = label(
      'Ibuprofen',
      '00872852-680a-41b3-901b-b991b12a176d',
    );
    const byDoctor = ('caution', 'حسب رأي الطبيب');
    await facts(ibuprofen, ibuprofenLabel, {
      Topic.pregnancy1: byDoctor,
      Topic.pregnancy2: byDoctor,
      Topic.pregnancy3: ('avoid', 'يُتجنب من الأسبوع 30'),
      Topic.lactation: byDoctor,
      Topic.elderly: ('caution', 'بحذر'),
    });
    await byWeight(
      ibuprofen,
      label('Ibuprofen (Children’s)', '009dde4c-d944-4206-8c9f-35bc8fd92715'),
      [100, 150, 200, 250, 300],
      times: 4,
      gap: 6,
      note: 'كل 6 إلى 8 ساعات',
    );

    final cetirizine = await substance('Cetirizine', 'سيتريزين');
    const egyptian = (
      'هيئة الدواء المصرية، دليل أدوية الجهاز التنفسي 2026، ص 2-6',
      'https://edaegypt.gov.eg/media/pejljjxb/respiratory-medicines-formulary-2026_.pdf',
    );
    await facts(cetirizine, egyptian, {
      Topic.pregnancy1: byDoctor,
      Topic.pregnancy2: byDoctor,
      Topic.pregnancy3: byDoctor,
      Topic.lactation: ('avoid', 'غير مفضل مع الرضاعة'),
      Topic.sideEffects: (null, 'نعاس، صداع، جفاف الفم'),
    });
    await dose(
      cetirizine,
      egyptian,
      const DoseRule(
        verdict: DoseVerdict.doctor,
        ageTo: years2,
        note: 'تحت سنتين: اسأل الطبيب',
      ),
    );
    for (final (from, to, mg, times, note) in const [
      (2.0, 6.0, 2.5, 1, null),
      (6.0, 12.0, 5.0, 2, 'أو 10 ملغ مرة وحدة باليوم'),
      (12.0, 18.0, 10.0, 1, null),
    ]) {
      await dose(
        cetirizine,
        egyptian,
        DoseRule(
          verdict: DoseVerdict.dose,
          ageFrom: Age(from, AgeUnit.year),
          ageTo: Age(to, AgeUnit.year),
          byWeight: false,
          min: mg,
          max: mg,
          timesMin: 1,
          timesMax: times,
          gapHours: times == 1 ? null : 12,
          maxSingle: mg,
          maxDaily: mg * times,
          note: note,
        ),
      );
    }

    final aspirin = await substance('Aspirin', 'أسبرين، أسيتيل ساليسيليك');
    const askDoctor = ('caution', 'اسأل الطبيب');
    await facts(
      aspirin,
      label('Aspirin', '0058175f-3474-40c3-a046-6cfaec86d84b'),
      {
        Topic.pregnancy1: askDoctor,
        Topic.pregnancy2: askDoctor,
        Topic.pregnancy3: ('avoid', 'ممنوع بآخر 3 أشهر إلا بأمر الطبيب'),
        Topic.lactation: askDoctor,
        Topic.children: (
          'avoid',
          'لا يُعطى للأطفال والمراهقين مع الجدري أو الإنفلونزا (متلازمة '
              'راي)، وتحت 12 سنة بأمر الطبيب',
        ),
        Topic.sideEffects: (null, 'ممكن يسبب نزيف معدة شديد'),
      },
    );
    await repo.saveInteraction(
      ctx,
      aspirin.id,
      ibuprofen.id,
      Severity.major,
      MedicalInput(
        detail:
            'غير منصوح بهم مع بعض: خطر نزيف معدة، وممكن يضعف حماية '
            'الأسبرين للقلب.',
        source: ibuprofenLabel.$1,
        sourceUrl: ibuprofenLabel.$2,
      ),
    );
    await repo.approve(ctx, await repo.all(), pharmacist: 'مثال للعرض فقط');
  }
}
