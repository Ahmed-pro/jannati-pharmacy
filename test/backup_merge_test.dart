import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pharmaflow/auth/local_auth_gateway.dart';
import 'package:pharmaflow/core/ids.dart';
import 'package:pharmaflow/core/medical.dart';
import 'package:pharmaflow/core/money.dart';
import 'package:pharmaflow/core/session.dart';
import 'package:pharmaflow/core/units.dart';
import 'package:pharmaflow/data/backup/backup_merge.dart';
import 'package:pharmaflow/data/backup/backup_service.dart';
import 'package:pharmaflow/data/db/connection.dart';
import 'package:pharmaflow/data/db/database.dart';
import 'package:pharmaflow/data/db/schema_sql.dart';
import 'package:pharmaflow/data/integrity.dart';
import 'package:pharmaflow/data/repo/cashbox_service.dart';
import 'package:pharmaflow/data/repo/medical_repo.dart';
import 'package:pharmaflow/data/repo/medicines_repo.dart';
import 'package:pharmaflow/data/repo/sales_service.dart';
import 'package:pharmaflow/data/repo/stock_service.dart';
import 'package:sqlite3/sqlite3.dart';

import 'helpers.dart';

/// جوال: قاعدة بيانات وخدماتها.
class Phone {
  Phone(this.db, this.ctx, this.backups);
  final AppDatabase db;
  final SessionContext ctx;
  final BackupService backups;
  late final meds = MedicinesRepo(db);
  late final stock = StockService(db);
  late final sales = SalesService(db);
  late final cash = CashboxService(db);

  static Future<Phone> open(Directory dir, String name) async {
    final db = AppDatabase(
      NativeDatabase(
        File(p.join(dir.path, '$name.sqlite')),
        setup: configureConnection,
      ),
    );
    return Phone(
      db,
      SessionContext(
        userId: 'user-$name',
        deviceId: await db.deviceId(),
        role: 'owner',
      ),
      BackupService(backupsDir: Directory(p.join(dir.path, 'b-$name'))),
    );
  }

  Future<String> medicine(
    String name, {
    int qty = 0,
    String sale = '10',
    String? barcode,
    String? unit,
    List<SaleUnit> packs = const [],
  }) async {
    final id = await meds.create(
      ctx,
      MedicineInput(
        tradeName: name,
        barcode: barcode,
        unit: unit,
        packs: packs,
        purchasePrice: Money.parse('6'),
        salePrice: Money.parse(sale),
      ),
    );
    if (qty > 0) {
      await stock.addOpeningStock(
        ctx,
        medicineId: id,
        batchNo: 'B',
        expiryInput: '12/2099',
        qty: qty,
        unitCost: Money.parse('6'),
      );
    }
    return id;
  }

  Future<SaleResult> sell(String med, int qty, {String price = '10'}) =>
      sales.post(
        ctx,
        SaleRequest(
          id: newId(),
          method: 'cash',
          lines: [
            SaleLineRequest(
              medicineId: med,
              qty: qty,
              unitPrice: Money.parse(price),
            ),
          ],
        ),
      );

  Future<void> price(String med, String sale) async {
    final m = await meds.get(med);
    await meds.update(
      ctx,
      med,
      m.rev,
      MedicineInput(
        tradeName: m.tradeName,
        barcode: m.barcode,
        unit: m.unit,
        purchasePrice: Money(m.purchasePrice),
        salePrice: Money.parse(sale),
      ),
    );
  }

  Future<void> opening(String amount) => cash.recordCashOperation(
    ctx,
    kind: 'opening',
    amount: Money.parse(amount),
  );

  Future<int> qty(String med) async => (await meds.stockOf(med)).totalQty;
  Future<int> count(String table) async =>
      (await db.customSelect('SELECT COUNT(*) AS n FROM $table').getSingle())
          .read<int>('n');
  Future<File> backup() async => (await backups.create(db)).file;
  Future<MergeResult> merge(File f) async {
    final device = await db.deviceId();
    final r = await backups.merge(backup: f, liveDb: db, ctx: ctx);
    expect((await checkIntegrity(db)).problems, isEmpty);
    expect(await db.deviceId(), device);
    return r;
  }
}

void main() {
  late Directory dir;
  late Phone a;
  late Phone b;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('pf-merge-');
    a = await Phone.open(dir, 'a');
    b = await Phone.open(dir, 'b');
  });
  tearDown(() async {
    await a.db.close();
    await b.db.close();
    await dir.delete(recursive: true);
  });
  Future<void> tick() => Future<void>.delayed(const Duration(milliseconds: 5));

  test('نسخة قديمة لا تمحو الجديد ولا تكرر الكمية', () async {
    final id = await a.medicine('Panadol', qty: 10);
    await a.sell(id, 2);
    final old = await a.backup();
    await tick();
    await a.sell(id, 3);
    await a.price(id, '12');
    final extra = await a.medicine('Brufen', qty: 4);

    for (var i = 0; i < 2; i++) {
      final r = await a.merge(old);
      expect(r.nothingNew, isTrue);
      expect(await a.qty(id), 5);
      expect(await a.qty(extra), 4);
      expect((await a.meds.get(id)).salePrice, 1200);
      expect(await a.count('sales_invoices'), 2);
    }
    // نسخة للتراجع قبل كل تحديث.
    expect(
      (await a.backups.list()).where((f) => f.path.contains('before-merge')),
      isNotEmpty,
    );
  });

  test('جوال جديد يأخذ كل شيء، ثم يرجع الجديد منه للأول', () async {
    final id = await a.medicine('Panadol', qty: 10);
    await a.opening('100');
    await a.sell(id, 2);
    await b.merge(await a.backup());
    expect(await b.qty(id), 8);
    expect((await cashBalance(b.db)).agorot, 12000);

    await tick();
    final sale = await b.sell(id, 3);
    await b.sell(id, 1);
    await b.sales.voidInvoice(b.ctx, sale.invoiceId, 'خطأ');
    await b.price(id, '11');
    final fresh = await b.medicine('Brufen', qty: 7);
    await a.sell(id, 1); // والأول باع في نفس الوقت

    final r = await a.merge(await b.backup());
    expect(r.added['sales_invoices'], 2);
    expect(r.updated, 1);
    expect((r.keptQty, r.keptCash, r.negativeBatches), (0, false, 0));
    expect(await a.qty(id), 6); // 10 − 2 − 1 − 1
    expect(await a.qty(fresh), 7);
    expect((await a.meds.get(id)).salePrice, 1100);
    expect((await cashBalance(a.db)).agorot, 10000 + 2000 + 1000 + 1000);
    expect((await a.merge(await b.backup())).nothingNew, isTrue);
    // والبيع والتعديل بعد الدمج يعملان.
    await a.sell(id, 1, price: '11');
    await a.price(id, '13');
  });

  test(
    'نفس الدواء مسجل على الجهازين: فواتيره تُضاف وكميته لا تتضاعف',
    () async {
      final mine = await a.medicine('Panadol  Extra', qty: 10, barcode: '111');
      await a.opening('50');
      await tick();
      final theirs = await b.medicine('panadol extra', qty: 10, sale: '15');
      await b.opening('70');
      await b.sell(theirs, 3, price: '15');

      var r = await a.merge(await b.backup());
      expect((r.keptQty, r.keptCash), (1, true));
      expect(await a.count('medicines'), 1);
      expect(await a.qty(mine), 10);
      expect((await a.meds.get(mine)).salePrice, 1500);
      expect((await a.meds.get(mine)).barcode, '111');
      expect(await a.count('sales_invoices'), 1);
      expect((await cashBalance(a.db)).agorot, 5000);

      // ومرة ثانية بعد بيع جديد هناك، ولو تغيّر الاسم هنا.
      await a.db.customStatement(
        "UPDATE medicines SET trade_name = 'X', rev = rev + 1",
      );
      await b.sell(theirs, 2, price: '15');
      r = await a.merge(await b.backup());
      expect(await a.count('medicines'), 1);
      expect(await a.count('sales_invoices'), 2);
      expect(await a.qty(mine), 10);
      expect((await cashBalance(a.db)).agorot, 5000);

      // والعكس: الثاني يبقى بكميته.
      await b.merge(await a.backup());
      expect(await b.qty(theirs), 5);
      expect((await cashBalance(b.db)).agorot, 7000 + 7500);
    },
  );

  test('دواء بلا كمية هنا يأخذ كمية النسخة ووحداتها', () async {
    final theirs = await a.medicine(
      'Nexium',
      qty: 60,
      unit: 'حبة',
      packs: const [SaleUnit(name: 'علبة', factor: 20, price: Money(5000))],
    );
    await tick();
    final mine = await b.medicine('Nexium', unit: 'علبة');
    await b.merge(await a.backup());
    expect(await b.qty(mine), 60);
    expect((await b.meds.get(mine)).saleUnits.last.factor, 20);
    expect(await a.qty(theirs), 60);
  });

  test('باركود مختلف أو باركود مأخوذ: لا خلط بين دواءين', () async {
    await a.medicine('Same', barcode: '1');
    await b.medicine('Same', barcode: '2');
    await b.merge(await a.backup());
    expect(await b.count('medicines'), 2);
  });

  test('حسابات الموظفين الناقصة تُضاف وكلمة مرور هذا الجهاز تبقى', () async {
    final ga = LocalAuthGateway(a.db);
    final gb = LocalAuthGateway(b.db);
    await ga.createOwner(name: 'م', email: 'boss', password: 'secret1');
    await ga.addMember(
      name: 'علي',
      login: 'ali',
      password: 'pass123',
      role: 'cashier',
      permissions: 'sell',
    );
    await gb.createOwner(name: 'م', email: 'other', password: 'secret2');
    await b.merge(await a.backup());
    expect((await gb.listMembers()).map((m) => m.email), ['other', 'ali']);
    await gb.signIn('ali', 'pass123');
    await gb.signIn('other', 'secret2');
  });

  test('المعلومات الطبية: نفس المادة على الجهازين تصير واحدة', () async {
    // كل جهاز كتب نفس المادة برقم مختلف. a كتب معلومة معتمدة وb كتب غيرها.
    final (ra, rb) = (MedicalRepo(a.db), MedicalRepo(b.db));
    final sa = await ra.saveSubstance(a.ctx, name: 'Alpha');
    final sb = await rb.saveSubstance(b.ctx, name: 'alpha');
    final med = await a.medicine('Alphadol', qty: 3);
    await a.meds.classify(
      a.ctx,
      med,
      form: DrugForm.tablet,
      ingredients: [Ingredient(sa, amount: 500, unit: 'mg')],
    );
    const input = MedicalInput(value: 'caution', source: 'نشرة');
    await ra.saveFact(
      a.ctx,
      MedicalSubject.substance(sa),
      Topic.lactation,
      input,
    );
    await ra.approve(a.ctx, await ra.all(), pharmacist: 'د. تجربة');
    await rb.saveFact(
      b.ctx,
      MedicalSubject.substance(sb),
      Topic.elderly,
      input,
    );

    await b.merge(await a.backup());
    expect(await rb.substances(), hasLength(1));
    final m = await b.meds.get(med);
    expect(m.ingredientList.single.strength, '500 ملغ');
    final index = await rb.index();
    expect(index.composition(m), contains('500 ملغ'));
    // المعتمدة تبقى معتمدة، والمسودة تبقى مسودة.
    expect(index.topic(m, Topic.lactation).value?.code, 'caution');
    expect(index.topic(m, Topic.elderly).value, isNull);
    expect(await rb.all(), hasLength(2));
    await b.merge(await a.backup());
    expect(await rb.all(), hasLength(2));
  });

  test('نسخة من إصدار قديم (جداول 4) تُقرأ', () async {
    final id = await a.medicine('Old', qty: 5);
    final snap = File(p.join(dir.path, 'v4.sqlite'));
    await a.db.customStatement('VACUUM INTO ?', [snap.path]);
    final d = sqlite3.open(snap.path);
    undoSchema6.forEach(d.execute);
    d
      ..execute('ALTER TABLE medicines DROP COLUMN price_set_at')
      ..execute('ALTER TABLE batches DROP COLUMN sale_units')
      ..userVersion = 4;
    final counts = {
      for (final t in countedTables)
        if (!newRulesTables.contains(t))
          t: d.select('SELECT COUNT(*) AS n FROM "$t"').first['n'],
    };
    d.close();
    final bytes = await snap.readAsBytes();
    final file = File(p.join(dir.path, 'v4.pfbak'));
    await file.writeAsBytes([
      ...utf8.encode('$backupMagic\n'),
      ...utf8.encode(
        '${jsonEncode({'created_at': 1, 'schema_version': 4, 'sha256': sha256.convert(bytes).toString(), 'size': bytes.length, 'counts': counts})}\n',
      ),
      ...gzip.encode(bytes),
    ]);
    await b.merge(file);
    expect(await b.qty(id), 5);
  });
}
