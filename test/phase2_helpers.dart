import 'package:pharmaflow/core/money.dart';
import 'package:pharmaflow/core/session.dart';
import 'package:pharmaflow/data/db/database.dart';
import 'package:pharmaflow/data/repo/cashbox_service.dart';
import 'package:pharmaflow/data/repo/customers_repo.dart';
import 'package:pharmaflow/data/repo/employees_service.dart';
import 'package:pharmaflow/data/repo/expenses_service.dart';
import 'package:pharmaflow/data/repo/medicines_repo.dart';
import 'package:pharmaflow/data/repo/purchases_service.dart';
import 'package:pharmaflow/data/repo/sales_service.dart';
import 'package:pharmaflow/data/repo/stock_service.dart';
import 'package:pharmaflow/data/repo/suppliers_repo.dart';

import 'helpers.dart';

class Env {
  Env._(this.db, this.ctx)
    : meds = MedicinesRepo(db),
      stock = StockService(db),
      suppliers = SuppliersRepo(db),
      purchases = PurchasesService(db),
      sales = SalesService(db),
      customers = CustomersRepo(db),
      cashbox = CashboxService(db),
      expenses = ExpensesService(db),
      employees = EmployeesService(db);

  static Future<Env> create() async {
    final db = memoryDb();
    return Env._(db, await localCtx(db));
  }

  final AppDatabase db;
  final SessionContext ctx;
  final MedicinesRepo meds;
  final StockService stock;
  final SuppliersRepo suppliers;
  final PurchasesService purchases;
  final SalesService sales;
  final CustomersRepo customers;
  final CashboxService cashbox;
  final ExpensesService expenses;
  final EmployeesService employees;

  /// إيداع رصيد افتتاحي/إضافي في الصندوق النقدي.
  Future<void> fundCash(String amount) async {
    await cashbox.recordCashOperation(
      ctx,
      kind: await cashbox.hasOpeningBalance() ? 'deposit' : 'opening',
      amount: Money.parse(amount),
    );
  }

  SessionContext get cashier => ctx.withRole('cashier');
  SessionContext get pharmacist => ctx.withRole('pharmacist');

  Future<String> medicine(
    String name, {
    String sale = '10',
    String cost = '6',
    bool allowDiscount = true,
    int minStock = 0,
    String? barcode,
  }) => meds.create(
    ctx,
    MedicineInput(
      tradeName: name,
      barcode: barcode,
      purchasePrice: Money.parse(cost),
      salePrice: Money.parse(sale),
      allowDiscount: allowDiscount,
      minStock: minStock,
    ),
  );

  Future<String> opening(
    String med,
    int qty, {
    String expiry = '12/2099',
    String cost = '6',
    String batch = 'B',
  }) => stock.addOpeningStock(
    ctx,
    medicineId: med,
    batchNo: batch,
    expiryInput: expiry,
    qty: qty,
    unitCost: Money.parse(cost),
  );

  /// إدخال تشغيلة منتهية (رصيد افتتاحي لا يقبل المنتهي من الواجهة،
  /// لكن قد يصبح الدواء منتهيًا مع الوقت؛ نحاكي ذلك مباشرة).
  Future<String> expiredBatch(String med, int qty) async {
    final b = await stock.insertBatch(
      ctx,
      medicineId: med,
      batchNo: 'OLD',
      expiryDate: '2020-01-31',
      unitCost: Money.parse('5'),
    );
    await stock.insertMovement(
      ctx,
      medicineId: med,
      batchId: b,
      type: 'opening',
      qtyDelta: qty,
      unitCost: Money.parse('5'),
    );
    return b;
  }

  Future<Money> cashBalance() async {
    final r = await db
        .customSelect(
          "SELECT COALESCE(SUM(CASE WHEN direction = 'in' THEN amount ELSE -amount END), 0) AS c "
          "FROM payments WHERE method = 'cash'",
        )
        .getSingle();
    return Money(r.read<int>('c'));
  }

  Future<Money> electronicBalance() async {
    final r = await db
        .customSelect(
          "SELECT COALESCE(SUM(CASE WHEN direction = 'in' THEN amount ELSE -amount END), 0) AS c "
          "FROM payments WHERE method <> 'cash'",
        )
        .getSingle();
    return Money(r.read<int>('c'));
  }

  SaleRequest sale(
    String id,
    List<(String, int, String)> lines, {
    String method = 'cash',
    String discount = '0',
    String? customerId,
    bool confirmed = false,
  }) => SaleRequest(
    id: id,
    lines: [
      for (final (m, q, p) in lines)
        SaleLineRequest(medicineId: m, qty: q, unitPrice: Money.parse(p)),
    ],
    method: method,
    discount: Money.parse(discount),
    customerId: customerId,
    electronicConfirmed: confirmed,
  );
}
