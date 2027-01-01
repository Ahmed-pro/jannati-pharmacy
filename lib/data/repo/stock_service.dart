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
import 'record_marks.dart';

/// التشغيلة الحالية لكمية قديمة. [num]/[den] كم صارت الوحدة القديمة.
class BatchPath {
  const BatchPath(this.batchId, this.num, this.den, {required this.split});

  /// null = بيعت كلها قبل التقسيم، فلا تشغيلة لها بالوحدة الجديدة.
  final String? batchId;
  final int num;
  final int den;

  /// قُسم الصنف (أو تغيّر تقسيمه) بعدها.
  final bool split;
  bool isSame(String id) => !split && batchId == id;

  /// كمية قديمة بالوحدة الحالية.
  int convert(int qty) => (qty * num * 2 + den) ~/ (den * 2);
}

/// سطر بيع مع كميته بالوحدة الحالية للصنف.
class SoldLine {
  const SoldLine(this.line, this.path, this.qty);
  final SalesInvoiceLine line;
  final BatchPath path;
  final int qty;
}

/// كمية وصلاحية تشغيلة كما كتبها المستخدم في بطاقة الصنف.
class BatchEdit {
  const BatchEdit({
    this.batchId,
    this.seenQty = 0,
    required this.batchNo,
    required this.expiry,
    required this.qty,
  });

  /// null = كمية جديدة تُضاف.
  final String? batchId;

  /// الكمية وقت فتح الشاشة، قبل أي تحويل.
  final int seenQty;
  final String batchNo;
  final String expiry;
  final int qty;
}

/// سطر بيع ظهر بخسارة.
class LossLine {
  const LossLine({
    required this.line,
    required this.medicineName,
    required this.invoiceNo,
    required this.cost,
    required this.cardCost,
  });
  final SalesInvoiceLine line;
  final String medicineName;
  final String invoiceNo;
  final Money cost;

  /// تكلفته حسب البطاقة إن كانت أقل، أو null إن كان سعر الشراء في البطاقة
  /// نفسه هو الخطأ (أو كان البيع بخسارة فعلًا).
  final Money? cardCost;
}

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

  /// أين صارت كمية التشغيلة الآن، وكم تساوي بالوحدة الحالية للصنف؟
  /// التشغيلة تُستبدل عند تقسيم العلبة (أو تغيير التقسيم) وعند تصحيح
  /// صلاحيتها، فإرجاع فاتورة قديمة يجب أن يصل للتشغيلة الموجودة اليوم.
  Future<BatchPath> pathOf(String batchId) async {
    final own = await _batch(batchId);
    final splits =
        await (db.select(db.auditLog)
              ..where(
                (t) =>
                    t.action.equals('medicine_split_box') &
                    t.entityId.equals(own.medicineId),
              )
              ..orderBy([
                (t) => OrderingTerm.asc(t.createdAt),
                (t) => OrderingTerm.asc(t.rowId),
              ]))
            .get();
    final steps = await _splitsAfter(own, splits);
    var num = 1;
    var den = 1;
    for (final s in steps) {
      final d = jsonDecode(s.details ?? '{}') as Map;
      num *= d['factor'] as int? ?? 1;
      den *= d['from'] as int? ?? 1;
    }
    final seen = <String>{};
    BatchRecord? at = own;
    while (at != null && seen.add(at.id)) {
      final move =
          await (db.select(db.auditLog)
                ..where(
                  (t) => t.action.equals(batchMove) & t.entityId.equals(at!.id),
                )
                ..orderBy([(t) => OrderingTerm.desc(t.createdAt)])
                ..limit(1))
              .getSingleOrNull();
      if (move != null) {
        at = await _batch((jsonDecode(move.details!) as Map)['to'] as String);
        continue;
      }
      if ((await _splitsAfter(at, splits)).isEmpty) {
        return BatchPath(at.id, num, den, split: steps.isNotEmpty);
      }
      // تقسيم سُجّل قبل 1.13: التشغيلة الجديدة لها نفس الرقم والصلاحية.
      BatchRecord? next;
      for (final b
          in await (db.select(db.batches)
                ..where(
                  (t) =>
                      t.medicineId.equals(own.medicineId) &
                      t.batchNo.equals(at!.batchNo) &
                      t.expiryDate.equals(at.expiryDate),
                )
                ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]))
              .get()) {
        if (!seen.contains(b.id) && (await _splitsAfter(b, splits)).isEmpty) {
          next = b;
          break;
        }
      }
      at = next;
    }
    return BatchPath(null, num, den, split: steps.isNotEmpty);
  }

  /// التقسيمات التي حصلت بعد عدّ هذه التشغيلة. [splits] مرتبة من الأقدم.
  Future<List<AuditLogData>> _splitsAfter(
    BatchRecord b,
    List<AuditLogData> splits,
  ) async {
    if (splits.isEmpty) return const [];
    final moves = await (db.select(
      db.stockMovements,
    )..where((t) => t.batchId.equals(b.id) & t.note.equals(splitNote))).get();
    final out = moves.any((x) => x.qtyDelta < 0);
    final after = [
      for (final s in splits)
        if (s.createdAt > b.createdAt || (out && s.createdAt == b.createdAt)) s,
    ];
    if (moves.any((x) => x.qtyDelta > 0)) {
      // التقسيم الذي أنشأها ليس بعدها. سجلات ما قبل 1.8 لا تذكر تشغيلاتها.
      List? made(AuditLogData s) =>
          (jsonDecode(s.details ?? '{}') as Map)['batches'] as List?;
      var i = after.indexWhere((s) => made(s)?.contains(b.id) ?? false);
      if (i < 0) i = after.indexWhere((s) => made(s) == null);
      if (i >= 0) after.removeRange(0, i + 1);
    }
    return after.isEmpty && out ? [splits.last] : after;
  }

  /// هل قُسم الصنف أو نُقلت تشغيلته بعد هذه الحركة؟
  Future<bool> splitSince(StockMovement mv) async =>
      !(await pathOf(mv.batchId)).isSame(mv.batchId);

  /// عكس حركة مخزون (يُستخدم عند إلغاء الفواتير وتعديلها).
  Future<String> reverseMovement(
    SessionContext ctx,
    StockMovement original,
    String note,
  ) => insertMovement(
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

  /// يعكس حركة تشغيلة استُبدلت، دون أن يغيّر كميتها القديمة: الكمية الفعلية
  /// ترجع (أو تخرج) من التشغيلة الحالية بحركة أخرى.
  Future<void> cancelOnOldBatch(
    SessionContext ctx,
    StockMovement mv,
    String note,
  ) async {
    Future<void> balance() => insertMovement(
      ctx,
      medicineId: mv.medicineId,
      batchId: mv.batchId,
      type: 'adjustment',
      qtyDelta: mv.qtyDelta,
      unitCost: Money(mv.unitCost),
      note: note,
    );
    // ما يزيد الكمية أولًا، فلا تصير سالبة بين الحركتين.
    if (mv.qtyDelta > 0) await balance();
    await reverseMovement(ctx, mv, note);
    if (mv.qtyDelta < 0) await balance();
  }

  /// ما بيع في أسطر فاتورة، بالوحدة الحالية لكل صنف، مع تشغيلته الحالية.
  Future<List<SoldLine>> soldNow(List<SalesInvoiceLine> lines) async {
    final meds = MedicinesRepo(db, clock: clock);
    final paths = <String, BatchPath>{};
    final cards = <String, Medicine>{};
    // التقريب تراكمي: علبة صُرفت من تشغيلتين ترجع علبة كاملة.
    final done = <(String, String?, int), (int, int)>{};
    final out = <SoldLine>[];
    for (final l in lines) {
      final p = paths[l.batchId] ??= await pathOf(l.batchId);
      if (!p.split) {
        out.add(SoldLine(l, p, l.qty));
        continue;
      }
      final m = cards[l.medicineId] ??= await meds.get(l.medicineId);
      final (num, den) = _ratio(l, p, m);
      final key = (l.medicineId, l.saleUnit, l.saleUnitQty ?? 1);
      final (q, r) = done[key] ?? (0, 0);
      final upTo = ((q + l.qty) * num * 2 + den) ~/ (den * 2);
      done[key] = (q + l.qty, upTo);
      out.add(SoldLine(l, p, upTo - r));
    }
    return out;
  }

  /// كم تساوي وحدة السطر القديمة من الوحدة الحالية. نفس الاسم أدق: علبة
  /// كانت 20 حبة وصارت 30 ترجع علبة، والحبة ترجع حبة.
  (int, int) _ratio(SalesInvoiceLine l, BatchPath p, Medicine m) {
    final now = m.saleUnits.where((u) => u.name == l.saleUnit).firstOrNull;
    return now == null ? (p.num, p.den) : (now.factor, l.saleUnitQty ?? 1);
  }

  /// يرجع بضاعة فاتورة بيع للمخزون، ولو قُسم الصنف بعدها. يعيد ما رجع لكل
  /// تشغيلة حالية لكل صنف.
  Future<Map<String, Map<String, int>>> returnSale(
    SessionContext ctx,
    List<StockMovement> moves,
    List<SalesInvoiceLine> lines,
    String note,
  ) async {
    final sold = await soldNow(lines);
    final back = <String, Map<String, int>>{};
    void add(String med, String batch, int qty) =>
        (back[med] ??= {}).update(batch, (v) => v + qty, ifAbsent: () => qty);
    for (final m in moves) {
      final p = await pathOf(m.batchId);
      if (p.isSame(m.batchId)) {
        await reverseMovement(ctx, m, note);
        add(m.medicineId, m.batchId, -m.qtyDelta);
      } else {
        await cancelOnOldBatch(ctx, m, note);
      }
    }
    final made = <String, String>{};
    for (final s in sold) {
      if (s.path.isSame(s.line.batchId) || s.qty == 0) continue;
      final old = await _batch(s.line.batchId);
      final cost = Money(
        (s.line.unitCost * s.path.den * 2 + s.path.num) ~/ (s.path.num * 2),
      );
      // بيعت كلها قبل التقسيم، فلم تنشأ لها تشغيلة بالوحدة الجديدة.
      final id =
          s.path.batchId ??
          (made[old.id] ??= await insertBatch(
            ctx,
            medicineId: old.medicineId,
            batchNo: old.batchNo,
            expiryDate: old.expiryDate,
            unitCost: cost,
          ));
      await insertMovement(
        ctx,
        medicineId: old.medicineId,
        batchId: id,
        type: 'adjustment',
        qtyDelta: s.qty,
        unitCost: cost,
        note: note,
      );
      add(old.medicineId, id, s.qty);
    }
    return back;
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

  static const _cardNote = 'تعديل من صفحة الدواء';

  /// يحفظ بطاقة صنف مع كل ما يتبعها في معاملة واحدة: الاسم والأسعار ووحدات
  /// البيع، وتحويل المخزون إن تغيّر التقسيم، وكمية وصلاحية كل تشغيلة.
  /// [old] null = صنف جديد. [i] وكميات [batches] بالوحدات الجديدة.
  /// [applyCost] سعر الشراء الجديد يصحّح تكلفة الكمية الموجودة.
  /// [fixSales] ويصحّح المبيعات السابقة التي ظهرت بخسارة.
  Future<String> saveCard(
    SessionContext ctx,
    Medicine? old,
    MedicineInput i, {
    List<BatchEdit> batches = const [],
    bool applyCost = false,
    bool fixSales = false,
  }) => db.transaction(() async {
    requirePermission(ctx, Permission.manageInventory);
    final meds = MedicinesRepo(db, clock: clock);
    final String id;
    if (old == null) {
      id = await meds.create(ctx, i);
    } else {
      id = old.id;
      if ((await meds.get(id)).rev != old.rev) throw staleEdit;
      final before = (await meds.batches(id))
        ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
      await meds.update(ctx, id, old.rev, i);
      await _saveBatches(
        ctx,
        old,
        await meds.get(id),
        before,
        {for (final e in batches) ?e.batchId: e},
        applyCost: applyCost,
        emptyToo: fixSales,
      );
    }
    for (final e in batches.where((e) => e.batchId == null)) {
      await addOpeningStock(
        ctx,
        medicineId: id,
        batchNo: e.batchNo,
        expiryInput: e.expiry,
        qty: e.qty,
        unitCost: i.purchasePrice,
      );
    }
    if (fixSales) await fixLossSales(ctx, medicineId: id);
    return id;
  });

  Future<void> _saveBatches(
    SessionContext ctx,
    Medicine old,
    Medicine m,
    List<BatchStock> before,
    Map<String, BatchEdit> edits, {
    required bool applyCost,
    required bool emptyToo,
  }) async {
    final link = linkUnits(old.saleUnits, m.saleUnits);
    final cardPrice = m.saleUnits.firstWhere((u) => u.name == link.to.name);
    final samePrice = cardPrice.price == link.from.price;
    final price = Money(m.purchasePrice);
    final made = <String>[];
    for (final b in before) {
      final e = edits[b.batchId];
      if (e != null && e.seenQty != b.qty) {
        throw const BusinessException(
          'تغيّرت الكمية أثناء التعديل. ارجع وافتح الدواء من جديد',
        );
      }
      if (b.qty < 0 && e == null) {
        if (!link.converts) continue;
        throw const BusinessException(
          'كمية هذا الدواء بالسالب. افتحه واكتب الموجود على الرف أولًا',
        );
      }
      if (b.qty == 0 && (e == null || e.qty == 0)) {
        if (applyCost &&
            emptyToo &&
            b.unitCost != price &&
            (await pathOf(b.batchId)).isSame(b.batchId)) {
          await _fixBatchCost(ctx, b, price);
        }
        continue;
      }
      final qty = e?.qty ?? link.convert(b.qty);
      if (qty < 0) {
        throw const BusinessException('الكمية لا يمكن أن تكون سالبة');
      }
      final batchNo = e == null
          ? b.batchNo
          : requireText(e.batchNo, 'رقم التشغيلة');
      final expiry = e == null || e.expiry.trim() == b.expiryDate
          ? b.expiryDate
          : parseExpiry(e.expiry);
      if (expiry == null) {
        throw const BusinessException(
          'تاريخ الصلاحية غير صحيح (مثال: 03/2027)',
        );
      }
      final moved = batchNo != b.batchNo || expiry != b.expiryDate;
      if (!link.converts && !moved) {
        if (qty != b.qty) {
          final mv = await insertMovement(
            ctx,
            medicineId: m.id,
            batchId: b.batchId,
            type: 'adjustment',
            qtyDelta: qty - b.qty,
            unitCost: b.unitCost,
            note: _cardNote,
          );
          await audit.log(
            ctx,
            'stock_adjustment',
            entityTable: 'stock_movements',
            entityId: mv,
            details: {'from': b.qty, 'to': qty, 'reason': _cardNote},
          );
        }
        if (applyCost && b.unitCost != price) {
          await _fixBatchCost(ctx, b, price);
        }
        continue;
      }
      if (b.qty != 0) {
        await insertMovement(
          ctx,
          medicineId: m.id,
          batchId: b.batchId,
          type: 'adjustment',
          qtyDelta: -b.qty,
          unitCost: b.unitCost,
          note: link.converts ? splitNote : _cardNote,
        );
      }
      if (qty == 0) continue;
      final cost = applyCost
          ? price
          : rescaleCost(b.unitCost, link.from.factor, link.to.factor);
      final own = unitsOfBatch(
        old,
        b,
      ).firstWhere((u) => u.name == link.from.name).price;
      final id = await insertBatch(
        ctx,
        medicineId: m.id,
        batchNo: batchNo,
        expiryDate: expiry,
        unitCost: cost,
        saleUnits: !samePrice || own == cardPrice.price
            ? null
            : encodePackUnits(repriceUnits(m.saleUnits, link.to.name, own)),
      );
      made.add(id);
      await audit.log(
        ctx,
        batchMove,
        entityTable: 'batches',
        entityId: b.batchId,
        details: {'to': id},
      );
      await insertMovement(
        ctx,
        medicineId: m.id,
        batchId: id,
        type: 'adjustment',
        qtyDelta: qty,
        unitCost: cost,
        note: link.converts ? splitNote : _cardNote,
      );
    }
    if (link.converts) {
      await audit.log(
        ctx,
        'medicine_split_box',
        entityTable: 'medicines',
        entityId: m.id,
        details: {
          'factor': link.to.factor,
          'from': link.from.factor,
          'batches': made,
        },
      );
    }
  }

  Future<void> _fixBatchCost(SessionContext ctx, BatchStock b, Money cost) =>
      audit.log(
        ctx,
        batchCostFix,
        entityTable: 'batches',
        entityId: b.batchId,
        details: {'cost': cost.agorot, 'was': b.unitCost.agorot},
      );

  /// أسطر بيع تكلفتها أكبر من ثمنها (فواتير سارية)، الأحدث أولًا.
  Future<List<LossLine>> lossLines({String? medicineId}) async {
    final rows = await db
        .customSelect(
          'SELECT * FROM (SELECT l.*, i.invoice_no, m.trade_name, '
          '${lineCostSql('l')} AS real_cost '
          'FROM sales_invoice_lines l '
          'JOIN sales_invoices i ON i.id = l.invoice_id '
          'JOIN medicines m ON m.id = l.medicine_id '
          'WHERE (?1 IS NULL OR l.medicine_id = ?1) '
          'AND NOT EXISTS (SELECT 1 FROM sales_invoice_voids v '
          'WHERE v.invoice_id = i.id)) '
          'WHERE real_cost > line_total ORDER BY created_at DESC',
          variables: [Variable<String>(medicineId)],
        )
        .get();
    final meds = MedicinesRepo(db, clock: clock);
    final cards = <String, Medicine>{};
    final out = <LossLine>[];
    for (final r in rows) {
      final l = db.salesInvoiceLines.map(r.data);
      final m = cards[l.medicineId] ??= await meds.get(l.medicineId);
      final cost = Money(r.read<int>('real_cost'));
      final right = await _cardCost(l, m);
      out.add(
        LossLine(
          line: l,
          medicineName: r.read<String>('trade_name'),
          invoiceNo: r.read<String>('invoice_no'),
          cost: cost,
          cardCost: right != null && right < cost ? right : null,
        ),
      );
    }
    return out;
  }

  /// تكلفة السطر حسب سعر الشراء الحالي في البطاقة، أو null إن لم نعرف كم
  /// تساوي وحدته القديمة اليوم.
  Future<Money?> _cardCost(SalesInvoiceLine l, Medicine m) async {
    final known = m.saleUnits.any((u) => u.name == l.saleUnit);
    final p = await pathOf(l.batchId);
    if (!known && !p.split && l.saleUnit != null && m.unit != null) return null;
    final (num, den) = known || p.split ? _ratio(l, p, m) : (1, 1);
    return Money((m.purchasePrice * l.qty * num * 2 + den) ~/ (den * 2));
  }

  /// يصحّح تكلفة المبيعات التي ظهرت بخسارة حسب سعر الشراء في البطاقة.
  /// يعيد عدد الأسطر المصححة.
  Future<int> fixLossSales(SessionContext ctx, {String? medicineId}) async {
    requirePermission(ctx, Permission.manageInventory);
    return db.transaction(() async {
      var n = 0;
      for (final x in await lossLines(medicineId: medicineId)) {
        if (x.cardCost == null) continue;
        await audit.log(
          ctx,
          saleCostFix,
          entityTable: 'sales_invoice_lines',
          entityId: x.line.id,
          details: {'cost': x.cardCost!.agorot, 'was': x.cost.agorot},
        );
        n++;
      }
      return n;
    });
  }

  /// حذف صنف نهائيًا من التطبيق: يخرج مخزونه ولا يظهر حتى في المؤرشف.
  /// مبيعاته السابقة تبقى في الفواتير والأرباح.
  Future<void> deleteMedicine(SessionContext ctx, String medicineId) =>
      db.transaction(() async {
        requirePermission(ctx, Permission.manageInventory);
        final meds = MedicinesRepo(db, clock: clock);
        for (final b in await meds.batches(medicineId)) {
          if (b.qty == 0) continue;
          await insertMovement(
            ctx,
            medicineId: medicineId,
            batchId: b.batchId,
            type: 'adjustment',
            qtyDelta: -b.qty,
            unitCost: b.unitCost,
            note: 'حذف الدواء',
          );
        }
        final m = await meds.get(medicineId);
        if (!m.archived) await meds.setArchived(ctx, m.id, m.rev, true);
        await audit.log(
          ctx,
          medicineDelete,
          entityTable: 'medicines',
          entityId: medicineId,
          details: {'name': m.tradeName},
        );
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
              ? 'هذا الدواء غير مقسّم من علبة'
              : 'هذا الدواء مقسّم أو لا يُباع بالعلبة',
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
        throw const BusinessException(
          'كمية هذا الدواء بالسالب. افتحه واكتب الموجود على الرف أولًا',
        );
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
        await audit.log(
          ctx,
          batchMove,
          entityTable: 'batches',
          entityId: b.batchId,
          details: {'to': id},
        );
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
