import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pharmaflow/auth/local_auth_gateway.dart';
import 'package:pharmaflow/core/errors.dart';
import 'package:pharmaflow/core/ids.dart';
import 'package:pharmaflow/core/money.dart';
import 'package:pharmaflow/core/session.dart';
import 'package:pharmaflow/data/backup/backup_service.dart';
import 'package:pharmaflow/data/db/connection.dart';
import 'package:pharmaflow/data/db/database.dart';
import 'package:pharmaflow/data/demo/demo_data.dart';
import 'package:pharmaflow/data/integrity.dart';
import 'package:pharmaflow/data/repo/sales_service.dart';

AppDatabase openFileDb(File f) =>
    AppDatabase(NativeDatabase(f, setup: configureConnection));

void main() {
  late Directory dir;
  late File dbFile;
  late AppDatabase db;
  late BackupService backups;
  late SessionContext ctx;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('pf-backup-');
    dbFile = File(p.join(dir.path, 'live.sqlite'));
    db = openFileDb(dbFile);
    ctx = SessionContext(
      userId: 'owner-1',
      deviceId: await db.deviceId(),
      role: 'owner',
    );
    await loadDemoData(db, ctx);
    backups = BackupService(backupsDir: Directory(p.join(dir.path, 'b')));
  });

  tearDown(() async {
    try {
      await db.close();
    } catch (_) {}
    await dir.delete(recursive: true);
  });

  Future<int> count(AppDatabase d, String table) async =>
      (await d.customSelect('SELECT COUNT(*) AS n FROM $table').getSingle())
          .read<int>('n');

  test('النسخة تطابق القاعدة وتُفحص بعد إنشائها', () async {
    final info = await backups.create(db);
    expect(await info.file.exists(), isTrue);
    expect(info.counts['sales_invoices'], 7);
    expect(info.counts['medicines'], 20);
    expect(info.counts['payments'], await count(db, 'payments'));
    expect(info.schemaVersion, db.schemaVersion);
    final again = await backups.inspect(info.file);
    expect(again.sha256, info.sha256);
    // لا ملفات مؤقتة متبقية.
    final names = (await backups.backupsDir.list().toList())
        .map((e) => p.basename(e.path))
        .toList();
    expect(names, hasLength(1));
  });

  test('ملف معدّل أو ناقص أو غريب يُرفض', () async {
    final info = await backups.create(db);
    final bytes = await info.file.readAsBytes();

    final tampered = File(p.join(dir.path, 'tampered.pfbak'));
    final t = List<int>.from(bytes);
    t[t.length - 40] ^= 0xFF;
    await tampered.writeAsBytes(t);
    await expectLater(
      backups.inspect(tampered),
      throwsA(isA<BackupException>()),
    );

    final truncated = File(p.join(dir.path, 'cut.pfbak'));
    await truncated.writeAsBytes(bytes.sublist(0, bytes.length ~/ 2));
    await expectLater(
      backups.inspect(truncated),
      throwsA(isA<BackupException>()),
    );

    final foreign = File(p.join(dir.path, 'photo.jpg'));
    await foreign.writeAsBytes(List.filled(500, 7));
    await expectLater(
      backups.inspect(foreign),
      throwsA(
        isA<BusinessException>().having(
          (e) => e.message,
          'm',
          contains('ليس نسخة احتياطية'),
        ),
      ),
    );
  });

  test('الاستعادة: ترجع البيانات، تحفظ القاعدة السابقة، وجهاز جديد', () async {
    final oldDevice = await db.deviceId();
    final info = await backups.create(db);
    // عمليات بعد النسخة (ستُستبدل بالاستعادة، والقاعدة السابقة تُحفظ).
    final med = (await db.select(db.medicines).get()).first;
    await SalesService(db).post(
      ctx,
      SaleRequest(
        id: newId(),
        lines: [
          SaleLineRequest(
            medicineId: med.id,
            qty: 1,
            unitPrice: Money(med.salePrice),
          ),
        ],
        method: 'cash',
      ),
    );
    expect(await count(db, 'sales_invoices'), 8);

    await backups.restore(backup: info.file, liveDb: db, liveFile: dbFile);
    db = openFileDb(dbFile);
    expect(await count(db, 'sales_invoices'), 7);
    expect(await db.integrityProblems(), isEmpty);
    expect(await db.deviceId(), isNot(oldDevice));
    expect(await db.getSetting('invoice_seq'), isNull);

    // القاعدة السابقة محفوظة بجانب الملف، ونسخة أمان قبل الاستعادة.
    final kept = dir
        .listSync()
        .where((f) => p.basename(f.path).startsWith('live.sqlite.replaced-'))
        .toList();
    expect(kept, isNotEmpty);
    final safety = (await backups.list()).where(
      (f) => p.basename(f.path).contains('before-restore'),
    );
    expect(safety, hasLength(1));
    final safetyInfo = await backups.inspect(safety.first);
    expect(safetyInfo.counts['sales_invoices'], 8);

    // البيع بعد الاستعادة يعمل برقم فاتورة بجهاز جديد.
    final ctx2 = SessionContext(
      userId: 'owner-1',
      deviceId: await db.deviceId(),
      role: 'owner',
    );
    final r = await SalesService(db).post(
      ctx2,
      SaleRequest(
        id: newId(),
        lines: [
          SaleLineRequest(
            medicineId: med.id,
            qty: 1,
            unitPrice: Money(med.salePrice),
          ),
        ],
        method: 'cash',
      ),
    );
    expect(r.invoiceNo, endsWith('-000001'));
  });

  test(
    'مسح البيانات: فارغ مع بقاء الحسابات، وبعده استيراد ودمج وتراجع',
    () async {
      final gw = LocalAuthGateway(db);
      await gw.createOwner(name: 'م', email: 'boss', password: 'secret1');
      await db.setSetting('import.medicines.abc', '1');
      await db.setSetting('price_policy', 'newFirst');
      final real = await backups.create(db);
      final device = await db.deviceId();
      final seq = await db.getSetting('invoice_seq');

      await expectLater(
        backups.clear(
          liveDb: db,
          liveFile: dbFile,
          ctx: ctx.withRole('cashier'),
        ),
        throwsA(isA<BusinessException>()),
      );
      expect(await count(db, 'medicines'), 20);

      final safety = await backups.clear(
        liveDb: db,
        liveFile: dbFile,
        ctx: ctx,
      );
      db = openFileDb(dbFile);
      for (final t in countedTables) {
        if (const {
          'app_settings',
          'audit_log',
          'expense_categories',
        }.contains(t)) {
          continue;
        }
        expect(await count(db, t), 0, reason: t);
      }
      expect(await count(db, 'expense_categories'), 6);
      expect(await db.integrityProblems(), isEmpty);
      expect((await checkIntegrity(db)).ok, isTrue);
      expect(await db.deviceId(), device);
      expect(await db.getSetting('invoice_seq'), seq);
      expect(await db.getSetting('price_policy'), 'newFirst');
      expect(await db.getSetting('import.medicines.abc'), isNull);
      await LocalAuthGateway(db).signIn('boss', 'secret1');

      // نسخة حقيقية بعد المسح ترجع كل بياناتها، والبيع بعدها يعمل.
      final info = await backups.inspect(real.file);
      await backups.merge(backup: real.file, liveDb: db, ctx: ctx);
      expect(await count(db, 'medicines'), 20);
      expect(
        await count(db, 'stock_movements'),
        info.counts['stock_movements'],
      );
      expect((await checkIntegrity(db)).ok, isTrue);
      final med = (await db.select(db.medicines).get()).first;
      await SalesService(db).post(
        ctx,
        SaleRequest(
          id: newId(),
          lines: [
            SaleLineRequest(
              medicineId: med.id,
              qty: 1,
              unitPrice: Money(med.salePrice),
            ),
          ],
          method: 'cash',
        ),
      );

      // والتراجع عن المسح.
      await backups.restore(backup: safety.file, liveDb: db, liveFile: dbFile);
      db = openFileDb(dbFile);
      expect(await count(db, 'medicines'), 20);
      expect(await count(db, 'sales_invoices'), 7);
    },
  );

  test('استعادة نسخة تالفة لا تلمس القاعدة الحالية', () async {
    final info = await backups.create(db);
    final bytes = await info.file.readAsBytes();
    final bad = File(p.join(dir.path, 'bad.pfbak'));
    await bad.writeAsBytes(bytes.sublist(0, bytes.length - 100));
    await expectLater(
      backups.restore(backup: bad, liveDb: db, liveFile: dbFile),
      throwsA(isA<BackupException>()),
    );
    // القاعدة ما زالت مفتوحة وسليمة وبنفس البيانات.
    expect(await count(db, 'sales_invoices'), 7);
    expect(
      dir.listSync().where((f) => p.basename(f.path).startsWith('restore-')),
      isEmpty,
    );
  });

  test('النسخة التلقائية مرة يوميًا وتحتفظ بآخر 7', () async {
    final first = await backups.autoBackupIfDue(db);
    expect(first, isNotNull);
    expect(await backups.autoBackupIfDue(db), isNull);
    for (var i = 0; i < 9; i++) {
      await db.setSetting('auto_backup_at', '0');
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      await backups.autoBackupIfDue(db);
    }
    final autos = (await backups.list()).where(
      (f) => p.basename(f.path).startsWith('pharmaflow-auto-'),
    );
    expect(autos, hasLength(7));
  });
}
