import 'dart:async';

import 'package:flutter/foundation.dart';

import 'sync_engine.dart';

class SyncRunnerState {
  const SyncRunnerState({this.running = false, this.last, this.lastRunAt});

  final bool running;
  final SyncRunResult? last;
  final DateTime? lastRunAt;
}

/// يشغّل المزامنة تلقائيًا: عند عودة الاتصال، ودوريًا، وعند الطلب.
class SyncRunner {
  SyncRunner(
    this.engine, {
    required this.connectivityChanges,
    this.interval = const Duration(minutes: 1),
    this.pullEvery = const Duration(minutes: 1),
  });

  /// السحب بلا جديد يكلّف قراءتين فقط (خطة Spark: 50 ألف قراءة يوميًا).
  final Duration pullEvery;
  DateTime? _lastPull;

  final SyncEngine engine;
  final Stream<bool> connectivityChanges;
  final Duration interval;

  final state = ValueNotifier(const SyncRunnerState());
  StreamSubscription<bool>? _sub;
  Timer? _timer;

  void start() {
    _sub = connectivityChanges.listen((online) {
      if (online) syncNow();
    });
    _timer = Timer.periodic(interval, (_) => syncNow());
    syncNow();
  }

  /// [force] يسحب من السحابة الآن مهما كان وقت آخر سحب.
  Future<SyncRunResult> syncNow({bool force = false}) async {
    if (state.value.running) return const SyncRunResult(SyncRunStatus.busy);
    state.value = SyncRunnerState(
      running: true,
      last: state.value.last,
      lastRunAt: state.value.lastRunAt,
    );
    SyncRunResult result;
    try {
      final now = DateTime.now();
      final pull =
          force || _lastPull == null || now.difference(_lastPull!) >= pullEvery;
      result = await engine.syncAll(pull: pull);
      if (pull && result.status == SyncRunStatus.completed) _lastPull = now;
    } catch (e) {
      result = SyncRunResult(SyncRunStatus.failed, error: e.toString());
    }
    state.value = SyncRunnerState(
      running: false,
      last: result,
      lastRunAt: DateTime.now(),
    );
    return result;
  }

  void dispose() {
    _sub?.cancel();
    _timer?.cancel();
    state.dispose();
  }
}
