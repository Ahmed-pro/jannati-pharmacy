import '../../core/clock.dart';
import '../../core/money.dart';
import '../../core/permissions.dart';
import '../../core/session.dart';
import '../../core/units.dart';
import '../db/database.dart';
import 'audit.dart';
import 'medicines_repo.dart';
import 'price_tiers.dart';
import 'record_marks.dart';
import 'stock_service.dart';

/// كمية في المخزون ما في بطاقتها صحيح لكن تكلفتها أكبر من سعر بيعها.
class LossBatch {
  const LossBatch(this.medicine, this.batch);
  final Medicine medicine;
  final BatchStock batch;
}

class HealthReport {
  const HealthReport({
    required this.cards,
    required this.batches,
    required this.negative,
    required this.sales,
    this.sameBarcode = const [],
  });

  /// أصناف سعر شرائها في البطاقة أكبر من بيعها أو يساويه، أو بلا سعر بيع.
  final List<Medicine> cards;
  final List<LossBatch> batches;

  /// أصناف فيها تشغيلة كميتها بالسالب.
  final List<Medicine> negative;

  /// أصناف باركودها مسجل لأكثر من صنف: أُضيفت على جهازين قبل المزامنة.
  final List<Medicine> sameBarcode;
  final List<LossLine> sales;

  Iterable<LossLine> get fixable => sales.where((l) => l.cardCost != null);
  Iterable<LossLine> get other => sales.where((l) => l.cardCost == null);
  bool get canFix => batches.isNotEmpty || fixable.isNotEmpty;
  bool get ok =>
      cards.isEmpty &&
      negative.isEmpty &&
      sameBarcode.isEmpty &&
      batches.isEmpty &&
      sales.isEmpty;

  /// كم سيزيد الربح المسجل بعد التصحيح.
  Money get recovered =>
      fixable.fold(const Money.zero(), (s, l) => s + l.cost - l.cardCost!);
}

/// يبحث عن أسباب الأرباح السالبة وأخطاء المخزون، ويصحّحها بطلب من المستخدم.
class HealthService {
  HealthService(this.db, {this.clock = const Clock()})
    : medicines = MedicinesRepo(db, clock: clock),
      stock = StockService(db, clock: clock),
      audit = AuditLogger(db, clock: clock);

  final AppDatabase db;
  final Clock clock;
  final MedicinesRepo medicines;
  final StockService stock;
  final AuditLogger audit;

  /// أكبر وحدة فيها سعر الشراء لا يقل عن البيع، أو null.
  static SaleUnit? badUnit(List<SaleUnit> units, Money unitCost) => units
      .where((u) => !u.price.isPositive || unitCost.times(u.factor) >= u.price)
      .lastOrNull;

  Future<HealthReport> check() async {
    final cards = <Medicine>[];
    final batches = <LossBatch>[];
    final negative = <Medicine>[];
    final byBarcode = <String, List<Medicine>>{};
    for (final s in await medicines.searchStock('', limit: 100000)) {
      final m = s.medicine;
      if (m.barcode case final code?) (byBarcode[code] ??= []).add(m);
      final bad = badUnit(m.saleUnits, Money(m.purchasePrice)) != null;
      if (bad) cards.add(m);
      final all = await medicines.batches(m.id);
      if (all.any((b) => b.qty < 0)) negative.add(m);
      if (bad) continue;
      for (final b in all) {
        if (b.qty > 0 &&
            b.unitCost > Money(m.purchasePrice) &&
            unitsOfBatch(
              m,
              b,
            ).any((u) => b.unitCost.times(u.factor) >= u.price)) {
          batches.add(LossBatch(m, b));
        }
      }
    }
    return HealthReport(
      cards: cards,
      batches: batches,
      negative: negative,
      sameBarcode: [
        for (final same in byBarcode.values)
          if (same.length > 1) ...same,
      ],
      sales: await stock.lossLines(),
    );
  }

  /// يصحّح ما بطاقته سليمة: تكلفة الكميات الموجودة، والمبيعات السابقة.
  Future<void> fixAll(SessionContext ctx) => db.transaction(() async {
    requirePermission(ctx, Permission.manageInventory);
    for (final x in (await check()).batches) {
      await audit.log(
        ctx,
        batchCostFix,
        entityTable: 'batches',
        entityId: x.batch.batchId,
        details: {
          'cost': x.medicine.purchasePrice,
          'was': x.batch.unitCost.agorot,
        },
      );
    }
    await stock.fixLossSales(ctx);
  });
}
