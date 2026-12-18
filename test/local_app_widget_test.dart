import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pharmaflow/app.dart';
import 'package:pharmaflow/app_services.dart';
import 'package:pharmaflow/auth/auth_service.dart';
import 'package:pharmaflow/auth/local_auth_gateway.dart';
import 'package:pharmaflow/data/db/database.dart';

import 'helpers.dart';

void main() {
  late AppDatabase db;
  setUp(() => db = memoryDb());
  tearDown(() => db.close());

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pump();
    }
  }

  testWidgets('النسخة المحلية: إعداد أول مرة ثم الدخول للرئيسية', (tester) async {
    late LocalAuthGateway gw;
    await tester.runAsync(() async {
      gw = LocalAuthGateway(db);
      await gw.init();
    });
    await tester.pumpWidget(PharmaApp(
        services: AppServices(
            db: db,
            auth: AuthService(db, gw),
            syncRunner: null,
            localGateway: gw)));
    await settle(tester);
    expect(find.text('إعداد أول مرة'), findsOneWidget);
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'أحمد');
    await tester.enterText(fields.at(1), 'a@ph.ps');
    await tester.enterText(fields.at(2), 'secret1');
    await tester.enterText(fields.at(3), 'secret1');
    await tester.tap(find.text('إنشاء الحساب والدخول'));
    await settle(tester);
    await settle(tester);
    expect(find.text('أهلًا أحمد'), findsOneWidget);
    expect(find.textContaining('نسخة محلية للتجربة'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}
