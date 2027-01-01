/// صيغ العدد بالعربية.
library;

/// "يومان"، "3 أيام"، "12 يومًا"، "100 يوم" حسب قواعد العدد.
String arabicCount(
  int n,
  String one,
  String two,
  String few,
  String many,
  String hundred,
) => switch ((n, n % 100)) {
  (1, _) => one,
  (2, _) => two,
  (0, _) || (_, >= 3 && <= 10) => '$n $few',
  (_, >= 11) => '$n $many',
  _ => '$n $hundred',
};

/// العدد بعد حرف جر أو مضافًا إليه: "ديون على زبونين"، لا "على زبونان".
String afterWord(String count) =>
    count.endsWith('ان') ? '${count.substring(0, count.length - 2)}ين' : count;

String daysText(int n) =>
    arabicCount(n, 'يوم واحد', 'يومان', 'أيام', 'يومًا', 'يوم');
String weeksText(int n) =>
    arabicCount(n, 'أسبوع واحد', 'أسبوعان', 'أسابيع', 'أسبوعًا', 'أسبوع');
String monthsText(int n) =>
    arabicCount(n, 'شهر واحد', 'شهران', 'أشهر', 'شهرًا', 'شهر');

/// «تكرر مرتين»، «3 مرات».
String timesCount(int n) =>
    arabicCount(n, 'مرة واحدة', 'مرتين', 'مرات', 'مرة', 'مرة');

String invoicesText(int n) =>
    arabicCount(n, 'فاتورة واحدة', 'فاتورتان', 'فواتير', 'فاتورة', 'فاتورة');
String medicinesText(int n) =>
    arabicCount(n, 'دواء واحد', 'دواءان', 'أدوية', 'دواءً', 'دواء');
String employeesText(int n) =>
    arabicCount(n, 'موظف واحد', 'موظفان', 'موظفين', 'موظفًا', 'موظف');
String customersText(int n) =>
    arabicCount(n, 'زبون واحد', 'زبونان', 'زبائن', 'زبونًا', 'زبون');
String suppliersText(int n) =>
    arabicCount(n, 'مورد واحد', 'موردان', 'موردين', 'موردًا', 'مورد');
