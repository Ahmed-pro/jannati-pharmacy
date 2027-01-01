import 'package:material_ui/material_ui.dart';

import '../core/permissions.dart';
import '../core/session.dart';

/// أقسام التطبيق.
enum Section {
  dashboard('الرئيسية', Icons.home_outlined),
  sales('البيع', Icons.point_of_sale),
  inventory('الأدوية', Icons.medication_outlined),
  purchases('المشتريات', Icons.local_shipping_outlined),
  customers('الزبائن', Icons.people_alt_outlined),
  suppliers('الموردون', Icons.store_outlined),
  cashbox('الصندوق', Icons.account_balance_wallet_outlined),
  expenses('المصروفات', Icons.request_quote_outlined),
  employees('الموظفون', Icons.badge_outlined),
  medical('المعلومات الطبية', Icons.medical_information_outlined),
  reports('التقارير', Icons.bar_chart_outlined),
  settings('الإعدادات', Icons.settings_outlined);

  const Section(this.label, this.icon);

  final String label;
  final IconData icon;
}

/// الأقسام التي في الشريط السفلي بالترتيب. غيرها يُفتح من الرئيسية.
const tabSections = [
  Section.dashboard,
  Section.inventory,
  Section.sales,
  Section.customers,
  Section.cashbox,
];

/// هل يظهر القسم لهذا المستخدم حسب صلاحياته.
bool sectionAllowed(Section s, SessionContext ctx) => switch (s) {
  Section.sales => can(ctx, Permission.sell),
  Section.purchases ||
  Section.suppliers => can(ctx, Permission.managePurchases),
  Section.cashbox => can(ctx, Permission.viewCashbox),
  Section.expenses => can(ctx, Permission.manageExpenses),
  Section.employees =>
    can(ctx, Permission.manageAttendance) || can(ctx, Permission.managePayroll),
  Section.medical =>
    can(ctx, Permission.editMedical) || can(ctx, Permission.approveMedical),
  Section.reports => can(ctx, Permission.viewReports),
  _ => true,
};
