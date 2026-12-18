import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

const dbFileName = 'pharmaflow.sqlite';

/// إعدادات الأمان لكل اتصال:
/// - WAL: الكتابة ذرية ولا تفسد الملف عند انقطاع الكهرباء أو إغلاق التطبيق.
/// - synchronous=FULL: لا تُعتبر المعاملة مكتملة قبل كتابتها فعليًا على القرص.
/// - foreign_keys=ON: فرض العلاقات بين الجداول.
void configureConnection(Database db) {
  db.execute('PRAGMA journal_mode = WAL');
  db.execute('PRAGMA synchronous = FULL');
  db.execute('PRAGMA foreign_keys = ON');
  db.execute('PRAGMA busy_timeout = 5000');
}

Future<File> databaseFile() async {
  final dir = await getApplicationSupportDirectory();
  return File(p.join(dir.path, dbFileName));
}

QueryExecutor openDatabaseFile(File file) =>
    NativeDatabase.createInBackground(file, setup: configureConnection);
