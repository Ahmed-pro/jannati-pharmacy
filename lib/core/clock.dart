/// مصدر الوقت (قابل للاستبدال في الاختبارات).
class Clock {
  const Clock();

  /// الوقت الحالي بالملّي ثانية UTC.
  int nowMs() => DateTime.now().toUtc().millisecondsSinceEpoch;

  /// تاريخ اليوم المحلي بصيغة YYYY-MM-DD.
  String todayLocal() {
    final d = DateTime.now();
    return '${d.year.toString().padLeft(4, '0')}-'
        '${d.month.toString().padLeft(2, '0')}-'
        '${d.day.toString().padLeft(2, '0')}';
  }
}
