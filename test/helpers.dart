import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:pharmaflow/core/ids.dart';
import 'package:pharmaflow/core/session.dart';
import 'package:pharmaflow/data/db/connection.dart';
import 'package:pharmaflow/data/db/database.dart';

AppDatabase memoryDb() =>
    AppDatabase(NativeDatabase.memory(setup: configureConnection));

Future<SessionContext> localCtx(AppDatabase db) async => SessionContext(
  userId: 'user-1',
  deviceId: await db.deviceId(),
  role: 'owner',
);

/// ما أضافته نسخة الجداول 6 (2.1.0)، لصنع قاعدة من إصدار أقدم.
const undoSchema6 = [
  'ALTER TABLE medicines DROP COLUMN category',
  'ALTER TABLE medicines DROP COLUMN form',
  'ALTER TABLE medicines DROP COLUMN ingredients',
  'DROP TABLE substances',
  'DROP TABLE medical_info',
];

int _t = 1700000000000;
int ts() => _t += 1000;

Future<String> addMedicine(
  AppDatabase db,
  SessionContext ctx, {
  String name = 'باراسيتامول',
  String? barcode,
  int sale = 1500,
}) async {
  final id = newId();
  await db
      .into(db.medicines)
      .insert(
        MedicinesCompanion.insert(
          id: id,
          createdAt: ts(),
          createdBy: ctx.userId,
          deviceId: ctx.deviceId,
          updatedAt: ts(),
          updatedBy: ctx.userId,
          updatedDeviceId: ctx.deviceId,
          tradeName: name,
          barcode: Value(barcode),
          purchasePrice: 1000,
          salePrice: sale,
        ),
      );
  return id;
}

Future<String> addBatch(
  AppDatabase db,
  SessionContext ctx,
  String medId, {
  String expiry = '2099-12-31',
  String batchNo = 'B1',
}) async {
  final id = newId();
  await db
      .into(db.batches)
      .insert(
        BatchesCompanion.insert(
          id: id,
          createdAt: ts(),
          createdBy: ctx.userId,
          deviceId: ctx.deviceId,
          medicineId: medId,
          batchNo: batchNo,
          expiryDate: expiry,
          unitCost: 1000,
        ),
      );
  return id;
}

Future<String> addMovement(
  AppDatabase db,
  SessionContext ctx,
  String medId,
  String batchId,
  String type,
  int qty, {
  String? reverses,
}) async {
  final id = newId();
  await db
      .into(db.stockMovements)
      .insert(
        StockMovementsCompanion.insert(
          id: id,
          createdAt: ts(),
          createdBy: ctx.userId,
          deviceId: ctx.deviceId,
          medicineId: medId,
          batchId: batchId,
          type: type,
          qtyDelta: qty,
          unitCost: 1000,
          reversesId: Value(reverses),
        ),
      );
  return id;
}

Future<List<SyncOutboxData>> outbox(AppDatabase db) =>
    (db.select(db.syncOutbox)..orderBy([(t) => OrderingTerm.asc(t.seq)])).get();
