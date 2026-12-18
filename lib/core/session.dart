/// من ينفذ العملية وعلى أي جهاز. يُختم على كل سجل.
class SessionContext {
  const SessionContext({required this.userId, required this.deviceId});

  final String userId;
  final String deviceId;
}

extension SessionContextCopy on SessionContext {
  SessionContext copyWithDevice(String deviceId) =>
      SessionContext(userId: userId, deviceId: deviceId);
}
