import 'package:flutter_test/flutter_test.dart';
import 'package:pharmaflow/core/money.dart';

void main() {
  group('Money parsing', () {
    test('يقبل الصيغ الشائعة', () {
      expect(Money.parse('12').agorot, 1200);
      expect(Money.parse('12.5').agorot, 1250);
      expect(Money.parse('12.50').agorot, 1250);
      expect(Money.parse('0.05').agorot, 5);
      expect(Money.parse('.5').agorot, 50);
      expect(Money.parse('12.').agorot, 1200);
      expect(Money.parse('0.5').agorot, 50);
      expect(Money.parse('0,25').agorot, 25);
      expect(Money.parse('0.125').agorot, 13);
      expect(Money.parse('0.999').agorot, 100);
      expect(Money.parse('٠٫٠٧').agorot, 7);
      expect(Money.parse(' 1٬234.99 ₪ ').agorot, 123499);
    });

    test('يقبل الأرقام العربية والفاصلة العربية', () {
      expect(Money.parse('١٢٫٥٠').agorot, 1250);
      expect(Money.parse('۱۰').agorot, 1000);
      expect(Money.parse('3,75').agorot, 375);
    });

    test('يرفض المدخلات غير الصالحة', () {
      for (final bad in ['', 'abc', '1.234', '1..2', '-5', '1e3', '.']) {
        expect(Money.tryParse(bad), isNull, reason: bad);
      }
      expect(Money.tryParse('-5', allowNegative: true)?.agorot, -500);
    });
  });

  group('Money arithmetic (بدون كسور عشرية)', () {
    test('0.1 + 0.2 = 0.3 بالضبط', () {
      expect(Money.parse('0.1') + Money.parse('0.2'), Money.parse('0.3'));
    });

    test('جمع 10000 بند × 0.01 = 100.00 بالضبط', () {
      var total = const Money.zero();
      for (var i = 0; i < 10000; i++) {
        total += Money.parse('0.01');
      }
      expect(total, Money.shekels(100));
    });

    test('الضرب في الكمية', () {
      expect(Money.parse('3.33').times(3).agorot, 999);
    });

    test('النسبة المئوية مع تقريب نصف الأغورة لأعلى', () {
      expect(Money.parse('10.00').percentBp(1000).agorot, 100); // 10%
      expect(Money(5).percentBp(1000).agorot, 1); // 0.5 → 1
      expect(Money(4).percentBp(1000).agorot, 0); // 0.4 → 0
      expect(Money(-5).percentBp(1000).agorot, -1);
      expect(Money(333).percentBp(5000).agorot, 167); // 166.5 → 167
    });

    test('التنسيق', () {
      expect(Money(123456789).format(), '1,234,567.89 ₪');
      expect(Money(5).format(), '0.05 ₪');
      expect(Money(-1250).toPlainString(), '-12.50');
    });
  });
}
