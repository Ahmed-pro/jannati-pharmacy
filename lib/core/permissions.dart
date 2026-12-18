import 'errors.dart';
import 'session.dart';

/// الصلاحيات حسب الدور.
enum Permission {
  sell('البيع'),
  giveDiscount('منح خصم'),
  manageInventory('إدارة الأصناف والمخزون'),
  managePurchases('المشتريات والموردون'),
  voidInvoices('إلغاء الفواتير'),
  viewCosts('عرض التكاليف والأرباح');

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
  },
  'cashier': {Permission.sell},
};

bool can(SessionContext ctx, Permission p) =>
    _rolePermissions[ctx.role]?.contains(p) ?? false;

void requirePermission(SessionContext ctx, Permission p) {
  if (!can(ctx, p)) {
    throw BusinessException('ليس لديك صلاحية: ${p.label}');
  }
}
