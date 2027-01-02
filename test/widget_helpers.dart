// مساعدات مشتركة لاختبارات الشاشات.
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// خطوط التطبيق كما هي في pubspec.yaml، ليُقاس النص بعرضه الحقيقي.
Future<void> loadAppFonts() async {
  final manifest =
      jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
  for (final f in manifest.cast<Map<String, dynamic>>()) {
    final loader = FontLoader(f['family'] as String);
    for (final a in (f['fonts'] as List).cast<Map<String, dynamic>>()) {
      loader.addFont(rootBundle.load(a['asset'] as String));
    }
    await loader.load();
  }
}

/// شاشة بحجم جوال (392×872).
void phoneView(WidgetTester tester) {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.755;
  addTearDown(tester.view.reset);
}

/// وقت حقيقي لقاعدة البيانات، ثم الإطارات والحركات.
Future<void> settle(WidgetTester tester, [int rounds = 10]) async {
  await tester.pump();
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// يضغط نصًا أو زرًا، ويمرّر إليه أولًا إن كان خارج الشاشة.
Future<void> press(WidgetTester tester, Finder f) async {
  if (f.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      f,
      200,
      scrollable: find.byType(Scrollable).last,
    );
  } else if (Scrollable.maybeOf(tester.element(f)) != null) {
    await Scrollable.ensureVisible(tester.element(f), alignment: .5);
  }
  await settle(tester, 2);
  await tester.tap(f);
  await settle(tester);
}

/// يفتح قسمًا كما يفتحه المستخدم: من الشريط السفلي، أو من «الأقسام» في
/// الرئيسية.
Future<void> openSection(WidgetTester tester, String name) async {
  tester
      .state<NavigatorState>(find.byType(Navigator).first)
      .popUntil((r) => r.isFirst);
  await settle(tester);
  // قسم فُتح من الرئيسية يرجع إليها بزره.
  if (find.byType(BackButton).evaluate().isNotEmpty) {
    await tester.tap(find.byType(BackButton));
    await settle(tester);
  }
  if (const ['الأدوية', 'البيع', 'الزبائن', 'الصندوق'].contains(name)) {
    await tester.tap(find.text(name).last);
    await settle(tester);
    return;
  }
  await tester.tap(find.text('الرئيسية').last);
  await settle(tester);
  if (name == 'الرئيسية') return;
  await tester.scrollUntilVisible(
    find.text(name),
    200,
    scrollable: find.byType(Scrollable).first,
  );
  await settle(tester, 2);
  await tester.tap(find.text(name));
  await settle(tester);
}

/// يغلق التطبيق ويفرّغ مؤقتات drift.
Future<void> closeApp(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 1));
}
