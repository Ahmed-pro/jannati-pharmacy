import 'package:pharmaflow/auth/auth_gateway.dart';
import 'package:pharmaflow/cloud/cloud_backend.dart';
import 'package:pharmaflow/sync/remote_store.dart';

/// حسابات الصيدليات على الخادم، مشتركة بين الأجهزة.
class FakeCloudServer {
  final passwords = <String, String>{'ph@x.ps': 'secret1'};
  final accounts = <String, String>{};
  bool online = true;

  /// يحفظ ثم ينقطع قبل وصول التأكيد.
  bool dropAck = false;
}

class FakeCloudBackend implements CloudBackend {
  FakeCloudBackend(this.server);
  final FakeCloudServer server;

  @override
  String? currentId;

  void _check() {
    if (!server.online) throw RemoteUnavailableException('offline');
  }

  @override
  Future<String> signIn(String email, String password) async {
    _check();
    if (server.passwords[email] != password) throw const AuthFailure('خطأ');
    return currentId = 'pid-$email';
  }

  @override
  Future<void> signOut() async => currentId = null;

  @override
  Future<String?> fetchAccounts(String id) async {
    _check();
    return server.accounts[id];
  }

  @override
  Future<String> updateAccounts(
    String id,
    String Function(String? remote) merge,
  ) async {
    _check();
    final next = server.accounts[id] = merge(server.accounts[id]);
    if (server.dropAck) {
      server.dropAck = false;
      throw RemoteUnavailableException('dropped');
    }
    return next;
  }
}
