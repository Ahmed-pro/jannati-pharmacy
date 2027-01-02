import 'package:flutter_test/flutter_test.dart';
import 'package:pharmaflow/core/dates.dart';
import 'package:pharmaflow/core/errors.dart';
import 'package:pharmaflow/core/ids.dart';
import 'package:pharmaflow/core/money.dart';
import 'package:pharmaflow/data/db/database.dart';
import 'package:pharmaflow/data/repo/customers_repo.dart';
import 'package:pharmaflow/data/repo/employees_service.dart';
import 'package:pharmaflow/data/repo/sales_service.dart' show dayRangeMs;

import 'helpers.dart';
import 'phase2_helpers.dart';

Matcher bizError(String text) => throwsA(
  isA<BusinessException>().having((e) => e.message, 'message', contains(text)),
);

Money m(String s) => Money.parse(s);

int at(int y, int mo, int d, [int h = 0, int mi = 0]) =>
    DateTime(y, mo, d, h, mi).millisecondsSinceEpoch;

void main() {
  late Env e;
  setUp(() async => e = await Env.create());
  tearDown(() => e.db.close());

  /// زبون عليه فاتورة آجلة بقيمة 100.
  Future<(String, String, String)> creditCustomer() async {
    final c = await e.customers.create(
      e.ctx,
      const CustomerInput(name: 'أبو سامي'),
    );
    final med = await e.medicine('بنادول', sale: '25', cost: '15');
    await e.opening(med, 10);
    final inv = await e.sales.post(
      e.ctx,
      e.sale(newId(), [(med, 4, '25')], method: 'credit', customerId: c),
    );
    return (c, med, inv.invoiceId);
  }

  group('الديون والتحصيل', () {
    test(
      'تحصيل جزئي ثم كامل، كل دفعة سجل مستقل، وكشف حساب برصيد جارٍ',
      () async {
        final (c, _, _) = await creditCustomer();
        expect(await e.customers.balance(c), m('100'));
        await e.fundCash('0.01');
        await e.customers.recordCollection(
          e.ctx,
          id: newId(),
          customerId: c,
          amount: m('30'),
          method: 'cash',
        );
        await e.customers.recordCollection(
          e.ctx,
          id: newId(),
          customerId: c,
          amount: m('45.50'),
          method: 'palpay',
          electronicConfirmed: true,
        );
        expect(await e.customers.balance(c), m('24.50'));
        await expectLater(
          () => e.customers.recordCollection(
            e.ctx,
            id: newId(),
            customerId: c,
            amount: m('24.51'),
            method: 'cash',
          ),
          bizError('أكبر من الدين المتبقي'),
        );
        await e.customers.recordCollection(
          e.ctx,
          id: newId(),
          customerId: c,
          amount: m('24.50'),
          method: 'cash',
        );
        expect(await e.customers.balance(c), Money.zero());
        final st = await e.customers.statement(c);
        expect(st.map((x) => x.balance.toPlainString()), [
          '100.00',
          '70.00',
          '24.50',
          '0.00',
        ]);
        // النقدي فقط يدخل الصندوق.
        expect(await e.cashBalance(), m('54.51'));
        expect(await e.electronicBalance(), m('45.50'));
        await expectLater(
          () => e.customers.recordCollection(
            e.ctx,
            id: newId(),
            customerId: c,
            amount: m('1'),
            method: 'cash',
          ),
          bizError('لا يوجد دين'),
        );
      },
    );

    test(
      'الإلكتروني يحتاج تأكيد الإشعار، والضغط المزدوج لا يكرر الدفعة',
      () async {
        final (c, _, _) = await creditCustomer();
        await expectLater(
          () => e.customers.recordCollection(
            e.ctx,
            id: newId(),
            customerId: c,
            amount: m('10'),
            method: 'jawwal_pay',
          ),
          bizError('وصلني الإشعار'),
        );
        final id = newId();
        for (var i = 0; i < 2; i++) {
          await e.customers.recordCollection(
            e.ctx,
            id: id,
            customerId: c,
            amount: m('10'),
            method: 'jawwal_pay',
            electronicConfirmed: true,
          );
        }
        expect(await e.customers.balance(c), m('90'));
        final pays = await (e.db.select(
          e.db.payments,
        )..where((t) => t.purpose.equals('debt_collection'))).get();
        expect(pays, hasLength(1));
        expect(pays.single.confirmedAt, isNotNull);
      },
    );

    test(
      'عكس التحصيل يعيد الدين والأصل يبقى؛ الكاشير يحصّل ولا يعكس',
      () async {
        final (c, _, _) = await creditCustomer();
        final pid = await e.customers.recordCollection(
          e.cashier,
          id: newId(),
          customerId: c,
          amount: m('40'),
          method: 'cash',
        );
        await expectLater(
          () => e.customers.reverseCollection(e.cashier, pid, 'خطأ'),
          throwsA(isA<BusinessException>()),
        );
        await e.customers.reverseCollection(
          e.ctx,
          pid,
          'سُجلت على الزبون الخطأ',
        );
        expect(await e.customers.balance(c), m('100'));
        expect(await e.cashBalance(), Money.zero());
        await expectLater(
          () => e.customers.reverseCollection(e.ctx, pid, 'مرة ثانية'),
          bizError('محذوفة مسبقًا'),
        );
        // المحذوفة تبقى ظاهرة بعلامتها ولا تدخل في الرصيد الجاري.
        final st = await e.customers.statement(c);
        expect(st.map((x) => (x.kind, x.removed)), [
          ('invoice', false),
          ('collection', true),
        ]);
        expect(st.last.balance, m('100'));
        expect(await e.db.select(e.db.payments).get(), hasLength(2));
        // ولا يظهر الدخول ولا الرجوع في حركات الصندوق.
        final day = dayRangeMs(DateTime.now());
        expect(
          await e.cashbox.watchCashMovements(day.$1, day.$2).first,
          isEmpty,
        );
        final sum = await e.cashbox.summary(day.$1, day.$2);
        expect((sum.cashIn, sum.cashOut), (Money.zero(), Money.zero()));
        expect(sum.collectionsCash, Money.zero());
      },
    );

    test('لا يُلغى فاتورة آجلة دفع الزبون منها قبل عكس التحصيل', () async {
      final (c, med, inv) = await creditCustomer();
      final pid = await e.customers.recordCollection(
        e.ctx,
        id: newId(),
        customerId: c,
        amount: m('30'),
        method: 'cash',
      );
      await expectLater(
        () => e.sales.voidInvoice(e.ctx, inv, 'خطأ'),
        bizError('احذف دفعته أولًا'),
      );
      expect(await e.db.select(e.db.salesInvoiceVoids).get(), isEmpty);
      await e.customers.reverseCollection(e.ctx, pid, 'إرجاع المبلغ للزبون');
      await e.sales.voidInvoice(e.ctx, inv, 'خطأ');
      expect(await e.customers.balance(c), Money.zero());
      expect((await e.meds.stockOf(med)).sellableQty, 10);
    });

    test('إجمالي الديون وقائمة المدينين', () async {
      final (c, med, _) = await creditCustomer();
      final c2 = await e.customers.create(
        e.ctx,
        const CustomerInput(name: 'أم علي'),
      );
      await e.sales.post(
        e.ctx,
        e.sale(newId(), [(med, 1, '25')], method: 'credit', customerId: c2),
      );
      await e.customers.create(e.ctx, const CustomerInput(name: 'بلا دين'));
      final (total, n) = await e.customers.watchTotalDebts().first;
      expect(total, m('125'));
      expect(n, 2);
      final debtors = await e.customers.watchAll(onlyWithDebt: true).first;
      expect(debtors.map((x) => x.customer.id), [c, c2]);
      await expectLater(
        () async => e.customers.setArchived(
          e.ctx,
          c,
          (await e.customers.get(c)).rev,
          true,
        ),
        bizError('عليه دين'),
      );
    });
  });

  group('الصندوق', () {
    test('افتتاحي مرة واحدة، إيداع، سحب بسبب ولا يتجاوز الرصيد', () async {
      await e.cashbox.recordCashOperation(
        e.ctx,
        kind: 'opening',
        amount: m('500'),
      );
      await expectLater(
        () => e.cashbox.recordCashOperation(
          e.ctx,
          kind: 'opening',
          amount: m('1'),
        ),
        bizError('مسجل مسبقًا'),
      );
      await e.cashbox.recordCashOperation(
        e.ctx,
        kind: 'deposit',
        amount: m('100.25'),
      );
      await expectLater(
        () => e.cashbox.recordCashOperation(
          e.ctx,
          kind: 'withdrawal',
          amount: m('10'),
        ),
        bizError('سبب السحب'),
      );
      await expectLater(
        () => e.cashbox.recordCashOperation(
          e.ctx,
          kind: 'withdrawal',
          amount: m('600.26'),
          note: 'إيداع بنكي',
        ),
        bizError('لا يكفي'),
      );
      await e.cashbox.recordCashOperation(
        e.ctx,
        kind: 'withdrawal',
        amount: m('600.25'),
        note: 'إيداع بنكي',
      );
      expect(await e.cashbox.watchCashBalance().first, Money.zero());
      await expectLater(
        () => e.cashbox.recordCashOperation(
          e.pharmacist,
          kind: 'deposit',
          amount: m('1'),
        ),
        throwsA(isA<BusinessException>()),
      );
    });

    test('حذف حركة صندوق مسجلة بالخطأ، والافتتاحي يُسجل من جديد', () async {
      final opening = await e.cashbox.recordCashOperation(
        e.ctx,
        kind: 'opening',
        amount: m('5000'),
      );
      await e.cashbox.removeCashOperation(e.ctx, opening, 'مبلغ خاطئ');
      expect(await e.cashBalance(), Money.zero());
      expect(await e.cashbox.hasOpeningBalance(), isFalse);
      await e.cashbox.recordCashOperation(
        e.ctx,
        kind: 'opening',
        amount: m('500'),
      );
      final out = await e.cashbox.recordCashOperation(
        e.ctx,
        kind: 'withdrawal',
        amount: m('200'),
        note: 'سحب شخصي',
      );
      await expectLater(
        () => e.cashbox.removeCashOperation(e.pharmacist, out, 'خطأ'),
        throwsA(isA<BusinessException>()),
      );
      await e.cashbox.removeCashOperation(e.ctx, out, 'خطأ');
      await expectLater(
        () => e.cashbox.removeCashOperation(e.ctx, out, 'ثانية'),
        bizError('محذوفة مسبقًا'),
      );
      expect(await e.cashBalance(), m('500'));
      final day = dayRangeMs(DateTime.now());
      final moves = await e.cashbox.watchCashMovements(day.$1, day.$2).first;
      expect(moves.map((x) => x.signedAmount), [m('500')]);
      // ما دخل وصُرف منه لا يُحذف فيصير الصندوق سالبًا.
      final second = await e.cashbox.recordCashOperation(
        e.ctx,
        kind: 'deposit',
        amount: m('100'),
      );
      await e.cashbox.recordCashOperation(
        e.ctx,
        kind: 'withdrawal',
        amount: m('550'),
        note: 'سحب شخصي',
      );
      await expectLater(
        () => e.cashbox.removeCashOperation(e.ctx, second, 'خطأ'),
        bizError('لا يكفي'),
      );
    });

    test('ملخص الفترة يفصل المبيعات والمحصّل والآجل والتكلفة والربح', () async {
      await e.fundCash('1000');
      final c = await e.customers.create(
        e.ctx,
        const CustomerInput(name: 'زبون'),
      );
      final a = await e.medicine('A', sale: '10', cost: '6');
      final b = await e.medicine('B', sale: '7.50', cost: '4.20');
      await e.opening(a, 50, cost: '6');
      await e.opening(b, 50, cost: '4.20');
      final t0 = DateTime.now().millisecondsSinceEpoch;
      // نقدي 3×10 + 2×7.50 = 45 بخصم 1 ⇒ 44، تكلفة 18 + 8.40 = 26.40
      await e.sales.post(
        e.ctx,
        e.sale(newId(), [(a, 3, '10'), (b, 2, '7.50')], discount: '1'),
      );
      // PalPay 1×10، تكلفة 6
      await e.sales.post(
        e.ctx,
        e.sale(newId(), [(a, 1, '10')], method: 'palpay', confirmed: true),
      );
      // آجل 4×7.50 = 30، تكلفة 16.80
      await e.sales.post(
        e.ctx,
        e.sale(newId(), [(b, 4, '7.50')], method: 'credit', customerId: c),
      );
      await e.customers.recordCollection(
        e.ctx,
        id: newId(),
        customerId: c,
        amount: m('12'),
        method: 'cash',
      );
      await e.customers.recordCollection(
        e.ctx,
        id: newId(),
        customerId: c,
        amount: m('5'),
        method: 'bank_transfer',
        electronicConfirmed: true,
      );
      await e.expenses.record(
        e.ctx,
        id: newId(),
        categoryId: defaultExpenseCategories.keys.first,
        amount: m('20'),
        date: todayLocal(),
        method: 'cash',
      );
      final emp = await e.employees.create(
        e.ctx,
        EmployeeInput(name: 'موظف', hireDate: todayLocal()),
        payType: 'daily',
        rate: m('3'),
      );
      await e.employees.adjust(
        e.ctx,
        id: newId(),
        employeeId: emp,
        amount: m('3'),
        deduction: false,
        note: 'مكافأة',
      );
      final t1 = DateTime.now().millisecondsSinceEpoch + 1;
      final s = await e.cashbox.summary(t0, t1);
      expect(s.sales.count, 3);
      expect(s.sales.gross, m('85'));
      expect(s.sales.discounts, m('1'));
      expect(s.netSales, m('84'));
      expect(s.creditSales, m('30'));
      expect(s.saleCash, m('44'));
      expect(s.saleElectronic, m('10'));
      expect(s.collectionsCash, m('12'));
      expect(s.collectionsElectronic, m('5'));
      expect(s.collectedTotal, m('71'));
      expect(s.cogs, m('49.20'));
      expect(s.grossProfit, m('34.80'));
      expect(s.expenses, m('20'));
      expect(s.salaries, m('3'));
      expect(s.netProfit, m('11.80'));
      // الصندوق: دخل 44 + 12، خرج 20.
      expect(s.cashIn, m('56'));
      expect(s.cashOut, m('20'));
      expect(await e.cashBalance(), m('1036'));
    });

    test(
      'إلغاء فاتورة في يوم لاحق: تخرج من مبيعات يومها، والنقد يوم رجوعه',
      () async {
        await e.fundCash('100');
        final a = await e.medicine('A', sale: '10', cost: '6');
        await e.opening(a, 5, cost: '6');
        final t0 = DateTime.now().millisecondsSinceEpoch;
        final inv = await e.sales.post(e.ctx, e.sale(newId(), [(a, 2, '10')]));
        await Future<void>.delayed(const Duration(milliseconds: 5));
        final mid = DateTime.now().millisecondsSinceEpoch;
        await Future<void>.delayed(const Duration(milliseconds: 5));
        await e.sales.voidInvoice(e.ctx, inv.invoiceId, 'إرجاع');
        final t1 = DateTime.now().millisecondsSinceEpoch + 1;
        final day1 = await e.cashbox.summary(t0, mid);
        expect((day1.sales.count, day1.sales.voided), (0, 1));
        expect(day1.netSales, m('0'));
        expect(day1.saleCash, m('0'));
        expect(day1.cogs, m('0'));
        expect((day1.cashIn, day1.cashOut), (m('20'), m('0')));
        final day2 = await e.cashbox.summary(mid, t1);
        expect((day2.sales.count, day2.sales.voided), (0, 0));
        expect(day2.netSales, m('0'));
        expect(day2.saleCash, m('0'));
        expect(day2.cogs, m('0'));
        expect((day2.cashIn, day2.cashOut), (m('0'), m('20')));
        final all = await e.cashbox.summary(t0, t1);
        expect(all.netSales, Money.zero());
        expect(all.grossProfit, Money.zero());
      },
    );
  });

  group('المصروفات', () {
    test('تسجيل نقدي يخصم من الصندوق، والعكس يعيده، والأصل يبقى', () async {
      await e.fundCash('300');
      final cat = defaultExpenseCategories.keys.first;
      final id = newId();
      for (var i = 0; i < 2; i++) {
        await e.expenses.record(
          e.ctx,
          id: id,
          categoryId: cat,
          amount: m('120.75'),
          date: todayLocal(),
          method: 'cash',
          description: 'إيجار',
        );
      }
      expect(await e.cashBalance(), m('179.25'));
      expect(await e.db.select(e.db.expenses).get(), hasLength(1));
      await e.expenses.reverse(e.ctx, id, 'مبلغ خاطئ');
      expect(await e.cashBalance(), m('300'));
      await expectLater(
        () => e.expenses.reverse(e.ctx, id, 'ثانية'),
        bizError('محذوف مسبقًا'),
      );
      final list = await e.expenses
          .watchBetween('2000-01-01', '2100-01-01')
          .first;
      expect(list.single.reversed, isTrue);
      expect(list.single.method, 'cash');
      final totals = await e.expenses
          .watchTotalsByCategory('2000-01-01', '2100-01-01')
          .first;
      expect(totals, isEmpty);
    });

    test('تعديل مصروف: يبقى بوقته، ويُحسب بقيمته الجديدة فقط', () async {
      await e.fundCash('300');
      final cats = defaultExpenseCategories.keys.toList();
      final old = newId();
      await e.expenses.record(
        e.ctx,
        id: old,
        categoryId: cats[0],
        amount: m('120'),
        date: todayLocal(),
        method: 'cash',
      );
      final at = (await e.db.select(e.db.expenses).getSingle()).createdAt;
      final id = newId();
      // الضغط مرتين على حفظ لا يكرر التعديل.
      for (var i = 0; i < 2; i++) {
        await e.expenses.edit(
          e.ctx,
          old,
          id: id,
          categoryId: cats[1],
          amount: m('80.50'),
          date: todayLocal(),
          method: 'palpay',
          description: 'صيانة',
        );
      }
      expect(await e.cashBalance(), m('300'));
      final live = [
        for (final x
            in await e.expenses.watchBetween('2000-01-01', '2100-01-01').first)
          if (!x.reversed) x,
      ];
      expect(live.single.expense.id, id);
      expect(live.single.expense.createdAt, at);
      expect(
        (live.single.method, live.single.expense.description),
        ('palpay', 'صيانة'),
      );
      final totals = await e.expenses
          .watchTotalsByCategory('2000-01-01', '2100-01-01')
          .first;
      expect(totals.values, [m('80.50')]);
      final day = dayRangeMs(DateTime.now());
      final sum = await e.cashbox.summary(day.$1, day.$2);
      expect((sum.expenses, sum.cashOut), (m('80.50'), Money.zero()));
      // مبلغ لا يكفيه الصندوق: لا يُحذف القديم ولا يُسجل الجديد.
      await expectLater(
        () => e.expenses.edit(
          e.ctx,
          id,
          id: newId(),
          categoryId: cats[1],
          amount: m('500'),
          date: todayLocal(),
          method: 'cash',
        ),
        bizError('لا يكفي'),
      );
      expect(
        (await e.expenses.watchBetween('2000-01-01', '2100-01-01').first).where(
          (x) => !x.reversed,
        ),
        hasLength(1),
      );
      await expectLater(
        () => e.expenses.edit(
          e.cashier,
          id,
          id: newId(),
          categoryId: cats[1],
          amount: m('5'),
          date: todayLocal(),
          method: 'cash',
        ),
        throwsA(isA<BusinessException>()),
      );
    });

    test(
      'قيود: تاريخ مستقبلي، تجاوز الصندوق، الكاشير، تاريخ غير صحيح',
      () async {
        final cat = defaultExpenseCategories.keys.first;
        Future<String> rec({
          String date = '',
          String method = 'cash',
          String amount = '10',
          bool cashier = false,
        }) => e.expenses.record(
          cashier ? e.cashier : e.ctx,
          id: newId(),
          categoryId: cat,
          amount: m(amount),
          date: date.isEmpty ? todayLocal() : date,
          method: method,
        );
        await expectLater(() => rec(date: '01/01/2099'), bizError('مستقبلي'));
        await expectLater(() => rec(date: '13/2026'), bizError('غير صحيح'));
        await expectLater(() => rec(), bizError('لا يكفي'));
        await expectLater(
          () => rec(cashier: true),
          throwsA(isA<BusinessException>()),
        );
        await rec(method: 'bank_transfer');
        expect(await e.electronicBalance(), -m('10'));
        expect(await e.db.select(e.db.expenses).get(), hasLength(1));
      },
    );
  });

  group('الموظفون والرواتب', () {
    test('شهري: احتساب نسبي لأول شهر ثم شهر كامل بدقة الأغورة', () async {
      final id = await e.employees.create(
        e.ctx,
        const EmployeeInput(name: 'سارة', hireDate: '15/01/2026'),
        payType: 'monthly',
        rate: m('3000'),
      );
      final p = await e.employees.preview(id, '2026-02-28');
      expect(p.from, '2026-01-15');
      // 17/31 × 3000 = 1645.16 + 3000
      expect(p.segments.single.amount, m('4645.16'));
      await e.employees.settle(
        e.ctx,
        id,
        toDate: '2026-02-28',
        expectedFrom: p.from,
      );
      expect(await e.employees.balance(id), m('4645.16'));
      expect(await e.employees.settledThrough(id), '2026-02-28');
      // نفس المعاينة القديمة لا تُرحّل مرتين.
      await expectLater(
        () => e.employees.settle(
          e.ctx,
          id,
          toDate: '2026-03-31',
          expectedFrom: p.from,
        ),
        bizError('تغيّر راتبه'),
      );
      final p2 = await e.employees.preview(id, '2026-03-31');
      expect(p2.from, '2026-03-01');
      expect(p2.total, m('3000'));
    });

    test('تغيير الطريقة من يومي لشهري يطبق على الفترات القادمة فقط', () async {
      final id = await e.employees.create(
        e.ctx,
        const EmployeeInput(name: 'خالد', hireDate: '2026-03-01'),
        payType: 'daily',
        rate: m('150'),
      );
      await e.employees.addManualShift(
        e.ctx,
        id,
        start: at(2026, 3, 2, 9),
        end: at(2026, 3, 2, 17),
      );
      await e.employees.addManualShift(
        e.ctx,
        id,
        start: at(2026, 3, 3, 8),
        end: at(2026, 3, 3, 12),
      );
      await e.employees.addManualShift(
        e.ctx,
        id,
        start: at(2026, 3, 3, 16),
        end: at(2026, 3, 3, 20),
      );
      // يوم 20 ضمن الفترة الشهرية فلا يُحسب كيوم.
      await e.employees.addManualShift(
        e.ctx,
        id,
        start: at(2026, 3, 20, 9),
        end: at(2026, 3, 20, 17),
      );
      await e.employees.changePayTerms(
        e.ctx,
        employeeId: id,
        payType: 'monthly',
        rate: m('4000'),
        effectiveFrom: '16/03/2026',
      );
      final p = await e.employees.preview(id, '2026-03-31');
      expect(p.segments.map((s) => s.term.payType), ['daily', 'monthly']);
      expect(p.segments[0].amount, m('300')); // يومان × 150
      expect(p.segments[1].amount, m('2064.52')); // 16/31 × 4000
      await e.employees.settle(
        e.ctx,
        id,
        toDate: '2026-03-31',
        expectedFrom: p.from,
      );
      final before = await e.db.select(e.db.employeeLedger).get();
      // تغيير جديد لا يمس السجلات القديمة، ولا يُسمح داخل الفترة المحتسبة.
      await expectLater(
        () => e.employees.changePayTerms(
          e.ctx,
          employeeId: id,
          payType: 'hourly',
          rate: m('20'),
          effectiveFrom: '2026-03-31',
        ),
        bizError('الراتب الجديد يبدأ من'),
      );
      await e.employees.changePayTerms(
        e.ctx,
        employeeId: id,
        payType: 'hourly',
        rate: m('20'),
        effectiveFrom: '2026-04-01',
      );
      final after = await e.db.select(e.db.employeeLedger).get();
      expect(after, before);
      expect(await e.employees.terms(id), hasLength(3));
      // الحضور داخل الفترة المحتسبة مقفل.
      await expectLater(
        () => e.employees.addManualShift(
          e.ctx,
          id,
          start: at(2026, 3, 25, 9),
          end: at(2026, 3, 25, 10),
        ),
        bizError('راتبه مسجل حتى'),
      );
    });

    test('بالساعة وأسبوعي', () async {
      final h = await e.employees.create(
        e.ctx,
        const EmployeeInput(name: 'ساعات', hireDate: '2026-05-01'),
        payType: 'hourly',
        rate: m('25.50'),
      );
      await e.employees.addManualShift(
        e.ctx,
        h,
        start: at(2026, 5, 3, 8),
        end: at(2026, 5, 3, 16, 30),
      );
      await e.employees.addManualShift(
        e.ctx,
        h,
        start: at(2026, 5, 4, 10),
        end: at(2026, 5, 4, 14),
      );
      final ph = await e.employees.preview(h, '2026-05-10');
      expect(ph.total, m('318.75')); // 12.5 ساعة × 25.50
      final w = await e.employees.create(
        e.ctx,
        const EmployeeInput(name: 'أسبوعي', hireDate: '2026-05-01'),
        payType: 'weekly',
        rate: m('700'),
      );
      expect((await e.employees.preview(w, '2026-05-14')).total, m('1400'));
      expect((await e.employees.preview(w, '2026-05-10')).total, m('1000'));
    });

    test(
      'الحضور: لا حضور مزدوج، لا انصراف قبل الحضور، الدوام المفتوح لا يُحسب',
      () async {
        final id = await e.employees.create(
          e.ctx,
          const EmployeeInput(name: 'ريم', hireDate: '2026-01-01'),
          payType: 'hourly',
          rate: m('20'),
        );
        final inAt = DateTime.now()
            .subtract(const Duration(hours: 3))
            .millisecondsSinceEpoch;
        await expectLater(
          () => e.employees.checkOut(e.ctx, id),
          bizError('لا يوجد حضور مفتوح'),
        );
        await e.employees.checkIn(e.ctx, id, at: inAt);
        await expectLater(
          () => e.employees.checkIn(e.ctx, id),
          bizError('مسجّل حضوره مسبقًا'),
        );
        expect((await e.employees.watchAll().first).single.onShift, isTrue);
        // الدوام المفتوح لا يُحسب حتى يُسجل انصرافه، ولا يمنع الحساب.
        expect(
          (await e.employees.preview(id, todayLocal())).total,
          Money.zero(),
        );
        await expectLater(
          () => e.employees.checkOut(e.ctx, id, at: inAt - 1000),
          bizError('بعد وقت الحضور'),
        );
        await e.employees.checkOut(e.ctx, id);
        expect((await e.employees.watchAll().first).single.onShift, isFalse);
        final shifts = await e.employees.shifts(id);
        expect(shifts.single.minutes, inInclusiveRange(179, 181));
        await expectLater(
          () => e.employees.addManualShift(
            e.ctx,
            id,
            start: inAt + 60000,
            end: inAt + 120000,
          ),
          bizError('يتداخل'),
        );
        await e.employees.reverseShift(
          e.ctx,
          id,
          shifts.single.checkIn.id,
          'سُجل بالخطأ',
        );
        expect(await e.employees.shifts(id), isEmpty);
        expect(await e.db.select(e.db.attendanceEvents).get(), hasLength(4));
      },
    );

    test('سلفة، خصم، دفعة لا تتجاوز المستحق، والعكس يعيد النقد', () async {
      await e.fundCash('5000');
      final id = await e.employees.create(
        e.ctx,
        const EmployeeInput(name: 'هبة', hireDate: '2026-01-01'),
        payType: 'monthly',
        rate: m('3000'),
      );
      await e.employees.pay(
        e.ctx,
        id: newId(),
        employeeId: id,
        amount: m('500'),
        method: 'cash',
        advance: true,
      );
      expect(await e.employees.balance(id), -m('500'));
      await expectLater(
        () => e.employees.pay(
          e.ctx,
          id: newId(),
          employeeId: id,
          amount: m('1'),
          method: 'cash',
        ),
        bizError('لا يوجد مستحق'),
      );
      final p = await e.employees.preview(id, '2026-01-31');
      await e.employees.settle(
        e.ctx,
        id,
        toDate: '2026-01-31',
        expectedFrom: p.from,
      );
      await e.employees.adjust(
        e.ctx,
        id: newId(),
        employeeId: id,
        amount: m('100'),
        deduction: true,
        note: 'غياب يوم',
      );
      expect(await e.employees.balance(id), m('2400'));
      await expectLater(
        () => e.employees.pay(
          e.ctx,
          id: newId(),
          employeeId: id,
          amount: m('2400.01'),
          method: 'cash',
        ),
        bizError('أكبر من مستحق'),
      );
      final payId = newId();
      await e.employees.pay(
        e.ctx,
        id: payId,
        employeeId: id,
        amount: m('2400'),
        method: 'cash',
      );
      expect(await e.employees.balance(id), Money.zero());
      expect(await e.cashBalance(), m('2100'));
      await e.employees.reverseEntry(e.ctx, payId, 'صُرفت بالخطأ');
      expect(await e.employees.balance(id), m('2400'));
      expect(await e.cashBalance(), m('4500'));
      // الحركة المحذوفة تخرج من الكشف وتبقى في المحذوفات.
      final a = await e.employees.account(id);
      expect(a.entries.map((x) => x.balance.toPlainString()), [
        '-500.00',
        '2500.00',
        '2400.00',
      ]);
      expect(a.removed.single.amount, m('2400'));
    });

    test('عكس الاحتساب من الأحدث فقط، ويفتح الفترة لإعادة الاحتساب', () async {
      final id = await e.employees.create(
        e.ctx,
        const EmployeeInput(name: 'نور', hireDate: '2026-01-01'),
        payType: 'daily',
        rate: m('100'),
      );
      await e.employees.addManualShift(
        e.ctx,
        id,
        start: at(2026, 1, 5, 9),
        end: at(2026, 1, 5, 17),
      );
      var p = await e.employees.preview(id, '2026-01-31');
      await e.employees.settle(e.ctx, id, toDate: p.to, expectedFrom: p.from);
      await e.employees.addManualShift(
        e.ctx,
        id,
        start: at(2026, 2, 2, 9),
        end: at(2026, 2, 2, 17),
      );
      p = await e.employees.preview(id, '2026-02-28');
      await e.employees.settle(e.ctx, id, toDate: p.to, expectedFrom: p.from);
      final earnings = await (e.db.select(
        e.db.employeeLedger,
      )..where((t) => t.type.equals('earning'))).get();
      final jan = earnings.firstWhere((x) => x.periodTo == '2026-01-31');
      final feb = earnings.firstWhere((x) => x.periodTo == '2026-02-28');
      await expectLater(
        () => e.employees.reverseEntry(e.ctx, jan.id, 'x'),
        bizError('الأحدث أولًا'),
      );
      await e.employees.reverseEntry(e.ctx, feb.id, 'يوم ناقص');
      expect(await e.employees.settledThrough(id), '2026-01-31');
      await e.employees.addManualShift(
        e.ctx,
        id,
        start: at(2026, 2, 3, 9),
        end: at(2026, 2, 3, 17),
      );
      p = await e.employees.preview(id, '2026-02-28');
      expect(p.total, m('200'));
      await e.employees.settle(e.ctx, id, toDate: p.to, expectedFrom: p.from);
      expect(await e.employees.balance(id), m('300'));
    });
  });

  test('كل عمليات المرحلة الثالثة تدخل طابور المزامنة', () async {
    final (c, _, _) = await creditCustomer();
    await e.fundCash('1000');
    await e.customers.recordCollection(
      e.ctx,
      id: newId(),
      customerId: c,
      amount: m('10'),
      method: 'cash',
    );
    await e.expenses.record(
      e.ctx,
      id: newId(),
      categoryId: defaultExpenseCategories.keys.first,
      amount: m('5'),
      date: todayLocal(),
      method: 'cash',
    );
    final emp = await e.employees.create(
      e.ctx,
      const EmployeeInput(name: 'م', hireDate: '2026-01-01'),
      payType: 'daily',
      rate: m('1'),
    );
    await e.employees.addManualShift(
      e.ctx,
      emp,
      start: at(2026, 1, 2, 9),
      end: at(2026, 1, 2, 10),
    );
    final tables = (await outbox(e.db)).map((o) => o.entityTable).toSet();
    expect(
      tables,
      containsAll([
        'payments',
        'expenses',
        'employees',
        'employee_pay_terms',
        'attendance_events',
        'audit_log',
      ]),
    );
  });
}
