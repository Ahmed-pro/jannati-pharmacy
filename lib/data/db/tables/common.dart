import 'package:drift/drift.dart';

/// أعمدة مشتركة لكل سجل قابل للمزامنة.
///
/// - [id]: UUID v7 يُولَّد على الجهاز؛ هو نفسه معرّف المستند في Firestore.
/// - [createdAt]: وقت الإنشاء بالملّي ثانية (UTC).
/// - [createdBy]: معرّف المستخدم (Firebase UID).
/// - [deviceId]: معرّف الجهاز الذي أنشأ السجل.
mixin RecordColumns on Table {
  TextColumn get id => text().withLength(min: 36, max: 36)();
  IntColumn get createdAt => integer()();
  TextColumn get createdBy => text()();
  TextColumn get deviceId => text()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// بيانات أساسية قابلة للتعديل (أدوية، زبائن، موردون...).
///
/// لا تُحذف أبدًا؛ تُؤرشف عبر [archived]. كل تعديل يرفع [rev] بمقدار 1
/// (مفروض بمُشغّل Trigger)، ويُستخدم [rev] لكشف التعارض بين الأجهزة.
mixin MasterColumns on RecordColumns {
  IntColumn get updatedAt => integer()();
  TextColumn get updatedBy => text()();
  TextColumn get updatedDeviceId => text()();
  IntColumn get rev => integer().withDefault(const Constant(1))();
  BoolColumn get archived => boolean().withDefault(const Constant(false))();
}
