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
import 'statement.dart';
import 'user_names.dart';

class CustomerInput {
  const CustomerInput({
    required this.name,
    this.phone,
    this.notes,
    this.creditLimit,
  });
  final String name;
  final String? phone;
  final String? notes;
  final Money? creditLimit;
}

class CustomerSummary {
  const CustomerSummary(this.customer, this.balance);
  final Customer customer;

  /// الدين المستحق على الزبون.
  final Money balance;
}

/// الزبائن والديون: إضافة، تعديل، أرشفة، الرصيد، التحصيل الجزئي،
/// عكس التحصيل، كشف الحساب، إجمالي الديون.
class CustomersRepo {
  CustomersRepo(this.db, {this.clock = const Clock()})
    : audit = AuditLogger(db, clock: clock);

  final AppDatabase db;
  final Clock clock;
  final AuditLogger audit;

  /// الدين = فواتير آجلة غير ملغاة − صافي التحصيلات.
  static const balanceSql = '''
    COALESCE((SELECT SUM(i.total) FROM sales_invoices i
              WHERE i.customer_id = c.id AND i.payment_method = 'credit'
                AND NOT EXISTS (SELECT 1 FROM sales_invoice_voids v WHERE v.invoice_id = i.id)), 0)
    - COALESCE((SELECT SUM(CASE WHEN p.direction = 'in' THEN p.amount ELSE -p.amount END)
                FROM payments p
                LEFT JOIN payments o ON o.id = p.reverses_id
                WHERE p.party_type = 'customer' AND p.party_id = c.id
                  AND (p.purpose = 'debt_collection'
                       OR (p.purpose = 'reversal' AND o.purpose = 'debt_collection'))), 0)
  ''';

  Future<String> create(SessionContext ctx, CustomerInput i) async {
    requirePermission(ctx, Permission.sell);
    final name = requireText(i.name, 'اسم الزبون');
    if (i.creditLimit != null && i.creditLimit!.isNegative) {
      throw const BusinessException('سقف الدين غير صحيح');
    }
    final id = newId();
    final now = clock.nowMs();
    await db.transaction(() async {
      await db
          .into(db.customers)
          .insert(
            CustomersCompanion.insert(
              id: id,
              createdAt: now,
              createdBy: ctx.userId,
              deviceId: ctx.deviceId,
              updatedAt: now,
              updatedBy: ctx.userId,
              updatedDeviceId: ctx.deviceId,
              name: name,
              phone: Value(clean(i.phone)),
              notes: Value(clean(i.notes)),
              creditLimit: Value(i.creditLimit?.agorot),
            ),
          );
      await audit.log(
        ctx,
        'customer_create',
        entityTable: 'customers',
        entityId: id,
        details: {'name': name},
      );
    });
    return id;
  }

  Future<Customer> get(String id) =>
      (db.select(db.customers)..where((t) => t.id.equals(id))).getSingle();

  Future<Money> balance(String customerId) async {
    final r = await db
        .customSelect(
          'SELECT ($balanceSql) AS b FROM customers c WHERE c.id = ?',
          variables: [Variable.withString(customerId)],
        )
        .getSingle();
    return Money(r.read<int>('b'));
  }

  Future<List<CustomerSummary>> search(String query, {int limit = 30}) async {
    final like = '%${query.trim()}%';
    final rows = await db
        .customSelect(
          'SELECT c.*, ($balanceSql) AS balance FROM customers c '
          "WHERE c.archived = 0 AND (c.name LIKE ? OR IFNULL(c.phone, '') LIKE ?) "
          'ORDER BY c.name LIMIT ?',
          variables: [
            Variable.withString(like),
            Variable.withString(like),
            Variable.withInt(limit),
          ],
        )
        .get();
    return rows
        .map(
          (r) => CustomerSummary(
            db.customers.map(r.data),
            Money(r.read<int>('balance')),
          ),
        )
        .toList();
  }

  Future<void> update(
    SessionContext ctx,
    String id,
    int expectedRev,
    CustomerInput i,
  ) async {
    requirePermission(ctx, Permission.collectDebts);
    final name = requireText(i.name, 'اسم الزبون');
    if (i.creditLimit != null && i.creditLimit!.isNegative) {
      throw const BusinessException('سقف الدين غير صحيح');
    }
    await _write(
      ctx,
      id,
      expectedRev,
      CustomersCompanion(
        name: Value(name),
        phone: Value(clean(i.phone)),
        notes: Value(clean(i.notes)),
        creditLimit: Value(i.creditLimit?.agorot),
      ),
      'customer_update',
    );
  }

  /// الأرشفة مسموحة فقط لزبون بلا دين.
  Future<void> setArchived(
    SessionContext ctx,
    String id,
    int expectedRev,
    bool archived,
  ) async {
    requirePermission(ctx, Permission.reversePayments);
    if (archived && !(await balance(id)).isZero) {
      throw const BusinessException('لا يمكن أرشفة زبون عليه دين');
    }
    await _write(
      ctx,
      id,
      expectedRev,
      CustomersCompanion(archived: Value(archived)),
      archived ? 'customer_archive' : 'customer_unarchive',
    );
  }

  Future<void> _write(
    SessionContext ctx,
    String id,
    int expectedRev,
    CustomersCompanion changes,
    String action,
  ) {
    return db.transaction(() async {
      final n =
          await (db.update(
            db.customers,
          )..where((t) => t.id.equals(id) & t.rev.equals(expectedRev))).write(
            changes.copyWith(
              rev: Value(expectedRev + 1),
              updatedAt: Value(clock.nowMs()),
              updatedBy: Value(ctx.userId),
              updatedDeviceId: Value(ctx.deviceId),
            ),
          );
      if (n != 1) throw staleEdit;
      await audit.log(ctx, action, entityTable: 'customers', entityId: id);
    });
  }

  Stream<List<CustomerSummary>> watchAll({
    String query = '',
    bool onlyWithDebt = false,
    bool includeArchived = false,
  }) {
    final like = '%${query.trim()}%';
    return db
        .customSelect(
          'SELECT * FROM (SELECT c.*, ($balanceSql) AS balance FROM customers c '
          "WHERE (?1 OR c.archived = 0) AND (c.name LIKE ?2 OR IFNULL(c.phone, '') LIKE ?2)) "
          'WHERE (NOT ?3 OR balance <> 0) ORDER BY archived, balance DESC, name',
          variables: [
            Variable.withBool(includeArchived),
            Variable.withString(like),
            Variable.withBool(onlyWithDebt),
          ],
          readsFrom: {
            db.customers,
            db.salesInvoices,
            db.salesInvoiceVoids,
            db.payments,
          },
        )
        .watch()
        .map(
          (rows) => rows
              .map(
                (r) => CustomerSummary(
                  db.customers.map(r.data),
                  Money(r.read<int>('balance')),
                ),
              )
              .toList(),
        );
  }

  Stream<Customer> watchOne(String id) =>
      (db.select(db.customers)..where((t) => t.id.equals(id))).watchSingle();

  /// إجمالي الديون المستحقة وعدد الزبائن المدينين.
  Stream<(Money, int)> watchTotalDebts() => db
      .customSelect(
        'SELECT COALESCE(SUM(b), 0) AS t, COUNT(*) AS n FROM '
        '(SELECT ($balanceSql) AS b FROM customers c) WHERE b > 0',
        readsFrom: {
          db.customers,
          db.salesInvoices,
          db.salesInvoiceVoids,
          db.payments,
        },
      )
      .watchSingle()
      .map((r) => (Money(r.read<int>('t')), r.read<int>('n')));

  /// تحصيل دفعة (جزئية أو كاملة) من دين الزبون. كل دفعة سجل مستقل.
  /// الدفع الإلكتروني لا يُسجل إلا بعد تأكيد وصول الإشعار.
  Future<String> recordCollection(
    SessionContext ctx, {
    required String id,
    required String customerId,
    required Money amount,
    required String method,
    bool electronicConfirmed = false,
    String? note,
  }) async {
    requirePermission(ctx, Permission.collectDebts);
    if (!amount.isPositive) throw const BusinessException('أدخل مبلغًا صحيحًا');
    if (!paidMethods.contains(method)) {
      throw const BusinessException('اختر طريقة دفع فعلية');
    }
    final electronic = method != 'cash';
    if (electronic && !electronicConfirmed) {
      throw const BusinessException(
        'لم يتم تأكيد وصول إشعار الدفع. اضغط «وصلني الإشعار – إتمام الدفع» بعد التأكد',
      );
    }
    return db.transaction(() async {
      // منع التكرار: نفس العملية (نفس المعرف) لا تُسجل مرتين.
      final dup = await (db.select(
        db.payments,
      )..where((t) => t.id.equals(id))).getSingleOrNull();
      if (dup != null) return id;
      final due = await balance(customerId);
      if (!due.isPositive) {
        throw const BusinessException('لا يوجد دين على هذا الزبون');
      }
      if (amount > due) {
        throw BusinessException(
          'المبلغ أكبر من الدين المتبقي (${due.format()})',
        );
      }
      final now = clock.nowMs();
      await db
          .into(db.payments)
          .insert(
            PaymentsCompanion.insert(
              id: id,
              createdAt: now,
              createdBy: ctx.userId,
              deviceId: ctx.deviceId,
              direction: 'in',
              method: method,
              amount: amount.agorot,
              partyType: 'customer',
              partyId: Value(customerId),
              purpose: 'debt_collection',
              sourceTable: const Value('customers'),
              sourceId: Value(customerId),
              confirmedAt: Value(electronic ? now : null),
              note: Value(clean(note)),
            ),
          );
      await audit.log(
        ctx,
        'debt_collection',
        entityTable: 'payments',
        entityId: id,
        details: {
          'customer_id': customerId,
          'amount': amount.agorot,
          'method': method,
        },
      );
      return id;
    });
  }

  /// عكس دفعة تحصيل خاطئة بقيد عكسي موثق (الأصل يبقى كما هو).
  Future<String> reverseCollection(
    SessionContext ctx,
    String paymentId,
    String reason,
  ) async {
    requirePermission(ctx, Permission.reversePayments);
    final why = requireText(reason, 'سبب العكس');
    final rid = newId();
    await db.transaction(() async {
      final p = await (db.select(
        db.payments,
      )..where((t) => t.id.equals(paymentId))).getSingleOrNull();
      if (p == null || p.purpose != 'debt_collection') {
        throw const BusinessException('هذه ليست دفعة تحصيل');
      }
      final done = await (db.select(
        db.payments,
      )..where((t) => t.reversesId.equals(paymentId))).getSingleOrNull();
      if (done != null) {
        throw const BusinessException('هذه الدفعة معكوسة مسبقًا');
      }
      if (p.method == 'cash') await ensureCashAvailable(db, Money(p.amount));
      final now = clock.nowMs();
      await db
          .into(db.payments)
          .insert(
            PaymentsCompanion.insert(
              id: rid,
              createdAt: now,
              createdBy: ctx.userId,
              deviceId: ctx.deviceId,
              direction: 'out',
              method: p.method,
              amount: p.amount,
              partyType: 'customer',
              partyId: Value(p.partyId),
              purpose: 'reversal',
              sourceTable: const Value('customers'),
              sourceId: Value(p.partyId),
              reversesId: Value(p.id),
              confirmedAt: Value(p.method == 'cash' ? null : now),
              note: Value(why),
            ),
          );
      await audit.log(
        ctx,
        'debt_collection_reverse',
        entityTable: 'payments',
        entityId: rid,
        details: {'reverses': paymentId, 'reason': why},
      );
    });
    return rid;
  }

  /// كشف حساب الزبون: الفواتير الآجلة، إلغاؤها، التحصيلات وعكسها.
  Future<List<StatementEntry>> statement(String customerId) async {
    final rows = await db
        .customSelect(
          '''
      SELECT created_at AS at, 0 AS ord, 'invoice' AS kind, total AS amount,
             id AS src, invoice_no AS ref, NULL AS who, 0 AS reversed,
             ${userNameSql('sales_invoices.created_by')} AS by_name
        FROM sales_invoices WHERE customer_id = ?1 AND payment_method = 'credit'
         AND id NOT IN (SELECT invoice_id FROM sales_invoice_voids
                         WHERE reason = ?2)
      UNION ALL
      SELECT v.created_at, 2, 'void', i.total, i.id, i.invoice_no, NULL, 0,
             ${userNameSql('v.created_by')}
        FROM sales_invoice_voids v JOIN sales_invoices i ON i.id = v.invoice_id
       WHERE i.customer_id = ?1 AND i.payment_method = 'credit'
         AND v.reason <> ?2
      UNION ALL
      SELECT p.created_at, CASE WHEN p.purpose = 'reversal' THEN 3 ELSE 1 END,
             CASE WHEN p.purpose = 'reversal' THEN 'reversal' ELSE 'collection' END,
             p.amount, p.id, p.method, p.note,
             EXISTS (SELECT 1 FROM payments r WHERE r.reverses_id = p.id),
             ${userNameSql('p.created_by')}
        FROM payments p LEFT JOIN payments o ON o.id = p.reverses_id
       WHERE p.party_type = 'customer' AND p.party_id = ?1
         AND (p.purpose = 'debt_collection'
              OR (p.purpose = 'reversal' AND o.purpose = 'debt_collection'))
      ORDER BY at, ord
    ''',
          variables: [
            Variable.withString(customerId),
            // النسخة قبل التعديل لا تظهر: حلّت محلها الجديدة بنفس تاريخها.
            Variable.withString(saleEditReason),
          ],
        )
        .get();
    var bal = const Money.zero();
    final out = <StatementEntry>[];
    for (final r in rows) {
      final amount = Money(r.read<int>('amount'));
      final kind = r.read<String>('kind');
      final ref = r.readNullable<String>('ref');
      final who = r.readNullable<String>('who');
      final (desc, debit) = switch (kind) {
        'invoice' => ('فاتورة آجلة رقم $ref', true),
        'void' => ('إلغاء فاتورة رقم $ref', false),
        'collection' => (
          'تحصيل (${paymentMethodLabels[ref] ?? ref})'
              '${who == null ? '' : ' – $who'}',
          false,
        ),
        _ => ('عكس تحصيل (${paymentMethodLabels[ref] ?? ref})', true),
      };
      bal = debit ? bal + amount : bal - amount;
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
          reversible: kind == 'collection' && !r.read<bool>('reversed'),
        ),
      );
    }
    return out;
  }
}
