import 'package:drift/drift.dart';

import 'common.dart';

/// المواد الفعالة. ما تركيب كل دواء منها: `medicines.ingredients`.
class Substances extends Table with RecordColumns, MasterColumns {
  TextColumn get name => text().withLength(min: 1, max: 200)();

  /// أسماء أخرى لنفس المادة (عربي، Acetaminophen...) مفصولة بفاصلة.
  TextColumn get aliases => text().nullable()();
}

/// معلومة طبية واحدة بمصدرها: خاصية، أو قاعدة جرعة، أو تداخل بين مادتين.
///
/// معتمدة فقط إن كان [approvedRev] = [rev]: أي تعديل لاحق، من أي جهاز، يرفع
/// rev فيسقط الاعتماد وحده حتى يراجعها الصيدلي من جديد.
@DataClassName('MedicalRecord')
class MedicalInfo extends Table with RecordColumns, MasterColumns {
  /// fact | dose | interaction
  TextColumn get kind => text()();

  /// substance | medicine
  TextColumn get subjectType => text()();
  TextColumn get subjectId => text()();

  /// المادة الثانية في التداخل.
  TextColumn get otherId => text().nullable()();

  /// fact: الموضوع (core/medical.dart).
  TextColumn get topic => text().nullable()();

  /// قيمة الموضوع، أو حكم الجرعة، أو درجة التداخل.
  TextColumn get value => text().nullable()();

  /// طريقة الاستعمال التي تخصها المعلومة، null = كل الأشكال.
  TextColumn get route => text().nullable()();
  TextColumn get detail => text().nullable()();

  /// أرقام قاعدة الجرعة (core/dosing.dart) بصيغة JSON.
  TextColumn get data => text().nullable()();
  TextColumn get source => text()();
  TextColumn get sourceUrl => text().nullable()();

  IntColumn get approvedRev => integer().nullable()();

  /// اسم الصيدلي الذي راجع، والحساب الذي سجّل اعتماده، ومتى.
  TextColumn get approvedName => text().nullable()();
  TextColumn get approvedBy => text().nullable()();
  IntColumn get approvedAt => integer().nullable()();

  @override
  List<String> get customConstraints => [
    "CHECK (length(trim(source)) > 0)",
    'CHECK (approved_rev IS NULL OR length(trim(approved_name)) > 0)',
  ];
}
