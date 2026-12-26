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
  });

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

  Future<String> post(SessionContext ctx, PurchaseDraft d) async {
    requirePermission(ctx, Permission.managePurchases);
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
      if (exp.compareTo(today) < 0) {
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

    return db.transaction(() async {
      // منع التكرار: نفس المسودة لا تُرحّل مرتين.
      if (await exists(d.id)) return d.id;
      if (d.paidMethod == 'cash') await ensureCashAvailable(db, d.paidAmount);
      final now = clock.nowMs();
      await db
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
              subtotal: total.agorot,
              total: total.agorot,
              note: Value(clean(d.note)),
            ),
          );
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
        final lineId = newId();
        await db
            .into(db.purchaseInvoiceLines)
            .insert(
              PurchaseInvoiceLinesCompanion.insert(
                id: lineId,
                createdAt: now,
                createdBy: ctx.userId,
                deviceId: ctx.deviceId,
                purchaseInvoiceId: d.id,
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
          sourceId: d.id,
        );
        await medicines.updateLastCost(ctx, l.medicineId, l.unitCost);
      }
      if (d.paidAmount.isPositive) {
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
      await audit.log(
        ctx,
        'purchase_post',
        entityTable: 'purchase_invoices',
        entityId: d.id,
        details: {'total': total.agorot, 'paid': d.paidAmount.agorot},
      );
      return d.id;
    });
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
      EXISTS (SELECT 1 FROM purchase_invoice_voids v WHERE v.purchase_invoice_id = p.id) AS voided
    FROM purchase_invoices p JOIN suppliers s ON s.id = p.supplier_id
  ''';

  PurchaseSummary _mapSummary(QueryRow r) => PurchaseSummary(
    invoice: db.purchaseInvoices.map(r.data),
    supplierName: r.read<String>('supplier_name'),
    createdByName: r.readNullable<String>('created_by_name'),
    voidedByName: r.readNullable<String>('voided_by_name'),
    paid: Money(r.read<int>('paid')),
    voided: r.read<bool>('voided'),
  );

  Stream<List<PurchaseSummary>> watchAll({
    String? supplierId,
    int limit = 300,
  }) {
    return db
        .customSelect(
          '$_summarySql WHERE (?1 IS NULL OR p.supplier_id = ?1) '
          'ORDER BY p.created_at DESC LIMIT ?2',
          variables: [Variable<String>(supplierId), Variable.withInt(limit)],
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
    return rows
        .map(
          (r) => PurchaseLineView(
            db.purchaseInvoiceLines.map(r.data),
            r.read<String>('trade_name'),
            r.read<String>('batch_no'),
            r.read<String>('expiry_date'),
            unit: r.readNullable<String>('unit'),
            packUnits: r.readNullable<String>('pack_units'),
          ),
        )
        .toList();
  }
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
