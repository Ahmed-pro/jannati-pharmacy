import '../../core/dates.dart';
import '../../core/money.dart';
import '../../core/plural.dart';
import '../db/database.dart';

export '../../core/plural.dart';

/// حساب الأجر: دوال بحتة تأخذ الأجور والدوامات وترجع المبالغ، بلا قاعدة بيانات.
///
/// - الأسبوعي والشهري راتب ثابت: يُستحق كاملًا عند اكتمال الفترة. الأسبوع سبعة
///   أيام من بداية الحساب، والشهر لنفس اليوم من الشهر التالي.
/// - اليومي وبالساعة من الدوام المسجل، وما فيه انصراف فقط.

const payTypeLabels = {
  'daily': 'يومي',
  'weekly': 'أسبوعي',
  'monthly': 'شهري',
  'hourly': 'بالساعة',
};

const payTypeUnit = {
  'daily': 'لليوم',
  'weekly': 'للأسبوع',
  'monthly': 'للشهر',
  'hourly': 'للساعة',
};

/// أجر يُحسب من الدوام المسجل، لا راتب ثابت.
bool paidByAttendance(String payType) =>
    payType == 'daily' || payType == 'hourly';

/// دوام واحد: حضور مع انصراف (أو مفتوح).
class Shift {
  const Shift({required this.checkIn, this.checkOut});
  final AttendanceEvent checkIn;
  final AttendanceEvent? checkOut;

  bool get open => checkOut == null;
  String get day => localDateOf(checkIn.at);
  int get minutes =>
      checkOut == null ? 0 : (checkOut!.at - checkIn.at) ~/ 60000;
}

/// جزء من فترة الراتب يسري عليه أجر واحد.
class SettlementSegment {
  const SettlementSegment({
    required this.term,
    required this.from,
    required this.to,
    required this.amount,
    required this.description,
  });
  final EmployeePayTerm term;
  final String from;
  final String to;
  final Money amount;
  final String description;
}

class SettlementPreview {
  const SettlementPreview({
    required this.from,
    required this.to,
    required this.segments,
  });
  final String from;
  final String to;
  final List<SettlementSegment> segments;
  Money get total => sumSegments(segments);
}

Money sumSegments(Iterable<SettlementSegment> s) =>
    s.fold(const Money.zero(), (a, x) => a + x.amount);

/// فترة دفع: أسبوع أو شهر كامل، أو ما مضى من الجاري، أو مدى أيام لمن أجره
/// من الدوام.
class PayPeriod {
  const PayPeriod(this.from, this.to, this.term);
  final String from;
  final String to;
  final EmployeePayTerm term;

  int get days => daysInclusive(from, to);
}

/// ما لم يُصرف بعد، من أول يوم بعد آخر راتب حتى اليوم.
class PayDues {
  const PayDues({
    required this.start,
    this.whole = const [],
    this.running,
    this.runningEnd,
    this.amount = const Money.zero(),
    this.runningAmount = const Money.zero(),
  });

  /// أول يوم لم يُحسب راتبه.
  final String start;

  /// الفترات المستحقة كاملة، بالترتيب.
  final List<PayPeriod> whole;

  /// الأسبوع أو الشهر الجاري حتى اليوم، ولا يدخل في [amount].
  final PayPeriod? running;

  /// آخر يوم في الأسبوع أو الشهر الجاري لو صُرف كاملًا الآن.
  final String? runningEnd;
  final Money amount;
  final Money runningAmount;

  /// نهاية آخر فترة مستحقة.
  String? get wholeEnd => whole.isEmpty ? null : whole.last.to;
}

/// تقريب نصف للأعلى لقسمة موجبة.
int _divRound(int a, int b) => (a * 2 + b) ~/ (b * 2);

String _max(String a, String b) => a.compareTo(b) >= 0 ? a : b;
String _min(String a, String b) => a.compareTo(b) <= 0 ? a : b;

/// الأجر الساري في [day]. الأول يغطي ما قبله.
EmployeePayTerm? termOn(List<EmployeePayTerm> terms, String day) {
  EmployeePayTerm? out;
  for (final t in terms) {
    if (out == null || t.effectiveFrom.compareTo(day) <= 0) out = t;
  }
  return out;
}

/// مدى سريان كل أجر من [start] فصاعدًا، ونهايته null إن لم يكن بعده أجر.
Iterable<(EmployeePayTerm, String, String?)> _ranges(
  List<EmployeePayTerm> terms,
  String start,
) sync* {
  for (var i = 0; i < terms.length; i++) {
    final from = i == 0 ? start : _max(terms[i].effectiveFrom, start);
    final to = i + 1 < terms.length
        ? addDays(terms[i + 1].effectiveFrom, -1)
        : null;
    if (to == null || from.compareTo(to) <= 0) yield (terms[i], from, to);
  }
}

/// راتب [from] إلى [to] مقسومًا حسب الأجر الساري في كل جزء.
List<SettlementSegment> paySegments(
  List<EmployeePayTerm> terms,
  List<Shift> shifts,
  String from,
  String to,
) => [
  for (final (t, a, b) in _ranges(terms, from))
    if (a.compareTo(to) <= 0)
      _segment(t, a, b == null ? to : _min(b, to), shifts),
];

/// ما لم يُصرف من [start] حتى [today].
PayDues payDues(
  List<EmployeePayTerm> terms,
  List<Shift> shifts,
  String start,
  String today,
) {
  final whole = <PayPeriod>[];
  PayPeriod? running;
  String? runningEnd;
  for (final (t, a, b) in _ranges(terms, start)) {
    if (running != null || a.compareTo(today) > 0) break;
    if (paidByAttendance(t.payType)) {
      whole.add(PayPeriod(a, b == null ? today : _min(b, today), t));
      continue;
    }
    var from = a;
    for (var n = 1; from.compareTo(today) <= 0; n++) {
      var end = t.payType == 'weekly'
          ? addDays(a, 7 * n - 1)
          : addDays(addMonths(a, n), -1);
      // تغيّر الأجر داخل الفترة ينهيها.
      final cut = b != null && end.compareTo(b) >= 0;
      if (cut) end = b;
      if (end.compareTo(today) > 0) {
        running = PayPeriod(from, today, t);
        runningEnd = end;
        break;
      }
      whole.add(PayPeriod(from, end, t));
      if (cut) break;
      from = addDays(end, 1);
    }
  }
  Money of(PayPeriod p) =>
      sumSegments(paySegments(terms, shifts, p.from, p.to));
  return PayDues(
    start: start,
    whole: whole,
    running: running,
    runningEnd: runningEnd,
    amount: whole.isEmpty
        ? const Money.zero()
        : sumSegments(paySegments(terms, shifts, start, whole.last.to)),
    runningAmount: running == null ? const Money.zero() : of(running),
  );
}

/// قيمة يوم واحد من الأجر (لخصم الغياب): سُبع الأسبوعي وثُلث عُشر الشهري.
Money? dayValue(EmployeePayTerm t) => switch (t.payType) {
  'daily' => Money(t.rate),
  'weekly' => Money(_divRound(t.rate, 7)),
  'monthly' => Money(_divRound(t.rate, 30)),
  _ => null,
};

String minutesText(int minutes) {
  final h = minutes ~/ 60;
  final m = minutes % 60;
  return [
    if (h > 0 || m == 0)
      arabicCount(h, 'ساعة', 'ساعتان', 'ساعات', 'ساعة', 'ساعة'),
    if (m > 0) '$m دقيقة',
  ].join(' و');
}

/// عدد الشهور إن كان المدى شهورًا كاملة من يوم البداية، وإلا null.
int? _wholeMonths(String from, String to) {
  final a = DateTime.parse(from);
  final b = DateTime.parse(to);
  final about = (b.year - a.year) * 12 + b.month - a.month;
  for (var n = about < 1 ? 1 : about; n <= about + 1; n++) {
    if (addDays(addMonths(from, n), -1) == to) return n;
  }
  return null;
}

SettlementSegment _segment(
  EmployeePayTerm t,
  String from,
  String to,
  List<Shift> allShifts,
) {
  final rate = t.rate;
  final inRange = allShifts.where(
    (s) => !s.open && s.day.compareTo(from) >= 0 && s.day.compareTo(to) <= 0,
  );
  final rateTxt = Money(rate).format();
  SettlementSegment out(int amount, String description) => SettlementSegment(
    term: t,
    from: from,
    to: to,
    amount: Money(amount),
    description: description,
  );
  switch (t.payType) {
    case 'daily':
      final days = inRange.map((s) => s.day).toSet().length;
      return out(rate * days, '${daysText(days)} × $rateTxt');
    case 'hourly':
      final minutes = inRange.fold<int>(0, (a, s) => a + s.minutes);
      return out(
        _divRound(rate * minutes, 60),
        '${minutesText(minutes)} × $rateTxt',
      );
    case 'weekly':
      final days = daysInclusive(from, to);
      return out(
        _divRound(rate * days, 7),
        days % 7 == 0
            ? '${weeksText(days ~/ 7)} × $rateTxt'
            : '${daysText(days)} من أسابيع × $rateTxt',
      );
    default: // monthly
      final months = _wholeMonths(from, to);
      if (months != null) {
        return out(rate * months, '${monthsText(months)} × $rateTxt');
      }
      var amount = 0;
      var fullMonths = 0;
      var extraDays = 0;
      var cursor = from;
      while (cursor.compareTo(to) <= 0) {
        final mEnd = monthEnd(cursor);
        final chunkEnd = _min(mEnd, to);
        final days = daysInclusive(cursor, chunkEnd);
        final monthDays = daysInclusive(monthStart(cursor), mEnd);
        if (days == monthDays) {
          amount += rate;
          fullMonths++;
        } else {
          amount += _divRound(rate * days, monthDays);
          extraDays += days;
        }
        cursor = addDays(chunkEnd, 1);
      }
      final parts = [
        if (fullMonths > 0) monthsText(fullMonths),
        if (extraDays > 0) '${daysText(extraDays)} من شهر',
      ].join(' و');
      return out(amount, '$parts × $rateTxt');
  }
}
