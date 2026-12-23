import 'package:material_ui/material_ui.dart';

import '../../theme.dart';

import '../../../app_services.dart';
import '../../../core/dates.dart';
import '../../../core/errors.dart';
import '../../../core/units.dart';
import '../../../core/permissions.dart';
import '../../../data/db/database.dart';
import '../../../data/repo/medicines_repo.dart';
import '../../../data/repo/price_tiers.dart';
import '../../widgets/common.dart';
import '../../widgets/split_box_dialog.dart';
import 'medicine_form_screen.dart';
import 'opening_stock_screen.dart';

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
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => MedicineFormScreen(existing: m),
                    ),
                  ),
                ),
              if (manage)
                PopupMenuButton<String>(
                  onSelected: (v) => v == 'split'
                      ? _split(context, st)
                      : _toggleArchive(context, m),
                  itemBuilder: (_) => [
                    if (m.canSplitBox)
                      const PopupMenuItem(
                        value: 'split',
                        child: Text('تقسيم العلبة لحبات أو شرائط'),
                      ),
                    if (m.canResplitBox)
                      const PopupMenuItem(
                        value: 'split',
                        child: Text('إعادة التقسيم'),
                      ),
                    PopupMenuItem(
                      value: 'archive',
                      child: Text(m.archived ? 'إلغاء الأرشفة' : 'أرشفة الصنف'),
                    ),
                  ],
                ),
            ],
          ),
          floatingActionButton: manage
              ? FloatingActionButton.extended(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => OpeningStockScreen(medicine: m),
                    ),
                  ),
                  icon: const Icon(Icons.add_box_outlined),
                  label: const Text('رصيد افتتاحي'),
                )
              : null,
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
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
                      if (manage && m.canResplitBox) ...[
                        const SizedBox(height: 8),
                        OutlinedButton.icon(
                          onPressed: () => _split(context, st),
                          icon: const Icon(Icons.call_split),
                          label: const Text('إعادة التقسيم'),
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
                            title: Text('تشغيلة ${b.batchNo}'),
                            subtitle: Text(
                              'الصلاحية: ${b.expiryDate}'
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
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  baseQtyLabel(b.qty, m.unit, m.packUnits),
                                  style: Theme.of(context).textTheme.titleLarge,
                                ),
                                if (manage)
                                  PopupMenuButton<String>(
                                    onSelected: (v) => v == 'damage'
                                        ? _damage(context, b, m)
                                        : _count(context, b, m),
                                    itemBuilder: (_) => const [
                                      PopupMenuItem(
                                        value: 'damage',
                                        child: Text('تسجيل تلف'),
                                      ),
                                      PopupMenuItem(
                                        value: 'count',
                                        child: Text('تسوية جرد'),
                                      ),
                                    ],
                                  ),
                              ],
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

  Future<void> _split(BuildContext context, MedicineStock st) async {
    if (await showSplitBoxDialog(context, st) && context.mounted) {
      showSuccess(context, 'تم التقسيم، وتعدلت الكمية والأسعار');
    }
  }

  Future<void> _toggleArchive(BuildContext context, Medicine m) async {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    if (!await confirmDialog(
      context,
      title: m.archived ? 'إلغاء الأرشفة' : 'أرشفة الصنف',
      message: m.archived
          ? 'سيعود الصنف للظهور في البيع والبحث.'
          : 'لن يظهر الصنف في البيع والبحث، وتبقى كل سجلاته محفوظة.',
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
    final qty = await askInt(
      context,
      title: 'تسجيل تلف – تشغيلة ${b.batchNo}',
      label:
          'الكمية التالفة (المتوفر ${baseQtyLabel(b.qty, m.unit, m.packUnits)})',
      min: 1,
    );
    if (qty == null || !context.mounted) return;
    final reason = await askText(context, title: 'سبب التلف', label: 'السبب');
    if (reason == null || !context.mounted) return;
    final ok = await runGuarded(
      context,
      () => s.stock.recordDamage(
        ctx,
        batchId: b.batchId,
        qty: qty,
        reason: reason,
      ),
    );
    if (ok && context.mounted) showSuccess(context, 'تم تسجيل التلف');
  }

  Future<void> _count(BuildContext context, BatchStock b, Medicine m) async {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final qty = await askInt(
      context,
      title: 'تسوية جرد – تشغيلة ${b.batchNo}',
      label:
          'الكمية الفعلية المعدودة (في النظام ${baseQtyLabel(b.qty, m.unit, m.packUnits)})',
      initial: b.qty,
    );
    if (qty == null || !context.mounted) return;
    final reason = await askText(context, title: 'سبب التسوية', label: 'السبب');
    if (reason == null || !context.mounted) return;
    final ok = await runGuarded(
      context,
      () => s.stock.recordCount(
        ctx,
        batchId: b.batchId,
        countedQty: qty,
        reason: reason,
      ),
    );
    if (ok && context.mounted) showSuccess(context, 'تم تسجيل التسوية');
  }
}
