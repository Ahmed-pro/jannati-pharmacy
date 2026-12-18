import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../core/errors.dart';
import '../core/ids.dart';
import '../data/db/database.dart';
import 'auth_gateway.dart';

/// وضع التشغيل المحلي: يُفعَّل عند البناء بـ --dart-define=PHARMAFLOW_LOCAL=true.
/// للتجربة على جهاز واحد دون Firebase: الحسابات محفوظة على الجهاز،
/// والمزامنة بين الأجهزة معطلة (العمليات تبقى في طابور المزامنة ولا تضيع).
const localMode = bool.fromEnvironment('PHARMAFLOW_LOCAL');

const _accountsKey = 'local_accounts';
const _sessionKey = 'local_session_uid';
const _iterations = 20000;

class LocalAuthGateway implements AuthGateway {
  LocalAuthGateway(this.db);

  final AppDatabase db;
  String? _uid;

  /// يُستدعى مرة عند بدء التطبيق لقراءة الجلسة المحفوظة.
  Future<void> init() async => _uid = await db.getSetting(_sessionKey);

  Future<Map<String, dynamic>> _accounts() async {
    final raw = await db.getSetting(_accountsKey);
    return raw == null ? {} : jsonDecode(raw) as Map<String, dynamic>;
  }

  Future<bool> hasAccounts() async => (await _accounts()).isNotEmpty;

  static String _hash(String salt, String password) {
    List<int> bytes = utf8.encode('$salt:$password');
    for (var i = 0; i < _iterations; i++) {
      bytes = sha256.convert(bytes).bytes;
    }
    return base64Encode(bytes);
  }

  /// إنشاء حساب المالك (مرة واحدة فقط، عند أول تشغيل).
  Future<void> createOwner({
    required String name,
    required String email,
    required String password,
  }) async {
    final e = email.trim().toLowerCase();
    if (name.trim().isEmpty) throw const BusinessException('أدخل الاسم');
    if (!e.contains('@') && e.length < 3) {
      throw const BusinessException('أدخل بريدًا إلكترونيًا أو اسم مستخدم');
    }
    if (password.length < 6) {
      throw const BusinessException('كلمة المرور 6 أحرف على الأقل');
    }
    await db.transaction(() async {
      if (await hasAccounts()) {
        throw const BusinessException('حساب المالك موجود مسبقًا');
      }
      final salt = newId();
      await db.setSetting(
        _accountsKey,
        jsonEncode({
          e: {
            'uid': 'local-${newId()}',
            'name': name.trim(),
            'role': 'owner',
            'active': true,
            'salt': salt,
            'hash': _hash(salt, password),
          },
        }),
      );
    });
  }

  @override
  String? get currentUid => _uid;

  @override
  Future<String> signIn(String email, String password) async {
    final acc = (await _accounts())[email.trim().toLowerCase()];
    if (acc == null || _hash(acc['salt'] as String, password) != acc['hash']) {
      throw const AuthFailure('البريد الإلكتروني أو كلمة المرور غير صحيحة');
    }
    final uid = acc['uid'] as String;
    await db.setSetting(_sessionKey, uid);
    return _uid = uid;
  }

  @override
  Future<MemberProfile?> fetchMember(String uid) async {
    for (final entry in (await _accounts()).entries) {
      final a = entry.value as Map<String, dynamic>;
      if (a['uid'] == uid) {
        return MemberProfile(
          uid: uid,
          email: entry.key,
          displayName: a['name'] as String,
          role: a['role'] as String,
          active: a['active'] == true,
        );
      }
    }
    return null;
  }

  @override
  Future<void> signOut() async {
    await (db.delete(
      db.appSettings,
    )..where((t) => t.key.equals(_sessionKey))).go();
    _uid = null;
  }
}
