import 'package:flutter_test/flutter_test.dart';
import 'package:pharmaflow/core/dates.dart';
import 'package:pharmaflow/core/errors.dart';
import 'package:pharmaflow/core/money.dart';
import 'package:pharmaflow/data/demo/demo_data.dart';

import 'phase2_helpers.dart';

void main() {
  late Env env;
  setUp(() async => env = await Env.create());
  tearDown(() => env.db.close());

  test('تحميل البيانات التجريبية على قاعدة فارغة يعطي حسابات متسقة', () async {
    expect(await databaseHasBusinessData(env.db), isFalse);
    await loadDemoData(env.db, env.ctx);
    expect(await databaseHasBusinessData(env.db), isTrue);

    final db = env.db;
    expect((await db.select(db.medicines).get()).length, 20);
    expect((await db.select(db.suppliers).get()).length, 3);
    expect((await db.select(db.customers).get()).length, 3);
    expect((await db.select(db.purchaseInvoices).get()).length, 3);
    expect((await db.select(db.salesInvoices).get()).length, 7);

    // كل الأسماء التجارية بالإنجليزية.
    final names = (await db.select(db.medicines).get()).map((m) => m.tradeName);
    expect(names.every((n) => RegExp(r'^[A-Za-z]').hasMatch(n)), isTrue);

    // التنبيهات الثلاثة تظهر.
    final alerts = await env.meds.watchAlertCounts().first;
    expect(alerts.expired, greaterThan(0));
    expect(alerts.nearExpiry, greaterThan(0));
    expect(alerts.lowStock, greaterThan(0));
    expect(alerts.negative, 0);

    // مورد مدفوع كليًا رصيده صفر، والآخران عليهم رصيد.
    final sups = await env.suppliers.watchAll().first;
    final balances = sups.map((s) => s.balance.agorot).toList()..sort();
    expect(balances.first, 0);
    expect(balances.where((b) => b > 0).length, 2);

    // الصندوق: افتتاحي 20000 ناقص المدفوع نقدًا، ورصيده موجب.
    expect((await env.cashbox.watchCashBalance().first).isPositive, isTrue);
    // موظفان: سارة محتسب لها شهر 3500 ومصروف 3000 وسلفة 200.
    final emps = await env.employees.watchAll().first;
    expect(emps, hasLength(2));
    final sara = emps.firstWhere((x) => x.employee.name == 'سارة أحمد');
    expect(sara.balance, Money.parse('300'));
    final mohammad = emps.firstWhere((x) => x.employee.name == 'محمد خليل');
    final p = await env.employees.preview(mohammad.employee.id, todayLocal());
    expect(p.total, Money.parse('600')); // 3 أيام × 8 ساعات × 25
    expect((await env.db.select(env.db.expenses).get()).length, 3);

    // زبونان عليهما دين آجل.
    final custs = await env.customers.search('');
    expect(custs.where((c) => c.balance.agorot > 0).length, 2);

    // التشغيلة المنتهية لم يُصرف منها شيء (FEFO يتخطاها).
    final expired = await db
        .customSelect(
          "SELECT b.batch_no, v.qty FROM batches b JOIN v_batch_stock v ON v.batch_id = b.id "
          "WHERE b.batch_no = 'LOT1999'",
        )
        .getSingle();
    expect(expired.read<int>('qty'), 4);

    expect(await db.integrityProblems(), isEmpty);
  });

  test('ترفض التحميل إذا كان في التطبيق بيانات', () async {
    await env.medicine('Real item');
    await expectLater(
      loadDemoData(env.db, env.ctx),
      throwsA(isA<BusinessException>()),
    );
    expect((await env.db.select(env.db.medicines).get()).length, 1);
  });

  test('ترفض التحميل لغير المالك', () async {
    await expectLater(
      loadDemoData(env.db, env.cashier),
      throwsA(isA<BusinessException>()),
    );
    expect(await databaseHasBusinessData(env.db), isFalse);
  });
}
