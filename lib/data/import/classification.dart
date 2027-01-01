import 'dart:typed_data';

import '../../core/categories.dart';
import '../../core/errors.dart';
import '../../core/medical.dart';
import '../../core/permissions.dart';
import '../../core/session.dart';
import '../db/database.dart';
import '../repo/medical_repo.dart';
import '../repo/medicines_repo.dart';
import 'medicine_import.dart' show importColumns;
import 'xlsx.dart';

const _idColumn = 'رقم الصنف (لا تغيّره)';
const _strengthColumn = 'التركيز (مثال 500mg أو 250mg/5ml)';
const _formColumn = 'الشكل الدوائي';

/// أعمدة ملف تصنيف الأدوية الموجودة.
const classificationColumns = [
  'الاسم التجاري',
  'الاسم العلمي (المادة الفعالة)',
  _strengthColumn,
  _formColumn,
  'الباركود',
  mainCategoryLabel,
  subCategoryLabel,
  _idColumn,
];

class ClassificationRow {
  const ClassificationRow(
    this.id,
    this.category,
    this.scientificName, {
    this.form,
    this.parts,
  });
  final String id;

  /// null = بلا تغيير.
  final String? category;
  final String? scientificName;
  final DrugForm? form;

  /// أسماء المواد وتراكيزها. تُنشأ المادة الجديدة عند الحفظ.
  final List<(String, Concentration?)>? parts;
}

class ClassificationPlan {
  const ClassificationPlan({
    required this.rows,
    required this.errors,
    required this.unchanged,
    this.newSubstances = const [],
  });

  /// الأصناف التي يتغير فيها شيء فقط.
  final List<ClassificationRow> rows;
  final List<String> errors;
  final int unchanged;

  /// مواد فعالة لم تُكتب من قبل، ليراجع المستخدم كتابتها.
  final List<String> newSubstances;

  int get categories => rows.where((r) => r.category != null).length;
  int get names => rows.where((r) => r.scientificName != null).length;
  int get compositions =>
      rows.where((r) => r.parts != null || r.form != null).length;
  bool get ok => errors.isEmpty && rows.isNotEmpty;
}

/// تصنيف الأدوية الموجودة من Excel: ملف فيه أسماؤها وقائمتا اختيار، يرجع
/// فيغيّر التصنيف والمادة الفعالة وتركيزها وشكل الدواء فقط. لا يلمس كمية ولا سعرًا، ويُرفع أكثر من
/// مرة بأمان. الخانة الفارغة لا تمحو شيئًا.
class MedicineClassifier {
  MedicineClassifier(this.db) : meds = MedicinesRepo(db);
  final AppDatabase db;
  final MedicinesRepo meds;
  late final medical = MedicalRepo(db);

  static String _norm(String s) => s.replaceAll('*', '').trim();

  /// هل هذا ملف تصنيف؟ فيه رقم الصنف وليس فيه سعر شراء.
  static bool matches(List<List<String>> sheet) {
    if (sheet.isEmpty) return false;
    final header = sheet.first.map(_norm).toSet();
    return header.contains(_idColumn) &&
        !header.contains(_norm(importColumns[3]));
  }

  Future<Uint8List> export() async {
    final list = await meds.watchStock().first;
    final names = {for (final x in await medical.substances()) x.id: x.name};
    return writeXlsx(
      [
        classificationColumns,
        for (final s in list)
          [
            s.medicine.tradeName,
            _substances(s.medicine, names),
            _strengths(s.medicine),
            s.medicine.drugForm?.label ?? '',
            s.medicine.barcode ?? '',
            ..._cells(s.medicine.category),
            s.medicine.id,
          ],
      ],
      sheetName: 'تصنيف الأدوية',
      choices: XlsxChoices(
        mainColumn: classificationColumns.indexOf(mainCategoryLabel),
        subColumn: classificationColumns.indexOf(subCategoryLabel),
        tree: categoryChoices(await meds.usedCategories()),
        lists: {
          classificationColumns.indexOf(_formColumn): [
            for (final f in DrugForm.values) f.label,
          ],
        },
      ),
    );
  }

  /// المواد كما في البطاقة، وإلا الاسم العلمي كما كُتب.
  static String _substances(Medicine m, Map<String, String> names) {
    final made = [for (final i in m.ingredientList) ?names[i.substanceId]];
    return made.isEmpty ? m.scientificName ?? '' : made.join(' + ');
  }

  static String _strengths(Medicine m) {
    final list = m.ingredientList;
    if (list.isEmpty || list.any((i) => i.amount == null)) return '';
    return [
      for (final i in list)
        '${plainNumber(i.amount!)}${i.unit}'
            '${i.per == null ? '' : '/${plainNumber(i.per!)}ml'}',
    ].join(' + ');
  }

  static List<String> _cells(String? code) {
    final c = MedicineCategory.parse(code);
    return [c?.mainLabel ?? '', c?.subLabel ?? ''];
  }

  Future<ClassificationPlan> plan(List<List<String>> sheet) async {
    final header = sheet.first.map(_norm).toList();
    final idx = classificationColumns.map(header.indexOf).toList();
    final byId = {for (final m in await db.select(db.medicines).get()) m.id: m};
    final used = await meds.usedCategories();
    final rows = <ClassificationRow>[];
    final errors = <String>[];
    final seen = <String>{};
    final known = await medical.substances();
    final names = {for (final x in known) x.id: x.name};
    final fresh = <String, String>{};
    var unchanged = 0;
    for (var r = 1; r < sheet.length; r++) {
      String cell(int c) => idx[c] >= 0 && idx[c] < sheet[r].length
          ? sheet[r][idx[c]].trim()
          : '';
      if (sheet[r].every((v) => v.trim().isEmpty)) continue;
      final where = 'السطر ${r + 1} (${cell(0)})';
      final m = byId[cell(7)];
      if (m == null) {
        errors.add(
          '$where: الدواء غير موجود في البرنامج. لا تغيّر عمود رقم الصنف، '
          'والدواء الجديد يُضاف من النموذج',
        );
        continue;
      }
      if (!seen.add(m.id)) {
        errors.add('$where: الدواء مكرر في الملف');
        continue;
      }
      // خانتا التصنيف كما خرجتا من البرنامج: لا تغيير، ولو كان الرمز من
      // إصدار أحدث لا يعرفه هذا الإصدار.
      final same = _cells(m.category);
      final read = same[0] == cell(5) && same[1] == cell(6)
          ? (code: null, error: null)
          : readCategory(cell(5), cell(6), used: used);
      if (read.error case final e?) {
        errors.add('$where: $e');
        continue;
      }
      final category = read.code == m.category ? null : read.code;
      final form = DrugForm.values
          .where((f) => nameKey(f.label) == nameKey(cell(3)))
          .firstOrNull;
      if (cell(3).isNotEmpty && form == null) {
        errors.add('$where: اختر الشكل الدوائي من القائمة');
        continue;
      }
      // اسم علمي هو نفسه التجاري وبلا تركيز اسم مبدئي، لا مادة فعالة: لا
      // تُنشأ مادة باسم تجاري، فلا تُبنى عليه بدائل ولا تداخلات.
      final initial =
          cell(2).isEmpty && nameKey(cell(1)) == nameKey(m.tradeName);
      final (parts, error) = initial ? (null, null) : _parts(cell(1), cell(2));
      if (error != null) {
        errors.add('$where: $error');
        continue;
      }
      // نفس ما خرج من البرنامج: لا تغيير.
      final sameParts =
          m.ingredients != null &&
          nameKey(cell(1)) == nameKey(_substances(m, names)) &&
          (cell(2).isEmpty || cell(2) == _strengths(m));
      final newParts = parts == null || sameParts ? null : parts;
      for (final (name, _) in newParts ?? const <(String, Concentration?)>[]) {
        if (MedicalRepo.findIn(known, name) == null) {
          fresh.putIfAbsent(nameKey(name), () => name);
        }
      }
      final sci = cell(1).isEmpty || cell(1) == m.scientificName
          ? null
          : cell(1);
      final newForm = form == m.drugForm ? null : form;
      if (category == null &&
          sci == null &&
          newForm == null &&
          newParts == null) {
        unchanged++;
      } else {
        rows.add(
          ClassificationRow(
            m.id,
            category,
            sci,
            form: newForm,
            parts: newParts,
          ),
        );
      }
    }
    return ClassificationPlan(
      rows: rows,
      errors: errors,
      unchanged: unchanged,
      newSubstances: fresh.values.toList(),
    );
  }

  /// (المواد وتراكيزها أو null للخانة الفارغة، رسالة الخطأ). تركيز لا يُفهم
  /// يوقف الملف: لا يُخمّن.
  static (List<(String, Concentration?)>?, String?) _parts(
    String substances,
    String strength,
  ) {
    final list = splitSubstances(substances);
    if (list.isEmpty) {
      return (null, strength.isEmpty ? null : 'اكتب المادة الفعالة مع التركيز');
    }
    if (list.map(nameKey).toSet().length < list.length) {
      return (null, 'المادة الفعالة مكررة');
    }
    if (strength.isEmpty) return ([for (final n in list) (n, null)], null);
    final s = parseStrengths(strength);
    if (s == null) {
      return (
        null,
        'التركيز «$strength» غير مفهوم. اكتبه مثل 500mg أو 250mg/5ml',
      );
    }
    if (s.length != list.length) {
      return (
        null,
        'عدد التراكيز (${s.length}) غير عدد المواد (${list.length}). '
            'افصل بينها بـ +',
      );
    }
    return ([for (final (i, n) in list.indexed) (n, s[i])], null);
  }

  Future<int> apply(SessionContext ctx, ClassificationPlan plan) async {
    requirePermission(ctx, Permission.manageInventory);
    if (!plan.ok) {
      throw const BusinessException('لا يوجد تغيير صالح في الملف');
    }
    return db.transaction(() async {
      var n = 0;
      for (final r in plan.rows) {
        final ingredients = r.parts == null
            ? null
            : [
                for (final (name, s) in r.parts!)
                  Ingredient(
                    await medical.substanceId(ctx, name),
                    amount: s?.amount,
                    unit: s?.unit,
                    per: s?.per,
                  ),
              ];
        if (await meds.classify(
          ctx,
          r.id,
          category: r.category,
          scientificName: r.scientificName,
          form: r.form,
          ingredients: ingredients,
        )) {
          n++;
        }
      }
      return n;
    });
  }
}
