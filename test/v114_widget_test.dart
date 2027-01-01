import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pharmaflow/app.dart';
import 'package:pharmaflow/app_services.dart';
import 'package:pharmaflow/auth/auth_service.dart';
import 'package:pharmaflow/data/db/database.dart';
import 'package:pharmaflow/data/demo/demo_data.dart';

import 'fake_auth.dart';
import 'helpers.dart';
import 'widget_helpers.dart';

void main() {
  setUpAll(loadAppFonts);
  testWidgets('تقرير المخزون بتاريخ من شاشة التقارير', (tester) async {
    phoneView(tester);
    final AppDatabase db = memoryDb();
    addTearDown(db.close);
    final auth = AuthService(
      db,
      FakeAuthGateway()..addAccount('a@ph.ps', 'secret1'),
    );
    await tester.runAsync(() async {
      final user = await auth.signIn('a@ph.ps', 'secret1');
      await loadDemoData(db, await auth.sessionFor(user));
    });
    final shots = Platform.environment['SHOTS'];
    Future<void> shot(String n) async {
      expect(tester.takeException(), isNull);
      if (shots != null) {
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('$shots/$n.png'),
        );
      }
    }

    await tester.pumpWidget(
      PharmaApp(
        services: AppServices(db: db, auth: auth, syncRunner: null),
      ),
    );
    await settle(tester);
    await openSection(tester, 'التقارير');
    await press(tester, find.text('المخزون بتاريخ'));
    // يفتح على أول كمية مسجلة لكل دواء.
    final firstQty = find.textContaining(RegExp(r'أول كمية \d'));
    expect(firstQty, findsWidgets);
    await shot('v114-first');
    await tester.tap(find.text('يوم محدد'));
    await settle(tester);
    expect(find.text('الكمية في نهاية يوم'), findsOneWidget);
    expect(firstQty, findsNothing);
    // أمس لم يكن شيء قد رُفع بعد، فالفرق كله زيادة.
    expect(find.textContaining('زاد'), findsWidgets);
    await shot('v114-day');
    await closeApp(tester);
  });
}
