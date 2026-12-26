import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show Value;

import '../core/errors.dart';
import '../core/ids.dart';
import '../core/permissions.dart';
import '../data/db/database.dart';
import 'auth_gateway.dart';

const _accountsKey = 'local_accounts';
const _sessionKey = 'local_session_uid';
const _iterations = 20000;

/// نسخة قائمة الصلاحيات المحفوظة مع الحساب. 2 = فيها «عرض سعر الشراء».
const _permsVersion = 2;

/// حسابات الدخول محفوظة على الجهاز وتعمل دون إنترنت. عند ربط الأجهزة
/// (CloudLink) تتوحد بينها.
class LocalAuthGateway implements AuthGateway {
  LocalAuthGateway(this.db);

  final AppDatabase db;
  String? _uid;

  /// يُستدعى مرة عند بدء التطبيق لقراءة الجلسة المحفوظة.
  Future<void> init() async {
    await _upgradePermissions();
    _uid = await db.getSetting(_sessionKey);
  }

  /// 1.8: الكاشير يرى سعر الشراء. تُضاف مرة واحدة للحسابات الموجودة، فإن
  /// أزالها المالك بعدها لا ترجع.
  Future<void> _upgradePermissions() => db.transaction(() async {
    final accs = await _accounts();
    var changed = false;
    for (final e in accs.entries.toList()) {
      final a = Map<String, dynamic>.from(e.value as Map);
      if (a['role'] == 'owner' || a['permsV'] == _permsVersion) continue;
      final perms = parsePermissions(a['perms'] as String?);
      if (perms != null && a['role'] == 'cashier') {
        perms.add(Permission.viewPurchasePrice.name);
        a['perms'] = perms.join(',');
        await (db.update(db.appUsers)
              ..where((t) => t.id.equals(a['uid'] as String)))
            .write(AppUsersCompanion(permissions: Value(a['perms'] as String)));
      }
      a['permsV'] = _permsVersion;
      accs[e.key] = a;
      changed = true;
    }
    if (changed) await _save(accs);
  });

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
            'v': _nowMs(),
            'salt': salt,
            'hash': _hash(salt, password),
          },
        }),
      );
    });
  }

  /// كل الحسابات على هذا الجهاز (للمالك: إدارة الموظفين).
  Future<List<MemberProfile>> listMembers() async {
    final list = [
      for (final e in (await _accounts()).entries)
        _profile(e.key, e.value as Map<String, dynamic>),
    ];
    list.sort((a, b) {
      if (a.role == 'owner' && b.role != 'owner') return -1;
      if (b.role == 'owner' && a.role != 'owner') return 1;
      return a.displayName.compareTo(b.displayName);
    });
    return list;
  }

  static MemberProfile _profile(String login, Map<String, dynamic> a) =>
      MemberProfile(
        uid: a['uid'] as String,
        email: login,
        displayName: a['name'] as String,
        role: a['role'] as String,
        active: a['active'] == true,
        permissions: a['perms'] as String?,
      );

  static void _checkPassword(String password) {
    if (password.length < 6) {
      throw const BusinessException('كلمة المرور 6 أحرف على الأقل');
    }
  }

  Future<void> _save(Map<String, dynamic> accounts) =>
      db.setSetting(_accountsKey, jsonEncode(accounts));

  MapEntry<String, dynamic> _find(Map<String, dynamic> accs, String uid) =>
      accs.entries.firstWhere(
        (e) => (e.value as Map)['uid'] == uid,
        orElse: () => throw const BusinessException('الحساب غير موجود'),
      );

  /// إضافة موظف بحساب دخول خاص به. يرمي إن كان اسم الدخول مستخدمًا.
  Future<String> addMember({
    required String name,
    required String login,
    required String password,
    required String role,
    required String permissions,
  }) async {
    final l = login.trim().toLowerCase();
    if (name.trim().isEmpty) throw const BusinessException('أدخل اسم الموظف');
    if (l.length < 3 || l.contains(' ')) {
      throw const BusinessException('اسم الدخول 3 أحرف على الأقل ودون مسافات');
    }
    if (role != 'pharmacist' && role != 'cashier') {
      throw const BusinessException('اختر دور الموظف');
    }
    _checkPassword(password);
    final uid = 'local-${newId()}';
    await db.transaction(() async {
      final accs = await _accounts();
      if (accs.containsKey(l)) {
        throw const BusinessException('اسم الدخول مستخدم لحساب آخر');
      }
      final salt = newId();
      accs[l] = {
        'uid': uid,
        'name': name.trim(),
        'role': role,
        'active': true,
        'perms': permissions,
        'permsV': _permsVersion,
        'v': _nowMs(),
        'salt': salt,
        'hash': _hash(salt, password),
      };
      await _save(accs);
    });
    return uid;
  }

  /// تعديل اسم الموظف ودوره وصلاحياته وتفعيله. حساب المالك لا يُعدل دوره.
  Future<void> updateMember(
    String uid, {
    String? name,
    String? role,
    String? permissions,
    bool? active,
  }) async {
    await db.transaction(() async {
      final accs = await _accounts();
      final a = Map<String, dynamic>.from(_find(accs, uid).value as Map);
      if (a['role'] == 'owner' &&
          ((role != null && role != 'owner') || active == false)) {
        throw const BusinessException('لا يمكن تغيير دور المالك أو إيقافه');
      }
      if (role != null && a['role'] != 'owner') {
        if (role != 'pharmacist' && role != 'cashier') {
          throw const BusinessException('اختر دور الموظف');
        }
        a['role'] = role;
      }
      if (name != null) {
        if (name.trim().isEmpty) {
          throw const BusinessException('أدخل اسم الموظف');
        }
        a['name'] = name.trim();
      }
      if (permissions != null && a['role'] != 'owner') {
        a['perms'] = permissions;
        a['permsV'] = _permsVersion;
      }
      if (active != null) a['active'] = active;
      a['v'] = _nowMs();
      accs[_find(accs, uid).key] = a;
      await _save(accs);
    });
    // تحديث النسخة المحلية للعضوية ليُطبق التغيير فورًا.
    final m = await fetchMember(uid);
    if (m != null) {
      await (db.update(db.appUsers)..where((t) => t.id.equals(uid))).write(
        AppUsersCompanion(
          displayName: Value(m.displayName),
          role: Value(m.role),
          active: Value(m.active),
          permissions: Value(m.permissions),
        ),
      );
    }
  }

  /// تعيين كلمة مرور جديدة (المالك لموظف، أو لنفسه).
  Future<void> setPassword(String uid, String password) async {
    _checkPassword(password);
    await db.transaction(() async {
      final accs = await _accounts();
      final entry = _find(accs, uid);
      final a = Map<String, dynamic>.from(entry.value as Map);
      final salt = newId();
      a['salt'] = salt;
      a['hash'] = _hash(salt, password);
      a['v'] = _nowMs();
      accs[entry.key] = a;
      await _save(accs);
    });
  }

  // ------------------------------------------------ توحيد الحسابات بين الأجهزة

  static int _nowMs() => DateTime.now().toUtc().millisecondsSinceEpoch;

  /// نص ثابت لنفس الحسابات (مرتّب بالاسم) كي لا يُكتب على الخادم بلا تغيير.
  static String _encode(Map<String, dynamic> accs) =>
      jsonEncode({for (final k in accs.keys.toList()..sort()) k: accs[k]});

  Future<String> exportAccounts() async => _encode(await _accounts());

  /// لكل اسم دخول: النسخة الأحدث تعديلًا (v)، وعند التساوي نسخة الخادم.
  static String mergeAccounts(String mine, String? remote) {
    if (remote == null) return mine;
    final out = jsonDecode(remote) as Map<String, dynamic>;
    var changed = false;
    int v(Object? a) => ((a as Map?)?['v'] as int?) ?? -1;
    for (final e in (jsonDecode(mine) as Map<String, dynamic>).entries) {
      if (out.containsKey(e.key) && v(e.value) <= v(out[e.key])) continue;
      out[e.key] = e.value;
      changed = true;
    }
    return changed ? _encode(out) : remote;
  }

  /// يعتمد الحسابات الموحّدة على هذا الجهاز، ويعيد true إن تغيّر شيء.
  /// تعديل محلي حصل أثناء الاتصال لا يضيع. أسماء أصحاب الحسابات تُحفظ أيضًا
  /// لتظهر على عمليات الأجهزة الأخرى.
  Future<bool> applyAccounts(String merged) => db.transaction(() async {
    final before = await exportAccounts();
    final next = mergeAccounts(before, merged);
    if (next == before) return false;
    await db.setSetting(_accountsKey, next);
    for (final m in await listMembers()) {
      await db
          .into(db.appUsers)
          .insertOnConflictUpdate(
            AppUsersCompanion.insert(
              id: m.uid,
              email: m.email,
              displayName: m.displayName,
              role: m.role,
              active: m.active,
              cachedAt: _nowMs(),
              permissions: Value(m.permissions),
            ),
          );
    }
    return true;
  });

  @override
  String? get currentUid => _uid;

  @override
  Future<String> signIn(String email, String password) async {
    final acc = (await _accounts())[email.trim().toLowerCase()];
    if (acc == null || _hash(acc['salt'] as String, password) != acc['hash']) {
      throw const AuthFailure('اسم الدخول أو كلمة المرور غير صحيحة');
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
          permissions: a['perms'] as String?,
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
