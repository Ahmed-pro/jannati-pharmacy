import 'dart:typed_data';

import '../import/xlsx.dart';
import 'report.dart';

/// جداول التقرير في ورقة Excel واحدة: العناوين أولًا ثم الصفوف والإجمالي،
/// وبعدها أي جدول آخر. الأرقام تُكتب أرقامًا، والباركود نصًا.
Uint8List reportToXlsx(Report report) {
  final rows = <List<String>>[];
  final numeric = <int>{};
  for (final t in report.tables) {
    if (rows.isNotEmpty) {
      rows
        ..add(const [])
        ..add([t.title]);
    }
    rows
      ..add([for (final c in t.columns) c.title])
      ..addAll(t.rows)
      ..addAll([?t.footer]);
    for (final (i, c) in t.columns.indexed) {
      if (c.numeric) numeric.add(i);
    }
  }
  if (rows.isEmpty) {
    rows.addAll([
      for (final l in report.summary) [l.label, l.value],
    ]);
  }
  return writeXlsx(rows, sheetName: 'تقرير', numeric: numeric);
}
