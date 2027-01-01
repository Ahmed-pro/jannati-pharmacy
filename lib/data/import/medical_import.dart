import 'dart:typed_data';

import '../../core/errors.dart';
import '../../core/medical.dart';
import '../../core/permissions.dart';
import '../../core/session.dart';
import '../db/database.dart';
import '../repo/medical_repo.dart';
import 'xlsx.dart';

const _interaction = 'تداخل مع مادة أخرى';

/// أعمدة ملف المعلومات الطبية.
const medicalColumns = [
  'المادة الفعالة (أو اسم الدواء)',
  'طريقة الاستعمال',
  'الموضوع',
  'القيمة',
  'المادة الثانية (للتداخل فقط)',
  'الشرح أو النص',
  'المصدر',
  'رابط المصدر',
];

class MedicalImportRow {
  const MedicalImportRow({
    required this.subject,
    required this.isMedicine,
    required this.topic,
    required this.severity,
    required this.other,
    required this.input,
    required this.old,
  });

  /// اسم المادة، أو رقم الدواء إن كانت المعلومة عليه.
  final String subject;
  final bool isMedicine;

  /// null = تداخل.
  final Topic? topic;
  final Severity? severity;
  final String? other;
  final MedicalInput input;

  /// المعلومة الموجودة التي يغيّرها السطر.
  final MedicalRecord? old;
}

/// مواضيع كانت في ملفات 2.1 ولم يعد البرنامج يعرضها: أسطرها تُترك.
final _retired = {
  for (final t in const [
    'البالغون',
    'مرضى الكبد',
    'مرضى الكلى',
    'مرضى القلب',
    'مرضى السكري',
    'مرضى الضغط',
    'مرضى الربو',
    'يسبب النعاس',
    'الطعام',
    'يحتاج وصفة طبية',
    'يحتاج تبريد',
    'يحتوي على سكر',
    'يحتوي على لاكتوز',
    'يحتوي على صوديوم',
    'دواء عالي الخطورة',
    'تشابه بالاسم أو العبوة',
    'موانع الاستعمال',
    'الحساسية',
  ])
    nameKey(t),
};

class MedicalImportPlan {
  const MedicalImportPlan({
    required this.rows,
    required this.errors,
    required this.unchanged,
    required this.skipped,
    required this.newSubstances,
  });
  final List<MedicalImportRow> rows;
  final List<String> errors;
  final int unchanged;

  /// أسطر عن مواضيع لا يعرضها البرنامج.
  final int skipped;
  final List<String> newSubstances;

  int get added => rows.where((r) => r.old == null).length;
  int get changed => rows.length - added;

  /// معتمدة الآن، وتغييرها يرجعها مسودة.
  int get unapproved =>
      rows.where((r) => r.old != null && r.old!.isApproved).length;
  bool get ok => errors.isEmpty && rows.isNotEmpty;
}

/// المعلومات والتداخلات من Excel. كلها تدخل مسودات تنتظر اعتماد الصيدلي، وكل
/// سطر بلا مصدر يُرفض. الجرعات تُكتب من التطبيق فقط: أرقامها تُفحص وتُعرض جملة
/// كاملة قبل الحفظ.
class MedicalImporter {
  MedicalImporter(this.db) : repo = MedicalRepo(db);
  final AppDatabase db;
  final MedicalRepo repo;

  static String _norm(String s) => s.replaceAll('*', '').trim();

  static bool matches(List<List<String>> sheet) =>
      sheet.isNotEmpty &&
      {
        medicalColumns[2],
        medicalColumns[6],
      }.difference(sheet.first.map(_norm).toSet()).isEmpty;

  /// الملف وفيه كل المكتوب الآن، ليُكمل ويُرفع.
  Future<Uint8List> export() async {
    final names = await repo.names();
    final rows = [
      for (final r in await repo.all())
        if (r.kind == 'interaction' || r.topicOf != null)
          [
            names[r.subjectId] ?? '',
            DrugRoute.of(r.route)?.label ?? '',
            r.kind == 'interaction' ? _interaction : r.topicOf!.label,
            (r.kind == 'interaction'
                    ? Severity.of(r.value)?.label
                    : r.topicOf!.value(r.value)?.label) ??
                '',
            if (r.kind == 'interaction') names[r.otherId] ?? '' else '',
            r.detail ?? '',
            r.source,
            r.sourceUrl ?? '',
          ],
    ]..sort((a, b) => a.first.compareTo(b.first));
    return writeXlsx(
      [medicalColumns, ...rows],
      sheetName: 'المعلومات الطبية',
      choices: XlsxChoices(
        mainColumn: 2,
        subColumn: 3,
        mainTitle: 'الموضوع',
        subTitle: 'القيمة',
        tree: {
          for (final t in Topic.values)
            t.label: [for (final v in t.values_ ?? const []) v.label],
          _interaction: [for (final s in Severity.values) s.label],
        },
        lists: {
          1: [for (final r in DrugRoute.values) r.label],
        },
      ),
    );
  }

  Future<MedicalImportPlan> plan(List<List<String>> sheet) async {
    final header = sheet.first.map(_norm).toList();
    final idx = medicalColumns.map(header.indexOf).toList();
    final substances = await repo.substances();
    final meds = await (db.select(
      db.medicines,
    )..where((t) => t.archived.equals(false))).get();
    final existing = await repo.all();
    final rows = <MedicalImportRow>[];
    final errors = <String>[];
    final fresh = <String, String>{};
    final seen = <String>{};
    var unchanged = 0;
    var skipped = 0;

    for (var r = 1; r < sheet.length; r++) {
      String cell(int c) => idx[c] >= 0 && idx[c] < sheet[r].length
          ? sheet[r][idx[c]].trim()
          : '';
      if (sheet[r].every((v) => v.trim().isEmpty)) continue;
      if (_retired.contains(nameKey(cell(2)))) {
        skipped++;
        continue;
      }
      final where = 'السطر ${r + 1} (${cell(0)})';
      final bad = <String>[];

      final isInteraction = nameKey(cell(2)) == nameKey(_interaction);
      final topic = Topic.values
          .where((t) => nameKey(t.label) == nameKey(cell(2)))
          .firstOrNull;
      if (topic == null && !isInteraction) {
        errors.add('$where: اختر الموضوع من القائمة');
        continue;
      }
      if (cell(6).isEmpty) bad.add('اكتب المصدر');

      final route = DrugRoute.values
          .where((v) => nameKey(v.label) == nameKey(cell(1)))
          .firstOrNull;
      if (cell(1).isNotEmpty && route == null) {
        bad.add('اختر طريقة الاستعمال من القائمة');
      }

      String? substance(String name) {
        if (name.isEmpty || name.contains('+')) {
          bad.add(
            name.isEmpty
                ? 'اكتب اسم المادة الفعالة'
                : 'اكتب كل مادة فعالة في سطر لحالها، بدون +',
          );
          return null;
        }
        final found = MedicalRepo.findIn(substances, name);
        if (found != null) return found.name;
        return fresh.putIfAbsent(nameKey(name), () => name);
      }

      // تُكتب على المادة، إلا إن كان الاسم اسم دواء عندنا وليس اسم مادة.
      final named = meds
          .where((m) => nameKey(m.tradeName) == nameKey(cell(0)))
          .toList();
      final onMedicine =
          topic != null &&
          named.isNotEmpty &&
          MedicalRepo.findIn(substances, cell(0)) == null;
      String? subject;
      if (onMedicine) {
        if (named.length != 1) {
          bad.add('أكثر من دواء بنفس الاسم. اكتبها من التطبيق');
        } else {
          subject = named.single.id;
        }
      } else {
        subject = substance(cell(0));
      }

      String? other;
      Severity? severity;
      String? value;
      if (isInteraction) {
        other = substance(cell(4));
        severity = Severity.values
            .where((s) => nameKey(s.label) == nameKey(cell(3)))
            .firstOrNull;
        if (severity == null) bad.add('اختر درجة التداخل من القائمة');
        if (cell(5).isEmpty) bad.add('اكتب ماذا يحدث وماذا نفعل');
        if (other != null &&
            subject != null &&
            nameKey(other) == nameKey(subject)) {
          bad.add('المادتان نفس المادة');
        }
      } else if (topic!.isText) {
        if (cell(5).isEmpty) bad.add('اكتب النص في خانة الشرح');
      } else {
        value = topic.values_!
            .where((v) => nameKey(v.label) == nameKey(cell(3)))
            .firstOrNull
            ?.code;
        if (value == null) bad.add('اختر قيمة «${topic.label}» من القائمة');
      }
      if (bad.isNotEmpty) {
        errors.add('$where: ${bad.join('، ')}');
        continue;
      }

      final effectiveRoute = onMedicine || isInteraction ? null : route;
      final key = isInteraction
          ? ([nameKey(subject!), nameKey(other!)]..sort()).join('|')
          : '${topic!.name}|${effectiveRoute?.name}|${nameKey(subject!)}';
      if (!seen.add(key)) {
        errors.add('$where: المعلومة مكررة في الملف');
        continue;
      }

      String? idOf(String name) => MedicalRepo.findIn(substances, name)?.id;
      final subjectId = onMedicine ? subject : idOf(subject);
      final pair = isInteraction
          ? {subjectId, idOf(other!)}
          : const <String?>{};
      final old = existing
          .where(
            (e) => isInteraction
                ? e.kind == 'interaction' &&
                      pair.containsAll([e.subjectId, e.otherId])
                : e.kind == 'fact' &&
                      e.subjectId == subjectId &&
                      e.topic == topic!.name &&
                      e.route == effectiveRoute?.name,
          )
          .firstOrNull;
      String? text(int c) => cell(c).isEmpty ? null : cell(c);
      if (old != null &&
          old.value == (severity?.name ?? value) &&
          old.detail == text(5) &&
          old.source == cell(6) &&
          old.sourceUrl == text(7)) {
        unchanged++;
        continue;
      }
      rows.add(
        MedicalImportRow(
          subject: subject,
          isMedicine: onMedicine,
          topic: topic,
          severity: severity,
          other: other,
          input: MedicalInput(
            value: value,
            detail: text(5),
            route: effectiveRoute,
            source: cell(6),
            sourceUrl: text(7),
          ),
          old: old,
        ),
      );
    }
    return MedicalImportPlan(
      rows: rows,
      errors: errors,
      unchanged: unchanged,
      skipped: skipped,
      newSubstances: fresh.values.toList(),
    );
  }

  /// الكل أو لا شيء.
  Future<int> apply(SessionContext ctx, MedicalImportPlan plan) async {
    requirePermission(ctx, Permission.editMedical);
    if (!plan.ok) {
      throw const BusinessException('لا يوجد تغيير صالح في الملف');
    }
    return db.transaction(() async {
      for (final r in plan.rows) {
        final id = r.isMedicine
            ? r.subject
            : await repo.substanceId(ctx, r.subject);
        if (r.topic case final t?) {
          await repo.saveFact(
            ctx,
            r.isMedicine
                ? MedicalSubject.medicine(id)
                : MedicalSubject.substance(id),
            t,
            r.input,
            old: r.old,
          );
        } else {
          await repo.saveInteraction(
            ctx,
            id,
            await repo.substanceId(ctx, r.other!),
            r.severity!,
            r.input,
            old: r.old,
          );
        }
      }
      return plan.rows.length;
    });
  }
}
