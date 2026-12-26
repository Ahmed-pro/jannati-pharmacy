import 'package:drift/drift.dart';

import '../ui/widgets/brand.dart';
import '../core/errors.dart';
import '../data/db/database.dart';

/// طريقة الطباعة على هذا الجهاز.
enum PrinterKind {
  system('طباعة النظام / PDF', 'أي طابعة يدعمها Android، أو حفظ PDF'),
  bluetooth(
    'طابعة حرارية Bluetooth',
    'تُقرن الطابعة من إعدادات Bluetooth أولًا',
  ),
  network(
    'طابعة حرارية Wi-Fi / شبكة',
    'عنوان IP الطابعة والمنفذ (غالبًا 9100)',
  );

  const PrinterKind(this.label, this.hint);
  final String label;
  final String hint;
}

/// إعدادات الطباعة وبيانات رأس الفاتورة.
///
/// تُحفظ في إعدادات هذا الجهاز فقط (لا تُزامن)، لأن كل جهاز قد يتصل
/// بطابعة مختلفة.
class PrintSettings {
  const PrintSettings({
    this.pharmacyName = brandName,
    this.pharmacyPhone = '',
    this.pharmacyAddress = '',
    this.footer = defaultFooter,
    this.kind = PrinterKind.system,
    this.paperMm = 58,
    this.btAddress = '',
    this.btName = '',
    this.host = '',
    this.port = 9100,
    this.autoPrint = false,
  });

  static const defaultFooter = 'شكرًا لزيارتكم، مع تمنياتنا بالشفاء العاجل';

  final String pharmacyName;
  final String pharmacyPhone;
  final String pharmacyAddress;
  final String footer;
  final PrinterKind kind;

  /// عرض ورق الطابعة الحرارية: 58 أو 80 ملم.
  final int paperMm;
  final String btAddress;
  final String btName;
  final String host;
  final int port;

  /// طباعة الفاتورة تلقائيًا بعد كل بيع.
  final bool autoPrint;

  static const _keys = (
    name: 'pharmacy.name',
    phone: 'pharmacy.phone',
    address: 'pharmacy.address',
    footer: 'print.footer',
    kind: 'print.kind',
    paper: 'print.paper_mm',
    btAddress: 'print.bt_address',
    btName: 'print.bt_name',
    host: 'print.host',
    port: 'print.port',
    auto: 'print.auto',
  );

  static Future<PrintSettings> load(AppDatabase db) async {
    final rows = await (db.select(
      db.appSettings,
    )..where((t) => t.key.like('print.%') | t.key.like('pharmacy.%'))).get();
    final m = {for (final r in rows) r.key: r.value};
    return PrintSettings(
      pharmacyName: m[_keys.name] ?? brandName,
      pharmacyPhone: m[_keys.phone] ?? '',
      pharmacyAddress: m[_keys.address] ?? '',
      footer: m[_keys.footer] ?? defaultFooter,
      kind: PrinterKind.values.firstWhere(
        (k) => k.name == m[_keys.kind],
        orElse: () => PrinterKind.system,
      ),
      paperMm: int.tryParse(m[_keys.paper] ?? '') == 80 ? 80 : 58,
      btAddress: m[_keys.btAddress] ?? '',
      btName: m[_keys.btName] ?? '',
      host: m[_keys.host] ?? '',
      port: int.tryParse(m[_keys.port] ?? '') ?? 9100,
      autoPrint: m[_keys.auto] == '1',
    );
  }

  /// يتحقق من الإعدادات قبل الحفظ.
  void validate() {
    switch (kind) {
      case PrinterKind.bluetooth when btAddress.trim().isEmpty:
        throw const BusinessException('اختر طابعة Bluetooth من القائمة');
      case PrinterKind.network:
        if (!RegExp(r'^[A-Za-z0-9.\-]+$').hasMatch(host.trim())) {
          throw const BusinessException(
            'أدخل عنوان IP الطابعة، مثل 192.168.1.50',
          );
        }
        if (port < 1 || port > 65535) {
          throw const BusinessException('رقم المنفذ غير صحيح');
        }
      default:
    }
    if (paperMm != 58 && paperMm != 80) {
      throw const BusinessException('عرض الورق 58 أو 80 ملم');
    }
  }

  Future<void> save(AppDatabase db) async {
    validate();
    await db.transaction(() async {
      final values = {
        _keys.name: pharmacyName.trim(),
        _keys.phone: pharmacyPhone.trim(),
        _keys.address: pharmacyAddress.trim(),
        _keys.footer: footer.trim(),
        _keys.kind: kind.name,
        _keys.paper: '$paperMm',
        _keys.btAddress: btAddress.trim(),
        _keys.btName: btName.trim(),
        _keys.host: host.trim(),
        _keys.port: '$port',
        _keys.auto: autoPrint ? '1' : '0',
      };
      for (final e in values.entries) {
        await db.setSetting(e.key, e.value);
      }
    });
  }

  PrintSettings copyWith({
    String? pharmacyName,
    String? pharmacyPhone,
    String? pharmacyAddress,
    String? footer,
    PrinterKind? kind,
    int? paperMm,
    String? btAddress,
    String? btName,
    String? host,
    int? port,
    bool? autoPrint,
  }) => PrintSettings(
    pharmacyName: pharmacyName ?? this.pharmacyName,
    pharmacyPhone: pharmacyPhone ?? this.pharmacyPhone,
    pharmacyAddress: pharmacyAddress ?? this.pharmacyAddress,
    footer: footer ?? this.footer,
    kind: kind ?? this.kind,
    paperMm: paperMm ?? this.paperMm,
    btAddress: btAddress ?? this.btAddress,
    btName: btName ?? this.btName,
    host: host ?? this.host,
    port: port ?? this.port,
    autoPrint: autoPrint ?? this.autoPrint,
  );
}
