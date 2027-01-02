import 'package:flutter_test/flutter_test.dart';
import 'package:pharmaflow/core/dosing.dart';
import 'package:pharmaflow/core/errors.dart';
import 'package:pharmaflow/core/medical.dart';
import 'package:pharmaflow/core/money.dart';
import 'package:pharmaflow/data/repo/medical_repo.dart';
import 'package:pharmaflow/data/repo/medicine_sheet.dart';
import 'package:pharmaflow/data/repo/medicines_repo.dart';
import 'package:pharmaflow/ui/screens/medical/dose_sheet.dart';

import 'phase2_helpers.dart';

const _y2 = Age(2, AgeUnit.year);
const _y6 = Age(6, AgeUnit.year);
const _y12 = Age(12, AgeUnit.year);

/// كمية ثابتة لعمر. كل الأرقام وهمية.
DoseRule _fixed(
  double amount, {
  Age? from,
  Age? to,
  double? weightFrom,
  double? weightTo,
  String unit = 'mg',
  int times = 3,
  double? maxDaily,
  String? indication,
}) => DoseRule(
  verdict: DoseVerdict.dose,
  ageFrom: from,
  ageTo: to,
  weightFrom: weightFrom,
  weightTo: weightTo,
  byWeight: false,
  min: amount,
  max: amount,
  unit: unit,
  timesMin: times,
  timesMax: times,
  maxDaily: maxDaily ?? amount * times,
  indication: indication,
);

/// صفحة الدواء الواحدة: أين تُكتب المعلومة، ومتى تظهر، وكيف تُقرأ جرعاته.
void main() {
  group('الصياغة', () {
    test('عدد الحبات كما يُقال', () {
      String t(double n) => Counted.tablet.text(n);
      expect(t(.5), 'نصف حبة');
      expect(t(1), 'حبة واحدة');
      expect(t(1.5), 'حبة ونصف');
      expect(t(2), 'حبتين');
      expect(t(3), '3 حبات');
      expect(t(12), '12 حبة');
      expect(Counted.tablet.range(1, 2), 'حبة أو حبتين');
      expect(Counted.tablet.range(3, 5), '3 إلى 5 حبات');
    });

    test('الكمية والمرات والساعات', () {
      expect(amountText(5, 5, 'ml'), '5 مل');
      expect(amountText(5, 10, 'ml'), '5 إلى 10 مل');
      expect(amountText(1, 1, 'unit', DrugForm.sachet), 'كيس واحد');
      expect(timesText(1, 1), 'مرة واحدة باليوم');
      expect(timesText(2, 2), 'مرتين باليوم');
      expect(timesText(1, 2), 'مرة أو مرتين باليوم');
      expect(timesText(1, 4), 'حتى 4 مرات باليوم');
      expect(timesText(3, 4), '3 إلى 4 مرات باليوم');
      expect(hoursText(2), 'ساعتين');
      expect(hoursText(6), '6 ساعات');
      expect(hoursText(12), '12 ساعة');
    });

    test('جرعة لها حد أقصى خاص لا تُعدّل بالاختيار، فيضيع حدها', () {
      const syrup = DrugForm.syrup;
      final plain = _fixed(5, from: _y2, unit: 'ml');
      expect(pickableDose(plain, syrup), isTrue);
      expect(
        pickableDose(_fixed(5, from: _y2, unit: 'ml', maxDaily: 10), syrup),
        isFalse,
      );
      // بالملغ أو بالوزن أو ناقصة: في الشاشة الكاملة.
      expect(pickableDose(_fixed(5, from: _y2), syrup), isFalse);
      expect(
        pickableDose(_fixed(5, weightFrom: 10, unit: 'ml'), syrup),
        isFalse,
      );
      expect(
        pickableDose(
          const DoseRule(
            verdict: DoseVerdict.dose,
            ageFrom: _y2,
            byWeight: false,
            unit: 'ml',
          ),
          syrup,
        ),
        isFalse,
      );
      expect(
        pickableDose(
          const DoseRule(verdict: DoseVerdict.forbidden, ageTo: _y2),
          syrup,
        ),
        isTrue,
      );
    });

    test('الشراب بالمل إن عُرف تركيزه، والحبة بالحبة', () {
      final r = _fixed(160, from: _y2, to: _y6);
      const syrup = Ingredient('s', amount: 160, unit: 'mg', per: 5);
      expect(
        r.text(ingredient: syrup, form: DrugForm.syrup),
        '5 مل (160 ملغ)، 3 مرات باليوم',
      );
      expect(r.text(), '160 ملغ، 3 مرات باليوم');
      expect(r.band, 'من سنتين إلى أقل من 6 سنوات');
      // الحد اليومي هو مجموع المرات: لا يُعاد.
      expect(r.limits(), isEmpty);
    });

    test('جرعات لا تختلف إلا بالوزن تُجمع، وغيرها لا', () {
      DoseRule w(double mg, double a, double b, {int times = 3}) => _fixed(
        mg,
        from: _y2,
        to: _y12,
        weightFrom: a,
        weightTo: b,
        times: times,
      );
      expect(w(160, 11, 16).sameTable(w(240, 16, 21)), isTrue);
      expect(w(160, 11, 16).sameTable(w(240, 16, 21, times: 4)), isFalse);
      expect(
        w(160, 11, 16).sameTable(_fixed(240, from: _y2, to: _y12)),
        isFalse,
      );
    });

    test('الأعراض الجانبية: واو العطف والمرادفات، بلا تكرار الاسم', () {
      expect(splitSideEffects('غثيان، وقيء، دوار'), ['غثيان', 'قيء', 'دوخة']);
      expect(splitSideEffects('وذمة، وهن'), ['وذمة', 'وهن']);
      expect(splitSideEffects(null), isEmpty);
    });
  });

  group('أعمار الجرعات', () {
    test('جرعة الدواء الخاصة تحل محل جرعة مادته لعمرها فقط', () {
      const stop = DoseRule(verdict: DoseVerdict.doctor, ageTo: _y6);
      // للدواء جرعته من سنتين إلى 6: تحت سنتين يبقى «بإشراف طبيب».
      final left = MedicalIndex.leftOf(stop, [
        _fixed(5, from: _y2, to: _y6, unit: 'ml'),
      ]);
      expect(left.single.band, 'أقل من سنتين');
      expect(left.single.verdict, DoseVerdict.doctor);
      // وسط مدى أوسع: يبقى ما قبله وما بعده.
      const wide = DoseRule(verdict: DoseVerdict.doctor, ageTo: _y12);
      expect(
        [
          for (final r in MedicalIndex.leftOf(wide, [
            _fixed(5, from: _y2, to: _y6),
          ]))
            r.band,
        ],
        ['أقل من سنتين', 'من 6 سنوات إلى أقل من 12 سنة'],
      );
    });

    test('جرعة بالعمر وحده لا تلغي جرعة حسب الوزن', () {
      final byWeight = _fixed(160, from: _y2, to: _y6, weightFrom: 11);
      expect(MedicalIndex.leftOf(byWeight, [_fixed(5, from: _y2, to: _y6)]), [
        byWeight,
      ]);
    });

    test('جرعة لحالة لا تلغي غيرها', () {
      final general = _fixed(160, from: _y2, to: _y6);
      expect(
        MedicalIndex.leftOf(general, [
          _fixed(5, from: _y2, to: _y6, indication: 'حالة 1'),
        ]),
        [general],
      );
    });
  });

  group('صفحة الدواء', () {
    late Env e;
    late MedicalRepo repo;
    late String alpha;
    late String beta;
    setUp(() async {
      e = await Env.create();
      repo = MedicalRepo(e.db);
      alpha = await repo.saveSubstance(e.ctx, name: 'Alpha');
      beta = await repo.saveSubstance(e.ctx, name: 'Beta');
    });
    tearDown(() => e.db.close());

    Future<String> med(
      String name,
      List<Ingredient> made, {
      DrugForm? form = DrugForm.tablet,
    }) => e.meds.create(
      e.ctx,
      MedicineInput(
        tradeName: name,
        purchasePrice: const Money(500),
        salePrice: const Money(1000),
        form: form,
        ingredients: made,
      ),
    );

    Future<void> save(
      String id,
      SheetEdits edits, {
      String source = 'نشرة تجريبية',
      String? pharmacist = 'د. تجربة',
    }) async => repo.saveSheet(
      e.ctx,
      await repo.sheet(id),
      edits,
      source: source,
      pharmacist: pharmacist,
    );

    Future<String?> shown(String id, Topic t) async =>
        (await repo.index()).topic(await e.meds.get(id), t).value?.code;

    test('الحامل للمادة كلها، والرضيع والطفل لهذا الدواء وحده', () async {
      final tab = await med('Tab', [Ingredient(alpha)]);
      final cap = await med('Cap', [Ingredient(alpha)], form: DrugForm.capsule);
      final gel = await med('Gel', [Ingredient(alpha)], form: DrugForm.gel);
      expect((await repo.sheet(tab)).sharedBy, 1);
      await save(
        tab,
        const SheetEdits(
          facts: {
            Topic.pregnancy1: FactEdit(value: 'avoid'),
            Topic.infants: FactEdit(value: 'caution', detail: 'ملاحظة'),
          },
        ),
      );
      expect(await shown(tab, Topic.pregnancy1), 'avoid');
      expect(await shown(cap, Topic.pregnancy1), 'avoid');
      // كريم من نفس المادة ليس مثل الحبوب.
      expect(await shown(gel, Topic.pregnancy1), isNull);
      expect(await shown(tab, Topic.infants), 'caution');
      expect(await shown(cap, Topic.infants), isNull);
    });

    test('دواء بمادتين: كل شيء يُكتب عليه وحده', () async {
      final mix = await med('Mix', [Ingredient(alpha), Ingredient(beta)]);
      final one = await med('One', [Ingredient(alpha)]);
      await save(
        mix,
        const SheetEdits(facts: {Topic.elderly: FactEdit(value: 'ok')}),
      );
      expect(await shown(mix, Topic.elderly), 'ok');
      expect(await shown(one, Topic.elderly), isNull);
    });

    test('بلا مصدر لا يُحفظ شيء، وبلا صيدلي يبقى للمراجعة', () async {
      final id = await med('M', [Ingredient(alpha)]);
      const edits = SheetEdits(facts: {Topic.lactation: FactEdit(value: 'ok')});
      await expectLater(
        save(id, edits, source: ' '),
        throwsA(isA<BusinessException>()),
      );
      expect(await repo.all(), isEmpty);
      await save(id, edits, pharmacist: null);
      expect(await shown(id, Topic.lactation), isNull);
      expect((await repo.sheet(id)).status, SheetStatus.review);
      // اعتماد ما كُتب من قبل بلا أي تعديل.
      await save(id, const SheetEdits(), source: '');
      expect(await shown(id, Topic.lactation), 'ok');
      expect((await repo.sheet(id)).status, SheetStatus.approved);
      expect(await repo.lastPharmacist(e.ctx), 'د. تجربة');
    });

    test('تعديل ملاحظة يُبقي المصدر، وتعديل القيمة يغيّره', () async {
      final id = await med('M', [Ingredient(alpha)]);
      await save(
        id,
        const SheetEdits(facts: {Topic.elderly: FactEdit(value: 'caution')}),
        source: 'مصدر 1',
      );
      await save(
        id,
        const SheetEdits(
          facts: {
            Topic.elderly: FactEdit(
              value: 'caution',
              detail: 'ملاحظة',
              sourced: false,
            ),
          },
        ),
        source: '',
      );
      var r = (await repo.all()).single;
      expect((r.detail, r.source, r.isApproved), ('ملاحظة', 'مصدر 1', true));
      await save(
        id,
        const SheetEdits(facts: {Topic.elderly: FactEdit(value: 'avoid')}),
        source: 'مصدر 2',
      );
      r = (await repo.all()).single;
      expect((r.value, r.source), ('avoid', 'مصدر 2'));
    });

    test('مسح القيمة يعيدها غير معروف، والعامة لا تُمسح من دواء', () async {
      final id = await med('M', [Ingredient(alpha)]);
      await save(
        id,
        const SheetEdits(facts: {Topic.elderly: FactEdit(value: 'ok')}),
      );
      expect((await repo.sheet(id)).canClear(Topic.elderly), isTrue);
      await save(id, const SheetEdits(facts: {Topic.elderly: null}));
      expect(await shown(id, Topic.elderly), isNull);
      expect(await repo.all(), isEmpty);
      // معلومة لكل طرق الاستعمال يأخذ منها الكريم أيضًا.
      await repo.saveFact(
        e.ctx,
        MedicalSubject.substance(alpha),
        Topic.elderly,
        const MedicalInput(value: 'ok', source: 'x'),
      );
      expect((await repo.sheet(id)).canClear(Topic.elderly), isFalse);
    });

    test('الأعراض الجانبية نص واحد، ومصدرها القديم يبقى مع الجديد', () async {
      final id = await med('M', [Ingredient(alpha)]);
      await save(
        id,
        const SheetEdits(facts: {Topic.sideEffects: FactEdit(detail: 'نعاس')}),
        source: 'مصدر 1',
      );
      await save(
        id,
        const SheetEdits(
          facts: {Topic.sideEffects: FactEdit(detail: 'نعاس، دوخة')},
        ),
        source: 'مصدر 2',
      );
      final s = await repo.sheet(id);
      expect(s.sideEffects, ['نعاس', 'دوخة']);
      expect((await repo.all()).single.source, 'مصدر 1، ومصدر 2');
    });

    test('جرعة بالمل على الدواء، وبالملغ حسب الوزن على المادة', () async {
      final syrup = await med('Syrup', [
        Ingredient(alpha, amount: 100, unit: 'mg', per: 5),
      ], form: DrugForm.syrup);
      final tab = await med('Tab', [
        Ingredient(alpha, amount: 200, unit: 'mg'),
      ]);
      await save(
        syrup,
        SheetEdits(
          doses: [
            DoseEdit(_fixed(5, from: _y2, to: _y6, unit: 'ml')),
            DoseEdit(
              _fixed(200, from: _y6, to: _y12, weightFrom: 20, weightTo: 40),
            ),
          ],
        ),
      );
      final x = await repo.index();
      final (a, b) = (await e.meds.get(syrup), await e.meds.get(tab));
      expect(
        [for (final l in x.doses(a).lines) l.rule.text()],
        ['5 مل، 3 مرات باليوم', '200 ملغ، 3 مرات باليوم'],
      );
      // الحبوب تأخذ جرعة المادة بالوزن فقط، بالحبة.
      final only = x.doses(b).lines.single;
      expect(
        only.rule.text(
          ingredient: b.ingredientList.single,
          form: DrugForm.tablet,
        ),
        'حبة واحدة (200 ملغ)، 3 مرات باليوم',
      );
      // حذف جرعة وتعديل أخرى معًا.
      final s = await repo.sheet(syrup);
      await repo.saveSheet(
        e.ctx,
        s,
        SheetEdits(
          doses: [
            DoseEdit(
              _fixed(7.5, from: _y2, to: _y6, unit: 'ml'),
              old: s.doses.first.record,
            ),
          ],
          removed: [s.doses.last.record],
        ),
        source: 'x',
        pharmacist: 'د. تجربة',
      );
      final now = (await repo.index()).doses(a).lines.single;
      expect(now.rule.text(), '7.5 مل، 3 مرات باليوم');
      expect((await repo.index()).doses(b).lines, isEmpty);
    });

    test('الرضيع والطفل بلا معلومة: من جرعاتهما', () async {
      final id = await med('M', [Ingredient(alpha)]);
      await save(
        id,
        SheetEdits(
          doses: [
            const DoseEdit(
              DoseRule(verdict: DoseVerdict.forbidden, ageTo: _y2),
            ),
            DoseEdit(_fixed(1, from: _y6, to: _y12, unit: 'unit')),
          ],
        ),
      );
      final x = await repo.index();
      final m = await e.meds.get(id);
      expect(x.topic(m, Topic.infants).value?.code, 'avoid');
      // له جرعة من 6 سنوات فقط: لا يُقال «مناسب»، بل «انظر الجرعات».
      final child = x.topic(m, Topic.children);
      expect((child.value, child.byDose, child.known), (null, true, true));
      expect((await repo.sheet(id)).missing, [
        Patient.pregnant,
        Patient.nursing,
        Patient.elderly,
      ]);
    });

    test('شكل لدواء بلا شكل يُكتب في بطاقته', () async {
      final id = await med('M', [Ingredient(alpha)], form: null);
      final s = (await repo.sheet(id)).withForm(DrugForm.syrup);
      await repo.saveSheet(
        e.ctx,
        s,
        SheetEdits(
          form: DrugForm.syrup,
          doses: [DoseEdit(_fixed(5, from: _y2, to: _y6, unit: 'ml'))],
        ),
        source: 'x',
        pharmacist: 'د. تجربة',
      );
      final m = await e.meds.get(id);
      expect(m.drugForm, DrugForm.syrup);
      expect((await repo.index()).doses(m).lines, hasLength(1));
    });

    test('من لا يملك الصلاحية لا يكتب ولا يعتمد', () async {
      final id = await med('M', [Ingredient(alpha)]);
      const edits = SheetEdits(facts: {Topic.elderly: FactEdit(value: 'ok')});
      await expectLater(
        repo.saveSheet(
          e.cashier,
          await repo.sheet(id),
          edits,
          source: 'x',
          pharmacist: 'x',
        ),
        throwsA(isA<BusinessException>()),
      );
      expect(await repo.all(), isEmpty);
      await repo.saveSheet(
        e.pharmacist,
        await repo.sheet(id),
        edits,
        source: 'x',
        pharmacist: 'x',
      );
      expect(await shown(id, Topic.elderly), 'ok');
    });
  });
}
