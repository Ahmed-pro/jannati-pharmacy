import '../../core/dates.dart';
import '../../core/format.dart';
import '../../core/money.dart';

/// تقرير جاهز للعرض على الشاشة أو التصدير PDF بنفس المحتوى.
///
/// القيم نصوص منسقة مسبقًا، فالشاشة وملف PDF يعرضان الأرقام نفسها تمامًا.
class Report {
  const Report({
    required this.title,
    required this.subtitle,
    required this.generatedAt,
    this.summary = const [],
    this.shares = const [],
    this.tables = const [],
    this.notes = const [],
  });

  final String title;

  /// الفترة أو اسم الزبون/المورد.
  final String subtitle;
  final DateTime generatedAt;
  final List<ReportLine> summary;

  /// أسطر على الشاشة فقط؛ نفس أرقامها في أول جدول عند التصدير.
  final List<ReportShare> shares;
  final List<ReportTable> tables;
  final List<String> notes;

  /// اسم ملف مناسب للتصدير.
  String get fileName => '$_baseName.pdf';
  String get xlsxName => '$_baseName.xlsx';

  String get _baseName {
    final safe = '$title $subtitle'
        .replaceAll(RegExp(r'[\\/:*?"<>|]'), '-')
        .replaceAll(RegExp(r'\s+'), '_');
    return safe;
  }
}

/// سطر في ملخص التقرير: عنوان وقيمة.
class ReportLine {
  const ReportLine(this.label, this.value, {this.emphasis = false});
  final String label;
  final String value;
  final bool emphasis;
}

/// حصة طريقة دفع من المبيعات.
class ReportShare {
  const ReportShare({
    required this.method,
    required this.amount,
    required this.detail,
    required this.share,
  });
  final String method;
  final Money amount;
  final String detail;

  /// من 0 إلى 1.
  final double share;
}

class ReportColumn {
  const ReportColumn(
    this.title, {
    this.numeric = false,
    this.flex = 2,
    bool? named,
  }) : named = named ?? numeric;
  final String title;

  /// أرقام: تُحاذى لتسهيل المقارنة.
  final bool numeric;
  final int flex;

  /// على الشاشة يُكتب العنوان قبل القيمة، لأنها لا تُفهم وحدها.
  final bool named;
}

class ReportTable {
  const ReportTable({
    required this.title,
    required this.columns,
    required this.rows,
    this.footer,
    this.emptyText = 'لا توجد بيانات في هذه الفترة.',
    this.lead = 0,
    required this.main,
  });

  /// على الشاشة كل صف سطر: العمود [lead] اسمه، و[main] قيمته، والباقي تحته.
  final int lead;
  final int main;

  final String title;
  final List<ReportColumn> columns;
  final List<List<String>> rows;

  /// سطر الإجمالي (اختياري).
  final List<String>? footer;
  final String emptyText;
}

/// فترة تقرير [fromMs, toMs) بالتوقيت المحلي.
class ReportPeriod {
  ReportPeriod(this.fromMs, this.toMs) {
    if (toMs <= fromMs) {
      throw ArgumentError('نهاية الفترة يجب أن تكون بعد بدايتها');
    }
  }

  /// من يوم إلى يوم (شاملين) بالتاريخ المحلي.
  factory ReportPeriod.days(String fromDate, String toDate) {
    final a = DateTime.parse(fromDate);
    final b = DateTime.parse(toDate);
    return ReportPeriod(
      DateTime(a.year, a.month, a.day).millisecondsSinceEpoch,
      DateTime(b.year, b.month, b.day + 1).millisecondsSinceEpoch,
    );
  }

  factory ReportPeriod.day(String date) => ReportPeriod.days(date, date);

  factory ReportPeriod.month(String anyDateInMonth) =>
      ReportPeriod.days(monthStart(anyDateInMonth), monthEnd(anyDateInMonth));

  final int fromMs;
  final int toMs;

  String get fromDate => localDateOf(fromMs);

  /// آخر يوم في الفترة (شامل).
  String get toDate => localDateOf(toMs - 1);

  bool get isSingleDay => fromDate == toDate;

  bool get isWholeMonth =>
      fromDate == monthStart(fromDate) && toDate == monthEnd(fromDate);

  int get dayCount => daysInclusive(fromDate, toDate);

  String get label {
    if (isSingleDay) return fullDayText(fromDate);
    if (isWholeMonth) return monthText(fromDate);
    return 'من ${dateText(fromDate)} إلى ${dateText(toDate)}';
  }
}

/// مبلغ للجداول (بدون رمز العملة، والعمود يذكر ₪).
String amountCell(Money m) => m.toCell();

String timeOf(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  return '${d.hour.toString().padLeft(2, '0')}:'
      '${d.minute.toString().padLeft(2, '0')}';
}

String dateTimeOf(int ms) => '${localDateOf(ms)} ${timeOf(ms)}';
