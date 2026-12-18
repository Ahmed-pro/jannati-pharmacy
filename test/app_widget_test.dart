import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pharmaflow/app.dart';
import 'package:pharmaflow/app_services.dart';
import 'package:pharmaflow/auth/auth_service.dart';
import 'package:pharmaflow/data/db/database.dart';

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
    for (var i = 0; i < 5; i++) {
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
    expect(find.text('إدارة الصيدلية'), findsOneWidget);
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
    expect(find.text('البيع'), findsOneWidget);
    // عملية تسجيل الدخول نفسها (سجل التدقيق) بانتظار المزامنة
    expect(find.text('عمليات بانتظار الرفع: 1'), findsOneWidget);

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

  testWidgets('قسم لم يُبنَ بعد يوضح مرحلته ولا يعرض وظائف شكلية', (
    tester,
  ) async {
    await tester.runAsync(() => auth.signIn('a@ph.ps', 'secret1'));
    await pump(tester);
    await settle(tester);
    await tester.tap(find.text('البيع'));
    await settle(tester);
    expect(
      find.text('هذا القسم يُبنى في المرحلة 2 من خطة التنفيذ.'),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1)); // تفريغ مؤقتات drift
  });
}
