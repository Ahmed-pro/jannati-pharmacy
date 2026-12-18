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
    this.reversible = false,
  });
  final int at;
  final String description;

  /// يزيد المستحق.
  final Money debit;

  /// ينقص المستحق.
  final Money credit;
  final Money balance;
  final String? sourceId;

  /// نوع السطر (فاتورة، دفعة، عكس...) لاستخدام الشاشات.
  final String kind;

  /// قيد يمكن عكسه (دفعة لم تُعكس بعد).
  final bool reversible;
}
