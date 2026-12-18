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
