import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../core/categories.dart';
import '../../../core/dates.dart';
import '../../../core/permissions.dart';
import '../../../core/units.dart';
import '../../../data/db/database.dart';
import '../../../data/repo/medical_index.dart';
import '../../../data/repo/medicines_repo.dart';
import '../../../data/repo/price_tiers.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/damage_sheet.dart';
import '../../widgets/live.dart';
import '../medical/medicine_info_screen.dart';
import 'medicine_form_screen.dart';

/// وجه علبة الدواء: كم موجود منه، وأسعاره، وصلاحياته، ومعلوماته، وحركاته.
class MedicineDetailScreen extends StatelessWidget {
  const MedicineDetailScreen({super.key, required this.medicineId});
  final String medicineId;

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return Live<MedicineStock>(
      watch: () => s.medicines.watchStockOf(medicineId),
      builder: (context, st) => st == null
          ? const Scaffold(body: Center(child: CircularProgressIndicator()))
          : _page(context, st),
    );
  }

  Widget _page(BuildContext context, MedicineStock st) {
    final ctx = SessionScope.of(context);
    final manage = can(ctx, Permission.manageInventory);
    final showCost = can(ctx, Permission.viewPurchasePrice);
    final m = st.medicine;
    return Scaffold(
      appBar: BoxBar(
        title: m.tradeName,
        entity: true,
        strength: st.isOutOfStock
            ? const Strength('نفد', label: 'لا كمية للبيع', tint: Tint.bad)
            : Strength(
                describeQty(st.sellableQty, m.saleUnits),
                label: st.isLowStock ? 'كمية قليلة' : 'في المخزون',
                tint: st.isLowStock ? Tint.warn : Tint.info,
              ),
        actions: [
          if (manage)
            PopupMenuButton<VoidCallback>(
              tooltip: 'المزيد',
              onSelected: (act) => act(),
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: () => _setHidden(context, m),
                  child: Text(m.archived ? 'إرجاع للقائمة' : 'إخفاء الدواء'),
                ),
                PopupMenuItem(
                  value: () => _delete(context, m),
                  child: Text(
                    'حذف الدواء نهائيًا',
                    style: TextStyle(color: context.colors.error),
                  ),
                ),
              ],
            ),
        ],
      ),
      bottomNavigationBar: !manage
          ? null
          : BottomAction(
              child: FilledButton(
                onPressed: () => _edit(context, m),
                child: const Text('تعديل الدواء والكمية'),
              ),
            ),
      body: ListView(
        padding: pagePadding(context, top: 14),
        children: [
          if (m.archived)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Shelf(
                margin: EdgeInsets.zero,
                children: [
                  ListTile(
                    title: const Text('هذا الدواء مخفي'),
                    subtitle: const Text('لا يظهر في البيع ولا في البحث'),
                    trailing: !manage
                        ? null
                        : TextButton(
                            onPressed: () => _setHidden(context, m),
                            child: const Text('إرجاع'),
                          ),
                  ),
                ],
              ),
            ),
          Shelf(
            title: 'الأسعار',
            margin: EdgeInsets.zero,
            children: [
              for (final u in m.saleUnits.reversed)
                _PriceRow(m, u, showCost: showCost),
            ],
          ),
          _Batches(
            st,
            showCost: showCost,
            onEdit: manage ? () => _edit(context, m) : null,
            onDamage: manage ? (b) => _damage(context, b, m) : null,
          ),
          Shelf(
            children: [
              ListTile(
                leading: const Icon(Icons.medical_information_outlined),
                title: const Text('المعلومات الطبية والبدائل'),
                subtitle: const Text('الحامل والأطفال والجرعات'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => MedicineInfoScreen(medicineId: m.id),
                  ),
                ),
              ),
            ],
          ),
          Shelf(
            title: 'عن الدواء',
            divided: false,
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
            children: [
              if (m.scientificName != null && m.scientificName != m.tradeName)
                InfoRow('الاسم العلمي', m.scientificName!),
              if (m.drugForm case final f?) InfoRow('الشكل', f.label),
              if (MedicineCategory.parse(m.category) case final c?)
                InfoRow('التصنيف', c.subLabel ?? c.mainLabel),
              if (m.barcode != null) InfoRow('الباركود', m.barcode!),
              if (m.manufacturer != null) InfoRow('الشركة', m.manufacturer!),
              InfoRow(
                'تنبيه قلة الكمية',
                m.minStock == 0
                    ? 'بلا تنبيه'
                    : 'عند ${describeQty(m.minStock, m.saleUnits)}',
              ),
              InfoRow('الخصم', m.allowDiscount ? 'مسموح' : 'غير مسموح'),
            ],
          ),
          _Moves(medicineId, units: m.saleUnits),
        ],
      ),
    );
  }

  Future<void> _edit(BuildContext context, Medicine m) => Navigator.of(context)
      .push(
        MaterialPageRoute<void>(
          builder: (_) => MedicineFormScreen(existing: m),
        ),
      );

  Future<void> _delete(BuildContext context, Medicine m) async {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final st = await s.medicines.stockOf(m.id);
    if (!context.mounted ||
        !await confirmDialog(
          context,
          title: 'حذف ${bidi(m.tradeName)}؟',
          message:
              '${st.totalQty == 0 ? '' : 'كميته (${describeQty(st.totalQty, m.saleUnits)}) تخرج من المخزون. '}'
              'لا يظهر بعدها في أي مكان ولا يمكن إرجاعه. '
              'فواتيره السابقة وأرباحها تبقى كما هي.',
          confirm: 'حذف نهائيًا',
          danger: true,
        ) ||
        !context.mounted) {
      return;
    }
    final ok = await runGuarded(
      context,
      () => s.stock.deleteMedicine(ctx, m.id),
    );
    if (!ok || !context.mounted) return;
    showSuccess(context, 'حُذف ${bidi(m.tradeName)}');
    Navigator.pop(context);
  }

  Future<void> _setHidden(BuildContext context, Medicine m) async {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    if (!m.archived) {
      final left = (await s.medicines.stockOf(m.id)).totalQty;
      if (!context.mounted ||
          !await confirmDialog(
            context,
            title: 'إخفاء ${bidi(m.tradeName)}؟',
            message:
                'لا يظهر في البيع ولا في البحث، وكل سجلاته محفوظة. ترجعه متى '
                'تريد من «المخفية» في قائمة الأدوية.'
                '${left == 0 ? '' : '\n\nفيه الآن ${describeQty(left, m.saleUnits)}. '
                          'لا تُحسب في التنبيهات ولا في تقارير المخزون وهو مخفي.'}',
            confirm: 'إخفاء',
            danger: true,
          ) ||
          !context.mounted) {
        return;
      }
    }
    final ok = await runGuarded(
      context,
      () => s.medicines.setArchived(ctx, m.id, m.rev, !m.archived),
    );
    if (!ok || !context.mounted) return;
    showSuccess(
      context,
      m.archived
          ? 'رجع ${bidi(m.tradeName)} للقائمة'
          : 'أُخفي ${bidi(m.tradeName)}',
    );
  }

  Future<void> _damage(BuildContext context, BatchStock b, Medicine m) async {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final r = await askDamage(context, batch: b, units: m.saleUnits);
    if (r == null || !context.mounted) return;
    final ok = await runGuarded(
      context,
      () => s.stock.recordDamage(
        ctx,
        batchId: b.batchId,
        qty: r.qty,
        reason: r.reason,
      ),
    );
    if (ok && context.mounted) {
      showSuccess(context, 'سُجل تلف ${describeQty(r.qty, m.saleUnits)}');
    }
  }
}

class _PriceRow extends StatelessWidget {
  const _PriceRow(this.m, this.u, {required this.showCost});
  final Medicine m;
  final SaleUnit u;
  final bool showCost;

  @override
  Widget build(BuildContext context) {
    final detail = joinText([
      if (u.factor > 1) '${u.factor} ${m.unit}',
      if (showCost) 'الشراء ${m.costOf(u.factor).format()}',
    ]);
    return ListTile(
      title: Text(u.name.isEmpty ? 'سعر البيع' : 'ال${u.name}'),
      subtitle: detail.isEmpty ? null : Text(detail),
      trailing: Text(u.price.format(), style: context.texts.titleMedium),
    );
  }
}

/// الكمية حسب الصلاحية، الأقرب انتهاءً أولًا.
class _Batches extends StatelessWidget {
  const _Batches(
    this.st, {
    required this.showCost,
    required this.onEdit,
    required this.onDamage,
  });
  final MedicineStock st;
  final bool showCost;
  final VoidCallback? onEdit;
  final ValueChanged<BatchStock>? onDamage;

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final m = st.medicine;
    final today = todayLocal();
    final near = addDays(today, defaultNearExpiryDays);
    return Live<List<BatchStock>>(
      watch: () => s.medicines.watchBatches(m.id),
      builder: (context, all) {
        final list = [
          for (final b in all ?? const <BatchStock>[])
            if (b.qty != 0) b,
        ];
        return Shelf(
          title: 'الكمية والصلاحية',
          children: [
            if (all != null && list.isEmpty)
              ListTile(
                title: const Text('لا كمية في المخزون'),
                subtitle: onEdit == null
                    ? null
                    : const Text('اضغط لإضافة الموجود على الرف'),
                onTap: onEdit,
              ),
            for (final b in list)
              ListTile(
                onTap: onEdit,
                title: Row(
                  children: [
                    Flexible(
                      child: Text(
                        b.qty < 0
                            ? bidi('${b.qty} ${m.unit ?? ''}'.trim())
                            : m.unit == null
                            ? 'الكمية ${b.qty}'
                            : describeQty(b.qty, m.saleUnits),
                      ),
                    ),
                    if (b.qty < 0) ...[
                      const SizedBox(width: 8),
                      const Tag('ناقصة، صحّحها', tint: Tint.bad),
                    ] else if (b.expiryDate.compareTo(today) < 0) ...[
                      const SizedBox(width: 8),
                      const Tag('منتهية', tint: Tint.bad),
                    ] else if (b.expiryDate.compareTo(near) <= 0) ...[
                      const SizedBox(width: 8),
                      const Tag('تنتهي قريبًا', tint: Tint.warn),
                    ],
                  ],
                ),
                subtitle: Text(
                  [
                    batchText(b.batchNo, b.expiryDate),
                    if (showCost) 'التكلفة ${b.unitCost.format()}',
                    if (st.hasPriceTiers)
                      'تُباع بـ ${PriceTier(key: null, units: unitsOfBatch(m, b), batches: const []).label}',
                  ].join('\n'),
                ),
                trailing: onDamage == null || b.qty <= 0
                    ? null
                    : TextButton(
                        onPressed: () => onDamage!(b),
                        child: const Text('تلف'),
                      ),
              ),
          ],
        );
      },
    );
  }
}

/// آخر حركات الكمية: بيع وشراء وتعديل وتلف، ومن سجلها.
class _Moves extends StatefulWidget {
  const _Moves(this.medicineId, {required this.units});
  final String medicineId;
  final List<SaleUnit> units;

  @override
  State<_Moves> createState() => _MovesState();
}

class _MovesState extends State<_Moves> {
  static const _few = 5;
  bool _all = false;

  @override
  Widget build(BuildContext context) => Live<List<(StockMovement, String?)>>(
    watch: () =>
        AppScope.of(context).medicines.watchMovements(widget.medicineId),
    builder: (context, list) {
      if (list == null || list.isEmpty) return const SizedBox.shrink();
      return Shelf(
        title: 'حركات الكمية',
        trailing: list.length <= _few
            ? null
            : TextButton(
                onPressed: () => setState(() => _all = !_all),
                child: Text(_all ? 'الأخيرة فقط' : 'عرض الكل'),
              ),
        children: [
          for (final (mv, by) in _all ? list : list.take(_few))
            ListTile(
              title: Text(movementTypeLabels[mv.type] ?? mv.type),
              subtitle: Text(
                joinText([
                  dateTimeText(mv.createdAt),
                  by,
                  if (mv.note != null) friendlyDates(mv.note!),
                ]),
              ),
              trailing: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 130),
                child: Text(
                  bidi(
                    '${mv.qtyDelta < 0 ? '-' : '+'}'
                    '${describeQty(mv.qtyDelta.abs(), widget.units)}',
                  ),
                  textAlign: TextAlign.end,
                  style: context.texts.titleSmall?.copyWith(
                    color: mv.qtyDelta < 0
                        ? context.colors.error
                        : context.appColors.success,
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );
}
