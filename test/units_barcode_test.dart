import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pharmaflow/core/money.dart';
import 'package:pharmaflow/data/db/connection.dart';
import 'package:pharmaflow/data/db/database.dart';
import 'package:pharmaflow/data/repo/medicines_repo.dart';
import 'package:pharmaflow/ui/screens/barcode_scanner_screen.dart';
import 'package:sqlite3/sqlite3.dart';

import 'helpers.dart';

void main() {
  test('نوع الوحدة يُحفظ عند الإضافة والتعديل', () async {
    final db = memoryDb();
    final ctx = await localCtx(db);
    final repo = MedicinesRepo(db);
    final id = await repo.create(
      ctx,
      MedicineInput(
        tradeName: 'Ventolin',
        unit: 'بخاخ',
        barcode: '6291100000012',
        purchasePrice: Money(1000),
        salePrice: Money(1500),
      ),
    );
    expect((await repo.get(id)).unit, 'بخاخ');
    final m = await repo.get(id);
    await repo.update(
      ctx,
      id,
      m.rev,
      MedicineInput(
        tradeName: 'Ventolin',
        unit: 'قارورة',
        barcode: m.barcode,
        purchasePrice: Money(1000),
        salePrice: Money(1500),
      ),
    );
    expect((await repo.get(id)).unit, 'قارورة');
    expect((await repo.findByBarcode('6291100000012')).single.id, id);
    await db.close();
  });

  test(
    'قاعدة بيانات النسخة 1 تُرقّى وتُضاف خانة الوحدة دون فقد بيانات',
    () async {
      final dir = await Directory.systemTemp.createTemp('pf-mig');
      final f = File('${dir.path}/db.sqlite');
      var db = AppDatabase(NativeDatabase(f, setup: configureConnection));
      final ctx = await localCtx(db);
      final id = await addMedicine(db, ctx, name: 'قديم');
      await db.close();

      final raw = sqlite3.open(f.path);
      raw.execute('DROP INDEX IF EXISTS ix_medicines_unit');
      raw.execute('ALTER TABLE medicines DROP COLUMN unit');
      raw.execute('ALTER TABLE app_users DROP COLUMN permissions');
      raw.execute('ALTER TABLE medicines DROP COLUMN pack_units');
      raw.execute('ALTER TABLE medicines DROP COLUMN category');
      raw.execute('ALTER TABLE medicines DROP COLUMN price_set_at');
      raw.execute('ALTER TABLE batches DROP COLUMN sale_units');
      raw.execute('ALTER TABLE sales_invoice_lines DROP COLUMN sale_unit');
      raw.execute('ALTER TABLE sales_invoice_lines DROP COLUMN sale_unit_qty');
      raw.userVersion = 1;
      raw.close();

      db = AppDatabase(NativeDatabase(f, setup: configureConnection));
      final m = await MedicinesRepo(db).get(id);
      expect(m.tradeName, 'قديم');
      expect(m.unit, isNull);
      await db.close();
      await dir.delete(recursive: true);
    },
  );

  test('تنظيف قيمة الباركود الممسوحة', () {
    expect(normalizeScannedCode(' 6291100000012\n'), '6291100000012');
    expect(normalizeScannedCode('  '), isNull);
    expect(normalizeScannedCode(null), isNull);
  });
}
