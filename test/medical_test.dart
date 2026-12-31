import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pharmaflow/core/dosing.dart';
import 'package:pharmaflow/core/errors.dart';
import 'package:pharmaflow/core/medical.dart';
import 'package:pharmaflow/core/money.dart';
import 'package:pharmaflow/data/db/database.dart';
import 'package:pharmaflow/data/import/medical_import.dart';
import 'package:pharmaflow/data/import/xlsx.dart';
import 'package:pharmaflow/data/repo/medical_repo.dart';
import 'package:pharmaflow/data/repo/medicines_repo.dart';
import 'package:pharmaflow/sync/remote_store.dart';
import 'package:pharmaflow/sync/sync_engine.dart';

import 'fake_remote.dart';
import 'phase2_helpers.dart';

/// كل المواد والأرقام هنا وهمية، لفحص الحساب والقواعد فقط.
void main() {
  group('حساب جرعة الطفل', () {
    const months6 = Age(6, AgeUnit.month);
    const years12 = Age(12, AgeUnit.year);

    /// 10–15 ملغ/كغ كل مرة، حتى 4 مرات، وأقصى حد 500 للمرة و2000 باليوم.
    DoseRule byWeight({String? indication, double? maxDailyPerKg}) => DoseRule(
      verdict: DoseVerdict.dose,
      indication: indication,
      ageFrom: months6,
      ageTo: years12,
      min: 10,
      max: 15,
      timesMin: 3,
      timesMax: 4,
      maxSingle: 500,
      maxDaily: 2000,
      maxDailyPerKg: maxDailyPerKg,
    );
    const syrup = Ingredient('s', amount: 120, unit: 'mg', per: 5);
    const age = Age(3, AgeUnit.year);

    test('الجرعة بالوزن لا تُعطى بالعمر وحده', () {
      final a = childDose([byWeight()], age: age);
      expect(a.askWeight, isTrue);
      expect(a.doses, isEmpty);
    });

    test('ملغ ثم مل حسب التركيز، والتقريب للأسفل', () {
      final d = childDose(
        [byWeight()],
        age: age,
        weightKg: 14,
        ingredient: syrup,
        form: DrugForm.syrup,
      ).doses.single;
      expect((d.low, d.high), (140, 210));
      // 210 ملغ = 8.75 مل: يُقاس 8.7 ولا يتجاوز.
      expect(d.measure, '5.9 إلى 8.7 مل');
      expect(d.dailyMax, 2000);
      expect(d.capped, isFalse);
    });

    test('طفل ثقيل: الحد الأقصى للمرة ولليوم يغلب الوزن', () {
      final d = childDose([byWeight()], age: age, weightKg: 60).doses.single;
      expect((d.low, d.high, d.capped), (500, 500, true));
      final k = childDose(
        [byWeight(maxDailyPerKg: 40)],
        age: age,
        weightKg: 10,
      ).doses.single;
      // 40 ملغ/كغ باليوم على 4 مرات = 100 للمرة، أقل من 150.
      expect((k.high, k.dailyMax, k.capped), (100, 400, true));
    });

    test('خارج العمر: لا جرعة، والحد الأعلى للعمر غير داخل', () {
      for (final a in const [
        Age(5, AgeUnit.month),
        Age(12, AgeUnit.year),
        Age(15, AgeUnit.year),
      ]) {
        expect(childDose([byWeight()], age: a, weightKg: 20).nothing, isTrue);
      }
    });

    test('ممنوع وبإشراف طبيب يلغيان الجرعة', () {
      const ban = DoseRule(
        verdict: DoseVerdict.forbidden,
        ageTo: Age(4, AgeUnit.year),
      );
      // ممنوع بالعمر وحده لا يحتاج وزنًا.
      final a = childDose([byWeight(), ban], age: age);
      expect(a.doses, isEmpty);
      expect(a.stops, [ban]);
      expect(a.askWeight, isFalse);
      const doctor = DoseRule(verdict: DoseVerdict.doctor, weightTo: 8);
      expect(
        childDose([byWeight(), doctor], age: age, weightKg: 7).doses,
        isEmpty,
      );
      expect(
        childDose([byWeight(), doctor], age: age, weightKg: 9).doses,
        hasLength(1),
      );
      // ممنوع لحالة واحدة لا يلغي الحالات الأخرى.
      const oneCase = DoseRule(
        verdict: DoseVerdict.forbidden,
        indication: 'حالة 1',
        ageTo: years12,
      );
      final two = childDose(
        [
          byWeight(indication: 'حالة 1'),
          byWeight(indication: 'حالة 2'),
          oneCase,
        ],
        age: age,
        weightKg: 14,
      );
      expect(two.doses.single.rule.indication, 'حالة 2');
      expect(two.stops, [oneCase]);
    });

    test('جرعة اليوم تُقسم على المرات', () {
      const r = DoseRule(
        verdict: DoseVerdict.dose,
        ageFrom: months6,
        perDay: true,
        min: 30,
        max: 30,
        timesMin: 3,
        timesMax: 3,
        maxDaily: 1500,
      );
      expect(r.problems(), isEmpty);
      final d = childDose([r], age: age, weightKg: 10).doses.single;
      expect((d.low, d.high), (100, 100));
      expect(d.amount, '100 ملغ');
    });

    test('الحبوب: عدد كامل فقط، وما لا يساوي حبة يُقال', () {
      ChildDose of(double mg, double kg) => childDose(
        [byWeight()],
        age: age,
        weightKg: kg,
        ingredient: Ingredient('s', amount: mg, unit: 'mg'),
        form: DrugForm.tablet,
      ).doses.single;
      expect(of(250, 20).measure, '1 حبة');
      final none = of(500, 20);
      expect(none.measure, isNull);
      expect(none.measureNote, contains('لا تساوي'));
    });

    test('بدون تركيز أو بوحدة أخرى: ملغ فقط مع السبب', () {
      final d = childDose([byWeight()], age: age, weightKg: 10).doses.single;
      expect(d.measure, isNull);
      expect(d.measureNote, contains('تركيز'));
      final iu = childDose(
        [byWeight()],
        age: age,
        weightKg: 10,
        ingredient: const Ingredient('s', amount: 100, unit: 'IU', per: 5),
      ).doses.single;
      expect(iu.measure, isNull);
    });

    test('قاعدة ناقصة أو متناقضة لا تُحفظ ولا تُحسب', () {
      const noMax = DoseRule(
        verdict: DoseVerdict.dose,
        ageFrom: months6,
        min: 10,
        max: 15,
        timesMin: 1,
        timesMax: 3,
        maxDailyPerKg: 60,
      );
      expect(noMax.problems().single, contains('حدًا أقصى'));
      expect(childDose([noMax], age: age, weightKg: 10).nothing, isTrue);
      expect(
        const DoseRule(verdict: DoseVerdict.dose).problems(),
        hasLength(greaterThan(3)),
      );
      expect(
        const DoseRule(
          verdict: DoseVerdict.forbidden,
          ageFrom: years12,
          ageTo: months6,
        ).problems(),
        hasLength(1),
      );
    });

    test('القاعدة ترجع من JSON كما هي، وحكم مجهول = طبيب', () {
      final r = byWeight(indication: 'س', maxDailyPerKg: 60);
      final back = DoseRule.fromJson('dose', r.toJson());
      expect(back.toJson(), r.toJson());
      expect(back.summary, r.summary);
      expect(DoseRule.fromJson('new', const {}).verdict, DoseVerdict.doctor);
    });
  });

  test('قراءة التركيز ومقارنته', () {
    String? s(String t) => parseStrengths(t)
        ?.map((x) => Ingredient('', amount: x.amount, unit: x.unit, per: x.per))
        .map((i) => i.strength)
        .join(' + ');
    expect(s('500 mg'), '500 ملغ');
    expect(s('٢٥٠ملغ/٥مل'), '250 ملغ/5 مل');
    expect(s('400mg + 57mg/5ml'), '400 ملغ/5 مل + 57 ملغ/5 مل');
    expect(s('1%'), '1%');
    expect(s('10mg/ml'), '10 ملغ/ مل');
    for (final bad in ['', '500', 'mg', '0mg', '5mg/0ml', '1%/5ml', '5 حبات']) {
      expect(parseStrengths(bad), isNull, reason: bad);
    }
    const a = Ingredient('x', amount: 250, unit: 'mg', per: 5);
    expect(
      a.sameStrength(const Ingredient('x', amount: 0.05, unit: 'g', per: 1)),
      isTrue,
    );
    expect(
      a.sameStrength(const Ingredient('x', amount: 250, unit: 'mg')),
      false,
    );
    expect(a.sameStrength(const Ingredient('x')), false);
  });

  group('المعلومات والاعتماد', () {
    late Env e;
    late MedicalRepo repo;
    late String alpha;
    late String beta;
    setUp(() async {
      e = await Env.create();
      repo = MedicalRepo(e.db);
      alpha = await repo.saveSubstance(e.ctx, name: 'Alpha', aliases: 'ألفا');
      beta = await repo.saveSubstance(e.ctx, name: 'Beta');
    });
    tearDown(() => e.db.close());

    MedicalInput input(String? value, {String? detail, DrugRoute? route}) =>
        MedicalInput(
          value: value,
          detail: detail,
          route: route,
          source: 'نشرة تجريبية',
        );
    Future<MedicalRecord> record(String id) async =>
        (await repo.all()).firstWhere((r) => r.id == id);
    Future<void> approve(String id) async =>
        repo.approve(e.ctx, [await record(id)], pharmacist: 'د. تجربة');
    Future<Medicine> med(
      String name,
      List<Ingredient> made, {
      DrugForm? form = DrugForm.tablet,
    }) async => e.meds.get(
      await e.meds.create(
        e.ctx,
        MedicineInput(
          tradeName: name,
          purchasePrice: const Money(500),
          salePrice: const Money(1000),
          form: form,
          ingredients: made,
        ),
      ),
    );

    test('بلا مصدر لا تُحفظ، ورابط خاطئ يُرفض، والمكرر يُرفض', () async {
      final s = MedicalSubject.substance(alpha);
      await expectLater(
        repo.saveFact(
          e.ctx,
          s,
          Topic.lactation,
          const MedicalInput(value: 'ok', source: '  '),
        ),
        throwsA(isA<BusinessException>()),
      );
      await expectLater(
        repo.saveFact(
          e.ctx,
          s,
          Topic.lactation,
          const MedicalInput(value: 'ok', source: 'x', sourceUrl: 'abc'),
        ),
        throwsA(isA<BusinessException>()),
      );
      await repo.saveFact(
        e.ctx,
        s,
        Topic.lactation,
        const MedicalInput(value: 'ok', source: 'x', sourceUrl: 'https://a.ps'),
      );
      await expectLater(
        repo.saveFact(e.ctx, s, Topic.lactation, input('avoid')),
        throwsA(isA<BusinessException>()),
      );
      // خاصية تختلف بين الشركات لا تُكتب على المادة.
      await expectLater(
        repo.saveFact(e.ctx, s, Topic.sugar, input('no')),
        throwsA(isA<BusinessException>()),
      );
      await expectLater(
        repo.saveSubstance(e.ctx, name: 'ألفا'),
        throwsA(isA<BusinessException>()),
      );
    });

    test('المسودة لا تظهر، والاعتماد يسقط مع أي تعديل', () async {
      final m = await med('M', [Ingredient(alpha)]);
      final id = await repo.saveFact(
        e.ctx,
        MedicalSubject.substance(alpha),
        Topic.pregnancy1,
        input('ok'),
      );
      Future<String?> shown() async =>
          (await repo.index()).topic(m, Topic.pregnancy1).value?.code;
      expect(await shown(), isNull);
      final seen = await record(id);
      await approve(id);
      expect(await shown(), 'ok');
      // صيدلي آخر فتح النسخة القديمة: لا يعتمد ما لم يره.
      await expectLater(
        repo.approve(e.ctx, [seen], pharmacist: 'x'),
        throwsA(isA<BusinessException>()),
      );
      await repo.saveFact(
        e.ctx,
        MedicalSubject.substance(alpha),
        Topic.pregnancy1,
        input('caution'),
        old: await record(id),
      );
      expect(await shown(), isNull);
      expect(await repo.watchPending().first, hasLength(1));
      await approve(id);
      expect(await shown(), 'caution');
      await repo.withdraw(e.ctx, await record(id));
      expect(await shown(), isNull);
    });

    test('الكاشير لا يكتب ولا يعتمد', () async {
      final s = MedicalSubject.substance(alpha);
      await expectLater(
        repo.saveFact(e.cashier, s, Topic.heart, input('ok')),
        throwsA(isA<BusinessException>()),
      );
      final id = await repo.saveFact(e.ctx, s, Topic.heart, input('ok'));
      await expectLater(
        repo.approve(e.cashier, [await record(id)], pharmacist: 'x'),
        throwsA(isA<BusinessException>()),
      );
      await repo.approve(e.pharmacist, [await record(id)], pharmacist: 'x');
    });

    test('دواء بمادتين: الأشد يظهر، و«مناسب» يحتاج المادتين', () async {
      final m = await med('AB', [Ingredient(alpha), Ingredient(beta)]);
      final a = await repo.saveFact(
        e.ctx,
        MedicalSubject.substance(alpha),
        Topic.kidney,
        input('ok'),
      );
      await approve(a);
      var t = (await repo.index()).topic(m, Topic.kidney);
      expect(t.value, isNull);
      expect(t.missing, ['Beta']);
      expect((await repo.index()).matches(m, {Topic.kidney: 'ok'}), isFalse);
      final b = await repo.saveFact(
        e.ctx,
        MedicalSubject.substance(beta),
        Topic.kidney,
        input('avoid'),
      );
      await approve(b);
      t = (await repo.index()).topic(m, Topic.kidney);
      expect(t.value!.code, 'avoid');
      // المكتوب على الدواء نفسه يحل محل المادتين.
      final own = await repo.saveFact(
        e.ctx,
        MedicalSubject.medicine(m.id),
        Topic.kidney,
        input('caution'),
      );
      await approve(own);
      expect(
        (await repo.index()).topic(m, Topic.kidney).value!.code,
        'caution',
      );
    });

    test('معلومة لطريقة استعمال لا تظهر على غيرها', () async {
      final tab = await med('T', [Ingredient(alpha)]);
      final gel = await med('G', [Ingredient(alpha)], form: DrugForm.gel);
      final id = await repo.saveFact(
        e.ctx,
        MedicalSubject.substance(alpha),
        Topic.drowsiness,
        input('yes', route: DrugRoute.oral),
      );
      await approve(id);
      final i = await repo.index();
      expect(i.topic(tab, Topic.drowsiness).value?.code, 'yes');
      expect(i.topic(gel, Topic.drowsiness).value, isNull);
    });

    test('تنبيهات السلة: التداخل والمادة المكررة، والأشد أولًا', () async {
      final a = await med('A', [Ingredient(alpha)]);
      final b = await med('B', [Ingredient(beta)]);
      final a2 = await med('A2', [Ingredient(alpha)]);
      final cream = await med('C', [Ingredient(alpha)], form: DrugForm.cream);
      final id = await repo.saveInteraction(
        e.ctx,
        beta,
        alpha,
        Severity.major,
        input(null, detail: 'شرح'),
      );
      expect(await repo.cartAlerts([a.id, b.id]), isEmpty);
      await approve(id);
      await expectLater(
        repo.saveInteraction(
          e.ctx,
          alpha,
          beta,
          Severity.minor,
          input(null, detail: 'معكوس'),
        ),
        throwsA(isA<BusinessException>()),
      );
      final hit = (await repo.cartAlerts([a.id, b.id])).single;
      expect((hit.blocks, hit.detail), (true, 'شرح'));
      final all = await repo.cartAlerts([a2.id, a.id, b.id]);
      expect(all, hasLength(3));
      expect(all.first.tone, Tone.bad);
      expect(all.last.title, contains('نفس المادة مرتين'));
      // كريم وحبوب: لا تكرار على الجسم كله.
      expect(await repo.cartAlerts([a.id, cream.id]), isEmpty);
      expect((await repo.index()).interactionsOf(a).single.$1, 'Beta');
    });

    test('البدائل: التركيز والشكل، والتركيز المجهول ليس مكافئًا', () async {
      Ingredient i(double? mg) =>
          Ingredient(alpha, amount: mg, unit: mg == null ? null : 'mg');
      final m = await med('Zetamol', [i(500)]);
      await med('Same', [Ingredient(alpha, amount: 0.5, unit: 'g')]);
      await med('Capsule', [i(500)], form: DrugForm.capsule);
      await med('Weak', [i(250)]);
      await med('Unknown', [i(null)]);
      await med('Mix', [i(500), Ingredient(beta)]);
      await med('Zetanol', [Ingredient(beta)]);
      final all = await e.db.select(e.db.medicines).get();
      final x = await repo.index();
      expect(
        {for (final (o, l) in x.alternatives(m, all)) o.tradeName: l},
        {
          'Same': MatchLevel.equivalent,
          'Capsule': MatchLevel.sameStrength,
          'Weak': MatchLevel.sameSubstance,
          'Unknown': MatchLevel.sameSubstance,
        },
      );
      expect(
        [for (final o in x.similarNames(m, all)) o.tradeName],
        ['Zetanol'],
      );
    });

    test('جرعة المادة لنفس طريقة الاستعمال، ولا تُطبق على دواء مركب', () async {
      const rule = DoseRule(
        verdict: DoseVerdict.dose,
        ageFrom: Age(1, AgeUnit.year),
        min: 10,
        max: 10,
        timesMin: 3,
        timesMax: 3,
        maxDaily: 1000,
      );
      final s = MedicalSubject.substance(alpha);
      await expectLater(
        repo.saveDose(e.ctx, s, rule, input(null)),
        throwsA(isA<BusinessException>()),
        reason: 'بلا طريقة استعمال',
      );
      final id = await repo.saveDose(
        e.ctx,
        s,
        rule,
        input(null, route: DrugRoute.oral),
      );
      final syrup = await med('S', [
        Ingredient(alpha, amount: 100, unit: 'mg', per: 5),
      ], form: DrugForm.syrup);
      const age = Age(2, AgeUnit.year);
      expect((await repo.index()).doseRecords(syrup).records, isEmpty);
      await approve(id);
      final x = await repo.index();
      expect(x.childDoseOf(syrup, age, 12).doses.single.measure, '6 مل');
      final sup = await med('P', [
        Ingredient(alpha),
      ], form: DrugForm.suppository);
      expect(x.doseRecords(sup).records, isEmpty);
      final mix = await med('X', [Ingredient(alpha), Ingredient(beta)]);
      expect(x.doseRecords(mix).why, contains('أكثر من مادة'));
      await expectLater(
        repo.saveDose(
          e.ctx,
          MedicalSubject.medicine(mix.id),
          rule,
          input(null),
        ),
        throwsA(isA<BusinessException>()),
        reason: 'ملغ لدواء بمادتين',
      );
    });

    test('ملف Excel: مسودات بمصدرها، وتكرار الرفع لا يغيّر شيئًا', () async {
      final m = await med('Alphadol', [Ingredient(alpha)]);
      final imp = MedicalImporter(e.db);
      List<List<String>> sheet(List<List<String>> rows) =>
          readXlsx(writeXlsx([medicalColumns, ...rows]));
      final good = sheet([
        ['Alpha', '', 'الرضاعة', 'مناسب', '', '', 'نشرة', ''],
        ['Alphadol', '', 'يحتوي على سكر', 'لا', '', '', 'العلبة', ''],
        ['Gamma', '', 'تداخل مع مادة أخرى', 'خطير', 'ألفا', 'شرح', 'مرجع', ''],
      ]);
      expect(MedicalImporter.matches(good), isTrue);
      final plan = await imp.plan(good);
      expect(plan.errors, isEmpty);
      expect(plan.added, 3);
      expect(plan.newSubstances, ['Gamma']);
      expect(await imp.apply(e.ctx, plan), 3);
      expect((await repo.all()).every((r) => !r.isApproved), isTrue);
      await repo.approve(e.ctx, await repo.all(), pharmacist: 'x');
      expect((await repo.index()).topic(m, Topic.sugar).value!.code, 'no');

      final file = await imp.export();
      // لفتح الملف في برنامج جداول حقيقي.
      final dir = Platform.environment['XLSX_OUT'];
      if (dir != null) File('$dir/medical.xlsx').writeAsBytesSync(file);
      final again = await imp.plan(readXlsx(file));
      expect(again.errors, isEmpty);
      expect(again.rows, isEmpty);
      expect(again.unchanged, 3);

      final bad = await imp.plan(
        sheet([
          ['Alpha', '', 'الرضاعة', 'مناسب', '', '', '', ''],
          ['Alpha', '', 'الرضاعة', 'أكيد', '', '', 'x', ''],
          ['Alpha', '', 'يحتوي على سكر', 'لا', '', '', 'x', ''],
          ['Alpha', '', 'شي', 'لا', '', '', 'x', ''],
          ['Alpha', '', 'تداخل مع مادة أخرى', 'خطير', 'Alpha', 'ش', 'x', ''],
        ]),
      );
      expect(bad.errors, hasLength(5));
      expect(bad.ok, isFalse);

      final change = await imp.plan(
        sheet([
          ['ألفا', '', 'الرضاعة', 'غير مناسب', '', '', 'نشرة', ''],
        ]),
      );
      expect((change.changed, change.unapproved), (1, 1));
      await imp.apply(e.ctx, change);
      expect((await repo.index()).topic(m, Topic.lactation).value, isNull);
    });
  });

  group('المزامنة', () {
    late _OldRules remote;
    late Env a;
    late Env b;
    setUp(() async {
      remote = _OldRules();
      a = await Env.create();
      b = await Env.create();
    });
    tearDown(() async {
      await a.db.close();
      await b.db.close();
    });

    test('قواعد قديمة لا توقف باقي الرفع، وبعد نشرها يصل الاعتماد', () async {
      final ra = MedicalRepo(a.db);
      final id = await ra.saveSubstance(a.ctx, name: 'Alpha');
      final fact = await ra.saveFact(
        a.ctx,
        MedicalSubject.substance(id),
        Topic.liver,
        const MedicalInput(value: 'caution', source: 'نشرة'),
      );
      await ra.approve(a.ctx, await ra.all(), pharmacist: 'د. تجربة');
      final med = await a.medicine('Panadol');
      await a.opening(med, 5);
      final engine = SyncEngine(a.db, remote);
      final r = await engine.syncAll();
      expect(r.status, SyncRunStatus.completed);
      expect(remote.docs.keys, contains('medicines/$med'));
      expect(remote.docs.keys.where((k) => k.contains('medical')), isEmpty);
      final waiting = await (a.db.select(
        a.db.syncOutbox,
      )..where((t) => t.status.equals('pending'))).get();
      expect(waiting.map((w) => w.entityTable).toSet(), {
        'substances',
        'medical_info',
      });
      expect(waiting.map((w) => w.lastError).nonNulls.first, contains('قواعد'));

      remote.published = true;
      await engine.syncAll();
      await SyncEngine(b.db, remote).syncAll();
      final got = (await MedicalRepo(b.db).all()).single;
      expect(
        (got.id, got.isApproved, got.approvedName),
        (fact, true, 'د. تجربة'),
      );
    });

    test(
      'جهاز استلم الدواء وهو قديم يأخذ أعمدته الجديدة بعد التحديث',
      () async {
        remote.published = true;
        final id = await a.medicine('Panadol');
        await a.meds.classify(
          a.ctx,
          id,
          category: 'analgesic',
          form: DrugForm.tablet,
        );
        await SyncEngine(a.db, remote).syncAll();
        final engine = SyncEngine(b.db, remote);
        await engine.syncAll();
        // كما لو استلمه إصدار لا يعرف العمودين.
        await b.db.customStatement('DROP TRIGGER trg_medicines_rev');
        await b.db.customStatement(
          'UPDATE medicines SET category = NULL, form = NULL',
        );
        await b.db.customStatement(
          "DELETE FROM app_settings WHERE key LIKE 'pull_cursor%'",
        );
        await engine.syncAll();
        final m = await b.meds.get(id);
        expect((m.category, m.form), ('analgesic', 'tablet'));
        // تعديل من الجهاز الثاني لا يمحو شيئًا، والحماية رجعت.
        await expectLater(
          b.db.customStatement('UPDATE medicines SET trade_name = trade_name'),
          throwsA(anything),
        );
      },
    );
  });
}

/// خادم قواعده من قبل 2.1.0 حتى [published].
class _OldRules extends FakeRemoteStore {
  bool published = false;

  @override
  Future<PushResult> pushMaster({
    required String collection,
    required String id,
    required Map<String, Object?> data,
    required String hash,
    required int baseRev,
  }) {
    if (!published &&
        (collection == 'substances' || collection == 'medical_info')) {
      throw Exception(
        '[cloud_firestore/permission-denied] Missing permissions',
      );
    }
    return super.pushMaster(
      collection: collection,
      id: id,
      data: data,
      hash: hash,
      baseRev: baseRev,
    );
  }
}
