import 'package:flutter/widgets.dart';

import 'auth/auth_service.dart';
import 'data/db/database.dart';
import 'sync/sync_runner.dart';

/// الخدمات المشتركة للتطبيق، تُمرر للشاشات عبر [AppScope].
class AppServices {
  AppServices({
    required this.db,
    required this.auth,
    required this.syncRunner,
    this.firebaseError,
  });

  final AppDatabase db;

  /// null إذا لم يُعدّ Firebase بعد (ملف google-services.json غير موجود).
  final AuthService? auth;
  final SyncRunner? syncRunner;
  final String? firebaseError;

  /// إحصاءات طابور المزامنة (تتحدث تلقائيًا).
  Stream<SyncCounts> watchSyncCounts() {
    return db
        .customSelect(
          "SELECT "
          "SUM(CASE WHEN status = 'pending' THEN 1 ELSE 0 END) AS pending, "
          "SUM(CASE WHEN status = 'conflict' THEN 1 ELSE 0 END) AS conflicts, "
          "SUM(CASE WHEN status = 'pending' AND attempts > 0 THEN 1 ELSE 0 END) AS failing, "
          "(SELECT message FROM sync_errors ORDER BY id DESC LIMIT 1) AS last_error "
          "FROM sync_outbox",
          readsFrom: {db.syncOutbox, db.syncErrors},
        )
        .watchSingle()
        .map(
          (r) => SyncCounts(
            pending: r.read<int?>('pending') ?? 0,
            conflicts: r.read<int?>('conflicts') ?? 0,
            failing: r.read<int?>('failing') ?? 0,
            lastError: r.read<String?>('last_error'),
          ),
        );
  }
}

class SyncCounts {
  const SyncCounts({
    this.pending = 0,
    this.conflicts = 0,
    this.failing = 0,
    this.lastError,
  });
  final int pending;
  final int conflicts;
  final int failing;
  final String? lastError;
}

class AppScope extends InheritedWidget {
  const AppScope({super.key, required this.services, required super.child});

  final AppServices services;

  static AppServices of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppScope>()!.services;

  @override
  bool updateShouldNotify(AppScope oldWidget) => services != oldWidget.services;
}
