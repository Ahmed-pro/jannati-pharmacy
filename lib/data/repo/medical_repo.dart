import 'dart:convert';

import 'package:drift/drift.dart';

import '../../core/clock.dart';
import '../../core/dosing.dart';
import '../../core/errors.dart';
import '../../core/ids.dart';
import '../../core/medical.dart';
import '../../core/permissions.dart';
import '../../core/session.dart';
import '../db/database.dart';
import 'audit.dart';
import 'master_support.dart';
import 'medical_index.dart';

export 'medical_index.dart';

/// على ماذا تُكتب المعلومة: مادة فعالة (تظهر على كل أدويتها) أو دواء بعينه.
class MedicalSubject {
  const MedicalSubject.substance(this.id) : isMedicine = false;
  const MedicalSubject.medicine(this.id) : isMedicine = true;
  final String id;
  final bool isMedicine;
  String get type => isMedicine ? 'medicine' : 'substance';
}

/// ما يكتبه المستخدم في معلومة: القيمة والنص والمصدر.
class MedicalInput {
  const MedicalInput({
    this.value,
    this.detail,
    this.route,
    required this.source,
    this.sourceUrl,
  });
  final String? value;
  final String? detail;
  final DrugRoute? route;
  final String source;
  final String? sourceUrl;
}

/// المعلومات الطبية: كل معلومة بمصدرها، وتظهر للموظفين بعد اعتماد صيدلي فقط.
class MedicalRepo {
  MedicalRepo(this.db, {this.clock = const Clock()})
    : audit = AuditLogger(db, clock: clock);

  final AppDatabase db;
  final Clock clock;
  final AuditLogger audit;

  // ───────────────────────── المواد الفعالة ─────────────────────────

  Future<List<Substance>> substances() =>
      (db.select(db.substances)
            ..where((t) => t.archived.equals(false))
            ..orderBy([(t) => OrderingTerm.asc(t.name.lower())]))
          .get();

  static Iterable<String> _keys(Substance s) =>
      [s.name, ...?s.aliases?.split(RegExp('[,،]'))].map(nameKey);

  /// المادة بهذا الاسم أو بأحد أسمائها الأخرى، أو null.
  static Substance? findIn(List<Substance> list, String name) {
    final key = nameKey(name);
    return list.where((s) => nameKey(s.name) == key).firstOrNull ??
        list.where((s) => _keys(s).contains(key)).firstOrNull;
  }

  Future<String> saveSubstance(
    SessionContext ctx, {
    Substance? old,
    required String name,
    String? aliases,
  }) => db.transaction(() async {
    _requireEdit(ctx);
    final clear = requireText(name, 'اسم المادة الفعالة');
    if (clear.contains('+')) {
      throw const BusinessException('اكتب كل مادة فعالة لحالها، بدون +');
    }
    final others = [
      for (final s in await substances())
        if (s.id != old?.id) s,
    ];
    for (final n in [clear, ...?clean(aliases)?.split(RegExp('[,،]'))]) {
      if (n.trim().isEmpty) continue;
      if (findIn(others, n) case final s?) {
        throw BusinessException('«${n.trim()}» موجودة باسم: ${s.name}');
      }
    }
    final now = clock.nowMs();
    if (old == null) {
      final id = newId();
      await db
          .into(db.substances)
          .insert(
            SubstancesCompanion.insert(
              id: id,
              createdAt: now,
              createdBy: ctx.userId,
              deviceId: ctx.deviceId,
              updatedAt: now,
              updatedBy: ctx.userId,
              updatedDeviceId: ctx.deviceId,
              name: clear,
              aliases: Value(clean(aliases)),
            ),
          );
      return id;
    }
    final n =
        await (db.update(
          db.substances,
        )..where((t) => t.id.equals(old.id) & t.rev.equals(old.rev))).write(
          SubstancesCompanion(
            name: Value(clear),
            aliases: Value(clean(aliases)),
            rev: Value(old.rev + 1),
            updatedAt: Value(now),
            updatedBy: Value(ctx.userId),
            updatedDeviceId: Value(ctx.deviceId),
          ),
        );
    if (n != 1) throw staleEdit;
    return old.id;
  });

  /// المادة بهذا الاسم، وتُنشأ إن لم توجد (من بطاقة الصنف أو ملف Excel).
  Future<String> substanceId(SessionContext ctx, String name) async =>
      findIn(await substances(), name)?.id ??
      await saveSubstance(ctx, name: name);

  // ───────────────────────── المعلومات ─────────────────────────

  Selectable<MedicalRecord> _records(MedicalSubject s) =>
      db.select(db.medicalInfo)
        ..where(
          (t) =>
              t.archived.equals(false) &
              (t.subjectId.equals(s.id) & t.subjectType.equals(s.type) |
                  t.otherId.equals(s.id)),
        )
        ..orderBy([(t) => OrderingTerm.asc(t.createdAt)]);

  Stream<List<MedicalRecord>> watchSubject(MedicalSubject s) =>
      _records(s).watch();

  Future<List<MedicalRecord>> all() =>
      (db.select(db.medicalInfo)..where((t) => t.archived.equals(false))).get();

  Stream<List<MedicalRecord>> watchPending() =>
      (db.select(db.medicalInfo)
            ..where(
              (t) =>
                  t.archived.equals(false) &
                  (t.approvedRev.isNull() |
                      t.approvedRev.equalsExp(t.rev).not()),
            )
            ..orderBy([
              (t) => OrderingTerm.asc(t.subjectId),
              (t) => OrderingTerm.asc(t.createdAt),
            ]))
          .watch();

  void _requireEdit(SessionContext ctx) {
    // من يدير الأصناف يكتب مادتها الفعالة؛ المعلومات نفسها لها صلاحيتها.
    if (!can(ctx, Permission.editMedical)) {
      requirePermission(ctx, Permission.manageInventory);
    } else {
      requirePermission(ctx, Permission.editMedical);
    }
  }

  Future<String> saveFact(
    SessionContext ctx,
    MedicalSubject subject,
    Topic topic,
    MedicalInput i, {
    MedicalRecord? old,
  }) async {
    if (topic.isText) {
      requireText(i.detail, topic.label);
    } else if (topic.value(i.value) == null) {
      throw BusinessException('اختر قيمة «${topic.label}»');
    }
    if (topic.product && !subject.isMedicine) {
      throw BusinessException(
        '«${topic.label}» يختلف بين الشركات، فيُكتب على الدواء نفسه',
      );
    }
    return _save(
      ctx,
      kind: 'fact',
      subject: subject,
      topic: topic.name,
      value: topic.isText ? null : i.value,
      input: i,
      old: old,
      sameAs: (r) => r.topic == topic.name && r.route == i.route?.name,
      duplicate: 'هذه المعلومة مكتوبة من قبل. افتحها وعدّلها',
    );
  }

  Future<String> saveDose(
    SessionContext ctx,
    MedicalSubject subject,
    DoseRule rule,
    MedicalInput i, {
    MedicalRecord? old,
  }) async {
    final problems = rule.problems();
    if (problems.isNotEmpty) throw BusinessException(problems.join('\n'));
    if (subject.isMedicine) {
      final m = await (db.select(
        db.medicines,
      )..where((t) => t.id.equals(subject.id))).getSingle();
      if (rule.verdict == DoseVerdict.dose &&
          m.ingredientList.length > 1 &&
          strengthUnitLabels.containsKey(rule.unit)) {
        throw const BusinessException(
          'فيه أكثر من مادة فعالة. اكتب جرعته بالمل أو الحبة كما في نشرته',
        );
      }
    } else {
      if (i.route == null) {
        throw const BusinessException(
          'اختر طريقة الاستعمال: جرعة الشراب غير جرعة التحاميل أو الحقن',
        );
      }
      if (rule.verdict == DoseVerdict.dose &&
          !strengthUnitLabels.containsKey(rule.unit)) {
        throw const BusinessException(
          'الجرعة بالمل أو الحبة أو النقطة تختلف حسب التركيز. اكتبها على '
          'الدواء نفسه، أو اكتبها هنا بالملغ',
        );
      }
    }
    return _save(
      ctx,
      kind: 'dose',
      subject: subject,
      value: rule.verdict.name,
      data: jsonEncode(rule.toJson()),
      input: i,
      old: old,
      sameAs: (r) =>
          r.route == i.route?.name &&
          r.value == rule.verdict.name &&
          r.data == jsonEncode(rule.toJson()),
      duplicate: 'هذه القاعدة موجودة من قبل',
    );
  }

  Future<String> saveInteraction(
    SessionContext ctx,
    String a,
    String b,
    Severity severity,
    MedicalInput i, {
    MedicalRecord? old,
  }) async {
    if (a == b) throw const BusinessException('اختر مادتين مختلفتين');
    requireText(i.detail, 'ماذا يحدث وماذا نفعل');
    // نفس الترتيب دائمًا، فلا يُكتب التداخل مرتين معكوسًا.
    final pair = [a, b]..sort();
    return _save(
      ctx,
      kind: 'interaction',
      subject: MedicalSubject.substance(pair.first),
      otherId: pair.last,
      value: severity.name,
      input: i,
      old: old,
      sameAs: (r) => r.otherId == pair.last,
      duplicate: 'التداخل بين المادتين مكتوب من قبل. افتحه وعدّله',
    );
  }

  Future<String> _save(
    SessionContext ctx, {
    required String kind,
    required MedicalSubject subject,
    String? otherId,
    String? topic,
    String? value,
    String? data,
    required MedicalInput input,
    required MedicalRecord? old,
    required bool Function(MedicalRecord) sameAs,
    required String duplicate,
  }) {
    requirePermission(ctx, Permission.editMedical);
    final source = clean(input.source);
    if (source == null) {
      throw const BusinessException(
        'اكتب المصدر (النشرة، المرجع، رقم الصفحة). بدون مصدر لا تُحفظ المعلومة',
      );
    }
    final url = clean(input.sourceUrl);
    final link = url == null ? null : Uri.tryParse(url);
    if (url != null &&
        (link == null ||
            !(link.isScheme('https') || link.isScheme('http')) ||
            link.host.isEmpty)) {
      throw const BusinessException(
        'رابط المصدر غير صحيح. انسخه كاملًا من المتصفح: https://…',
      );
    }
    return db.transaction(() async {
      final twins =
          await (db.select(db.medicalInfo)..where(
                (t) =>
                    t.archived.equals(false) &
                    t.kind.equals(kind) &
                    t.subjectId.equals(subject.id),
              ))
              .get();
      if (twins.any((r) => r.id != old?.id && sameAs(r))) {
        throw BusinessException(duplicate);
      }
      final now = clock.nowMs();
      if (old == null) {
        final id = newId();
        await db
            .into(db.medicalInfo)
            .insert(
              MedicalInfoCompanion.insert(
                id: id,
                createdAt: now,
                createdBy: ctx.userId,
                deviceId: ctx.deviceId,
                updatedAt: now,
                updatedBy: ctx.userId,
                updatedDeviceId: ctx.deviceId,
                kind: kind,
                subjectType: subject.type,
                subjectId: subject.id,
                otherId: Value(otherId),
                topic: Value(topic),
                value: Value(value),
                route: Value(input.route?.name),
                detail: Value(clean(input.detail)),
                data: Value(data),
                source: source,
                sourceUrl: Value(url),
              ),
            );
        await _log(ctx, 'medical_create', id, kind, topic, value);
        return id;
      }
      await _write(
        ctx,
        old,
        MedicalInfoCompanion(
          subjectId: Value(subject.id),
          otherId: Value(otherId),
          topic: Value(topic),
          value: Value(value),
          route: Value(input.route?.name),
          detail: Value(clean(input.detail)),
          data: Value(data),
          source: Value(source),
          sourceUrl: Value(url),
        ),
      );
      await _log(ctx, 'medical_update', old.id, kind, topic, value);
      return old.id;
    });
  }

  Future<void> _write(
    SessionContext ctx,
    MedicalRecord old,
    MedicalInfoCompanion changes,
  ) async {
    final n =
        await (db.update(
          db.medicalInfo,
        )..where((t) => t.id.equals(old.id) & t.rev.equals(old.rev))).write(
          changes.copyWith(
            rev: Value(old.rev + 1),
            updatedAt: Value(clock.nowMs()),
            updatedBy: Value(ctx.userId),
            updatedDeviceId: Value(ctx.deviceId),
          ),
        );
    if (n != 1) throw staleEdit;
  }

  Future<void> _log(
    SessionContext ctx,
    String action,
    String id, [
    String? kind,
    String? topic,
    String? value,
  ]) => audit.log(
    ctx,
    action,
    entityTable: 'medical_info',
    entityId: id,
    details: {'kind': ?kind, 'topic': ?topic, 'value': ?value},
  );

  /// يعتمد الصيدلي [pharmacist] هذه المعلومات كما هي الآن. معلومة تغيّرت
  /// بعد عرضها عليه تُرفض كلها، فلا يعتمد شيئًا لم يره.
  Future<void> approve(
    SessionContext ctx,
    List<MedicalRecord> records, {
    required String pharmacist,
  }) async {
    requirePermission(ctx, Permission.approveMedical);
    final name = requireText(pharmacist, 'اسم الصيدلي الذي راجع المعلومات');
    await db.transaction(() async {
      for (final r in records) {
        await _write(
          ctx,
          r,
          MedicalInfoCompanion(
            approvedRev: Value(r.rev + 1),
            approvedName: Value(name),
            approvedBy: Value(ctx.userId),
            approvedAt: Value(clock.nowMs()),
          ),
        );
        await audit.log(
          ctx,
          'medical_approve',
          entityTable: 'medical_info',
          entityId: r.id,
          details: {'pharmacist': name, 'rev': r.rev + 1},
        );
      }
    });
  }

  /// يسحب الاعتماد فتختفي المعلومة عن الموظفين وتبقى مسودة.
  Future<void> withdraw(SessionContext ctx, MedicalRecord r) async {
    requirePermission(ctx, Permission.approveMedical);
    await db.transaction(() async {
      await _write(
        ctx,
        r,
        const MedicalInfoCompanion(approvedRev: Value(null)),
      );
      await _log(ctx, 'medical_withdraw', r.id);
    });
  }

  Future<void> remove(SessionContext ctx, MedicalRecord r) async {
    requirePermission(
      ctx,
      r.isApproved ? Permission.approveMedical : Permission.editMedical,
    );
    await db.transaction(() async {
      await _write(ctx, r, const MedicalInfoCompanion(archived: Value(true)));
      await _log(ctx, 'medical_archive', r.id);
    });
  }

  /// بيع تم رغم تنبيه ظهر للبائع.
  Future<void> logOverride(
    SessionContext ctx,
    String invoiceId,
    List<String> warnings,
  ) => audit.log(
    ctx,
    'sale_despite_warning',
    entityTable: 'sales_invoices',
    entityId: invoiceId,
    details: {'warnings': warnings},
  );

  // ───────────────────────── القراءة ─────────────────────────

  /// أسماء المواد والأدوية لعرض المسودات.
  Future<Map<String, String>> names() async => {
    for (final m in await db.select(db.medicines).get()) m.id: m.tradeName,
    for (final s in await db.select(db.substances).get()) s.id: s.name,
  };

  /// تنبيهات أدوية تُباع معًا. تُحسب من جديد كلما تغيّر شيء منها.
  Future<List<CartAlert>> cartAlerts(Iterable<String> medicineIds) async {
    final ids = medicineIds.toSet();
    final meds = await (db.select(
      db.medicines,
    )..where((t) => t.id.isIn(ids))).get();
    if (meds.isEmpty) return const [];
    return (await index()).cartAlerts(meds);
  }

  Stream<List<CartAlert>> watchCartAlerts(Iterable<String> medicineIds) => db
      .customSelect(
        'SELECT 1',
        readsFrom: {db.substances, db.medicalInfo, db.medicines},
      )
      .watch()
      .asyncMap((_) => cartAlerts(medicineIds));

  /// كل ما يلزم للعرض والتنبيه والفلتر. المعتمد فقط.
  Future<MedicalIndex> index() async => MedicalIndex(
    substances: await db.select(db.substances).get(),
    records: [
      for (final r in await all())
        if (r.isApproved) r,
    ],
  );

  Stream<MedicalIndex> watchIndex() => db
      .customSelect('SELECT 1', readsFrom: {db.substances, db.medicalInfo})
      .watch()
      .asyncMap((_) => index());
}
