/// بيانات عضو الصيدلية كما في Firestore: members/{uid}
class MemberProfile {
  const MemberProfile({
    required this.uid,
    required this.email,
    required this.displayName,
    required this.role,
    required this.active,
    this.permissions,
  });

  final String uid;
  final String email;
  final String displayName;
  final String role; // owner | pharmacist | cashier
  final bool active;

  /// صلاحيات مخصصة (أسماء مفصولة بفواصل)، null = صلاحيات الدور.
  final String? permissions;
}

/// خطأ تسجيل دخول برسالة عربية مفهومة للمستخدم.
class AuthFailure implements Exception {
  const AuthFailure(this.message);
  final String message;
  @override
  String toString() => message;
}

/// واجهة مزود الهوية (Firebase Auth في التطبيق، ووهمي في الاختبارات).
abstract class AuthGateway {
  /// المستخدم المسجّل حاليًا (يبقى محفوظًا على الجهاز دون إنترنت).
  String? get currentUid;

  /// يتطلب إنترنت. يعيد UID أو يرمي [AuthFailure].
  Future<String> signIn(String email, String password);

  /// يقرأ بيانات العضوية من الخادم. يرمي RemoteUnavailableException دون إنترنت.
  Future<MemberProfile?> fetchMember(String uid);

  Future<void> signOut();
}
