import 'package:drift/drift.dart';

import '../../core/ids.dart';
import 'schema_sql.dart';
import 'tables/employees.dart';
import 'tables/finance.dart';
import 'tables/inventory.dart';
import 'tables/medical.dart';
import 'tables/purchases.dart';
import 'tables/sales.dart';
import 'tables/system.dart';

part 'database.g.dart';

/// تصنيفات مصروفات افتراضية بمعرّفات ثابتة (نفسها على كل الأجهزة،
/// فلا تتكرر عند المزامنة).
const defaultExpenseCategories = <String, String>{
  '00000000-0000-7000-8000-000000000001': 'إيجار',
  '00000000-0000-7000-8000-000000000002': 'كهرباء',
  '00000000-0000-7000-8000-000000000003': 'مياه',
  '00000000-0000-7000-8000-000000000004': 'رواتب',
  '00000000-0000-7000-8000-000000000005': 'مشتريات',
  '00000000-0000-7000-8000-000000000006': 'مصروفات أخرى',
};

const systemUserId = 'system';
const systemDeviceId = 'system';

@DriftDatabase(
  tables: [
    AppSettings,
    AppUsers,
    AuditLog,
    SyncOutbox,
    SyncErrors,
    SyncState,
    SyncConflicts,
    Suppliers,
    Medicines,
    Batches,
    StockMovements,
    Customers,
    SalesInvoices,
    SalesInvoiceLines,
    SalesInvoiceVoids,
    PurchaseInvoices,
    PurchaseInvoiceLines,
    PurchaseInvoiceVoids,
    Payments,
    ExpenseCategories,
    Expenses,
    Employees,
    EmployeePayTerms,
    AttendanceEvents,
    EmployeeLedger,
    Substances,
    MedicalInfo,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.e);

  @override
  int get schemaVersion => 6;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      for (final stmt in buildSchemaStatements()) {
        await customStatement(stmt);
      }
      // البيانات المرجعية تُنشأ باسم "system" فلا تدخل طابور المزامنة،
      // ولأن معرّفاتها ثابتة فهي متطابقة على كل الأجهزة.
      const t = 0;
      for (final e in defaultExpenseCategories.entries) {
        await into(expenseCategories).insert(
          ExpenseCategoriesCompanion.insert(
            id: e.key,
            name: e.value,
            createdAt: t,
            createdBy: systemUserId,
            deviceId: systemDeviceId,
            updatedAt: t,
            updatedBy: systemUserId,
            updatedDeviceId: systemDeviceId,
          ),
        );
      }
    },
    onUpgrade: (m, from, to) async {
      if (from < 2) await m.addColumn(medicines, medicines.unit);
      if (from < 3) await m.addColumn(appUsers, appUsers.permissions);
      if (from < 4) {
        await m.addColumn(medicines, medicines.packUnits);
        await m.addColumn(salesInvoiceLines, salesInvoiceLines.saleUnit);
        await m.addColumn(salesInvoiceLines, salesInvoiceLines.saleUnitQty);
      }
      if (from < 5) {
        await m.addColumn(medicines, medicines.priceSetAt);
        await m.addColumn(batches, batches.saleUnits);
      }
      if (from < 6) {
        await m.addColumn(medicines, medicines.category);
        await m.addColumn(medicines, medicines.form);
        await m.addColumn(medicines, medicines.ingredients);
        await m.createTable(substances);
        await m.createTable(medicalInfo);
        // كلها «إن لم توجد»: تُنشأ مُشغّلات وفهارس الجداول الجديدة فقط.
        for (final stmt in buildSchemaStatements()) {
          await customStatement(stmt);
        }
        // جهاز مربوط تجاوز ما لم يعرفه من جهاز أحدث: يقرأ السحابة من أولها
        // مرة واحدة.
        await customStatement(
          "DELETE FROM app_settings WHERE key LIKE 'pull_cursor%'",
        );
      }
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
      // تصحيحات التكلفة والحذف تُقرأ من سجل التدقيق لكل سطر (record_marks).
      await customStatement(
        'CREATE INDEX IF NOT EXISTS ix_audit_entity '
        'ON audit_log(entity_id, action)',
      );
      for (final stmt in barcodeStatements) {
        await customStatement(stmt);
      }
      // معرّف الجهاز يُنشأ مرة واحدة ولا يتغير. يجب أن يوجد قبل أي
      // كتابة لأن مُشغّلات طابور المزامنة تعتمد عليه.
      await customStatement(
        "INSERT OR IGNORE INTO app_settings (key, value) VALUES ('device_id', ?)",
        [newId()],
      );
    },
  );

  Future<String> deviceId() async {
    final row = await (select(
      appSettings,
    )..where((t) => t.key.equals('device_id'))).getSingle();
    return row.value;
  }

  Future<String?> getSetting(String key) async {
    final row = await (select(
      appSettings,
    )..where((t) => t.key.equals(key))).getSingleOrNull();
    return row?.value;
  }

  Future<void> setSetting(String key, String value) => into(
    appSettings,
  ).insertOnConflictUpdate(AppSettingsCompanion.insert(key: key, value: value));

  /// فحص سلامة ملف قاعدة البيانات والعلاقات.
  Future<List<String>> integrityProblems() async {
    final problems = <String>[];
    final ic = await customSelect('PRAGMA integrity_check').get();
    for (final r in ic) {
      final v = r.data.values.first.toString();
      if (v != 'ok') problems.add(v);
    }
    final fk = await customSelect('PRAGMA foreign_key_check').get();
    for (final r in fk) {
      problems.add('foreign_key: ${r.data}');
    }
    return problems;
  }

  /// كمية تشغيلة محسوبة من الحركات.
  Future<int> batchQty(String batchId) async {
    final r = await customSelect(
      'SELECT qty FROM v_batch_stock WHERE batch_id = ?',
      variables: [Variable.withString(batchId)],
    ).getSingleOrNull();
    return r?.read<int>('qty') ?? 0;
  }

  /// كمية دواء (كل التشغيلات).
  Future<int> medicineQty(String medicineId) async {
    final r = await customSelect(
      'SELECT COALESCE(SUM(qty_delta), 0) AS q FROM stock_movements WHERE medicine_id = ?',
      variables: [Variable.withString(medicineId)],
    ).getSingle();
    return r.read<int>('q');
  }
}
