import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../core/categories.dart';
import '../../../core/medical.dart';
import '../../../core/permissions.dart';
import '../../../core/plural.dart';
import '../../../core/units.dart';
import '../../../data/repo/medical_index.dart';
import '../../../data/repo/medicines_repo.dart';
import '../../../data/reports/reports_service.dart';
import '../../theme.dart';
import '../../widgets/category_picker.dart';
import '../../widgets/common.dart';
import '../../widgets/demo_stop.dart';
import '../../widgets/live.dart';
import '../../widgets/medical_widgets.dart';
import '../../widgets/search_scaffold.dart';
import '../barcode_scanner_screen.dart';
import '../reports/report_view_screen.dart';
import 'health_screen.dart';
import 'import_medicines_screen.dart';
import 'medicine_detail_screen.dart';
import 'medicine_form_screen.dart';

/// الأدوية كلها: كمية كل دواء وسعره، وما يحتاج انتباهًا بضغطة.
class InventoryScreen extends StatefulWidget {
  const InventoryScreen({super.key, this.initialFilter = StockFilter.all});
  final StockFilter initialFilter;

  @override
  State<InventoryScreen> createState() => _InventoryScreenState();
}

class _InventoryScreenState extends State<InventoryScreen> {
  final _search = TextEditingController();
  late StockFilter _filter = widget.initialFilter;
  bool _hidden = false;

  /// رمز رئيسي أو فرعي، أو [uncategorized]، أو null للكل.
  String? _category;

  /// يناسب كل هؤلاء معًا.
  Set<Patient> _suits = const {};

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _push(Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  Future<void> _pickCategory() async {
    final picked = await pickCategory(
      context,
      selected: _category,
      filter: true,
    );
    if (picked != null && mounted) setState(() => _category = picked.$1);
  }

  Future<void> _pickSuits() async {
    final picked = await showSheet<Set<Patient>>(
      context,
      title: 'دواء يناسب',
      subtitle: 'تظهر الأدوية التي كُتب لها «مناسب» واعتمدها الصيدلي فقط.',
      builder: (_) => _SuitsForm(_suits),
    );
    if (picked != null && mounted) setState(() => _suits = picked);
  }

  /// مسح باركود: يفتح الدواء مباشرة، وإلا يعرض الرقم في البحث.
  Future<void> _scan() async {
    final code = await scanBarcode(context, title: 'امسح باركود الدواء');
    if (code == null || !mounted) return;
    final found = await AppScope.of(context).medicines.findByBarcode(code);
    if (!mounted) return;
    if (found.length == 1) {
      await _push(MedicineDetailScreen(medicineId: found.single.id));
    } else {
      _search.text = code.trim();
    }
  }

  void _clear() => setState(() {
    _filter = StockFilter.all;
    _hidden = false;
    _category = null;
    _suits = const {};
  });

  bool get _narrowed =>
      _filter != StockFilter.all ||
      _hidden ||
      _category != null ||
      _suits.isNotEmpty;

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final today = TodayScope.of(context); // الصلاحية تُحسب من جديد كل يوم.
    final manage = can(ctx, Permission.manageInventory);
    return Live<AlertCounts>(
      on: today,
      watch: s.medicines.watchAlertCounts,
      builder: (context, counts) => SearchScaffold(
        title: 'الأدوية',
        strength: Strength(
          counts == null ? '—' : '${counts.medicines}',
          label: 'دواء في الصيدلية',
        ),
        actions: [
          PopupMenuButton<Widget>(
            tooltip: 'المزيد',
            onSelected: (page) {
              if (page is ImportMedicinesScreen &&
                  stoppedInDemo(context, 'استيراد من Excel')) {
                return;
              }
              _push(page);
            },
            itemBuilder: (_) => [
              if (can(ctx, Permission.viewReports))
                const PopupMenuItem(
                  value: ReportViewScreen(kind: ReportKind.inventory),
                  child: Text('طباعة المخزون'),
                ),
              if (manage && can(ctx, Permission.viewCosts))
                const PopupMenuItem(
                  value: HealthScreen(),
                  child: Text('فحص الأرباح والكميات'),
                ),
              if (manage)
                const PopupMenuItem(
                  value: ImportMedicinesScreen(),
                  child: Text('استيراد من Excel'),
                ),
            ],
          ),
        ],
        hint: 'ابحث بالاسم أو الباركود',
        controller: _search,
        onScan: _scan,
        floatingActionButton: !manage
            ? null
            : FloatingActionButton.extended(
                onPressed: () => _push(const MedicineFormScreen()),
                icon: const Icon(Icons.add),
                label: const Text('دواء جديد'),
              ),
        builder: (context, query) => _suits.isEmpty
            ? _list(query, today, counts, null)
            : MedicalIndexBuilder(
                builder: (_, index) => index == null
                    ? const Center(child: CircularProgressIndicator())
                    : _list(query, today, counts, index),
              ),
      ),
    );
  }

  Widget _list(
    String query,
    String today,
    AlertCounts? counts,
    MedicalIndex? index,
  ) {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final wanted = {
      for (final p in _suits)
        for (final t in p.topics) t: 'ok',
    };
    return Live<List<MedicineStock>>(
      on: (query, _filter, _hidden, _category, today),
      watch: () => s.medicines.watchStock(
        query: query,
        filter: _filter,
        includeArchived: _hidden,
        category: _category,
      ),
      builder: (context, found) {
        if (found == null) {
          return const Center(child: CircularProgressIndicator());
        }
        final list = index == null
            ? found
            : [
                for (final x in found)
                  if (index.matches(x.medicine, wanted)) x,
              ];
        return ShelfListView(
          bottom: 96,
          top: [
            if (query.isEmpty || _narrowed) _filters(counts),
            if (list.isEmpty)
              _empty(query)
            else if (query.isNotEmpty || _narrowed)
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(4, 12, 0, 8),
                child: Text(
                  medicinesText(list.length),
                  style: context.texts.bodyMedium,
                ),
              )
            else
              const SizedBox(height: 14),
          ],
          count: list.length,
          row: (i) => MedicineRow(
            list[i],
            showCost: can(ctx, Permission.viewPurchasePrice),
            onTap: () => _push(
              _filter == StockFilter.unsplit &&
                      can(ctx, Permission.manageInventory)
                  ? MedicineFormScreen(existing: list[i].medicine)
                  : MedicineDetailScreen(medicineId: list[i].medicine.id),
            ),
          ),
        );
      },
    );
  }

  Widget _empty(String query) => _narrowed
      ? EmptyState(
          icon: Icons.filter_alt_off_outlined,
          text: query.isEmpty
              ? 'لا دواء بهذا الاختيار'
              : 'لا دواء بهذا الاسم ضمن اختيارك',
          action: 'عرض كل الأدوية',
          onAction: _clear,
        )
      : query.isNotEmpty
      ? const EmptyState(
          icon: Icons.search_off,
          text: 'لا دواء بهذا الاسم أو الباركود',
          hint: 'جرّب جزءًا من الاسم',
        )
      : const EmptyState(
          icon: Icons.medication_outlined,
          text: 'لا أدوية بعد',
          hint:
              'أضف أدويتك واحدًا واحدًا من «دواء جديد»، أو كلها مرة واحدة من '
              '«استيراد من Excel» في القائمة فوق.',
        );

  /// ما يُضيّق القائمة، في صف واحد يُسحب جانبيًا.
  Widget _filters(AlertCounts? c) {
    Widget toggle(String label, bool on, VoidCallback tap) => ChoiceChip(
      label: Text(label),
      selected: on,
      showCheckmark: false,
      onSelected: (_) => tap(),
    );
    String counted(String label, int n) => n == 0 ? label : '$label ($n)';
    Widget state(StockFilter f, String label) => toggle(
      label,
      _filter == f,
      () => setState(() => _filter = _filter == f ? StockFilter.all : f),
    );
    final category = MedicineCategory.parse(_category);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      clipBehavior: Clip.none,
      child: Row(
        spacing: 8,
        children: [
          toggle(
            _category == null
                ? 'التصنيف'
                : category?.subLabel ?? category?.mainLabel ?? 'بلا تصنيف',
            _category != null,
            _pickCategory,
          ),
          state(StockFilter.lowStock, counted('كمية قليلة', c?.lowStock ?? 0)),
          state(
            StockFilter.nearExpiry,
            counted('تنتهي قريبًا', c?.nearExpiry ?? 0),
          ),
          state(StockFilter.expired, counted('منتهية', c?.expired ?? 0)),
          toggle(
            _suits.isEmpty
                ? 'يناسب…'
                : 'يناسب ${_suits.map((p) => p.label).join(' و')}',
            _suits.isNotEmpty,
            _pickSuits,
          ),
          state(StockFilter.unsplit, 'بلا شريط أو حبة'),
          toggle('المخفية', _hidden, () => setState(() => _hidden = !_hidden)),
        ],
      ),
    );
  }
}

/// اختيار من يناسبه الدواء. يعيد المجموعة، أو null إن أُغلقت النافذة.
class _SuitsForm extends StatefulWidget {
  const _SuitsForm(this.initial);
  final Set<Patient> initial;

  @override
  State<_SuitsForm> createState() => _SuitsFormState();
}

class _SuitsFormState extends State<_SuitsForm> {
  late final _picked = {...widget.initial};

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ChipWrap(
        children: [
          for (final p in Patient.values)
            FilterChip(
              label: Text(p.label),
              selected: _picked.contains(p),
              showCheckmark: false,
              onSelected: (on) =>
                  setState(() => on ? _picked.add(p) : _picked.remove(p)),
            ),
        ],
      ),
      const SizedBox(height: 20),
      FilledButton(
        onPressed: () => Navigator.pop(context, _picked),
        child: Text(_picked.isEmpty ? 'عرض كل الأدوية' : 'عرض الأدوية'),
      ),
    ],
  );
}

/// دواء في القائمة: اسمه وسعره، وكميته، وما يحتاج انتباهًا فيه.
class MedicineRow extends StatelessWidget {
  const MedicineRow(
    this.s, {
    super.key,
    this.showCost = false,
    required this.onTap,
  });
  final MedicineStock s;
  final bool showCost;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.texts;
    final m = s.medicine;
    // السعر بأكبر وحدة: «العلبة 47 ₪» أوضح من سعر الحبة.
    final unit = m.saleUnits.last;
    final name = unit.name.isEmpty ? '' : 'ال${unit.name} ';
    final sci = m.scientificName;
    final about = sci != null && sci != m.tradeName
        ? sci
        : MedicineCategory.parse(m.category)?.subLabel;
    final tags = [
      if (s.hasExpired)
        Tag('منتهي ${describeQty(s.expiredQty, m.saleUnits)}', tint: Tint.bad),
      if (s.hasNearExpiry)
        Tag('ينتهي ${expiryText(s.nearestExpiry!)}', tint: Tint.warn),
      if (s.isLowStock && !s.isOutOfStock)
        const Tag('كمية قليلة', tint: Tint.warn),
      if (s.hasPriceTiers) const Tag('له أكثر من سعر', tint: Tint.info),
      if (m.archived) const Tag('مخفي'),
    ];
    return ListTile(
      onTap: onTap,
      title: Text(bidi(m.tradeName)),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (about != null)
            Text(bidi(about), maxLines: 1, overflow: TextOverflow.ellipsis),
          Text(
            showCost
                ? '$nameشراء ${m.costOf(unit.factor).format()}، '
                      'بيع ${unit.price.format()}'
                : '$name${unit.price.format()}',
          ),
          if (tags.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Wrap(spacing: 6, runSpacing: 6, children: tags),
            ),
        ],
      ),
      trailing: s.isOutOfStock
          ? const Tag('نفد', tint: Tint.bad)
          : ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 120),
              child: Text(
                describeQty(s.sellableQty, m.saleUnits),
                textAlign: TextAlign.end,
                style: t.titleMedium,
              ),
            ),
    );
  }
}
