/// طرق الدفع المعتمدة.
library;

const paymentMethodLabels = {
  'cash': 'نقدًا',
  'palpay': 'PalPay',
  'jawwal_pay': 'Jawwal Pay',
  'bank_transfer': 'تحويل بنكي',
  'usdt': 'USDT',
  'credit': 'دين / آجل',
};

/// طرق تتطلب ضغط "وصلني الإشعار – إتمام الدفع" قبل اعتبارها مدفوعة.
const electronicMethods = {'palpay', 'jawwal_pay', 'bank_transfer', 'usdt'};

/// طرق الدفع في نقطة البيع بالترتيب المطلوب.
const saleMethods = [
  'cash',
  'palpay',
  'jawwal_pay',
  'bank_transfer',
  'usdt',
  'credit',
];

/// طرق الدفع الفعلية (بدون الآجل) لدفعات الموردين وغيرها.
const paidMethods = ['cash', 'palpay', 'jawwal_pay', 'bank_transfer', 'usdt'];

/// اسم ورقم جوال صاحب الدفعة الإلكترونية. كلاهما اختياري.
class PayerInfo {
  const PayerInfo({this.name = '', this.phone = ''});
  final String name;
  final String phone;

  bool get isEmpty => name.isEmpty && phone.isEmpty;

  /// كما يُحفظ مع الدفعة ويُعرض: "محمد – 0599123456"، أو null.
  String? get text =>
      isEmpty ? null : [name, phone].where((e) => e.isNotEmpty).join(' – ');

  /// من النص المحفوظ.
  static PayerInfo? parse(String? text) {
    final v = text?.trim() ?? '';
    if (v.isEmpty) return null;
    final at = v.lastIndexOf(' – ');
    if (at > 0) {
      return PayerInfo(name: v.substring(0, at), phone: v.substring(at + 3));
    }
    return RegExp(r'^[\d+\s-]+$').hasMatch(v)
        ? PayerInfo(phone: v)
        : PayerInfo(name: v);
  }
}
