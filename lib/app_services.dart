import 'dart:io';

import 'package:flutter/widgets.dart';

import 'auth/auth_service.dart';
import 'auth/local_auth_gateway.dart';
import 'cloud/cloud_link.dart';
import 'data/repo/record_marks.dart';
import 'core/dates.dart';
import 'core/session.dart';
import 'data/backup/backup_service.dart';
import 'data/db/database.dart';
import 'data/repo/cashbox_service.dart';
import 'data/repo/customers_repo.dart';
import 'data/repo/employees_service.dart';
import 'data/repo/expenses_service.dart';
import 'data/repo/health_service.dart';
import 'data/repo/medical_repo.dart';
import 'data/repo/medicines_repo.dart';
import 'data/repo/purchases_service.dart';
import 'data/repo/sales_service.dart';
import 'data/repo/stock_service.dart';
import 'data/repo/suppliers_repo.dart';
import 'data/reports/reports_service.dart';
import 'license/license_service.dart';
import 'printing/printer_service.dart';
import 'sync/sync_pull.dart' show waitingParentMarker;
import 'sync/sync_runner.dart';

/// الخدمات المشتركة للتطبيق، تُمرر للشاشات عبر [AppScope].
class AppServices {
  AppServices({
    required this.db,
    required this.auth,
    required this.syncRunner,
    this.cloud,
    this.localGateway,
    this.license,
    this.backups,
    this.dbFile,
    this.restart,
    this.isDemo = false,
  });

  /// نسخة تجريبية للزبائن: حساب جاهز، وتُفتح بكود للمدة التي فيه.
  final bool isDemo;

  /// النسخ الاحتياطي (null في الاختبارات).
  final BackupService? backups;

  /// ملف قاعدة البيانات الحالي (للاستعادة).
  final File? dbFile;

  /// إعادة تشغيل التطبيق بقاعدة البيانات من جديد (بعد الاستعادة).
  final Future<void> Function()? restart;

  /// ربط أجهزة الصيدلية (null = التطبيق بُني دون بيانات Firebase).
  final CloudLink? cloud;

  /// تفعيل التطبيق بكود (null = بلا تفعيل: الاختبارات).
  final LicenseService? license;

  /// حسابات الدخول على الجهاز (null في بعض الاختبارات).
  final LocalAuthGateway? localGateway;
  bool get isLocal => localGateway != null;

  final AppDatabase db;
  late final medicines = MedicinesRepo(db);
  late final medical = MedicalRepo(db);
  late final stock = StockService(db);
  late final health = HealthService(db);
  late final suppliers = SuppliersRepo(db);
  late final customers = CustomersRepo(db);
  late final purchases = PurchasesService(db);
  late final sales = SalesService(db);
  late final cashbox = CashboxService(db);
  late final expenses = ExpensesService(db);
  late final employees = EmployeesService(db);
  late final reports = ReportsService(db);
  late final printer = ReceiptPrinter(db);

  final AuthService auth;

  /// null = الجهاز غير مربوط بأجهزة أخرى.
  final SyncRunner? syncRunner;

  /// إحصاءات طابور المزامنة (تتحدث تلقائيًا).
  Stream<SyncCounts> watchSyncCounts() {
    return db
        .customSelect(
          "SELECT "
          // عدة تعديلات على نفس الصنف تُرفع مرة واحدة، فتُعد مرة.
          "COUNT(DISTINCT CASE WHEN status = 'pending' "
          "AND NOT ${localOnlySql('sync_outbox')} "
          "THEN entity_table || ':' || entity_id END) AS pending, "
          // ما يحتاج قرارًا في شاشة المزامنة، لا عدد التعديلات المرفوضة.
          "(SELECT COUNT(*) FROM sync_conflicts WHERE resolved_at IS NULL "
          "AND local_payload <> '$waitingParentMarker') AS conflicts, "
          "SUM(CASE WHEN status = 'pending' AND attempts > 0 THEN 1 ELSE 0 END) AS failing, "
          "(SELECT message FROM sync_errors ORDER BY id DESC LIMIT 1) AS last_error "
          "FROM sync_outbox",
          readsFrom: {db.syncOutbox, db.syncErrors, db.syncConflicts},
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

/// يوم الأرقام المعروضة. حين يتغير بعد منتصف الليل تُحسب الشاشات التي تسأل
/// عنه من جديد، وتبقى نوافذها المفتوحة وما كُتب فيها.
class TodayScope extends InheritedWidget {
  const TodayScope({super.key, required this.today, required super.child});

  /// بصيغة YYYY-MM-DD.
  final String today;

  static String of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TodayScope>()?.today ??
      todayLocal();

  @override
  bool updateShouldNotify(TodayScope oldWidget) => today != oldWidget.today;
}

/// المستخدم الحالي والجهاز والصلاحية، متاح لكل الشاشات بعد تسجيل الدخول.
/// يوضع فوق الـ Navigator حتى تصل إليه كل الشاشات المفتوحة فوق بعضها.
class SessionScope extends InheritedWidget {
  const SessionScope({super.key, required this.session, required super.child});

  /// null عندما لا يوجد مستخدم مسجّل.
  final SessionContext? session;

  static SessionContext of(BuildContext context) {
    final s = context
        .dependOnInheritedWidgetOfExactType<SessionScope>()
        ?.session;
    if (s == null) throw StateError('لا يوجد مستخدم مسجّل');
    return s;
  }

  @override
  bool updateShouldNotify(SessionScope oldWidget) =>
      session?.userId != oldWidget.session?.userId ||
      session?.role != oldWidget.session?.role ||
      session?.readOnly != oldWidget.session?.readOnly;
}
