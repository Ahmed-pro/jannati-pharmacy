import 'dart:io';

import '../auth/auth_service.dart';
import '../auth/local_auth_gateway.dart';
import '../core/errors.dart';
import '../data/backup/backup_service.dart';
import '../data/db/database.dart';
import '../data/db/schema_sql.dart';
import 'cloud_backend.dart';

/// ماذا سيحدث لهذا الجهاز عند ربطه.
enum LinkKind {
  /// أول جهاز في الصيدلية: بياناته تُرفع وتصير بيانات الصيدلية.
  first,

  /// الصيدلية مربوطة من جهاز آخر: بياناتها تنزل وتحل محل بيانات هذا الجهاز.
  join,

  /// كان هذا الجهاز مربوطًا بها: يكمل من حيث توقف.
  resume,
}

/// ربط أجهزة الصيدلية الواحدة ببعضها عبر حساب الصيدلية على Firebase.
///
/// دخول الموظفين يبقى كما هو على الجهاز (يعمل دون إنترنت)، وحساباتهم
/// وصلاحياتهم تنتقل بين الأجهزة مع البيانات.
class CloudLink {
  CloudLink({
    required this.db,
    required this.backend,
    required this.gateway,
    this.auth,
  });

  /// معرّف الصيدلية المربوط بها الجهاز الآن.
  static const linkedKey = 'cloud_pid';

  /// آخر صيدلية كانت بيانات هذا الجهاز منها أو رُفعت إليها.
  static const lastKey = 'cloud_last_pid';

  final AppDatabase db;
  final CloudBackend backend;
  final LocalAuthGateway gateway;
  final AuthService? auth;

  String? _linked;
  bool get isLinked => _linked != null;

  /// مربوط لكن دخول حساب الصيدلية انتهى (تغيّرت كلمة مروره أو أُوقف).
  bool get needsSignIn => isLinked && backend.currentId != _linked;

  /// المعرّف الذي تُرفع إليه البيانات، أو null إن لم يعد الدخول صالحًا.
  String? get activeId => needsSignIn ? null : _linked;

  Future<void> init() async => _linked = await db.getSetting(linkedKey);

  /// الخطوة الأولى: الدخول بحساب الصيدلية ومعرفة نوع الربط. لا تغيّر شيئًا.
  Future<(String, LinkKind)> connect(String email, String password) async {
    final id = await backend.signIn(email, password);
    final remote = await backend.fetchAccounts(id);
    if (remote == null) {
      if (!await gateway.hasAccounts()) {
        await backend.signOut();
        throw const BusinessException(
          'لم يُربط أي جهاز بهذه الصيدلية بعد. ابدأ بالجهاز الذي عليه البيانات',
        );
      }
      return (id, LinkKind.first);
    }
    final last = await db.getSetting(lastKey);
    return (id, last == id ? LinkKind.resume : LinkKind.join);
  }

  /// الخطوة الثانية بعد موافقة المستخدم. بعدها يُعاد تشغيل التطبيق.
  Future<void> finish(
    String id,
    LinkKind kind, {
    BackupService? backups,
    File? dbFile,
  }) async {
    switch (kind) {
      case LinkKind.first:
        await _queueEverything();
        final mine = await gateway.exportAccounts();
        // قبل الاتصال: لو حفظ الخادم وانقطع التأكيد، تكون الإعادة إكمالًا
        // (resume) ولا تُستبدل بيانات هذا الجهاز.
        await db.setSetting(lastKey, id);
        var taken = false;
        await backend.updateAccounts(id, (remote) {
          taken = remote != null;
          return remote ?? mine;
        });
        if (taken) {
          await (db.delete(
            db.appSettings,
          )..where((t) => t.key.equals(lastKey))).go();
          throw const BusinessException(
            'جهاز آخر ربط هذه الصيدلية قبل لحظات. أعد المحاولة',
          );
        }
        await _setLinked(id);
      case LinkKind.resume:
        await _setLinked(id);
      case LinkKind.join:
        final accounts = await backend.fetchAccounts(id);
        if (accounts == null) {
          throw const BusinessException('تعذرت قراءة حسابات الصيدلية');
        }
        await backups!.replaceWithEmpty(
          liveDb: db,
          liveFile: dbFile!,
          fill: (empty) async {
            await empty.setSetting(linkedKey, id);
            await empty.setSetting(lastKey, id);
            await LocalAuthGateway(empty).applyAccounts(accounts);
          },
        );
    }
  }

  Future<void> _setLinked(String id) async {
    await db.setSetting(linkedKey, id);
    await db.setSetting(lastKey, id);
    _linked = id;
  }

  /// يفصل الجهاز. بياناته تبقى عليه كما هي.
  Future<void> unlink() async {
    await backend.signOut();
    await (db.delete(
      db.appSettings,
    )..where((t) => t.key.equals(linkedKey))).go();
    _linked = null;
  }

  /// كل ما على الجهاز ينتظر الرفع إلى صيدلية جديدة (فارغة)، حتى ما دخل من
  /// نسخة احتياطية ولم يمر بالطابور.
  Future<void> _queueEverything() => db.transaction(() async {
    await db.customStatement('DELETE FROM sync_state');
    await db.customStatement(
      "DELETE FROM app_settings WHERE key LIKE 'pull_cursor:%'",
    );
    await db.customStatement(
      "UPDATE sync_outbox SET status = 'pending', attempts = 0, "
      'last_error = NULL, synced_at = NULL',
    );
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    for (final t in syncedTables) {
      final rev = masterTables.contains(t) ? 'rev' : '0';
      // البيانات المرجعية (rev 1 من النظام) موجودة على كل جهاز.
      final where = t == 'expense_categories'
          ? "WHERE NOT (device_id = '$systemDeviceId' AND rev = 1)"
          : '';
      await db.customStatement(
        'INSERT OR IGNORE INTO sync_outbox '
        '(entity_table, entity_id, rev, status, attempts, created_at) '
        "SELECT '$t', id, $rev, 'pending', 0, ? FROM $t $where "
        'ORDER BY created_at',
        [now],
      );
    }
  });

  /// يوحّد حسابات الدخول والصلاحيات بين الأجهزة: لكل حساب آخر تعديل.
  Future<void> syncAccounts() async {
    final id = activeId;
    if (id == null) return;
    final mine = await gateway.exportAccounts();
    final merged = await backend.updateAccounts(
      id,
      (remote) => LocalAuthGateway.mergeAccounts(mine, remote),
    );
    if (await gateway.applyAccounts(merged)) await auth?.refreshMembership();
  }
}
