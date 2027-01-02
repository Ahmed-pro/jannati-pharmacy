import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pharmaflow/ui/guide.dart';
import 'package:pharmaflow/ui/sections.dart';

void main() {
  test('كل قسم مشروح في الدليل مرة واحدة', () {
    final explained = [for (final p in guidePages) ?p.section];
    expect(explained.toSet(), Section.values.toSet());
    expect(explained, hasLength(Section.values.length));
  });

  /// زر تغيّر اسمه يبقى في الدليل باسمه القديم فيضيع من يبحث عنه.
  test('أسماء الأزرار في الدليل هي المكتوبة في الشاشات', () {
    final code = [
      for (final f in Directory('lib').listSync(recursive: true))
        if (f is File &&
            f.path.endsWith('.dart') &&
            !f.path.endsWith('guide.dart'))
          f.readAsStringSync(),
    ].join('\n');
    final texts = [
      for (final s in [...guideStart, ...guideGeneral]) s.$2,
      for (final p in guidePages)
        for (final t in p.tasks) t.$2,
    ];
    final names = {
      for (final t in texts)
        for (final m in RegExp('«([^»]+)»').allMatches(t)) m[1]!,
    };
    expect(names, isNotEmpty);
    expect([
      for (final n in names)
        if (!code.contains("'$n'")) n,
    ], isEmpty);
  });
}
