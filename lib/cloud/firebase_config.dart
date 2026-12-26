import 'dart:io';

import 'package:firebase_core/firebase_core.dart';

/// بيانات مشروع Firebase، تُعطى عند البناء:
/// `--dart-define-from-file=firebase/config.json` (انظر config.example.json).
/// ليست سرية؛ الحماية من قواعد Firestore ومن تسجيل الدخول.
const _projectId = String.fromEnvironment('FIREBASE_PROJECT_ID');
const _senderId = String.fromEnvironment('FIREBASE_SENDER_ID');
const _androidApiKey = String.fromEnvironment('FIREBASE_ANDROID_API_KEY');
const _androidAppId = String.fromEnvironment('FIREBASE_ANDROID_APP_ID');
const _iosApiKey = String.fromEnvironment('FIREBASE_IOS_API_KEY');
const _iosAppId = String.fromEnvironment('FIREBASE_IOS_APP_ID');

/// null = بُني التطبيق دون Firebase: يعمل كل شيء إلا ربط الأجهزة.
FirebaseOptions? get firebaseOptions {
  final ios = Platform.isIOS;
  final apiKey = ios ? _iosApiKey : _androidApiKey;
  final appId = ios ? _iosAppId : _androidAppId;
  if (_projectId.isEmpty || apiKey.isEmpty || appId.isEmpty) return null;
  return FirebaseOptions(
    apiKey: apiKey,
    appId: appId,
    messagingSenderId: _senderId,
    projectId: _projectId,
    iosBundleId: ios ? 'ps.pharmaflow.pharmaflow' : null,
  );
}
