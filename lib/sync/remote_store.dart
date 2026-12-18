/// واجهة التخزين السحابي. التطبيق الفعلي: FirestoreRemoteStore.
/// كل عملية يجب ألا تعود بنجاح إلا بعد تأكيد الحفظ على الخادم.
abstract class RemoteStore {
  /// إنشاء سجل ثابت إن لم يكن موجودًا. لا يستبدل أي مستند موجود.
  Future<PushResult> createImmutable({
    required String collection,
    required String id,
    required Map<String, Object?> data,
    required String hash,
  });

  /// رفع نسخة من سجل أساسي. يُكتب فقط إذا كانت نسخة الخادم = [baseRev]
  /// (أي لم يعدّله جهاز آخر منذ آخر مزامنة)، وإلا يُعاد تعارض.
  Future<PushResult> pushMaster({
    required String collection,
    required String id,
    required Map<String, Object?> data,
    required String hash,
    required int baseRev,
  });
}

enum PushOutcome {
  /// كُتب الآن.
  written,

  /// موجود مسبقًا بنفس المحتوى (رُفع سابقًا ثم انقطع الاتصال قبل التأكيد).
  alreadyPresent,

  /// يوجد محتوى مختلف على الخادم: لا استبدال، يُسجل تعارض.
  conflict,
}

class PushResult {
  const PushResult(this.outcome, {this.remoteData});

  final PushOutcome outcome;
  final Map<String, Object?>? remoteData;
}

/// الخادم غير متاح (لا إنترنت، مهلة...). العملية تبقى في الطابور.
class RemoteUnavailableException implements Exception {
  RemoteUnavailableException(this.message);
  final String message;
  @override
  String toString() => message;
}
