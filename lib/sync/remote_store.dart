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

  /// صفحة من مستندات [collection] التي حُفظت على الخادم بعد [after]،
  /// مرتبة بوقت الحفظ على الخادم ثم بالمعرّف.
  Future<List<RemoteDoc>> pullChanges({
    required String collection,
    PullCursor? after,
    int limit = 200,
  });
}

/// موضع في ترتيب الخادم: وقت الحفظ (ميكروثانية) + المعرّف.
class PullCursor {
  const PullCursor(this.serverMicros, this.id);
  final int serverMicros;
  final String id;

  String encode() => '$serverMicros|$id';

  static PullCursor? decode(String? s) {
    if (s == null) return null;
    final i = s.indexOf('|');
    if (i < 0) return null;
    final t = int.tryParse(s.substring(0, i));
    return t == null ? null : PullCursor(t, s.substring(i + 1));
  }

  bool isAfter(PullCursor o) =>
      serverMicros > o.serverMicros ||
      (serverMicros == o.serverMicros && id.compareTo(o.id) > 0);
}

class RemoteDoc {
  const RemoteDoc({required this.id, required this.data, required this.cursor});
  final String id;

  /// البيانات كما رُفعت (أعمدة SQLite) مع الحقول الإضافية (_hash...).
  final Map<String, Object?> data;
  final PullCursor cursor;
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
