import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:pharmaflow/core/ids.dart';
import 'package:pharmaflow/core/session.dart';
import 'package:pharmaflow/data/db/database.dart';
import 'package:sqlite3/sqlite3.dart' show SqliteException;

import 'helpers.dart';

Matcher throwsDb(String code) => throwsA(
  isA<SqliteException>().having((e) => e.message, 'message', contains(code)),
);

Matcher get throwsConstraint => throwsA(isA<SqliteException>());

void main() {
  late AppDatabase db;
  setUp(() => db = memoryDb());
  tearDown(() => db.close());

  test(
    'إنشاء القاعدة: معرّف جهاز ثابت، تصنيفات افتراضية، لا مشاكل سلامة',
    () async {
      final id1 = await db.deviceId();
      expect(id1.length, 36);
      expect(await db.deviceId(), id1);
      final cats = await db.select(db.expenseCategories).get();
      expect(cats.map((c) => c.name), contains('إيجار'));
      expect(cats.length, 6);
      // البيانات المرجعية لا تدخل طابور المزامنة
      expect(await outbox(db), isEmpty);
      expect(await db.integrityProblems(), isEmpty);
    },
  );

  test('فرض العلاقات (Foreign Keys)', () async {
    final ctx = await localCtx(db);
    expect(() => addBatch(db, ctx, newId()), throwsConstraint);
  });

  group('السجلات المالية والمخزنية ثابتة', () {
    test('منع تعديل أو حذف حركة مخزون', () async {
      final ctx = await localCtx(db);
      final med = await addMedicine(db, ctx);
      final b = await addBatch(db, ctx, med);
      final mv = await addMovement(db, ctx, med, b, 'purchase', 10);
      expect(
        () => db.customStatement(
          'UPDATE stock_movements SET qty_delta = 100 WHERE id = ?',
          [mv],
        ),
        throwsDb('IMMUTABLE_RECORD'),
      );
      expect(
        () => db.customStatement('DELETE FROM stock_movements WHERE id = ?', [
          mv,
        ]),
        throwsDb('IMMUTABLE_RECORD'),
      );
      expect(await db.batchQty(b), 10);
    });

    test('منع تعديل أو حذف دفعة', () async {
      final ctx = await localCtx(db);
      final p = newId();
      await db
          .into(db.payments)
          .insert(
            PaymentsCompanion.insert(
              id: p,
              createdAt: ts(),
              createdBy: ctx.userId,
              deviceId: ctx.deviceId,
              direction: 'in',
              method: 'cash',
              amount: 5000,
              partyType: 'none',
              purpose: 'opening_balance',
            ),
          );
      expect(
        () => db.customStatement(
          'UPDATE payments SET amount = 1 WHERE id = ?',
          [p],
        ),
        throwsDb('IMMUTABLE_RECORD'),
      );
      expect(
        () => db.customStatement('DELETE FROM payments'),
        throwsDb('IMMUTABLE_RECORD'),
      );
    });

    test('سجل التدقيق غير قابل للحذف', () async {
      final ctx = await localCtx(db);
      await db.customStatement(
        'INSERT INTO audit_log (id, created_at, created_by, device_id, action) '
        'VALUES (?, 1, ?, ?, ?)',
        [newId(), ctx.userId, ctx.deviceId, 'login'],
      );
      expect(
        () => db.customStatement('DELETE FROM audit_log'),
        throwsDb('IMMUTABLE_RECORD'),
      );
    });
  });

  group('قيود المخزون', () {
    test('الكمية = مجموع الحركات، ومنع الرصيد السالب', () async {
      final ctx = await localCtx(db);
      final med = await addMedicine(db, ctx);
      final b = await addBatch(db, ctx, med);
      await addMovement(db, ctx, med, b, 'purchase', 5);
      await addMovement(db, ctx, med, b, 'sale', -3);
      expect(await db.batchQty(b), 2);
      expect(
        () => addMovement(db, ctx, med, b, 'sale', -3),
        throwsDb('INSUFFICIENT_STOCK'),
      );
      expect(await db.batchQty(b), 2);
      expect(await db.medicineQty(med), 2);
    });

    test('إشارة الكمية يجب أن تطابق نوع الحركة', () async {
      final ctx = await localCtx(db);
      final med = await addMedicine(db, ctx);
      final b = await addBatch(db, ctx, med);
      expect(
        () => addMovement(db, ctx, med, b, 'purchase', -1),
        throwsConstraint,
      );
      expect(
        () => addMovement(db, ctx, med, b, 'unknown', 1),
        throwsConstraint,
      );
    });

    test('منع بيع تشغيلة منتهية الصلاحية', () async {
      final ctx = await localCtx(db);
      final med = await addMedicine(db, ctx);
      final b = await addBatch(db, ctx, med, expiry: '2020-01-01');
      await addMovement(db, ctx, med, b, 'opening', 5);
      expect(
        () => addMovement(db, ctx, med, b, 'sale', -1),
        throwsDb('EXPIRED_BATCH'),
      );
      // الإتلاف مسموح
      await addMovement(db, ctx, med, b, 'damage', -5);
      expect(await db.batchQty(b), 0);
    });

    test('الحركة يجب أن تطابق دواء التشغيلة', () async {
      final ctx = await localCtx(db);
      final m1 = await addMedicine(db, ctx);
      final m2 = await addMedicine(db, ctx, name: 'أموكسيسيلين');
      final b = await addBatch(db, ctx, m1);
      expect(
        () => addMovement(db, ctx, m2, b, 'purchase', 1),
        throwsDb('BATCH_MEDICINE_MISMATCH'),
      );
    });

    test('العكس يجب أن يكون مطابقًا تمامًا ولمرة واحدة', () async {
      final ctx = await localCtx(db);
      final med = await addMedicine(db, ctx);
      final b = await addBatch(db, ctx, med);
      final mv = await addMovement(db, ctx, med, b, 'purchase', 10);
      expect(
        () => addMovement(db, ctx, med, b, 'reversal', -9, reverses: mv),
        throwsDb('REVERSAL_MISMATCH'),
      );
      await addMovement(db, ctx, med, b, 'reversal', -10, reverses: mv);
      expect(await db.batchQty(b), 0);
      expect(
        () => addMovement(db, ctx, med, b, 'reversal', -10, reverses: mv),
        throwsConstraint,
      );
    });

    test(
      'العمليات الواردة من جهاز آخر تُقبل دائمًا (لا ضياع لأي حركة)',
      () async {
        final ctx = await localCtx(db);
        final med = await addMedicine(db, ctx);
        final b = await addBatch(db, ctx, med);
        final remote = ctx.copyWithDevice('other-device');
        await addMovement(db, remote, med, b, 'sale', -2);
        expect(await db.batchQty(b), -2); // يظهر كتنبيه يحتاج تسوية
      },
    );
  });

  group('البيانات الأساسية', () {
    test('منع الحذف (الأرشفة فقط)', () async {
      final ctx = await localCtx(db);
      final med = await addMedicine(db, ctx);
      expect(
        () => db.customStatement('DELETE FROM medicines WHERE id = ?', [med]),
        throwsDb('ARCHIVE_INSTEAD_OF_DELETE'),
      );
    });

    test('كل تعديل محلي يجب أن يرفع rev بمقدار 1', () async {
      final ctx = await localCtx(db);
      final med = await addMedicine(db, ctx);
      expect(
        () => db.customStatement(
          'UPDATE medicines SET sale_price = 2000 WHERE id = ?',
          [med],
        ),
        throwsDb('REV_MUST_INCREMENT'),
      );
      await db.customStatement(
        'UPDATE medicines SET sale_price = 2000, rev = rev + 1 WHERE id = ?',
        [med],
      );
      expect(
        () => db.customStatement(
          'UPDATE medicines SET rev = rev + 5 WHERE id = ?',
          [med],
        ),
        throwsDb('REV_MUST_INCREMENT'),
      );
    });

    test('الباركود فريد بين الأصناف غير المؤرشفة', () async {
      final ctx = await localCtx(db);
      await addMedicine(db, ctx, barcode: '729000');
      expect(() => addMedicine(db, ctx, barcode: '729000'), throwsConstraint);
    });
  });

  group('قيود الفواتير والدفعات', () {
    Future<void> invoice(
      String method,
      int sub,
      int disc,
      int total, {
      String? customer,
    }) async {
      final ctx = await localCtx(db);
      await db
          .into(db.salesInvoices)
          .insert(
            SalesInvoicesCompanion.insert(
              id: newId(),
              createdAt: ts(),
              createdBy: ctx.userId,
              deviceId: ctx.deviceId,
              invoiceNo: newId(),
              customerId: Value(customer),
              subtotal: sub,
              discount: Value(disc),
              total: total,
              paymentMethod: method,
            ),
          );
    }

    test('الإجمالي = المجموع − الخصم', () async {
      await invoice('cash', 1000, 100, 900);
      expect(() => invoice('cash', 1000, 100, 1000), throwsConstraint);
      expect(() => invoice('cash', 1000, 1100, -100), throwsConstraint);
    });

    test('البيع الآجل يتطلب زبونًا', () async {
      expect(() => invoice('credit', 1000, 0, 1000), throwsConstraint);
    });

    test('الدفع الإلكتروني يتطلب تأكيد المستخدم', () async {
      final ctx = await localCtx(db);
      Future<void> pay(String method, {int? confirmedAt}) => db
          .into(db.payments)
          .insert(
            PaymentsCompanion.insert(
              id: newId(),
              createdAt: ts(),
              createdBy: ctx.userId,
              deviceId: ctx.deviceId,
              direction: 'in',
              method: method,
              amount: 100,
              partyType: 'none',
              purpose: 'sale',
              confirmedAt: Value(confirmedAt),
            ),
          );
      expect(() => pay('palpay'), throwsConstraint);
      await pay('palpay', confirmedAt: ts());
      await pay('cash');
    });

    test('الدفعة العكسية: نفس المبلغ والطريقة، اتجاه معاكس', () async {
      final ctx = await localCtx(db);
      final orig = newId();
      PaymentsCompanion p(String id, String dir, int amount, {String? rev}) =>
          PaymentsCompanion.insert(
            id: id,
            createdAt: ts(),
            createdBy: ctx.userId,
            deviceId: ctx.deviceId,
            direction: dir,
            method: 'cash',
            amount: amount,
            partyType: 'none',
            purpose: rev == null ? 'sale' : 'reversal',
            reversesId: Value(rev),
          );
      await db.into(db.payments).insert(p(orig, 'in', 500));
      expect(
        () => db.into(db.payments).insert(p(newId(), 'in', 500, rev: orig)),
        throwsDb('REVERSAL_MISMATCH'),
      );
      expect(
        () => db.into(db.payments).insert(p(newId(), 'out', 400, rev: orig)),
        throwsDb('REVERSAL_MISMATCH'),
      );
      await db.into(db.payments).insert(p(newId(), 'out', 500, rev: orig));
    });
  });

  group('طابور المزامنة يُملأ تلقائيًا', () {
    test('كل سجل محلي يدخل الطابور ضمن نفس المعاملة', () async {
      final ctx = await localCtx(db);
      final med = await addMedicine(db, ctx);
      final b = await addBatch(db, ctx, med);
      final mv = await addMovement(db, ctx, med, b, 'purchase', 3);
      final q = await outbox(db);
      expect(q.map((e) => '${e.entityTable}:${e.entityId}:${e.rev}'), [
        'medicines:$med:1',
        'batches:$b:0',
        'stock_movements:$mv:0',
      ]);
      expect(q.every((e) => e.status == 'pending'), isTrue);
    });

    test('تعديل الصنف يضيف نسخة جديدة للطابور', () async {
      final ctx = await localCtx(db);
      final med = await addMedicine(db, ctx);
      await db.customStatement(
        'UPDATE medicines SET sale_price = 1, rev = 2 WHERE id = ?',
        [med],
      );
      expect((await outbox(db)).map((e) => e.rev), [1, 2]);
    });

    test('السجلات الواردة من أجهزة أخرى لا تدخل الطابور', () async {
      final ctx = await localCtx(db);
      final med = await addMedicine(db, ctx.copyWithDevice('other'));
      expect(await outbox(db), isEmpty);
      await addBatch(db, ctx.copyWithDevice('other'), med);
      expect(await outbox(db), isEmpty);
    });

    test(
      'فشل المعاملة يلغي السجل وإدخال الطابور معًا (لا نصف عملية)',
      () async {
        final ctx = await localCtx(db);
        final med = await addMedicine(db, ctx);
        final before = (await outbox(db)).length;
        await expectLater(
          db.transaction(() async {
            final b = await addBatch(db, ctx, med);
            await addMovement(db, ctx, med, b, 'purchase', 10);
            await addMovement(db, ctx, med, b, 'sale', -50); // يفشل
          }),
          throwsDb('INSUFFICIENT_STOCK'),
        );
        expect((await outbox(db)).length, before);
        expect(await db.select(db.batches).get(), isEmpty);
        expect(await db.select(db.stockMovements).get(), isEmpty);
      },
    );
  });
}
