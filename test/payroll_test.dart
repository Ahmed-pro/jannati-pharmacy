import 'package:flutter_test/flutter_test.dart';
import 'package:pharmaflow/core/dates.dart';
import 'package:pharmaflow/core/errors.dart';
import 'package:pharmaflow/core/ids.dart';
import 'package:pharmaflow/core/money.dart';
import 'package:pharmaflow/core/permissions.dart';
import 'package:pharmaflow/data/db/database.dart';
import 'package:pharmaflow/data/repo/employees_service.dart';
import 'package:pharmaflow/data/reports/report.dart';
import 'package:pharmaflow/data/reports/reports_service.dart';

import 'phase2_helpers.dart';

Money m(String s) => Money.parse(s, allowNegative: true);

Matcher biz(String part) => throwsA(
  isA<BusinessException>().having((e) => e.message, 'الرسالة', contains(part)),
);

EmployeePayTerm term(
  String type,
  int shekels,
  String from, [
  String id = 't',
]) => EmployeePayTerm(
  id: id,
  createdAt: 0,
  createdBy: 'u',
  deviceId: 'd',
  employeeId: 'e',
  payType: type,
  rate: shekels * 100,
  effectiveFrom: from,
);

int at(String day, int h, [int min = 0]) {
  final d = DateTime.parse(day);
  return DateTime(d.year, d.month, d.day, h, min).millisecondsSinceEpoch;
}

Shift shift(String day, int from, int to) {
  AttendanceEvent ev(String kind, int ms) => AttendanceEvent(
    id: '$day$kind',
    createdAt: 0,
    createdBy: 'u',
    deviceId: 'd',
    employeeId: 'e',
    kind: kind,
    at: ms,
  );
  return Shift(
    checkIn: ev('check_in', at(day, from)),
    checkOut: ev('check_out', at(day, to)),
  );
}

void main() {
  group('المستحق حتى اليوم', () {
    test('أسبوعي: الأسابيع الكاملة فقط، واليوم الثامن من الأسبوع التالي', () {
      final t = [term('weekly', 300, '2027-12-16')];
      // ثمانية أيام: أسبوع كامل 300 لا 342.86.
      final d = payDues(t, const [], '2027-12-16', '2027-12-23');
      expect(d.amount, m('300'));
      expect(d.whole.single.to, '2027-12-22');
      expect(d.running!.days, 1);
      expect(d.runningAmount, m('42.86'));
      expect(d.runningEnd, '2027-12-29');
      // آخر يوم في الأسبوع يكفي ليُستحق.
      expect(payDues(t, const [], '2027-12-16', '2027-12-22').amount, m('300'));
      expect(
        payDues(t, const [], '2027-12-16', '2027-12-21').amount,
        Money.zero(),
      );
      final three = payDues(t, const [], '2027-12-16', '2028-01-07');
      expect(three.whole, hasLength(3));
      expect(three.amount, m('900'));
    });

    test('شهري: لنفس اليوم من الشهر التالي، ومن أول الشهر شهر التقويم', () {
      final t = [term('monthly', 3000, '2026-01-10')];
      final d = payDues(t, const [], '2026-01-10', '2026-03-20');
      expect(d.whole.map((p) => p.to), ['2026-02-09', '2026-03-09']);
      expect(d.amount, m('6000'));
      expect(d.running!.from, '2026-03-10');
      final first = payDues(t, const [], '2026-02-01', '2026-04-01');
      expect(first.whole.map((p) => p.to), ['2026-02-28', '2026-03-31']);
      expect(first.amount, m('6000'));
      // بداية يوم 31: لا أيام ضائعة ولا مكررة، والمجموع شهران.
      final end = payDues(t, const [], '2026-01-31', '2026-03-31');
      expect(end.whole.map((p) => '${p.from}|${p.to}'), [
        '2026-01-31|2026-02-27',
        '2026-02-28|2026-03-30',
      ]);
      expect(end.amount, m('6000'));
    });

    test('يومي وبالساعة: من الدوام المنتهي فقط', () {
      final sh = [shift('2026-05-03', 8, 16), shift('2026-05-04', 10, 14)];
      final day = payDues(
        [term('daily', 50, '2026-05-01')],
        sh,
        '2026-05-01',
        '2026-05-10',
      );
      expect(day.amount, m('100'));
      expect(day.running, isNull);
      final hour = payDues(
        [term('hourly', 10, '2026-05-01')],
        sh,
        '2026-05-04',
        '2026-05-10',
      );
      expect(hour.amount, m('40'));
    });

    test('تغيّر الأجر وسط الأسبوع ينهيه بحصته ويبدأ من يوم التغيير', () {
      final t = [
        term('weekly', 280, '2027-12-16', 'a'),
        term('weekly', 420, '2027-12-27', 'b'),
      ];
      final d = payDues(t, const [], '2027-12-23', '2028-01-04');
      expect(d.whole.map((p) => '${p.from}|${p.to}'), [
        '2027-12-23|2027-12-26',
        '2027-12-27|2028-01-02',
      ]);
      expect(d.amount, m('580')); // 4 أيام × 40 + 420
      expect(d.running!.from, '2028-01-03');
    });

    test('أجر يبدأ في المستقبل لا يُستحق منه شيء الآن', () {
      final d = payDues(
        [term('weekly', 300, '2026-01-10')],
        const [],
        '2026-01-10',
        '2026-01-05',
      );
      expect(d.amount, Money.zero());
      expect(d.whole, isEmpty);
      expect(d.running, isNull);
    });

    test('شهر من أي يوم راتب كامل، وما دونه بحصته من شهره', () {
      SettlementSegment s(String a, String b) => paySegments(
        [term('monthly', 3000, '2020-01-01')],
        const [],
        a,
        b,
      ).single;
      expect(s('2026-01-10', '2026-02-09').amount, m('3000'));
      expect(s('2026-01-15', '2026-02-28').amount, m('4645.16'));
      expect(s('2026-02-01', '2026-02-14').amount, m('1500'));
      expect(s('2026-01-01', '2026-12-31').amount, m('36000'));
      expect(s('2026-01-31', '2026-02-27').amount, m('3000'));
    });

    test('العدد بالعربية', () {
      expect([0, 1, 2, 3, 10, 11, 99, 100, 103].map(daysText), [
        '0 أيام',
        'يوم واحد',
        'يومان',
        '3 أيام',
        '10 أيام',
        '11 يومًا',
        '99 يومًا',
        '100 يوم',
        '103 أيام',
      ]);
      expect(minutesText(150), 'ساعتان و30 دقيقة');
      expect(minutesText(0), '0 ساعات');
      expect(minutesText(45), '45 دقيقة');
    });
  });

  group('الصرف والتعديل', () {
    late Env e;
    final today = todayLocal();
    String ago(int days) => addDays(today, -days);

    setUp(() async => e = await Env.create());
    tearDown(() => e.db.close());

    Future<String> employee(
      String type,
      String rate, {
      required String from,
      String? payFrom,
    }) => e.employees.create(
      e.ctx,
      EmployeeInput(name: 'موظف', hireDate: from),
      payType: type,
      rate: m(rate),
      payFrom: payFrom,
    );
    Future<EmployeeAccount> acc(String id) => e.employees.account(id);
    Future<void> days(String id, List<int> list, {bool recalc = true}) =>
        e.employees.addShifts(e.ctx, id, [
          for (final d in list) (start: at(ago(d), 9), end: at(ago(d), 17)),
        ], recalc: recalc);

    test('صرف راتب أسبوعين بخطوة واحدة، والباقي يبقى له', () async {
      await e.fundCash('2000');
      final id = await employee('weekly', '300', from: ago(15));
      var a = await acc(id);
      expect(a.due, m('600'));
      expect(a.balance, Money.zero());
      expect(a.dues.wholeEnd, ago(2));
      final op = newId();
      for (var i = 0; i < 2; i++) {
        await e.employees.paySalary(
          e.ctx,
          id: op,
          employeeId: id,
          from: a.dues.start,
          to: a.dues.wholeEnd,
          amount: m('500'),
          method: 'cash',
        );
      }
      a = await acc(id);
      expect(a.due, m('100'));
      expect(a.settled, ago(2));
      expect(a.dues.start, ago(1));
      expect(a.entries.map((x) => x.title), ['راتب', 'صرف راتب']);
      expect(await e.cashBalance(), m('1500'));
      // صرف الباقي بلا فترة جديدة.
      await e.employees.paySalary(
        e.ctx,
        id: newId(),
        employeeId: id,
        amount: m('100'),
        method: 'cash',
      );
      expect((await acc(id)).due, Money.zero());
      await expectLater(
        () => e.employees.paySalary(
          e.ctx,
          id: newId(),
          employeeId: id,
          amount: m('2'),
          method: 'cash',
        ),
        biz('لا يوجد مستحق'),
      );
    });

    test('سلفة أكبر من الراتب: يُسجل الراتب ولا يُصرف شيء', () async {
      await e.fundCash('2000');
      final id = await employee('weekly', '300', from: ago(7));
      await e.employees.pay(
        e.ctx,
        id: newId(),
        employeeId: id,
        amount: m('400'),
        method: 'cash',
        advance: true,
      );
      var a = await acc(id);
      expect(a.due, m('-100'));
      await e.employees.paySalary(
        e.ctx,
        id: newId(),
        employeeId: id,
        from: a.dues.start,
        to: a.dues.wholeEnd,
        amount: Money.zero(),
        method: 'cash',
      );
      a = await acc(id);
      expect(a.due, m('-100'));
      expect(a.balance, m('-100'));
      expect(await e.cashBalance(), m('1600'));
    });

    test('صرف الأسبوع الجاري كاملًا قبل نهايته، ولا يُصرف ما بعده', () async {
      await e.fundCash('2000');
      final id = await employee('weekly', '300', from: ago(4));
      final a = await acc(id);
      expect(a.due, Money.zero());
      expect(a.dues.runningEnd, addDays(today, 2));
      await expectLater(
        () => e.employees.preview(id, addDays(today, 3)),
        biz('لم تأتِ بعد'),
      );
      await e.employees.paySalary(
        e.ctx,
        id: newId(),
        employeeId: id,
        from: a.dues.start,
        to: a.dues.runningEnd,
        amount: m('300'),
        method: 'cash',
      );
      final b = await acc(id);
      expect(b.due, Money.zero());
      expect(b.dues.start, addDays(today, 3));
      expect(b.dues.whole, isEmpty);
    });

    test('من خارج حسابات الصيدلية وبتاريخ سابق: بلا حركة نقد', () async {
      final id = await employee('weekly', '300', from: ago(10));
      final a = await acc(id);
      await e.employees.paySalary(
        e.ctx,
        id: newId(),
        employeeId: id,
        from: a.dues.start,
        to: a.dues.wholeEnd,
        amount: m('300'),
        method: null,
        at: at(ago(2), 12),
      );
      final b = await acc(id);
      expect(b.due, Money.zero());
      expect(b.entries.last.method, isNull);
      expect(localDateOf(b.entries.last.at), ago(2));
      expect(await e.db.select(e.db.payments).get(), isEmpty);
      await expectLater(
        () => e.employees.pay(
          e.ctx,
          id: newId(),
          employeeId: id,
          amount: m('10'),
          method: null,
          advance: true,
          at: at(addDays(today, 1), 9),
        ),
        biz('المستقبل'),
      );
    });

    test(
      'بداية حساب الراتب غير يوم التوظيف، وتعديلها قبل الراتب وبعده',
      () async {
        await expectLater(
          () => employee('monthly', '6000', from: ago(3), payFrom: ago(4)),
          biz('قبل تاريخ التوظيف'),
        );
        // موظف قديم: لا تُحسب أشهره السابقة.
        final id = await employee(
          'weekly',
          '280',
          from: '2022-01-01',
          payFrom: ago(8),
        );
        var a = await acc(id);
        expect(a.dues.start, ago(8));
        expect(a.due, m('280'));
        Future<void> start(String from) async {
          final x = await e.employees.get(id);
          await e.employees.update(
            e.ctx,
            id,
            x.rev,
            EmployeeInput(name: x.name, hireDate: x.hireDate),
            payFrom: from,
          );
        }

        await start(ago(6));
        expect((await acc(id)).due, m('280'));
        expect((await acc(id)).dues.start, ago(6));
        await e.employees.settle(
          e.ctx,
          id,
          toDate: today,
          expectedFrom: ago(6),
        );
        await expectLater(() => start(ago(1)), biz('راتبه مسجل حتى'));
        await start(addDays(today, 5));
        a = await acc(id);
        expect(a.dues.start, addDays(today, 5));
        expect(a.dues.running, isNull);
      },
    );

    test('تعديل دفعة وسلفة وخصم ومكافأة: القديم يختفي والرصيد صحيح', () async {
      await e.fundCash('2000');
      final id = await employee('weekly', '300', from: ago(6));
      final adv = newId();
      await e.employees.pay(
        e.ctx,
        id: adv,
        employeeId: id,
        amount: m('80'),
        method: 'cash',
        advance: true,
      );
      final ded = newId();
      await e.employees.adjust(
        e.ctx,
        id: ded,
        employeeId: id,
        amount: m('40'),
        deduction: true,
        note: 'غياب',
      );
      expect((await acc(id)).due, m('180'));
      final adv2 = newId();
      for (var i = 0; i < 2; i++) {
        await e.employees.editEntry(
          e.ctx,
          adv,
          newId: adv2,
          amount: m('120'),
          method: 'palpay',
          at: at(ago(1), 10),
        );
      }
      await e.employees.editEntry(
        e.ctx,
        ded,
        newId: newId(),
        amount: m('20'),
        note: 'تأخير',
      );
      final a = await acc(id);
      expect(a.due, m('160'));
      expect(a.entries, hasLength(2));
      expect(a.entries.first.method, 'palpay');
      expect(a.entries.last.note, 'تأخير');
      expect(a.removed, hasLength(2));
      expect(a.removed.every((x) => x.edited), isTrue);
      expect(await e.cashBalance(), m('2000'));
      // الصندوق لا يعرض الحركة المعدّلة ولا عكسها.
      final moves = await e.cashbox
          .watchCashMovements(0, at(addDays(today, 1), 0))
          .first;
      expect(moves.map((x) => x.signedAmount), [m('2000')]);
      await expectLater(
        () =>
            e.employees.editEntry(e.ctx, adv, newId: newId(), amount: m('10')),
        biz('محذوفة مسبقًا'),
      );
      await e.employees.reverseEntry(e.ctx, adv2);
      expect((await acc(id)).due, m('280'));
      expect((await acc(id)).removed.where((x) => !x.edited), hasLength(1));
    });

    test('تعديل دفعة راتب لا يتجاوز المستحق', () async {
      await e.fundCash('2000');
      final id = await employee('weekly', '300', from: ago(6));
      final a = await acc(id);
      final pay = newId();
      await e.employees.paySalary(
        e.ctx,
        id: pay,
        employeeId: id,
        from: a.dues.start,
        to: a.dues.wholeEnd,
        amount: m('200'),
        method: 'cash',
      );
      await expectLater(
        () => e.employees.editEntry(
          e.ctx,
          pay,
          newId: newId(),
          amount: m('302'),
          method: 'cash',
        ),
        biz('أكبر من مستحق'),
      );
      expect((await acc(id)).due, m('100'));
      await e.employees.editEntry(
        e.ctx,
        pay,
        newId: newId(),
        amount: m('300'),
        method: 'cash',
      );
      expect((await acc(id)).due, Money.zero());
      expect(await e.cashBalance(), m('1700'));
    });

    test('تغيير أيام راتب مسجل يُعيد حسابه', () async {
      final id = await employee('weekly', '280', from: ago(8));
      await e.employees.settle(e.ctx, id, toDate: today, expectedFrom: ago(8));
      var a = await acc(id);
      expect(a.balance, m('360')); // 9 أيام
      await e.employees.editSalary(
        e.ctx,
        a.entries.single.id,
        from: ago(8),
        to: ago(2),
      );
      a = await acc(id);
      expect(a.balance, m('280'));
      expect(a.settled, ago(2));
      expect(a.dues.start, ago(1));
      expect(a.removed.single.edited, isTrue);
      await e.employees.settle(e.ctx, id, toDate: today, expectedFrom: ago(1));
      a = await acc(id);
      await expectLater(
        () => e.employees.editSalary(
          e.ctx,
          a.entries.first.id,
          from: ago(8),
          to: ago(3),
        ),
        biz('بعده راتب مسجل'),
      );
      await expectLater(
        () => e.employees.editSalary(
          e.ctx,
          a.entries.last.id,
          from: ago(2),
          to: today,
        ),
        biz('ضمن راتب آخر'),
      );
      await expectLater(
        () => e.employees.reverseEntry(e.ctx, a.entries.first.id),
        biz('الأحدث أولًا'),
      );
    });

    test('تصحيح الأجر يعيد حساب الراتب المسجل به، ولا يمس غيره', () async {
      final id = await employee('weekly', '280', from: ago(20));
      await e.employees.settle(
        e.ctx,
        id,
        toDate: ago(14),
        expectedFrom: ago(20),
      );
      await e.employees.changePayTerms(
        e.ctx,
        employeeId: id,
        payType: 'weekly',
        rate: m('420'),
        effectiveFrom: ago(13),
      );
      await e.employees.settle(
        e.ctx,
        id,
        toDate: ago(7),
        expectedFrom: ago(13),
      );
      expect((await acc(id)).balance, m('700'));
      final ts = await e.employees.terms(id);
      expect(
        await e.employees.payChangeEffect(
          id,
          termId: ts.last.id,
          payType: 'weekly',
          rate: m('560'),
          from: ago(13),
        ),
        m('140'),
      );
      await e.employees.fixPayTerm(
        e.ctx,
        employeeId: id,
        termId: ts.last.id,
        payType: 'weekly',
        rate: m('560'),
        effectiveFrom: ago(13),
      );
      var a = await acc(id);
      expect(a.balance, m('840'));
      expect(a.removed, hasLength(1));
      expect(a.term!.rate, 56000);
      // حذف الأجر الثاني: يسري الأول على كل الفترات.
      await e.employees.removePayTerm(
        e.ctx,
        employeeId: id,
        termId: ts.last.id,
      );
      a = await acc(id);
      expect(a.balance, m('560'));
      expect(a.terms, hasLength(1));
      await expectLater(
        () => e.employees.removePayTerm(
          e.ctx,
          employeeId: id,
          termId: a.terms.single.id,
        ),
        biz('الوحيد'),
      );
      // نفس تاريخ الأجر المحذوف يرجع بلا تكرار.
      await e.employees.changePayTerms(
        e.ctx,
        employeeId: id,
        payType: 'weekly',
        rate: m('420'),
        effectiveFrom: ago(13),
        recalc: true,
      );
      a = await acc(id);
      expect(a.balance, m('700'));
      expect(a.terms, hasLength(2));
    });

    test('أجر جديد من وسط راتب مسجل يقسمه', () async {
      final id = await employee('weekly', '280', from: ago(6));
      await e.employees.settle(e.ctx, id, toDate: today, expectedFrom: ago(6));
      await e.employees.changePayTerms(
        e.ctx,
        employeeId: id,
        payType: 'weekly',
        rate: m('420'),
        effectiveFrom: ago(1),
        recalc: true,
      );
      final a = await acc(id);
      expect(a.entries, hasLength(1)); // راتب واحد بجزأين
      expect(a.entries.single.rows, hasLength(2));
      expect(a.balance, m('320')); // 5 × 40 + 2 × 60
      await e.employees.reverseEntry(e.ctx, a.entries.single.id);
      expect((await acc(id)).balance, Money.zero());
      expect((await acc(id)).settled, isNull);
    });

    test('دوام عدة أيام دفعة واحدة، وتعديله وحذفه داخل راتب مسجل', () async {
      final id = await employee('daily', '100', from: ago(10));
      await days(id, [5, 4, 3]);
      var a = await acc(id);
      expect(a.due, m('300'));
      expect(a.balance, Money.zero());
      await expectLater(() => days(id, [4]), biz('يتداخل'));
      await expectLater(() => days(id, [11]), biz('قبل تاريخ التوظيف'));
      await expectLater(() => days(id, [2, 2]), biz('متداخلان'));
      await e.employees.settle(e.ctx, id, toDate: today, expectedFrom: ago(10));
      await expectLater(
        () => days(id, [2], recalc: false),
        biz('راتبه مسجل حتى'),
      );
      await days(id, [2, 1]);
      a = await acc(id);
      expect(a.balance, m('500'));
      expect(a.settled, today);
      await e.employees.reverseShift(e.ctx, id, a.shifts.first.checkIn.id);
      a = await acc(id);
      expect(a.balance, m('400'));
      expect(a.shifts, hasLength(4));
      // من عنده الحضور فقط لا يغيّر أيامًا صُرف راتبها.
      final pharmacist = e.pharmacist;
      expect(can(pharmacist, Permission.managePayroll), isFalse);
      await expectLater(
        () =>
            e.employees.reverseShift(pharmacist, id, a.shifts.first.checkIn.id),
        biz('صلاحية الرواتب'),
      );
    });

    test('بالساعة: انصراف بعد صرف راتب اليوم يُضاف له', () async {
      final now = DateTime.now().millisecondsSinceEpoch;
      final id = await employee('hourly', '20', from: ago(5));
      await e.employees.addShifts(e.ctx, id, [
        (start: at(ago(2), 9), end: at(ago(2), 12)),
      ]);
      await e.employees.checkIn(e.ctx, id, at: now - 2 * 3600 * 1000);
      await e.employees.settle(e.ctx, id, toDate: today, expectedFrom: ago(5));
      expect((await acc(id)).balance, m('60'));
      await e.employees.checkOut(e.ctx, id, at: now);
      expect((await acc(id)).due, m('100'));
      // وحضور جديد في اليوم نفسه بعد الصرف مسموح.
      await e.employees.checkIn(e.ctx, id, at: now + 1000);
      expect((await acc(id)).onShift, isTrue);
    });

    test('يوم أُضيف بعد راتب لم يشمله يُضاف للمستحق', () async {
      final id = await employee('daily', '100', from: ago(20));
      await e.employees.changePayTerms(
        e.ctx,
        employeeId: id,
        payType: 'weekly',
        rate: m('280'),
        effectiveFrom: ago(6),
      );
      // فترة اليومي بلا دوام، فلا سجل لها.
      await e.employees.settle(e.ctx, id, toDate: today, expectedFrom: ago(20));
      expect((await acc(id)).balance, m('280'));
      await days(id, [15]);
      expect((await acc(id)).balance, m('380'));
      await days(id, [3]); // داخل الأسبوعي: لا أثر على الراتب
      expect((await acc(id)).balance, m('380'));
    });

    test('تعديل وقت دوام، وتحديد انصراف منسي، ودوامان متلاصقان', () async {
      final id = await employee('hourly', '20', from: ago(5));
      await e.employees.addShifts(e.ctx, id, [
        (start: at(ago(3), 9), end: at(ago(3), 13)),
        (start: at(ago(3), 13), end: at(ago(3), 17)),
      ]);
      var a = await acc(id);
      expect(a.shifts.map((s) => s.minutes), [240, 240]);
      expect(a.due, m('160'));
      await e.employees.editShift(
        e.ctx,
        id,
        a.shifts.last.checkIn.id,
        start: at(ago(3), 14),
        end: at(ago(3), 16),
      );
      expect((await acc(id)).due, m('120'));
      await expectLater(
        () => e.employees.editShift(
          e.ctx,
          id,
          a.shifts.first.checkIn.id,
          start: at(ago(3), 9),
          end: at(ago(3), 15),
        ),
        biz('يتداخل'),
      );
      await e.employees.checkIn(e.ctx, id, at: at(ago(2), 9));
      await expectLater(
        () => e.employees.checkOut(e.ctx, id),
        biz('تقويم الدوام'),
      );
      a = await acc(id);
      await e.employees.editShift(
        e.ctx,
        id,
        a.openShift!.checkIn.id,
        start: at(ago(2), 9),
        end: at(ago(2), 11),
      );
      a = await acc(id);
      expect(a.onShift, isFalse);
      expect(a.due, m('160'));
    });

    test('إنهاء العمل يحتاج حسابًا صفريًا، والرجوع يبدأ من يومه', () async {
      final id = await employee('weekly', '300', from: ago(30));
      Future<void> archive(bool v, {String? from}) async {
        final x = await e.employees.get(id);
        await e.employees.setArchived(e.ctx, id, x.rev, v, payFrom: from);
      }

      await e.employees.settle(
        e.ctx,
        id,
        toDate: ago(24),
        expectedFrom: ago(30),
      );
      await expectLater(() => archive(true), biz('لم تُصرف'));
      await e.employees.paySalary(
        e.ctx,
        id: newId(),
        employeeId: id,
        amount: m('300'),
        method: null,
      );
      await archive(true);
      expect(await e.employees.watchAll().first, isEmpty);
      await archive(false, from: today);
      final a = await acc(id);
      expect(a.dues.start, today);
      expect(a.due, Money.zero());
    });

    test(
      'تكلفة الرواتب في الصندوق والتقرير: المحذوف لا يُحسب في أي يوم',
      () async {
        await e.fundCash('2000');
        final id = await employee('weekly', '300', from: ago(6));
        var a = await acc(id);
        await e.employees.paySalary(
          e.ctx,
          id: newId(),
          employeeId: id,
          from: a.dues.start,
          to: a.dues.wholeEnd,
          amount: m('300'),
          method: 'cash',
          at: at(ago(3), 12),
        );
        final bonus = newId();
        await e.employees.adjust(
          e.ctx,
          id: bonus,
          employeeId: id,
          amount: m('60'),
          deduction: false,
          note: 'عيدية',
          at: at(ago(3), 13),
        );
        Future<Money> cost(int dayAgo) async => (await e.cashbox.summary(
          at(ago(dayAgo), 0),
          at(ago(dayAgo - 1), 0),
        )).salaries;
        expect(await cost(3), m('360'));
        await e.employees.reverseEntry(e.ctx, bonus);
        expect(await cost(3), m('300'));
        expect(await cost(0), Money.zero());
        final r = await ReportsService(
          e.db,
        ).build(ReportKind.employees, period: ReportPeriod.days(ago(6), today));
        expect({
          for (final l in r.summary) l.label: l.value,
        }, containsPair('تكلفة الرواتب في الفترة', '300 ₪'));
        a = await acc(id);
        expect(a.due, Money.zero());
        expect(r.tables.single.rows.single.last, '0.00');
      },
    );
  });
}
