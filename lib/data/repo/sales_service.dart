import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show mapEquals;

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
import 'cart.dart';
import 'cashbox_service.dart';
import 'customers_repo.dart';
import 'master_support.dart';
import 'medicines_repo.dart';
import 'period_sales.dart';
import 'price_tiers.dart';
import 'purchases_service.dart' show reversePaymentsFor;
import 'record_marks.dart';
import 'search.dart';
import 'stock_service.dart';
import 'user_names.dart';

class SaleLineRequest {
  const SaleLineRequest({
    required this.medicineId,
    required this.qty,
    required this.unitPrice,
    this.saleUnit,
    this.factor = 1,
    this.priceKey,
  });

  /// بداية مفتاح سطر جاء من فاتورة تُعدّل: يبقى على تشغيلاته الأصلية ما أمكن.
  static const keptKey = 'inv#';
  bool get isKept => priceKey?.startsWith(keptKey) ?? false;

  /// الكمية التي يُصرف منها السطر (PriceTier.key)، null = أي كمية.
  final String? priceKey;
  final String medicineId;

  /// العدد بوحدة البيع المختارة، و[unitPrice] سعر الواحدة منها.
  final int qty;
  final Money unitPrice;
  final String? saleUnit;

  /// كم تساوي وحدة البيع من الوحدة الأساسية.
  final int factor;

  int get baseQty => qty * factor;
}

class SaleRequest {
  const SaleRequest({
    required this.id,
    required this.lines,
    required this.method,
    this.discount = const Money.zero(),
    this.extra = const Money.zero(),
    this.customerId,
    this.electronicConfirmed = false,
    this.note,
    this.soldAt,
  });

  /// وقت البيع لفاتورة قديمة (ملّي ثانية)، null = الآن، أو وقت الفاتورة
  /// الأصلي عند التعديل.
  final int? soldAt;

  /// معرّف الفاتورة المحجوز من السلة.
  final String id;
  final List<SaleLineRequest> lines;
  final String method;
  final Money discount;

  /// زيادة لتدوير الإجمالي. تدخل في سعر أكبر سطر، فيبقى مجموع الأسطر
  /// والأرباح والتقارير مطابقة لما دفعه الزبون.
  final Money extra;
  final String? customerId;

  /// true فقط بعد ضغط "وصلني الإشعار – إتمام الدفع".
  final bool electronicConfirmed;
  final String? note;
}

class SaleResult {
  const SaleResult(
    this.invoiceId,
    this.invoiceNo, {
    this.alreadyPosted = false,
    this.priceNotices = const [],
  });

  /// أدوية خلصت كميتها بسعر وانتقل بيعها لسعر آخر، جاهزة للعرض.
  final List<String> priceNotices;
  final String invoiceId;
  final String invoiceNo;
  final bool alreadyPosted;
}

/// تخصيص كمية من تشغيلة.
class Allocation {
  const Allocation(this.batch, this.qty);
  final BatchStock batch;
  final int qty;
}

/// FEFO: الأقرب انتهاءً أولًا، مع تجاهل المنتهي. دالة نقية قابلة للاختبار.
List<Allocation> allocateFefo(List<BatchStock> batches, int qty, String today) {
  final usable =
      batches
          .where((b) => b.qty > 0 && b.expiryDate.compareTo(today) >= 0)
          .toList()
        ..sort((a, b) {
          final c = a.expiryDate.compareTo(b.expiryDate);
          return c != 0 ? c : a.createdAt.compareTo(b.createdAt);
        });
  final out = <Allocation>[];
  var remaining = qty;
  for (final b in usable) {
    if (remaining == 0) break;
    final take = remaining < b.qty ? remaining : b.qty;
    out.add(Allocation(b, take));
    remaining -= take;
  }
  if (remaining > 0) {
    throw StateError('insufficient');
  }
  return out;
}

class InvoiceSummary {
  const InvoiceSummary({
    required this.invoice,
    required this.customerName,
    required this.paid,
    required this.voided,
    required this.cost,
    this.sellerName,
    this.voidedByName,
    this.voidedAt,
    this.edited = false,
    this.deleted = false,
    this.items = '',
  });
  final SalesInvoice invoice;

  /// أسماء الأدوية المباعة، بترتيب الفاتورة.
  final String items;

  /// حُذفت: لا تظهر في القوائم ولا التقارير.
  final bool deleted;

  /// نسخة قديمة حلّت محلها نسخة معدّلة (voided أيضًا).
  final bool edited;

  /// الموظف الذي سجّل البيع، والذي ألغى الفاتورة إن أُلغيت.
  final String? sellerName;
  final String? voidedByName;
  final String? customerName;

  /// صافي المحصّل المرتبط بالفاتورة (بعد أي عكس).
  final Money paid;
  final bool voided;

  /// وقت الإلغاء، أو null.
  final int? voidedAt;

  /// تكلفة البضاعة المباعة لهذه الفاتورة.
  final Money cost;
  Money get total => Money(invoice.total);
  Money get profit => voided ? const Money.zero() : total - cost;

  /// ما تضيفه الفاتورة لمبيعات الفترة: قيمتها إن سُجلت فيها، وتُطرح إن
  /// أُلغيت فيها ([periodSalesSql]). مجموع القائمة = إجمالي الفترة.
  Money countedIn(int fromMs, int toMs) {
    bool inside(int? at) => at != null && at >= fromMs && at < toMs;
    return Money(
      (inside(invoice.createdAt) ? invoice.total : 0) -
          (inside(voidedAt) ? invoice.total : 0),
    );
  }
}

class InvoiceLineView {
  const InvoiceLineView(
    this.line,
    this.medicineName,
    this.batchNo,
    this.expiry,
  );
  final SalesInvoiceLine line;
  final String medicineName;
  final String batchNo;
  final String expiry;

  /// "2 علبة × 50.00 ₪". إن صُرفت العلبة من تشغيلتين يظهر عدد الحبات.
  String get qtyAndPrice {
    final f = line.saleUnitQty ?? 1;
    if (line.qty % f != 0) return '${line.qty} (من ${line.saleUnit ?? ''})';
    final n = line.qty ~/ f;
    final unit = line.saleUnit == null ? '' : ' ${line.saleUnit}';
    return '$n$unit × ${Money((line.lineTotal / n).round()).format()}';
  }
}

/// من عدّل الفاتورة ومتى، ومعرّف النسخة التي قبلها.
class InvoiceEdit {
  const InvoiceEdit(this.fromId, this.byName, this.at);
  final String fromId;
  final String? byName;
  final int at;
}

/// الفاتورة التي تحل محلها نسخة جديدة، وما صُرف لها من كل تشغيلة.
class _Replaced {
  _Replaced(this.invoice, this.kept, this.same);
  final SalesInvoice invoice;
  final Map<String, Map<String, int>> kept;

  /// أصناف لم تتغير كميتها ولا وحدتها: تبقى على تشغيلاتها كما هي.
  final Set<String> same;
}

/// المبيعات: ترحيل الفاتورة (FEFO + حركات + دفعة) في معاملة واحدة،
/// والإلغاء بقيود عكسية موثقة.
class SalesService {
  SalesService(this.db, {this.clock = const Clock()})
    : audit = AuditLogger(db, clock: clock),
      stock = StockService(db, clock: clock),
      medicines = MedicinesRepo(db, clock: clock),
      customers = CustomersRepo(db, clock: clock);

  final AppDatabase db;
  final Clock clock;
  final AuditLogger audit;
  final StockService stock;
  final MedicinesRepo medicines;
  final CustomersRepo customers;

  Future<String> _nextInvoiceNo() async {
    final seq = int.parse(await db.getSetting('invoice_seq') ?? '0') + 1;
    await db.setSetting('invoice_seq', '$seq');
    final dev = await db.deviceId();
    final prefix = dev.substring(dev.length - 4).toUpperCase();
    return '$prefix-${seq.toString().padLeft(6, '0')}';
  }

  Future<SaleResult> post(SessionContext ctx, SaleRequest r) => _post(ctx, r);

  Future<SaleResult> _post(
    SessionContext ctx,
    SaleRequest r, [
    _Replaced? old,
  ]) async {
    requirePermission(ctx, Permission.sell);
    final soldAt = r.soldAt ?? old?.invoice.createdAt;
    if (soldAt != null) {
      final day = formatDate(DateTime.fromMillisecondsSinceEpoch(soldAt));
      final today = todayLocal();
      if (day.compareTo(today) > 0) {
        throw const BusinessException(
          'تاريخ البيع لا يمكن أن يكون في المستقبل',
        );
      }
      if (day != today) requirePermission(ctx, Permission.voidInvoices);
    }
    if (r.lines.isEmpty) throw const BusinessException('السلة فارغة');
    if (!saleMethods.contains(r.method)) {
      throw const BusinessException('اختر طريقة الدفع');
    }
    if (r.method == 'credit' && r.customerId == null) {
      throw const BusinessException('البيع الآجل يتطلب اختيار الزبون');
    }
    if (electronicMethods.contains(r.method) && !r.electronicConfirmed) {
      throw const BusinessException(
        'لم يتم تأكيد وصول الدفعة. اضغط "وصلني الإشعار – إتمام الدفع" بعد التأكد',
      );
    }
    if (r.discount.isNegative) throw const BusinessException('الخصم غير صحيح');
    if (r.extra.isNegative) throw const BusinessException('الزيادة غير صحيحة');
    // خصم موجود في الفاتورة قبل تعديلها، وكسور تقسيم السعر، ليست خصمًا جديدًا.
    if (r.discount > Money(old?.invoice.discount ?? 0) ||
        r.extra >
            Money(old == null ? 0 : r.lines.fold(0, (s, l) => s + l.qty))) {
      requirePermission(ctx, Permission.giveDiscount);
    }

    // دمج الأسطر المكررة لنفس الصنف ونفس الوحدة.
    final merged = <(String, String?, int, String?), SaleLineRequest>{};
    for (final l in r.lines) {
      if (l.qty <= 0) {
        throw const BusinessException('الكمية يجب أن تكون أكبر من صفر');
      }
      if (l.unitPrice.isNegative) {
        throw const BusinessException('السعر غير صحيح');
      }
      if (l.factor <= 0) throw const BusinessException('وحدة البيع غير صحيحة');
      final key = (l.medicineId, l.saleUnit, l.factor, l.priceKey);
      final prev = merged[key];
      if (prev != null && prev.unitPrice != l.unitPrice) {
        throw const BusinessException('نفس الصنف مكرر بسعرين مختلفين');
      }
      merged[key] = SaleLineRequest(
        medicineId: l.medicineId,
        qty: (prev?.qty ?? 0) + l.qty,
        unitPrice: l.unitPrice,
        saleUnit: l.saleUnit,
        factor: l.factor,
        priceKey: l.priceKey,
      );
    }

    return db.transaction(() async {
      final existing = await (db.select(
        db.salesInvoices,
      )..where((t) => t.id.equals(r.id))).getSingleOrNull();
      if (existing != null) {
        return SaleResult(existing.id, existing.invoiceNo, alreadyPosted: true);
      }

      final today = todayLocal();
      var subtotal = const Money.zero();
      var discountable = const Money.zero();
      final plan = <(Medicine, SaleLineRequest, List<Allocation>)>[];
      // ما حجزته أسطر سابقة لنفس الصنف بوحدة أخرى (علبة ثم حبة مثلًا).
      final taken = <String, int>{};
      final policy = await PricePolicy.load(db);
      final stockBefore = <String, (Medicine, List<BatchStock>)>{};
      // سطر من كمية محددة أولًا، ثم ما يُصرف من أي كمية.
      final ordered = [
        ...merged.values.where((l) => l.priceKey != null),
        ...merged.values.where((l) => l.priceKey == null),
      ];
      for (final l in ordered) {
        final med = await medicines.get(l.medicineId);
        // قُسمت العلبة بعد وضع الصنف في السلة: معنى الوحدة تغيّر.
        final same = old != null && old.same.contains(med.id);
        if (!same &&
            l.saleUnit != null &&
            med.unit != null &&
            !med.saleUnits.any(
              (u) => u.name == l.saleUnit && u.factor == l.factor,
            )) {
          throw BusinessException(
            'تغيّرت وحدات "${med.tradeName}". احذفه من السلة وأضفه من جديد',
          );
        }
        final batches = await medicines.batches(
          l.medicineId,
          onlyAvailable: true,
        );
        final usable = [
          for (final b in batches)
            if (b.expiryDate.compareTo(today) >= 0) b,
        ];
        stockBefore[med.id] ??= (med, usable);
        final tiers = priceTiers(med, usable, policy);
        final from = l.priceKey == null || l.isKept || tiers.length == 1
            ? tiers
            : tiers.where((t) => t.key == l.priceKey).toList();
        if (from.isEmpty && tiers.isNotEmpty) {
          throw BusinessException(
            'تغيّر سعر "${med.tradeName}". احذفه من السلة وأضفه من جديد',
          );
        }
        final alloc = <Allocation>[];
        try {
          var left = l.baseQty;
          // تعديل: من نفس تشغيلات الفاتورة أولًا، ولو انتهت صلاحيتها بعد البيع.
          final mine = <String, int>{};
          final kept = l.isKept ? old?.kept[med.id] : null;
          for (final b in batches) {
            final can = [
              left,
              kept?[b.batchId] ?? 0,
              b.qty - (taken[b.batchId] ?? 0),
            ].reduce((a, b) => a < b ? a : b);
            if (can <= 0) continue;
            alloc.add(Allocation(b, can));
            mine[b.batchId] = can;
            kept![b.batchId] = kept[b.batchId]! - can;
            left -= can;
          }
          for (final t in same ? const <PriceTier>[] : from) {
            final free = [
              for (final b in t.batches)
                b.withQty(
                  b.qty - (taken[b.batchId] ?? 0) - (mine[b.batchId] ?? 0),
                ),
            ];
            final has = free.fold(0, (s, b) => s + (b.qty > 0 ? b.qty : 0));
            final n = left < has ? left : has;
            if (n > 0) alloc.addAll(allocateFefo(free, n, today));
            left -= n;
          }
          if (left > 0) throw StateError('insufficient');
        } on StateError {
          final sellable = from.fold(0, (s, t) => s + t.qty);
          throw BusinessException(
            'الكمية الصالحة للبيع من "${med.tradeName}" هي '
            '${describeQty(sellable, med.saleUnits)} فقط',
          );
        }
        for (final a in alloc) {
          taken.update(
            a.batch.batchId,
            (v) => v + a.qty,
            ifAbsent: () => a.qty,
          );
        }
        final lineTotal = l.unitPrice.times(l.qty);
        subtotal += lineTotal;
        if (med.allowDiscount) discountable += lineTotal;
        plan.add((med, l, alloc));
      }
      if (r.discount > discountable) {
        throw BusinessException(
          'الخصم أكبر من المسموح (${discountable.format()})',
        );
      }
      subtotal += r.extra;
      final total = subtotal - r.discount;
      var biggest = 0;
      for (var i = 1; i < plan.length; i++) {
        final (_, a, _) = plan[i];
        final (_, b, _) = plan[biggest];
        if (a.unitPrice.times(a.qty) > b.unitPrice.times(b.qty)) biggest = i;
      }

      if (r.method == 'credit') {
        final c = await customers.get(r.customerId!);
        if (c.creditLimit != null) {
          final bal = await customers.balance(c.id);
          // تعديل لا يزيد دين الفاتورة نفسها لا يوقفه السقف.
          final was = old?.invoice;
          final more =
              was == null ||
              was.paymentMethod != 'credit' ||
              was.customerId != c.id ||
              total > Money(was.total);
          if (more && bal + total > Money(c.creditLimit!)) {
            throw BusinessException(
              'تجاوز سقف الدين للزبون ${c.name}: الرصيد ${bal.format()} '
              'والسقف ${Money(c.creditLimit!).format()}',
            );
          }
        }
      }

      final now = soldAt ?? clock.nowMs();
      final invoiceNo = old == null
          ? await _nextInvoiceNo()
          : await _editedNo(old.invoice.invoiceNo);
      // البيع يبقى محسوبًا للموظف الذي باع، والتعديل مسجل باسم من عدّل.
      final seller = old?.invoice.createdBy ?? ctx.userId;
      await db
          .into(db.salesInvoices)
          .insert(
            SalesInvoicesCompanion.insert(
              id: r.id,
              createdAt: now,
              createdBy: seller,
              deviceId: ctx.deviceId,
              invoiceNo: invoiceNo,
              customerId: Value(r.customerId),
              subtotal: subtotal.agorot,
              discount: Value(r.discount.agorot),
              total: total.agorot,
              paymentMethod: r.method,
              note: Value(clean(r.note)),
            ),
          );
      var lineNo = 0;
      for (final (i, (med, l, alloc)) in plan.indexed) {
        // سعر العلبة قد لا ينقسم على حباتها: يُحفظ سعر الحبة مقرّبًا لأعلى
        // والفرق في خصم السطر، فيبقى مجموع الأسطر مساويًا للسعر بالضبط.
        final lineTotal =
            l.unitPrice.times(l.qty).agorot +
            (i == biggest ? r.extra.agorot : 0);
        final basePrice = (lineTotal + l.baseQty - 1) ~/ l.baseQty;
        var doneQty = 0;
        var doneTotal = 0;
        for (final a in alloc) {
          lineNo++;
          doneQty += a.qty;
          final upTo = lineTotal * doneQty ~/ l.baseQty;
          final share = upTo - doneTotal;
          doneTotal = upTo;
          await db
              .into(db.salesInvoiceLines)
              .insert(
                SalesInvoiceLinesCompanion.insert(
                  id: newId(),
                  createdAt: now,
                  createdBy: seller,
                  deviceId: ctx.deviceId,
                  invoiceId: r.id,
                  lineNo: lineNo,
                  medicineId: med.id,
                  batchId: a.batch.batchId,
                  qty: a.qty,
                  unitPrice: basePrice,
                  unitCost: a.batch.unitCost.agorot,
                  discount: Value(basePrice * a.qty - share),
                  lineTotal: share,
                  saleUnit: Value(clean(l.saleUnit ?? med.unit)),
                  saleUnitQty: Value(l.factor),
                ),
              );
          await stock.insertMovement(
            ctx,
            medicineId: med.id,
            batchId: a.batch.batchId,
            // بيع تشغيلة منتهية ممنوع؛ وهذه بيعت قبل انتهائها.
            type: a.batch.expiryDate.compareTo(today) < 0
                ? 'adjustment'
                : 'sale',
            qtyDelta: -a.qty,
            unitCost: a.batch.unitCost,
            sourceTable: 'sales_invoices',
            sourceId: r.id,
          );
        }
      }
      if (r.method != 'credit' && total.isPositive) {
        await db
            .into(db.payments)
            .insert(
              PaymentsCompanion.insert(
                id: newId(),
                createdAt: now,
                createdBy: ctx.userId,
                deviceId: ctx.deviceId,
                direction: 'in',
                method: r.method,
                amount: total.agorot,
                partyType: r.customerId == null ? 'none' : 'customer',
                partyId: Value(r.customerId),
                purpose: 'sale',
                sourceTable: const Value('sales_invoices'),
                sourceId: Value(r.id),
                confirmedAt: Value(r.method == 'cash' ? null : now),
              ),
            );
      }
      await audit.log(
        ctx,
        old == null ? 'sale_post' : 'sale_edit',
        entityTable: 'sales_invoices',
        entityId: r.id,
        details: {
          'no': invoiceNo,
          if (old != null) 'from': old.invoice.id,
          if (r.soldAt != null) 'sold_at': r.soldAt,
          'total': total.agorot,
          'method': r.method,
          if (r.discount.isPositive) 'discount': r.discount.agorot,
          if (r.extra.isPositive) 'extra': r.extra.agorot,
        },
      );
      final notices = [
        for (final (med, before) in stockBefore.values)
          ?await _afterStockChange(ctx, med, before, taken, policy),
      ];
      return SaleResult(
        r.id,
        invoiceNo,
        priceNotices: old == null ? notices : const [],
      );
    });
  }

  /// سبب إلغاء النسخة القديمة عند التعديل، وبه تُخفى من القوائم.
  static const editReason = saleEditReason;

  /// A1B2-000012 تصير A1B2-000012-2 ثم 3. جهاز آخر يضيف رمزه كي لا يتكرر
  /// الرقم إن عدّلها جهازان.
  Future<String> _editedNo(String no) async {
    final base = RegExp(r'^[^-]*-\d+').stringMatch(no) ?? no;
    final dev = await db.deviceId();
    final me = dev.substring(dev.length - 4).toUpperCase();
    final prefix = base.startsWith('$me-') ? '$base-' : '$base-$me';
    for (var n = 2; ; n++) {
      final next = '$prefix$n';
      final used = await (db.select(
        db.salesInvoices,
      )..where((t) => t.invoiceNo.equals(next))).getSingleOrNull();
      if (used == null) return next;
    }
  }

  Future<SalesInvoice> _active(String invoiceId) async {
    final inv = await (db.select(
      db.salesInvoices,
    )..where((t) => t.id.equals(invoiceId))).getSingleOrNull();
    if (inv == null) throw const BusinessException('الفاتورة غير موجودة');
    if (await voidOf(invoiceId) != null) {
      throw const BusinessException(
        'هذه الفاتورة أُلغيت أو عُدّلت من قبل. افتحها من جديد',
      );
    }
    return inv;
  }

  Future<List<SalesInvoiceLine>> _linesOf(String invoiceId) =>
      (db.select(db.salesInvoiceLines)
            ..where((t) => t.invoiceId.equals(invoiceId))
            ..orderBy([(t) => OrderingTerm.asc(t.lineNo)]))
          .get();

  /// ما خرج من المخزون لهذه الفاتورة.
  Future<List<StockMovement>> _saleMoves(String invoiceId) =>
      (db.select(db.stockMovements)..where(
            (t) =>
                t.sourceTable.equals('sales_invoices') &
                t.sourceId.equals(invoiceId) &
                t.reversesId.isNull(),
          ))
          .get();

  /// تعديل فاتورة بيع: تُسجل نسخة جديدة وتُلغى القديمة في معاملة واحدة.
  /// الإلغاء وعكس الدفعة بتاريخ الفاتورة نفسها، فتتصحح أرقام يومها فقط.
  Future<SaleResult> edit(
    SessionContext ctx,
    String invoiceId,
    SaleRequest r,
  ) async {
    requirePermission(ctx, Permission.sell);
    requirePermission(ctx, Permission.voidInvoices);
    return db.transaction(() async {
      final done = await (db.select(
        db.salesInvoices,
      )..where((t) => t.id.equals(r.id))).getSingleOrNull();
      if (done != null) {
        return SaleResult(done.id, done.invoiceNo, alreadyPosted: true);
      }
      final inv = await _active(invoiceId);
      final debtor = inv.paymentMethod == 'credit' ? inv.customerId : null;
      final cashBefore = await cashBalance(db);
      final debtBefore = debtor == null
          ? const Money.zero()
          : await customers.balance(debtor);

      Map<String, Map<(String?, int), int>> shape(
        Iterable<(String, String?, int, int)> lines,
      ) {
        final out = <String, Map<(String?, int), int>>{};
        for (final (med, unit, factor, qty) in lines) {
          (out[med] ??= {}).update(
            (unit, factor),
            (v) => v + qty,
            ifAbsent: () => qty,
          );
        }
        return out;
      }

      final was = shape([
        for (final l in await lines(invoiceId))
          (
            l.line.medicineId,
            l.line.saleUnit,
            l.line.saleUnitQty ?? 1,
            l.line.qty,
          ),
      ]);
      final now = shape([
        for (final l in r.lines)
          (l.medicineId, clean(l.saleUnit), l.factor, l.baseQty),
      ]);
      final same = {
        for (final e in was.entries)
          if (mapEquals(e.value, now[e.key]) &&
              r.lines.every((l) => l.medicineId != e.key || l.isKept))
            e.key,
      };

      await db
          .into(db.salesInvoiceVoids)
          .insert(
            SalesInvoiceVoidsCompanion.insert(
              id: newId(),
              createdAt: inv.createdAt,
              createdBy: ctx.userId,
              deviceId: ctx.deviceId,
              invoiceId: invoiceId,
              reason: editReason,
            ),
          );
      for (final s in await stock.soldNow(await _linesOf(invoiceId))) {
        if (s.path.split) same.remove(s.line.medicineId);
      }
      final kept = await stock.returnSale(
        ctx,
        await _saleMoves(invoiceId),
        await _linesOf(invoiceId),
        editReason,
      );
      await reversePaymentsFor(
        ctx,
        db,
        'sales_invoices',
        invoiceId,
        inv.createdAt,
      );
      final result = await _post(ctx, r, _Replaced(inv, kept, same));

      final cash = await cashBalance(db);
      if (cash.isNegative && cash < cashBefore) {
        throw BusinessException(
          'رصيد الصندوق النقدي لا يكفي لإرجاع ${(cashBefore - cash).format()} '
          '(المتوفر ${cashBefore.format()})',
        );
      }
      if (debtor != null) {
        final debt = await customers.balance(debtor);
        if (debt.isNegative && debt < debtBefore) {
          throw BusinessException(
            'الزبون دفع من دينه أكثر مما سيبقى عليه بعد التعديل '
            '(المتبقي الآن ${debtBefore.format()}). اعكس دفعة التحصيل أولًا '
            'من كشف حساب الزبون ثم عدّل الفاتورة',
          );
        }
      }
      return result;
    });
  }

  /// سلة فيها أصناف الفاتورة بأسعارها، جاهزة للتعديل في شاشة البيع.
  Future<Cart> editCart(String invoiceId) async {
    final inv = await _active(invoiceId);
    final sold = await stock.soldNow(await _linesOf(invoiceId));
    final freed = <String, Map<String, int>>{};
    final split = <String>{};
    for (final s in sold) {
      if (s.path.split) split.add(s.line.medicineId);
      (freed[s.line.medicineId] ??= {}).update(
        s.path.batchId ?? s.line.batchId,
        (v) => v + s.qty,
        ifAbsent: () => s.qty,
      );
    }
    // السطر الواحد قد يكون صُرف من أكثر من تشغيلة.
    final groups = <(String, String?, int, int), (int, int)>{};
    for (final s in sold) {
      final l = s.line;
      final key = (l.medicineId, l.saleUnit, l.saleUnitQty ?? 1, l.unitPrice);
      final (q, t) = groups[key] ?? (0, 0);
      groups[key] = (q + s.qty, t + l.lineTotal);
    }
    var rest = 0;
    final out = <CartLine>[];
    for (final (i, MapEntry(:key, :value)) in groups.entries.indexed) {
      final (med, unit, was, _) = key;
      final st = await medicines.stockOf(med);
      final name = st.medicine.tradeName;
      final total = value.$2;
      // قُسم الصنف بعد البيع: السطر يصير بوحداته الحالية.
      final changed = split.contains(med);
      final qty = changed && value.$1 == 0 ? 1 : value.$1;
      final factor = !changed
          ? was
          : st.medicine.saleUnits
                    .where((u) => u.name == unit)
                    .firstOrNull
                    ?.factor ??
                qty + 1;
      final whole = qty % factor == 0;
      final n = whole ? qty ~/ factor : qty;
      rest += total % n;
      final own = freed[med]!.values.fold(0, (s, q) => s + q);
      out.add(
        CartLine(
          medicineId: med,
          name: name,
          unit: whole ? unit : st.medicine.unit,
          factor: whole ? factor : 1,
          unitPrice: Money(total ~/ n),
          qty: n,
          allowDiscount: st.medicine.allowDiscount,
          available: st.sellableQty + own,
          priceKey: '${SaleLineRequest.keptKey}$i',
        ),
      );
    }
    final customer = inv.customerId == null
        ? null
        : await customers.get(inv.customerId!);
    return Cart.ofInvoice(
      out,
      discount: Money(inv.discount),
      extra: Money(rest),
      customerId: customer?.id,
      customerName: customer?.name,
      freed: freed,
    );
  }

  /// آخر نسخة من فاتورة عُدّلت، أو هي نفسها.
  Future<String> latestVersion(String invoiceId) async {
    var id = invoiceId;
    final seen = {id};
    while (true) {
      final rows = await db
          .customSelect(
            'SELECT a.entity_id AS id, EXISTS (SELECT 1 FROM '
            'sales_invoice_voids v WHERE v.invoice_id = a.entity_id) AS gone '
            "FROM audit_log a WHERE a.action = 'sale_edit' "
            r"AND json_extract(a.details, '$.from') = ? "
            'ORDER BY gone, a.created_at DESC LIMIT 1',
            variables: [Variable.withString(id)],
          )
          .get();
      if (rows.isEmpty) return id;
      final next = rows.single.read<String>('id');
      if (!seen.add(next)) return id;
      id = next;
    }
  }

  /// بيانات آخر تعديل إن كانت هذه الفاتورة نسخة معدّلة.
  Future<InvoiceEdit?> editOf(String invoiceId) async {
    final r = await db
        .customSelect(
          'SELECT a.created_at, a.details, ${userNameSql('a.created_by')} AS n '
          "FROM audit_log a WHERE a.action = 'sale_edit' AND a.entity_id = ?",
          variables: [Variable.withString(invoiceId)],
        )
        .getSingleOrNull();
    if (r == null) return null;
    final d = jsonDecode(r.read<String>('details')) as Map;
    return InvoiceEdit(
      d['from'] as String,
      r.readNullable<String>('n'),
      r.read<int>('created_at'),
    );
  }

  /// بعد البيع: إن خلصت الكمية على السعر الحالي يعيد تنبيهًا بالسعر التالي،
  /// وإن لم تبقَ كمية بسعر البطاقة يصبح السعر التالي هو سعر البطاقة.
  Future<String?> _afterStockChange(
    SessionContext ctx,
    Medicine med,
    List<BatchStock> before,
    Map<String, int> taken,
    PricePolicy policy,
  ) async {
    if (priceGroups(med, before).length < 2) return null;
    final after = [
      for (final b in before) b.withQty(b.qty - (taken[b.batchId] ?? 0)),
    ];
    final left = priceGroups(med, after);
    if (left.isEmpty) return null;
    final was = priceTiers(med, before, policy).first;
    final now = priceTiers(med, after, policy).first;
    final card = encodePackUnits(med.saleUnits);
    if (left.every((g) => g.key != card)) {
      await medicines.writePrices(
        ctx,
        await medicines.get(med.id),
        policy == PricePolicy.newFirst ? left.last.units : left.first.units,
      );
    }
    if (encodePackUnits(was.units) == encodePackUnits(now.units)) return null;
    return '«${med.tradeName}»: خلصت الكمية على سعر ${was.label}. '
        'من الآن تبيع بسعر ${now.label}.';
  }

  /// حذف فاتورة بيع: ترجع بضاعتها ودفعتها بتاريخها هي، ولا تظهر بعدها في
  /// القوائم ولا التقارير. تعمل أيضًا على فاتورة ملغاة.
  Future<void> deleteInvoice(SessionContext ctx, String invoiceId) =>
      db.transaction(() async {
        requirePermission(ctx, Permission.voidInvoices);
        if (await voidOf(invoiceId) == null) {
          await _void(ctx, invoiceId, saleDeleteReason, delete: true);
        }
        await audit.log(
          ctx,
          saleDelete,
          entityTable: 'sales_invoices',
          entityId: invoiceId,
        );
      });

  /// إلغاء فاتورة بيع: الفاتورة تبقى، ويُضاف سجل إلغاء وعكس للحركات والدفعات.
  Future<void> voidInvoice(
    SessionContext ctx,
    String invoiceId,
    String reason,
  ) => _void(ctx, invoiceId, reason);

  Future<void> _void(
    SessionContext ctx,
    String invoiceId,
    String reason, {
    bool delete = false,
  }) async {
    requirePermission(ctx, Permission.voidInvoices);
    final why = requireText(reason, 'سبب الإلغاء');
    await db.transaction(() async {
      final already = await (db.select(
        db.salesInvoiceVoids,
      )..where((t) => t.invoiceId.equals(invoiceId))).getSingleOrNull();
      if (already != null) {
        throw const BusinessException('هذه الفاتورة ملغاة مسبقًا');
      }
      final inv = await (db.select(
        db.salesInvoices,
      )..where((t) => t.id.equals(invoiceId))).getSingleOrNull();
      if (inv == null) throw const BusinessException('الفاتورة غير موجودة');
      if (inv.paymentMethod == 'credit') {
        // الإلغاء يشطب الدين؛ إذا كان الزبون دفع منه أكثر مما سيبقى عليه
        // يصبح له رصيد دائن، فنطلب عكس التحصيل أولًا (وإرجاع المبلغ له).
        final bal = await customers.balance(inv.customerId!);
        if (bal < Money(inv.total)) {
          throw BusinessException(
            'الزبون دفع من دينه، والمتبقي عليه ${bal.format()} أقل من قيمة '
            'الفاتورة ${Money(inv.total).format()}. اعكس دفعة التحصيل أولًا '
            'من كشف حساب الزبون ثم ألغِ الفاتورة',
          );
        }
      }
      final cashRefund = await db
          .customSelect(
            "SELECT COALESCE(SUM(amount), 0) AS t FROM payments p WHERE p.method = 'cash' "
            "AND p.direction = 'in' AND p.source_table = 'sales_invoices' AND p.source_id = ? "
            'AND NOT EXISTS (SELECT 1 FROM payments r WHERE r.reverses_id = p.id)',
            variables: [Variable.withString(invoiceId)],
          )
          .getSingle();
      await ensureCashAvailable(db, Money(cashRefund.read<int>('t')));
      final now = delete ? inv.createdAt : clock.nowMs();
      await db
          .into(db.salesInvoiceVoids)
          .insert(
            SalesInvoiceVoidsCompanion.insert(
              id: newId(),
              createdAt: now,
              createdBy: ctx.userId,
              deviceId: ctx.deviceId,
              invoiceId: invoiceId,
              reason: why,
            ),
          );
      await stock.returnSale(
        ctx,
        await _saleMoves(invoiceId),
        await _linesOf(invoiceId),
        delete ? why : 'إلغاء فاتورة بيع: $why',
      );
      await reversePaymentsFor(ctx, db, 'sales_invoices', invoiceId, now);
      await audit.log(
        ctx,
        'sale_void',
        entityTable: 'sales_invoices',
        entityId: invoiceId,
        details: {'reason': why},
      );
    });
  }

  static final _seller = userNameSql('i.created_by');
  static final _summarySql =
      '''
    SELECT i.*, c.name AS customer_name, $_seller AS seller_name,
      (SELECT ${userNameSql('v.created_by')} FROM sales_invoice_voids v
        WHERE v.invoice_id = i.id) AS voided_by_name,
      COALESCE((SELECT SUM(CASE WHEN direction = 'in' THEN amount ELSE -amount END)
                FROM payments WHERE source_table = 'sales_invoices' AND source_id = i.id), 0) AS paid,
      (SELECT v.created_at FROM sales_invoice_voids v WHERE v.invoice_id = i.id) AS voided_at,
      EXISTS (SELECT 1 FROM sales_invoice_voids v WHERE v.invoice_id = i.id
              AND v.reason = '$editReason') AS edited,
      ${saleHiddenSql('i.id')} AS hidden,
      (SELECT group_concat(n, ' + ') FROM (SELECT m.trade_name AS n
         FROM sales_invoice_lines l JOIN medicines m ON m.id = l.medicine_id
         WHERE l.invoice_id = i.id GROUP BY l.medicine_id
         ORDER BY MIN(l.line_no))) AS items,
      COALESCE((SELECT SUM(${lineCostSql('l')}) FROM sales_invoice_lines l
                WHERE l.invoice_id = i.id), 0) AS cost
    FROM sales_invoices i LEFT JOIN customers c ON c.id = i.customer_id
  ''';

  InvoiceSummary _map(QueryRow r) => InvoiceSummary(
    invoice: db.salesInvoices.map(r.data),
    customerName: r.readNullable<String>('customer_name'),
    sellerName: r.readNullable<String>('seller_name'),
    voidedByName: r.readNullable<String>('voided_by_name'),
    paid: Money(r.read<int>('paid')),
    voided: r.readNullable<int>('voided_at') != null,
    voidedAt: r.readNullable<int>('voided_at'),
    edited: r.read<bool>('edited'),
    deleted: r.read<bool>('hidden') && !r.read<bool>('edited'),
    items: r.readNullable<String>('items') ?? '',
    cost: Money(r.read<int>('cost')),
  );

  Set<ResultSetImplementation> get _reads => {
    db.salesInvoices,
    db.customers,
    db.payments,
    db.salesInvoiceVoids,
    db.salesInvoiceLines,
    db.appUsers,
    db.medicines,
    db.auditLog,
  };

  /// الفواتير بين وقتين (ملّي ثانية). البحث يشمل كل الأيام، ويجد الفاتورة
  /// برقمها أو باسم دواء فيها (أو باركوده) أو الزبون أو البائع أو الملاحظة.
  /// [withVoids] يضيف فواتير سُجلت قبل الفترة وأُلغيت فيها، فيساوي مجموع
  /// [InvoiceSummary.countedIn] إجمالي الفترة.
  Stream<List<InvoiceSummary>> watchBetween(
    int fromMs,
    int toMs, {
    String query = '',
    bool withVoids = false,
  }) {
    final words = SearchWords(query, first: 4);
    final head = searchSql(['i.invoice_no', 'c.name', 'i.note', _seller]);
    final name = searchSql(['m.trade_name', 'm.scientific_name']);
    String sold(String where) =>
        'i.id IN (SELECT l.invoice_id FROM sales_invoice_lines l '
        'WHERE l.medicine_id IN (SELECT m.id FROM medicines m WHERE $where))';
    const day =
        'SELECT id FROM sales_invoices '
        'WHERE created_at >= ?1 AND created_at < ?2';
    const voidedIn =
        ' UNION SELECT invoice_id FROM sales_invoice_voids '
        'WHERE created_at >= ?1 AND created_at < ?2';
    // إلغاء فاتورة سابقة يقع في القائمة عند وقت الإلغاء.
    final order = withVoids && words.words.isEmpty
        ? 'CASE WHEN i.created_at >= ?1 AND i.created_at < ?2 '
              'THEN i.created_at ELSE voided_at END'
        : 'i.created_at';
    return db
        .customSelect(
          "$_summarySql WHERE (?3 <> '' OR i.id IN "
          "($day${withVoids ? voidedIn : ''})) "
          "AND NOT hidden AND (?3 = '' OR ${sold('m.barcode = ?3')} "
          'OR (${words.where((like) => '$head $like OR ${sold('$name $like')}')})) '
          'ORDER BY $order DESC '
          "LIMIT CASE WHEN ?3 = '' THEN -1 ELSE 200 END",
          variables: [
            Variable.withInt(fromMs),
            Variable.withInt(toMs),
            Variable.withString(query.trim()),
            ...words.variables,
          ],
          readsFrom: _reads,
        )
        .watch()
        .map((rows) => rows.map(_map).toList());
  }

  Stream<InvoiceSummary> watchOne(String id) => db
      .customSelect(
        '$_summarySql WHERE i.id = ?',
        variables: [Variable.withString(id)],
        readsFrom: _reads,
      )
      .watchSingle()
      .map(_map);

  Future<List<InvoiceLineView>> lines(String invoiceId) async {
    final rows = await db
        .customSelect(
          'SELECT l.*, m.trade_name, b.batch_no, b.expiry_date FROM sales_invoice_lines l '
          'JOIN medicines m ON m.id = l.medicine_id JOIN batches b ON b.id = l.batch_id '
          'WHERE l.invoice_id = ? ORDER BY l.line_no',
          variables: [Variable.withString(invoiceId)],
        )
        .get();
    return rows
        .map(
          (r) => InvoiceLineView(
            db.salesInvoiceLines.map(r.data),
            r.read<String>('trade_name'),
            r.read<String>('batch_no'),
            r.read<String>('expiry_date'),
          ),
        )
        .toList();
  }

  Future<SalesInvoiceVoid?> voidOf(String invoiceId) => (db.select(
    db.salesInvoiceVoids,
  )..where((t) => t.invoiceId.equals(invoiceId))).getSingleOrNull();

  /// ملخص مبيعات فترة، بنفس أرقام الصندوق والتقارير.
  Stream<PeriodSales> watchSummary(int fromMs, int toMs) =>
      watchPeriodSales(db, fromMs, toMs);
}

/// بداية ونهاية يوم محلي بالملّي ثانية UTC.
(int, int) dayRangeMs(DateTime day) {
  final start = DateTime(day.year, day.month, day.day);
  final end = DateTime(day.year, day.month, day.day + 1);
  return (start.millisecondsSinceEpoch, end.millisecondsSinceEpoch);
}
