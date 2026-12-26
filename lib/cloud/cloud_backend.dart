/// حساب الصيدلية على السحابة وحسابات الدخول المشتركة بين أجهزتها.
/// التطبيق الفعلي: FirebaseCloudBackend.
abstract class CloudBackend {
  /// حساب الصيدلية المسجّل على هذا الجهاز (يبقى محفوظًا دون إنترنت).
  String? get currentId;

  /// يعيد معرّف الصيدلية، أو يرمي AuthFailure برسالة واضحة.
  Future<String> signIn(String email, String password);
  Future<void> signOut();

  /// حسابات الدخول كما على الخادم، أو null إن لم يُربط أي جهاز بعد.
  Future<String?> fetchAccounts(String id);

  /// يقرأ الحسابات ويكتب ما يعيده [merge] في معاملة واحدة، ويعيد الناتج.
  Future<String> updateAccounts(
    String id,
    String Function(String? remote) merge,
  );
}
