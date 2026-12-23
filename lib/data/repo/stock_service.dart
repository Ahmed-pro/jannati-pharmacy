import 'package:drift/drift.dart';

import '../../core/clock.dart';
import '../../core/dates.dart';
import '../../core/errors.dart';
import '../../core/ids.dart';
import '../../core/money.dart';
import '../../core/permissions.dart';
import '../../core/session.dart';
import '../../core/units.dart';
import '../db/database.dart';
import 'audit.dart';
import 'master_support.dart';
import 'medicines_repo.dart';
import 'price_tiers.dart';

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
    String? saleUnits,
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
            saleUnits: Value(saleUnits),
          ),
        );
    return id;
  }

  /// كمية جديدة بسعر بيع [units]. إن بقيت كمية صالحة بالسعر القديم يُحفظ
  /// السعر الجديد مع الكمية الجديدة وحدها، وإلا يصبح سعر البطاقة.
  /// يعيد ما يُخزن مع التشغيلة، ويُستدعى قبل إدخالها داخل نفس المعاملة.
  Future<String?> priceForNewStock(
    SessionContext ctx,
    String medicineId,
    List<SaleUnit>? units,
  ) async {
    if (units == null) return null;
    final meds = MedicinesRepo(db, clock: clock);
    final m = await meds.get(medicineId);
    if (units.any((u) => !u.price.isPositive)) {
      throw BusinessException('سعر بيع "${m.tradeName}" غير صحيح');
    }
    final today = todayLocal();
    final left = (await meds.batches(
      medicineId,
      onlyAvailable: true,
    )).where((b) => b.expiryDate.compareTo(today) >= 0);
    final same = encodePackUnits(units) == encodePackUnits(m.saleUnits);
    if (left.isEmpty) {
      if (!same) await meds.writePrices(ctx, m, units);
      return null;
    }
    return same ? null : encodePackUnits(units);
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
  ) async {
    // فاتورة سُجلت بالعلب قبل التقسيم: عكسها يعيد علبًا إلى مخزون يُعد
    // بالحبات، فتُمنع بدل أن تُفسد الكمية.
    final m = await (db.select(
      db.medicines,
    )..where((t) => t.id.equals(original.medicineId))).getSingle();
    if (m.packUnits != null) {
      final split =
          await (db.select(db.auditLog)
                ..where(
                  (t) =>
                      t.action.equals('medicine_split_box') &
                      t.entityId.equals(m.id),
                )
                ..limit(1))
              .getSingleOrNull();
      final after = split == null
          ? null
          : await (db.select(db.stockMovements)
                  ..where(
                    (t) =>
                        t.batchId.equals(original.batchId) &
                        t.note.equals(splitNote) &
                        t.qtyDelta.isBiggerThanValue(0),
                  )
                  ..limit(1))
                .getSingleOrNull();
      if (split != null && after == null) {
        final own = await _batch(original.batchId);
        if (own.createdAt < split.createdAt) {
          throw BusinessException(
            '"${m.tradeName}" قُسمت علبته بعد هذه الفاتورة، فلا يمكن إلغاؤها. '
            'صحّح الكمية بتسوية جرد من شاشة الصنف',
          );
        }
      }
    }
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
    List<SaleUnit>? saleUnits,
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
      final own = await priceForNewStock(ctx, medicineId, saleUnits);
      final batchId = await insertBatch(
        ctx,
        medicineId: medicineId,
        batchNo: bn,
        expiryDate: expiry,
        unitCost: unitCost,
        saleUnits: own,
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

  static const splitNote = 'تقسيم العلبة';

  /// يقسم علبة صنف موجود إلى حبات و/أو شرائط: تُخرج كل تشغيلة من المخزون
  /// بالعلب وتدخل تشغيلة مثلها بالوحدة الجديدة، ثم تتغير وحدات الصنف.
  /// كل ذلك في معاملة واحدة، فلا تضيع كمية ولا تتكرر.
  Future<void> splitBox(
    SessionContext ctx, {
    required String medicineId,
    int? pieces,
    Money? piecePrice,
    int? strips,
    Money? stripPrice,
  }) async {
    requirePermission(ctx, Permission.manageInventory);
    final meds = MedicinesRepo(db, clock: clock);
    final byPiece = pieces != null && piecePrice != null;
    final byStrip = strips != null && stripPrice != null;
    if (!byPiece && !byStrip) {
      throw const BusinessException('اكتب العدد والسعر للحبة أو الشريط');
    }
    final factor = byPiece ? pieces : strips!;
    if (factor < 2) {
      throw const BusinessException('العدد في العلبة يجب أن يكون أكبر من 1');
    }
    if (byPiece && byStrip && (strips < 1 || pieces % strips != 0)) {
      throw const BusinessException('عدد الحبات لا ينقسم على عدد الشرائط');
    }
    await db.transaction(() async {
      final m = await meds.get(medicineId);
      if (!m.canSplitBox) {
        throw const BusinessException('هذا الصنف مقسّم أو لا يُباع بالعلبة');
      }
      final batches = await meds.batches(medicineId)
        // بترتيب دخولها، فيبقى القديم قديمًا بعد التقسيم.
        ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
      final base = byPiece
          ? SaleUnit(name: 'حبة', factor: 1, price: piecePrice)
          : SaleUnit(name: 'شريط', factor: 1, price: stripPrice!);
      final packs = [
        if (byPiece && byStrip)
          SaleUnit(name: 'شريط', factor: pieces ~/ strips, price: stripPrice),
        SaleUnit(name: 'علبة', factor: factor, price: Money(m.salePrice)),
      ];
      if (batches.any((b) => b.qty < 0)) {
        throw const BusinessException('سوِّ الرصيد السالب لهذا الصنف أولًا');
      }
      for (final b in batches.where((b) => b.qty > 0)) {
        await insertMovement(
          ctx,
          medicineId: medicineId,
          batchId: b.batchId,
          type: 'adjustment',
          qtyDelta: -b.qty,
          unitCost: b.unitCost,
          note: splitNote,
        );
        final box = unitsOfBatch(m, b).single.price;
        final cost = Money((b.unitCost.agorot * 2 + factor) ~/ (factor * 2));
        final id = await insertBatch(
          ctx,
          medicineId: medicineId,
          batchNo: b.batchNo,
          expiryDate: b.expiryDate,
          unitCost: cost,
          saleUnits: box == Money(m.salePrice)
              ? null
              : encodePackUnits(repriceUnits([base, ...packs], 'علبة', box)),
        );
        await insertMovement(
          ctx,
          medicineId: medicineId,
          batchId: id,
          type: 'adjustment',
          qtyDelta: b.qty * factor,
          unitCost: cost,
          note: splitNote,
        );
      }
      await meds.writeSplit(ctx, m, factor: factor, base: base, packs: packs);
      await audit.log(
        ctx,
        'medicine_split_box',
        entityTable: 'medicines',
        entityId: medicineId,
        details: {'factor': factor},
      );
    });
  }
}
