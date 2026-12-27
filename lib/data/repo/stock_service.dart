import 'dart:convert';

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
    int? createdAt,
  }) async {
    final id = newId();
    await db
        .into(db.batches)
        .insert(
          BatchesCompanion.insert(
            id: id,
            createdAt: createdAt ?? clock.nowMs(),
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

  /// هل عُدت تشغيلة الحركة بوحدة ما قبل آخر تقسيم للصنف؟
  Future<bool> _countedBeforeSplit(StockMovement mv) async {
    final split =
        await (db.select(db.auditLog)
              ..where(
                (t) =>
                    t.action.equals('medicine_split_box') &
                    t.entityId.equals(mv.medicineId),
              )
              ..orderBy([(t) => OrderingTerm.desc(t.createdAt)])
              ..limit(1))
            .getSingleOrNull();
    if (split == null) return false;
    final moves =
        await (db.select(db.stockMovements)..where(
              (t) => t.batchId.equals(mv.batchId) & t.note.equals(splitNote),
            ))
            .get();
    // خرجت كميتها في تقسيم لاحق.
    if (moves.any((x) => x.qtyDelta < 0)) return true;
    final own = await _batch(mv.batchId);
    if (own.createdAt >= split.createdAt) return false;
    // أنشأها آخر تقسيم نفسه؟ السجلات الأقدم من 1.8 لا تذكر تشغيلاتها، وكان
    // الصنف يُقسم فيها مرة واحدة.
    final made = (jsonDecode(split.details ?? '{}') as Map)['batches'] as List?;
    return made == null ? moves.isEmpty : !made.contains(mv.batchId);
  }

  /// هل قُسمت علبة الصنف بعد هذه الحركة، فصارت كميتها بوحدة قديمة؟
  Future<bool> splitSince(StockMovement mv) async {
    final m = await (db.select(
      db.medicines,
    )..where((t) => t.id.equals(mv.medicineId))).getSingle();
    return m.packUnits != null && await _countedBeforeSplit(mv);
  }

  /// عكس حركة مخزون (يُستخدم عند إلغاء الفواتير وتعديلها).
  /// [sameQtyBack] الكمية نفسها دخلت من جديد لنفس التشغيلة، فلا يهم التقسيم.
  Future<String> reverseMovement(
    SessionContext ctx,
    StockMovement original,
    String note, {
    bool sameQtyBack = false,
  }) async {
    // فاتورة سُجلت بالعلب قبل التقسيم: عكسها يعيد علبًا إلى مخزون يُعد
    // بالحبات، فتُمنع بدل أن تُفسد الكمية.
    if (!sameQtyBack && await splitSince(original)) {
      final m = await (db.select(
        db.medicines,
      )..where((t) => t.id.equals(original.medicineId))).getSingle();
      throw BusinessException(
        '"${m.tradeName}" قُسمت علبته بعد هذه الفاتورة، فلا يمكن إلغاؤها '
        'أو تعديل هذا الصنف فيها. صحّح الكمية من شاشة الصنف',
      );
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
  }) => _split(
    ctx,
    medicineId: medicineId,
    pieces: pieces,
    piecePrice: piecePrice,
    strips: strips,
    stripPrice: stripPrice,
    again: false,
  );

  /// يغيّر تقسيم صنف مقسّم، ويحوّل كمياته وتكلفتها وأسعارها بنفس الطريقة.
  /// [counted] الكمية الصحيحة لكل تشغيلة بالوحدة الجديدة إن عدّلها المستخدم،
  /// والباقي حسب [resplitQty].
  Future<void> resplitBox(
    SessionContext ctx, {
    required String medicineId,
    int? pieces,
    Money? piecePrice,
    int? strips,
    Money? stripPrice,
    Map<String, int> counted = const {},
  }) => _split(
    ctx,
    medicineId: medicineId,
    pieces: pieces,
    piecePrice: piecePrice,
    strips: strips,
    stripPrice: stripPrice,
    counted: counted,
    again: true,
  );

  /// يحفظ بطاقة صنف تغيّر تقسيم علبته، ويحوّل المخزون للتقسيم الجديد معها
  /// في معاملة واحدة. [i] بوحدات التقسيم الجديد.
  Future<void> updateWithSplit(
    SessionContext ctx,
    Medicine old,
    MedicineInput i, {
    required int? pieces,
    required int? strips,
  }) => db.transaction(() async {
    final meds = MedicinesRepo(db, clock: clock);
    if ((await meds.get(old.id)).rev != old.rev) throw staleEdit;
    await _split(
      ctx,
      medicineId: old.id,
      pieces: pieces,
      piecePrice: pieces == null ? null : i.salePrice,
      strips: strips,
      stripPrice: strips == null
          ? null
          : pieces == null
          ? i.salePrice
          : i.packs.firstWhere((u) => u.name == 'شريط').price,
      again: old.canResplitBox,
    );
    await meds.update(ctx, old.id, (await meds.get(old.id)).rev, i);
  });

  Future<void> _split(
    SessionContext ctx, {
    required String medicineId,
    required int? pieces,
    required Money? piecePrice,
    required int? strips,
    required Money? stripPrice,
    required bool again,
    Map<String, int> counted = const {},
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
    if (counted.values.any((q) => q < 0)) {
      throw const BusinessException('الكمية لا يمكن أن تكون سالبة');
    }
    await db.transaction(() async {
      final m = await meds.get(medicineId);
      if (again ? !m.canResplitBox : !m.canSplitBox) {
        throw BusinessException(
          again
              ? 'هذا الصنف غير مقسّم من علبة'
              : 'هذا الصنف مقسّم أو لا يُباع بالعلبة',
        );
      }
      final from = again ? m.splitBoxUnit!.factor : 1;
      // سعر العلبة ثابت، ومنه تُحسب بقية الأسعار.
      final cardBox = again ? m.splitBoxUnit!.price : Money(m.salePrice);
      final batches = await meds.batches(medicineId)
        // بترتيب دخولها، فيبقى القديم قديمًا بعد التقسيم.
        ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
      final base = byPiece
          ? SaleUnit(name: m.pieceName, factor: 1, price: piecePrice)
          : SaleUnit(name: 'شريط', factor: 1, price: stripPrice!);
      final packs = [
        if (byPiece && byStrip)
          SaleUnit(name: 'شريط', factor: pieces ~/ strips, price: stripPrice),
        SaleUnit(name: 'علبة', factor: factor, price: cardBox),
      ];
      if (batches.any((b) => b.qty < 0)) {
        throw const BusinessException('سوِّ الرصيد السالب لهذا الصنف أولًا');
      }
      final made = <String>[];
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
        final qty =
            counted[b.batchId] ??
            resplitQty(
              b.qty,
              from,
              factor,
              sameBase: again && base.name == m.unit,
            );
        if (qty == 0) continue;
        final own = unitsOfBatch(m, b);
        final box = again
            ? own.firstWhere((u) => u.name == 'علبة').price
            : own.single.price;
        final cost = rescaleCost(b.unitCost, from, factor);
        final id = await insertBatch(
          ctx,
          medicineId: medicineId,
          batchNo: b.batchNo,
          expiryDate: b.expiryDate,
          unitCost: cost,
          saleUnits: box == cardBox
              ? null
              : encodePackUnits(repriceUnits([base, ...packs], 'علبة', box)),
        );
        made.add(id);
        await insertMovement(
          ctx,
          medicineId: medicineId,
          batchId: id,
          type: 'adjustment',
          qtyDelta: qty,
          unitCost: cost,
          note: splitNote,
        );
      }
      await meds.writeSplit(
        ctx,
        m,
        from: from,
        factor: factor,
        base: base,
        packs: packs,
      );
      await audit.log(
        ctx,
        'medicine_split_box',
        entityTable: 'medicines',
        entityId: medicineId,
        details: {'factor': factor, if (again) 'from': from, 'batches': made},
      );
    });
  }
}
