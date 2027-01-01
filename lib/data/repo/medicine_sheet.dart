import 'package:drift/drift.dart';

import '../../core/dosing.dart';
import '../../core/errors.dart';
import '../../core/medical.dart';
import '../../core/session.dart';
import '../db/database.dart';
import '../live.dart';
import 'master_support.dart';
import 'medical_repo.dart';
import 'medicines_repo.dart';

enum SheetStatus {
  review('للمراجعة'),
  empty('بلا معلومات'),
  approved('معتمدة');

  const SheetStatus(this.label);
  final String label;
}

/// معلومات دواء واحد كما تُراجع وتُعدَّل في صفحة واحدة: المعتمد والمسودات.
class MedicineSheet {
  MedicineSheet(this.medicine, this.index, this._shares);
  final Medicine medicine;

  /// كل المعلومات، المعتمد منها وما ينتظر الاعتماد.
  final MedicalIndex index;

  /// أدوية كل مادة وطريقة استعمال ([MedicalIndex.shareKey]).
  final Map<String, Set<String>> _shares;

  /// كم دواء آخر يظهر عليه ما يُكتب على مادة هذا الدواء.
  int get sharedBy => (_shares[index.shareKey(medicine)] ?? const {})
      .where((id) => id != medicine.id)
      .length;

  /// الصفحة نفسها بعد اختيار شكل لدواء بلا شكل.
  MedicineSheet withForm(DrugForm f) =>
      MedicineSheet(medicine.copyWith(form: Value(f.name)), index, _shares);

  late final Map<Topic, TopicAnswer> answers = {
    for (final t in Topic.values) t: index.topic(medicine, t),
  };
  late final List<DoseLine> doses = index.doses(medicine).lines;

  late final List<String> sideEffects = {
    for (final r in answers[Topic.sideEffects]!.records)
      ...splitSideEffects(r.detail),
  }.toList();

  /// كل معلومة تظهر في الصفحة.
  late final List<MedicalRecord> records = {
    for (final a in answers.values) ...a.records,
    for (final d in doses) d.record,
  }.toList();

  late final List<MedicalRecord> drafts = [
    for (final r in records)
      if (!r.isApproved) r,
  ];

  SheetStatus get status => records.isEmpty
      ? SheetStatus.empty
      : drafts.isEmpty
      ? SheetStatus.approved
      : SheetStatus.review;

  /// من لم يُكتب عنه شيء بعد.
  List<Patient> get missing => [
    for (final p in Patient.values)
      if (p.topics.any((t) => !answers[t]!.known)) p,
  ];

  /// أين تُكتب قيمة جديدة، وما المكتوب هناك الآن.
  ///
  /// تُكتب على المادة لطريقة الاستعمال هذه، فتظهر على كل أدويتها. الرضيع
  /// والطفل يختلفان بين شراب وحبة من نفس المادة، فيُكتبان على الدواء وحده،
  /// ومثلهما دواء بأكثر من مادة أو له معلومته الخاصة.
  ({MedicalSubject subject, DrugRoute? route, List<MedicalRecord> old}) place(
    Topic t,
  ) {
    final shown = answers[t]!.records.where((r) => r.kind == 'fact');
    final own = [
      for (final r in shown)
        if (!r.isSubstance) r,
    ];
    final made = medicine.ingredientList;
    final route = medicine.drugForm?.route;
    if (own.isNotEmpty ||
        t == Topic.infants ||
        t == Topic.children ||
        made.length != 1 ||
        route == null) {
      return (
        subject: MedicalSubject.medicine(medicine.id),
        route: null,
        old: own,
      );
    }
    final exact = [
      for (final r in shown)
        if (r.route == route.name) r,
    ];
    return (
      subject: MedicalSubject.substance(
        exact.firstOrNull?.subjectId ?? made.single.substanceId,
      ),
      route: route,
      old: exact,
    );
  }

  /// مسح القيمة يعيدها «غير معروف» لهذا الدواء، ولا يمس معلومة عامة يأخذ منها
  /// غيره.
  bool canClear(Topic t) {
    final shown = answers[t]!.records;
    return shown.isNotEmpty && place(t).old.length == shown.length;
  }

  /// جرعة حسب الوزن بالملغ لا تتغير بين أدوية المادة، فتُكتب عليها.
  MedicalSubject doseSubject(DoseRule r) {
    final made = medicine.ingredientList;
    return r.verdict == DoseVerdict.dose &&
            r.needsWeight &&
            strengthUnitLabels.containsKey(r.unit) &&
            made.length == 1 &&
            medicine.drugForm?.route != null
        ? MedicalSubject.substance(made.single.substanceId)
        : MedicalSubject.medicine(medicine.id);
  }
}

/// قيمة موضوع بعد تعديله. [sourced] = محتوى جديد يحتاج مصدرًا جديدًا، لا
/// ملاحظة عُدلت صياغتها.
class FactEdit {
  const FactEdit({this.value, this.detail, this.sourced = true});
  final String? value;
  final String? detail;
  final bool sourced;
}

class DoseEdit {
  const DoseEdit(this.rule, {this.old});
  final DoseRule rule;
  final MedicalRecord? old;
}

/// ما تغيّر في الصفحة. ما لم يتغيّر لا يُذكر.
class SheetEdits {
  const SheetEdits({
    this.form,
    this.facts = const {},
    this.doses = const [],
    this.removed = const [],
  });

  /// شكل الدواء إن لم يكن مكتوبًا في بطاقته.
  final DrugForm? form;

  /// null = تُمسح المعلومة.
  final Map<Topic, FactEdit?> facts;
  final List<DoseEdit> doses;

  /// جرعات تُحذف.
  final List<MedicalRecord> removed;

  bool get isEmpty =>
      form == null && facts.isEmpty && doses.isEmpty && removed.isEmpty;

  bool get needsSource =>
      doses.isNotEmpty || facts.values.any((f) => f != null && f.sourced);
}

extension MedicineSheets on MedicalRepo {
  /// صفحات كل الأدوية حسب الاسم. المخفي منها عند [hidden] فقط.
  Future<List<MedicineSheet>> sheets({bool hidden = false}) async {
    final q = db.select(db.medicines)
      ..orderBy([(t) => OrderingTerm.asc(t.tradeName.lower())]);
    if (!hidden) q.where((t) => t.archived.equals(false));
    final meds = await q.get();
    final index = MedicalIndex(
      substances: await db.select(db.substances).get(),
      records: await all(),
    );
    final shares = <String, Set<String>>{};
    for (final m in meds) {
      if (m.archived) continue;
      if (index.shareKey(m) case final k?) (shares[k] ??= {}).add(m.id);
    }
    return [for (final m in meds) MedicineSheet(m, index, shares)];
  }

  Future<MedicineSheet> sheet(String medicineId) async =>
      (await sheets(hidden: true))
          .firstWhere((s) => s.medicine.id == medicineId);

  Future<bool> hasDrafts(String medicineId) async =>
      (await sheet(medicineId)).drafts.isNotEmpty;

  Stream<List<MedicineSheet>> watchSheets() =>
      liveQuery(db, [db.medicines, db.substances, db.medicalInfo], sheets);

  /// آخر اسم صيدلي اعتمد به هذا المستخدم، فلا يُكتب مع كل دواء.
  Future<String?> lastPharmacist(SessionContext ctx) async {
    final row =
        await (db.select(db.medicalInfo)
              ..where(
                (t) =>
                    t.approvedBy.equals(ctx.userId) &
                    t.approvedName.isNotNull(),
              )
              ..orderBy([(t) => OrderingTerm.desc(t.approvedAt)])
              ..limit(1))
            .getSingleOrNull();
    return row?.approvedName;
  }

  /// يحفظ ما تغيّر في صفحة الدواء دفعة واحدة. [source] مصدر الجديد، ومع
  /// [pharmacist] تُعتمد كل معلومة في الصفحة كما عُرضت.
  Future<void> saveSheet(
    SessionContext ctx,
    MedicineSheet sheet,
    SheetEdits edits, {
    String source = '',
    String? pharmacist,
  }) => db.transaction(() async {
    final m = sheet.medicine;
    if (edits.needsSource && clean(source) == null) {
      throw const BusinessException('اختر المصدر: من أين هذه المعلومات؟');
    }
    if (edits.form != null) {
      await MedicinesRepo(
        db,
        clock: clock,
      ).classify(ctx, m.id, form: edits.form);
    }
    final written = <String>{};
    final gone = <String>{};
    Future<void> drop(MedicalRecord r) async {
      await remove(ctx, r);
      gone.add(r.id);
    }

    for (final MapEntry(key: topic, value: edit) in edits.facts.entries) {
      final place = sheet.place(topic);
      // نسختان من جهازين لنفس المعلومة: تبقى واحدة.
      for (final r in place.old.skip(edit == null ? 0 : 1)) {
        await drop(r);
      }
      if (edit == null) continue;
      final old = place.old.firstOrNull;
      final shown = sheet.answers[topic]!.records.firstOrNull;
      final keep = topic.isText || !edit.sourced ? shown : null;
      written.add(
        await saveFact(
          ctx,
          place.subject,
          topic,
          MedicalInput(
            value: edit.value,
            detail: edit.detail,
            route: place.route,
            source: {
              ?keep?.source,
              if (edit.sourced) source.trim(),
            }.join('، و'),
            sourceUrl: keep?.sourceUrl,
          ),
          old: old,
        ),
      );
      if (old != null) gone.add(old.id);
    }
    for (final r in edits.removed) {
      await drop(r);
    }
    for (final d in edits.doses) {
      final old = d.old;
      final subject = old == null
          ? sheet.doseSubject(d.rule)
          : old.isSubstance
          ? MedicalSubject.substance(old.subjectId)
          : MedicalSubject.medicine(old.subjectId);
      written.add(
        await saveDose(
          ctx,
          subject,
          d.rule,
          MedicalInput(
            detail: old?.detail,
            route: subject.isMedicine ? null : m.drugForm?.route,
            source: source,
          ),
          old: old,
        ),
      );
      if (old != null) gone.add(old.id);
    }
    if (pharmacist == null) return;
    await approve(ctx, [
      for (final r in sheet.drafts)
        if (!gone.contains(r.id)) r,
      for (final r in await all())
        if (written.contains(r.id)) r,
    ], pharmacist: pharmacist);
  });
}
