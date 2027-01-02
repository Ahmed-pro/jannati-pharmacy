import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pharmaflow/app.dart';
import 'package:pharmaflow/app_services.dart';
import 'package:pharmaflow/auth/auth_service.dart';
import 'package:pharmaflow/core/money.dart';
import 'package:pharmaflow/core/session.dart';
import 'package:pharmaflow/data/db/database.dart';
import 'package:pharmaflow/data/repo/medicines_repo.dart';
import 'package:pharmaflow/data/repo/stock_service.dart';
import 'package:pharmaflow/ui/theme.dart';

import 'fake_auth.dart';
import 'helpers.dart';
import 'widget_helpers.dart';

void main() {
  setUpAll(loadAppFonts);
  late AppDatabase db;
  late FakeAuthGateway gw;
  late AuthService auth;

  setUp(() {
    db = memoryDb();
    gw = FakeAuthGateway()..addAccount('a@ph.ps', 'secret1');
    auth = AuthService(db, gw);
  });
  tearDown(() => db.close());

  Future<void> start(WidgetTester tester) async {
    phoneView(tester);
    await tester.pumpWidget(
      PharmaApp(
        services: AppServices(db: db, auth: auth, syncRunner: null),
      ),
    );
    await settle(tester);
  }

  Future<SessionContext> signIn() async {
    final u = await auth.signIn('a@ph.ps', 'secret1');
    return SessionContext(
      userId: u.id,
      deviceId: await db.deviceId(),
      role: u.role,
    );
  }

  testWidgets('الواجهة عربية واتجاهها RTL، وتسجيل الدخول يفتح الرئيسية', (
    tester,
  ) async {
    await start(tester);
    expect(find.bySemanticsLabel('تطبيق جنتي'), findsOneWidget);
    final dir = Directionality.of(
      tester.element(find.text('تسجيل الدخول').last),
    );
    expect(dir, TextDirection.rtl);

    await tester.enterText(find.byType(TextField).at(0), 'a@ph.ps');
    await tester.enterText(find.byType(TextField).at(1), 'secret1');
    await tester.tap(find.widgetWithText(FilledButton, 'تسجيل الدخول'));
    await settle(tester);

    expect(find.text('أهلًا أحمد'), findsOneWidget);
    expect(find.text('لا فواتير بعد'), findsOneWidget);
    // غير مربوط: لا ذكر للرفع ولا للمزامنة.
    expect(find.textContaining('بانتظار الرفع'), findsNothing);
    expect(find.byIcon(Icons.cloud_off_outlined), findsNothing);
    expect(find.text('البيع'), findsOneWidget);

    // الوضع الليلي
    ThemeController.instance.value = ThemeMode.dark;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      Theme.of(tester.element(find.text('البيع'))).brightness,
      Brightness.dark,
    );
    ThemeController.instance.value = ThemeMode.light;
    await tester.pump(const Duration(milliseconds: 400));
    await closeApp(tester);
  });

  testWidgets('خطأ كلمة المرور يظهر برسالة عربية', (tester) async {
    await start(tester);
    await tester.enterText(find.byType(TextField).at(0), 'a@ph.ps');
    await tester.enterText(find.byType(TextField).at(1), 'wrong');
    await tester.tap(find.widgetWithText(FilledButton, 'تسجيل الدخول'));
    await settle(tester);
    expect(
      find.text('البريد الإلكتروني أو كلمة المرور غير صحيحة'),
      findsOneWidget,
    );
    await closeApp(tester);
  });

  testWidgets('زر الرجوع من أي قسم يرجع للرئيسية، ولا يخرج من التطبيق', (
    tester,
  ) async {
    await tester.runAsync(signIn);
    await start(tester);
    for (final name in ['الأدوية', 'البيع', 'الإعدادات']) {
      await openSection(tester, name);
      expect(find.text('أهلًا أحمد'), findsNothing, reason: name);
      await tester.binding.handlePopRoute();
      await settle(tester);
      expect(find.text('أهلًا أحمد'), findsOneWidget, reason: name);
    }

    // الرجوع والقائمة مفتوحة يغلقها فقط، ولا يترك القسم.
    await openSection(tester, 'الأدوية');
    await tester.tap(find.byTooltip('كل الأقسام'));
    await settle(tester);
    expect(find.byType(Drawer), findsOneWidget);
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.byType(Drawer), findsNothing);
    expect(find.text('أهلًا أحمد'), findsNothing);
    await closeApp(tester);
  });

  testWidgets('التقارير: قائمة التقارير، تقرير بدون فترة، وتقرير اليوم', (
    tester,
  ) async {
    await tester.runAsync(signIn);
    await start(tester);
    await openSection(tester, 'التقارير');
    expect(find.text('فحص الأرباح والكميات'), findsOneWidget);

    // تقرير المخزون لا يحتاج فترة.
    await tester.tap(find.text('الكميات وقيمة المخزون الحالية'));
    await settle(tester);
    expect(find.text('قيمته بسعر البيع'), findsOneWidget);
    expect(find.text('هذا الشهر'), findsNothing);
    await tester.tap(find.text('مشاركة'));
    await settle(tester);
    expect(find.text('ملف PDF'), findsOneWidget);
    expect(find.text('ملف Excel'), findsOneWidget);
    expect(find.text('طباعة'), findsOneWidget);
    Navigator.of(tester.element(find.text('طباعة'))).pop();
    await settle(tester);
    await tester.tap(find.byType(BackButton));
    await settle(tester);

    // تقرير المبيعات يفتح على اليوم مباشرة، والفترة تُغيّر من فوق.
    await tester.tap(find.text('يومي أو شهري، حسب طريقة الدفع'));
    await settle(tester);
    expect(find.text('صافي المبيعات'), findsWidgets);
    expect(find.text('لا توجد فواتير في هذا اليوم.'), findsOneWidget);
    await tester.tap(find.text('هذا الشهر'));
    await settle(tester);
    expect(find.text('لا توجد فواتير في هذا اليوم.'), findsNothing);
    expect(tester.takeException(), isNull);
    await closeApp(tester);
  });

  testWidgets(
    'نقطة البيع: بحث، إضافة للسلة، بيع نقدي، وبيع PalPay بزر التأكيد',
    (tester) async {
      late String med;
      await tester.runAsync(() async {
        final ctx = await signIn();
        med = await MedicinesRepo(db).create(
          ctx,
          MedicineInput(
            tradeName: 'بنادول',
            barcode: '7290001',
            purchasePrice: Money.parse('7'),
            salePrice: Money.parse('12.50'),
          ),
        );
        await StockService(db).addOpeningStock(
          ctx,
          medicineId: med,
          batchNo: 'B1',
          expiryInput: '12/2099',
          qty: 10,
          unitCost: Money.parse('7'),
        );
      });
      await start(tester);
      await openSection(tester, 'البيع');
      expect(find.text('السلة فارغة'), findsOneWidget);

      // مسح الباركود (قارئ يعمل كلوحة مفاتيح: أرقام ثم Enter)
      Future<void> scan() async {
        await tester.enterText(find.byType(TextField).first, '7290001');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await settle(tester);
      }

      await scan();
      expect(find.text('بنادول'), findsOneWidget);
      expect(find.text('12.50 ₪'), findsWidgets);
      await tester.tap(find.byTooltip('أكثر'));
      await settle(tester);
      expect(find.text('25 ₪'), findsWidgets);

      await tester.tap(find.text('إتمام البيع'));
      await settle(tester, 20);
      expect(find.textContaining('تم البيع'), findsOneWidget);
      expect(find.text('السلة فارغة'), findsOneWidget);

      // بيع PalPay: لا يكتمل إلا بزر "وصلني الإشعار"
      await scan();
      await tester.tap(find.text('PalPay'));
      await settle(tester);
      await tester.tap(find.text('إتمام البيع'));
      await settle(tester);
      expect(find.text('وصلني الإشعار – إتمام الدفع'), findsOneWidget);
      // الاسم ورقم الجوال، وكلاهما اختياري.
      await tester.enterText(
        find.widgetWithText(TextField, 'رقم الجوال (اختياري)'),
        '0599123456',
      );
      await tester.tap(find.text('لم يصل بعد – رجوع'));
      await settle(tester);
      expect(find.text('بنادول'), findsOneWidget); // السلة ما زالت كما هي
      expect(find.text('0599123456'), findsOneWidget); // وما كُتب يبقى
      await tester.tap(find.text('إتمام البيع'));
      await settle(tester);
      await tester.tap(find.text('وصلني الإشعار – إتمام الدفع'));
      await settle(tester, 20);

      late List<Payment> pays;
      late int qty;
      await tester.runAsync(() async {
        pays = await db.select(db.payments).get();
        qty = await db.medicineQty(med);
      });
      expect(pays.map((p) => '${p.method}:${p.amount}'), [
        'cash:2500',
        'palpay:1250',
      ]);
      expect(pays.last.confirmedAt, isNotNull);
      expect(qty, 7);
      await closeApp(tester);
    },
  );

  testWidgets('الأدوية والمشتريات والموردون: تُفتح دون أخطاء تخطيط', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final ctx = await signIn();
      final med = await MedicinesRepo(db).create(
        ctx,
        MedicineInput(
          tradeName: 'أموكسيسيلين 500',
          scientificName: 'Amoxicillin',
          minStock: 20,
          purchasePrice: Money.parse('5'),
          salePrice: Money.parse('9'),
        ),
      );
      await StockService(db).addOpeningStock(
        ctx,
        medicineId: med,
        batchNo: 'A1',
        expiryInput: '01/2099',
        qty: 4,
        unitCost: Money.parse('5'),
      );
    });
    await start(tester);
    expect(find.text('أدوية كميتها قليلة: 1'), findsOneWidget);
    for (final section in ['الأدوية', 'المشتريات', 'الموردون']) {
      await openSection(tester, section);
      expect(find.widgetWithText(AppBar, section), findsOneWidget);
      expect(tester.takeException(), isNull, reason: section);
    }

    // صفحة الدواء
    await openSection(tester, 'الأدوية');
    expect(find.text('كمية قليلة'), findsOneWidget);
    await tester.tap(find.text('أموكسيسيلين 500'));
    await settle(tester);
    expect(find.textContaining('تشغيلة A1'), findsOneWidget);

    // فاتورة شراء جديدة ومورد جديد وسجل الفواتير
    await openSection(tester, 'المشتريات');
    await tester.tap(find.text('فاتورة شراء').last);
    await settle(tester);
    expect(find.text('فاتورة شراء جديدة'), findsOneWidget);
    expect(find.text('المورد *'), findsOneWidget);
    await openSection(tester, 'الموردون');
    await tester.tap(find.text('مورد جديد').last);
    await settle(tester);
    expect(find.text('اسم المورد *'), findsOneWidget);
    await openSection(tester, 'البيع');
    await tester.tap(find.text('فواتير البيع'));
    await settle(tester);
    expect(find.text('لا فواتير'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await closeApp(tester);
  });
}
