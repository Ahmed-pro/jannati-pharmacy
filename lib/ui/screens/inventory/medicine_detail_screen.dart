import 'package:material_ui/material_ui.dart';

import '../../theme.dart';

import '../../../app_services.dart';
import '../../../core/categories.dart';
import '../../../core/dates.dart';
import '../../../core/errors.dart';
import '../../../core/units.dart';
import '../../../core/permissions.dart';
import '../../../data/db/database.dart';
import '../../../data/repo/medical_index.dart';
import '../../../data/repo/medicines_repo.dart';
import '../../../data/repo/price_tiers.dart';
import '../../widgets/common.dart';
import '../../widgets/stock_qty_dialog.dart';
import '../medical/medicine_info_screen.dart';
import 'medicine_form_screen.dart';

class MedicineDetailScreen extends StatelessWidget {
  const MedicineDetailScreen({super.key, required this.medicineId});
  final String medicineId;

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final manage = can(ctx, Permission.manageInventory);
    final showCost = can(ctx, Permission.viewPurchasePrice);
    final today = todayLocal();
    final near = addDays(today, defaultNearExpiryDays);

    return StreamBuilder<MedicineStock>(
      stream: s.medicines.watchStockOf(medicineId),
      builder: (context, snap) {
        if (snap.hasError) {
          return Scaffold(
            appBar: AppBar(),
            body: EmptyState(
              icon: Icons.error_outline,
              text: userMessage(snap.error!),
            ),
          );
        }
        final st = snap.data;
        if (st == null) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }
        final m = st.medicine;
        return Scaffold(
          appBar: AppBar(
            title: Text(m.tradeName),
            actions: [
              if (manage)
                IconButton(
                  tooltip: 'تعديل',
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: () => _edit(context, m),
                ),
              if (manage)
                PopupMenuButton<String>(
                  onSelected: (v) => v == 'delete'
                      ? _delete(context, m)
                      : _toggleArchive(context, m),
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: 'archive',
                      child: Text(m.archived ? 'إلغاء الأرشفة' : 'أرشفة الصنف'),
                    ),
                    const PopupMenuItem(
                      value: 'delete',
                      child: Text('حذف الصنف نهائيًا'),
                    ),
                  ],
                ),
            ],
          ),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      if (m.archived)
                        const InfoRow('الحالة', 'مؤرشف', bold: true),
                      if (m.scientificName != null)
                        InfoRow('الاسم العلمي', m.scientificName!),
                      if (m.drugForm case final f?)
                        InfoRow('الشكل الدوائي', f.label),
                      if (categoryLabel(m.category) case final c?)
                        // الاسمان معًا طويلان: ينزلان لسطر ثانٍ بدل أن يُقصّا.
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'التصنيف',
                                style: TextStyle(fontSize: 15),
                              ),
                              const SizedBox(width: 16),
                              Expanded(
                                child: Text(
                                  c,
                                  textAlign: TextAlign.end,
                                  style: const TextStyle(fontSize: 15),
                                ),
                              ),
                            ],
                          ),
                        ),
                      if (m.unit != null) InfoRow('نوع الوحدة', m.unit!),
                      if (m.barcode != null) InfoRow('الباركود', m.barcode!),
                      if (m.manufacturer != null)
                        InfoRow('الشركة', m.manufacturer!),
                      for (final u in m.saleUnits)
                        InfoRow(
                          u.factor == 1
                              ? 'سعر البيع${u.name.isEmpty ? '' : ' (${u.name})'}'
                              : 'سعر البيع (${u.name} = ${u.factor} ${m.unit})',
                          u.price.format(),
                          bold: true,
                        ),
                      if (showCost)
                        for (final u in m.saleUnits)
                          InfoRow(
                            'سعر الشراء${u.name.isEmpty ? '' : ' (${u.name})'}',
                            m.costOf(u.factor).format(),
                          ),
                      InfoRow(
                        'الكمية الصالحة للبيع',
                        describeQty(st.sellableQty, m.saleUnits),
                        bold: true,
                      ),
                      if (st.hasExpired)
                        InfoRow(
                          'كمية منتهية الصلاحية',
                          describeQty(st.expiredQty, m.saleUnits),
                          color: Theme.of(context).colorScheme.error,
                        ),
                      InfoRow(
                        'الحد الأدنى',
                        baseQtyLabel(m.minStock, m.unit, m.packUnits),
                      ),
                      InfoRow('الخصم', m.allowDiscount ? 'مسموح' : 'غير مسموح'),
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(48),
                        ),
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) =>
                                MedicineInfoScreen(medicineId: m.id),
                          ),
                        ),
                        icon: const Icon(Icons.medical_information_outlined),
                        label: const Text('المعلومات والبدائل وجرعة الطفل'),
                      ),
                      if (manage) ...[
                        const SizedBox(height: 12),
                        FilledButton.icon(
                          onPressed: () => _edit(context, m),
                          icon: const Icon(Icons.edit_outlined),
                          label: const Text('تعديل الصنف والكمية'),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'التشغيلات (الأقرب انتهاءً أولًا)',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              StreamBuilder<List<BatchStock>>(
                stream: s.medicines.watchBatches(medicineId),
                builder: (context, snap) {
                  final list = (snap.data ?? const <BatchStock>[])
                      .where((b) => b.qty != 0)
                      .toList();
                  if (list.isEmpty) {
                    return const Card(
                      child: ListTile(title: Text('لا توجد كمية في المخزون')),
                    );
                  }
                  return Card(
                    child: Column(
                      children: [
                        for (final b in list)
                          ListTile(
                            onTap: manage ? () => _edit(context, m) : null,
                            title: Text(
                              describeQty(b.qty, m.saleUnits),
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            subtitle: Text(
                              'تشغيلة ${b.batchNo} • الصلاحية: ${b.expiryDate}'
                              '${showCost ? ' • التكلفة: ${b.unitCost.format()}' : ''}'
                              '${st.hasPriceTiers ? '\nسعر البيع: ${PriceTier(key: null, units: unitsOfBatch(m, b), batches: const []).label}' : ''}',
                              style: TextStyle(
                                color: expiryColor(
                                  context,
                                  b.expiryDate,
                                  today,
                                  near,
                                ),
                              ),
                            ),
                            trailing: !manage
                                ? null
                                : IconButton(
                                    tooltip: 'تسجيل تلف',
                                    icon: const Icon(
                                      Icons.broken_image_outlined,
                                    ),
                                    onPressed: () => _damage(context, b, m),
                                  ),
                          ),
                      ],
                    ),
                  );
                },
              ),
              const SizedBox(height: 16),
              Text(
                'سجل الحركات',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              StreamBuilder<List<(StockMovement, String?)>>(
                stream: s.medicines.watchMovements(medicineId),
                builder: (context, snap) {
                  final list = snap.data ?? const <(StockMovement, String?)>[];
                  if (list.isEmpty) {
                    return const Card(
                      child: ListTile(title: Text('لا توجد حركات')),
                    );
                  }
                  return Card(
                    child: Column(
                      children: [
                        for (final (mv, by) in list)
                          ListTile(
                            dense: true,
                            title: Text(movementTypeLabels[mv.type] ?? mv.type),
                            subtitle: Text(
                              [
                                formatDateTime(mv.createdAt),
                                ?by,
                                if (mv.note != null) mv.note!,
                              ].join(' • '),
                            ),
                            trailing: Text(
                              mv.qtyDelta > 0
                                  ? '+${mv.qtyDelta}'
                                  : '${mv.qtyDelta}',
                              textDirection: TextDirection.ltr,
                              textAlign: TextAlign.right,
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                                color: mv.qtyDelta > 0
                                    ? context.appColors.success
                                    : Theme.of(context).colorScheme.error,
                              ),
                            ),
                          ),
                      ],
                    ),
                  );
                },
              ),
            ],
          ),
        );
      },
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
          title: 'حذف "${m.tradeName}"',
          message:
              '${st.totalQty == 0 ? '' : 'كميته (${describeQty(st.totalQty, m.saleUnits)}) تخرج من المخزون. '}'
              'لن يظهر الصنف في أي مكان ولا يمكن استرجاعه. '
              'فواتيره السابقة وأرباحها تبقى كما هي.',
          confirm: 'حذف',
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
    showSuccess(context, 'تم حذف الصنف');
    Navigator.pop(context);
  }

  Future<void> _toggleArchive(BuildContext context, Medicine m) async {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final left = (await s.medicines.stockOf(m.id)).totalQty;
    if (!context.mounted) return;
    if (!await confirmDialog(
      context,
      title: m.archived ? 'إلغاء الأرشفة' : 'أرشفة الصنف',
      message: m.archived
          ? 'سيعود الصنف للظهور في البيع والبحث.'
          : 'لن يظهر الصنف في البيع والبحث، وتبقى كل سجلاته محفوظة.'
                '${left == 0 ? '' : '\n\nفيه الآن ${describeQty(left, m.saleUnits)}. '
                          'لن تُحسب في تنبيهات الصلاحية ولا تقارير المخزون حتى '
                          'تلغي الأرشفة.'}',
    )) {
      return;
    }
    if (!context.mounted) return;
    await runGuarded(
      context,
      () => s.medicines.setArchived(ctx, m.id, m.rev, !m.archived),
    );
  }

  Future<void> _damage(BuildContext context, BatchStock b, Medicine m) async {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final r = await askStockQty(
      context,
      title: 'تسجيل تلف – صلاحية ${b.expiryDate}',
      units: m.saleUnits,
      reasons: const ['تالف', 'منتهي الصلاحية', 'مكسور'],
      current: b.qty,
      prefill: false,
      min: 1,
      max: b.qty,
    );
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
    if (ok && context.mounted) showSuccess(context, 'تم تسجيل التلف');
  }
}
