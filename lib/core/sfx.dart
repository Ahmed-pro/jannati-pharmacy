import 'dart:async';

import 'package:audioplayers/audioplayers.dart';

import '../data/db/database.dart';

enum Sfx { scan, sale, saved, error }

/// أصوات التطبيق: بيب المسح، نغمة البيع، الحفظ، الخطأ.
///
/// مطفأة حتى تُستدعى [init] (فلا تعمل في الاختبارات)، والإعداد لكل جهاز
/// في app_settings تحت المفتاح `sounds.enabled`.
class Sounds {
  Sounds._();
  static final instance = Sounds._();

  static const _key = 'sounds.enabled';

  bool _ready = false;
  bool enabled = false;
  final _players = <Sfx, AudioPlayer>{};

  Future<void> init(AppDatabase db) async {
    final row = await (db.select(
      db.appSettings,
    )..where((t) => t.key.equals(_key))).getSingleOrNull();
    enabled = row?.value != '0';
    _ready = true;
    try {
      // لا نوقف موسيقى أو مكالمة على الجهاز من أجل بيب قصير.
      await AudioPlayer.global.setAudioContext(
        AudioContextConfig(focus: AudioContextConfigFocus.mixWithOthers)
            .build(),
      );
    } catch (_) {}
  }

  Future<void> setEnabled(AppDatabase db, bool v) async {
    enabled = v;
    await db
        .into(db.appSettings)
        .insertOnConflictUpdate(
          AppSettingsCompanion.insert(key: _key, value: v ? '1' : '0'),
        );
    if (v) play(Sfx.saved);
  }

  /// تشغيل صوت دون انتظار. أي خطأ من مشغّل الصوت يُتجاهل.
  void play(Sfx s) {
    if (!_ready || !enabled) return;
    unawaited(_play(s));
  }

  Future<void> _play(Sfx s) async {
    try {
      final p = _players[s] ??= AudioPlayer()..setReleaseMode(ReleaseMode.stop);
      await p.stop();
      await p.play(AssetSource('sounds/${s.name}.wav'), volume: 1);
    } catch (_) {}
  }
}
