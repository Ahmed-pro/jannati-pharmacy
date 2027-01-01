import 'package:drift/drift.dart';

import '../../core/clock.dart';
import '../../core/dates.dart';
import '../../core/errors.dart';
import '../../core/ids.dart';
import '../../core/money.dart';
import '../../core/payment_methods.dart';
import '../../core/permissions.dart';
import '../../core/session.dart';
import '../../core/units.dart';
import '../db/database.dart';
import 'audit.dart';
import 'cashbox_service.dart';
import 'master_support.dart';
import 'medicines_repo.dart';
import 'search.dart';
import 'stock_service.dart';
import 'user_names.dart';

class PurchaseLineInput {
  const PurchaseLineInput({
    required this.medicineId,
    required this.batchNo,
    required this.expiryInput,
    required this.qty,
    required this.unitCost,
    this.saleUnits,
    this.batchId,
  });

  /// عند تعديل فاتورة: التشغيلة التي أنشأها هذا السطر قبل التعديل.
  final String? batchId;
  final String medicineId;
  final String batchNo;

  /// كما يكتبه المستخدم: 03/2027 أو 2027-03-31.
  final String expiryInput;
  final int qty;

  /// تكلفة الوحدة الصافية (بعد أي خصم من المورد).
  final Money unitCost;

  /// أسعار البيع الجديدة لهذه الكمية، أو null لإبقاء السعر الحالي.
  final List<SaleUnit>? saleUnits;

  Money get total => unitCost.times(qty);

  PurchaseLineInput forBatch(String? batchId) => PurchaseLineInput(
    medicineId: medicineId,
    batchNo: batchNo,
    expiryInput: expiryInput,
    qty: qty,
    unitCost: unitCost,
    saleUnits: saleUnits,
    batchId: batchId,
  );
}

class PurchaseDraft {
  PurchaseDraft({
    String? id,
    required this.supplierId,
    this.supplierInvoiceNo,
    required this.invoiceDate,
    required this.lines,
    this.paidAmount = const Money.zero(),
    this.paidMethod = 'cash',
    this.note,
  }) : id = id ?? newId();

  /// يُحجز عند فتح شاشة الفاتورة، فالضغط المزدوج لا يُنشئ فاتورتين.
  final String id;
  final String supplierId;
  final String? supplierInvoiceNo;
  final String invoiceDate;
  final List<PurchaseLineInput> lines;
  final Money paidAmount;
  final String paidMethod;
  final String? note;

  Money get total => lines.fold(const Money.zero(), (sum, l) => sum + l.total);
}

class PurchaseSummary {
  const PurchaseSummary({
    required this.invoice,
    required this.supplierName,
    required this.paid,
    required this.voided,
    this.edited = false,
    this.createdByName,
    this.voidedByName,
  });
  final PurchaseInvoice invoice;

  /// الموظف الذي أدخل الفاتورة، والذي ألغاها إن أُلغيت.
  final String? createdByName;
  final String? voidedByName;
  final String supplierName;
  final Money paid;
  final bool voided;

  /// حلّت محلها نسخة معدّلة (إلغاؤها جزء من التعديل).
  final bool edited;
  Money get total => Money(invoice.total);
  Money get remaining => voided ? const Money.zero() : total - paid;
}

class PurchaseLineView {
  const PurchaseLineView(
    this.line,
    this.medicineName,
    this.batchNo,
    this.expiry, {
    this.unit,
    this.packUnits,
  });
  final String? unit;
  final String? packUnits;
  final PurchaseInvoiceLine line;
  final String medicineName;
  final String batchNo;
  final String expiry;
}

/// سطر فاتورة محفوظة جاهز للتعديل.
class PurchaseEditLine {
  const PurchaseEditLine({
    required this.line,
    required this.medicine,
    required this.batch,
    required this.locked,
  });
  final PurchaseInvoiceLine line;
  final MedicineStock medicine;
  final BatchStock batch;

  /// قُسمت علبة الصنف بعد الفاتورة: يبقى السطر كما هو.
  final bool locked;

  /// ما خرج من كمية السطر (بيع أو تلف أو تسوية).
  int get used => line.qty - batch.qty;
}

/// فواتير الشراء: ترحيل الفاتورة يُنشئ التشغيلات وحركات الدخول والدفعة
/// في معاملة واحدة. الإلغاء يعكس كل شيء بقيود موثقة.
class PurchasesService {
  PurchasesService(this.db, {this.clock = const Clock()})
    : audit = AuditLogger(db, clock: clock),
      stock = StockService(db, clock: clock),
      medicines = MedicinesRepo(db, clock: clock);

  final AppDatabase db;
  final Clock clock;
  final AuditLogger audit;
  final StockService stock;
  final MedicinesRepo medicines;

  Future<bool> exists(String id) async =>
      (await (db.select(
        db.purchaseInvoices,
      )..where((t) => t.id.equals(id))).getSingleOrNull()) !=
      null;

  /// يفحص المسودة ويعيد أسطرها مع تواريخ الصلاحية، وتاريخ الفاتورة.
  /// [oldExpiry] صلاحية تشغيلات الفاتورة قبل تعديلها: ما انتهى بعد الشراء
  /// يبقى مقبولًا كما كان.
  (List<(PurchaseLineInput, String)>, String) _check(
    PurchaseDraft d, {
    Map<String, String> oldExpiry = const {},
  }) {
    if (d.lines.isEmpty) {
      throw const BusinessException('أضف صنفًا واحدًا على الأقل');
    }
    final invoiceDate = parseExpiry(d.invoiceDate);
    if (invoiceDate == null) {
      throw const BusinessException('تاريخ الفاتورة غير صحيح');
    }
    final today = todayLocal();
    final parsed = <(PurchaseLineInput, String)>[];
    for (final l in d.lines) {
      if (l.qty <= 0) {
        throw const BusinessException('الكمية يجب أن تكون أكبر من صفر');
      }
      if (l.unitCost.isNegative) {
        throw const BusinessException('سعر الشراء غير صحيح');
      }
      requireText(l.batchNo, 'رقم التشغيلة');
      final exp = parseExpiry(l.expiryInput);
      if (exp == null) {
        throw BusinessException('تاريخ صلاحية غير صحيح: ${l.expiryInput}');
      }
      if (exp.compareTo(today) < 0 && oldExpiry[l.batchId] != exp) {
        throw BusinessException('لا يمكن شراء دواء منتهي الصلاحية ($exp)');
      }
      parsed.add((l, exp));
    }
    final total = d.total;
    if (d.paidAmount.isNegative) {
      throw const BusinessException('المبلغ المدفوع غير صحيح');
    }
    if (d.paidAmount > total) {
      throw const BusinessException('المبلغ المدفوع أكبر من إجمالي الفاتورة');
    }
    if (d.paidAmount.isPositive && !paidMethods.contains(d.paidMethod)) {
      throw const BusinessException('اختر طريقة الدفع');
    }
    return (parsed, invoiceDate);
  }

  Future<String> post(SessionContext ctx, PurchaseDraft d) async {
    requirePermission(ctx, Permission.managePurchases);
    final (parsed, invoiceDate) = _check(d);
    return db.transaction(() async {
      // منع التكرار: نفس المسودة لا تُرحّل مرتين.
      if (await exists(d.id)) return d.id;
      if (d.paidMethod == 'cash') await ensureCashAvailable(db, d.paidAmount);
      final now = clock.nowMs();
      await _insertHeader(ctx, d, invoiceDate, now);
      var lineNo = 0;
      for (final (l, exp) in parsed) {
        lineNo++;
        final own = await stock.priceForNewStock(
          ctx,
          l.medicineId,
          l.saleUnits,
        );
        final batchId = await stock.insertBatch(
          ctx,
          medicineId: l.medicineId,
          batchNo: l.batchNo.trim(),
          expiryDate: exp,
          unitCost: l.unitCost,
          saleUnits: own,
        );
        await _insertLine(ctx, d.id, lineNo, l, batchId, now);
        await medicines.updateLastCost(ctx, l.medicineId, l.unitCost);
      }
      await _insertPayment(ctx, d, now);
      await audit.log(
        ctx,
        'purchase_post',
        entityTable: 'purchase_invoices',
        entityId: d.id,
        details: {'total': d.total.agorot, 'paid': d.paidAmount.agorot},
      );
      return d.id;
    });
  }

  Future<void> _insertHeader(
    SessionContext ctx,
    PurchaseDraft d,
    String invoiceDate,
    int now,
  ) => db
      .into(db.purchaseInvoices)
      .insert(
        PurchaseInvoicesCompanion.insert(
          id: d.id,
          createdAt: now,
          createdBy: ctx.userId,
          deviceId: ctx.deviceId,
          supplierId: d.supplierId,
          supplierInvoiceNo: Value(clean(d.supplierInvoiceNo)),
          invoiceDate: invoiceDate,
          subtotal: d.total.agorot,
          total: d.total.agorot,
          note: Value(clean(d.note)),
        ),
      );

  /// بند الفاتورة وحركة دخوله.
  Future<void> _insertLine(
    SessionContext ctx,
    String invoiceId,
    int lineNo,
    PurchaseLineInput l,
    String batchId,
    int now,
  ) async {
    await db
        .into(db.purchaseInvoiceLines)
        .insert(
          PurchaseInvoiceLinesCompanion.insert(
            id: newId(),
            createdAt: now,
            createdBy: ctx.userId,
            deviceId: ctx.deviceId,
            purchaseInvoiceId: invoiceId,
            lineNo: lineNo,
            medicineId: l.medicineId,
            batchId: batchId,
            qty: l.qty,
            unitCost: l.unitCost.agorot,
            lineTotal: l.total.agorot,
          ),
        );
    await stock.insertMovement(
      ctx,
      medicineId: l.medicineId,
      batchId: batchId,
      type: 'purchase',
      qtyDelta: l.qty,
      unitCost: l.unitCost,
      sourceTable: 'purchase_invoices',
      sourceId: invoiceId,
    );
  }

  Future<void> _insertPayment(
    SessionContext ctx,
    PurchaseDraft d,
    int now,
  ) async {
    if (!d.paidAmount.isPositive) return;
    await db
        .into(db.payments)
        .insert(
          PaymentsCompanion.insert(
            id: newId(),
            createdAt: now,
            createdBy: ctx.userId,
            deviceId: ctx.deviceId,
            direction: 'out',
            method: d.paidMethod,
            amount: d.paidAmount.agorot,
            partyType: 'supplier',
            partyId: Value(d.supplierId),
            purpose: 'purchase',
            sourceTable: const Value('purchase_invoices'),
            sourceId: Value(d.id),
            confirmedAt: Value(d.paidMethod == 'cash' ? null : now),
          ),
        );
  }

  /// سبب الإلغاء المحفوظ مع الفاتورة التي حلّت محلها نسخة معدّلة.
  static const editReason = 'تعديل الفاتورة';
  static const _editNote = 'تعديل فاتورة شراء';

  /// أسطر فاتورة محفوظة كما تحتاجها شاشة التعديل.
  Future<List<PurchaseEditLine>> editLines(String invoiceId) async {
    final moves = await _purchaseMoves(invoiceId);
    final out = <PurchaseEditLine>[];
    for (final l in await _linesOf(invoiceId)) {
      final med = await medicines.stockOf(l.medicineId);
      out.add(
        PurchaseEditLine(
          line: l,
          medicine: med,
          batch: (await medicines.batches(l.medicineId))
              .firstWhere((b) => b.batchId == l.batchId),
          locked: await stock.splitSince(moves[l.batchId]!),
        ),
      );
    }
    return out;
  }

  /// طريقة ومبلغ الدفعة المسجلة مع الفاتورة، أو null.
  Future<Payment?> paymentOf(String invoiceId) =>
      (db.select(db.payments)
            ..where(
              (t) =>
                  t.sourceTable.equals('purchase_invoices') &
                  t.sourceId.equals(invoiceId) &
                  t.purpose.equals('purchase'),
            )
            ..limit(1))
          .getSingleOrNull();

  Future<List<PurchaseInvoiceLine>> _linesOf(String invoiceId) =>
      (db.select(db.purchaseInvoiceLines)
            ..where((t) => t.purchaseInvoiceId.equals(invoiceId))
            ..orderBy([(t) => OrderingTerm.asc(t.lineNo)]))
          .get();

  /// حركات دخول الفاتورة حسب التشغيلة (لكل سطر تشغيلته).
  Future<Map<String, StockMovement>> _purchaseMoves(String invoiceId) async => {
    for (final m
        in await (db.select(db.stockMovements)..where(
              (t) =>
                  t.sourceTable.equals('purchase_invoices') &
                  t.sourceId.equals(invoiceId) &
                  t.type.equals('purchase'),
            ))
            .get())
      m.batchId: m,
  };

  /// تعديل فاتورة محفوظة. السجلات ثابتة، فتُسجل نسخة جديدة بمعرّف [d] وتُلغى
  /// القديمة وتُعكس دفعتها، في معاملة واحدة. يعيد معرّف النسخة الجديدة.
  ///
  /// سطر لم يتغير فيه غير الكمية يبقى على تشغيلته. وما تغيرت تكلفته أو
  /// صلاحيته أو سعره ينتقل لتشغيلة جديدة ومعه ما بيع منه، فتبقى الكمية على
  /// الرف صحيحة، وتبقى أرباح المبيعات السابقة كما سُجلت.
  Future<String> edit(
    SessionContext ctx,
    String invoiceId,
    PurchaseDraft d,
  ) async {
    requirePermission(ctx, Permission.managePurchases);
    requirePermission(ctx, Permission.voidInvoices);
    return db.transaction(() async {
      if (await exists(d.id)) return d.id;
      final gone = await (db.select(
        db.purchaseInvoiceVoids,
      )..where((t) => t.purchaseInvoiceId.equals(invoiceId))).getSingleOrNull();
      if (gone != null) {
        throw const BusinessException(
          'هذه الفاتورة أُلغيت أو عُدّلت من قبل. افتحها من جديد',
        );
      }
      final moves = await _purchaseMoves(invoiceId);
      final old = {
        for (final m in moves.values)
          m.batchId: (await medicines.batches(m.medicineId))
              .firstWhere((b) => b.batchId == m.batchId),
      };
      int used(String batchId) => moves[batchId]!.qtyDelta - old[batchId]!.qty;
      // أصناف قُسمت علبتها (أو صُححت صلاحيتها) بعد الفاتورة.
      final paths = {
        for (final id in moves.keys)
          if (await stock.splitSince(moves[id]!)) id: await stock.pathOf(id),
      };
      final (parsed, invoiceDate) = _check(
        d,
        oldExpiry: {for (final b in old.values) b.batchId: b.expiryDate},
      );
      final now = clock.nowMs();
      await _insertHeader(ctx, d, invoiceDate, now);

      // 1) أي سطر يبقى على تشغيلته؟
      final left = {...old};
      final plan = <(PurchaseLineInput, String, BatchStock?, bool)>[];
      for (final (l, exp) in parsed) {
        final b = old[l.batchId]?.medicineId == l.medicineId
            ? left.remove(l.batchId)
            : null;
        final keep =
            b != null &&
            b.batchNo == l.batchNo.trim() &&
            b.expiryDate == exp &&
            b.enteredCost == l.unitCost &&
            l.saleUnits == null &&
            (l.qty == moves[b.batchId]!.qtyDelta || l.qty >= used(b.batchId));
        if (b != null && paths[b.batchId] != null) {
          if (!keep || l.qty != moves[b.batchId]!.qtyDelta) {
            throw BusinessException(
              '"${(await medicines.get(l.medicineId)).tradeName}" قُسمت علبته '
              'بعد هذه الفاتورة. لتغييره احذفه من الفاتورة وأضفه من جديد',
            );
          }
        }
        plan.add((l, exp, b, keep));
      }

      // 2) ما تغيّر أو حُذف يخرج من تشغيلته. ما بيع منه ينتقل للجديدة.
      final sold = <String, int>{};
      for (final b in [
        ...left.values,
        for (final (_, _, b, keep) in plan)
          if (b != null && !keep) b,
      ]) {
        final path = paths[b.batchId];
        if (path != null) {
          final n = await _takeOut(ctx, moves[b.batchId]!, path);
          if (n > 0) {
            sold.update(b.medicineId, (v) => v + n, ifAbsent: () => n);
          }
          continue;
        }
        final n = used(b.batchId);
        final replaced = parsed.any((x) => x.$1.medicineId == b.medicineId);
        if (n > 0 || (n < 0 && replaced)) {
          await stock.insertMovement(
            ctx,
            medicineId: b.medicineId,
            batchId: b.batchId,
            type: 'adjustment',
            qtyDelta: n,
            unitCost: b.unitCost,
            note: _editNote,
          );
          sold.update(b.medicineId, (v) => v + n, ifAbsent: () => n);
        }
        await stock.reverseMovement(ctx, moves[b.batchId]!, _editNote);
      }

      // 3) أسطر النسخة الجديدة.
      final fresh = <(String medicine, String batch, Money cost, int free)>[];
      for (final (i, (l, exp, b, keep)) in plan.indexed) {
        final String batchId;
        if (keep) {
          batchId = b!.batchId;
        } else if (b != null && l.saleUnits == null) {
          // نفس البضاعة بتصحيح: تبقى بترتيبها وسعر بيعها.
          batchId = await stock.insertBatch(
            ctx,
            medicineId: l.medicineId,
            batchNo: l.batchNo.trim(),
            expiryDate: exp,
            unitCost: l.unitCost,
            saleUnits: b.saleUnits,
            createdAt: b.createdAt,
          );
        } else {
          batchId = await stock.insertBatch(
            ctx,
            medicineId: l.medicineId,
            batchNo: l.batchNo.trim(),
            expiryDate: exp,
            unitCost: l.unitCost,
            saleUnits: await stock.priceForNewStock(
              ctx,
              l.medicineId,
              l.saleUnits,
            ),
          );
        }
        await _insertLine(ctx, d.id, i + 1, l, batchId, now);
        var free = l.qty;
        if (keep) {
          await stock.reverseMovement(ctx, moves[batchId]!, _editNote);
          free = l.qty - used(batchId);
        }
        fresh.add((l.medicineId, batchId, l.unitCost, free));
        if ((b == null || b.enteredCost != l.unitCost) &&
            !await _boughtLater(l.medicineId, invoiceId, invoiceDate)) {
          await medicines.updateLastCost(ctx, l.medicineId, l.unitCost);
        }
      }

      // 4) ما بيع من الكمية القديمة يُخصم من الجديدة.
      for (final MapEntry(key: medicineId, value: total) in sold.entries) {
        var n = total;
        for (final (m, batchId, cost, free) in fresh) {
          if (m != medicineId || n == 0) continue;
          final take = n < 0 || n < free ? n : free;
          if (take == 0) continue;
          await stock.insertMovement(
            ctx,
            medicineId: medicineId,
            batchId: batchId,
            type: 'adjustment',
            qtyDelta: -take,
            unitCost: cost,
            note: _editNote,
          );
          n -= take;
        }
        if (n > 0) {
          final med = await medicines.get(medicineId);
          throw BusinessException(
            'بيع أو صُرف ${describeQty(total, med.saleUnits)} من '
            '"${med.tradeName}"، والكمية بعد التعديل لا تكفيها',
          );
        }
      }

      // 5) إلغاء القديمة ودفعتها، ثم الدفعة الجديدة.
      await db
          .into(db.purchaseInvoiceVoids)
          .insert(
            PurchaseInvoiceVoidsCompanion.insert(
              id: newId(),
              createdAt: now,
              createdBy: ctx.userId,
              deviceId: ctx.deviceId,
              purchaseInvoiceId: invoiceId,
              reason: editReason,
            ),
          );
      await reversePaymentsFor(ctx, db, 'purchase_invoices', invoiceId, now);
      if (d.paidMethod == 'cash') await ensureCashAvailable(db, d.paidAmount);
      await _insertPayment(ctx, d, now);
      await audit.log(
        ctx,
        'purchase_edit',
        entityTable: 'purchase_invoices',
        entityId: d.id,
        details: {
          'from': invoiceId,
          'total': d.total.agorot,
          'paid': d.paidAmount.agorot,
        },
      );
      return d.id;
    });
  }

  /// يُخرج كمية فاتورة شراء قُسم صنفها بعدها من تشغيلته الحالية، ويعيد ما
  /// لم يبقَ منها (بيع أو صُرف) بالوحدة الحالية.
  Future<int> _takeOut(
    SessionContext ctx,
    StockMovement mv,
    BatchPath path,
  ) async {
    await stock.cancelOnOldBatch(ctx, mv, _editNote);
    final want = path.convert(mv.qtyDelta);
    final id = path.batchId;
    final has = id == null ? 0 : await db.batchQty(id);
    final take = has < want ? (has < 0 ? 0 : has) : want;
    if (take > 0) {
      await stock.insertMovement(
        ctx,
        medicineId: mv.medicineId,
        batchId: id!,
        type: 'adjustment',
        qtyDelta: -take,
        unitCost: Money(
          (mv.unitCost * path.den * 2 + path.num) ~/ (path.num * 2),
        ),
        note: _editNote,
      );
    }
    return want - take;
  }

  /// هل اشتُري الصنف بفاتورة تاريخها بعد [date]؟ عندها سعر شرائه من الأحدث.
  Future<bool> _boughtLater(
    String medicineId,
    String exceptInvoice,
    String date,
  ) async {
    final r = await db
        .customSelect(
          'SELECT EXISTS (SELECT 1 FROM purchase_invoice_lines l '
          'JOIN purchase_invoices p ON p.id = l.purchase_invoice_id '
          'WHERE l.medicine_id = ?1 AND p.id <> ?2 AND p.invoice_date > ?3 '
          'AND NOT EXISTS (SELECT 1 FROM purchase_invoice_voids v '
          'WHERE v.purchase_invoice_id = p.id)) AS x',
          variables: [
            Variable.withString(medicineId),
            Variable.withString(exceptInvoice),
            Variable.withString(date),
          ],
        )
        .getSingle();
    return r.read<bool>('x');
  }

  /// إلغاء فاتورة شراء: سجل إلغاء + عكس حركات المخزون + عكس الدفعات.
  /// يُرفض إذا كان جزء من الكمية قد بيع أو صُرف.
  Future<void> voidInvoice(
    SessionContext ctx,
    String invoiceId,
    String reason,
  ) async {
    requirePermission(ctx, Permission.voidInvoices);
    final why = requireText(reason, 'سبب الإلغاء');
    await db.transaction(() async {
      final already = await (db.select(
        db.purchaseInvoiceVoids,
      )..where((t) => t.purchaseInvoiceId.equals(invoiceId))).getSingleOrNull();
      if (already != null) {
        throw const BusinessException('هذه الفاتورة ملغاة مسبقًا');
      }
      final now = clock.nowMs();
      await db
          .into(db.purchaseInvoiceVoids)
          .insert(
            PurchaseInvoiceVoidsCompanion.insert(
              id: newId(),
              createdAt: now,
              createdBy: ctx.userId,
              deviceId: ctx.deviceId,
              purchaseInvoiceId: invoiceId,
              reason: why,
            ),
          );
      final moves =
          await (db.select(db.stockMovements)..where(
                (t) =>
                    t.sourceTable.equals('purchase_invoices') &
                    t.sourceId.equals(invoiceId) &
                    t.type.equals('purchase'),
              ))
              .get();
      for (final m in moves) {
        if (await stock.splitSince(m)) {
          final left = await _takeOut(ctx, m, await stock.pathOf(m.batchId));
          if (left > 0) {
            final med = await medicines.get(m.medicineId);
            throw BusinessException(
              'لا يمكن إلغاء الفاتورة: بيع أو صُرف '
              '${describeQty(left, med.saleUnits)} من "${med.tradeName}"',
            );
          }
          continue;
        }
        final available = await db.batchQty(m.batchId);
        if (available < m.qtyDelta) {
          final med = await medicines.get(m.medicineId);
          throw BusinessException(
            'لا يمكن إلغاء الفاتورة: بيع أو صُرف جزء من "${med.tradeName}" '
            '(المتبقي $available من ${m.qtyDelta})',
          );
        }
        await stock.reverseMovement(ctx, m, 'إلغاء فاتورة شراء: $why');
      }
      await reversePaymentsFor(ctx, db, 'purchase_invoices', invoiceId, now);
      await audit.log(
        ctx,
        'purchase_void',
        entityTable: 'purchase_invoices',
        entityId: invoiceId,
        details: {'reason': why},
      );
    });
  }

  static final _summarySql =
      '''
    SELECT p.*, s.name AS supplier_name,
      ${userNameSql('p.created_by')} AS created_by_name,
      (SELECT ${userNameSql('v.created_by')} FROM purchase_invoice_voids v
        WHERE v.purchase_invoice_id = p.id) AS voided_by_name,
      COALESCE((SELECT SUM(CASE WHEN direction = 'out' THEN amount ELSE -amount END)
                FROM payments WHERE source_table = 'purchase_invoices'
                  AND source_id = p.id), 0) AS paid,
      EXISTS (SELECT 1 FROM purchase_invoice_voids v WHERE v.purchase_invoice_id = p.id) AS voided,
      EXISTS (SELECT 1 FROM purchase_invoice_voids v WHERE v.purchase_invoice_id = p.id
                AND v.reason = '$editReason') AS edited
    FROM purchase_invoices p JOIN suppliers s ON s.id = p.supplier_id
  ''';

  PurchaseSummary _mapSummary(QueryRow r) => PurchaseSummary(
    invoice: db.purchaseInvoices.map(r.data),
    supplierName: r.read<String>('supplier_name'),
    createdByName: r.readNullable<String>('created_by_name'),
    voidedByName: r.readNullable<String>('voided_by_name'),
    paid: Money(r.read<int>('paid')),
    voided: r.read<bool>('voided'),
    edited: r.read<bool>('edited'),
  );

  /// الفواتير بتاريخها، الأحدث أولًا. [query] اسم المورد أو رقم الفاتورة أو
  /// اسم دواء فيها.
  Stream<List<PurchaseSummary>> watchAll({String query = '', int limit = 500}) {
    final search = SearchWords(query, first: 2);
    final head = searchSql(['s.name', 'p.supplier_invoice_no']);
    final name = searchSql(['m.trade_name', 'm.scientific_name']);
    final found = search.where(
      (like) =>
          '$head $like OR EXISTS (SELECT 1 FROM purchase_invoice_lines l '
          'JOIN medicines m ON m.id = l.medicine_id '
          'WHERE l.purchase_invoice_id = p.id AND $name $like)',
    );
    return db
        .customSelect(
          '$_summarySql WHERE NOT edited AND $found '
          'ORDER BY p.invoice_date DESC, p.created_at DESC LIMIT ?1',
          variables: [Variable.withInt(limit), ...search.variables],
          readsFrom: {
            db.purchaseInvoices,
            db.suppliers,
            db.payments,
            db.purchaseInvoiceVoids,
            db.appUsers,
          },
        )
        .watch()
        .map((rows) => rows.map(_mapSummary).toList());
  }

  Stream<PurchaseSummary> watchOne(String id) => db
      .customSelect(
        '$_summarySql WHERE p.id = ?',
        variables: [Variable.withString(id)],
        readsFrom: {
          db.purchaseInvoices,
          db.suppliers,
          db.payments,
          db.purchaseInvoiceVoids,
          db.appUsers,
        },
      )
      .watchSingle()
      .map(_mapSummary);

  Future<List<PurchaseLineView>> lines(String invoiceId) async {
    final rows = await db
        .customSelect(
          'SELECT l.*, m.trade_name, m.unit, m.pack_units, b.batch_no, b.expiry_date FROM purchase_invoice_lines l '
          'JOIN medicines m ON m.id = l.medicine_id JOIN batches b ON b.id = l.batch_id '
          'WHERE l.purchase_invoice_id = ? ORDER BY l.line_no',
          variables: [Variable.withString(invoiceId)],
        )
        .get();
    final out = <PurchaseLineView>[];
    for (final r in rows) {
      final line = db.purchaseInvoiceLines.map(r.data);
      // قُسم الصنف بعدها: العدد بالوحدة القديمة، فلا يُكتب معه اسم الجديدة.
      final split = (await stock.pathOf(line.batchId)).split;
      out.add(
        PurchaseLineView(
          line,
          r.read<String>('trade_name'),
          r.read<String>('batch_no'),
          r.read<String>('expiry_date'),
          unit: split ? null : r.readNullable<String>('unit'),
          packUnits: r.readNullable<String>('pack_units'),
        ),
      );
    }
    return out;
  }
}

/// حذف دفعة سُجلت وحدها بالخطأ ([loosePayments]): قيد عكسي بنفس المبلغ
/// والطريقة. الأصل يبقى محفوظًا، ولا يظهر ولا يُحسب في أي يوم.
Future<String> removePayment(
  SessionContext ctx,
  AppDatabase db,
  AuditLogger audit, {
  required String paymentId,
  required Set<String> purposes,
  required String reason,
  required String action,
  required int now,
}) async {
  final why = requireText(reason, 'سبب الحذف');
  final rid = newId();
  await db.transaction(() async {
    final p = await (db.select(
      db.payments,
    )..where((t) => t.id.equals(paymentId))).getSingleOrNull();
    if (p == null || !purposes.contains(p.purpose)) {
      throw const BusinessException('الدفعة غير موجودة');
    }
    final done = await (db.select(
      db.payments,
    )..where((t) => t.reversesId.equals(paymentId))).getSingleOrNull();
    if (done != null) throw const BusinessException('هذه الدفعة محذوفة مسبقًا');
    if (p.method == 'cash' && p.direction == 'in') {
      await ensureCashAvailable(db, Money(p.amount));
    }
    await db
        .into(db.payments)
        .insert(
          PaymentsCompanion.insert(
            id: rid,
            createdAt: now,
            createdBy: ctx.userId,
            deviceId: ctx.deviceId,
            direction: p.direction == 'in' ? 'out' : 'in',
            method: p.method,
            amount: p.amount,
            partyType: p.partyType,
            partyId: Value(p.partyId),
            purpose: 'reversal',
            sourceTable: Value(p.sourceTable),
            sourceId: Value(p.sourceId),
            reversesId: Value(p.id),
            confirmedAt: Value(p.method == 'cash' ? null : now),
            note: Value(why),
          ),
        );
    await audit.log(
      ctx,
      action,
      entityTable: 'payments',
      entityId: rid,
      details: {'reverses': paymentId, 'reason': why},
    );
  });
  return rid;
}

/// يعكس كل الدفعات (غير المعكوسة) المرتبطة بمصدر معيّن.
Future<void> reversePaymentsFor(
  SessionContext ctx,
  AppDatabase db,
  String sourceTable,
  String sourceId,
  int now,
) async {
  final pays = await db
      .customSelect(
        'SELECT * FROM payments p WHERE p.source_table = ? AND p.source_id = ? '
        "AND p.purpose <> 'reversal' "
        'AND NOT EXISTS (SELECT 1 FROM payments r WHERE r.reverses_id = p.id)',
        variables: [
          Variable.withString(sourceTable),
          Variable.withString(sourceId),
        ],
        readsFrom: {db.payments},
      )
      .map((r) => db.payments.map(r.data))
      .get();
  for (final p in pays) {
    await db
        .into(db.payments)
        .insert(
          PaymentsCompanion.insert(
            id: newId(),
            createdAt: now,
            createdBy: ctx.userId,
            deviceId: ctx.deviceId,
            direction: p.direction == 'in' ? 'out' : 'in',
            method: p.method,
            amount: p.amount,
            partyType: p.partyType,
            partyId: Value(p.partyId),
            purpose: 'reversal',
            sourceTable: Value(sourceTable),
            sourceId: Value(sourceId),
            reversesId: Value(p.id),
            confirmedAt: Value(p.method == 'cash' ? null : now),
          ),
        );
  }
}
