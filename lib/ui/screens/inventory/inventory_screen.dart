import 'package:material_ui/material_ui.dart';

import '../../theme.dart';

import '../../../app_services.dart';
import '../../../core/money.dart';
import '../../../core/units.dart';
import '../../../core/permissions.dart';
import '../../../data/repo/medicines_repo.dart';
import '../../widgets/common.dart';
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
          Expanded(
            child: StreamBuilder<List<MedicineStock>>(
              stream: s.medicines.watchStock(
                query: _search.text,
                filter: _filter,
                includeArchived: _archived,
              ),
              builder: (context, snap) {
                final items = snap.data;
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
          if (m.scientificName != null) Text(m.scientificName!),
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
