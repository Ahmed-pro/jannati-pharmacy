import 'package:drift/drift.dart';

import '../../core/clock.dart';
import '../../core/dates.dart';
import '../../core/errors.dart';
import '../../core/ids.dart';
import '../../core/money.dart';
import '../../core/permissions.dart';
import '../../core/session.dart';
import '../db/database.dart';
import 'audit.dart';
import 'master_support.dart';

/// العمليات المخزنية اليدوية: رصيد افتتاحي، تلف، تسوية جرد.
/// كل عملية = حركة مخزون موثقة؛ لا تعديل مباشر للكمية إطلاقًا.
class StockService {
  StockService(this.db, {this.clock = const Clock()})
    : audit = AuditLogger(db, clock: clock);

  final AppDatabase db;
  final Clock clock;
  final AuditLogger audit;

  Future<String> insertBatch(
    SessionContext ctx, {
    required String medicineId,
    required String batchNo,
    required String expiryDate,
    required Money unitCost,
  }) async {
    final id = newId();
    await db
        .into(db.batches)
        .insert(
          BatchesCompanion.insert(
            id: id,
            createdAt: clock.nowMs(),
            createdBy: ctx.userId,
            deviceId: ctx.deviceId,
            medicineId: medicineId,
            batchNo: batchNo,
            expiryDate: expiryDate,
            unitCost: unitCost.agorot,
          ),
        );
    return id;
  }

  Future<String> insertMovement(
    SessionContext ctx, {
    required String medicineId,
    required String batchId,
    required String type,
    required int qtyDelta,
    required Money unitCost,
    String? sourceTable,
    String? sourceId,
    String? reversesId,
    String? note,
  }) async {
    final id = newId();
    await db
        .into(db.stockMovements)
        .insert(
          StockMovementsCompanion.insert(
            id: id,
            createdAt: clock.nowMs(),
            createdBy: ctx.userId,
            deviceId: ctx.deviceId,
            medicineId: medicineId,
            batchId: batchId,
            type: type,
            qtyDelta: qtyDelta,
            unitCost: unitCost.agorot,
            sourceTable: Value(sourceTable),
            sourceId: Value(sourceId),
            reversesId: Value(reversesId),
            note: Value(note),
          ),
        );
    return id;
  }

  /// عكس حركة مخزون (يُستخدم عند إلغاء الفواتير).
  Future<String> reverseMovement(
    SessionContext ctx,
    StockMovement original,
    String note,
  ) {
    return insertMovement(
      ctx,
      medicineId: original.medicineId,
      batchId: original.batchId,
      type: 'reversal',
      qtyDelta: -original.qtyDelta,
      unitCost: Money(original.unitCost),
      sourceTable: original.sourceTable,
      sourceId: original.sourceId,
      reversesId: original.id,
      note: note,
    );
  }

  /// إدخال رصيد افتتاحي لصنف (تشغيلة جديدة).
  Future<String> addOpeningStock(
    SessionContext ctx, {
    required String medicineId,
    required String batchNo,
    required String expiryInput,
    required int qty,
    required Money unitCost,
  }) async {
    requirePermission(ctx, Permission.manageInventory);
    final expiry = parseExpiry(expiryInput);
    if (expiry == null) {
      throw const BusinessException('تاريخ الصلاحية غير صحيح (مثال: 03/2027)');
    }
    if (qty <= 0) {
      throw const BusinessException('الكمية يجب أن تكون أكبر من صفر');
    }
    if (unitCost.isNegative) throw const BusinessException('التكلفة غير صحيحة');
    final bn = requireText(batchNo, 'رقم التشغيلة');
    return db.transaction(() async {
      final batchId = await insertBatch(
        ctx,
        medicineId: medicineId,
        batchNo: bn,
        expiryDate: expiry,
        unitCost: unitCost,
      );
      await insertMovement(
        ctx,
        medicineId: medicineId,
        batchId: batchId,
        type: 'opening',
        qtyDelta: qty,
        unitCost: unitCost,
      );
      await audit.log(
        ctx,
        'stock_opening',
        entityTable: 'batches',
        entityId: batchId,
        details: {'qty': qty, 'expiry': expiry},
      );
      return batchId;
    });
  }

  Future<BatchRecord> _batch(String id) =>
      (db.select(db.batches)..where((t) => t.id.equals(id))).getSingle();

  /// تسجيل تلف (يُسمح حتى للمنتهي).
  Future<void> recordDamage(
    SessionContext ctx, {
    required String batchId,
    required int qty,
    required String reason,
  }) async {
    requirePermission(ctx, Permission.manageInventory);
    if (qty <= 0) {
      throw const BusinessException('الكمية يجب أن تكون أكبر من صفر');
    }
    final why = requireText(reason, 'سبب التلف');
    await db.transaction(() async {
      final b = await _batch(batchId);
      final available = await db.batchQty(batchId);
      if (qty > available) {
        throw BusinessException(
          'الكمية المتوفرة في هذه التشغيلة $available فقط',
        );
      }
      final id = await insertMovement(
        ctx,
        medicineId: b.medicineId,
        batchId: batchId,
        type: 'damage',
        qtyDelta: -qty,
        unitCost: Money(b.unitCost),
        note: why,
      );
      await audit.log(
        ctx,
        'stock_damage',
        entityTable: 'stock_movements',
        entityId: id,
        details: {'qty': qty, 'reason': why},
      );
    });
  }

  /// تسوية جرد: المستخدم يُدخل الكمية الفعلية المعدودة، ويُسجل الفرق كحركة.
  Future<int> recordCount(
    SessionContext ctx, {
    required String batchId,
    required int countedQty,
    required String reason,
  }) async {
    requirePermission(ctx, Permission.manageInventory);
    if (countedQty < 0) {
      throw const BusinessException('الكمية لا يمكن أن تكون سالبة');
    }
    final why = requireText(reason, 'سبب التسوية');
    return db.transaction(() async {
      final b = await _batch(batchId);
      final current = await db.batchQty(batchId);
      final delta = countedQty - current;
      if (delta == 0) {
        throw const BusinessException(
          'الكمية المعدودة مطابقة للنظام، لا حاجة للتسوية',
        );
      }
      final id = await insertMovement(
        ctx,
        medicineId: b.medicineId,
        batchId: batchId,
        type: 'adjustment',
        qtyDelta: delta,
        unitCost: Money(b.unitCost),
        note: why,
      );
      await audit.log(
        ctx,
        'stock_adjustment',
        entityTable: 'stock_movements',
        entityId: id,
        details: {'from': current, 'to': countedQty, 'reason': why},
      );
      return delta;
    });
  }
}
