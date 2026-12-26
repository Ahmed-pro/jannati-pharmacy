import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pharmaflow/app.dart';
import 'package:pharmaflow/app_services.dart';
import 'package:pharmaflow/auth/auth_service.dart';
import 'package:pharmaflow/auth/local_auth_gateway.dart';
import 'package:pharmaflow/data/backup/backup_service.dart';
import 'package:pharmaflow/data/db/database.dart';

import 'helpers.dart';

void main() {
  late AppDatabase db;
  setUp(() => db = memoryDb());
  tearDown(() => db.close());

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump();
    }
  }

  testWidgets('النسخة المحلية: إعداد أول مرة ثم الدخول للرئيسية', (
    tester,
  ) async {
    // شاشة بحجم جوال (392×872).
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.755;
    addTearDown(tester.view.reset);
    late LocalAuthGateway gw;
    var restarted = false;
    await tester.runAsync(() async {
      gw = LocalAuthGateway(db);
      await gw.init();
    });
    await tester.pumpWidget(
      PharmaApp(
        services: AppServices(
          db: db,
          auth: AuthService(db, gw),
          syncRunner: null,
          localGateway: gw,
          backups: BackupService(backupsDir: Directory('unused')),
          dbFile: File('unused'),
          restart: () async => restarted = true,
        ),
      ),
    );
    await settle(tester);
    expect(find.text('إعداد أول مرة'), findsOneWidget);
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'أحمد');
    await tester.enterText(fields.at(1), 'a@ph.ps');
    await tester.enterText(fields.at(2), 'secret1');
    await tester.enterText(fields.at(3), 'secret1');
    // البيانات التجريبية لا تُضاف إلا لمن يختارها.
    final demo = find.widgetWithText(CheckboxListTile, 'ابدأ ببيانات تجريبية');
    expect(tester.widget<CheckboxListTile>(demo).value, isFalse);
    await tester.tap(demo);
    await tester.pump();
    await tester.tap(find.text('إنشاء الحساب والدخول'));
    for (var i = 0; i < 5; i++) {
      await settle(tester);
    }
    expect(find.text('أهلًا أحمد'), findsOneWidget);
    expect(find.textContaining('البيانات على هذا الجهاز فقط'), findsOneWidget);
    final n = await tester.runAsync(
      () async => (await db.select(db.medicines).get()).length,
    );
    expect(n, 20);

    // زر التحميل في الإعدادات يختفي لأن القاعدة لم تعد فارغة.
    await tester.tap(find.byIcon(Icons.menu));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(
      find.descendant(
        of: find.byType(Drawer),
        matching: find.text('الإعدادات'),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(find.text('تحميل بيانات تجريبية'), findsNothing);

    // المسح يحتاج كتابة الكلمة؛ غيرها لا يمسح شيئًا.
    await tester.scrollUntilVisible(
      find.text('مسح كل البيانات'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pump();
    await tester.tap(find.text('مسح كل البيانات'));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('متابعة'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.enterText(find.byType(TextField).last, 'نعم');
    await tester.tap(find.text('مسح نهائي'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('لم يُمسح شيء'), findsOneWidget);
    expect(restarted, isFalse);
    await tester.pump(const Duration(seconds: 5));

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}
