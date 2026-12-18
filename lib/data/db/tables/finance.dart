import 'package:drift/drift.dart';

import 'common.dart';

/// دفتر الحركات المالية الموحّد: كل مبلغ يدخل أو يخرج (نقدي أو إلكتروني)
/// هو سجل مستقل ثابت هنا، مرتبط بمصدره (فاتورة، مصروف، راتب...).
/// رصيد الصندوق = مجموع الحركات النقدية فقط.
class Payments extends Table with RecordColumns {
  /// in = قبض، out = صرف
  TextColumn get direction => text()();

  /// cash | palpay | jawwal_pay | bank_transfer | usdt
  TextColumn get method => text()();

  /// المبلغ بالأغورة، دائمًا موجب.
  IntColumn get amount => integer()();

  /// customer | supplier | employee | none
  TextColumn get partyType => text()();
  TextColumn get partyId => text().nullable()();

  /// sale | debt_collection | purchase | supplier_payment | expense | salary |
  /// employee_advance | cash_deposit | cash_withdrawal | opening_balance |
  /// reversal
  TextColumn get purpose => text()();
  TextColumn get sourceTable => text().nullable()();
  TextColumn get sourceId => text().nullable()();
  TextColumn get reversesId =>
      text().nullable().unique().references(Payments, #id)();

  /// وقت ضغط المستخدم على "وصلني الإشعار – إتمام الدفع" للدفع الإلكتروني.
  IntColumn get confirmedAt => integer().nullable()();

  /// قيمة USDT بوحدات المليون (6 خانات) إن وُجدت؛ amount يبقى بالشيكل.
  IntColumn get usdtMicro => integer().nullable()();
  TextColumn get note => text().nullable()();

  @override
  List<String> get customConstraints => [
    'CHECK (amount > 0)',
    "CHECK (direction IN ('in','out'))",
    "CHECK (method IN ('cash','palpay','jawwal_pay','bank_transfer','usdt'))",
    "CHECK (party_type IN ('customer','supplier','employee','none'))",
    "CHECK (party_type = 'none' OR party_id IS NOT NULL)",
    "CHECK (purpose IN ('sale','debt_collection','purchase','supplier_payment',"
        "'expense','salary','employee_advance','cash_deposit','cash_withdrawal',"
        "'opening_balance','reversal'))",
    "CHECK (purpose <> 'reversal' OR reverses_id IS NOT NULL)",
    "CHECK (method = 'cash' OR confirmed_at IS NOT NULL)",
  ];
}

/// تصنيفات المصروفات (بيانات أساسية).
class ExpenseCategories extends Table with RecordColumns, MasterColumns {
  TextColumn get name => text().withLength(min: 1, max: 100)();
}

/// المصروفات (ثابتة). الدفعة الفعلية تُسجل في payments بـ purpose=expense.
class Expenses extends Table with RecordColumns {
  TextColumn get categoryId => text().references(ExpenseCategories, #id)();
  IntColumn get amount => integer()();
  TextColumn get expenseDate => text().withLength(min: 10, max: 10)();
  TextColumn get description => text().nullable()();
  TextColumn get reversesId =>
      text().nullable().unique().references(Expenses, #id)();

  @override
  List<String> get customConstraints => ['CHECK (amount > 0)'];
}
