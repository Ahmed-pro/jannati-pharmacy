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
    this.unit,
    this.factor = 1,
  });

  /// الوحدة الأساسية مفتاحها معرّف الصنف؛ كل وحدة أكبر لها سطر مستقل.
  static String keyOf(String medicineId, String? unit, int factor) =>
      factor == 1 ? medicineId : '$medicineId|$unit|$factor';

  String get key => keyOf(medicineId, unit, factor);

  final String medicineId;

  /// وحدة البيع (حبة، شريط، علبة) وكم تساوي من الوحدة الأساسية.
  final String? unit;
  final int factor;
  int get baseQty => qty * factor;
  final String name;

  /// السعر وقت الإضافة للسلة (ما يراه الزبون).
  final Money unitPrice;
  int qty;
  final bool allowDiscount;

  /// الكمية الصالحة للبيع بالوحدة الأساسية وقت الإضافة (للتنبيه المبكر فقط؛ التحقق النهائي عند الحفظ).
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
    String? unit,
    int factor = 1,
  }) {
    final key = CartLine.keyOf(medicineId, unit, factor);
    final existing = _lines.where((l) => l.key == key).firstOrNull;
    final newQty = (existing?.qty ?? 0) + qty;
    if (_reserved(medicineId, exceptKey: key) + newQty * factor > available) {
      return false;
    }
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
          unit: unit,
          factor: factor,
        ),
      );
    }
    _clampDiscount();
    notifyListeners();
    return true;
  }

  /// ما في السلة من نفس الصنف بوحدات أخرى، بالوحدة الأساسية.
  int _reserved(String medicineId, {required String exceptKey}) => _lines
      .where((l) => l.medicineId == medicineId && l.key != exceptKey)
      .fold(0, (s, l) => s + l.baseQty);

  /// أكبر عدد يمكن بيعه من هذا السطر بوحدته.
  int maxQty(CartLine l) =>
      (l.available - _reserved(l.medicineId, exceptKey: l.key)) ~/ l.factor;

  bool setQty(String key, int qty) {
    final l = _lines.firstWhere((l) => l.key == key);
    if (qty <= 0) {
      _lines.remove(l);
    } else {
      if (qty > maxQty(l)) return false;
      l.qty = qty;
    }
    _clampDiscount();
    notifyListeners();
    return true;
  }

  void remove(String key) {
    _lines.removeWhere((l) => l.key == key);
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
