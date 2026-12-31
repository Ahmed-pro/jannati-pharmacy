import 'package:material_ui/material_ui.dart';

import '../../theme.dart';

import '../../../app_services.dart';
import '../../../core/categories.dart';
import '../../../core/medical.dart';
import '../../../core/money.dart';
import '../../../core/units.dart';
import '../../../core/permissions.dart';
import '../../../data/repo/medical_index.dart';
import '../../../data/repo/medicines_repo.dart';
import '../../widgets/common.dart';
import '../../widgets/medical_widgets.dart';
import '../barcode_scanner_screen.dart';
import 'medicine_detail_screen.dart';
import 'health_screen.dart';
import 'medicine_form_screen.dart';

const _filterLabels = {
  StockFilter.all: 'الكل',
  StockFilter.lowStock: 'نقص المخزون',
  StockFilter.nearExpiry: 'قرب الانتهاء',
  StockFilter.expired: 'منتهية',
  StockFilter.unsplit: 'علب بدون تقسيم',
};

class InventoryScreen extends StatefulWidget {
  const InventoryScreen({super.key, this.initialFilter = StockFilter.all});
  final StockFilter initialFilter;

  @override
  State<InventoryScreen> createState() => _InventoryScreenState();
}

class _InventoryScreenState extends State<InventoryScreen> {
  final _search = TextEditingController();
  late StockFilter _filter = widget.initialFilter;
  bool _archived = false;

  /// رمز رئيسي أو فرعي، أو [uncategorized]، أو null للكل.
  String? _category;

  /// خصائص مطلوبة كلها معًا: «مناسب للحامل» و«لا يسبب النعاس».
  Map<Topic, String> _traits = const {};

  Future<void> _pickTraits() async {
    final picked = await showModalBottomSheet<Map<Topic, String>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _TraitSheet(_traits),
    );
    if (picked != null && mounted) setState(() => _traits = picked);
  }

  Future<void> _pickCategory() async {
    final used = await AppScope.of(context).medicines.usedCategories();
    if (!mounted) return;
    final picked = await showModalBottomSheet<(String?,)>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheet) => _CategorySheet(selected: _category, used: used),
    );
    if (picked != null && mounted) setState(() => _category = picked.$1);
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  /// مسح باركود: يفتح الصنف مباشرة، وإلا يعرض الرقم في البحث.
  Future<void> _scan() async {
    final code = await scanBarcode(context, title: 'امسح باركود الدواء');
    if (code == null || !mounted) return;
    await _openByBarcode(code);
  }

  Future<void> _openByBarcode(String code) async {
    final found = await AppScope.of(context).medicines.findByBarcode(code);
    if (!mounted) return;
    if (found.length != 1) {
      setState(() => _search.text = code.trim());
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MedicineDetailScreen(medicineId: found.single.id),
      ),
    );
  }

  /// المعلومات الطبية تُقرأ فقط عند البحث بالخصائص.
  Widget _filtered(Widget Function(MedicalIndex?) list) => _traits.isEmpty
      ? list(null)
      : MedicalIndexBuilder(builder: (_, index) => list(index));

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    TodayScope.of(context); // الصلاحية تُحسب من جديد كل يوم.
    return Scaffold(
      floatingActionButton: can(ctx, Permission.manageInventory)
          ? FloatingActionButton.extended(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const MedicineFormScreen()),
              ),
              icon: const Icon(Icons.add),
              label: const Text('صنف جديد'),
            )
          : null,
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _search,
                    onChanged: (_) => setState(() {}),
                    onSubmitted: (v) {
                      if (v.trim().isNotEmpty) _openByBarcode(v);
                    },
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(
                      hintText: 'ابحث بالاسم أو الباركود',
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: _search.text.isEmpty
                          ? null
                          : IconButton(
                              icon: const Icon(Icons.clear),
                              onPressed: () => setState(_search.clear),
                            ),
                    ),
                  ),
                ),
                if (can(ctx, Permission.manageInventory) &&
                    can(ctx, Permission.viewCosts))
                  IconButton(
                    tooltip: 'فحص الأرباح والمخزون',
                    icon: const Icon(Icons.health_and_safety_outlined),
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const HealthScreen(),
                      ),
                    ),
                  )
                else
                  const SizedBox(width: 8),
                IconButton.filled(
                  tooltip: 'مسح الباركود بالكاميرا',
                  iconSize: 28,
                  style: IconButton.styleFrom(minimumSize: const Size(56, 56)),
                  onPressed: _scan,
                  icon: const Icon(Icons.photo_camera_outlined),
                ),
              ],
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: FilterChip(
                    avatar: const Icon(Icons.category_outlined, size: 18),
                    label: Text(
                      _category == null
                          ? 'التصنيف'
                          : MedicineCategory.parse(_category)?.subLabel ??
                                categoryLabel(_category) ??
                                'بلا تصنيف',
                    ),
                    showCheckmark: false,
                    selected: _category != null,
                    onSelected: (_) => _pickCategory(),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: FilterChip(
                    avatar: const Icon(
                      Icons.medical_information_outlined,
                      size: 18,
                    ),
                    label: Text(
                      _traits.isEmpty
                          ? 'خصائص الدواء'
                          : 'خصائص الدواء (${_traits.length})',
                    ),
                    showCheckmark: false,
                    selected: _traits.isNotEmpty,
                    onSelected: (_) => _pickTraits(),
                  ),
                ),
                for (final f in StockFilter.values)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: ChoiceChip(
                      label: Text(_filterLabels[f]!),
                      selected: _filter == f,
                      onSelected: (_) => setState(() => _filter = f),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: FilterChip(
                    label: const Text('المؤرشفة'),
                    selected: _archived,
                    onSelected: (v) => setState(() => _archived = v),
                  ),
                ),
              ],
            ),
          ),
          if (_traits.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text(
                '${[for (final e in _traits.entries) '${e.key.label}: ${e.key.value(e.value)!.label}'].join('، ')}. '
                'تظهر الأدوية التي لها معلومة معتمدة فقط.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          Expanded(
            child: _filtered(
              (index) => StreamBuilder<List<MedicineStock>>(
                stream: s.medicines.watchStock(
                  query: _search.text,
                  filter: _filter,
                  includeArchived: _archived,
                  category: _category,
                ),
                builder: (context, snap) {
                  final found = snap.data;
                  final items = _traits.isEmpty
                      ? found
                      : index == null
                      ? null
                      : found
                            ?.where((x) => index.matches(x.medicine, _traits))
                            .toList();
                  if (items == null) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (items.isEmpty) {
                    return const EmptyState(
                      icon: Icons.medication_outlined,
                      text: 'لا توجد أصناف',
                    );
                  }
                  return ListView.separated(
                    padding: const EdgeInsets.only(bottom: 88),
                    itemCount: items.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (_, i) => _MedicineTile(
                      items[i],
                      split:
                          _filter == StockFilter.unsplit &&
                          can(ctx, Permission.manageInventory),
                      showCost: can(ctx, Permission.viewPurchasePrice),
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// اختيار التصنيف للفلتر: الرئيسي يعرض كل فروعه، أو فرع واحد منه.
class _CategorySheet extends StatelessWidget {
  const _CategorySheet({required this.selected, required this.used});
  final String? selected;
  final List<String> used;

  @override
  Widget build(BuildContext context) {
    Widget option(String? code, String label, {bool sub = false}) => ListTile(
      dense: sub,
      contentPadding: EdgeInsetsDirectional.only(start: sub ? 32 : 16, end: 16),
      title: Text(label),
      selected: selected == code,
      trailing: selected == code ? const Icon(Icons.check) : null,
      onTap: () => Navigator.pop(context, (code,)),
    );
    final open = MedicineCategory.parse(selected)?.main;
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.8,
      maxChildSize: 0.95,
      builder: (_, scroll) => ListView(
        controller: scroll,
        children: [
          option(null, 'كل التصنيفات'),
          option(uncategorized, 'بلا تصنيف'),
          const Divider(height: 1),
          for (final m in medicineCategories)
            ExpansionTile(
              key: ValueKey(m.code),
              initiallyExpanded: m.code == open,
              title: Text(m.label),
              children: [
                option(m.code, 'الكل من هذا التصنيف', sub: true),
                for (final s in m.subs.entries)
                  option('${m.code}/${s.key}', s.value, sub: true),
                for (final code in used)
                  if (MedicineCategory.parse(code) case final c?
                      when c.main == m.code &&
                          c.sub != null &&
                          !m.subs.containsKey(c.sub))
                    option(code, c.subLabel!, sub: true),
              ],
            ),
        ],
      ),
    );
  }
}

/// اختيار الخصائص المطلوبة. يعيد null إن أُغلق دون تأكيد.
class _TraitSheet extends StatefulWidget {
  const _TraitSheet(this.initial);
  final Map<Topic, String> initial;

  @override
  State<_TraitSheet> createState() => _TraitSheetState();
}

class _TraitSheetState extends State<_TraitSheet> {
  late final _wanted = {...widget.initial};

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.85,
      maxChildSize: 0.95,
      builder: (_, scroll) => Column(
        children: [
          Expanded(
            child: ListView(
              controller: scroll,
              padding: const EdgeInsets.all(16),
              children: [
                for (final topic in Topic.values)
                  if (topic.values_ case final values?) ...[
                    Text(topic.label, style: t.textTheme.titleSmall),
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final v in values.reversed)
                          ChoiceChip(
                            label: Text(v.label),
                            selected: _wanted[topic] == v.code,
                            onSelected: (on) => setState(
                              () => on
                                  ? _wanted[topic] = v.code
                                  : _wanted.remove(topic),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                  ],
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(context, <Topic, String>{}),
                  child: const Text('بدون خصائص'),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton(
                    onPressed: () => Navigator.pop(context, _wanted),
                    child: const Text('عرض الأدوية'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MedicineTile extends StatelessWidget {
  const _MedicineTile(this.s, {this.split = false, this.showCost = false});

  final bool showCost;

  /// الضغط يفتح التعديل مباشرة بدل تفاصيل الصنف.
  final bool split;
  final MedicineStock s;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final m = s.medicine;
    final warn = <Widget>[
      if (s.hasExpired) _Tag('منتهي: ${s.expiredQty}', t.colorScheme.error),
      if (s.hasNearExpiry)
        _Tag('قريب الانتهاء: ${s.nearExpiryQty}', context.appColors.warning),
      if (s.isLowStock) _Tag('نقص', context.appColors.warning),
      if (s.hasPriceTiers) _Tag('أكثر من سعر', t.colorScheme.primary),
      if (m.archived) _Tag('مؤرشف', t.colorScheme.outline),
    ];
    return ListTile(
      onTap: () => split
          ? Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => MedicineFormScreen(existing: m),
              ),
            )
          : Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => MedicineDetailScreen(medicineId: m.id),
              ),
            ),
      title: Text(
        m.tradeName,
        style: const TextStyle(fontWeight: FontWeight.bold),
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (m.scientificName != null && m.scientificName != m.tradeName)
            Text(m.scientificName!),
          if (MedicineCategory.parse(m.category) case final c?)
            Text(
              c.subLabel ?? c.mainLabel,
              style: TextStyle(color: t.colorScheme.primary, fontSize: 12),
            ),
          if (warn.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Wrap(spacing: 6, runSpacing: 4, children: warn),
            ),
        ],
      ),
      trailing: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(
            describeQty(s.sellableQty, m.saleUnits),
            style: t.textTheme.titleLarge?.copyWith(
              color: s.isOutOfStock ? t.colorScheme.error : null,
            ),
          ),
          Text(
            [
              if (showCost) 'شراء ${Money(m.purchasePrice).format()}',
              showCost
                  ? 'بيع ${Money(m.salePrice).format()}'
                  : Money(m.salePrice).format(),
              if (m.packUnits != null) 'لكل ${m.unit}',
            ].join(' • '),
            style: t.textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag(this.text, this.color);
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.1),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Text(text, style: TextStyle(color: color, fontSize: 12)),
  );
}
