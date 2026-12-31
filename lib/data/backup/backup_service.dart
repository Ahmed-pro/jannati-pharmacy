import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show Variable;
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../../core/errors.dart';
import '../../core/ids.dart';
import '../../core/session.dart';
import '../db/database.dart';
import '../db/schema_sql.dart';
import '../repo/audit.dart';
import 'backup_merge.dart';

/// ملف النسخة الاحتياطية (.pfbak):
///   سطر ثابت يعرّف الصيغة
///   سطر JSON (البيان): التاريخ، نسخة الجداول، بصمة sha256، عدد السجلات
///   بقية الملف: قاعدة البيانات مضغوطة (gzip)
const backupMagic = 'PHARMAFLOW-BACKUP-1';
const backupExtension = '.pfbak';

/// الجداول التي تُعدّ سجلاتها في البيان وتُطابق عند الاستعادة.
const countedTables = [...syncedTables, 'app_settings'];

class BackupInfo {
  const BackupInfo({
    required this.file,
    required this.createdAt,
    required this.schemaVersion,
    required this.sha256,
    required this.size,
    required this.counts,
    required this.label,
  });

  final File file;
  final int createdAt;
  final int schemaVersion;
  final String sha256;

  /// حجم قاعدة البيانات قبل الضغط.
  final int size;
  final Map<String, int> counts;
  final String label;

  int get businessRecords => counts.entries
      .where((e) => e.key != 'app_settings' && e.key != 'audit_log')
      .fold(0, (a, e) => a + e.value);
}

class BackupException extends BusinessException {
  const BackupException(super.message);
}

/// النسخ الاحتياطي والاستعادة.
///
/// - النسخة لقطة متسقة (VACUUM INTO) حتى والتطبيق يعمل.
/// - بعد إنشائها تُقرأ من جديد ويُتحقق منها بالكامل، وإلا تُحذف.
/// - الاستعادة لا تلمس القاعدة الحالية قبل نجاح كل الفحوص، وتحفظ نسخة
///   من القاعدة الحالية قبل الاستبدال، والاستبدال بخطوة واحدة (rename).
class BackupService {
  BackupService({required this.backupsDir, this.allowImport = true});

  /// مجلد النسخ داخل مساحة التطبيق.
  final Directory backupsDir;

  /// false في النسخة التجريبية: تُصدّر النسخ ولا تُستعاد ولا تُدمج، فلا تُنقل
  /// بيانات من تجربة إلى تجربة جديدة.
  final bool allowImport;

  void _checkImport() {
    if (!allowImport) {
      throw const BackupException('الاستعادة غير متاحة في النسخة التجريبية');
    }
  }

  static String _stamp(DateTime d) {
    String two(int x) => x.toString().padLeft(2, '0');
    return '${d.year}${two(d.month)}${two(d.day)}-'
        '${two(d.hour)}${two(d.minute)}${two(d.second)}';
  }

  /// ينشئ نسخة احتياطية متحقق منها ويعيد معلوماتها.
  Future<BackupInfo> create(AppDatabase db, {String label = 'manual'}) async {
    await backupsDir.create(recursive: true);
    final now = DateTime.now();
    final snapshot = File(p.join(backupsDir.path, 'snap-${newId()}.sqlite'));
    final target = File(
      p.join(
        backupsDir.path,
        'pharmaflow-$label-${_stamp(now)}$backupExtension',
      ),
    );
    final partial = File('${target.path}.part');
    try {
      await db.customStatement('VACUUM INTO ?', [snapshot.path]);
      final bytes = await snapshot.readAsBytes();
      final (version, counts) = _checkDatabaseFile(snapshot.path);
      final manifest = {
        'app': 'pharmaflow',
        'format': 1,
        'created_at': now.toUtc().millisecondsSinceEpoch,
        'schema_version': version,
        'sha256': sha256.convert(bytes).toString(),
        'size': bytes.length,
        'counts': counts,
        'label': label,
      };
      final out = BytesBuilder(copy: false)
        ..add(utf8.encode('$backupMagic\n'))
        ..add(utf8.encode('${jsonEncode(manifest)}\n'))
        ..add(gzip.encode(bytes));
      // الكتابة لملف مؤقت ثم إعادة التسمية: لا يوجد أبدًا ملف نسخة ناقص.
      final raf = await partial.open(mode: FileMode.write);
      try {
        await raf.writeFrom(out.takeBytes());
        await raf.flush();
      } finally {
        await raf.close();
      }
      await partial.rename(target.path);
      // تحقق نهائي من الملف كما سيُقرأ عند الاستعادة.
      return await inspect(target);
    } catch (e) {
      if (await target.exists()) await target.delete();
      rethrow;
    } finally {
      if (await snapshot.exists()) await snapshot.delete();
      if (await partial.exists()) await partial.delete();
    }
  }

  /// يقرأ ملف نسخة ويتحقق منه بالكامل دون أن يغيّر شيئًا.
  /// إذا مُرر [extractTo] تُكتب قاعدة البيانات المتحقق منها هناك.
  Future<BackupInfo> inspect(File file, {File? extractTo}) async {
    final Uint8List raw;
    try {
      raw = await file.readAsBytes();
    } on FileSystemException {
      throw const BackupException('تعذّرت قراءة ملف النسخة');
    }
    final magic = utf8.encode('$backupMagic\n');
    if (raw.length < magic.length || !_startsWith(raw, magic)) {
      throw const BackupException('هذا الملف ليس نسخة احتياطية لهذا التطبيق');
    }
    final headerEnd = raw.indexOf(10, magic.length);
    if (headerEnd < 0) throw const BackupException('ملف النسخة تالف (البيان)');
    final Map<String, Object?> manifest;
    try {
      manifest = jsonDecode(
        utf8.decode(raw.sublist(magic.length, headerEnd)),
      ) as Map<String, Object?>;
    } catch (_) {
      throw const BackupException('ملف النسخة تالف (البيان)');
    }
    final List<int> dbBytes;
    try {
      dbBytes = gzip.decode(raw.sublist(headerEnd + 1));
    } catch (_) {
      throw const BackupException('ملف النسخة ناقص أو تالف (لم يكتمل)');
    }
    if (sha256.convert(dbBytes).toString() != manifest['sha256'] ||
        dbBytes.length != manifest['size']) {
      throw const BackupException(
        'بصمة النسخة لا تطابق محتواها: الملف تالف أو معدّل',
      );
    }
    final tmp =
        extractTo ??
        File(p.join(Directory.systemTemp.path, 'pf-check-${newId()}.sqlite'));
    try {
      await tmp.writeAsBytes(dbBytes, flush: true);
      final (version, counts) = _checkDatabaseFile(tmp.path);
      if (version != manifest['schema_version']) {
        throw const BackupException('نسخة الجداول لا تطابق البيان');
      }
      final expected = (manifest['counts'] as Map).cast<String, Object?>();
      for (final t in countedTables) {
        if (counts[t] != expected[t]) {
          throw BackupException('عدد السجلات في "$t" لا يطابق البيان');
        }
      }
      return BackupInfo(
        file: file,
        createdAt: manifest['created_at']! as int,
        schemaVersion: version,
        sha256: manifest['sha256']! as String,
        size: dbBytes.length,
        counts: counts,
        label: (manifest['label'] as String?) ?? '',
      );
    } catch (e) {
      if (await tmp.exists()) await tmp.delete();
      rethrow;
    } finally {
      if (extractTo == null && await tmp.exists()) await tmp.delete();
    }
  }

  static bool _startsWith(List<int> a, List<int> prefix) {
    for (var i = 0; i < prefix.length; i++) {
      if (a[i] != prefix[i]) return false;
    }
    return true;
  }

  /// فحص سلامة ملف قاعدة بيانات: integrity_check، نسخة الجداول، وجود
  /// الجداول المطلوبة، وعدد السجلات.
  (int, Map<String, int>) _checkDatabaseFile(String path) {
    final Database d;
    try {
      d = sqlite3.open(path, mode: OpenMode.readOnly);
    } catch (_) {
      throw const BackupException('ملف قاعدة البيانات في النسخة لا يُفتح');
    }
    try {
      final ic = d.select('PRAGMA integrity_check');
      if (ic.length != 1 || ic.first.values.first != 'ok') {
        throw const BackupException('فحص سلامة قاعدة البيانات في النسخة فشل');
      }
      final version = d.userVersion;
      if (version < 1) {
        throw const BackupException('النسخة لا تحتوي جداول التطبيق');
      }
      final tables = d
          .select("SELECT name FROM sqlite_master WHERE type = 'table'")
          .map((r) => r['name'] as String)
          .toSet();
      final counts = <String, int>{};
      for (final t in countedTables) {
        if (!tables.contains(t)) {
          // نسخة من قبل المعلومات الطبية: تُنشأ جداولها عند فتحها.
          if (version < 6 && newRulesTables.contains(t)) continue;
          throw BackupException('النسخة ناقصة: الجدول "$t" غير موجود');
        }
        counts[t] =
            d.select('SELECT COUNT(*) AS n FROM "$t"').first['n'] as int;
      }
      return (version, counts);
    } on BackupException {
      rethrow;
    } catch (e) {
      throw BackupException('ملف قاعدة البيانات في النسخة تالف ($e)');
    } finally {
      d.close();
    }
  }

  /// النسخ المحفوظة على الجهاز، الأحدث أولًا (يتجاهل التالف بصمت هنا؛
  /// الفحص الكامل يتم عند الاستعادة).
  Future<List<File>> list() async {
    if (!await backupsDir.exists()) return [];
    final files = await backupsDir
        .list()
        .where((e) => e is File && e.path.endsWith(backupExtension))
        .cast<File>()
        .toList();
    files.sort((a, b) => b.path.compareTo(a.path));
    return files;
  }

  /// نسخة تلقائية إذا مر على آخر نسخة تلقائية [every] أو أكثر،
  /// مع الإبقاء على آخر [keep] نسخ تلقائية فقط.
  Future<BackupInfo?> autoBackupIfDue(
    AppDatabase db, {
    Duration every = const Duration(hours: 20),
    int keep = 7,
  }) async {
    final last = int.tryParse(await db.getSetting('auto_backup_at') ?? '');
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    if (last != null && now - last < every.inMilliseconds) return null;
    final info = await create(db, label: 'auto');
    await db.setSetting('auto_backup_at', '$now');
    final autos = (await list())
        .where((f) => p.basename(f.path).startsWith('pharmaflow-auto-'))
        .toList();
    for (final f in autos.skip(keep)) {
      await f.delete();
    }
    return info;
  }

  static const _sharedKey = 'backup_shared_at';

  /// أُرسلت نسخة خارج الجهاز.
  Future<void> markShared(AppDatabase db) => db.setSetting(
    _sharedKey,
    '${DateTime.now().toUtc().millisecondsSinceEpoch}',
  );

  /// وقت آخر نسخة خرجت من الجهاز، ووقت أول دواء سُجل عليه (أو null).
  Stream<({int? shared, int? since})> watchOutsideCopy(AppDatabase db) => db
      .customSelect(
        'SELECT (SELECT value FROM app_settings WHERE key = ?) AS shared, '
        '(SELECT MIN(created_at) FROM medicines) AS since',
        variables: [Variable.withString(_sharedKey)],
        readsFrom: {db.appSettings, db.medicines},
      )
      .watchSingle()
      .map(
        (r) => (
          shared: int.tryParse(r.readNullable<String>('shared') ?? ''),
          since: r.readNullable<int>('since'),
        ),
      );

  /// يحدّث البيانات الحالية من نسخة: يضيف الناقص ويحدّث الأقدم ولا يحذف
  /// شيئًا ([BackupMerger]). تُحفظ قبله نسخة باسم before-merge للتراجع، وأي
  /// فشل يترك البيانات كما كانت.
  Future<MergeResult> merge({
    required File backup,
    required AppDatabase liveDb,
    required SessionContext ctx,
  }) async {
    _checkImport();
    final staged = File(
      p.join(Directory.systemTemp.path, 'merge-${newId()}.sqlite'),
    );
    try {
      final info = await inspect(backup, extractTo: staged);
      if (info.schemaVersion > liveDb.schemaVersion) {
        throw const BackupException(
          'النسخة من إصدار أحدث من التطبيق. حدّث التطبيق أولًا',
        );
      }
      // ترقية جداول نسخة قديمة قبل قراءتها.
      final old = AppDatabase(NativeDatabase(staged));
      try {
        await old.deviceId();
      } finally {
        await old.close();
      }
      await create(liveDb, label: 'before-merge');
      final src = sqlite3.open(staged.path, mode: OpenMode.readOnly);
      try {
        return await BackupMerger(liveDb, src, ctx).run();
      } finally {
        src.close();
      }
    } finally {
      for (final suffix in ['', '-wal', '-shm', '-journal']) {
        final f = File('${staged.path}$suffix');
        if (await f.exists()) await f.delete();
      }
    }
  }

  /// يستبدل القاعدة كلها بنسخة (للتراجع عن دمج).
  ///
  /// استعادة نسخة إلى ملف القاعدة [liveFile].
  ///
  /// الخطوات: فحص كامل واستخراج بجانب الملف الحالي ← نسخة أمان من القاعدة
  /// الحالية ← إغلاق القاعدة ← حفظ الملف الحالي باسم جديد ← إعادة تسمية
  /// النسخة المستخرجة مكانه ← معرّف جهاز جديد. أي فشل قبل إعادة التسمية لا
  /// يغيّر القاعدة الحالية.
  Future<BackupInfo> restore({
    required File backup,
    required AppDatabase liveDb,
    required File liveFile,
  }) async {
    _checkImport();
    final staged = File(
      p.join(liveFile.parent.path, 'restore-${newId()}.sqlite'),
    );
    final info = await inspect(backup, extractTo: staged);
    try {
      if (info.schemaVersion > liveDb.schemaVersion) {
        throw const BackupException(
          'النسخة من إصدار أحدث من التطبيق. حدّث التطبيق أولًا',
        );
      }
      // تعديلات ما بعد الاستعادة على الملف المستخرج (قبل وضعه مكان الأصلي):
      // جهاز جديد حتى لا تتكرر أرقام الفواتير، ودخول جديد.
      final d = sqlite3.open(staged.path);
      try {
        d.execute("UPDATE app_settings SET value = ? WHERE key = 'device_id'", [
          newId(),
        ]);
        d.execute(
          "DELETE FROM app_settings WHERE key IN "
          "('invoice_seq', 'local_session_uid', 'auto_backup_at') "
          "OR key LIKE 'cloud_%'",
        );
        d.execute('PRAGMA journal_mode = DELETE');
      } finally {
        d.close();
      }
      await create(liveDb, label: 'before-restore');
    } catch (_) {
      if (await staged.exists()) await staged.delete();
      rethrow;
    }

    await _swap(liveDb, liveFile, staged);
    return info;
  }

  /// يمسح كل بيانات الصيدلية ويبدأ بقاعدة فارغة. تبقى حسابات المستخدمين
  /// والإعدادات ومعرّف الجهاز وتسلسل الفواتير (فلا يتكرر رقم فاتورة).
  /// التفعيل محفوظ خارج القاعدة. تُحفظ قبله نسخة before-clear للتراجع.
  Future<BackupInfo> clear({
    required AppDatabase liveDb,
    required File liveFile,
    required SessionContext ctx,
  }) async {
    if (ctx.role != 'owner') {
      throw const BusinessException('مسح البيانات للمالك فقط');
    }
    final staged = File(
      p.join(liveFile.parent.path, 'clear-${newId()}.sqlite'),
    );
    final BackupInfo safety;
    try {
      safety = await create(liveDb, label: 'before-clear');
      final empty = AppDatabase(NativeDatabase(staged));
      try {
        for (final u in await liveDb.select(liveDb.appUsers).get()) {
          await empty.into(empty.appUsers).insert(u);
        }
        for (final s in await liveDb.select(liveDb.appSettings).get()) {
          if (!_clearedSetting(s.key)) await empty.setSetting(s.key, s.value);
        }
        await AuditLogger(empty).log(ctx, 'data_clear');
      } finally {
        await empty.close();
      }
    } catch (_) {
      if (await staged.exists()) await staged.delete();
      rethrow;
    }
    await _swap(liveDb, liveFile, staged);
    return safety;
  }

  /// يضع قاعدة جديدة (معرّف جهاز جديد) مكان الحالية، ويملؤها [fill].
  /// تبقى إعدادات الجهاز. تُحفظ قبله نسخة before-link للرجوع.
  Future<void> replaceWithEmpty({
    required AppDatabase liveDb,
    required File liveFile,
    required Future<void> Function(AppDatabase empty) fill,
  }) async {
    final staged = File(p.join(liveFile.parent.path, 'link-${newId()}.sqlite'));
    try {
      await create(liveDb, label: 'before-link');
      final empty = AppDatabase(NativeDatabase(staged));
      try {
        for (final s in await liveDb.select(liveDb.appSettings).get()) {
          if (_clearedSetting(s.key) ||
              s.key.startsWith('local_') ||
              const {'device_id', 'invoice_seq'}.contains(s.key)) {
            continue;
          }
          await empty.setSetting(s.key, s.value);
        }
        await fill(empty);
      } finally {
        await empty.close();
      }
    } catch (_) {
      if (await staged.exists()) await staged.delete();
      rethrow;
    }
    await _swap(liveDb, liveFile, staged);
  }

  /// ما يصف بيانات مُسحت: ملفات استُوردت، دمج سابق، ومواضع المزامنة.
  static bool _clearedSetting(String key) =>
      key.startsWith('import.') ||
      key.startsWith('pull_cursor:') ||
      key.startsWith('cloud_') ||
      key.startsWith('last_') ||
      const {BackupMerger.stateKey, 'auto_backup_at', _sharedKey}.contains(key);

  /// يضع [staged] مكان القاعدة الحالية، ويُبقي ملفها باسم آخر.
  static Future<void> _swap(
    AppDatabase liveDb,
    File liveFile,
    File staged,
  ) async {
    await liveDb.close();
    final stamp = _stamp(DateTime.now());
    final kept = File('${liveFile.path}.replaced-$stamp');
    if (await liveFile.exists()) await liveFile.rename(kept.path);
    for (final suffix in ['-wal', '-shm']) {
      final f = File('${liveFile.path}$suffix');
      if (await f.exists()) await f.rename('${kept.path}$suffix');
    }
    await staged.rename(liveFile.path);
  }
}
