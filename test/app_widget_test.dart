import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pharmaflow/app.dart';
import 'package:pharmaflow/ui/theme.dart';
import 'package:pharmaflow/app_services.dart';
import 'package:pharmaflow/auth/auth_service.dart';
import 'package:pharmaflow/core/money.dart';
import 'package:pharmaflow/core/session.dart';
import 'package:pharmaflow/data/db/database.dart';
import 'package:pharmaflow/data/repo/medicines_repo.dart';
import 'package:pharmaflow/data/repo/stock_service.dart';

import 'fake_auth.dart';
import 'helpers.dart';

void main() {
  late AppDatabase db;
  late FakeAuthGateway gw;
  late AuthService auth;

  setUp(() {
    db = memoryDb();
    gw = FakeAuthGateway()..addAccount('a@ph.ps', 'secret1');
    auth = AuthService(db, gw);
  });
  tearDown(() => db.close());

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
  }

  Future<void> pump(WidgetTester tester) async {
    await tester.pumpWidget(
      PharmaApp(
        services: AppServices(db: db, auth: auth, syncRunner: null),
      ),
    );
    await settle(tester);
  }

  testWidgets('الواجهة عربية واتجاهها RTL، وتسجيل الدخول يفتح الرئيسية', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('صيدلية جنتي'), findsOneWidget);
    final dir = Directionality.of(
      tester.element(find.text('تسجيل الدخول').last),
    );
    expect(dir, TextDirection.rtl);

    await tester.enterText(find.byType(TextField).at(0), 'a@ph.ps');
    await tester.enterText(find.byType(TextField).at(1), 'secret1');
    await tester.tap(find.widgetWithText(FilledButton, 'تسجيل الدخول'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await settle(tester);

    expect(find.text('أهلًا أحمد'), findsOneWidget);
    // غير مربوط: لا يظهر عدد عمليات رفع.
    expect(find.textContaining('عمليات بانتظار الرفع'), findsNothing);
    expect(find.byIcon(Icons.cloud_off_outlined), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('البيع'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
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

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1)); // تفريغ مؤقتات drift
  });

  testWidgets('خطأ كلمة المرور يظهر برسالة عربية', (tester) async {
    await pump(tester);
    await tester.enterText(find.byType(TextField).at(0), 'a@ph.ps');
    await tester.enterText(find.byType(TextField).at(1), 'wrong');
    await tester.tap(find.widgetWithText(FilledButton, 'تسجيل الدخول'));
    await settle(tester);
    expect(
      find.text('البريد الإلكتروني أو كلمة المرور غير صحيحة'),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1)); // تفريغ مؤقتات drift
  });

  testWidgets('التقارير: قائمة التقارير، تقرير بدون فترة، وتقرير اليوم', (
    tester,
  ) async {
    await tester.runAsync(() => auth.signIn('a@ph.ps', 'secret1'));
    await pump(tester);
    await settle(tester);
    await tester.scrollUntilVisible(
      find.text('التقارير'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    await tester.tap(find.text('التقارير'));
    await settle(tester);
    expect(find.text('فحص الأرباح والمخزون'), findsOneWidget);

    // تقرير المخزون لا يحتاج فترة.
    await tester.tap(find.text('المخزون'));
    await settle(tester);
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(find.text('تكلفة المخزون الصالح'), findsOneWidget);
    expect(find.byTooltip('مشاركة PDF'), findsOneWidget);
    expect(find.byTooltip('طباعة'), findsOneWidget);
    Navigator.of(tester.element(find.text('تكلفة المخزون الصالح'))).pop();
    await settle(tester);
    await tester.pump(const Duration(seconds: 1));

    // تقرير المبيعات يسأل عن الفترة.
    await tester.tap(find.text('المبيعات').last);
    await settle(tester);
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('اليوم'));
    await settle(tester);
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(find.text('صافي المبيعات'), findsOneWidget);
    expect(find.text('لا توجد فواتير في هذا اليوم.'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1)); // تفريغ مؤقتات drift
  });

  testWidgets(
    'نقطة البيع: بحث، إضافة للسلة، بيع نقدي، وبيع PalPay بزر التأكيد',
    (tester) async {
      late String med;
      await tester.runAsync(() async {
        final u = await auth.signIn('a@ph.ps', 'secret1');
        final ctx = SessionContext(
          userId: u.id,
          deviceId: await db.deviceId(),
          role: u.role,
        );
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
      await pump(tester);
      await tester.tap(find.text('بيع جديد'));
      await settle(tester);

      // مسح الباركود (قارئ يعمل كلوحة مفاتيح: أرقام ثم Enter)
      await tester.enterText(find.byType(TextField).first, '7290001');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await settle(tester);
      expect(find.text('بنادول'), findsOneWidget);
      expect(find.text('12.50 ₪ × 1 = 12.50 ₪'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.add_circle_outline));
      await settle(tester);
      expect(find.text('25.00 ₪'), findsWidgets);

      await tester.tap(find.text('إتمام البيع'));
      await settle(tester);
      await settle(tester);
      expect(find.textContaining('تم البيع – فاتورة رقم'), findsOneWidget);
      expect(
        find.text('السلة فارغة\nابحث عن دواء أو امسح الباركود'),
        findsOneWidget,
      );

      // بيع PalPay: لا يكتمل إلا بزر "وصلني الإشعار"
      await tester.enterText(find.byType(TextField).first, '7290001');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await settle(tester);
      await tester.tap(find.text('PalPay'));
      await settle(tester);
      // نافذة صغيرة: الاسم ورقم الجوال، وكلاهما اختياري.
      await tester.enterText(
        find.widgetWithText(TextField, 'رقم الجوال (اختياري)'),
        '0599123456',
      );
      await tester.tap(find.text('تم'));
      await settle(tester);
      expect(find.text('0599123456'), findsOneWidget);
      await tester.tap(find.text('إتمام البيع'));
      await settle(tester);
      expect(find.text('وصلني الإشعار – إتمام الدفع'), findsOneWidget);
      await tester.tap(find.text('لم يصل بعد – رجوع'));
      await settle(tester);
      expect(find.text('بنادول'), findsOneWidget); // السلة ما زالت كما هي
      await tester.tap(find.text('إتمام البيع'));
      await settle(tester);
      await tester.tap(find.text('وصلني الإشعار – إتمام الدفع'));
      await settle(tester);
      await settle(tester);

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

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    },
  );

  testWidgets('شاشات المرحلة الثانية تُفتح دون أخطاء تخطيط', (tester) async {
    await tester.runAsync(() async {
      final u = await auth.signIn('a@ph.ps', 'secret1');
      final ctx = SessionContext(
        userId: u.id,
        deviceId: await db.deviceId(),
        role: u.role,
      );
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
        expiryInput: '01/2027',
        qty: 4,
        unitCost: Money.parse('5'),
      );
    });
    await pump(tester);
    for (final section in ['الأدوية والمخزون', 'المشتريات', 'الموردون']) {
      await tester.tap(find.byIcon(Icons.menu));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(
        find.descendant(of: find.byType(Drawer), matching: find.text(section)),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await settle(tester);
      expect(find.byType(Drawer), findsNothing);
      expect(find.widgetWithText(AppBar, section), findsOneWidget);
    }
    // تفاصيل صنف
    await tester.tap(find.byIcon(Icons.menu));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(
      find.descendant(
        of: find.byType(Drawer),
        matching: find.text('الأدوية والمخزون'),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(find.text('نقص'), findsOneWidget);
    await tester.tap(find.text('أموكسيسيلين 500'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    await settle(tester);
    expect(find.textContaining('تشغيلة A1'), findsOneWidget);

    Future<void> go() async {
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await settle(tester);
    }

    Future<void> openSection(String name) async {
      await tester.tap(find.byIcon(Icons.menu));
      await go();
      await tester.tap(
        find.descendant(of: find.byType(Drawer), matching: find.text(name)),
      );
      await go();
    }

    // الرجوع ثم فتح نموذج فاتورة شراء ومورد جديد وسجل الفواتير
    await tester.tap(find.byType(BackButton));
    await go();
    await openSection('المشتريات');
    await tester.tap(find.text('فاتورة شراء'));
    await go();
    expect(find.text('فاتورة شراء جديدة'), findsOneWidget);
    expect(find.text('المورد *'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await go();
    await openSection('الموردون');
    await tester.tap(find.text('مورد جديد'));
    await go();
    expect(find.text('اسم المورد *'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await go();
    await openSection('البيع');
    await tester.tap(find.byIcon(Icons.receipt_long_outlined));
    await go();
    expect(find.text('لا توجد فواتير'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}
