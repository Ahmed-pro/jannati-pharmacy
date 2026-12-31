import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pharmaflow/app_services.dart';
import 'package:pharmaflow/auth/auth_service.dart';
import 'package:pharmaflow/core/money.dart';
import 'package:pharmaflow/core/session.dart';
import 'package:pharmaflow/data/backup/backup_service.dart';
import 'package:pharmaflow/data/db/database.dart';
import 'package:pharmaflow/data/import/classification.dart';
import 'package:pharmaflow/data/import/xlsx.dart';
import 'package:pharmaflow/data/repo/medicines_repo.dart';
import 'package:pharmaflow/data/repo/stock_service.dart';
import 'package:pharmaflow/ui/screens/inventory/inventory_screen.dart';
import 'package:pharmaflow/ui/screens/inventory/medicine_form_screen.dart';
import 'package:pharmaflow/ui/screens/inventory/import_medicines_screen.dart';
import 'package:pharmaflow/ui/screens/inventory/medicine_detail_screen.dart';
import 'package:pharmaflow/ui/theme.dart';
import 'package:share_plus/share_plus.dart' show XFile;

import 'fake_auth.dart';
import 'helpers.dart';

/// ملف اختاره المستخدم من الجوال.
final class _Picked extends PlatformFile {
  _Picked(this.name, this.bytes);
  @override
  final String name;
  final Uint8List bytes;
  @override
  Uri get uri => Uri.parse('memory:$name');
  @override
  XFile get xFile => XFile.fromData(bytes, name: name);
  @override
  int? lengthSync() => bytes.length;
  @override
  Future<int?> length() async => bytes.length;
  @override
  Future<Uint8List> readAsBytes() async => bytes;
  @override
  Stream<Uint8List> readAsByteStream() => Stream.value(bytes);
}

class _FakePicker extends FilePickerPlatform {
  _FakePicker(this.file);
  final PlatformFile file;
  @override
  Future<PlatformFile?> pickFile({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async => file;
}

/// شاشات 2.1.0 على شاشة جوال.
void main() {
  late AppDatabase db;
  late AuthService auth;
  late SessionContext ctx;
  late AppUser user;
  late Directory dir;

  setUpAll(() async {
    final loader = FontLoader('Tajawal');
    for (final w in ['Regular', 'Medium', 'Bold']) {
      loader.addFont(rootBundle.load('assets/fonts/Tajawal-$w.ttf'));
    }
    await loader.load();
    final icons = FontLoader('MaterialIcons')
      ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await icons.load();
  });

  setUp(() async {
    db = memoryDb();
    auth = AuthService(db, FakeAuthGateway()..addAccount('a@ph.ps', 'secret1'));
    dir = Directory.systemTemp.createTempSync('v210');
  });
  tearDown(() async {
    await db.close();
    dir.deleteSync(recursive: true);
  });

  Future<void> go(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> shot(WidgetTester tester, String name) async {
    expect(tester.takeException(), isNull, reason: name);
    final shots = Platform.environment['SHOTS'];
    if (shots == null) return;
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('$shots/$name.png'),
    );
  }

  Future<void> phone(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.755;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      user = await auth.signIn('a@ph.ps', 'secret1');
      ctx = SessionContext(
        userId: user.id,
        deviceId: await db.deviceId(),
        role: user.role,
      );
    });
  }

  AppServices services({BackupService? backups}) =>
      AppServices(db: db, auth: auth, syncRunner: null, backups: backups);

  /// شاشة وحدها، مع الخدمات والمستخدم فوقها.
  Widget host(Widget home, {AppServices? s}) => AppScope(
    services: s ?? services(),
    child: SessionScope(
      session: ctx,
      child: MaterialApp(
        theme: buildTheme(),
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        builder: (_, child) =>
            Directionality(textDirection: TextDirection.rtl, child: child!),
        home: home,
      ),
    ),
  );

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  }

  Future<String> medicine(String name, {int qty = 20, String? barcode}) async {
    final id = await MedicinesRepo(db).create(
      ctx,
      MedicineInput(
        tradeName: name,
        barcode: barcode,
        purchasePrice: const Money(600),
        salePrice: const Money(1000),
      ),
    );
    if (qty > 0) {
      await StockService(db).addOpeningStock(
        ctx,
        medicineId: id,
        batchNo: 'B',
        expiryInput: '12/2099',
        qty: qty,
        unitCost: const Money(600),
      );
    }
    return id;
  }

  testWidgets('بطاقة الصنف: رئيسي ثم فرعي، ويُحفظ ويظهر', (tester) async {
    await phone(tester);
    late Medicine m;
    await tester.runAsync(() async {
      m = await MedicinesRepo(db).get(await medicine('Brufen'));
    });
    await tester.pumpWidget(host(MedicineFormScreen(existing: m)));
    await go(tester);
    expect(find.text('التصنيف الفرعي'), findsNothing);
    await tester.tap(find.text('التصنيف الرئيسي'));
    await go(tester);
    await tester.tap(find.text('المسكنات وخافضات الحرارة').last);
    await go(tester);
    await tester.tap(find.text('التصنيف الفرعي'));
    await go(tester);
    await tester.tap(find.text('مضاد التهاب ومسكن (NSAID)').last);
    await go(tester);
    await shot(tester, 'form');
    await tester.ensureVisible(find.text('حفظ'));
    await go(tester);
    await tester.tap(find.text('حفظ'));
    await go(tester);
    await tester.runAsync(() async {
      expect((await MedicinesRepo(db).get(m.id)).category, 'analgesic/nsaid');
    });
    await close(tester);
    await tester.pumpWidget(host(MedicineDetailScreen(medicineId: m.id)));
    await go(tester);
    expect(
      find.text('المسكنات وخافضات الحرارة › مضاد التهاب ومسكن (NSAID)'),
      findsOneWidget,
    );
    await shot(tester, 'detail');
    await close(tester);
  });

  testWidgets('المخزون: الفلتر حسب التصنيف', (tester) async {
    await phone(tester);
    await tester.runAsync(() async {
      final repo = MedicinesRepo(db);
      await repo.classify(
        ctx,
        await medicine('Brufen'),
        category: 'analgesic/nsaid',
      );
      await repo.classify(
        ctx,
        await medicine('Panadol'),
        category: 'analgesic/simple',
      );
      await medicine('Shampoo');
    });
    await tester.pumpWidget(host(const InventoryScreen()));
    await go(tester);
    expect(find.byType(ListTile), findsNWidgets(3));
    await tester.tap(find.text('التصنيف'));
    await go(tester);
    await tester.tap(find.text('المسكنات وخافضات الحرارة'));
    await go(tester);
    await shot(tester, 'sheet');
    await tester.tap(find.text('الكل من هذا التصنيف'));
    await go(tester);
    expect(find.text('Shampoo'), findsNothing);
    expect(find.text('Panadol'), findsOneWidget);
    expect(find.text('Brufen'), findsOneWidget);
    await shot(tester, 'inventory');
    await close(tester);
  });

  testWidgets('رفع ملف التصنيف من شاشة الاستيراد', (tester) async {
    await phone(tester);
    late String id;
    late Uint8List bytes;
    await tester.runAsync(() async {
      id = await medicine('Brufen');
      final rows = readXlsx(await MedicineClassifier(db).export());
      rows[1][3] = 'المسكنات وخافضات الحرارة';
      bytes = writeXlsx(rows);
    });
    FilePickerPlatform.instance = _FakePicker(_Picked('تصنيف.xlsx', bytes));
    await tester.pumpWidget(host(const ImportMedicinesScreen()));
    await go(tester);
    await tester.tap(find.text('اختيار ملف Excel'));
    await go(tester);
    await tester.scrollUntilVisible(find.text('حفظ تصنيف 1 صنف'), 300);
    await go(tester);
    await shot(tester, 'import');
    await tester.tap(find.text('حفظ تصنيف 1 صنف'));
    await go(tester);
    await tester.runAsync(() async {
      expect((await MedicinesRepo(db).get(id)).category, 'analgesic');
      expect((await MedicinesRepo(db).stockOf(id)).totalQty, 20);
    });
    await close(tester);
  });
}
