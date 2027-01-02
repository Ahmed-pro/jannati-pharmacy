import 'package:material_ui/material_ui.dart';

import '../../../core/categories.dart';
import '../../../core/units.dart';
import '../../../data/repo/medicines_repo.dart';
import '../../../data/repo/price_tiers.dart';
import '../../widgets/common.dart';
import '../medical/medicine_info_screen.dart';

/// دواء ضُغط عليه في البيع: المتوفر منه، ثم حبة أم شريط أم علبة. ما لا تكفيه
/// الكمية يظهر معطّلًا. [onSplit] يقسّم العلبة إن كان للمستخدم صلاحية.
Future<SaleUnit?> pickSaleUnit(
  BuildContext context,
  MedicineStock m,
  List<SaleUnit> units, {
  VoidCallback? onSplit,
  List<PriceTier> tiers = const [],
  bool showCost = false,
  bool showProfit = false,
}) {
  final med = m.medicine;
  return showSheet<SaleUnit>(
    context,
    title: med.tradeName,
    subtitle: joinText([med.scientificName, categoryLabel(med.category)]),
    builder: (sheet) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            m.isOutOfStock
                ? const Tag('غير متوفر', tint: Tint.bad)
                : Tag(
                    'المتوفر ${describeQty(m.sellableQty, units)}',
                    tint: Tint.good,
                  ),
            if (m.nearestExpiry != null)
              Tag(
                'ينتهي ${expiryText(m.nearestExpiry!)}',
                tint: m.nearExpiryQty > 0 ? Tint.warn : Tint.quiet,
              ),
            if (m.hasExpired)
              Tag(
                'منتهي الصلاحية ${describeQty(m.expiredQty, units)}',
                tint: Tint.bad,
              ),
            if (!med.allowDiscount) const Tag('الخصم غير مسموح'),
          ],
        ),
        const SizedBox(height: 14),
        for (final u in units)
          SheetOption(
            enabled: m.sellableQty >= u.factor,
            title: u.name.isEmpty ? 'إضافة للسلة' : u.name,
            subtitle: _detail(
              u,
              units,
              cost: showCost ? med.costOf(u.factor).format() : null,
              profit: showProfit
                  ? (u.price - med.costOf(u.factor)).format()
                  : null,
            ),
            trailing: u.price.format(),
            onTap: () => Navigator.pop(sheet, u),
          ),
        if (onSplit != null)
          SheetOption(
            icon: Icons.call_split,
            title: 'حبة أو شريط',
            subtitle: 'حدد العدد والسعر مرة واحدة لهذا الدواء',
            onTap: () {
              Navigator.pop(sheet);
              onSplit();
            },
          ),
        SheetOption(
          icon: Icons.medical_information_outlined,
          title: 'المعلومات والبدائل وجرعة الطفل',
          onTap: () => Navigator.of(sheet).push(
            MaterialPageRoute<void>(
              builder: (_) => MedicineInfoScreen(medicineId: med.id),
            ),
          ),
        ),
        if (tiers.length > 1)
          for (final t in tiers)
            InfoRow('بسعر ${t.label}', describeQty(t.qty, t.units)),
        if (med.manufacturer != null) InfoRow('الشركة', med.manufacturer!),
        if (med.barcode != null) InfoRow('الباركود', med.barcode!),
      ],
    ),
  );
}

String? _detail(
  SaleUnit u,
  List<SaleUnit> units, {
  required String? cost,
  required String? profit,
}) {
  final text = joinText([
    if (u.factor > 1) '${u.factor} ${units.first.name}',
    if (cost != null) 'الشراء $cost',
    if (profit != null) 'الربح ${bidi(profit)}',
  ]);
  return text.isEmpty ? null : text;
}
