import 'package:drift/drift.dart';

import 'common.dart';

/// الموظفون (بيانات أساسية).
class Employees extends Table with RecordColumns, MasterColumns {
  TextColumn get name => text().withLength(min: 1, max: 200)();
  TextColumn get phone => text().nullable()();
  TextColumn get hireDate => text().withLength(min: 10, max: 10)();
}

/// شروط الأجر بتاريخ سريان. تغيير طريقة الأجر = سجل جديد يسري من تاريخه،
/// والسجلات القديمة تبقى كما هي وتُطبق على فتراتها فقط.
class EmployeePayTerms extends Table with RecordColumns {
  TextColumn get employeeId => text().references(Employees, #id)();

  /// daily | weekly | monthly | hourly
  TextColumn get payType => text()();
  IntColumn get rate => integer()();
  TextColumn get effectiveFrom => text().withLength(min: 10, max: 10)();

  @override
  List<Set<Column<Object>>> get uniqueKeys => [
    {employeeId, effectiveFrom},
  ];

  @override
  List<String> get customConstraints => [
    "CHECK (pay_type IN ('daily','weekly','monthly','hourly'))",
    'CHECK (rate > 0)',
  ];
}

/// أحداث الحضور والانصراف (ثابتة؛ التصحيح بحدث عكسي).
class AttendanceEvents extends Table with RecordColumns {
  TextColumn get employeeId => text().references(Employees, #id)();

  /// check_in | check_out
  TextColumn get kind => text()();
  IntColumn get at => integer()();
  TextColumn get reversesId =>
      text().nullable().unique().references(AttendanceEvents, #id)();

  @override
  List<String> get customConstraints => [
    "CHECK (kind IN ('check_in','check_out'))",
  ];
}

/// دفتر حساب الموظف: استحقاق، سلفة، خصم، دفعة، عكس.
class EmployeeLedger extends Table with RecordColumns {
  TextColumn get employeeId => text().references(Employees, #id)();

  /// earning | advance | deduction | payment | reversal
  TextColumn get type => text()();
  IntColumn get amount => integer()();
  TextColumn get periodFrom => text().nullable()();
  TextColumn get periodTo => text().nullable()();
  TextColumn get payTermId =>
      text().nullable().references(EmployeePayTerms, #id)();
  TextColumn get paymentId => text().nullable()();
  TextColumn get reversesId =>
      text().nullable().unique().references(EmployeeLedger, #id)();
  TextColumn get note => text().nullable()();

  @override
  List<String> get customConstraints => [
    "CHECK (type IN ('earning','advance','deduction','payment','reversal'))",
    'CHECK (amount > 0)',
    "CHECK (type <> 'reversal' OR reverses_id IS NOT NULL)",
  ];
}
