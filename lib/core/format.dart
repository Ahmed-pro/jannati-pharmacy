import 'dates.dart';

/// عرض التواريخ والأوقات كما تُكتب عندنا: 27/12/2026، لا 2026-12-27.

const weekdayNames = {
  DateTime.saturday: 'السبت',
  DateTime.sunday: 'الأحد',
  DateTime.monday: 'الاثنين',
  DateTime.tuesday: 'الثلاثاء',
  DateTime.wednesday: 'الأربعاء',
  DateTime.thursday: 'الخميس',
  DateTime.friday: 'الجمعة',
};

/// أسماء الأشهر ورقمها، فلا يلتبس الشهر على من يعرفه بالرقم.
const monthNames = [
  'كانون الثاني',
  'شباط',
  'آذار',
  'نيسان',
  'أيار',
  'حزيران',
  'تموز',
  'آب',
  'أيلول',
  'تشرين الأول',
  'تشرين الثاني',
  'كانون الأول',
];

/// 27/12/2026
String dateText(String ymd) {
  final d = DateTime.parse(ymd);
  return '${d.day}/${d.month}/${d.year}';
}

/// 27/12، ومعه السنة إن كان بعيدًا فقد يلتبس بيوم من سنة أخرى.
String dayText(String ymd) {
  final d = DateTime.parse(ymd);
  return d.difference(DateTime.now()).inDays.abs() < 300
      ? '${d.day}/${d.month}'
      : dateText(ymd);
}

/// السبت 27/12
String weekdayText(String ymd) =>
    '${weekdayNames[DateTime.parse(ymd).weekday]} ${dayText(ymd)}';

/// السبت 27/12/2026
String fullDayText(String ymd) =>
    '${weekdayNames[DateTime.parse(ymd).weekday]} ${dateText(ymd)}';

/// آذار 2027
String monthText(String ymd) {
  final d = DateTime.parse(ymd);
  return '${monthNames[d.month - 1]} ${d.year}';
}

/// صلاحية كما على العلبة: 12/2027، ومعها اليوم إن لم تكن آخر الشهر.
String expiryText(String ymd) {
  final d = DateTime.parse(ymd);
  return DateTime(d.year, d.month, d.day + 1).day == 1
      ? '${_two(d.month)}/${d.year}'
      : dateText(ymd);
}

/// ما يُكتب بدل رقم تشغيلة غير معروف. لا يُعرض على الشاشات.
const unknownBatchNo = 'بدون رقم';
const _unknownBatches = {unknownBatchNo, 'رصيد', 'افتتاحي'};

/// رقم كتبه المستخدم، لا ما وُضع مكانه.
bool knownBatchNo(String batchNo) => !_unknownBatches.contains(batchNo);

/// تشغيلة B2، صلاحية 12/2027
String batchText(String batchNo, String expiry) => joinText([
  if (knownBatchNo(batchNo)) 'تشغيلة $batchNo',
  'صلاحية ${expiryText(expiry)}',
]);

/// "اليوم" أو "أمس" أو اسم اليوم وتاريخه.
String nearDayText(String ymd) {
  final today = todayLocal();
  if (ymd == today) return 'اليوم';
  if (ymd == addDays(today, -1)) return 'أمس';
  return weekdayText(ymd);
}

/// 27/12 إلى 2/1
String rangeText(String from, String to) =>
    from == to ? dayText(from) : '${dayText(from)} إلى ${dayText(to)}';

/// 09:05
String clockText(int hour, int minute) => '${_two(hour)}:${_two(minute)}';

String timeText(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  return clockText(d.hour, d.minute);
}

/// 27/12/2026 09:05
String dateTimeText(int ms) => '${dateText(localDateOf(ms))} ${timeText(ms)}';

String _two(int x) => x.toString().padLeft(2, '0');

/// البيانات والرسائل تكتب التاريخ 2026-12-27 والشهر 2026-12، ويُعرضان
/// 27/12/2026 و12/2026.
String friendlyDates(String s) {
  if (RegExp(r'^\d{4}-\d{2}$').hasMatch(s)) {
    return '${int.parse(s.substring(5))}/${s.substring(0, 4)}';
  }
  return s.replaceAllMapped(
    RegExp(r'\b(\d{4})-(\d{2})-(\d{2})\b'),
    (m) => dateText(m[0]!),
  );
}

/// نص يُعرض بترتيبه الصحيح داخل الكتابة العربية، بعلامات لا تظهر:
/// - إشارة المبلغ تلتصق برقمها، والعملة بعدها كما في المبلغ الموجب.
/// - اسم أجنبي آخره قوس أو نقطة، مثل `Calpol (120mg)`، يبقى آخره في آخره.
String bidi(String v) {
  final n = RegExp(r'^[-+][\d.,]+').stringMatch(v);
  if (n != null) return '\u200E$n\u200E${v.substring(n.length)}';
  return RegExp(r'^[^\u0590-\u08FF]*[A-Za-z]').hasMatch(v) &&
          RegExp(r'[^A-Za-z0-9\u0590-\u08FF]$').hasMatch(v)
      ? '$v\u200E'
      : v;
}

/// يجمع ما ليس فارغًا بفاصلة عربية.
String joinText(Iterable<String?> parts) =>
    parts.nonNulls.where((p) => p.isNotEmpty).join('، ');
