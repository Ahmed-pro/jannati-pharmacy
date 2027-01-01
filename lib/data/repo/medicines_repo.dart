import 'package:drift/drift.dart';

import '../../core/clock.dart';
import '../../core/dates.dart';
import '../../core/errors.dart';
import '../../core/ids.dart';
import '../../core/medical.dart';
import '../../core/money.dart';
import '../../core/permissions.dart';
import '../../core/session.dart';
import '../../core/units.dart';
import '../db/database.dart';
import 'audit.dart';
import 'master_support.dart';
import 'record_marks.dart';
import 'search.dart';
import 'user_names.dart';

class MedicineInput {
  const MedicineInput({
    required this.tradeName,
    this.scientificName,
    this.barcode,
    this.manufacturer,
    this.unit,
    this.packs = const [],
    this.supplierId,
    required this.purchasePrice,
    required this.salePrice,
    this.minStock = 0,
    this.allowDiscount = true,
    this.category,
    this.form,
    this.ingredients = const [],
  });

  final String tradeName;
  final String? scientificName;
  final String? barcode;
  final String? manufacturer;
  final String? unit;

  /// وحدات بيع أكبر من [unit]، مثل شريط أو علبة.
  final List<SaleUnit> packs;
  final String? supplierId;
  final Money purchasePrice;
  final Money salePrice;
  final int minStock;
  final bool allowDiscount;

  /// رمز التصنيف (core/categories.dart).
  final String? category;

  /// الشكل الدوائي والمواد الفعالة (core/medical.dart).
  final DrugForm? form;
  final List<Ingredient> ingredients;
}

extension MedicineSaleUnits on Medicine {
  /// صنف يُعد بالعلبة كاملة ولم تُقسم بعد لشرائط أو حبات.
  bool get canSplitBox => packUnits == null && (unit == null || unit == 'علبة');

  /// العلبة في صنف مقسّم، أو null.
  SaleUnit? get splitBoxUnit =>
      decodePackUnits(packUnits)
          .where((u) => u.name == 'علبة' && u.factor > 1)
          .firstOrNull;

  /// صنف مقسّم يمكن تغيير عدد شرائطه وحباته. صنف فيه وحدة أخرى غير الشريط
  /// والعلبة (كرتونة مثلًا) يُعدل من بطاقته.
  bool get canResplitBox {
    final box = splitBoxUnit;
    return box != null &&
        decodePackUnits(packUnits).every(
          (u) => u == box || (u.name == 'شريط' && u.factor <= box.factor),
        );
  }

  /// اسم أصغر وحدة إن قُسمت العلبة لحبات: كبسولة تبقى كبسولة.
  String get pieceName =>
      splitBoxUnit == null || unit == null || unit == 'شريط' ? 'حبة' : unit!;

  /// سعر شراء [factor] وحدات أساسية.
  Money costOf(int factor) => Money(purchasePrice).times(factor);

  /// كل وحدات البيع، تبدأ بالوحدة الأساسية.
  List<SaleUnit> get saleUnits => [
    SaleUnit(name: unit ?? '', factor: 1, price: Money(salePrice)),
    ...decodePackUnits(packUnits),
  ];
}

/// صنف مع الكميات المحسوبة من الحركات.
class MedicineStock {
  const MedicineStock({
    required this.medicine,
    required this.totalQty,
    required this.sellableQty,
    required this.expiredQty,
    required this.nearExpiryQty,
    this.nearestExpiry,
    this.hasPriceTiers = false,
  });

  final Medicine medicine;

  /// كل الكمية (بما فيها المنتهية).
  final int totalQty;

  /// الكمية الصالحة للبيع (غير منتهية).
  final int sellableQty;
  final int expiredQty;
  final int nearExpiryQty;

  /// أقرب صلاحية مما يُباع الآن، بلا المنتهي.
  final String? nearestExpiry;

  /// في المخزون كمية بسعر بيع مختلف عن بطاقة الصنف.
  final bool hasPriceTiers;

  bool get isLowStock =>
      medicine.minStock > 0 && sellableQty <= medicine.minStock;
  bool get isOutOfStock => sellableQty <= 0;
  bool get hasExpired => expiredQty > 0;
  bool get hasNearExpiry => nearExpiryQty > 0;
}

class BatchStock {
  const BatchStock({
    required this.batchId,
    required this.medicineId,
    required this.batchNo,
    required this.expiryDate,
    required this.unitCost,
    required this.qty,
    required this.createdAt,
    this.saleUnits,
    Money? enteredCost,
  }) : enteredCost = enteredCost ?? unitCost;

  /// التكلفة كما سُجلت أول مرة (فاتورة الشراء)، قبل أي تصحيح في [unitCost].
  final Money enteredCost;

  final String batchId;
  final String medicineId;
  final String batchNo;
  final String expiryDate;
  final Money unitCost;
  final int qty;
  final int createdAt;

  /// أسعار بيع خاصة بهذه الكمية (JSON)، أو null.
  final String? saleUnits;

  BatchStock withQty(int qty) => BatchStock(
    batchId: batchId,
    medicineId: medicineId,
    batchNo: batchNo,
    expiryDate: expiryDate,
    unitCost: unitCost,
    qty: qty,
    createdAt: createdAt,
    saleUnits: saleUnits,
    enteredCost: enteredCost,
  );
}

enum StockFilter {
  all,
  lowStock,
  nearExpiry,
  expired,

  /// تُباع بالعلبة كاملة ولم يُحدد كم شريط وحبة فيها.
  unsplit,
}

/// عدد الأيام التي يُعتبر بعدها الدواء "قريب الانتهاء".
const defaultNearExpiryDays = 90;

class MedicinesRepo {
  MedicinesRepo(this.db, {this.clock = const Clock()})
    : audit = AuditLogger(db, clock: clock);

  final AppDatabase db;
  final Clock clock;
  final AuditLogger audit;

  void _validate(MedicineInput i) {
    requireText(i.tradeName, 'الاسم التجاري');
    if (i.salePrice.isNegative || i.purchasePrice.isNegative) {
      throw const BusinessException('الأسعار لا يمكن أن تكون سالبة');
    }
    if (i.minStock < 0) {
      throw const BusinessException('الحد الأدنى لا يمكن أن يكون سالبًا');
    }
    if (i.packs.isEmpty) return;
    if (clean(i.unit) == null) {
      throw const BusinessException('اختر نوع الوحدة الأساسية أولًا');
    }
    final names = {i.unit!.trim()};
    final factors = {1};
    for (final p in i.packs) {
      if (p.name.trim().isEmpty || !names.add(p.name.trim())) {
        throw const BusinessException('أسماء وحدات البيع يجب أن تكون مختلفة');
      }
      if (p.factor < 2 || !factors.add(p.factor)) {
        throw BusinessException(
          'كم ${i.unit} في ${p.name}؟ اكتب عددًا أكبر من 1 وغير مكرر',
        );
      }
      if (!p.price.isPositive) {
        throw BusinessException('سعر بيع ${p.name} غير صحيح');
      }
    }
  }

  Future<void> _checkBarcode(String? barcode, {String? exceptId}) async {
    if (barcode == null) return;
    final q = db.select(db.medicines)
      ..where((t) => t.barcode.equals(barcode) & t.archived.equals(false));
    if (exceptId != null) q.where((t) => t.id.equals(exceptId).not());
    final other = (await (q..limit(1)).get()).firstOrNull;
    if (other != null) {
      throw BusinessException('هذا الباركود لدواء آخر: ${other.tradeName}');
    }
  }

  Future<String> create(SessionContext ctx, MedicineInput i) async {
    requirePermission(ctx, Permission.manageInventory);
    _validate(i);
    final id = newId();
    final now = clock.nowMs();
    final barcode = clean(i.barcode);
    await db.transaction(() async {
      await _checkBarcode(barcode);
      await db
          .into(db.medicines)
          .insert(
            MedicinesCompanion.insert(
              id: id,
              createdAt: now,
              createdBy: ctx.userId,
              deviceId: ctx.deviceId,
              updatedAt: now,
              updatedBy: ctx.userId,
              updatedDeviceId: ctx.deviceId,
              tradeName: i.tradeName.trim(),
              scientificName: Value(clean(i.scientificName)),
              barcode: Value(barcode),
              manufacturer: Value(clean(i.manufacturer)),
              unit: Value(clean(i.unit)),
              packUnits: Value(encodePackUnits(i.packs)),
              supplierId: Value(i.supplierId),
              purchasePrice: i.purchasePrice.agorot,
              salePrice: i.salePrice.agorot,
              minStock: Value(i.minStock),
              allowDiscount: Value(i.allowDiscount),
              category: Value(clean(i.category)),
              form: Value(i.form?.name),
              ingredients: Value(encodeIngredients(i.ingredients)),
            ),
          );
      await audit.log(
        ctx,
        'medicine_create',
        entityTable: 'medicines',
        entityId: id,
        details: {'name': i.tradeName},
      );
    });
    return id;
  }

  Future<void> update(
    SessionContext ctx,
    String id,
    int expectedRev,
    MedicineInput i,
  ) async {
    requirePermission(ctx, Permission.manageInventory);
    _validate(i);
    final barcode = clean(i.barcode);
    await db.transaction(() async {
      final before = await get(id);
      final repriced =
          before.salePrice != i.salePrice.agorot ||
          before.packUnits != encodePackUnits(i.packs);
      // باركود مكرر وصل من جهاز آخر لا يمنع تعديل باقي البطاقة.
      if (barcode != before.barcode) {
        await _checkBarcode(barcode, exceptId: id);
      }
      await _write(
        ctx,
        id,
        expectedRev,
        MedicinesCompanion(
          tradeName: Value(i.tradeName.trim()),
          scientificName: Value(clean(i.scientificName)),
          barcode: Value(barcode),
          manufacturer: Value(clean(i.manufacturer)),
          unit: Value(clean(i.unit)),
          packUnits: Value(encodePackUnits(i.packs)),
          supplierId: Value(i.supplierId),
          purchasePrice: Value(i.purchasePrice.agorot),
          salePrice: Value(i.salePrice.agorot),
          minStock: Value(i.minStock),
          allowDiscount: Value(i.allowDiscount),
          category: Value(clean(i.category)),
          form: Value(i.form?.name),
          ingredients: Value(encodeIngredients(i.ingredients)),
          priceSetAt: repriced ? Value(clock.nowMs()) : const Value.absent(),
        ),
      );
      await audit.log(
        ctx,
        'medicine_update',
        entityTable: 'medicines',
        entityId: id,
        details: {
          if (before.salePrice != i.salePrice.agorot)
            'sale_price': [before.salePrice, i.salePrice.agorot],
          if (before.purchasePrice != i.purchasePrice.agorot)
            'purchase_price': [before.purchasePrice, i.purchasePrice.agorot],
          if (before.category != clean(i.category))
            'category': [before.category, clean(i.category)],
          if (before.form != i.form?.name) 'form': [before.form, i.form?.name],
          if (before.ingredients != encodeIngredients(i.ingredients))
            'ingredients': [
              before.ingredients,
              encodeIngredients(i.ingredients),
            ],
        },
      );
    });
  }

  Future<void> setArchived(
    SessionContext ctx,
    String id,
    int expectedRev,
    bool archived,
  ) async {
    requirePermission(ctx, Permission.manageInventory);
    await db.transaction(() async {
      if (!archived) {
        await _checkBarcode((await get(id)).barcode, exceptId: id);
      }
      await _write(
        ctx,
        id,
        expectedRev,
        MedicinesCompanion(archived: Value(archived)),
      );
      await audit.log(
        ctx,
        archived ? 'medicine_archive' : 'medicine_unarchive',
        entityTable: 'medicines',
        entityId: id,
      );
    });
  }

  /// تحديث آخر سعر شراء بعد فاتورة شراء (داخل معاملة الشراء نفسها).
  Future<void> updateLastCost(
    SessionContext ctx,
    String id,
    Money unitCost,
  ) async {
    final m = await get(id);
    if (m.purchasePrice == unitCost.agorot) return;
    await _write(
      ctx,
      id,
      m.rev,
      MedicinesCompanion(purchasePrice: Value(unitCost.agorot)),
    );
  }

  /// يضع أسعار بيع جديدة على بطاقة الصنف دون المساس بأسعار التشغيلات.
  /// يُستدعى من داخل معاملة (استيراد، شراء، أو انتهاء كمية السعر القديم).
  Future<void> writePrices(
    SessionContext ctx,
    Medicine m,
    List<SaleUnit> units,
  ) async {
    final base = units.firstWhere((u) => u.factor == 1);
    if (units.any((u) => !u.price.isPositive)) {
      throw const BusinessException('سعر البيع غير صحيح');
    }
    await _write(
      ctx,
      m.id,
      m.rev,
      MedicinesCompanion(
        salePrice: Value(base.price.agorot),
        packUnits: Value(
          encodePackUnits(units.where((u) => u.factor > 1).toList()),
        ),
      ),
    );
    await audit.log(
      ctx,
      'medicine_price_change',
      entityTable: 'medicines',
      entityId: m.id,
      details: {
        'sale_price': [m.salePrice, base.price.agorot],
      },
    );
  }

  /// يحوّل بيانات الصنف من [from] وحدات في العلبة إلى [factor]، وسعر الشراء
  /// والحد الأدنى معها. تُستدعى فقط من [StockService] داخل معاملة التقسيم.
  Future<void> writeSplit(
    SessionContext ctx,
    Medicine m, {
    required SaleUnit base,
    required List<SaleUnit> packs,
    required int factor,
    required int from,
  }) async {
    final cost = rescaleCost(Money(m.purchasePrice), from, factor);
    _validate(
      MedicineInput(
        tradeName: m.tradeName,
        unit: base.name,
        packs: packs,
        purchasePrice: cost,
        salePrice: base.price,
      ),
    );
    if (!base.price.isPositive) {
      throw BusinessException('سعر بيع ${base.name} غير صحيح');
    }
    await _write(
      ctx,
      m.id,
      m.rev,
      MedicinesCompanion(
        unit: Value(base.name),
        packUnits: Value(encodePackUnits(packs)),
        purchasePrice: Value(cost.agorot),
        salePrice: Value(base.price.agorot),
        minStock: Value((m.minStock * factor * 2 + from) ~/ (from * 2)),
      ),
    );
  }

  /// يضع نوع الوحدة لصنف قديم لم تُحدد وحدته، دون تغيير أي شيء آخر.
  Future<void> setUnitIfMissing(
    SessionContext ctx,
    String id,
    String unit,
  ) async {
    requirePermission(ctx, Permission.manageInventory);
    final m = await get(id);
    if (m.unit != null) return;
    await _write(ctx, id, m.rev, MedicinesCompanion(unit: Value(unit)));
  }

  /// التصنيف وتركيب الدواء فقط، من ملف التصنيف أو الاستيراد. null = بلا
  /// تغيير. يعيد false إن لم يتغير شيء، فلا يُرفع الصنف بلا داعٍ.
  Future<bool> classify(
    SessionContext ctx,
    String id, {
    String? category,
    String? scientificName,
    DrugForm? form,
    List<Ingredient>? ingredients,
  }) async {
    requirePermission(ctx, Permission.manageInventory);
    final m = await get(id);
    final cat = category ?? m.category;
    final sci = clean(scientificName) ?? m.scientificName;
    final shape = form?.name ?? m.form;
    final made = ingredients == null
        ? m.ingredients
        : encodeIngredients(ingredients);
    if (cat == m.category &&
        sci == m.scientificName &&
        shape == m.form &&
        made == m.ingredients) {
      return false;
    }
    await _write(
      ctx,
      id,
      m.rev,
      MedicinesCompanion(
        category: Value(cat),
        scientificName: Value(sci),
        form: Value(shape),
        ingredients: Value(made),
      ),
    );
    await audit.log(
      ctx,
      'medicine_update',
      entityTable: 'medicines',
      entityId: id,
      details: {
        if (cat != m.category) 'category': [m.category, cat],
        if (sci != m.scientificName) 'scientific_name': [m.scientificName, sci],
        if (shape != m.form) 'form': [m.form, shape],
        if (made != m.ingredients) 'ingredients': [m.ingredients, made],
      },
    );
    return true;
  }

  /// التصنيفات المستعملة في الأدوية (وفيها ما كتبه المستخدم بنفسه).
  Future<List<String>> usedCategories() async => [
    for (final r
        in await db
            .customSelect(
              'SELECT DISTINCT category AS c FROM medicines '
              'WHERE category IS NOT NULL ORDER BY category',
            )
            .get())
      r.read<String>('c'),
  ];

  Future<void> _write(
    SessionContext ctx,
    String id,
    int expectedRev,
    MedicinesCompanion changes,
  ) async {
    final n =
        await (db.update(
          db.medicines,
        )..where((t) => t.id.equals(id) & t.rev.equals(expectedRev))).write(
          changes.copyWith(
            rev: Value(expectedRev + 1),
            updatedAt: Value(clock.nowMs()),
            updatedBy: Value(ctx.userId),
            updatedDeviceId: Value(ctx.deviceId),
          ),
        );
    if (n != 1) throw staleEdit;
  }

  Future<Medicine> get(String id) =>
      (db.select(db.medicines)..where((t) => t.id.equals(id))).getSingle();

  /// أصناف هذا الباركود. واحد عادةً، وأكثر إن أُضيف الدواء على جهازين قبل
  /// المزامنة: يختار المستخدم منها.
  Future<List<Medicine>> findByBarcode(String barcode) =>
      (db.select(db.medicines)
            ..where(
              (t) =>
                  t.barcode.equals(barcode.trim()) & t.archived.equals(false),
            )
            ..orderBy([(t) => OrderingTerm.asc(t.createdAt)]))
          .get();

  Selectable<MedicineStock> _stockQuery({
    String query = '',
    StockFilter filter = StockFilter.all,
    bool includeArchived = false,
    String? onlyId,
    String? category,
    int nearExpiryDays = defaultNearExpiryDays,
    int limit = -1,
  }) {
    final today = todayLocal();
    final near = addDays(today, nearExpiryDays);
    final q = query.trim();
    final words = SearchWords(q, first: 9);
    // رقم الباركود يُبحث عنه وحده: «بنادول 500» لا تعني باركودًا فيه 500.
    final text = searchSql([
      'm.trade_name',
      'm.scientific_name',
      if (words.words.length == 1) 'm.barcode',
    ]);
    final having = switch (filter) {
      StockFilter.all => '',
      StockFilter.lowStock =>
        'HAVING m.min_stock > 0 AND sellable <= m.min_stock',
      StockFilter.nearExpiry => 'HAVING near_qty > 0',
      StockFilter.expired => 'HAVING expired_qty > 0',
      StockFilter.unsplit =>
        "HAVING m.pack_units IS NULL AND IFNULL(m.unit, 'علبة') = 'علبة'",
    };
    return db
        .customSelect(
          '''
      SELECT m.*,
        COALESCE(SUM(b.qty), 0) AS total_qty,
        COALESCE(SUM(CASE WHEN b.expiry_date >= ?1 THEN b.qty END), 0) AS sellable,
        COALESCE(SUM(CASE WHEN b.expiry_date < ?1 AND b.qty > 0 THEN b.qty END), 0) AS expired_qty,
        COALESCE(SUM(CASE WHEN b.expiry_date >= ?1 AND b.expiry_date <= ?2 AND b.qty > 0
                          THEN b.qty END), 0) AS near_qty,
        MIN(CASE WHEN b.qty > 0 AND b.expiry_date >= ?1 THEN b.expiry_date END) AS nearest_expiry,
        MAX(CASE WHEN b.qty > 0 AND b.expiry_date >= ?1
                  AND bt.sale_units IS NOT NULL
                  AND bt.created_at >= IFNULL(m.price_set_at, 0)
                  AND (json_extract(bt.sale_units, '\$[0].price') <> m.sale_price
                       OR json_extract(bt.sale_units, '\$[#-1].price') <>
                          COALESCE(json_extract(m.pack_units, '\$[#-1].price'), m.sale_price))
                 THEN 1 ELSE 0 END) AS price_tiers
      FROM medicines m
      LEFT JOIN v_batch_stock b ON b.medicine_id = m.id
      LEFT JOIN batches bt ON bt.id = b.batch_id
      WHERE (?3 OR m.archived = 0)
        AND (?4 IS NOT NULL OR NOT ${medicineDeletedSql('m.id')})
        AND (?4 IS NULL OR m.id = ?4)
        AND (?8 IS NULL OR IFNULL(m.category, '') = ?8
             OR (?8 <> '' AND instr(m.category, ?8 || '/') = 1))
        AND (${words.where((like) => '$text $like')})
      GROUP BY m.id
      $having
      ORDER BY m.archived, (m.barcode IS NOT NULL AND m.barcode = ?5) DESC,
        (${searchSql(['m.trade_name'])} ${likeSql(6)}) DESC, m.trade_name
      LIMIT ?7
      ''',
          variables: [
            Variable.withString(today),
            Variable.withString(near),
            Variable.withBool(includeArchived),
            Variable<String>(onlyId),
            Variable.withString(q),
            likeAnywhere(q),
            Variable.withInt(limit),
            Variable<String>(category),
            ...words.variables,
          ],
          readsFrom: {db.medicines, db.batches, db.stockMovements, db.auditLog},
        )
        .map(
          (r) => MedicineStock(
            medicine: db.medicines.map(r.data),
            totalQty: r.read<int>('total_qty'),
            sellableQty: r.read<int>('sellable'),
            expiredQty: r.read<int>('expired_qty'),
            nearExpiryQty: r.read<int>('near_qty'),
            nearestExpiry: r.readNullable<String>('nearest_expiry'),
            hasPriceTiers: r.read<int>('price_tiers') == 1,
          ),
        );
  }

  /// [category] رمز رئيسي (بكل فروعه) أو فرعي، و[uncategorized] لما لم
  /// يُصنّف بعد، وnull للكل.
  Stream<List<MedicineStock>> watchStock({
    String query = '',
    StockFilter filter = StockFilter.all,
    bool includeArchived = false,
    String? category,
    int limit = -1,
  }) => _stockQuery(
    query: query,
    filter: filter,
    category: category,
    includeArchived: includeArchived,
    limit: limit,
  ).watch();

  Future<List<MedicineStock>> searchStock(String query, {int limit = 30}) =>
      _stockQuery(query: query, limit: limit).get();

  Future<MedicineStock> stockOf(String id) =>
      _stockQuery(onlyId: id, includeArchived: true).getSingle();

  Stream<MedicineStock> watchStockOf(String id) =>
      _stockQuery(onlyId: id, includeArchived: true).watchSingle();

  Stream<AlertCounts> watchAlertCounts({
    int nearExpiryDays = defaultNearExpiryDays,
  }) {
    final today = todayLocal();
    final near = addDays(today, nearExpiryDays);
    // المؤرشف لا يظهر في قائمة المخزون، فلا يُعد في تنبيهاتها.
    const active =
        'SELECT v.* FROM v_batch_stock v JOIN medicines m '
        'ON m.id = v.medicine_id WHERE m.archived = 0';
    return db
        .customSelect(
          '''
      SELECT
        (SELECT COUNT(*) FROM medicines WHERE archived = 0) AS medicines,
        (SELECT COUNT(*) FROM (
           SELECT m.id FROM medicines m LEFT JOIN v_batch_stock b ON b.medicine_id = m.id
            WHERE m.archived = 0 AND m.min_stock > 0
            GROUP BY m.id
           HAVING COALESCE(SUM(CASE WHEN b.expiry_date >= ?1 THEN b.qty END), 0) <= m.min_stock
        )) AS low,
        (SELECT COUNT(DISTINCT medicine_id) FROM ($active)
          WHERE qty > 0 AND expiry_date >= ?1 AND expiry_date <= ?2) AS near,
        (SELECT COUNT(DISTINCT medicine_id) FROM ($active)
          WHERE qty > 0 AND expiry_date < ?1) AS expired,
        (SELECT COUNT(*) FROM ($active) WHERE qty < 0) AS negative
      ''',
          variables: [Variable.withString(today), Variable.withString(near)],
          readsFrom: {db.medicines, db.batches, db.stockMovements},
        )
        .watchSingle()
        .map(
          (r) => AlertCounts(
            medicines: r.read<int>('medicines'),
            lowStock: r.read<int>('low'),
            nearExpiry: r.read<int>('near'),
            expired: r.read<int>('expired'),
            negative: r.read<int>('negative'),
          ),
        );
  }

  /// تشغيلات الصنف مرتبة حسب الأقرب انتهاءً (FEFO).
  Future<List<BatchStock>> batches(
    String medicineId, {
    bool onlyAvailable = false,
  }) => _batchQuery(medicineId, onlyAvailable).get();

  Stream<List<BatchStock>> watchBatches(String medicineId) =>
      _batchQuery(medicineId, false).watch();

  /// كل التشغيلات التي لها رصيد، لكل الأصناف (للتقارير).
  Future<List<BatchStock>> allBatches() => _batchQuery(null, false, true).get();

  Selectable<BatchStock> _batchQuery(
    String? medicineId,
    bool onlyAvailable, [
    bool nonZero = false,
  ]) {
    return db
        .customSelect(
          'SELECT v.*, b.created_at, b.sale_units, '
          '${batchCostSql('v.batch_id', 'v.unit_cost')} AS real_cost FROM v_batch_stock v JOIN batches b ON b.id = v.batch_id '
          'WHERE (?1 IS NULL OR v.medicine_id = ?1) '
          '${onlyAvailable ? 'AND v.qty > 0 ' : ''}'
          '${nonZero ? 'AND v.qty <> 0 ' : ''}'
          'ORDER BY v.expiry_date, b.created_at',
          variables: [Variable<String>(medicineId)],
          readsFrom: {db.batches, db.stockMovements, db.auditLog},
        )
        .map(
          (r) => BatchStock(
            batchId: r.read<String>('batch_id'),
            medicineId: r.read<String>('medicine_id'),
            batchNo: r.read<String>('batch_no'),
            expiryDate: r.read<String>('expiry_date'),
            unitCost: Money(r.read<int>('real_cost')),
            enteredCost: Money(r.read<int>('unit_cost')),
            qty: r.read<int>('qty'),
            createdAt: r.read<int>('created_at'),
            saleUnits: r.readNullable<String>('sale_units'),
          ),
        );
  }

  /// آخر حركات الصنف مع اسم الموظف الذي سجّل كل حركة.
  Stream<List<(StockMovement, String?)>> watchMovements(
    String medicineId, {
    int limit = 200,
  }) => db
      .customSelect(
        'SELECT m.*, ${userNameSql('m.created_by')} AS by_name '
        'FROM stock_movements m WHERE m.medicine_id = ? '
        'ORDER BY m.created_at DESC LIMIT ?',
        variables: [Variable.withString(medicineId), Variable.withInt(limit)],
        readsFrom: {db.stockMovements, db.appUsers},
      )
      .watch()
      .map(
        (rows) => [
          for (final r in rows)
            (db.stockMovements.map(r.data), r.readNullable<String>('by_name')),
        ],
      );
}

class AlertCounts {
  const AlertCounts({
    this.medicines = 0,
    this.lowStock = 0,
    this.nearExpiry = 0,
    this.expired = 0,
    this.negative = 0,
  });

  /// كل الأدوية الظاهرة في القائمة.
  final int medicines;
  final int lowStock;
  final int nearExpiry;
  final int expired;

  /// تشغيلات برصيد سالب (بيع متزامن من جهازين دون إنترنت) تحتاج تسوية.
  final int negative;
  bool get any => lowStock + nearExpiry + expired + negative > 0;
}

const movementTypeLabels = {
  'opening': 'الكمية الأولى',
  'purchase': 'شراء',
  'sale': 'بيع',
  'sale_return': 'مرتجع بيع',
  'purchase_return': 'مرتجع شراء',
  'damage': 'تلف',
  'adjustment': 'تعديل الكمية',
  'reversal': 'إلغاء حركة',
};
