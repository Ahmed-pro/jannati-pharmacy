import 'dart:convert';

import 'package:drift/drift.dart';

import '../../core/clock.dart';
import '../../core/ids.dart';
import '../../core/session.dart';
import '../db/database.dart';

/// يكتب سجل التدقيق. يُستدعى داخل نفس معاملة العملية المدقَّقة.
class AuditLogger {
  AuditLogger(this.db, {this.clock = const Clock()});

  final AppDatabase db;
  final Clock clock;

  Future<void> log(
    SessionContext ctx,
    String action, {
    String? entityTable,
    String? entityId,
    Map<String, Object?>? details,
  }) {
    return db
        .into(db.auditLog)
        .insert(
          AuditLogCompanion.insert(
            id: newId(),
            createdAt: clock.nowMs(),
            createdBy: ctx.userId,
            deviceId: ctx.deviceId,
            action: action,
            entityTable: Value(entityTable),
            entityId: Value(entityId),
            details: Value(details == null ? null : jsonEncode(details)),
          ),
        );
  }
}
