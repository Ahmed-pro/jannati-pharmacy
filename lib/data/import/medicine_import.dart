import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../../core/clock.dart';
import '../../core/dates.dart';
import '../../core/errors.dart';
import '../../core/money.dart';
import '../../core/permissions.dart';
import '../../core/session.dart';
import '../db/database.dart';
import '../repo/medicines_repo.dart';
import '../repo/stock_service.dart';
import 'xlsx.dart';

/// أعمدة نموذج الاستيراد بالترتيب. (*) = مطلوب.
const importColumns = [
  'الاسم التجاري *',
  'الاسم العلمي',
  'الباركود',
  'سعر الشراء *',
  'سعر البيع *',
  'الحد الأدنى للمخزون',
  'رقم التشغيلة',
  'تاريخ الانتهاء',
  'الكمية',
];

/// نموذج Excel فارغ مع سطرين للتوضيح (يُحذفان أو يُستبدلان).
Uint8List importTemplate() => writeXlsx([
  importColumns,
  [
    'Panadol 500mg 24 Tabs',
    'Paracetamol',
    '6291100000017',
    '6.50',
    '12',
    '10',
    'PN2401',
    '03/2028',
    '50',
  ],
  [
    'Brufen 400mg 30 Tabs',
    'Ibuprofen',
    '',
    '9',
    '15',
    '5',
    'BR778',
    '11/2028',
    '20',
  ],
]);

class ImportRow {
  const ImportRow({
    required this.rowNo,
    required this.input,
    this.existingId,
    this.batchNo,
    this.expiry,
    this.qty = 0,
  });
  final int rowNo;
  final MedicineInput input;

  /// صنف موجود بنفس الباركود أو الاسم: يُضاف له المخزون فقط.
  final String? existingId;
  final String? batchNo;
  final String? expiry;
  final int qty;
}

class ImportPlan {
  const ImportPlan({
    required this.rows,
    required this.errors,
    required this.fileHash,
  });
  final List<ImportRow> rows;

  /// أخطاء بأرقام الأسطر كما في Excel. أي خطأ يمنع الاستيراد كله.
  final List<String> errors;
  final String fileHash;

  int get newCount => rows.where((r) => r.existingId == null).length;
  int get existingCount => rows.length - newCount;
  int get totalQty => rows.fold(0, (a, r) => a + r.qty);
  Money get totalCost => rows.fold(
    const Money.zero(),
    (a, r) => a + r.input.purchasePrice.times(r.qty),
  );
  bool get ok => errors.isEmpty && rows.isNotEmpty;
}

/// استيراد الأدوية من Excel: فحص كامل أولًا، ثم إدخال الكل في معاملة واحدة
/// (أصناف جديدة + رصيد افتتاحي موثّق كحركة مخزون). نفس الملف لا يُستورد مرتين.
class MedicineImporter {
  MedicineImporter(this.db, {this.clock = const Clock()})
    : meds = MedicinesRepo(db),
      stock = StockService(db);

  final AppDatabase db;
  final Clock clock;
  final MedicinesRepo meds;
  final StockService stock;

  static String _hashKey(String h) => 'import.medicines.$h';

  Future<ImportPlan> plan(Uint8List bytes) async {
    final hash = sha256.convert(bytes).toString();
    final List<List<String>> sheet;
    try {
      sheet = readXlsx(bytes);
    } on XlsxException catch (e) {
      throw BusinessException(e.message);
    }
    final errors = <String>[];
    if (await db.getSetting(_hashKey(hash)) != null) {
      errors.add(
        'هذا الملف استُورد من قبل. لن يُستورد مرة ثانية حتى لا تتكرر الكميات.',
      );
    }
    if (sheet.isEmpty) {
      return ImportPlan(rows: const [], errors: ['الملف فارغ'], fileHash: hash);
    }

    // تحديد الأعمدة من صف العناوين (بدون * والمسافات)، وإلا بالترتيب.
    String norm(String s) => s.replaceAll('*', '').trim();
    final header = sheet.first.map(norm).toList();
    final idx = <int>[
      for (var i = 0; i < importColumns.length; i++)
        header.contains(norm(importColumns[i]))
            ? header.indexOf(norm(importColumns[i]))
            : i,
    ];
    if (!header.contains(norm(importColumns[0]))) {
      errors.add(
        'الصف الأول يجب أن يحوي عناوين النموذج (حمّل النموذج من التطبيق).',
      );
    }

    final existing = await db.select(db.medicines).get();
    final byBarcode = {
      for (final m in existing)
        if ((m.barcode ?? '').isNotEmpty) m.barcode!: m.id,
    };
    final byName = {
      for (final m in existing) m.tradeName.trim().toLowerCase(): m.id,
    };
    final seenNames = <String>{};
    final seenBarcodes = <String>{};
    final today = clock.todayLocal();
    final rows = <ImportRow>[];

    for (var r = 1; r < sheet.length; r++) {
      final line = r + 1; // رقم السطر كما يظهر في Excel
      String cell(int c) {
        final i = idx[c];
        return i < sheet[r].length ? sheet[r][i].trim() : '';
      }

      if (List.generate(importColumns.length, cell).every((v) => v.isEmpty)) {
        continue;
      }
      final rowErrors = <String>[];
      final name = cell(0);
      if (name.isEmpty) rowErrors.add('الاسم التجاري مطلوب');
      final barcode = cell(2).replaceAll(RegExp(r'\.0$'), '');
      final buy = Money.tryParse(cell(3));
      final sell = Money.tryParse(cell(4));
      if (buy == null || buy.isNegative) rowErrors.add('سعر الشراء غير صحيح');
      if (sell == null || !sell.isPositive) rowErrors.add('سعر البيع غير صحيح');
      final minStock = cell(5).isEmpty
          ? 0
          : int.tryParse(cell(5).replaceAll(RegExp(r'\.0$'), ''));
      if (minStock == null || minStock < 0) {
        rowErrors.add('الحد الأدنى رقم صحيح');
      }
      final qty = cell(8).isEmpty
          ? 0
          : int.tryParse(cell(8).replaceAll(RegExp(r'\.0$'), ''));
      if (qty == null || qty < 0) rowErrors.add('الكمية رقم صحيح');

      String? expiry;
      if ((qty ?? 0) > 0) {
        expiry = _expiry(cell(7));
        if (expiry == null) {
          rowErrors.add('تاريخ الانتهاء مطلوب مع الكمية (مثال: 03/2027)');
        } else if (expiry.compareTo(today) < 0) {
          rowErrors.add('الدواء منتهي الصلاحية ($expiry)');
        }
      }

      final key = name.toLowerCase();
      if (name.isNotEmpty && !seenNames.add(key)) {
        rowErrors.add('الاسم مكرر في الملف');
      }
      if (barcode.isNotEmpty && !seenBarcodes.add(barcode)) {
        rowErrors.add('الباركود مكرر في الملف');
      }
      final existingId = byBarcode[barcode] ?? byName[key];
      if (barcode.isNotEmpty &&
          byBarcode[barcode] != null &&
          byName[key] != null &&
          byBarcode[barcode] != byName[key]) {
        rowErrors.add('الباركود لصنف آخر موجود');
      }

      if (rowErrors.isNotEmpty) {
        errors.add('السطر $line: ${rowErrors.join('، ')}');
        continue;
      }
      rows.add(
        ImportRow(
          rowNo: line,
          existingId: existingId,
          input: MedicineInput(
            tradeName: name,
            scientificName: cell(1).isEmpty ? null : cell(1),
            barcode: barcode.isEmpty ? null : barcode,
            purchasePrice: buy!,
            salePrice: sell!,
            minStock: minStock!,
          ),
          batchNo: cell(6).isEmpty ? 'افتتاحي' : cell(6),
          expiry: expiry,
          qty: qty!,
        ),
      );
    }
    if (rows.isEmpty && errors.isEmpty) errors.add('لا توجد أصناف في الملف');
    return ImportPlan(rows: rows, errors: errors, fileHash: hash);
  }

  /// يقبل "03/2027" أو "2027-03-31" أو رقم تاريخ Excel التسلسلي.
  static String? _expiry(String v) {
    final serial = double.tryParse(v);
    if (serial != null && serial > 20000 && serial < 80000) {
      final d = DateTime.utc(1899, 12, 30).add(Duration(days: serial.floor()));
      return formatDate(d);
    }
    return parseExpiry(v);
  }

  /// يُدخل كل الأسطر في معاملة واحدة: إما كلها أو لا شيء.
  Future<int> apply(SessionContext ctx, ImportPlan plan) async {
    requirePermission(ctx, Permission.manageInventory);
    if (!plan.ok) {
      throw const BusinessException('صحّح الأخطاء في الملف أولًا');
    }
    return db.transaction(() async {
      if (await db.getSetting(_hashKey(plan.fileHash)) != null) {
        throw const BusinessException('هذا الملف استُورد من قبل');
      }
      for (final r in plan.rows) {
        final id = r.existingId ?? await meds.create(ctx, r.input);
        if (r.qty > 0) {
          await stock.addOpeningStock(
            ctx,
            medicineId: id,
            batchNo: r.batchNo!,
            expiryInput: r.expiry!,
            qty: r.qty,
            unitCost: r.input.purchasePrice,
          );
        }
      }
      await db.setSetting(_hashKey(plan.fileHash), '${clock.nowMs()}');
      return plan.rows.length;
    });
  }
}
