import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'app_services.dart';
import 'auth/auth_service.dart';
import 'auth/firebase_auth_gateway.dart';
import 'auth/local_auth_gateway.dart';
import 'data/db/connection.dart';
import 'data/db/database.dart';
import 'sync/firestore_remote_store.dart';
import 'sync/sync_engine.dart';
import 'sync/sync_runner.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // قاعدة البيانات المحلية أولًا: هي مصدر الحقيقة ولا تحتاج إنترنت.
  final db = AppDatabase(openDatabaseFile(await databaseFile()));

  AuthService? auth;
  SyncRunner? runner;
  String? firebaseError;
  LocalAuthGateway? localGateway;
  if (localMode) {
    localGateway = LocalAuthGateway(db);
    await localGateway.init();
    auth = AuthService(db, localGateway);
    await auth.restoreSession();
  } else {
    try {
      await Firebase.initializeApp();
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

  if (auth != null && !localMode) {
    await auth.restoreSession();
    // المزامنة تعمل فقط والمستخدم مسجّل (قواعد Firestore تتطلب ذلك).
    var started = false;
    void onUser() {
      if (auth!.current.value != null && !started) {
        started = true;
        runner!.start();
        unawaited(auth.refreshMembership());
      }
    }

    auth.current.addListener(onUser);
    onUser();
  }

  runApp(
    PharmaApp(
      services: AppServices(
        db: db,
        auth: auth,
        syncRunner: runner,
        firebaseError: firebaseError,
        localGateway: localGateway,
      ),
    ),
  );
}
