import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:sqlite3/sqlite3.dart' as raw;

import '../../core/ids.dart';
import '../../core/medical.dart';
import '../../core/money.dart';
import '../../core/session.dart';
import '../../core/units.dart';
import '../db/database.dart';
import '../db/schema_sql.dart';
import '../integrity.dart';
import '../repo/audit.dart';
import '../repo/record_marks.dart';
import '../repo/stock_service.dart';

/// ما نتج عن دمج نسخة احتياطية.
class MergeResult {
  const MergeResult({
    required this.added,
    required this.updated,
    required this.keptQty,
    required this.keptCash,
    required this.negativeBatches,
  });

  /// سجلات أُضيفت لكل جدول.
  final Map<String, int> added;

  /// بطاقات (أدوية، زبائن...) كانت أحدث في النسخة فتحدّثت.
  final int updated;

  /// أدوية مسجلة على الجهازين كل واحد لحاله: بقيت كميتها كما هي هنا.
  final int keptQty;

  /// لكل من الجهازين رصيد افتتاحي: بقي رصيد الصندوق كما هو هنا.
  final bool keptCash;
  final int negativeBatches;

  int get addedTotal => added.entries
      .where((e) => e.key != 'audit_log')
      .fold(0, (a, e) => a + e.value);
  bool get nothingNew => addedTotal == 0 && updated == 0;
}

/// يدمج نسخة احتياطية في القاعدة الحالية داخل معاملة واحدة، دون حذف شيء:
///
/// - سجل غير موجود (حسب معرّفه) يُضاف، والموجود لا يتكرر. الكميات والصندوق
///   مجموع حركات، فلا تُحسب الحركة نفسها مرتين.
/// - بطاقة موجودة تُحدّث فقط إن كان تعديلها في النسخة أحدث.
/// - بطاقة بمعرّف مختلف لكنها نفس الدواء (باركود أو اسم) أو نفس الشخص تُربط
///   بالموجودة. تُضاف فواتيرها، وتُعادل حركات مخزونها فتبقى كمية هذا الجهاز.
class BackupMerger {
  BackupMerger(this.db, this.src, this.ctx);

  final AppDatabase db;

  /// قاعدة النسخة، بنفس نسخة الجداول.
  final raw.Database src;
  final SessionContext ctx;

  static const stateKey = 'merge_state';
  static const _movementNote = 'دمج نسخة احتياطية: بقيت كمية هذا الجهاز';
  static const _cashNote = 'دمج نسخة احتياطية: بقي رصيد هذا الجهاز';

  /// أعمدة تشير إلى سجل قد يكون له معرّف آخر هنا.
  static const _refs = {
    'supplier_id',
    'medicine_id',
    'customer_id',
    'category_id',
    'employee_id',
    'pay_term_id',
    'party_id',
    'subject_id',
    'other_id',
  };

  /// سجل واحد فقط لكل قيمة؛ إن وُجد هنا يُترك الوارد.
  static const _single = {
    'sales_invoice_voids': 'invoice_id',
    'purchase_invoice_voids': 'purchase_invoice_id',
    'stock_movements': 'reverses_id',
    'payments': 'reverses_id',
    'expenses': 'reverses_id',
    'attendance_events': 'reverses_id',
    'employee_ledger': 'reverses_id',
  };

  /// الأب قبل الابن.
  static const _order = [
    'batches',
    'sales_invoices',
    'sales_invoice_lines',
    'sales_invoice_voids',
    'purchase_invoices',
    'purchase_invoice_lines',
    'purchase_invoice_voids',
    'employee_pay_terms',
    'attendance_events',
    'payments',
    'expenses',
    'employee_ledger',
    'stock_movements',
    'audit_log',
  ];

  /// إعدادات تخص الجهاز أو الجلسة ولا تُنقل.
  static bool _localSetting(String k) =>
      const {
        'device_id',
        'invoice_seq',
        'auto_backup_at',
        stateKey,
      }.contains(k) ||
      k.startsWith('local_') ||
      k.startsWith('last_') ||
      k.startsWith('cloud_') ||
      k.startsWith('pull');

  /// معرّف في النسخة ← معرّفه هنا.
  final _ids = <String, String>{};

  /// ما ربطه الجهاز الآخر ببطاقاته عند دمجه نسخة من هنا، بالعكس.
  final _linkedThere = <String, String>{};

  /// أدوية مربوطة تبقى كميتها كما هي هنا (معرّفها في النسخة).
  final _ownQty = <String>{};

  /// أرصدة افتتاحية وردت مع وجود رصيد افتتاحي هنا.
  final _otherCash = <String>{};

  final _added = <String, int>{};
  int _updated = 0;

  Future<MergeResult> run() => db.transaction(() async {
    final before = (await checkIntegrity(db)).problems.toSet();
    await _loadState();
    final device = await db.deviceId();
    // قواعد «عملية على هذا الجهاز» (منع السالب والمنتهي) لا تنطبق على
    // عمليات سابقة تُنقل كما هي.
    await db.setSetting('device_id', newId());
    for (final t in masterTables) {
      await _mergeMaster(t);
    }
    final stockDelta = <String, ({String medicine, int cost, int qty})>{};
    var cashDelta = 0;
    final cashConflict = await _cashConflict();
    for (final t in _order) {
      for (final r in await _mergeImmutable(t)) {
        if (t == 'payments' && r['method'] == 'cash') {
          final a = r['amount']! as int;
          cashDelta += r['direction'] == 'in' ? a : -a;
        }
        if (t == 'stock_movements' && r['_own'] == true) {
          final b = r['batch_id']! as String;
          stockDelta[b] = (
            medicine: r['medicine_id']! as String,
            cost: r['unit_cost']! as int,
            qty: (stockDelta[b]?.qty ?? 0) + (r['qty_delta']! as int),
          );
        }
      }
    }
    await _mergeUsersAndSettings();
    await _mergeOutbox();
    await db.setSetting('device_id', device);

    final stock = StockService(db);
    for (final e in stockDelta.entries.where((e) => e.value.qty != 0)) {
      await stock.insertMovement(
        ctx,
        medicineId: e.value.medicine,
        batchId: e.key,
        type: 'adjustment',
        qtyDelta: -e.value.qty,
        unitCost: Money(e.value.cost),
        note: _movementNote,
      );
    }
    if (cashConflict && cashDelta != 0) await _balanceCash(cashDelta);
    await _saveState();

    final after = await checkIntegrity(db);
    final fresh = after.problems.where((p) => !before.contains(p));
    if (fresh.isNotEmpty) {
      throw StateError('فحص الدمج فشل: ${fresh.take(3).join('، ')}');
    }
    final result = MergeResult(
      added: _added,
      updated: _updated,
      keptQty: stockDelta.values
          .where((d) => d.qty != 0)
          .map((d) => d.medicine)
          .toSet()
          .length,
      keptCash: cashConflict && cashDelta != 0,
      negativeBatches: after.negativeBatches,
    );
    await AuditLogger(db).log(
      ctx,
      'backup_merge',
      details: {'added': result.addedTotal, 'updated': result.updated},
    );
    return result;
  });

  Future<void> _loadState() async {
    final there = src.select('SELECT value FROM app_settings WHERE key = ?', [
      stateKey,
    ]).firstOrNull;
    if (there != null) {
      final m = jsonDecode(there['value'] as String) as Map;
      for (final e in (m['ids'] as Map).entries) {
        _linkedThere[e.value as String] = e.key as String;
      }
    }
    final j = await db.getSetting(stateKey);
    if (j == null) return;
    final m = jsonDecode(j) as Map;
    _ids.addAll((m['ids'] as Map).cast());
    _ownQty.addAll((m['own'] as List).cast());
    _otherCash.addAll((m['cash'] as List).cast());
  }

  Future<void> _saveState() => db.setSetting(
    stateKey,
    jsonEncode({
      'ids': _ids,
      'own': _ownQty.toList(),
      'cash': _otherCash.toList(),
    }),
  );

  List<Map<String, Object?>> _read(String table, [String tail = '']) => [
    for (final r in src.select('SELECT * FROM "$table" $tail')) {...r},
  ];

  Future<List<Map<String, Object?>>> _local(String sql) async => [
    for (final r in await db.customSelect(sql).get()) r.data,
  ];

  Future<void> _insert(String table, List<Map<String, Object?>> rows) async {
    if (rows.isEmpty) return;
    final cols = rows.first.keys.where((c) => !c.startsWith('_')).toList();
    final sql =
        'INSERT INTO "$table" (${cols.map((c) => '"$c"').join(', ')}) '
        'VALUES (${List.filled(cols.length, '?').join(', ')})';
    await db.batch((b) {
      for (final r in rows) {
        b.customStatement(sql, [for (final c in cols) r[c]]);
      }
    });
    _added[table] = (_added[table] ?? 0) + rows.length;
  }

  void _remap(Map<String, Object?> r) {
    for (final c in _refs) {
      final to = _ids[r[c]];
      if (to != null) r[c] = to;
    }
    // المواد الفعالة داخل بطاقة الدواء.
    if (r['ingredients'] case final String json) {
      r['ingredients'] = encodeIngredients([
        for (final i in decodeIngredients(json))
          Ingredient(
            _ids[i.substanceId] ?? i.substanceId,
            amount: i.amount,
            unit: i.unit,
            per: i.per,
          ),
      ]);
    }
  }

  // ───────────────────────── البطاقات ─────────────────────────

  static String _key(Object? v) =>
      (v as String? ?? '').trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

  /// هل البطاقتان لنفس الدواء أو الشخص رغم اختلاف المعرّف؟
  static bool _same(String t, Map<String, Object?> a, Map<String, Object?> b) {
    bool clash(String c) =>
        _key(a[c]).isNotEmpty && _key(b[c]).isNotEmpty && a[c] != b[c];
    if (a['archived'] != 0 || b['archived'] != 0) return false;
    if (t == 'medical_info') return _medicalKey(a) == _medicalKey(b);
    if (t == 'medicines') {
      return _key(a['barcode']).isNotEmpty && a['barcode'] == b['barcode'] ||
          _key(a['trade_name']) == _key(b['trade_name']) && !clash('barcode');
    }
    return _key(a['name']) == _key(b['name']) && !clash('phone');
  }

  /// المعلومة الطبية بلا قيمتها ومصدرها: عن ماذا، ولأي موضوع.
  static String _medicalKey(Map<String, Object?> r) => [
    for (final c in [
      'kind',
      'subject_id',
      'other_id',
      'topic',
      'route',
      'data',
    ])
      '${r[c]}',
  ].join('|');

  /// نفس وحدات البيع وعددها، بغض النظر عن السعر.
  static bool _sameUnits(Map<String, Object?> a, Map<String, Object?> b) {
    String shape(Map<String, Object?> m) => [
      m['unit'],
      for (final u in decodePackUnits(m['pack_units'] as String?))
        '${u.name}${u.factor}',
    ].join('|');
    return shape(a) == shape(b);
  }

  Future<void> _mergeMaster(String t) async {
    final local = {
      for (final r in await _local('SELECT * FROM "$t"')) r['id']! as String: r,
    };
    final rows = _read(t);
    final srcIds = {for (final r in rows) r['id']! as String};
    final byBarcode = <String, String>{
      if (t == 'medicines')
        for (final r in local.values)
          if (r['barcode'] != null && r['archived'] == 0)
            r['barcode']! as String: r['id']! as String,
    };
    final byName = <String, List<Map<String, Object?>>>{};
    String nameOf(Map<String, Object?> r) => t == 'medical_info'
        ? _medicalKey(r)
        : _key(r[t == 'medicines' ? 'trade_name' : 'name']);
    for (final r in local.values) {
      byName.putIfAbsent(nameOf(r), () => []).add(r);
    }
    final taken = <String>{};
    final inserts = <Map<String, Object?>>[];

    for (final r in rows) {
      final id = r['id']! as String;
      _remap(r);
      var target = local[id] ?? local[_ids[id]];
      var adoptUnits = false;
      if (target == null) {
        // نفس البطاقة سُجلت على الجهازين كل واحدة لحالها؟ بطاقة موجودة في
        // النسخة بمعرّفها، أو رُبطت بغيرها، ليست هي.
        target =
            local[_linkedThere[id]] ??
            [?local[byBarcode[r['barcode']]], ...?byName[nameOf(r)]]
                .where(
                  (l) =>
                      !srcIds.contains(l['id']) &&
                      !taken.contains(l['id']) &&
                      _same(t, r, l),
                )
                .firstOrNull;
        if (target != null) {
          final to = target['id']! as String;
          _ids[id] = to;
          if (t == 'medicines') {
            if (await _hasStock(to)) {
              _ownQty.add(id);
            } else {
              // لا مخزون هنا: تأتي كمية النسخة، فلا بد من وحداتها معها.
              adoptUnits = !_sameUnits(r, target);
            }
          }
        }
      }
      if (target == null) {
        _freeBarcode(r, id, byBarcode, null);
        inserts.add(r);
        continue;
      }
      final to = target['id']! as String;
      taken.add(to);
      if (!adoptUnits &&
          (r['updated_at']! as int) <= (target['updated_at']! as int)) {
        continue;
      }
      // تغيير الوحدات دون تحويل المخزون يفسد الكمية.
      if (_ownQty.contains(id) && !_sameUnits(r, target)) continue;
      if (to != id) {
        // بطاقتان لنفس الشيء: الخانة الفارغة هناك لا تمحو المعبأة هنا.
        for (final c in r.keys.toList()) {
          if (c != 'unit' && c != 'pack_units' && !c.startsWith('approved_')) {
            r[c] ??= target[c];
          }
        }
      }
      _freeBarcode(r, to, byBarcode, target['barcode']);
      final rev = [
        (target['rev']! as int) + 1,
        r['rev']! as int,
      ].reduce((a, b) => a > b ? a : b);
      // الاعتماد يخص رقم النسخة: ينتقل مع المعلومة نفسها إلى رقمها الجديد.
      if (r['approved_rev'] != null && r['approved_rev'] == r['rev']) {
        r['approved_rev'] = rev;
      }
      final set = {...r, 'rev': rev}
        ..removeWhere(
          (c, _) =>
              const {'id', 'created_at', 'created_by', 'device_id'}.contains(c),
        );
      await db.customStatement(
        'UPDATE "$t" SET ${set.keys.map((c) => '"$c" = ?').join(', ')} '
        'WHERE id = ?',
        [...set.values, to],
      );
      await _queue(t, to, rev);
      _updated++;
    }
    await _insert(t, inserts);
  }

  /// الباركود لصنف نشط واحد: إن أخذه صنف آخر هنا يبقى القديم.
  static void _freeBarcode(
    Map<String, Object?> r,
    String id,
    Map<String, String> byBarcode,
    Object? keep,
  ) {
    final code = r['barcode'] as String?;
    if (code == null || r['archived'] != 0) return;
    if ((byBarcode[code] ?? id) != id) {
      r['barcode'] = keep;
    } else {
      byBarcode[code] = id;
    }
  }

  Future<bool> _hasStock(String medicineId) async =>
      (await db
              .customSelect(
                'SELECT EXISTS (SELECT 1 FROM stock_movements '
                'WHERE medicine_id = ?) AS e',
                variables: [Variable.withString(medicineId)],
              )
              .getSingle())
          .read<bool>('e');

  // ───────────────────────── العمليات ─────────────────────────

  /// يضيف العمليات الناقصة ويعيدها كما أُضيفت.
  Future<List<Map<String, Object?>>> _mergeImmutable(String t) async {
    final have = {
      for (final r in await _local('SELECT id FROM "$t"')) r['id']! as String,
    };
    final reverses = _single[t] == 'reverses_id';
    final rows = _read(
      t,
      'ORDER BY ${reverses ? 'reverses_id IS NOT NULL, ' : ''}created_at, rowid',
    ).where((r) => !have.contains(r['id'])).toList();
    if (rows.isEmpty) return const [];

    final col = _single[t];
    final used = {
      if (col != null)
        for (final r in await _local(
          'SELECT "$col" AS v FROM "$t" WHERE "$col" IS NOT NULL',
        ))
          r['v']! as String,
    };
    final numbers = {
      if (t == 'sales_invoices')
        for (final r in await _local('SELECT invoice_no AS v FROM "$t"'))
          r['v']! as String,
    };
    final terms = {
      if (t == 'employee_pay_terms')
        for (final r in await _local('SELECT * FROM "$t"'))
          '${r['employee_id']}|${r['effective_from']}': r['id']! as String,
    };
    // التشغيلة الموجودة هنا هي المرجع لصنفها.
    final batchMedicine = {
      if (t == 'stock_movements')
        for (final r in await _local('SELECT id, medicine_id FROM batches'))
          r['id']! as String: r['medicine_id'],
    };

    final out = <Map<String, Object?>>[];
    for (final r in rows) {
      final own = _ownQty.contains(r['medicine_id']);
      _remap(r);
      if (col != null && r[col] != null && !used.add(r[col]! as String)) {
        continue;
      }
      if (t == 'sales_invoices') {
        final no = r['invoice_no']! as String;
        for (var i = 2; !numbers.add(r['invoice_no']! as String); i++) {
          r['invoice_no'] = '$no-$i';
        }
      }
      if (t == 'employee_pay_terms') {
        final k = '${r['employee_id']}|${r['effective_from']}';
        final mine = terms[k];
        if (mine != null) {
          _ids[r['id']! as String] = mine;
          continue;
        }
        terms[k] = r['id']! as String;
      }
      // علامات الأجر تتبع الموظف والأجر المربوطين هنا.
      if (r['action'] case payTermFix || payStart) {
        r['entity_id'] = _ids[r['entity_id']] ?? r['entity_id'];
      }
      if (t == 'stock_movements') {
        r['medicine_id'] = batchMedicine[r['batch_id']] ?? r['medicine_id'];
        r['_own'] = own;
      }
      out.add(r);
    }
    await _insert(t, out);
    return out;
  }

  // ───────────────────────── الصندوق ─────────────────────────

  /// رصيد افتتاحي في النسخة غير الموجود هنا: الرصيدان عدّان لنفس الصندوق
  /// أو لصندوقين، وفي الحالتين المعدود على هذا الجهاز هو المعتمد.
  Future<bool> _cashConflict() async {
    const sql =
        "SELECT id FROM payments p WHERE purpose = 'opening_balance' "
        'AND NOT EXISTS (SELECT 1 FROM payments r WHERE r.reverses_id = p.id)';
    final mine = {for (final r in await _local(sql)) r['id']! as String};
    final theirs = [for (final r in src.select(sql)) r['id'] as String];
    if (mine.isNotEmpty) {
      _otherCash.addAll(theirs.where((id) => !mine.contains(id)));
    }
    return theirs.any(_otherCash.contains);
  }

  Future<void> _balanceCash(int delta) => db
      .into(db.payments)
      .insert(
        PaymentsCompanion.insert(
          id: newId(),
          createdAt: DateTime.now().toUtc().millisecondsSinceEpoch,
          createdBy: ctx.userId,
          deviceId: ctx.deviceId,
          direction: delta > 0 ? 'out' : 'in',
          method: 'cash',
          amount: delta.abs(),
          partyType: 'none',
          purpose: delta > 0 ? 'cash_withdrawal' : 'cash_deposit',
          note: const Value(_cashNote),
        ),
      );

  // ──────────────── الحسابات والإعدادات والمزامنة ────────────────

  Future<void> _mergeUsersAndSettings() async {
    final users = {
      for (final r in await _local('SELECT id FROM app_users')) r['id'],
    };
    await _insert('app_users', [
      for (final r in _read('app_users'))
        if (!users.contains(r['id'])) r,
    ]);
    _added.remove('app_users');

    final theirs = {
      for (final r in _read('app_settings'))
        r['key']! as String: r['value']! as String,
    };
    for (final e in theirs.entries) {
      if (!_localSetting(e.key) && await db.getSetting(e.key) == null) {
        await db.setSetting(e.key, e.value);
      }
    }

    // حسابات الموظفين الناقصة. كلمات مرور هذا الجهاز ومالكه لا تتغير.
    const key = 'local_accounts';
    if (theirs[key] == null) return;
    final mine = await db.getSetting(key);
    final accounts = mine == null
        ? <String, Object?>{}
        : (jsonDecode(mine) as Map).cast<String, Object?>();
    final uids = {for (final a in accounts.values) (a! as Map)['uid']};
    final hasOwner = accounts.values.any((a) => (a! as Map)['role'] == 'owner');
    for (final e in (jsonDecode(theirs[key]!) as Map).entries) {
      final a = e.value as Map;
      if (accounts.containsKey(e.key) || uids.contains(a['uid'])) continue;
      if (hasOwner && a['role'] == 'owner') continue;
      accounts[e.key as String] = a;
    }
    await db.setSetting(key, jsonEncode(accounts));
  }

  /// ما لم يُرفع من الجهاز الآخر يبقى بانتظار الرفع من هنا.
  Future<void> _mergeOutbox() async {
    for (final r in src.select(
      "SELECT entity_table AS t, entity_id AS i, rev FROM sync_outbox "
      "WHERE status = 'pending'",
    )) {
      if (_ids.containsKey(r['i'])) continue;
      await _queue(r['t'] as String, r['i'] as String, r['rev'] as int);
    }
  }

  Future<void> _queue(String table, String id, int rev) => db.customStatement(
    'INSERT OR IGNORE INTO sync_outbox '
    '(entity_table, entity_id, rev, status, attempts, created_at) '
    "VALUES (?, ?, ?, 'pending', 0, ?)",
    [table, id, rev, DateTime.now().toUtc().millisecondsSinceEpoch],
  );
}
