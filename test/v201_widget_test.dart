import 'dart:io';

import 'package:drift/drift.dart' show Variable;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pharmaflow/app.dart';
import 'package:pharmaflow/app_services.dart';
import 'package:pharmaflow/auth/auth_service.dart';
import 'package:pharmaflow/core/clock.dart';
import 'package:pharmaflow/core/dates.dart';
import 'package:pharmaflow/core/ids.dart';
import 'package:pharmaflow/core/money.dart';
import 'package:pharmaflow/core/session.dart';
import 'package:pharmaflow/data/backup/backup_service.dart';
import 'package:pharmaflow/data/db/database.dart';
import 'package:pharmaflow/data/import/medicine_import.dart';
import 'package:pharmaflow/data/import/xlsx.dart';
import 'package:pharmaflow/data/repo/cashbox_service.dart';
import 'package:pharmaflow/data/repo/medicines_repo.dart';
import 'package:pharmaflow/data/repo/sales_service.dart';
import 'package:pharmaflow/data/repo/stock_service.dart';
import 'package:pharmaflow/ui/screens/home_shell.dart';
import 'package:pharmaflow/ui/screens/inventory/health_screen.dart';
import 'package:pharmaflow/ui/screens/inventory/import_medicines_screen.dart';
import 'package:pharmaflow/ui/screens/inventory/medicine_detail_screen.dart';
import 'package:pharmaflow/ui/screens/sales/sales_history_screen.dart';
import 'package:pharmaflow/ui/theme.dart';
import 'package:pharmaflow/ui/widgets/brand.dart';
import 'package:share_plus/share_plus.dart' show XFile;

import 'fake_auth.dart';
import 'helpers.dart';

/// ساعة يغيّرها الاختبار، ليصير بعد منتصف الليل.
class _DayClock extends Clock {
  DateTime now = DateTime.now();
  @override
  int nowMs() => now.millisecondsSinceEpoch;
  @override
  String todayLocal() => formatDate(now);
}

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

/// شاشات 2.0.1 على شاشة جوال.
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
    dir = Directory.systemTemp.createTempSync('v201');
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

  Future<String> sell(String med, int qty, {int? at}) async {
    final id = newId();
    await SalesService(db).post(
      ctx,
      SaleRequest(
        id: id,
        lines: [
          SaleLineRequest(
            medicineId: med,
            qty: qty,
            unitPrice: const Money(1000),
          ),
        ],
        method: 'cash',
        soldAt: at,
      ),
    );
    return id;
  }

  int daysAgo(int d) {
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day - d, 11).millisecondsSinceEpoch;
  }

  test('رقم النسخة الظاهر في التطبيق هو رقم البناء', () {
    expect(
      File('pubspec.yaml').readAsStringSync(),
      contains('\nversion: $appVersion+'),
    );
  });

  testWidgets('«مبيعات اليوم» تبدأ من الصفر بعد منتصف الليل', (tester) async {
    await phone(tester);
    final clock = _DayClock();
    await tester.runAsync(() async => sell(await medicine('Panadol'), 3));
    await tester.pumpWidget(host(HomeShell(user: user, clock: clock)));
    await go(tester);
    expect(find.text('1 فاتورة'), findsOneWidget);
    expect(find.text('0 فاتورة'), findsNothing);
    final n = clock.now;
    clock.now = DateTime(n.year, n.month, n.day + 1, 0, 0, 5);
    // الجوال نائم والتطبيق مفتوح: أول ما يرجع المستخدم.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await go(tester);
    expect(find.text('0 فاتورة'), findsOneWidget);
    expect(find.text('1 فاتورة'), findsNothing);
    expect(find.textContaining('${clock.now.year}'), findsOneWidget);
    // والتطبيق مفتوح والشاشة مضاءة: المؤقت وحده.
    clock.now = DateTime(n.year, n.month, n.day, 23, 59, 50);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await go(tester);
    expect(find.text('1 فاتورة'), findsOneWidget);
    clock.now = DateTime(n.year, n.month, n.day + 1, 0, 0, 1);
    await tester.pump(const Duration(seconds: 12));
    await go(tester);
    expect(find.text('0 فاتورة'), findsOneWidget);
    await close(tester);
  });

  testWidgets('إيداع بدأ قبل منتصف الليل وانتهى بعده لا يضيع', (tester) async {
    await phone(tester);
    final clock = _DayClock();
    final n = clock.now;
    await tester.runAsync(() async => sell(await medicine('Panadol'), 3));
    await tester.pumpWidget(host(HomeShell(user: user, clock: clock)));
    await go(tester);
    await tester.tap(find.byIcon(Icons.menu));
    await go(tester);
    await tester.tap(find.text('الصندوق').last);
    await go(tester);
    expect(find.text(const Money(3000).format()), findsWidgets);
    await tester.tap(find.text('إيداع'));
    await go(tester);
    await tester.enterText(find.byType(TextFormField).first, '50');
    // الجوال نام والنافذة مفتوحة، والمستخدم رجع اليوم الثاني.
    clock.now = DateTime(n.year, n.month, n.day + 1, 8);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await go(tester);
    expect(find.text('50'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'متابعة'));
    await go(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'تأكيد'));
    await go(tester);
    expect(find.text('تم التسجيل'), findsOneWidget);
    final cash = await tester.runAsync(
      () => CashboxService(db).watchCashBalance().first,
    );
    expect(cash, const Money(8000));
    // والشاشة صارت على اليوم الجديد: لا مبيعات فيه.
    expect(find.text('عدد الفواتير'), findsOneWidget);
    expect(find.text('0'), findsWidgets);
    await close(tester);
  });

  testWidgets('إلغاء فاتورة أمس: يظهر بيومه في الرئيسية وفواتير البيع', (
    tester,
  ) async {
    await phone(tester);
    await tester.runAsync(() async {
      final med = await medicine('Panadol');
      final old = await sell(med, 2, at: daysAgo(1));
      await sell(med, 1);
      final gone = await sell(med, 4);
      final s = SalesService(db);
      await s.voidInvoice(ctx, old, 'مرتجع');
      await s.voidInvoice(ctx, gone, 'خطأ');
    });
    await tester.pumpWidget(host(HomeShell(user: user)));
    await go(tester);
    expect(find.text('1 فاتورة'), findsOneWidget);
    expect(
      find.textContaining('بعد طرح فواتير سابقة أُلغيت اليوم: '),
      findsOneWidget,
    );
    await shot(tester, 'v201-home');

    await tester.pumpWidget(host(const SalesHistoryScreen()));
    await go(tester);
    final minus = (-const Money(2000)).format();
    expect(find.text('إلغاء فواتير سابقة (1)'), findsOneWidget);
    expect(find.text('فواتير ملغاة (غير محسوبة)'), findsOneWidget);
    // في الملخص وفي القائمة نفس المبلغ.
    expect(find.text(minus), findsNWidgets(2));
    final yesterday = localDateOf(daysAgo(1));
    expect(find.text('إلغاء فاتورة $yesterday'), findsOneWidget);
    expect(find.text('ملغاة'), findsOneWidget);
    await shot(tester, 'v201-sales-today');

    await tester.tap(find.byTooltip('اليوم السابق'));
    await go(tester);
    expect(find.text('أُلغيت ${todayLocal()}'), findsOneWidget);
    expect(find.text(minus), findsNothing);
    expect(find.text(const Money(2000).format()), findsWidgets);
    await shot(tester, 'v201-sales-yesterday');
    await close(tester);
  });

  testWidgets('تذكير بإرسال نسخة خارج الجوال كل أسبوع', (tester) async {
    await phone(tester);
    final backups = BackupService(backupsDir: dir);
    final s = services(backups: backups);
    await tester.runAsync(() => medicine('Panadol'));
    const never = 'لم ترسل أي نسخة احتياطية خارج الجوال';
    Future<void> open() async {
      await tester.pumpWidget(host(HomeShell(user: user), s: s));
      await go(tester);
      await tester.scrollUntilVisible(
        find.textContaining('المزامنة'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await go(tester);
    }

    // أول أسبوع: لا إزعاج.
    await open();
    expect(find.textContaining(never), findsNothing);
    expect(find.text('إرسال نسخة'), findsNothing);
    // دواء مسجل من قبل أسبوع ولم تخرج أي نسخة.
    await tester.runAsync(() => addMedicine(db, ctx, name: 'قديم'));
    await go(tester);
    expect(find.textContaining(never), findsOneWidget);
    await shot(tester, 'v201-reminder');
    await tester.tap(find.text('إرسال نسخة'));
    await go(tester);
    expect(find.text('إنشاء نسخة الآن'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await go(tester);
    // أُرسلت الآن: يختفي التذكير ويبقى التاريخ.
    await tester.runAsync(() => backups.markShared(db));
    await go(tester);
    expect(find.textContaining(never), findsNothing);
    expect(find.text('إرسال نسخة'), findsNothing);
    expect(
      find.text('آخر نسخة أرسلتها خارج الجوال: ${todayLocal()}'),
      findsOneWidget,
    );
    // بعد أسبوع يرجع.
    await tester.runAsync(
      () => db.setSetting('backup_shared_at', '${daysAgo(9)}'),
    );
    await go(tester);
    expect(find.text('إرسال نسخة'), findsOneWidget);
    await close(tester);
  });

  testWidgets('استيراد دواء مؤرشف: يُعرض قبل الاستيراد ويرجع للمخزون', (
    tester,
  ) async {
    await phone(tester);
    late String med;
    await tester.runAsync(() async {
      med = await medicine('Amoxil', qty: 3, barcode: '111');
      final meds = MedicinesRepo(db);
      await meds.setArchived(ctx, med, (await meds.get(med)).rev, true);
    });
    final file = writeXlsx([
      importColumns,
      ['Amoxil', '', '111', '6', '10', '', 'N', '12/2099', '5'],
      ['دواء جديد', '', '', '6', '10', '', 'N', '12/2099', '2'],
    ]);
    final before = FilePickerPlatform.instance;
    FilePickerPlatform.instance = _FakePicker(_Picked('أدوية.xlsx', file));
    addTearDown(() => FilePickerPlatform.instance = before);
    await tester.pumpWidget(
      host(
        Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const ImportMedicinesScreen(),
                ),
              ),
              child: const Text('فتح'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('فتح'));
    await go(tester);
    await tester.tap(find.text('اختيار ملف Excel'));
    await go(tester);
    expect(find.text('أدوية مؤرشفة ترجع للمخزون (1):'), findsOneWidget);
    expect(find.text('فيه من قبل 3'), findsOneWidget);
    await shot(tester, 'v201-import');
    await tester.scrollUntilVisible(
      find.text('استيراد 2 صنف'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('استيراد 2 صنف'));
    await go(tester);
    expect(find.textContaining('وإرجاع 1 من المؤرشف'), findsOneWidget);
    await tester.tap(find.text('استيراد'));
    await go(tester);
    await go(tester);
    final all = await tester.runAsync(
      () => MedicinesRepo(db).watchStock().first,
    );
    expect(
      {for (final x in all!) x.medicine.tradeName: x.totalQty},
      {'Amoxil': 8, 'دواء جديد': 2},
    );
    await close(tester);
  });

  testWidgets('أرشفة دواء فيه كمية: يُذكر الباقي قبل التأكيد', (tester) async {
    await phone(tester);
    late String med;
    await tester.runAsync(() async => med = await medicine('Amoxil', qty: 3));
    await tester.pumpWidget(host(MedicineDetailScreen(medicineId: med)));
    await go(tester);
    await tester.tap(find.byType(PopupMenuButton<String>).first);
    await go(tester);
    await tester.tap(find.text('أرشفة الصنف'));
    await go(tester);
    expect(find.textContaining('فيه الآن 3'), findsOneWidget);
    await shot(tester, 'v201-archive');
    await close(tester);
  });

  testWidgets('نفس الباركود لدواءين: اختيار عند البيع وتنبيه في الفحص', (
    tester,
  ) async {
    await phone(tester);
    await tester.runAsync(() async {
      await medicine('Amoxil علبة', barcode: '111');
      final b = await medicine('Amoxil 500', barcode: '222');
      // كما يصل من جهاز آخر: باركود موجود هنا لدواء ثانٍ.
      await db.customUpdate(
        "UPDATE medicines SET barcode = '111', rev = rev + 1 WHERE id = ?",
        variables: [Variable.withString(b)],
        updates: {db.medicines},
      );
    });
    await tester.pumpWidget(PharmaApp(services: services()));
    await go(tester);
    await tester.tap(find.byIcon(Icons.menu));
    await go(tester);
    await tester.tap(find.text('البيع').last);
    await go(tester);
    await tester.enterText(find.byType(TextField).first, '111');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await go(tester);
    expect(find.text('Amoxil علبة'), findsOneWidget);
    expect(find.text('Amoxil 500'), findsOneWidget);
    await shot(tester, 'v201-same-barcode');
    await close(tester);
    await tester.pumpWidget(host(const HealthScreen()));
    await go(tester);
    expect(find.text('نفس الباركود لأكثر من دواء (2)'), findsOneWidget);
    await shot(tester, 'v201-health');
    await close(tester);
  });
}
