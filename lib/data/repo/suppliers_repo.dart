import 'package:drift/drift.dart';

import '../../core/clock.dart';
import '../../core/errors.dart';
import '../../core/ids.dart';
import '../../core/money.dart';
import '../../core/payment_methods.dart';
import '../../core/permissions.dart';
import '../../core/session.dart';
import '../db/database.dart';
import 'audit.dart';
import 'cashbox_service.dart';
import 'master_support.dart';
import 'purchases_service.dart' show PurchasesService, removePayment;
import 'search.dart';
import 'statement.dart';
import 'user_names.dart';

export 'statement.dart';

class SupplierInput {
  const SupplierInput({
    required this.name,
    this.phone,
    this.address,
    this.notes,
  });
  final String name;
  final String? phone;
  final String? address;
  final String? notes;
}

class SupplierSummary {
  const SupplierSummary(this.supplier, this.balance);
  final Supplier supplier;

  /// المستحق للمورد (موجب = علينا له).
  final Money balance;
}

/// الموردون: إضافة، تعديل، أرشفة، الرصيد، كشف الحساب، الدفعات.
class SuppliersRepo {
  SuppliersRepo(this.db, {this.clock = const Clock()})
    : audit = AuditLogger(db, clock: clock);

  final AppDatabase db;
  final Clock clock;
  final AuditLogger audit;

  Future<String> create(SessionContext ctx, SupplierInput input) async {
    requirePermission(ctx, Permission.managePurchases);
    final name = requireText(input.name, 'اسم المورد');
    final id = newId();
    final now = clock.nowMs();
    await db.transaction(() async {
      await db
          .into(db.suppliers)
          .insert(
            SuppliersCompanion.insert(
              id: id,
              createdAt: now,
              createdBy: ctx.userId,
              deviceId: ctx.deviceId,
              updatedAt: now,
              updatedBy: ctx.userId,
              updatedDeviceId: ctx.deviceId,
              name: name,
              phone: Value(clean(input.phone)),
              address: Value(clean(input.address)),
              notes: Value(clean(input.notes)),
            ),
          );
      await audit.log(
        ctx,
        'supplier_create',
        entityTable: 'suppliers',
        entityId: id,
        details: {'name': name},
      );
    });
    return id;
  }

  Future<void> update(
    SessionContext ctx,
    String id,
    int expectedRev,
    SupplierInput input,
  ) async {
    requirePermission(ctx, Permission.managePurchases);
    final name = requireText(input.name, 'اسم المورد');
    await _write(
      ctx,
      id,
      expectedRev,
      SuppliersCompanion(
        name: Value(name),
        phone: Value(clean(input.phone)),
        address: Value(clean(input.address)),
        notes: Value(clean(input.notes)),
      ),
      'supplier_update',
    );
  }

  Future<void> setArchived(
    SessionContext ctx,
    String id,
    int expectedRev,
    bool archived,
  ) async {
    requirePermission(ctx, Permission.managePurchases);
    if (archived && !(await balance(id)).isZero) {
      throw const BusinessException(
        'لا يمكن إخفاء مورد بينك وبينه حساب مفتوح. سجّل دفعته أولًا',
      );
    }
    await _write(
      ctx,
      id,
      expectedRev,
      SuppliersCompanion(archived: Value(archived)),
      archived ? 'supplier_archive' : 'supplier_unarchive',
    );
  }

  Future<void> _write(
    SessionContext ctx,
    String id,
    int expectedRev,
    SuppliersCompanion changes,
    String action,
  ) {
    return db.transaction(() async {
      final n =
          await (db.update(
            db.suppliers,
          )..where((t) => t.id.equals(id) & t.rev.equals(expectedRev))).write(
            changes.copyWith(
              rev: Value(expectedRev + 1),
              updatedAt: Value(clock.nowMs()),
              updatedBy: Value(ctx.userId),
              updatedDeviceId: Value(ctx.deviceId),
            ),
          );
      if (n != 1) throw staleEdit;
      await audit.log(ctx, action, entityTable: 'suppliers', entityId: id);
    });
  }

  Future<Supplier> get(String id) =>
      (db.select(db.suppliers)..where((t) => t.id.equals(id))).getSingle();

  static const _balanceSql = '''
    COALESCE((SELECT SUM(p.total) FROM purchase_invoices p
              WHERE p.supplier_id = s.id
                AND NOT EXISTS (SELECT 1 FROM purchase_invoice_voids v
                                WHERE v.purchase_invoice_id = p.id)), 0)
    - COALESCE((SELECT SUM(CASE WHEN pay.direction = 'out' THEN pay.amount
                                ELSE -pay.amount END)
                FROM payments pay
                WHERE pay.party_type = 'supplier' AND pay.party_id = s.id), 0)
  ''';

  Stream<List<SupplierSummary>> watchAll({
    String query = '',
    bool includeArchived = false,
  }) {
    final words = SearchWords(query, first: 2);
    final text = searchSql(['s.name', 's.phone']);
    return db
        .customSelect(
          'SELECT s.*, ($_balanceSql) AS balance FROM suppliers s '
          'WHERE (?1 OR s.archived = 0) '
          'AND (${words.where((like) => '$text $like')}) '
          'ORDER BY s.archived, s.name',
          variables: [Variable.withBool(includeArchived), ...words.variables],
          readsFrom: {
            db.suppliers,
            db.purchaseInvoices,
            db.purchaseInvoiceVoids,
            db.payments,
          },
        )
        .watch()
        .map(
          (rows) => rows
              .map(
                (r) => SupplierSummary(
                  db.suppliers.map(r.data),
                  Money(r.read<int>('balance')),
                ),
              )
              .toList(),
        );
  }

  Future<Money> balance(String supplierId) async {
    final r = await db
        .customSelect(
          'SELECT ($_balanceSql) AS b FROM suppliers s WHERE s.id = ?',
          variables: [Variable.withString(supplierId)],
        )
        .getSingle();
    return Money(r.read<int>('b'));
  }

  /// تسجيل دفعة لمورد. لا يُسمح بدفع أكثر من المستحق.
  ///
  /// [id] يُحجز عند فتح النموذج، فالضغط المزدوج لا يكررها.
  Future<String> recordPayment(
    SessionContext ctx, {
    String? id,
    required String supplierId,
    required Money amount,
    required String method,
    String? note,
  }) async {
    requirePermission(ctx, Permission.managePurchases);
    if (!amount.isPositive) throw const BusinessException('أدخل مبلغًا صحيحًا');
    if (method == 'credit') {
      throw const BusinessException('اختر طريقة دفع فعلية');
    }
    final pid = id ?? newId();
    await db.transaction(() async {
      final dup = await (db.select(
        db.payments,
      )..where((t) => t.id.equals(pid))).getSingleOrNull();
      if (dup != null) return;
      final due = await balance(supplierId);
      if (amount > due) {
        throw BusinessException(
          'المبلغ أكبر من المستحق للمورد (${due.format()})',
        );
      }
      if (method == 'cash') await ensureCashAvailable(db, amount);
      final now = clock.nowMs();
      await db
          .into(db.payments)
          .insert(
            PaymentsCompanion.insert(
              id: pid,
              createdAt: now,
              createdBy: ctx.userId,
              deviceId: ctx.deviceId,
              direction: 'out',
              method: method,
              amount: amount.agorot,
              partyType: 'supplier',
              partyId: Value(supplierId),
              purpose: 'supplier_payment',
              sourceTable: const Value('suppliers'),
              sourceId: Value(supplierId),
              confirmedAt: Value(method == 'cash' ? null : now),
              note: Value(clean(note)),
            ),
          );
      await audit.log(
        ctx,
        'supplier_payment',
        entityTable: 'payments',
        entityId: pid,
        details: {'supplier_id': supplierId, 'amount': amount.agorot},
      );
    });
    return pid;
  }

  /// حذف دفعة سُجلت بالخطأ، فيرجع المستحق للمورد كما كان.
  Future<String> reversePayment(
    SessionContext ctx,
    String paymentId,
    String reason,
  ) {
    requirePermission(ctx, Permission.reversePayments);
    return removePayment(
      ctx,
      db,
      audit,
      paymentId: paymentId,
      purposes: const {'supplier_payment'},
      reason: reason,
      action: 'supplier_payment_reverse',
      now: clock.nowMs(),
    );
  }

  /// كشف حساب المورد بالترتيب الزمني مع الرصيد الجاري. النسخ القديمة من
  /// الفواتير المعدّلة ودفعاتها لا تظهر.
  Future<List<StatementEntry>> statement(String supplierId) async {
    String edited(String id) =>
        'EXISTS (SELECT 1 FROM purchase_invoice_voids e '
        "WHERE e.purchase_invoice_id = $id "
        "AND e.reason = '${PurchasesService.editReason}')";
    final rows = await db
        .customSelect(
          '''
      SELECT p.created_at AS at, 0 AS ord, 'purchase' AS kind, p.total AS amount,
             p.id AS src, p.supplier_invoice_no AS ref, NULL AS who, 0 AS removed,
             0 AS own,
             ${userNameSql('p.created_by')} AS by_name
        FROM purchase_invoices p
       WHERE p.supplier_id = ?1 AND NOT ${edited('p.id')}
      UNION ALL
      SELECT v.created_at, 2, 'void', p.total, p.id, p.supplier_invoice_no,
             NULL, 0, 0, ${userNameSql('v.created_by')}
        FROM purchase_invoice_voids v
        JOIN purchase_invoices p ON p.id = v.purchase_invoice_id
       WHERE p.supplier_id = ?1 AND NOT ${edited('p.id')}
      UNION ALL
      SELECT y.created_at, CASE WHEN y.direction = 'out' THEN 1 ELSE 3 END,
             CASE WHEN y.direction = 'out' THEN 'payment' ELSE 'refund' END,
             y.amount, y.id, y.method, y.note,
             (y.purpose = 'supplier_payment' AND EXISTS
               (SELECT 1 FROM payments r WHERE r.reverses_id = y.id)),
             y.purpose = 'supplier_payment',
             ${userNameSql('y.created_by')}
        FROM payments y
       WHERE y.party_type = 'supplier' AND y.party_id = ?1
         AND NOT (y.source_table = 'purchase_invoices' AND ${edited('y.source_id')})
         AND NOT EXISTS (SELECT 1 FROM payments o WHERE o.id = y.reverses_id
                         AND o.purpose = 'supplier_payment')
      ORDER BY at, ord
    ''',
          variables: [Variable.withString(supplierId)],
        )
        .get();
    var bal = const Money.zero();
    final out = <StatementEntry>[];
    for (final r in rows) {
      final amount = Money(r.read<int>('amount'));
      final kind = r.read<String>('kind');
      final ref = r.readNullable<String>('ref');
      final no = ref == null ? '' : ' رقم $ref';
      final method = paymentMethodLabels[ref] ?? ref;
      final (desc, debit) = switch (kind) {
        'purchase' => ('فاتورة شراء$no', true),
        'void' => ('إلغاء فاتورة شراء$no', false),
        'payment' => ('دفعة $method', false),
        _ => ('رجوع دفعة $method', true),
      };
      final removed = r.read<bool>('removed');
      if (!removed) bal = debit ? bal + amount : bal - amount;
      out.add(
        StatementEntry(
          byName: r.readNullable<String>('by_name'),
          at: r.read<int>('at'),
          description: desc,
          debit: debit ? amount : const Money.zero(),
          credit: debit ? const Money.zero() : amount,
          balance: bal,
          sourceId: r.read<String>('src'),
          kind: kind,
          note: r.readNullable<String>('who'),
          removed: removed,
          own: r.read<bool>('own'),
        ),
      );
    }
    return out;
  }
}
