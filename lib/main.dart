import 'dart:async';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'app.dart';
import 'app_services.dart';
import 'auth/auth_service.dart';
import 'auth/firebase_auth_gateway.dart';
import 'auth/local_auth_gateway.dart';
import 'core/sfx.dart';
import 'data/backup/backup_service.dart';
import 'data/db/connection.dart';
import 'data/db/database.dart';
import 'license/license.dart';
import 'license/license_service.dart';
import 'sync/firestore_remote_store.dart';
import 'sync/sync_engine.dart';
import 'sync/sync_runner.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const _Root());
}

/// يبني الخدمات، ويعيد بناءها من جديد عند الطلب (بعد استعادة نسخة).
class _Root extends StatefulWidget {
  const _Root();

  @override
  State<_Root> createState() => _RootState();
}

class _RootState extends State<_Root> {
  AppServices? _services;
  VoidCallback? _detach;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final (services, detach) = await _buildServices(restart: _restart);
    await ThemeController.instance.load(services.db);
    if (!mounted) return;
    setState(() {
      _services = services;
      _detach = detach;
    });
    // نسخة احتياطية تلقائية يومية على الجهاز (في الخلفية).
    unawaited(
      services.backups!.autoBackupIfDue(services.db).catchError((Object _) {
        return null;
      }),
    );
  }

  Future<void> _restart() async {
    final old = _services;
    _detach?.call();
    setState(() => _services = null);
    old?.syncRunner?.dispose();
    old?.license?.dispose();
    try {
      await old?.db.close();
    } catch (_) {
      // مغلقة مسبقًا (الاستعادة تغلقها قبل استبدال الملف).
    }
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final s = _services;
    if (s == null) {
      return const MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Scaffold(body: Center(child: CircularProgressIndicator())),
      );
    }
    return PharmaApp(key: ObjectKey(s), services: s);
  }
}

Future<(AppServices, VoidCallback)> _buildServices({
  required Future<void> Function() restart,
}) async {
  // قاعدة البيانات المحلية أولًا: هي مصدر الحقيقة ولا تحتاج إنترنت.
  final file = await databaseFile();
  final db = AppDatabase(openDatabaseFile(file));
  await Sounds.instance.init(db);
  final support = await getApplicationSupportDirectory();
  final backups = BackupService(
    backupsDir: Directory(p.join(support.path, 'backups')),
  );

  AuthService? auth;
  SyncRunner? runner;
  String? firebaseError;
  LocalAuthGateway? localGateway;
  LicenseService? license;
  VoidCallback detach = () {};
  if (localMode) {
    localGateway = LocalAuthGateway(db);
    await localGateway.init();
    license = LicenseService(
      file: File(p.join(support.path, 'license.json')),
      deviceCode: deviceCodeFrom(await LicenseService.hardwareId(db.deviceId)),
    );
    await license.load(existingInstall: await localGateway.hasAccounts());
    license.watch();
    auth = AuthService(db, localGateway);
    await auth.restoreSession();
  } else {
    try {
      if (Firebase.apps.isEmpty) await Firebase.initializeApp();
      final firestore = FirebaseFirestore.instance;
      // لا نعتمد على كاش Firestore؛ القاعدة المحلية (SQLite) هي المرجع.
      firestore.settings = const Settings(persistenceEnabled: false);
      auth = AuthService(
        db,
        FirebaseAuthGateway(FirebaseAuth.instance, firestore),
      );
      final online = Connectivity().onConnectivityChanged.map(
        (r) => r.any((x) => x != ConnectivityResult.none),
      );
      runner = SyncRunner(
        SyncEngine(
          db,
          FirestoreRemoteStore(
            firestore,
            uploaderUid: () => FirebaseAuth.instance.currentUser?.uid,
          ),
        ),
        connectivityChanges: online,
      );
    } catch (e) {
      firebaseError = e.toString();
    }
  }

  if (auth != null && runner != null) {
    await auth.restoreSession();
    // المزامنة تعمل فقط والمستخدم مسجّل (قواعد Firestore تتطلب ذلك).
    var started = false;
    final a = auth;
    final r = runner;
    void onUser() {
      if (a.current.value != null && !started) {
        started = true;
        r.start();
        unawaited(a.refreshMembership());
      }
    }

    a.current.addListener(onUser);
    detach = () => a.current.removeListener(onUser);
    onUser();
  }

  return (
    AppServices(
      db: db,
      auth: auth,
      syncRunner: runner,
      firebaseError: firebaseError,
      localGateway: localGateway,
      license: license,
      backups: backups,
      dbFile: file,
      restart: restart,
    ),
    detach,
  );
}
