/// من ينفذ العملية وعلى أي جهاز وبأي صلاحية. يُختم على كل سجل.
class SessionContext {
  const SessionContext({
    required this.userId,
    required this.deviceId,
    this.role = 'cashier',
    this.permissions,
    this.readOnly = false,
  });

  /// انتهى تفعيل التطبيق: العرض مسموح والتسجيل ممنوع.
  final bool readOnly;

  final String userId;
  final String deviceId;

  /// owner | pharmacist | cashier
  final String role;

  /// صلاحيات مخصصة حددها المالك لهذا المستخدم (أسماء Permission).
  /// null = صلاحيات الدور الافتراضية.
  final Set<String>? permissions;
}

extension SessionContextCopy on SessionContext {
  SessionContext copyWithDevice(String deviceId) => SessionContext(
    userId: userId,
    deviceId: deviceId,
    role: role,
    permissions: permissions,
    readOnly: readOnly,
  );
  SessionContext withRole(String role) => SessionContext(
    userId: userId,
    deviceId: deviceId,
    role: role,
    readOnly: readOnly,
  );
}
