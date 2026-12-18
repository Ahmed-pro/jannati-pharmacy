import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pharmaflow/data/db/connection.dart';
import 'package:pharmaflow/data/db/database.dart';
import 'package:sqlite3/sqlite3.dart' as s3;

import 'helpers.dart';

/// اختبارات سلامة البيانات على ملف حقيقي (كما على الهاتف).
void main() {
  late Directory dir;
  late File file;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('pf_');
    file = File('${dir.path}/$dbFileName');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test(
    'إعدادات الحماية مفعّلة: WAL + synchronous FULL + foreign keys',
    () async {
      final db = AppDatabase(openDatabaseFile(file));
      final jm = await db.customSelect('PRAGMA journal_mode').getSingle();
      final sync = await db.customSelect('PRAGMA synchronous').getSingle();
      final fk = await db.customSelect('PRAGMA foreign_keys').getSingle();
      expect(jm.data.values.first, 'wal');
      expect(sync.data.values.first, 2); // FULL
      expect(fk.data.values.first, 1);
      await db.close();
    },
  );

  test('البيانات ومعرّف الجهاز يبقيان بعد إغلاق التطبيق وإعادة فتحه', () async {
    var db = AppDatabase(openDatabaseFile(file));
    final ctx = await localCtx(db);
    final med = await addMedicine(db, ctx);
    final b = await addBatch(db, ctx, med);
    await addMovement(db, ctx, med, b, 'purchase', 7);
    await db.close();

    db = AppDatabase(openDatabaseFile(file));
    expect(await db.deviceId(), ctx.deviceId);
    expect(await db.batchQty(b), 7);
    expect(await outbox(db), hasLength(3));
    expect(await db.integrityProblems(), isEmpty);
    await db.close();
  });

  test('انقطاع مفاجئ أثناء معاملة: لا يُحفظ أي جزء منها', () async {
    var db = AppDatabase(openDatabaseFile(file));
    final ctx = await localCtx(db);
    final med = await addMedicine(db, ctx);
    await db.close();

    // محاكاة انقطاع الكهرباء: معاملة بدأت وكُتب جزء منها ثم أُغلق الاتصال
    // قبل COMMIT (دون إغلاق نظيف من التطبيق).
    final raw = s3.sqlite3.open(file.path);
    configureConnection(raw);
    raw.execute('BEGIN');
    raw.execute(
      "INSERT INTO batches (id, created_at, created_by, device_id, medicine_id, "
      "batch_no, expiry_date, unit_cost) VALUES "
      "('00000000-0000-7000-8000-00000000abcd', 1, 'u', ?, ?, 'X', '2099-01-01', 1)",
      [ctx.deviceId, med],
    );
    raw.close(); // بدون COMMIT

    db = AppDatabase(openDatabaseFile(file));
    expect(await db.select(db.batches).get(), isEmpty);
    expect(await outbox(db), hasLength(1)); // الصنف فقط
    expect(await db.integrityProblems(), isEmpty);
    await db.close();
  });
}
