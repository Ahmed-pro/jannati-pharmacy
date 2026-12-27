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
import 'customers_repo.dart';
import 'master_support.dart';
import 'medicines_repo.dart';
import 'price_tiers.dart';
import 'purchases_service.dart' show reversePaymentsFor;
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
  });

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
  });
  final SalesInvoice invoice;

  /// الموظف الذي سجّل البيع، والذي ألغى الفاتورة إن أُلغيت.
  final String? sellerName;
  final String? voidedByName;
  final String? customerName;

  /// صافي المحصّل المرتبط بالفاتورة (بعد أي عكس).
  final Money paid;
  final bool voided;

  /// تكلفة البضاعة المباعة لهذه الفاتورة.
  final Money cost;
  Money get total => Money(invoice.total);
  Money get profit => voided ? const Money.zero() : total - cost;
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

class DaySummary {
  const DaySummary({
    required this.count,
    required this.total,
    required this.byMethod,
  });
  final int count;
  final Money total;
  final Map<String, Money> byMethod;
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

  Future<SaleResult> post(SessionContext ctx, SaleRequest r) async {
    requirePermission(ctx, Permission.sell);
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
    if (r.discount.isPositive || r.extra.isPositive) {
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
        if (l.saleUnit != null &&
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
        final from = l.priceKey == null || tiers.length == 1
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
          for (final t in from) {
            final free = [
              for (final b in t.batches)
                b.withQty(b.qty - (taken[b.batchId] ?? 0)),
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
          if (bal + total > Money(c.creditLimit!)) {
            throw BusinessException(
              'تجاوز سقف الدين للزبون ${c.name}: الرصيد ${bal.format()} '
              'والسقف ${Money(c.creditLimit!).format()}',
            );
          }
        }
      }

      final now = clock.nowMs();
      final invoiceNo = await _nextInvoiceNo();
      await db
          .into(db.salesInvoices)
          .insert(
            SalesInvoicesCompanion.insert(
              id: r.id,
              createdAt: now,
              createdBy: ctx.userId,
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
                  createdBy: ctx.userId,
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
            type: 'sale',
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
        'sale_post',
        entityTable: 'sales_invoices',
        entityId: r.id,
        details: {
          'no': invoiceNo,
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
      return SaleResult(r.id, invoiceNo, priceNotices: notices);
    });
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

  /// إلغاء فاتورة بيع: الفاتورة تبقى، ويُضاف سجل إلغاء وعكس للحركات والدفعات.
  Future<void> voidInvoice(
    SessionContext ctx,
    String invoiceId,
    String reason,
  ) async {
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
      final now = clock.nowMs();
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
      final moves =
          await (db.select(db.stockMovements)..where(
                (t) =>
                    t.sourceTable.equals('sales_invoices') &
                    t.sourceId.equals(invoiceId) &
                    t.type.equals('sale'),
              ))
              .get();
      for (final m in moves) {
        await stock.reverseMovement(ctx, m, 'إلغاء فاتورة بيع: $why');
      }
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
      EXISTS (SELECT 1 FROM sales_invoice_voids v WHERE v.invoice_id = i.id) AS voided,
      COALESCE((SELECT SUM(qty * unit_cost) FROM sales_invoice_lines WHERE invoice_id = i.id), 0) AS cost
    FROM sales_invoices i LEFT JOIN customers c ON c.id = i.customer_id
  ''';

  InvoiceSummary _map(QueryRow r) => InvoiceSummary(
    invoice: db.salesInvoices.map(r.data),
    customerName: r.readNullable<String>('customer_name'),
    sellerName: r.readNullable<String>('seller_name'),
    voidedByName: r.readNullable<String>('voided_by_name'),
    paid: Money(r.read<int>('paid')),
    voided: r.read<bool>('voided'),
    cost: Money(r.read<int>('cost')),
  );

  Set<ResultSetImplementation> get _reads => {
    db.salesInvoices,
    db.customers,
    db.payments,
    db.salesInvoiceVoids,
    db.salesInvoiceLines,
    db.appUsers,
  };

  /// الفواتير بين وقتين (ملّي ثانية).
  Stream<List<InvoiceSummary>> watchBetween(
    int fromMs,
    int toMs, {
    String query = '',
  }) => db
      .customSelect(
        '$_summarySql WHERE i.created_at >= ?1 AND i.created_at < ?2 '
        "AND (?3 = '' OR i.invoice_no LIKE ?4 OR IFNULL(c.name, '') LIKE ?4 "
        "OR IFNULL(i.note, '') LIKE ?4 "
        "OR IFNULL($_seller, '') LIKE ?4) "
        'ORDER BY i.created_at DESC',
        variables: [
          Variable.withInt(fromMs),
          Variable.withInt(toMs),
          Variable.withString(query.trim()),
          Variable.withString('%${query.trim()}%'),
        ],
        readsFrom: _reads,
      )
      .watch()
      .map((rows) => rows.map(_map).toList());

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

  /// ملخص مبيعات فترة (غير الملغاة)، مقسم حسب طريقة الدفع.
  Stream<DaySummary> watchSummary(int fromMs, int toMs) => db
      .customSelect(
        'SELECT payment_method AS m, COUNT(*) AS n, SUM(total) AS t FROM sales_invoices i '
        'WHERE created_at >= ? AND created_at < ? '
        'AND NOT EXISTS (SELECT 1 FROM sales_invoice_voids v WHERE v.invoice_id = i.id) '
        'GROUP BY payment_method',
        variables: [Variable.withInt(fromMs), Variable.withInt(toMs)],
        readsFrom: {db.salesInvoices, db.salesInvoiceVoids},
      )
      .watch()
      .map((rows) {
        var count = 0;
        var total = const Money.zero();
        final by = <String, Money>{};
        for (final r in rows) {
          count += r.read<int>('n');
          final t = Money(r.read<int>('t'));
          total += t;
          by[r.read<String>('m')] = t;
        }
        return DaySummary(count: count, total: total, byMethod: by);
      });
}

/// بداية ونهاية يوم محلي بالملّي ثانية UTC.
(int, int) dayRangeMs(DateTime day) {
  final start = DateTime(day.year, day.month, day.day);
  final end = DateTime(day.year, day.month, day.day + 1);
  return (start.millisecondsSinceEpoch, end.millisecondsSinceEpoch);
}
