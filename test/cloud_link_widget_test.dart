import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pharmaflow/app.dart';
import 'package:pharmaflow/app_services.dart';
import 'package:pharmaflow/auth/auth_service.dart';
import 'package:pharmaflow/auth/local_auth_gateway.dart';
import 'package:pharmaflow/cloud/cloud_link.dart';
import 'package:pharmaflow/data/db/database.dart';

import 'fake_cloud.dart';
import 'helpers.dart';
import 'widget_helpers.dart';

void main() {
  setUpAll(loadAppFonts);
  late AppDatabase db;
  setUp(() => db = memoryDb());
  tearDown(() => db.close());

  testWidgets('المالك يربط الجهاز الأول من الإعدادات', (tester) async {
    phoneView(tester);
    final server = FakeCloudServer();
    late AppServices s;
    var restarted = false;
    await tester.runAsync(() async {
      final gw = LocalAuthGateway(db);
      await gw.init();
      await gw.createOwner(name: 'أحمد', email: 'ahmad', password: 'secret1');
      final auth = AuthService(db, gw);
      await auth.signIn('ahmad', 'secret1');
      final link = CloudLink(
        db: db,
        backend: FakeCloudBackend(server),
        gateway: gw,
        auth: auth,
      );
      s = AppServices(
        db: db,
        auth: auth,
        syncRunner: null,
        localGateway: gw,
        cloud: link,
        restart: () async => restarted = true,
      );
    });
    await tester.pumpWidget(PharmaApp(services: s));
    await settle(tester);
    await openSection(tester, 'الإعدادات');
    await press(tester, find.text('ربط الأجهزة'));
    await tester.enterText(find.byType(TextField).at(0), 'ph@x.ps');
    await tester.enterText(find.byType(TextField).at(1), 'secret1');
    await tester.tap(find.text('ربط هذا الجهاز'));
    await settle(tester, 20);
    expect(find.text('هذا أول جهاز في الصيدلية'), findsOneWidget);
    expect(server.accounts, isEmpty);
    await tester.tap(find.widgetWithText(FilledButton, 'ربط'));
    await settle(tester, 20);
    expect(tester.takeException(), isNull);
    expect(restarted, isTrue);
    expect(s.cloud!.isLinked, isTrue);
    expect(server.accounts.values.single, contains('ahmad'));
    await closeApp(tester);
  });
}
