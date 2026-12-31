import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

/// قارئ وكاتب بسيطان لملفات Excel (xlsx): ورقة واحدة، نصوص وأرقام فقط.
/// يكفيان لنموذج استيراد الأدوية دون مكتبة إضافية.
class XlsxException implements Exception {
  const XlsxException(this.message);
  final String message;
  @override
  String toString() => message;
}

const _listsSheet = 'القوائم';

/// قائمتا اختيار مرتبطتان: عمود رئيسي، وعمود فرعي يعرض فروع الرئيسي المختار
/// في نفس السطر، و[lists] قوائم مستقلة لأعمدة أخرى. القوائم نفسها في ورقة
/// ثانية ليراها المستخدم.
class XlsxChoices {
  const XlsxChoices({
    required this.mainColumn,
    required this.subColumn,
    required this.tree,
    this.lists = const {},
    this.mainTitle = 'التصنيف الرئيسي',
    this.subTitle = 'التصنيف الفرعي',
  });
  final int mainColumn;
  final int subColumn;

  /// الرئيسي ← فروعه.
  final Map<String, List<String>> tree;

  /// رقم العمود ← قائمته.
  final Map<int, List<String>> lists;
  final String mainTitle;
  final String subTitle;

  static const _lastRow = 5000;

  /// العمود الأول أسماء الرئيسي، وبعده عمود لفروع كل واحد بنفس الترتيب.
  String _validations(String Function(int) col) {
    final mains = "'$_listsSheet'!\$A\$1:\$A\$${tree.length}";
    final (m, s) = (col(mainColumn), col(subColumn));
    final subs = tree.values.fold(0, (a, l) => l.length > a ? l.length : a);
    final first = "'$_listsSheet'!\$B\$1";
    final at = 'MATCH(\$${m}2,$mains,0)-1';
    String rule(String column, String formula, String title, String text) =>
        '<dataValidation type="list" allowBlank="1" showInputMessage="1" '
        'showErrorMessage="1" errorTitle="$title" error="$text" '
        'sqref="${column}2:$column$_lastRow">'
        '<formula1>${_esc(formula)}</formula1></dataValidation>';
    return '<dataValidations count="${2 + lists.length}">'
        '${rule(m, mains, mainTitle, 'اختر من القائمة')}'
        '${rule(s, 'OFFSET($first,0,$at,COUNTA(OFFSET($first,0,$at,$subs,1)),1)', subTitle, 'اختر $mainTitle أولًا ثم $subTitle من القائمة')}'
        '${[for (final (i, e) in lists.entries.indexed) _simple(col, i, e, rule)].join()}'
        '</dataValidations>';
  }

  String _simple(
    String Function(int) col,
    int i,
    MapEntry<int, List<String>> e,
    String Function(String, String, String, String) rule,
  ) {
    final c = col(1 + tree.length + i);
    return rule(
      col(e.key),
      "'$_listsSheet'!\$$c\$1:\$$c\$${e.value.length}",
      'قائمة',
      'اختر من القائمة',
    );
  }

  String _sheet(String Function(int) col) {
    final lists = [tree.keys.toList(), ...tree.values, ...this.lists.values];
    final depth = lists.fold(0, (a, l) => l.length > a ? l.length : a);
    final out = StringBuffer(
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
      '<sheetViews><sheetView workbookViewId="0" rightToLeft="1"/></sheetViews>'
      '<cols><col min="1" max="${lists.length}" width="34" customWidth="1"/></cols><sheetData>',
    );
    for (var r = 0; r < depth; r++) {
      out.write('<row r="${r + 1}">');
      for (var c = 0; c < lists.length; c++) {
        if (r >= lists[c].length) continue;
        out.write(
          '<c r="${col(c)}${r + 1}" t="inlineStr"${c == 0 ? ' s="1"' : ''}>'
          '<is><t xml:space="preserve">${_esc(lists[c][r])}</t></is></c>',
        );
      }
      out.write('</row>');
    }
    out.write('</sheetData></worksheet>');
    return out.toString();
  }
}

String _esc(String s) => const HtmlEscape(HtmlEscapeMode.element).convert(s);

/// يكتب ملف xlsx من صفوف نصية (الصف الأول عناوين بخط عريض)، باتجاه
/// من اليمين لليسار.
///
/// [numeric] أعمدة تُكتب أرقامًا ليجمعها Excel، وما لا يُقرأ رقمًا يبقى نصًا.
/// الباركود يبقى نصًا حتى لا تضيع أصفاره.
Uint8List writeXlsx(
  List<List<String>> rows, {
  String sheetName = 'الأدوية',
  Set<int> numeric = const {},
  XlsxChoices? choices,
}) {
  String col(int i) {
    var n = i + 1;
    var s = '';
    while (n > 0) {
      final r = (n - 1) % 26;
      s = String.fromCharCode(65 + r) + s;
      n = (n - 1) ~/ 26;
    }
    return s;
  }

  final sheet = StringBuffer()
    ..write('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>')
    ..write(
      '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
      '<sheetViews><sheetView workbookViewId="0" rightToLeft="1"/></sheetViews>'
      '<cols><col min="1" max="20" width="20" customWidth="1"/></cols><sheetData>',
    );
  for (var r = 0; r < rows.length; r++) {
    sheet.write('<row r="${r + 1}">');
    for (var c = 0; c < rows[r].length; c++) {
      final v = rows[r][c];
      if (v.isEmpty) continue;
      if (r > 0 && numeric.contains(c)) {
        final n = v.replaceAll(',', '');
        if (RegExp(r'^-?\d+(\.\d+)?$').hasMatch(n)) {
          sheet.write('<c r="${col(c)}${r + 1}"><v>$n</v></c>');
          continue;
        }
      }
      sheet.write(
        '<c r="${col(c)}${r + 1}" t="inlineStr"${r == 0 ? ' s="1"' : ''}>'
        '<is><t xml:space="preserve">${_esc(v)}</t></is></c>',
      );
    }
    sheet.write('</row>');
  }
  sheet.write('</sheetData>');
  if (choices != null) sheet.write(choices._validations(col));
  sheet.write('</worksheet>');
  final lists = choices?._sheet(col);

  final ct =
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
      '<Default Extension="xml" ContentType="application/xml"/>'
      '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
      '<Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'
      '${lists == null ? '' : '<Override PartName="/xl/worksheets/sheet2.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'}'
      '<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>'
      '</Types>';
  const rels =
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>'
      '</Relationships>';
  final wb =
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
      'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
      '<sheets><sheet name="${_esc(sheetName)}" sheetId="1" r:id="rId1"/>'
      '${lists == null ? '' : '<sheet name="$_listsSheet" sheetId="2" r:id="rId3"/>'}</sheets></workbook>';
  final wbRels =
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>'
      '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>'
      '${lists == null ? '' : '<Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet2.xml"/>'}'
      '</Relationships>';
  const styles =
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
      '<fonts count="2"><font><sz val="11"/><name val="Calibri"/></font>'
      '<font><b/><sz val="11"/><name val="Calibri"/></font></fonts>'
      '<fills count="2"><fill><patternFill patternType="none"/></fill>'
      '<fill><patternFill patternType="gray125"/></fill></fills>'
      '<borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>'
      '<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>'
      '<cellXfs count="2"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>'
      '<xf numFmtId="0" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1"/></cellXfs>'
      '</styleSheet>';

  final a = Archive()
    ..add(ArchiveFile.string('[Content_Types].xml', ct))
    ..add(ArchiveFile.string('_rels/.rels', rels))
    ..add(ArchiveFile.string('xl/workbook.xml', wb))
    ..add(ArchiveFile.string('xl/_rels/workbook.xml.rels', wbRels))
    ..add(ArchiveFile.string('xl/styles.xml', styles))
    ..add(ArchiveFile.string('xl/worksheets/sheet1.xml', sheet.toString()));
  if (lists != null) {
    a.add(ArchiveFile.string('xl/worksheets/sheet2.xml', lists));
  }
  return ZipEncoder().encodeBytes(a);
}

/// يخزن Excel بعض الكسور بخطأ ثنائي صغير (9.300000000000001 بدل 9.3).
/// نعيدها كما يعرضها Excel: 15 رقمًا معنويًا.
String cleanXlsxNumber(String v) {
  final d = v.contains(RegExp('[.eE]')) ? double.tryParse(v) : null;
  if (d == null || !d.isFinite) return v;
  if (d == d.truncateToDouble() && d.abs() < 1e15) return d.toStringAsFixed(0);
  return double.parse(d.toStringAsPrecision(15)).toString();
}

/// يقرأ الورقة الأولى صفوفًا من النصوص. الأرقام تُعاد كما خزنها Excel
/// (تواريخ Excel أرقام تسلسلية؛ تُحوّل لاحقًا).
List<List<String>> readXlsx(Uint8List bytes) {
  final Archive zip;
  try {
    zip = ZipDecoder().decodeBytes(bytes);
  } on Object {
    throw const XlsxException('الملف ليس ملف Excel (xlsx) صالحًا');
  }
  String? text(String name) {
    final f = zip.findFile(name);
    return f == null ? null : utf8.decode(f.content);
  }

  // مسار الورقة الأولى من workbook.xml وعلاقاته.
  var sheetPath = 'xl/worksheets/sheet1.xml';
  final wb = text('xl/workbook.xml');
  final wbRels = text('xl/_rels/workbook.xml.rels');
  if (wb == null) {
    throw const XlsxException('الملف ليس ملف Excel (xlsx) صالحًا');
  }
  final first = XmlDocument.parse(wb).findAllElements('sheet').firstOrNull;
  final rid = first?.attributes
      .where((a) => a.name.local == 'id')
      .firstOrNull
      ?.value;
  if (rid != null && wbRels != null) {
    final rel = XmlDocument.parse(wbRels)
        .findAllElements('Relationship')
        .where((e) => e.getAttribute('Id') == rid)
        .firstOrNull;
    final target = rel?.getAttribute('Target');
    if (target != null) {
      sheetPath = target.startsWith('/')
          ? target.substring(1)
          : 'xl/${target.replaceFirst(RegExp(r'^\./'), '')}';
    }
  }
  final sheet = text(sheetPath);
  if (sheet == null) throw const XlsxException('لم أجد ورقة بيانات في الملف');

  final shared = <String>[];
  final ss = text('xl/sharedStrings.xml');
  if (ss != null) {
    for (final si in XmlDocument.parse(ss).findAllElements('si')) {
      shared.add(si.findAllElements('t').map((t) => t.innerText).join());
    }
  }

  int colIndex(String ref) {
    var n = 0;
    for (final ch in ref.codeUnits) {
      if (ch < 65 || ch > 90) break;
      n = n * 26 + (ch - 64);
    }
    return n - 1;
  }

  final rows = <List<String>>[];
  for (final row in XmlDocument.parse(sheet).findAllElements('row')) {
    final cells = <int, String>{};
    var next = 0;
    for (final c in row.findElements('c')) {
      final ref = c.getAttribute('r');
      final i = ref == null ? next : colIndex(ref);
      next = i + 1;
      final t = c.getAttribute('t');
      final v = c.getElement('v')?.innerText ?? '';
      final value = switch (t) {
        's' =>
          (int.tryParse(v) ?? -1) >= 0 && int.parse(v) < shared.length
              ? shared[int.parse(v)]
              : '',
        'inlineStr' => c.findAllElements('t').map((e) => e.innerText).join(),
        'str' => v,
        _ => cleanXlsxNumber(v),
      };
      cells[i] = value.trim();
    }
    final width = cells.isEmpty
        ? 0
        : cells.keys.reduce((a, b) => a > b ? a : b) + 1;
    rows.add([for (var i = 0; i < width; i++) cells[i] ?? '']);
  }
  return rows;
}
