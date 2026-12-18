import 'package:drift/drift.dart';

import '../../core/clock.dart';
import '../../core/errors.dart';
import '../../core/ids.dart';
import '../../core/money.dart';
import '../../core/permissions.dart';
import '../../core/session.dart';
import '../db/database.dart';
import 'audit.dart';
import 'master_support.dart';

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

/// الزبائن. (كشف الحساب وتحصيل الديون في المرحلة الثالثة.)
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
}
