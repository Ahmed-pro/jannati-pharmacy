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
import 'widget_helpers.dart';

void main() {
  setUpAll(loadAppFonts);
  late AppDatabase db;
  setUp(() => db = memoryDb());
  tearDown(() => db.close());

  testWidgets('النسخة المحلية: إعداد أول مرة ثم الدخول للرئيسية', (
    tester,
  ) async {
    phoneView(tester);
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
    await settle(tester, 60);
    expect(find.text('أحمد، مالك'), findsOneWidget);
    final n = await tester.runAsync(
      () async => (await db.select(db.medicines).get()).length,
    );
    expect(n, 20);

    // زر التحميل في الإعدادات يختفي لأن القاعدة لم تعد فارغة.
    await openSection(tester, 'الإعدادات');
    expect(find.text('تحميل بيانات تجريبية'), findsNothing);

    // المسح يحتاج كتابة الكلمة؛ غيرها لا يمسح شيئًا.
    await press(tester, find.text('مسح كل البيانات'));
    await tester.tap(find.text('متابعة'));
    await settle(tester);
    await tester.enterText(find.byType(TextField).last, 'نعم');
    await tester.tap(find.text('مسح نهائي'));
    await settle(tester);
    expect(find.textContaining('لم يُمسح شيء'), findsOneWidget);
    expect(restarted, isFalse);
    await closeApp(tester);
  });
}
