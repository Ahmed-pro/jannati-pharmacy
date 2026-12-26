import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pharmaflow/data/backup/backup_service.dart';
import 'package:pharmaflow/ui/screens/backup_screen.dart';
import 'package:pharmaflow/ui/theme.dart';

void main() {
  setUpAll(() async {
    final font = FontLoader('Tajawal')
      ..addFont(rootBundle.load('assets/fonts/Tajawal-Regular.ttf'));
    await font.load();
  });

  testWidgets('رفع نسخة: التحديث افتراضي، والاستبدال باختيار صريح', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.755;
    addTearDown(tester.view.reset);
    RestoreMode? chosen;
    final info = BackupInfo(
      file: File('x'),
      createdAt: 1700000000000,
      schemaVersion: 5,
      sha256: '',
      size: 0,
      counts: const {
        'medicines': 439,
        'sales_invoices': 12,
        'purchase_invoices': 3,
      },
      label: '',
    );
    Future<void> open(RestoreMode initial) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(Brightness.light),
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: Builder(
              builder: (context) => TextButton(
                onPressed: () async => chosen = await showDialog<RestoreMode>(
                  context: context,
                  builder: (_) => Directionality(
                    textDirection: TextDirection.rtl,
                    child: RestoreDialog(info: info, initial: initial),
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    await open(RestoreMode.update);
    expect(tester.takeException(), isNull);
    if (Platform.environment['SHOTS'] case final dir?) {
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('$dir/restore.png'),
      );
    }
    await tester.tap(find.widgetWithText(FilledButton, 'تحديث'));
    await tester.pumpAndSettle();
    expect(chosen, RestoreMode.update);

    await open(RestoreMode.update);
    await tester.tap(find.text('استبدال بياناتي بالكامل'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'استبدال'));
    await tester.pumpAndSettle();
    expect(chosen, RestoreMode.replace);

    await open(RestoreMode.replace);
    await tester.tap(find.text('إلغاء'));
    await tester.pumpAndSettle();
    expect(chosen, isNull);
  });
}
