import 'package:drift/drift.dart';

/// إعدادات محلية للجهاز (معرّف الجهاز، آخر مزامنة...). لا تُزامَن.
class AppSettings extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column<Object>> get primaryKey => {key};
}

/// نسخة محلية من بيانات أعضاء الصيدلية (من مجموعة members في Firestore)
/// تسمح بالدخول دون إنترنت بعد أول تسجيل دخول ناجح.
class AppUsers extends Table {
  TextColumn get id => text()(); // Firebase UID
  TextColumn get email => text()();
  TextColumn get displayName => text()();
  TextColumn get role => text()();
  BoolColumn get active => boolean()();
  IntColumn get cachedAt => integer()();

  /// صلاحيات مخصصة (أسماء مفصولة بفواصل)، null = صلاحيات الدور.
  TextColumn get permissions => text().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};

  @override
  List<String> get customConstraints => [
    "CHECK (role IN ('owner','pharmacist','cashier'))",
  ];
}

/// سجل التدقيق: كل عملية حساسة تُسجَّل هنا. غير قابل للتعديل أو الحذف.
class AuditLog extends Table {
  TextColumn get id => text().withLength(min: 36, max: 36)();
  IntColumn get createdAt => integer()();
  TextColumn get createdBy => text()();
  TextColumn get deviceId => text()();
  TextColumn get action => text()();
  TextColumn get entityTable => text().nullable()();
  TextColumn get entityId => text().nullable()();
  TextColumn get details => text().nullable()(); // JSON

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// طابور المزامنة (Outbox). يُملأ تلقائيًا بمُشغّلات SQLite داخل نفس
/// المعاملة التي تحفظ السجل، فلا يمكن حفظ عملية دون تسجيلها للمزامنة.
class SyncOutbox extends Table {
  IntColumn get seq => integer().autoIncrement()();
  TextColumn get entityTable => text()();
  TextColumn get entityId => text()();
  IntColumn get rev => integer()(); // 0 للسجلات الثابتة
  TextColumn get status => text().withDefault(const Constant('pending'))();
  IntColumn get attempts => integer().withDefault(const Constant(0))();
  TextColumn get lastError => text().nullable()();
  IntColumn get lastAttemptAt => integer().nullable()();
  IntColumn get syncedAt => integer().nullable()();
  IntColumn get createdAt => integer()();

  @override
  List<Set<Column<Object>>> get uniqueKeys => [
    {entityTable, entityId, rev},
  ];

  @override
  List<String> get customConstraints => [
    "CHECK (status IN ('pending','synced','conflict'))",
  ];
}

/// سجل أخطاء المزامنة (كل محاولة فاشلة).
class SyncErrors extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get outboxSeq =>
      integer().nullable().references(SyncOutbox, #seq)();
  IntColumn get at => integer()();
  TextColumn get message => text()();
}

/// آخر نسخة (rev) مؤكدة في Firestore لكل سجل أساسي.
class SyncState extends Table {
  TextColumn get entityTable => text()();
  TextColumn get entityId => text()();
  IntColumn get syncedRev => integer()();

  @override
  Set<Column<Object>> get primaryKey => {entityTable, entityId};
}

/// التعارضات المكتشفة. تُحفظ النسختان كاملتين ولا يُستبدل أي شيء تلقائيًا.
class SyncConflicts extends Table {
  TextColumn get id => text().withLength(min: 36, max: 36)();
  TextColumn get entityTable => text()();
  TextColumn get entityId => text()();
  TextColumn get localPayload => text()();
  TextColumn get remotePayload => text().nullable()();
  IntColumn get detectedAt => integer()();
  IntColumn get resolvedAt => integer().nullable()();
  TextColumn get resolution => text().nullable()();
  TextColumn get resolvedBy => text().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}
