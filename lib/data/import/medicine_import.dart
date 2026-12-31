import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show CustomExpression, OrderingTerm;

import '../../core/categories.dart';
import '../../core/clock.dart';
import '../../core/dates.dart';
import '../../core/errors.dart';
import '../../core/money.dart';
import '../../core/permissions.dart';
import '../../core/session.dart';
import '../../core/units.dart';
import '../db/database.dart';
import '../repo/medicines_repo.dart';
import '../repo/price_tiers.dart';
import '../repo/record_marks.dart';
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
  'نوع الوحدة',
  'عدد الشرائط في العلبة',
  'عدد الحبات في العلبة',
  'سعر بيع الشريط',
  'سعر بيع الحبة',
  'عدد الحبات في الشريط',
  mainCategoryLabel,
  subCategoryLabel,
];

/// الأعمدة من هنا اختيارية: ملف قديم بدونها يُستورد كما كان.
const _firstUnitColumn = 9;

/// نموذج Excel فارغ مع سطرين للتوضيح (يُحذفان أو يُستبدلان)، وقائمتا اختيار
/// للتصنيف. [used] تصنيفات كتبها المستخدم بنفسه، تظهر في القائمة أيضًا.
Uint8List importTemplate([Iterable<String?> used = const []]) => writeXlsx(
  [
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
      'علبة',
      '2',
      '',
      '',
      '',
      '12',
      'المسكنات وخافضات الحرارة',
      'مسكن وخافض حرارة',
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
      'علبة',
      '',
      '',
      '',
      '',
      '',
      'المسكنات وخافضات الحرارة',
      'مضاد التهاب ومسكن (NSAID)',
    ],
  ],
  choices: XlsxChoices(
    mainColumn: importColumns.indexOf(mainCategoryLabel),
    subColumn: importColumns.indexOf(subCategoryLabel),
    tree: categoryChoices(used),
  ),
);

class ImportRow {
  const ImportRow({
    required this.rowNo,
    required this.input,
    this.existingId,
    this.batchNo,
    this.expiry,
    this.qty = 0,
    this.factor = 1,
    this.split,
    this.fileQty = 0,
    this.fileCost = const Money.zero(),
    this.saleUnits,
    this.oldPrice,
    this.filePrice = const Money.zero(),
    this.restored = false,
    this.leftover,
  });

  /// صنف كان مؤرشفًا: يرجع للبيع والمخزون مع كميته الجديدة.
  final bool restored;

  /// كمية بقيت فيه من قبل الأرشفة، أو null.
  final String? leftover;
  final int rowNo;
  final MedicineInput input;

  /// صنف موجود بنفس الباركود أو الاسم: يُضاف له المخزون.
  final String? existingId;
  final String? batchNo;
  final String? expiry;

  /// الكمية بالوحدة الأساسية للصنف (ما يدخل المخزون).
  final int qty;

  /// كم تساوي وحدة الملف من الوحدة الأساسية.
  final int factor;

  /// صنف موجود بالعلبة والملف يقسمها: يُقسم مخزونه الحالي قبل الإضافة.
  final BoxSplit? split;

  /// الكمية وسعر الشراء كما كُتبا في الملف.
  final int fileQty;
  final Money fileCost;

  /// صنف موجود: أسعار البيع في الملف لكل وحداته، وسعره الحالي لنفس وحدة
  /// الملف. الكمية الجديدة تأخذ سعرها، والقديمة تبقى بسعرها.
  final List<SaleUnit>? saleUnits;
  final Money? oldPrice;
  final Money filePrice;
  bool get priceChanged => qty > 0 && oldPrice != null && oldPrice != filePrice;

  /// سعر الشراء × الكمية، كما يحسبها Excel.
  Money get fileTotal => fileCost.times(fileQty);
}

class BoxSplit {
  const BoxSplit({this.pieces, this.piecePrice, this.strips, this.stripPrice});
  final int? pieces;
  final Money? piecePrice;
  final int? strips;
  final Money? stripPrice;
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
  int get splitCount => rows.where((r) => r.split != null).length;
  List<ImportRow> get priceChanges =>
      rows.where((r) => r.priceChanged).toList();
  List<ImportRow> get restored => rows.where((r) => r.restored).toList();
  int get existingCount => rows.length - newCount;
  int get totalQty => rows.fold(0, (a, r) => a + r.fileQty);
  Money get totalCost =>
      rows.fold(const Money.zero(), (a, r) => a + r.fileTotal);

  /// الأسطر الأعلى قيمة: أسرع طريقة لاكتشاف كمية بالحبة مع سعر العلبة.
  List<ImportRow> get largest => ([
    ...rows.where((r) => r.fileQty > 0),
  ]..sort((a, b) => b.fileTotal.compareTo(a.fileTotal))).take(5).toList();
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
    String norm(String s) => s.replaceAll('*', '').trim().replaceAll('ه', 'ة');
    final header = sheet.first.map(norm).toList();
    final idx = <int>[
      for (var i = 0; i < importColumns.length; i++)
        header.contains(norm(importColumns[i]))
            ? header.indexOf(norm(importColumns[i]))
            : i < _firstUnitColumn
            ? i
            : -1,
    ];
    if (!header.contains(norm(importColumns[0]))) {
      errors.add(
        'الصف الأول يجب أن يحوي عناوين النموذج (حمّل النموذج من التطبيق).',
      );
    }

    // صنف محذوف لا يُضاف له مخزون: يُسجل صنفًا جديدًا بنفس الاسم.
    final existing =
        await (db.select(db.medicines)
              ..where(
                (t) => CustomExpression<bool>(
                  'NOT ${medicineDeletedSql('medicines.id')}',
                ),
              )
              ..orderBy([(t) => OrderingTerm.asc(t.createdAt)]))
            .get();
    // المتاح للبيع أولى من المؤرشف، والأقدم أولى إن تكرر.
    (Map<String, Medicine>, Map<String, Medicine>) index({
      required bool archived,
    }) {
      final codes = <String, Medicine>{};
      final names = <String, Medicine>{};
      for (final m in existing.where((m) => m.archived == archived)) {
        if (m.barcode case final code?) codes.putIfAbsent(code, () => m);
        names.putIfAbsent(m.tradeName.trim().toLowerCase(), () => m);
      }
      return (codes, names);
    }

    final (byBarcode, byName) = index(archived: false);
    final (archivedCode, archivedName) = index(archived: true);
    final used = await meds.usedCategories();
    final seenNames = <String>{};
    final seenBarcodes = <String>{};
    final today = clock.todayLocal();
    final rows = <ImportRow>[];

    for (var r = 1; r < sheet.length; r++) {
      final line = r + 1; // رقم السطر كما يظهر في Excel
      String cell(int c) {
        final i = idx[c];
        return i >= 0 && i < sheet[r].length ? sheet[r][i].trim() : '';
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

      final category = readCategory(cell(15), cell(16), used: used);
      if (category.error case final e?) rowErrors.add(e);

      final key = name.toLowerCase();
      if (name.isNotEmpty && !seenNames.add(key)) {
        rowErrors.add('الاسم مكرر في الملف');
      }
      if (barcode.isNotEmpty && !seenBarcodes.add(barcode)) {
        rowErrors.add('الباركود مكرر في الملف');
      }
      final named = byName[key];
      final coded = named != null && named.barcode == barcode
          ? named
          : byBarcode[barcode];
      if (coded != null && named != null && coded.id != named.id) {
        rowErrors.add('الباركود لصنف آخر موجود');
      }
      final old = coded ?? named ?? archivedCode[barcode] ?? archivedName[key];
      final restored = old != null && old.archived;
      if (restored && byBarcode[old.barcode] != null) {
        rowErrors.add(
          'الصنف مؤرشف وباركوده مستعمل الآن لـ'
          '«${byBarcode[old.barcode]!.tradeName}». غيّر باركود أحدهما أولًا',
        );
      }
      // ملف بلا نوع وحدة: السعر والكمية للعلبة إن كان الصنف مقسمًا أو في
      // الملف عدد شرائط أو حبات.
      final counts = [cell(10), cell(11), cell(14)].any((v) => v.isNotEmpty);
      final boxed = old?.saleUnits.any((u) => u.name == 'علبة') ?? counts;
      final units = _FileUnits.read(
        unit: cell(9).isEmpty && boxed ? 'علبة' : cell(9),
        strips: cell(10),
        pieces: cell(11),
        stripPrice: cell(12),
        piecePrice: cell(13),
        perStrip: cell(14),
        // صنف قديم بلا وحدة: لا يُعرف إن كان مخزونه علبًا أو حبات.
        autoSplit: old == null || old.unit != null,
        price: sell,
        errors: rowErrors,
      );
      var factor = units.factor;
      BoxSplit? split;
      List<SaleUnit>? newUnits;
      Money? oldPrice;
      if (old != null && old.unit == 'علبة' && old.canSplitBox && factor > 1) {
        // المخزون القديم يُقسم بسعره القديم، والجديد بسعر الملف.
        oldPrice = Money(old.salePrice);
        newUnits = [units.base!, ...units.packs];
        final before = repriceUnits(newUnits, 'علبة', oldPrice);
        Money? of(String name) =>
            before.where((u) => u.name == name).firstOrNull?.price;
        split = BoxSplit(
          pieces: units.split!.pieces,
          piecePrice: of('حبة'),
          strips: units.split!.strips,
          stripPrice: of('شريط'),
        );
      } else if (old != null && units.unit != null) {
        final match = old.saleUnits
            .where((u) => u.name == units.unit)
            .firstOrNull;
        final box = old.splitBoxUnit;
        if (match != null &&
            box != null &&
            units.split != null &&
            units.base!.name == old.unit &&
            units.factor != box.factor) {
          rowErrors.add(
            'العلبة في الملف ${units.factor} ${old.unit} وفي البرنامج '
            '${box.factor}. صحّح الملف، أو غيّرها من زر '
            '«تعديل الصنف»',
          );
        }
        if (match != null) {
          factor = match.factor;
        } else if (old.unit == null && factor == 1) {
          // صنف قديم بلا وحدة: تُسجل له وحدة الملف كما هي.
        } else {
          rowErrors.add(
            'الصنف موجود ووحدته «${old.unit ?? 'غير محددة'}»، '
            'أضف له وحدة «${units.unit}» من شاشة تعديل الصنف أولًا',
          );
        }
      }

      if (old != null && split == null && sell != null && rowErrors.isEmpty) {
        final name = units.unit ?? old.saleUnits.first.name;
        if (old.unit == null) {
          oldPrice = Money(old.salePrice);
          newUnits = [SaleUnit(name: units.unit ?? '', factor: 1, price: sell)];
        } else {
          oldPrice = old.saleUnits.firstWhere((u) => u.name == name).price;
          newUnits = repriceUnits(
            old.saleUnits,
            name,
            sell,
            explicit: units.explicit,
          );
        }
      }

      if (rowErrors.isNotEmpty) {
        errors.add('السطر $line: ${rowErrors.join('، ')}');
        continue;
      }
      final left = restored ? (await meds.stockOf(old.id)).totalQty : 0;
      rows.add(
        ImportRow(
          rowNo: line,
          existingId: old?.id,
          restored: restored,
          leftover: left == 0 ? null : describeQty(left, old!.saleUnits),
          input: MedicineInput(
            tradeName: name,
            scientificName: cell(1).isEmpty ? null : cell(1),
            barcode: barcode.isEmpty ? null : barcode,
            unit: units.base?.name,
            packs: units.packs,
            purchasePrice: _perBase(buy!, factor),
            salePrice: units.base?.price ?? sell!,
            minStock: minStock!,
            category: category.code,
          ),
          batchNo: cell(6).isEmpty ? 'افتتاحي' : cell(6),
          expiry: expiry,
          qty: qty! * factor,
          factor: factor,
          split: split,
          fileQty: qty,
          fileCost: buy,
          saleUnits: newUnits,
          oldPrice: oldPrice,
          filePrice: sell!,
        ),
      );
    }
    if (rows.isEmpty && errors.isEmpty) errors.add('لا توجد أصناف في الملف');
    return ImportPlan(rows: rows, errors: errors, fileHash: hash);
  }

  /// تكلفة الوحدة الأساسية مقرّبة لأقرب أغورة.
  static Money _perBase(Money cost, int factor) =>
      Money((cost.agorot * 2 + factor) ~/ (factor * 2));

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
        if (r.restored) {
          final m = await meds.get(id);
          if (m.archived) await meds.setArchived(ctx, id, m.rev, false);
        }
        if (r.split case final s?) {
          await stock.splitBox(
            ctx,
            medicineId: id,
            pieces: s.pieces,
            piecePrice: s.piecePrice,
            strips: s.strips,
            stripPrice: s.stripPrice,
          );
        }
        if (r.existingId != null && r.input.unit != null && r.factor == 1) {
          await meds.setUnitIfMissing(ctx, id, r.input.unit!);
        }
        if (r.existingId != null && r.input.category != null) {
          await meds.classify(ctx, id, category: r.input.category);
        }
        if (r.qty > 0) {
          await stock.addOpeningStock(
            ctx,
            medicineId: id,
            batchNo: r.batchNo!,
            expiryInput: r.expiry!,
            qty: r.qty,
            unitCost: r.input.purchasePrice,
            saleUnits: r.saleUnits,
          );
          if (r.existingId != null) {
            await meds.updateLastCost(ctx, id, r.input.purchasePrice);
          }
        }
      }
      await db.setSetting(_hashKey(plan.fileHash), '${clock.nowMs()}');
      return plan.rows.length;
    });
  }
}

/// وحدات سطر الملف. سعرا الشراء والبيع والكمية في الملف لـ«نوع الوحدة»،
/// والأعمدة الباقية لتقسيم العلبة وبيعها بالشريط أو الحبة.
class _FileUnits {
  const _FileUnits({
    this.unit,
    this.base,
    this.packs = const [],
    this.factor = 1,
    this.split,
    this.explicit = const {},
  });

  final BoxSplit? split;

  /// أسعار كُتبت في الملف للشريط والحبة (لا تُحسب).
  final Map<String, Money> explicit;

  /// الوحدة المكتوبة في الملف (علبة مثلًا).
  final String? unit;

  /// أصغر وحدة لها سعر بيع؛ بها يُعد المخزون.
  final SaleUnit? base;
  final List<SaleUnit> packs;
  final int factor;

  static _FileUnits read({
    required String unit,
    required String strips,
    required String pieces,
    required String stripPrice,
    required String piecePrice,
    required String perStrip,
    required bool autoSplit,
    required Money? price,
    required List<String> errors,
  }) {
    final before = errors.length;
    int? count(String v, String label) {
      if (v.isEmpty) return null;
      final n = int.tryParse(v.replaceAll(RegExp(r'\.0$'), ''));
      if (n == null || n < 1) errors.add('$label رقم صحيح أكبر من صفر');
      return n;
    }

    Money? money(String v, String label) {
      if (v.isEmpty) return null;
      final m = Money.tryParse(v);
      if (m == null || !m.isPositive) errors.add('$label غير صحيح');
      return m;
    }

    final name = unit.isEmpty ? null : normalizeUnit(unit);
    final stripCount = count(strips, 'عدد الشرائط في العلبة');
    var pieceCount = count(pieces, 'عدد الحبات في العلبة');
    final inStrip = count(perStrip, 'عدد الحبات في الشريط');
    final stripGiven = money(stripPrice, 'سعر بيع الشريط');
    final pieceGiven = money(piecePrice, 'سعر بيع الحبة');
    if (errors.length > before || price == null) return _FileUnits(unit: name);
    if (inStrip != null) {
      final all = inStrip * (stripCount ?? 1);
      if (pieceCount != null && pieceCount != all) {
        errors.add('عدد الحبات في العلبة لا يساوي الشرائط × حبات الشريط');
        return _FileUnits(unit: name);
      }
      pieceCount = all;
    }
    // العدد مكتوب بدون سعر: يُحسب السعر من سعر العلبة.
    final auto = autoSplit && name == 'علبة';
    final perPiece =
        pieceGiven ??
        (auto && (pieceCount ?? 0) > 1
            ? suggestPartPrice(price, pieceCount!)
            : null);
    final stripFits =
        (stripCount ?? 0) > 1 &&
        (perPiece == null ||
            (pieceCount! % stripCount! == 0 && pieceCount > stripCount));
    final perStripPrice =
        stripGiven ??
        (auto && stripFits ? suggestPartPrice(price, stripCount!) : null);
    final explicit = {'شريط': ?stripGiven, 'حبة': ?pieceGiven};

    if (perStripPrice == null && perPiece == null) {
      // بدون سعر للشريط أو الحبة تُباع الوحدة كاملة فقط.
      return _FileUnits(
        unit: name,
        base: name == null
            ? null
            : SaleUnit(name: name, factor: 1, price: price),
      );
    }
    if (name != 'علبة') {
      errors.add('بيع الشريط أو الحبة يحتاج نوع الوحدة «علبة»');
    }
    if (perStripPrice != null && stripCount == null) {
      errors.add('اكتب عدد الشرائط في العلبة');
    }
    if (perPiece != null && pieceCount == null) {
      errors.add('اكتب عدد الحبات في العلبة');
    }
    if (errors.length > before) return _FileUnits(unit: name);

    final factor = perPiece != null ? pieceCount! : stripCount!;
    if (perPiece != null &&
        perStripPrice != null &&
        factor % stripCount! != 0) {
      errors.add('عدد الحبات لا ينقسم على عدد الشرائط');
      return _FileUnits(unit: name);
    }
    // علبة من شريط واحد أو حبة واحدة: لا معنى لوحدتين بنفس الحجم.
    final stripSize = perStripPrice == null ? 0 : factor ~/ stripCount!;
    if (factor == 1 ||
        (perPiece != null &&
            perStripPrice != null &&
            (stripSize == 1 || stripSize == factor))) {
      errors.add('الشريط أو الحبة يجب أن يكون أصغر من الوحدة الأكبر منه');
      return _FileUnits(unit: name);
    }
    return _FileUnits(
      unit: name,
      factor: factor,
      explicit: explicit,
      split: BoxSplit(
        pieces: perPiece == null ? null : pieceCount,
        piecePrice: perPiece,
        strips: perStripPrice == null ? null : stripCount,
        stripPrice: perStripPrice,
      ),
      base: perPiece != null
          ? SaleUnit(name: 'حبة', factor: 1, price: perPiece)
          : SaleUnit(name: 'شريط', factor: 1, price: perStripPrice!),
      packs: [
        if (perPiece != null && perStripPrice != null)
          SaleUnit(name: 'شريط', factor: stripSize, price: perStripPrice),
        SaleUnit(name: 'علبة', factor: factor, price: price),
      ],
    );
  }
}
