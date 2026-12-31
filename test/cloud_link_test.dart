import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pharmaflow/auth/auth_service.dart';
import 'package:pharmaflow/auth/local_auth_gateway.dart';
import 'package:pharmaflow/cloud/cloud_link.dart';
import 'package:pharmaflow/core/errors.dart';
import 'package:pharmaflow/core/session.dart';
import 'package:pharmaflow/data/backup/backup_service.dart';
import 'package:pharmaflow/data/db/connection.dart';
import 'package:pharmaflow/data/db/database.dart';
import 'package:pharmaflow/data/demo/demo_data.dart';
import 'package:pharmaflow/data/repo/audit.dart';
import 'package:pharmaflow/data/repo/record_marks.dart';
import 'package:pharmaflow/data/integrity.dart';
import 'package:pharmaflow/sync/remote_store.dart';
import 'package:pharmaflow/sync/sync_engine.dart';

import 'fake_cloud.dart';
import 'fake_remote.dart';
import 'helpers.dart';

/// جهاز كامل بملف قاعدة حقيقي، يُعاد فتحه بعد الربط مثل التطبيق.
class Phone {
  Phone(this.dir, this.server, this.remote)
    : backend = FakeCloudBackend(server);
  final Directory dir;
  final FakeCloudServer server;
  final FakeRemoteStore remote;
  final FakeCloudBackend backend;
  late AppDatabase db;
  late LocalAuthGateway gw;
  late AuthService auth;
  late CloudLink link;
  late SyncEngine engine;

  File get file => File(p.join(dir.path, 'db.sqlite'));
  BackupService get backups =>
      BackupService(backupsDir: Directory(p.join(dir.path, 'backups')));

  Future<void> open() async {
    db = AppDatabase(NativeDatabase(file, setup: configureConnection));
    gw = LocalAuthGateway(db);
    await gw.init();
    auth = AuthService(db, gw);
    await auth.restoreSession();
    link = CloudLink(db: db, backend: backend, gateway: gw, auth: auth);
    await link.init();
    engine = SyncEngine(db, remote)..beforePull = link.syncAccounts;
  }

  Future<SessionContext> owner(String login) async {
    await gw.createOwner(name: login, email: login, password: 'secret1');
    return auth.sessionFor(await auth.signIn(login, 'secret1'));
  }

  Future<LinkKind> connect() async {
    final (id, kind) = await link.connect('ph@x.ps', 'secret1');
    await link.finish(id, kind, backups: backups, dbFile: file);
    await db.close();
    await open();
    return kind;
  }

  Future<int> count(String from) async =>
      (await db.customSelect('SELECT COUNT(*) AS n FROM $from').getSingle())
          .read<int>('n');
}

const _tables = [
  'medicines',
  'batches',
  'stock_movements',
  'sales_invoices',
  'sales_invoice_lines',
  'payments',
  'expenses',
  'customers',
];

void main() {
  late Directory tmp;
  late FakeCloudServer server;
  late FakeRemoteStore remote;
  late Phone a;
  late Phone b;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('cloud');
    server = FakeCloudServer();
    remote = FakeRemoteStore();
    a = Phone(await Directory('${tmp.path}/a').create(), server, remote);
    b = Phone(await Directory('${tmp.path}/b').create(), server, remote);
    await a.open();
    await b.open();
  });
  tearDown(() async {
    await a.db.close();
    await b.db.close();
    await tmp.delete(recursive: true);
  });

  test('سجل الاطلاع لا يُرفع، والتصحيح والحذف يُرفعان', () async {
    final ctx = await a.owner('ahmad');
    await loadDemoData(a.db, ctx);
    final log = AuditLogger(a.db);
    for (final x in ['medicine_update', batchCostFix, saleDelete]) {
      await log.log(ctx, x, entityId: 'x', details: {'cost': 1});
    }
    await a.connect();
    expect((await a.engine.syncAll()).status, SyncRunStatus.completed);
    expect(await a.count("sync_outbox WHERE status <> 'synced'"), 0);
    await b.connect();
    expect((await b.engine.syncAll()).status, SyncRunStatus.completed);

    const local =
        "action IN ('login', 'medicine_create', 'medicine_update', "
        "'medicine_price_change', 'stock_opening')";
    final aDev = await a.db.deviceId();
    expect(await a.count('audit_log WHERE $local'), greaterThan(0));
    expect(await b.count("audit_log WHERE $local AND device_id = '$aDev'"), 0);
    final kept = await a.count('audit_log WHERE NOT ($local)');
    expect(kept, greaterThan(1));
    expect(
      await b.count("audit_log WHERE NOT ($local) AND device_id = '$aDev'"),
      kept,
    );
  });

  test('الجهاز الأول يرفع بياناته الموجودة، والثاني يأخذها كاملة', () async {
    await loadDemoData(a.db, await a.owner('ahmad'));
    final before = {for (final t in _tables) t: await a.count(t)};
    expect(await a.connect(), LinkKind.first);
    expect((await a.engine.syncAll()).status, SyncRunStatus.completed);
    expect(await a.count("sync_outbox WHERE status <> 'synced'"), 0);

    // جهاز جديد بلا حساب.
    expect(await b.connect(), LinkKind.join);
    final r = await b.engine.syncAll();
    expect(r.status, SyncRunStatus.completed);
    expect(r.conflicts, 0);
    for (final t in _tables) {
      expect(await b.count(t), before[t], reason: t);
      expect(await a.count(t), before[t], reason: t);
    }
    expect(await b.count('sync_conflicts WHERE resolved_at IS NULL'), 0);
    expect((await checkIntegrity(b.db)).problems, isEmpty);
    // نفس حساب المالك يدخل من الجهاز الثاني.
    expect((await b.auth.signIn('ahmad', 'secret1')).role, 'owner');
    expect(await a.db.deviceId(), isNot(await b.db.deviceId()));
  });

  test(
    'جهاز عليه بيانات ينضم: تُحفظ له نسخة ثم تنزل بيانات الصيدلية',
    () async {
      final ca = await a.owner('ahmad');
      await addMedicine(a.db, ca, name: 'A', barcode: '111');
      await a.connect();
      await a.engine.syncAll();

      final cb = await b.owner('sami');
      await addMedicine(b.db, cb, name: 'B', barcode: '111');
      expect(await b.connect(), LinkKind.join);
      await b.engine.syncAll();
      expect(
        [for (final m in await b.db.select(b.db.medicines).get()) m.tradeName],
        ['A'],
      );
      expect(b.auth.current.value, isNull);
      final saved = (await b.backups.list()).single;
      expect(saved.path, contains('before-link'));
      expect((await b.backups.inspect(saved)).counts['medicines'], 1);
      // ما كان على B لا يُرفع للصيدلية.
      await a.engine.syncAll();
      expect(await a.count('medicines'), 1);
    },
  );

  test('انقطاع تأكيد أول ربط لا يستبدل بيانات الجهاز عند الإعادة', () async {
    await addMedicine(a.db, await a.owner('ahmad'));
    server.dropAck = true;
    await expectLater(a.connect(), throwsA(isA<RemoteUnavailableException>()));
    expect(await a.connect(), LinkKind.resume);
    await a.engine.syncAll();
    expect(await a.count('medicines'), 1);
    expect(remote.docs.keys.where((k) => k.startsWith('medicines/')).length, 1);
  });

  test('الموظفون وصلاحياتهم وإيقافهم ينتقلون بين الأجهزة', () async {
    await a.owner('ahmad');
    await a.connect();
    await b.connect();
    final uid = await a.gw.addMember(
      name: 'علي',
      login: 'ali',
      password: 'secret1',
      role: 'cashier',
      permissions: 'sell',
    );
    await a.engine.syncAll();
    await b.engine.syncAll();
    final u = await b.auth.signIn('ali', 'secret1');
    expect((u.id, u.displayName, u.permissions), (uid, 'علي', 'sell'));

    await Future<void>.delayed(const Duration(milliseconds: 5));
    await a.gw.updateMember(uid, active: false);
    await a.engine.syncAll();
    await b.engine.syncAll();
    expect(b.auth.current.value, isNull);
  });

  test('فصل الجهاز ثم ربطه يكمل ولا يستبدل بياناته', () async {
    final ctx = await a.owner('ahmad');
    await a.connect();
    await a.engine.syncAll();
    await a.link.unlink();
    expect(a.link.isLinked, isFalse);
    await addMedicine(a.db, ctx);
    expect(await a.connect(), LinkKind.resume);
    await a.engine.syncAll();
    expect(await a.count('medicines'), 1);
    expect(remote.docs.keys.where((k) => k.startsWith('medicines/')).length, 1);
  });

  test('جهاز فارغ لا يبدأ صيدلية، وانتهاء الدخول يوقف الرفع فقط', () async {
    await expectLater(a.connect(), throwsA(isA<BusinessException>()));
    await a.owner('ahmad');
    await a.connect();
    expect(a.link.activeId, isNotNull);
    a.backend.currentId = null;
    expect(a.link.needsSignIn, isTrue);
    expect(a.link.activeId, isNull);
  });

  test('نسخة احتياطية مستعادة لا تحمل الربط معها', () async {
    await a.owner('ahmad');
    await a.connect();
    final f = await a.backups.create(a.db);
    await a.backups.restore(backup: f.file, liveDb: a.db, liveFile: a.file);
    await a.open();
    expect(a.link.isLinked, isFalse);
    expect(await a.db.getSetting(CloudLink.lastKey), isNull);
  });
}
