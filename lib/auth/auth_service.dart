import 'package:flutter/foundation.dart';

import 'package:drift/drift.dart' show Value;

import '../core/clock.dart';
import '../core/permissions.dart';
import '../core/session.dart';
import '../data/db/database.dart';
import '../data/repo/audit.dart';
import '../sync/remote_store.dart';
import 'auth_gateway.dart';

/// إدارة الجلسة:
/// - أول تسجيل دخول على الجهاز يتطلب إنترنت (للتحقق من الحساب والعضوية).
/// - بعدها يعمل التطبيق دون إنترنت بالاعتماد على الجلسة المحفوظة ونسخة
///   محلية من بيانات العضوية والصلاحيات.
/// - عند توفر الإنترنت تُحدَّث العضوية؛ إن أُلغي تفعيل الحساب يُسجَّل خروجه.
class AuthService {
  AuthService(this.db, this.gateway, {this.clock = const Clock()})
    : _audit = AuditLogger(db, clock: clock);

  final AppDatabase db;
  final AuthGateway gateway;
  final Clock clock;
  final AuditLogger _audit;

  final current = ValueNotifier<AppUser?>(null);

  Future<SessionContext> sessionFor(AppUser user) async => SessionContext(
    userId: user.id,
    deviceId: await db.deviceId(),
    role: user.role,
    permissions: parsePermissions(user.permissions),
  );

  /// استعادة الجلسة عند فتح التطبيق (تعمل دون إنترنت).
  Future<AppUser?> restoreSession() async {
    final uid = gateway.currentUid;
    if (uid == null) {
      current.value = null;
      return null;
    }
    final cached = await (db.select(
      db.appUsers,
    )..where((t) => t.id.equals(uid))).getSingleOrNull();
    if (cached == null || !cached.active) {
      await gateway.signOut();
      current.value = null;
      return null;
    }
    current.value = cached;
    return cached;
  }

  /// تحديث بيانات العضوية من الخادم إن أمكن (لا يفشل دون إنترنت).
  Future<void> refreshMembership() async {
    final user = current.value;
    if (user == null) return;
    try {
      final member = await gateway.fetchMember(user.id);
      if (member == null || !member.active) {
        await _cache(user.id, member, activeOverride: false);
        await signOut(reason: 'membership_revoked');
        return;
      }
      current.value = await _cache(user.id, member);
    } on RemoteUnavailableException {
      // دون إنترنت: نستمر بالنسخة المحلية.
    }
  }

  Future<AppUser> signIn(String email, String password) async {
    final e = email.trim();
    if (e.isEmpty || password.isEmpty) {
      throw const AuthFailure('أدخل البريد الإلكتروني وكلمة المرور');
    }
    final uid = await gateway.signIn(e, password);
    MemberProfile? member;
    try {
      member = await gateway.fetchMember(uid);
    } on RemoteUnavailableException {
      await gateway.signOut();
      throw const AuthFailure(
        'تعذر التحقق من الحساب. أول تسجيل دخول على هذا الجهاز يحتاج اتصالًا بالإنترنت',
      );
    }
    if (member == null || !member.active) {
      await gateway.signOut();
      throw const AuthFailure(
        'هذا الحساب غير مفعّل في الصيدلية. اطلب من المالك تفعيله',
      );
    }
    final user = await _cache(uid, member);
    await _audit.log(await sessionFor(user), 'login');
    current.value = user;
    return user;
  }

  Future<void> signOut({String reason = 'user'}) async {
    final user = current.value;
    if (user != null) {
      await _audit.log(
        await sessionFor(user),
        'logout',
        details: {'reason': reason},
      );
    }
    await gateway.signOut();
    current.value = null;
  }

  Future<AppUser> _cache(
    String uid,
    MemberProfile? m, {
    bool? activeOverride,
  }) async {
    final existing = await (db.select(
      db.appUsers,
    )..where((t) => t.id.equals(uid))).getSingleOrNull();
    final row = AppUsersCompanion.insert(
      id: uid,
      email: m?.email ?? existing?.email ?? '',
      displayName: m?.displayName ?? existing?.displayName ?? '',
      role: m?.role ?? existing?.role ?? 'cashier',
      active: activeOverride ?? m?.active ?? false,
      cachedAt: clock.nowMs(),
      permissions: Value(m == null ? existing?.permissions : m.permissions),
    );
    await db.into(db.appUsers).insertOnConflictUpdate(row);
    return (db.select(db.appUsers)..where((t) => t.id.equals(uid))).getSingle();
  }
}

const roleLabels = {'owner': 'مالك', 'pharmacist': 'صيدلي', 'cashier': 'كاشير'};

extension AppUserRole on AppUser {
  String get roleLabel => roleLabels[role] ?? role;
  bool get isOwner => role == 'owner';
}
