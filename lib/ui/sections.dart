import 'package:material_ui/material_ui.dart';

import '../core/permissions.dart';
import '../core/session.dart';

/// أقسام التطبيق ومرحلة تنفيذ كل منها.
enum Section {
  dashboard('الرئيسية', Icons.space_dashboard_outlined, 1),
  sales('البيع', Icons.point_of_sale, 2),
  inventory('الأدوية والمخزون', Icons.medication_outlined, 2),
  purchases('المشتريات', Icons.local_shipping_outlined, 2),
  customers('الزبائن والديون', Icons.people_alt_outlined, 3),
  suppliers('الموردون', Icons.store_outlined, 2),
  cashbox('الصندوق', Icons.account_balance_wallet_outlined, 3),
  expenses('المصروفات', Icons.receipt_long_outlined, 3),
  employees('الموظفون والرواتب', Icons.badge_outlined, 3),
  medical('المعلومات الطبية', Icons.medical_information_outlined, 4),
  reports('التقارير', Icons.bar_chart_outlined, 4),
  settings('الإعدادات', Icons.settings_outlined, 1);

  const Section(this.label, this.icon, this.phase);

  final String label;
  final IconData icon;

  /// المرحلة التي يُبنى فيها القسم.
  final int phase;

  bool get isAvailable => phase <= currentPhase;
}

/// المرحلة الحالية من خطة التنفيذ.
const currentPhase = 4;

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
