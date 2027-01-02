import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

import '../auth/auth_service.dart';
import '../auth/local_auth_gateway.dart';
import '../data/db/database.dart';
import '../license/firestore_revocation.dart';
import '../license/revocation.dart';
import '../sync/firestore_remote_store.dart';
import '../sync/sync_engine.dart';
import '../sync/sync_runner.dart';
import 'cloud_link.dart';
import 'firebase_cloud_backend.dart';
import 'firebase_config.dart';

/// كل ما يلمس Firebase يُبنى هنا. النسخة التجريبية تضع مكان هذا الملف
/// tool/trial/firebase_setup.dart.txt، فلا يدخلها Firebase (tool/build_trial.sh).

/// null إن بُني التطبيق دون بيانات Firebase، أو تعذر تشغيله على هذا الجهاز:
/// التطبيق يعمل كاملًا على الجهاز نفسه.
Future<CloudLink?> buildCloud(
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

SyncRunner buildRunner(AppDatabase db, CloudLink cloud) => SyncRunner(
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

/// قائمة الأجهزة الموقوفة، بعد تشغيل Firebase.
RevocationSource buildRevocation() =>
    FirestoreRevocationSource(FirebaseFirestore.instance);
