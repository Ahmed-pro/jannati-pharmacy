/// أدوات التواريخ النصية بصيغة YYYY-MM-DD (بدون منطقة زمنية).
library;

const _arabicDigits = '٠١٢٣٤٥٦٧٨٩';

String _normalizeDigits(String s) {
  final b = StringBuffer();
  for (final ch in s.split('')) {
    final i = _arabicDigits.indexOf(ch);
    b.write(i >= 0 ? '$i' : ch);
  }
  return b.toString();
}

String formatDate(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

String todayLocal() => formatDate(DateTime.now());

String addDays(String ymd, int days) {
  final d = DateTime.parse(ymd);
  return formatDate(DateTime(d.year, d.month, d.day + days));
}

int _lastDay(int year, int month) => DateTime(year, month + 1, 0).day;

/// نفس اليوم بعد [n] شهر، أو آخر الشهر إن كان الشهر أقصر.
String addMonths(String ymd, int n) {
  final d = DateTime.parse(ymd);
  final to = DateTime(d.year, d.month + n);
  final last = _lastDay(to.year, to.month);
  return formatDate(DateTime(to.year, to.month, d.day < last ? d.day : last));
}

/// يقرأ تاريخ صلاحية كما يكتبه المستخدم:
/// "2027-03-15" أو "15/03/2027" أو "03/2027" أو "3/27" (شهر/سنة ⇒ آخر يوم في الشهر).
/// يعيد YYYY-MM-DD أو null إن كان غير صالح.
String? parseExpiry(String input) {
  final s = _normalizeDigits(input.trim()).replaceAll(RegExp(r'[.\-\\ ]'), '/');
  final parts = s.split('/').where((p) => p.isNotEmpty).toList();
  int? y, m, d;
  if (parts.length == 3 && parts[0].length == 4) {
    y = int.tryParse(parts[0]);
    m = int.tryParse(parts[1]);
    d = int.tryParse(parts[2]);
  } else if (parts.length == 3) {
    d = int.tryParse(parts[0]);
    m = int.tryParse(parts[1]);
    y = int.tryParse(parts[2]);
  } else if (parts.length == 2) {
    m = int.tryParse(parts[0]);
    y = int.tryParse(parts[1]);
  } else {
    return null;
  }
  if (y == null || m == null) return null;
  if (y < 100) y += 2000;
  if (y < 2000 || y > 2100 || m < 1 || m > 12) return null;
  d ??= _lastDay(y, m);
  if (d < 1 || d > _lastDay(y, m)) return null;
  return formatDate(DateTime(y, m, d));
}

/// تاريخ كامل (يوم/شهر/سنة أو سنة-شهر-يوم) لا يقبل شهرًا بدون يوم.
String? parseFullDate(String input) {
  final s = _normalizeDigits(input.trim()).replaceAll(RegExp(r'[.\-\\ ]'), '/');
  final parts = s.split('/').where((p) => p.isNotEmpty).toList();
  if (parts.length != 3) return null;
  return parseExpiry(input);
}

/// أول يوم في شهر التاريخ المعطى.
String monthStart(String ymd) => '${ymd.substring(0, 7)}-01';

/// آخر يوم في شهر التاريخ المعطى.
String monthEnd(String ymd) {
  final d = DateTime.parse(ymd);
  return formatDate(DateTime(d.year, d.month + 1, 0));
}

/// عدد الأيام من [from] إلى [to] شاملة.
int daysInclusive(String from, String to) =>
    DateTime.parse('${to}T00:00:00Z')
        .difference(DateTime.parse('${from}T00:00:00Z'))
        .inDays +
    1;

/// التاريخ المحلي لوقت بالملّي ثانية.
String localDateOf(int ms) =>
    formatDate(DateTime.fromMillisecondsSinceEpoch(ms));
