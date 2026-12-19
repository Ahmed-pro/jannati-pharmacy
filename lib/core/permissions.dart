import 'errors.dart';
import 'session.dart';

/// الصلاحيات حسب الدور.
enum Permission {
  sell('البيع'),
  giveDiscount('منح خصم'),
  manageInventory('إدارة الأصناف والمخزون'),
  managePurchases('المشتريات والموردون'),
  voidInvoices('إلغاء الفواتير'),
  viewCosts('عرض التكاليف والأرباح'),
  collectDebts('تحصيل الديون'),
  reversePayments('عكس الدفعات والمصروفات'),
  manageExpenses('المصروفات'),
  viewCashbox('عرض الصندوق'),
  manageCash('إيداع وسحب الصندوق'),
  manageAttendance('الحضور والانصراف'),
  managePayroll('الرواتب والسلف'),
  backupData('النسخ الاحتياطي'),
  restoreData('استعادة نسخة احتياطية'),
  viewReports('التقارير'),
  printerSettings('إعدادات الطباعة');

  const Permission(this.label);
  final String label;
}

const _rolePermissions = <String, Set<Permission>>{
  'owner': {...Permission.values},
  'pharmacist': {
    Permission.sell,
    Permission.giveDiscount,
    Permission.manageInventory,
    Permission.managePurchases,
    Permission.voidInvoices,
    Permission.viewCosts,
    Permission.collectDebts,
    Permission.reversePayments,
    Permission.manageExpenses,
    Permission.viewCashbox,
    Permission.manageAttendance,
    Permission.backupData,
    Permission.viewReports,
    Permission.printerSettings,
  },
  'cashier': {Permission.sell, Permission.collectDebts},
};

/// صلاحيات الدور الافتراضية (نقطة بداية عند إضافة موظف).
Set<Permission> defaultPermissions(String role) =>
    _rolePermissions[role] ?? const {};

/// تحويل الصلاحيات المخزنة (نص مفصول بفواصل) إلى مجموعة، وnull إن لم تُخصص.
Set<String>? parsePermissions(String? raw) =>
    raw?.split(',').where((e) => e.isNotEmpty).toSet();

String encodePermissions(Iterable<Permission> ps) =>
    ps.map((p) => p.name).join(',');

bool can(SessionContext ctx, Permission p) {
  if (ctx.role == 'owner') return true;
  final custom = ctx.permissions;
  if (custom != null) return custom.contains(p.name);
  return _rolePermissions[ctx.role]?.contains(p) ?? false;
}

void requirePermission(SessionContext ctx, Permission p) {
  if (!can(ctx, p)) {
    throw BusinessException('ليس لديك صلاحية: ${p.label}');
  }
}
