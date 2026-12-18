import 'package:drift/drift.dart';

/// يعيد تحميل [load] كلما تغيّر أحد [tables].
Stream<T> liveQuery<T>(
  DatabaseConnectionUser db,
  List<ResultSetImplementation<dynamic, dynamic>> tables,
  Future<T> Function() load,
) async* {
  yield await load();
  await for (final _ in db.tableUpdates(TableUpdateQuery.onAllTables(tables))) {
    yield await load();
  }
}
