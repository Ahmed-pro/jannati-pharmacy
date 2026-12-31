import 'dart:typed_data';

import '../../core/categories.dart';
import '../../core/errors.dart';
import '../../core/permissions.dart';
import '../../core/session.dart';
import '../db/database.dart';
import '../repo/medicines_repo.dart';
import 'medicine_import.dart' show importColumns;
import 'xlsx.dart';

const _idColumn = 'رقم الصنف (لا تغيّره)';

/// أعمدة ملف تصنيف الأدوية الموجودة.
const classificationColumns = [
  'الاسم التجاري',
  'الاسم العلمي (المادة الفعالة)',
  'الباركود',
  mainCategoryLabel,
  subCategoryLabel,
  _idColumn,
];

class ClassificationRow {
  const ClassificationRow(this.id, this.category, this.scientificName);
  final String id;

  /// null = بلا تغيير.
  final String? category;
  final String? scientificName;
}

class ClassificationPlan {
  const ClassificationPlan({
    required this.rows,
    required this.errors,
    required this.unchanged,
  });

  /// الأصناف التي يتغير فيها شيء فقط.
  final List<ClassificationRow> rows;
  final List<String> errors;
  final int unchanged;

  int get categories => rows.where((r) => r.category != null).length;
  int get names => rows.where((r) => r.scientificName != null).length;
  bool get ok => errors.isEmpty && rows.isNotEmpty;
}

/// تصنيف الأدوية الموجودة من Excel: ملف فيه أسماؤها وقائمتا اختيار، يرجع
/// فيغيّر التصنيف والاسم العلمي فقط. لا يلمس كمية ولا سعرًا، ويُرفع أكثر من
/// مرة بأمان. الخانة الفارغة لا تمحو شيئًا.
class MedicineClassifier {
  MedicineClassifier(this.db) : meds = MedicinesRepo(db);
  final AppDatabase db;
  final MedicinesRepo meds;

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
    return writeXlsx(
      [
        classificationColumns,
        for (final s in list)
          [
            s.medicine.tradeName,
            s.medicine.scientificName ?? '',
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
      ),
    );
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
    var unchanged = 0;
    for (var r = 1; r < sheet.length; r++) {
      String cell(int c) => idx[c] >= 0 && idx[c] < sheet[r].length
          ? sheet[r][idx[c]].trim()
          : '';
      if (sheet[r].every((v) => v.trim().isEmpty)) continue;
      final where = 'السطر ${r + 1} (${cell(0)})';
      final m = byId[cell(5)];
      if (m == null) {
        errors.add(
          '$where: الصنف غير موجود في البرنامج. لا تغيّر عمود رقم الصنف، '
          'والدواء الجديد يُضاف من النموذج',
        );
        continue;
      }
      if (!seen.add(m.id)) {
        errors.add('$where: الصنف مكرر في الملف');
        continue;
      }
      // خانتا التصنيف كما خرجتا من البرنامج: لا تغيير، ولو كان الرمز من
      // إصدار أحدث لا يعرفه هذا الإصدار.
      final same = _cells(m.category);
      final read = same[0] == cell(3) && same[1] == cell(4)
          ? (code: null, error: null)
          : readCategory(cell(3), cell(4), used: used);
      if (read.error case final e?) {
        errors.add('$where: $e');
        continue;
      }
      final category = read.code == m.category ? null : read.code;
      final sci = cell(1).isEmpty || cell(1) == m.scientificName
          ? null
          : cell(1);
      if (category == null && sci == null) {
        unchanged++;
      } else {
        rows.add(ClassificationRow(m.id, category, sci));
      }
    }
    return ClassificationPlan(rows: rows, errors: errors, unchanged: unchanged);
  }

  Future<int> apply(SessionContext ctx, ClassificationPlan plan) async {
    requirePermission(ctx, Permission.manageInventory);
    if (!plan.ok) {
      throw const BusinessException('لا يوجد تغيير صالح في الملف');
    }
    return db.transaction(() async {
      var n = 0;
      for (final r in plan.rows) {
        if (await meds.classify(
          ctx,
          r.id,
          category: r.category,
          scientificName: r.scientificName,
        )) {
          n++;
        }
      }
      return n;
    });
  }
}
