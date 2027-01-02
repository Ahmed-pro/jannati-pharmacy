import 'package:flutter/foundation.dart';

import '../../core/ids.dart';
import '../../core/money.dart';
import '../../core/payment_methods.dart';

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
    this.priceKey,
    this.tierQty,
  });

  /// الوحدة الأساسية مفتاحها معرّف الصنف؛ كل وحدة أكبر لها سطر مستقل.
  /// ونفس الوحدة بسعرين (كمية قديمة وجديدة) سطران.
  static String keyOf(
    String medicineId,
    String? unit,
    int factor, [
    String? priceKey,
  ]) =>
      '${factor == 1 ? medicineId : '$medicineId|$unit|$factor'}'
      '${priceKey == null ? '' : '|$priceKey'}';

  String get key => keyOf(medicineId, unit, factor, priceKey);

  /// أي سعر من أسعار الصنف (PriceTier.key)، وكم كميته بالوحدة الأساسية.
  final String? priceKey;
  final int? tierQty;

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
  Cart() : _id = newId(), freed = const {};

  /// سلة لتعديل فاتورة محفوظة. [freed] ما صُرف لها من كل تشغيلة لكل صنف،
  /// فهو متاح لها من جديد.
  Cart.ofInvoice(
    List<CartLine> lines, {
    required this.freed,
    required this._discount,
    required this._extra,
    this.customerId,
    this.customerName,
  }) : _id = newId() {
    _lines.addAll(lines);
    _original.addAll(lines);
  }

  final Map<String, Map<String, int>> freed;

  /// أسطر الفاتورة كما كانت، ليرجع الصنف المحذوف بسعره إن أُضيف من جديد.
  final List<CartLine> _original = [];

  /// يوم البيع لفاتورة قديمة (YYYY-MM-DD)، null = اليوم أو يوم الفاتورة.
  String? _soldOn;
  String? get soldOn => _soldOn;
  set soldOn(String? v) {
    _soldOn = v;
    notifyListeners();
  }

  /// يزيد سطرًا جاء من الفاتورة، أو يعيده إن حُذف. false إن لم يكن منها.
  bool addToOriginal(String medicineId, String? unit, int factor, int qty) {
    for (final l in _original) {
      if (l.medicineId != medicineId || l.factor != factor || l.unit != unit) {
        continue;
      }
      final gone = !_lines.contains(l);
      final next = (gone ? 0 : l.qty) + qty;
      if (next > maxQty(l)) continue;
      l.qty = next;
      if (gone) _lines.add(l);
      _clampDiscount();
      notifyListeners();
      return true;
    }
    return false;
  }

  String _id;
  String get id => _id;

  final List<CartLine> _lines = [];
  List<CartLine> get lines => List.unmodifiable(_lines);

  Money _discount = const Money.zero();
  Money get discount => _discount;

  /// زيادة لتدوير الإجمالي لعدد صحيح (1.70 يصير 2.00).
  Money _extra = const Money.zero();
  Money get extra => _extra;

  String? customerId;
  String? customerName;

  /// طريقة الدفع تبقى لما بعد البيع، فأغلب المبيعات بنفس الطريقة. الدين
  /// وحده لا يبقى لأنه يخص زبونًا.
  String _method = 'cash';
  String _paidMethod = 'cash';
  String get method => _method;
  set method(String v) {
    _method = v;
    if (v != 'credit') _paidMethod = v;
    notifyListeners();
  }

  /// صاحب الدفعة الإلكترونية: في فاتورة تُعدّل، أو كُتب ولم يصل الإشعار بعد.
  /// فارغ = لا اسم له، وnull = لم يُسأل عنه.
  PayerInfo? _payer;
  PayerInfo? get payer => _payer;
  set payer(PayerInfo? v) {
    _payer = v;
    notifyListeners();
  }

  bool get isEmpty => _lines.isEmpty;
  int get itemCount => _lines.fold(0, (s, l) => s + l.qty);

  Money get subtotal => _lines.fold(const Money.zero(), (s, l) => s + l.total);

  /// مجموع الأصناف التي تسمح بالخصم (الحد الأقصى للخصم).
  Money get discountable => _lines
      .where((l) => l.allowDiscount)
      .fold(const Money.zero(), (s, l) => s + l.total);

  Money get total => subtotal + _extra - _discount;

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
    String? priceKey,
    int? tierQty,
  }) {
    final key = CartLine.keyOf(medicineId, unit, factor, priceKey);
    final existing = _lines.where((l) => l.key == key).firstOrNull;
    final newQty = (existing?.qty ?? 0) + qty;
    if (_reserved(medicineId, exceptKey: key) + newQty * factor > available) {
      return false;
    }
    if (tierQty != null &&
        reservedAt(medicineId, priceKey, exceptKey: key) + newQty * factor >
            tierQty) {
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
          priceKey: priceKey,
          tierQty: tierQty,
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

  /// كل ما في السلة من الصنف، وما فيها منه بسعر معيّن.
  int reservedOf(String medicineId) => _reserved(medicineId, exceptKey: '');
  int reservedAt(String medicineId, String? priceKey, {String? exceptKey}) =>
      _lines
          .where(
            (l) =>
                l.medicineId == medicineId &&
                l.priceKey == priceKey &&
                l.key != exceptKey,
          )
          .fold(0, (s, l) => s + l.baseQty);

  /// أكبر عدد يمكن بيعه من هذا السطر بوحدته.
  int maxQty(CartLine l) {
    final all = l.available - _reserved(l.medicineId, exceptKey: l.key);
    final tier = l.tierQty == null
        ? all
        : l.tierQty! - reservedAt(l.medicineId, l.priceKey, exceptKey: l.key);
    return (tier < all ? tier : all) ~/ l.factor;
  }

  bool setQty(String key, int qty) {
    final l = _lines.firstWhere((l) => l.key == key);
    if (qty <= 0) {
      _lines.remove(l);
      _extra = const Money.zero();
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
    _extra = const Money.zero();
    _clampDiscount();
    notifyListeners();
  }

  /// يعيد false إذا كان الخصم أكبر من المسموح.
  bool setDiscount(Money d) {
    if (d.isNegative || d > discountable) return false;
    _discount = d;
    _extra = const Money.zero();
    notifyListeners();
    return true;
  }

  /// ينقل الإجمالي لأقرب شيكل صحيح فوقه أو تحته، ثم شيكلًا كل مرة.
  /// النقصان خصم، والزيادة تلغي الخصم أولًا ثم تُحسب زيادة.
  /// يعيد false إن كان الناتج صفرًا أو الخصم أكبر من المسموح.
  bool stepTotal({required bool up}) {
    if (isEmpty) return false;
    final now = total.agorot;
    final target = up ? (now ~/ 100 + 1) * 100 : ((now + 99) ~/ 100 - 1) * 100;
    if (target <= 0) return false;
    // الفرق عن مجموع الأصناف: موجب = زيادة، سالب = خصم.
    final net = Money(target) - subtotal;
    if (net.isNegative && -net > discountable) return false;
    _extra = net.isPositive ? net : const Money.zero();
    _discount = net.isNegative ? -net : const Money.zero();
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
    _extra = const Money.zero();
    customerId = null;
    customerName = null;
    _soldOn = null;
    _payer = null;
    _method = _paidMethod;
    notifyListeners();
  }
}
