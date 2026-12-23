import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../core/dates.dart';
import 'license.dart';

enum LicenseState {
  /// تثبيت جديد بلا كود: لا يفتح التطبيق.
  none,

  /// صيدلية كانت تعمل قبل نظام الأكواد: مهلة لإدخال الكود.
  grace,
  active,

  /// انتهى الاشتراك أو المهلة: البيانات تُعرض ولا يُسجل جديد.
  readOnly,
}

/// تفعيل التطبيق بكود مرتبط بالجهاز. كل التحقق على الجهاز دون إنترنت.
///
/// يُحفظ في ملف مستقل عن قاعدة البيانات: استعادة نسخة احتياطية لا تنقل
/// التفعيل لجهاز آخر ولا تلغيه من هذا الجهاز.
class LicenseService extends ChangeNotifier with WidgetsBindingObserver {
  LicenseService({
    required this.file,
    required this.deviceCode,
    this.publicKey = licensePublicKey,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  static const graceDays = 14;
  static const warnDays = 14;
  static const _channel = MethodChannel('jannati/device');

  final File file;
  final String deviceCode;
  final String publicKey;
  final DateTime Function() _now;

  LicenseState _state = LicenseState.none;
  LicenseState get state => _state;
  bool get isReadOnly => _state == LicenseState.readOnly;

  License? _license;
  License? get license => _license;
  int? _graceUntil;
  int _lastSeen = 0;
  String? _code;
  Timer? _timer;

  /// معرّف ثابت من نظام الجهاز. [fallback] إن لم يوفره النظام.
  static Future<String> hardwareId(Future<String> Function() fallback) async {
    try {
      final id = await _channel.invokeMethod<String>('hardwareId');
      if (id != null && id.isNotEmpty) return id;
    } on PlatformException {
      // نستخدم البديل.
    } on MissingPluginException {
      // نستخدم البديل.
    }
    return fallback();
  }

  /// [existingInstall] = على الجهاز حسابات من قبل نظام الأكواد.
  Future<void> load({required bool existingInstall}) async {
    try {
      final j = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      _code = j['code'] as String?;
      _graceUntil = j['grace_until'] as int?;
      _lastSeen = j['last_seen'] as int? ?? 0;
    } on FileSystemException {
      // أول تشغيل.
    } catch (_) {
      // ملف تالف: يُعامل كأول تشغيل.
    }
    if (_code case final code?) {
      try {
        final l = await readLicense(code, publicKey: publicKey);
        if (l.device == deviceCode) _license = l;
      } on LicenseException {
        // كود غير صالح: كأنه غير موجود.
      }
    }
    if (_license == null && _graceUntil == null && existingInstall) {
      _graceUntil = _now()
          .add(const Duration(days: graceDays))
          .millisecondsSinceEpoch;
    }
    await refresh();
  }

  /// متابعة الانتهاء والتطبيق مفتوح.
  void watch() {
    WidgetsBinding.instance.addObserver(this);
    _timer = Timer.periodic(const Duration(hours: 1), (_) => refresh());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  /// الوقت الحالي، ولا يرجع للخلف إن أُعيدت ساعة الجهاز (يوم سماح).
  int get _effectiveNow {
    final n = _now().millisecondsSinceEpoch;
    return n < _lastSeen - const Duration(days: 1).inMilliseconds
        ? _lastSeen
        : n;
  }

  /// الأيام الباقية للاشتراك أو المهلة، أو null لترخيص دائم.
  int? get daysLeft {
    final now = DateTime.fromMillisecondsSinceEpoch(_effectiveNow);
    final DateTime end;
    if (_license != null) {
      final e = _license!.expiry;
      if (e == null) return null;
      end = DateTime.parse(e);
    } else if (_graceUntil != null) {
      end = DateTime.fromMillisecondsSinceEpoch(_graceUntil!);
    } else {
      return null;
    }
    // UTC: اليوم 24 ساعة دائمًا رغم التوقيت الصيفي.
    return DateTime.utc(
      end.year,
      end.month,
      end.day,
    ).difference(DateTime.utc(now.year, now.month, now.day)).inDays;
  }

  Future<void> refresh() async {
    final now = _effectiveNow;
    if (now > _lastSeen) _lastSeen = now;
    final LicenseState next;
    if (_license case final l?) {
      final today = formatDate(DateTime.fromMillisecondsSinceEpoch(now));
      next = l.expiry == null || today.compareTo(l.expiry!) <= 0
          ? LicenseState.active
          : LicenseState.readOnly;
    } else if (_graceUntil case final g?) {
      next = now <= g ? LicenseState.grace : LicenseState.readOnly;
    } else {
      next = LicenseState.none;
    }
    final changed = next != _state;
    _state = next;
    if (next != LicenseState.none) await _save();
    if (changed) notifyListeners();
  }

  Future<void> _save() async {
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(
      jsonEncode({
        'code': _code,
        'grace_until': _graceUntil,
        'last_seen': _lastSeen,
      }),
      flush: true,
    );
    await tmp.rename(file.path);
  }

  /// يفعّل هذا الجهاز بالكود، أو يرمي [LicenseException] برسالة واضحة.
  Future<License> activate(String text) async {
    final code = extractCode(text);
    if (code == null) {
      throw const LicenseException(
        'الكود غير صحيح. انسخه كاملًا والصقه من جديد',
      );
    }
    final l = await readLicense(code, publicKey: publicKey);
    if (l.device != deviceCode) {
      throw LicenseException(
        'هذا الكود لجهاز آخر (${l.device}). اطلب كودًا لرقم هذا الجهاز',
      );
    }
    final today = formatDate(
      DateTime.fromMillisecondsSinceEpoch(_effectiveNow),
    );
    if (l.expiry != null && today.compareTo(l.expiry!) > 0) {
      throw LicenseException('انتهت صلاحية هذا الكود بتاريخ ${l.expiry}');
    }
    _license = l;
    _code = code;
    await refresh();
    notifyListeners();
    return l;
  }
}
