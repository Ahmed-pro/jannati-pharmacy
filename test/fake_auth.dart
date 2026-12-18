import 'package:pharmaflow/auth/auth_gateway.dart';
import 'package:pharmaflow/sync/remote_store.dart';

class FakeAuthGateway implements AuthGateway {
  final accounts = <String, String>{}; // email -> password
  final members = <String, MemberProfile>{}; // uid -> profile
  bool online = true;
  String? _uid;

  void addAccount(
    String email,
    String password, {
    String role = 'owner',
    bool active = true,
    bool member = true,
  }) {
    accounts[email] = password;
    if (member) {
      members['uid-$email'] = MemberProfile(
        uid: 'uid-$email',
        email: email,
        displayName: 'أحمد',
        role: role,
        active: active,
      );
    }
  }

  /// محاكاة جلسة محفوظة على الجهاز من تشغيل سابق.
  set persistedUid(String? uid) => _uid = uid;

  @override
  String? get currentUid => _uid;

  @override
  Future<String> signIn(String email, String password) async {
    if (!online) {
      throw const AuthFailure(
        'لا يوجد اتصال بالإنترنت. أول تسجيل دخول يحتاج إنترنت',
      );
    }
    if (accounts[email] != password) {
      throw const AuthFailure('البريد الإلكتروني أو كلمة المرور غير صحيحة');
    }
    return _uid = 'uid-$email';
  }

  @override
  Future<MemberProfile?> fetchMember(String uid) async {
    if (!online) throw RemoteUnavailableException('offline');
    return members[uid];
  }

  @override
  Future<void> signOut() async => _uid = null;
}
