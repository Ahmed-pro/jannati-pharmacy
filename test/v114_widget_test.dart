import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pharmaflow/app.dart';
import 'package:pharmaflow/app_services.dart';
import 'package:pharmaflow/auth/auth_service.dart';
import 'package:pharmaflow/data/db/database.dart';
import 'package:pharmaflow/data/demo/demo_data.dart';

import 'fake_auth.dart';
import 'helpers.dart';

void main() {
  testWidgets('تقرير المخزون بتاريخ من شاشة التقارير', (tester) async {
    for (final (family, files) in [
      ('Tajawal', ['Regular', 'Medium', 'Bold']),
    ]) {
      final loader = FontLoader(family);
      for (final w in files) {
        loader.addFont(rootBundle.load('assets/fonts/Tajawal-$w.ttf'));
      }
      await loader.load();
    }
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.755;
    addTearDown(tester.view.reset);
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
    Future<void> go() async {
      for (var i = 0; i < 12; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 200));
      }
    }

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
    await go();
    await tester.tap(find.byIcon(Icons.menu));
    await go();
    await tester.tap(find.text('التقارير').last);
    await go();
    await tester.scrollUntilVisible(find.text('المخزون بتاريخ'), 200);
    await tester.tap(find.text('المخزون بتاريخ'));
    await go();
    await shot('v114-pick');
    await tester.tap(find.text('أول ما رفعت الأدوية'));
    await go();
    expect(find.text('أول كمية'), findsOneWidget);
    await shot('v114-first');
    await tester.tap(find.byType(BackButton));
    await go();
    await tester.tap(find.text('المخزون بتاريخ'));
    await go();
    await tester.tap(find.text('يوم محدد…'));
    await go();
    await tester.tap(find.byType(TextButton).last);
    await go();
    expect(find.text('الكمية وقتها'), findsOneWidget);
    await shot('v114-day');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}
