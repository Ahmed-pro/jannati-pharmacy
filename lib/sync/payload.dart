import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show Variable;

import '../data/db/database.dart';

/// يقرأ السجل كما هو في SQLite (أسماء الأعمدة الأصلية) لرفعه إلى Firestore،
/// فيبقى شكل البيانات متطابقًا بين القاعدة المحلية والسحابة.
Future<Map<String, Object?>?> readRow(
  AppDatabase db,
  String table,
  String id,
) async {
  final row = await db
      .customSelect(
        'SELECT * FROM "$table" WHERE id = ?',
        variables: [Variable.withString(id)],
      )
      .getSingleOrNull();
  return row == null ? null : Map<String, Object?>.from(row.data);
}

/// JSON بترتيب مفاتيح ثابت (حتى يكون الـ hash متطابقًا على كل الأجهزة).
String canonicalJson(Map<String, Object?> data) {
  final keys = data.keys.where((k) => !k.startsWith('_')).toList()..sort();
  return jsonEncode({for (final k in keys) k: data[k]});
}

String payloadHash(Map<String, Object?> data) =>
    sha256.convert(utf8.encode(canonicalJson(data))).toString();
