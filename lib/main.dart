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
import 'auth/local_auth_gateway.dart';
import 'cloud/cloud_link.dart';
import 'cloud/firebase_cloud_backend.dart';
import 'cloud/firebase_config.dart';
import 'core/demo_build.dart';
import 'core/sfx.dart';
import 'data/backup/backup_service.dart';
import 'data/db/connection.dart';
import 'data/db/database.dart';
import 'data/demo/demo_account.dart';
import 'license/license.dart';
import 'license/license_service.dart';
import 'license/network_time.dart';
import 'license/revocation.dart';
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

class _RootState extends State<_Root> with WidgetsBindingObserver {
  AppServices? _services;
  Timer? _backupTimer;
  bool _backingUp = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _backupTimer = Timer.periodic(
      const Duration(hours: 1),
      (_) => _autoBackup(),
    );
    _load();
  }

  @override
  void dispose() {
    _backupTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _autoBackup();
  }

  /// نسخة احتياطية تلقائية يومية على الجهاز (في الخلفية)، ولو بقي التطبيق
  /// مفتوحًا أيامًا دون إغلاق.
  Future<void> _autoBackup() async {
    final s = _services;
    if (s == null || _backingUp) return;
    _backingUp = true;
    try {
      await s.backups?.autoBackupIfDue(s.db);
    } catch (_) {
      // تُعاد المحاولة بعد ساعة أو عند الرجوع للتطبيق.
    } finally {
      _backingUp = false;
    }
  }

  Future<void> _load() async {
    final services = await _buildServices(restart: _restart);
    await ThemeController.instance.load(services.db);
    if (!mounted) return;
    setState(() {
      _services = services;
    });
    unawaited(_autoBackup());
  }

  Future<void> _restart() async {
    final old = _services;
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
        home: _Loading(),
      );
    }
    return PharmaApp(key: ObjectKey(s), services: s);
  }
}

/// أول فتح للنسخة التجريبية يجهّز بياناتها، وقد يأخذ ثواني على جوال بطيء.
class _Loading extends StatelessWidget {
  const _Loading();

  @override
  Widget build(BuildContext context) => const Scaffold(
    body: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircularProgressIndicator(),
          if (isDemoBuild)
            Padding(
              padding: EdgeInsets.only(top: 20),
              child: Text('لحظات ويجهز البرنامج'),
            ),
        ],
      ),
    ),
  );
}

Future<AppServices> _buildServices({
  required Future<void> Function() restart,
}) async {
  // قاعدة البيانات المحلية أولًا: هي مصدر الحقيقة ولا تحتاج إنترنت.
  final file = await databaseFile();
  final db = AppDatabase(openDatabaseFile(file));
  await Sounds.instance.init(db);
  final support = await getApplicationSupportDirectory();
  // النسخة التجريبية بلا نسخ احتياطي، فلا تُنقل بياناتها إلى تجربة جديدة.
  final backups = isDemoBuild
      ? null
      : BackupService(backupsDir: Directory(p.join(support.path, 'backups')));

  final gateway = LocalAuthGateway(db);
  await gateway.init();
  final license = LicenseService(
    // ملف آخر للتجريبية: من كانت عنده نسخة بلا كود لا يكمل مهلتها.
    file: File(
      p.join(support.path, isDemoBuild ? 'trial.json' : 'license.json'),
    ),
    deviceCode: deviceCodeFrom(await LicenseService.hardwareId(db.deviceId)),
    trueTime: isDemoBuild ? networkTime : null,
  );
  final auth = AuthService(db, gateway);
  await license.load(
    existingInstall: !isDemoBuild && await gateway.hasAccounts(),
  );
  // بعد الكود لا قبله، فتنتهي مبيعات الشهر الوهمية يوم بدأت التجربة.
  if (isDemoBuild && license.state == LicenseState.active) {
    await prepareDemo(db, gateway, auth);
  }
  license.watch();
  unawaited(license.syncClock());
  await auth.restoreSession();

  final cloud = isDemoBuild ? null : await _buildCloud(db, gateway, auth);
  if (cloud != null) {
    license.attachRevocation(
      FirestoreRevocationSource(FirebaseFirestore.instance),
    );
    unawaited(license.checkRevocation());
  }
  final runner = cloud == null || !cloud.isLinked
      ? null
      : (_buildRunner(db, cloud)..start());

  return AppServices(
    db: db,
    auth: auth,
    syncRunner: runner,
    cloud: cloud,
    localGateway: gateway,
    license: license,
    backups: backups,
    dbFile: file,
    restart: restart,
    isDemo: isDemoBuild,
  );
}

/// null إن بُني التطبيق دون بيانات Firebase، أو تعذر تشغيله على هذا الجهاز:
/// التطبيق يعمل كاملًا على الجهاز نفسه.
Future<CloudLink?> _buildCloud(
  AppDatabase db,
  LocalAuthGateway gateway,
  AuthService auth,
) async {
  final options = firebaseOptions;
  if (options == null) return null;
  try {
    if (Firebase.apps.isEmpty) await Firebase.initializeApp(options: options);
    final firestore = FirebaseFirestore.instance;
    // لا نعتمد على كاش Firestore؛ القاعدة المحلية (SQLite) هي المرجع.
    firestore.settings = const Settings(persistenceEnabled: false);
    final link = CloudLink(
      db: db,
      backend: FirebaseCloudBackend(FirebaseAuth.instance, firestore),
      gateway: gateway,
      auth: auth,
    );
    await link.init();
    return link;
  } catch (e) {
    debugPrint('Firebase: $e');
    return null;
  }
}

SyncRunner _buildRunner(AppDatabase db, CloudLink cloud) => SyncRunner(
  SyncEngine(
    db,
    FirestoreRemoteStore(
      FirebaseFirestore.instance,
      pharmacyId: () => cloud.activeId,
    ),
  )..beforePull = cloud.syncAccounts,
  connectivityChanges: Connectivity().onConnectivityChanged.map(
    (r) => r.any((x) => x != ConnectivityResult.none),
  ),
);
