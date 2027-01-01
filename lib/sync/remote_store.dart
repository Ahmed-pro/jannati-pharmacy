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

  /// إنشاء مجموعة سجلات ثابتة دفعة واحدة (كلها أو لا شيء).
  /// يعيد false إن رفضها الخادم لأن بعضها موجود: تُرفع عندها واحدًا واحدًا.
  Future<bool> createImmutableBatch(List<RemoteWrite> writes);

  /// رفع نسخة من سجل أساسي. يُكتب فقط إذا كانت نسخة الخادم = [baseRev]
  /// (أي لم يعدّله جهاز آخر منذ آخر مزامنة)، وإلا يُعاد تعارض.
  Future<PushResult> pushMaster({
    required String collection,
    required String id,
    required Map<String, Object?> data,
    required String hash,
    required int baseRev,
  });

  /// صفحة من كل ما حُفظ على الخادم بعد [after] من كل الجداول معًا، مرتبة
  /// بوقت الحفظ على الخادم ثم بالمعرّف. استعلام واحد لكل الجداول: السحب بلا
  /// جديد يكلّف قراءة واحدة (خطة Spark محدودة القراءات).
  Future<List<RemoteDoc>> pullChanges({PullCursor? after, int limit = 200});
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

class RemoteWrite {
  const RemoteWrite({
    required this.collection,
    required this.id,
    required this.data,
    required this.hash,
  });
  final String collection;
  final String id;
  final Map<String, Object?> data;
  final String hash;
}

class RemoteDoc {
  const RemoteDoc({
    required this.collection,
    required this.id,
    required this.data,
    required this.cursor,
  });

  /// اسم الجدول.
  final String collection;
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

/// انتهى دخول حساب الصيدلية على هذا الجهاز (كلمة مرور تغيّرت أو حساب أُوقف).
class SyncSignedOutException implements Exception {
  const SyncSignedOutException();
  @override
  String toString() =>
      'انتهى ربط هذا الجهاز. أعد ربطه من الإعدادات، ثم «ربط الأجهزة»';
}

/// أخطاء مؤقتة: العملية تبقى في الطابور وتُعاد لاحقًا.
const remoteUnavailableCodes = {
  'unavailable',
  'deadline-exceeded',
  'network-request-failed',
  // انتهت حصة اليوم المجانية؛ تتجدد كل يوم.
  'resource-exhausted',
};

/// هل هو انقطاع في الاتصال؟ الآيفون يبلّغ عن بعضه برمز unknown ونص فقط.
bool isConnectionLost(String code, String? message) =>
    remoteUnavailableCodes.contains(code) ||
    (message ?? '').contains('Network error');

/// انتهت حصة Firebase المجانية لليوم، والإنترنت موجود.
bool isQuotaError(String? error) => (error ?? '').contains('Quota');

const quotaText = 'انتهت حصة Firebase المجانية لهذا اليوم';

/// بداية الخطأ المحفوظ عند انقطاع الاتصال، وعند السحب من الخادم.
const offlinePrefix = 'غير متصل: ';
const pullPrefix = 'سحب: ';

/// خطأ المزامنة كما يفهمه المستخدم. النص الأصلي يبقى محفوظًا كما ورد.
String syncErrorText(String raw) {
  final e = raw.startsWith(pullPrefix) ? raw.substring(pullPrefix.length) : raw;
  if (isQuotaError(e)) return '$quotaText. تُكمل المزامنة وحدها غدًا';
  if (e.startsWith(offlinePrefix) || isConnectionLost('', e)) {
    return 'انقطع الإنترنت أثناء المزامنة';
  }
  if (e.contains('permission-denied')) {
    return 'رفض Firebase بعض البيانات. انشر قواعد Firestore (firestore-rules) '
        'من لوحة Firebase';
  }
  // رسائل البرنامج نفسه عربية وجاهزة للعرض.
  return RegExp('[\u0600-\u06FF]').hasMatch(e) ? e : 'لم تكتمل المزامنة: $e';
}
