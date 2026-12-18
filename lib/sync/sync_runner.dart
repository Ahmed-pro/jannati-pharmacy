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
    this.interval = const Duration(minutes: 2),
  });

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

  Future<SyncRunResult> syncNow() async {
    if (state.value.running) return const SyncRunResult(SyncRunStatus.busy);
    state.value = SyncRunnerState(
      running: true,
      last: state.value.last,
      lastRunAt: state.value.lastRunAt,
    );
    SyncRunResult result;
    try {
      result = await engine.pushPending();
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
