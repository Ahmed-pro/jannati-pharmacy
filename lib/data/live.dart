import 'dart:async';

import 'package:drift/drift.dart';

/// يعيد تحميل [load] كلما تغيّر أحد [tables].
///
/// يسمع التغييرات قبل أول تحميل، فلا يضيع ما حدث أثناءه. وما يصل دفعة واحدة
/// (كالمزامنة) يُحمَّل مرة واحدة بعدها، لا مرة لكل سجل.
Stream<T> liveQuery<T>(
  DatabaseConnectionUser db,
  List<ResultSetImplementation<dynamic, dynamic>> tables,
  Future<T> Function() load,
) {
  late final StreamController<T> out;
  StreamSubscription<void>? updates;
  var busy = false;
  var dirty = false;

  Future<void> run() async {
    if (busy) {
      dirty = true;
      return;
    }
    busy = true;
    do {
      dirty = false;
      try {
        final v = await load();
        if (out.hasListener) out.add(v);
      } catch (e, st) {
        if (out.hasListener) out.addError(e, st);
      }
    } while (dirty && out.hasListener);
    busy = false;
  }

  out = StreamController<T>(
    onListen: () {
      updates = db
          .tableUpdates(TableUpdateQuery.onAllTables(tables))
          .listen((_) => run());
      run();
    },
    onCancel: () => updates?.cancel(),
  );
  return out.stream;
}
