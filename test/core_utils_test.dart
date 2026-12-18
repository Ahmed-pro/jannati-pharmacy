import 'package:flutter_test/flutter_test.dart';
import 'package:pharmaflow/core/dates.dart';
import 'package:pharmaflow/core/money.dart';
import 'package:pharmaflow/data/repo/cart.dart';
import 'package:pharmaflow/data/repo/medicines_repo.dart';
import 'package:pharmaflow/data/repo/sales_service.dart';

BatchStock b(String id, String exp, int qty, {int created = 0}) => BatchStock(
  batchId: id,
  medicineId: 'm',
  batchNo: id,
  expiryDate: exp,
  unitCost: Money(100),
  qty: qty,
  createdAt: created,
);

void main() {
  group('قراءة تاريخ الصلاحية', () {
    test('الصيغ المقبولة', () {
      expect(parseExpiry('03/2027'), '2027-03-31');
      expect(parseExpiry('2/28'), '2028-02-29'); // سنة كبيسة
      expect(parseExpiry('2/2027'), '2027-02-28');
      expect(parseExpiry('15/03/2027'), '2027-03-15');
      expect(parseExpiry('2027-03-15'), '2027-03-15');
      expect(parseExpiry('٠٣/٢٠٢٧'), '2027-03-31');
      expect(parseExpiry('03-2027'), '2027-03-31');
    });
    test('المرفوضة', () {
      for (final bad in [
        '',
        '13/2027',
        '31/02/2027',
        'abc',
        '2027',
        '00/2027',
      ]) {
        expect(parseExpiry(bad), isNull, reason: bad);
      }
    });
  });

  group('FEFO', () {
    const today = '2026-12-18';
    test('الأقرب انتهاءً أولًا، والمنتهي مستبعد', () {
      final a = allocateFefo(
        [
          b('late', '2028-01-31', 10),
          b('expired', '2026-12-17', 50),
          b('soon', '2027-01-31', 3),
          b('today', '2026-12-18', 2),
        ],
        6,
        today,
      );
      expect(a.map((x) => '${x.batch.batchId}:${x.qty}'), [
        'today:2',
        'soon:3',
        'late:1',
      ]);
    });
    test('نفس التاريخ: الأقدم إدخالًا أولًا', () {
      final a = allocateFefo(
        [
          b('new', '2027-01-31', 5, created: 2),
          b('old', '2027-01-31', 5, created: 1),
        ],
        7,
        today,
      );
      expect(a.map((x) => '${x.batch.batchId}:${x.qty}'), ['old:5', 'new:2']);
    });
    test('كمية غير كافية', () {
      expect(
        () => allocateFefo([b('x', '2027-01-31', 2)], 3, today),
        throwsStateError,
      );
      expect(
        () => allocateFefo([b('x', '2020-01-31', 99)], 1, today),
        throwsStateError,
      );
    });
  });

  group('السلة', () {
    test('الإجماليات والخصم ضمن الأصناف المسموحة فقط', () {
      final c = Cart();
      expect(
        c.add(
          medicineId: 'a',
          name: 'A',
          unitPrice: Money.parse('12.50'),
          allowDiscount: true,
          available: 5,
          qty: 2,
        ),
        isTrue,
      );
      expect(
        c.add(
          medicineId: 'b',
          name: 'B',
          unitPrice: Money.parse('7.25'),
          allowDiscount: false,
          available: 5,
        ),
        isTrue,
      );
      expect(c.subtotal, Money.parse('32.25'));
      expect(c.discountable, Money.parse('25'));
      expect(c.setDiscount(Money.parse('25.01')), isFalse);
      expect(c.setDiscount(Money.parse('5')), isTrue);
      expect(c.total, Money.parse('27.25'));
      // تقليل الكمية يجعل الخصم أكبر من المسموح ⇒ يُلغى الخصم
      c.setQty('a', 0);
      expect(c.discount, const Money.zero());
      expect(c.total, Money.parse('7.25'));
    });
    test('لا تتجاوز الكمية المتوفرة', () {
      final c = Cart();
      c.add(
        medicineId: 'a',
        name: 'A',
        unitPrice: Money(100),
        allowDiscount: true,
        available: 2,
      );
      c.add(
        medicineId: 'a',
        name: 'A',
        unitPrice: Money(100),
        allowDiscount: true,
        available: 2,
      );
      expect(
        c.add(
          medicineId: 'a',
          name: 'A',
          unitPrice: Money(100),
          allowDiscount: true,
          available: 2,
        ),
        isFalse,
      );
      expect(c.setQty('a', 3), isFalse);
      expect(c.itemCount, 2);
    });
    test('إعادة التهيئة تعطي معرّف فاتورة جديد', () {
      final c = Cart();
      final id = c.id;
      c.reset();
      expect(c.id, isNot(id));
    });
  });
}
