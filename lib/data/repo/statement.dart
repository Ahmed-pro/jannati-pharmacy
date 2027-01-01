import '../../core/money.dart';

/// سطر في كشف حساب (مورد، زبون، موظف) مع الرصيد الجاري.
class StatementEntry {
  const StatementEntry({
    required this.at,
    required this.description,
    required this.debit,
    required this.credit,
    required this.balance,
    this.sourceId,
    this.kind = '',
    this.note,
    this.removed = false,
    this.own = true,
    this.byName,
  });

  /// الموظف الذي سجّل العملية.
  final String? byName;
  final int at;
  final String description;

  /// يزيد المستحق.
  final Money debit;

  /// ينقص المستحق.
  final Money credit;
  final Money balance;
  final String? sourceId;

  /// نوع السطر (فاتورة، دفعة...) لاستخدام الشاشات.
  final String kind;
  final String? note;

  /// دفعة حُذفت: تبقى محفوظة ولا تُحسب في الرصيد.
  final bool removed;

  /// دفعة سُجلت وحدها، لا مع فاتورة، فتُحذف وحدها.
  final bool own;
}
