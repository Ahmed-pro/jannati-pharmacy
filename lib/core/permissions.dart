import 'errors.dart';
import 'session.dart';

/// الصلاحيات حسب الدور.
enum Permission {
  sell('البيع'),
  giveDiscount('منح خصم'),
  manageInventory('إضافة وتعديل الأدوية وكمياتها'),
  managePurchases('المشتريات والموردون'),
  voidInvoices('إلغاء وتعديل الفواتير وتسجيل فاتورة قديمة'),
  viewPurchasePrice('رؤية سعر الشراء'),
  viewCosts('رؤية التكاليف والأرباح'),
  collectDebts('تحصيل الديون'),
  reversePayments('حذف وتصحيح الدفعات والمصروفات'),
  manageExpenses('المصروفات'),
  viewCashbox('رؤية الصندوق'),
  manageCash('الإيداع في الصندوق والسحب منه'),
  manageAttendance('الحضور والانصراف'),
  managePayroll('الرواتب والسلف'),
  backupData('النسخ الاحتياطي'),
  restoreData('استعادة نسخة احتياطية'),
  editMedical('كتابة المعلومات الطبية'),
  approveMedical('اعتماد المعلومات الطبية (صيدلي)'),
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
    Permission.viewPurchasePrice,
    Permission.viewCosts,
    Permission.collectDebts,
    Permission.reversePayments,
    Permission.manageExpenses,
    Permission.viewCashbox,
    Permission.manageAttendance,
    Permission.editMedical,
    Permission.approveMedical,
    Permission.backupData,
    Permission.viewReports,
    Permission.printerSettings,
  },
  'cashier': {
    Permission.sell,
    Permission.viewPurchasePrice,
    Permission.collectDebts,
  },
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
  if (custom != null) {
    return custom.contains(p.name) ||
        // من يرى التكاليف والأرباح يرى سعر الشراء (حسابات ما قبل 1.8).
        (p == Permission.viewPurchasePrice &&
            custom.contains(Permission.viewCosts.name));
  }
  return _rolePermissions[ctx.role]?.contains(p) ?? false;
}

/// صلاحيات العرض والنسخ الاحتياطي تبقى متاحة بعد انتهاء التفعيل.
const _readOnlyAllowed = {
  Permission.viewPurchasePrice,
  Permission.viewCosts,
  Permission.viewCashbox,
  Permission.viewReports,
  Permission.backupData,
  Permission.printerSettings,
};

/// كل عملية تسجيل أو تعديل تمر من هنا.
void requirePermission(SessionContext ctx, Permission p) {
  if (ctx.readOnly && !_readOnlyAllowed.contains(p)) {
    throw const BusinessException(
      'انتهى تفعيل التطبيق. بياناتك محفوظة للعرض، وللتسجيل أدخل كود '
      'التفعيل من الإعدادات',
    );
  }
  if (!can(ctx, p)) {
    throw BusinessException('ليس لديك صلاحية: ${p.label}');
  }
}
