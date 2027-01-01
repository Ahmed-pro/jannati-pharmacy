/// مبلغ مالي بالشيكل مخزن كعدد صحيح من الأغورات (1 ₪ = 100 أغورة).
///
/// لا يُستخدم double في أي حساب مالي إطلاقًا، لتجنب أخطاء الكسور العشرية.
class Money implements Comparable<Money> {
  const Money(this.agorot);

  const Money.zero() : agorot = 0;

  factory Money.shekels(int shekels, [int agorot = 0]) {
    if (agorot < 0 || agorot > 99) {
      throw ArgumentError.value(agorot, 'agorot', 'يجب أن تكون بين 0 و 99');
    }
    return Money(shekels * 100 + (shekels < 0 ? -agorot : agorot));
  }

  final int agorot;

  static const _arabicDigits = '٠١٢٣٤٥٦٧٨٩';
  static const _persianDigits = '۰۱۲۳۴۵۶۷۸۹';

  /// يحوّل نصًا يكتبه المستخدم إلى مبلغ: "12" أو "12.5" أو "12.50"
  /// أو ".5" أو بالأرقام العربية "١٢٫٥٠". يرفض أكثر من خانتين عشريتين، إلا
  /// ما دون الشيكل (0.125) فيُقرّب لأقرب أغورة، إذ لا يلتبس بفاصل الآلاف.
  /// يعيد null إن كان النص غير صالح.
  static Money? tryParse(String input, {bool allowNegative = false}) {
    var s = input.trim();
    if (s.isEmpty) return null;
    final buf = StringBuffer();
    for (final ch in s.split('')) {
      final a = _arabicDigits.indexOf(ch);
      final p = _persianDigits.indexOf(ch);
      if (a >= 0) {
        buf.write(a);
      } else if (p >= 0) {
        buf.write(p);
      } else if (ch == '٫' || ch == ',') {
        buf.write('.');
      } else if (ch == '٬' || ch == ' ' || ch == '₪') {
        // فاصل الآلاف أو رمز العملة: يُتجاهل
      } else {
        buf.write(ch);
      }
    }
    s = buf.toString();
    final m = RegExp(r'^(-)?(\d{0,12})(?:\.(\d*))?$').firstMatch(s);
    if (m == null) return null;
    final digits = m.group(3) ?? '';
    if (m.group(2)!.isEmpty && digits.isEmpty) return null;
    final negative = m.group(1) != null;
    if (negative && !allowNegative) return null;
    final whole = int.tryParse(m.group(2)!) ?? 0;
    if (digits.length > 2 && whole > 0) return null;
    final padded = digits.padRight(3, '0');
    final frac =
        int.parse(padded.substring(0, 2)) +
        (padded.codeUnitAt(2) >= 0x35 ? 1 : 0);
    final value = whole * 100 + frac;
    return Money(negative ? -value : value);
  }

  static Money parse(String input, {bool allowNegative = false}) {
    final m = tryParse(input, allowNegative: allowNegative);
    if (m == null) throw FormatException('مبلغ غير صالح', input);
    return m;
  }

  Money operator +(Money other) => Money(agorot + other.agorot);
  Money operator -(Money other) => Money(agorot - other.agorot);
  Money operator -() => Money(-agorot);
  Money times(int quantity) => Money(agorot * quantity);

  /// نسبة مئوية بالنقاط الأساسية (basis points: 100 = 1%)، مع تقريب
  /// نصف الأغورة لأعلى (بعيدًا عن الصفر).
  Money percentBp(int basisPoints) {
    final product = agorot * basisPoints;
    final q = product ~/ 10000;
    final r = product.remainder(10000).abs();
    if (r * 2 >= 10000) return Money(product >= 0 ? q + 1 : q - 1);
    return Money(q);
  }

  bool get isZero => agorot == 0;
  bool get isNegative => agorot < 0;
  bool get isPositive => agorot > 0;

  /// كما يُكتب في حقل: "1234.50"، و"1234" بلا كسور.
  String toInput() {
    final s = toPlainString();
    return s.endsWith('.00') ? s.substring(0, s.length - 3) : s;
  }

  /// "1234.50"
  String toPlainString() {
    final neg = agorot < 0;
    final abs = agorot.abs();
    final s = '${abs ~/ 100}.${(abs % 100).toString().padLeft(2, '0')}';
    return neg ? '-$s' : s;
  }

  /// "1,234.50 ₪"، والمبلغ الصحيح بلا كسور: "1,234 ₪".
  String format() => '${_grouped(agorot % 100 != 0)} ₪';

  /// لأعمدة الجداول: "1,234.50" بخانتين دائمًا وبلا رمز العملة.
  String toCell() => _grouped(true);

  String _grouped(bool cents) {
    final abs = agorot.abs();
    final whole = (abs ~/ 100).toString();
    final out = StringBuffer(agorot < 0 ? '-' : '');
    for (var i = 0; i < whole.length; i++) {
      if (i > 0 && (whole.length - i) % 3 == 0) out.write(',');
      out.write(whole[i]);
    }
    if (cents) out.write('.${(abs % 100).toString().padLeft(2, '0')}');
    return out.toString();
  }

  @override
  int compareTo(Money other) => agorot.compareTo(other.agorot);
  bool operator <(Money o) => agorot < o.agorot;
  bool operator <=(Money o) => agorot <= o.agorot;
  bool operator >(Money o) => agorot > o.agorot;
  bool operator >=(Money o) => agorot >= o.agorot;

  @override
  bool operator ==(Object other) => other is Money && other.agorot == agorot;

  @override
  int get hashCode => agorot.hashCode;

  @override
  String toString() => format();
}
