import 'package:flutter/foundation.dart';

import '../../core/ids.dart';
import '../../core/money.dart';

class CartLine {
  CartLine({
    required this.medicineId,
    required this.name,
    required this.unitPrice,
    required this.qty,
    required this.allowDiscount,
    required this.available,
  });

  final String medicineId;
  final String name;

  /// السعر وقت الإضافة للسلة (ما يراه الزبون).
  final Money unitPrice;
  int qty;
  final bool allowDiscount;

  /// الكمية الصالحة للبيع وقت الإضافة (للتنبيه المبكر فقط؛ التحقق النهائي عند الحفظ).
  final int available;

  Money get total => unitPrice.times(qty);
}

/// سلة البيع. لها معرّف فاتورة محجوز من لحظة إنشائها، فإتمام البيع مرتين
/// لنفس السلة لا يُنشئ فاتورتين.
class Cart extends ChangeNotifier {
  Cart() : _id = newId();

  String _id;
  String get id => _id;

  final List<CartLine> _lines = [];
  List<CartLine> get lines => List.unmodifiable(_lines);

  Money _discount = const Money.zero();
  Money get discount => _discount;

  String? customerId;
  String? customerName;

  bool get isEmpty => _lines.isEmpty;
  int get itemCount => _lines.fold(0, (s, l) => s + l.qty);

  Money get subtotal => _lines.fold(const Money.zero(), (s, l) => s + l.total);

  /// مجموع الأصناف التي تسمح بالخصم (الحد الأقصى للخصم).
  Money get discountable => _lines
      .where((l) => l.allowDiscount)
      .fold(const Money.zero(), (s, l) => s + l.total);

  Money get total => subtotal - _discount;

  /// يضيف صنفًا أو يزيد كميته. يعيد false إذا تجاوزت الكمية المتوفرة.
  bool add({
    required String medicineId,
    required String name,
    required Money unitPrice,
    required bool allowDiscount,
    required int available,
    int qty = 1,
  }) {
    final existing = _lines
        .where((l) => l.medicineId == medicineId)
        .firstOrNull;
    final newQty = (existing?.qty ?? 0) + qty;
    if (newQty > available) return false;
    if (existing != null) {
      existing.qty = newQty;
    } else {
      _lines.add(
        CartLine(
          medicineId: medicineId,
          name: name,
          unitPrice: unitPrice,
          qty: qty,
          allowDiscount: allowDiscount,
          available: available,
        ),
      );
    }
    _clampDiscount();
    notifyListeners();
    return true;
  }

  bool setQty(String medicineId, int qty) {
    final l = _lines.firstWhere((l) => l.medicineId == medicineId);
    if (qty <= 0) {
      _lines.remove(l);
    } else {
      if (qty > l.available) return false;
      l.qty = qty;
    }
    _clampDiscount();
    notifyListeners();
    return true;
  }

  void remove(String medicineId) {
    _lines.removeWhere((l) => l.medicineId == medicineId);
    _clampDiscount();
    notifyListeners();
  }

  /// يعيد false إذا كان الخصم أكبر من المسموح.
  bool setDiscount(Money d) {
    if (d.isNegative || d > discountable) return false;
    _discount = d;
    notifyListeners();
    return true;
  }

  void setCustomer(String? id, String? name) {
    customerId = id;
    customerName = name;
    notifyListeners();
  }

  void _clampDiscount() {
    if (_discount > discountable) _discount = const Money.zero();
  }

  /// بعد إتمام البيع: سلة جديدة بمعرّف جديد.
  void reset() {
    _id = newId();
    _lines.clear();
    _discount = const Money.zero();
    customerId = null;
    customerName = null;
    notifyListeners();
  }
}
