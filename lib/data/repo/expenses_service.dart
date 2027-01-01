import 'package:drift/drift.dart';

import '../../core/clock.dart';
import '../../core/dates.dart';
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
import 'purchases_service.dart' show reversePaymentsFor;
import 'user_names.dart';

class ExpenseView {
  const ExpenseView({
    required this.expense,
    required this.categoryName,
    required this.method,
    required this.reversed,
    this.createdByName,
  });

  /// الموظف الذي سجّل المصروف.
  final String? createdByName;
  final Expense expense;
  final String categoryName;
  final String? method;
  final bool reversed;
}

/// المصروفات: كل مصروف سجل ثابت + دفعة مرتبطة به في نفس المعاملة.
/// الحذف بقيد عكسي (مصروف عاكس + دفعة عاكسة)، والتعديل حذف وبديل له في
/// معاملة واحدة. الأصل يبقى محفوظًا ولا يُحسب في أي يوم.
class ExpensesService {
  ExpensesService(this.db, {this.clock = const Clock()})
    : audit = AuditLogger(db, clock: clock);

  final AppDatabase db;
  final Clock clock;
  final AuditLogger audit;

  /// معرّف تصنيف "رواتب" الافتراضي (للتنبيه من الاحتساب المزدوج).
  static String get salariesCategoryId => defaultExpenseCategories.entries
      .firstWhere((e) => e.value == 'رواتب')
      .key;

  Stream<List<ExpenseCategory>> watchCategories() =>
      (db.select(db.expenseCategories)
            ..where((t) => t.archived.equals(false))
            ..orderBy([(t) => OrderingTerm.asc(t.createdAt)]))
          .watch();

  Future<String> addCategory(SessionContext ctx, String name) async {
    requirePermission(ctx, Permission.manageExpenses);
    final n = requireText(name, 'اسم التصنيف');
    final id = newId();
    await db.transaction(() async {
      final same = await (db.select(
        db.expenseCategories,
      )..where((t) => t.name.equals(n))).getSingleOrNull();
      if (same != null) throw const BusinessException('التصنيف موجود مسبقًا');
      final now = clock.nowMs();
      await db
          .into(db.expenseCategories)
          .insert(
            ExpenseCategoriesCompanion.insert(
              id: id,
              createdAt: now,
              createdBy: ctx.userId,
              deviceId: ctx.deviceId,
              updatedAt: now,
              updatedBy: ctx.userId,
              updatedDeviceId: ctx.deviceId,
              name: n,
            ),
          );
      await audit.log(
        ctx,
        'expense_category_create',
        entityTable: 'expense_categories',
        entityId: id,
        details: {'name': n},
      );
    });
    return id;
  }

  /// تسجيل مصروف. [id] يُحجز عند فتح النموذج، فالضغط المزدوج لا يكرره.
  Future<String> record(
    SessionContext ctx, {
    required String id,
    required String categoryId,
    required Money amount,
    required String date,
    required String method,
    String? description,
  }) => _record(
    ctx,
    id: id,
    categoryId: categoryId,
    amount: amount,
    date: date,
    method: method,
    description: description,
    at: clock.nowMs(),
  );

  /// تعديل مصروف مسجل. يبقى في مكانه ووقته، ويتغيّر ما عُدّل فقط.
  Future<String> edit(
    SessionContext ctx,
    String expenseId, {
    required String id,
    required String categoryId,
    required Money amount,
    required String date,
    required String method,
    String? description,
  }) => db.transaction(() async {
    if (await _find(id) != null) return id;
    final old = await _find(expenseId);
    await reverse(ctx, expenseId, 'تعديل');
    return _record(
      ctx,
      id: id,
      categoryId: categoryId,
      amount: amount,
      date: date,
      method: method,
      description: description,
      at: old!.createdAt,
    );
  });

  Future<Expense?> _find(String id) =>
      (db.select(db.expenses)..where((t) => t.id.equals(id))).getSingleOrNull();

  Future<String> _record(
    SessionContext ctx, {
    required String id,
    required String categoryId,
    required Money amount,
    required String date,
    required String method,
    required String? description,
    required int at,
  }) async {
    requirePermission(ctx, Permission.manageExpenses);
    if (!amount.isPositive) throw const BusinessException('أدخل مبلغًا صحيحًا');
    if (!paidMethods.contains(method)) {
      throw const BusinessException('اختر طريقة الدفع');
    }
    final day = parseFullDate(date);
    if (day == null) throw const BusinessException('تاريخ المصروف غير صحيح');
    if (day.compareTo(todayLocal()) > 0) {
      throw const BusinessException('لا يمكن تسجيل مصروف بتاريخ مستقبلي');
    }
    return db.transaction(() async {
      if (await _find(id) != null) return id;
      final cat = await (db.select(
        db.expenseCategories,
      )..where((t) => t.id.equals(categoryId))).getSingleOrNull();
      if (cat == null) throw const BusinessException('اختر تصنيف المصروف');
      if (method == 'cash') await ensureCashAvailable(db, amount);
      await db
          .into(db.expenses)
          .insert(
            ExpensesCompanion.insert(
              id: id,
              createdAt: at,
              createdBy: ctx.userId,
              deviceId: ctx.deviceId,
              categoryId: categoryId,
              amount: amount.agorot,
              expenseDate: day,
              description: Value(clean(description)),
            ),
          );
      await db
          .into(db.payments)
          .insert(
            PaymentsCompanion.insert(
              id: newId(),
              createdAt: at,
              createdBy: ctx.userId,
              deviceId: ctx.deviceId,
              direction: 'out',
              method: method,
              amount: amount.agorot,
              partyType: 'none',
              purpose: 'expense',
              sourceTable: const Value('expenses'),
              sourceId: Value(id),
              confirmedAt: Value(method == 'cash' ? null : at),
              note: Value(cat.name),
            ),
          );
      await audit.log(
        ctx,
        'expense_create',
        entityTable: 'expenses',
        entityId: id,
        details: {'amount': amount.agorot, 'category': cat.name},
      );
      return id;
    });
  }

  /// حذف مصروف خاطئ: مصروف عاكس بنفس المبلغ والتاريخ + عكس دفعته.
  Future<void> reverse(
    SessionContext ctx,
    String expenseId,
    String reason,
  ) async {
    requirePermission(ctx, Permission.reversePayments);
    final why = requireText(reason, 'سبب الحذف');
    await db.transaction(() async {
      final e = await _find(expenseId);
      if (e == null || e.reversesId != null) {
        throw const BusinessException('المصروف غير موجود');
      }
      final done = await (db.select(
        db.expenses,
      )..where((t) => t.reversesId.equals(expenseId))).getSingleOrNull();
      if (done != null) {
        throw const BusinessException('هذا المصروف محذوف مسبقًا');
      }
      final now = clock.nowMs();
      final rid = newId();
      await db
          .into(db.expenses)
          .insert(
            ExpensesCompanion.insert(
              id: rid,
              createdAt: now,
              createdBy: ctx.userId,
              deviceId: ctx.deviceId,
              categoryId: e.categoryId,
              amount: e.amount,
              expenseDate: e.expenseDate,
              description: Value('عكس: $why'),
              reversesId: Value(e.id),
            ),
          );
      await reversePaymentsFor(ctx, db, 'expenses', expenseId, now);
      await audit.log(
        ctx,
        'expense_reverse',
        entityTable: 'expenses',
        entityId: rid,
        details: {'reverses': expenseId, 'reason': why},
      );
    });
  }

  /// المصروفات الأصلية في فترة [fromDate, toDate] (شاملة)، الأحدث أولًا.
  Stream<List<ExpenseView>> watchBetween(String fromDate, String toDate) => db
      .customSelect(
        'SELECT e.*, c.name AS cat_name, '
        '${userNameSql('e.created_by')} AS created_by_name, '
        "(SELECT method FROM payments p WHERE p.source_table = 'expenses' "
        " AND p.source_id = e.id AND p.purpose = 'expense' LIMIT 1) AS method, "
        'EXISTS (SELECT 1 FROM expenses r WHERE r.reverses_id = e.id) AS reversed '
        'FROM expenses e JOIN expense_categories c ON c.id = e.category_id '
        'WHERE e.reverses_id IS NULL AND e.expense_date >= ? AND e.expense_date <= ? '
        'ORDER BY e.expense_date DESC, e.created_at DESC',
        variables: [Variable.withString(fromDate), Variable.withString(toDate)],
        readsFrom: {
          db.expenses,
          db.expenseCategories,
          db.payments,
          db.appUsers,
        },
      )
      .watch()
      .map(
        (rows) => [
          for (final r in rows)
            ExpenseView(
              createdByName: r.readNullable<String>('created_by_name'),
              expense: db.expenses.map(r.data),
              categoryName: r.read<String>('cat_name'),
              method: r.readNullable<String>('method'),
              reversed: r.read<bool>('reversed'),
            ),
        ],
      );

  /// مجموع المصروفات الصافي لكل تصنيف في الفترة (بعد العكوس).
  Stream<Map<String, Money>> watchTotalsByCategory(
    String fromDate,
    String toDate,
  ) => db
      .customSelect(
        'SELECT c.name AS n, SUM(CASE WHEN e.reverses_id IS NULL THEN e.amount '
        'ELSE -e.amount END) AS t FROM expenses e '
        'JOIN expense_categories c ON c.id = e.category_id '
        'WHERE e.expense_date >= ? AND e.expense_date <= ? GROUP BY c.name '
        'HAVING t <> 0 ORDER BY t DESC',
        variables: [Variable.withString(fromDate), Variable.withString(toDate)],
        readsFrom: {db.expenses, db.expenseCategories},
      )
      .watch()
      .map(
        (rows) => {
          for (final r in rows) r.read<String>('n'): Money(r.read<int>('t')),
        },
      );
}
