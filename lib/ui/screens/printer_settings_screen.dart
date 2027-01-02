import 'package:material_ui/material_ui.dart';

import '../../app_services.dart';
import '../../core/errors.dart';
import '../../core/permissions.dart';
import '../../printing/print_settings.dart';
import '../../printing/printer_service.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// بيانات رأس الفاتورة وإعداد الطابعة لهذا الجهاز.
class PrinterSettingsScreen extends StatefulWidget {
  const PrinterSettingsScreen({super.key});

  @override
  State<PrinterSettingsScreen> createState() => _PrinterSettingsScreenState();
}

class _PrinterSettingsScreenState extends State<PrinterSettingsScreen> {
  PrintSettings? _s;
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _address = TextEditingController();
  final _footer = TextEditingController();
  final _host = TextEditingController();
  final _port = TextEditingController();
  bool _busy = false;
  bool _changed = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_s == null) _load();
  }

  Future<void> _load() async {
    final s = await PrintSettings.load(AppScope.of(context).db);
    if (!mounted) return;
    _name.text = s.pharmacyName;
    _phone.text = s.pharmacyPhone;
    _address.text = s.pharmacyAddress;
    _footer.text = s.footer;
    _host.text = s.host;
    _port.text = '${s.port}';
    setState(() => _s = s);
  }

  @override
  void dispose() {
    for (final c in [_name, _phone, _address, _footer, _host, _port]) {
      c.dispose();
    }
    super.dispose();
  }

  PrintSettings get _current => _s!.copyWith(
    pharmacyName: _name.text,
    pharmacyPhone: _phone.text,
    pharmacyAddress: _address.text,
    footer: _footer.text,
    host: _host.text.trim(),
    port: int.tryParse(_port.text.trim()) ?? -1,
  );

  void _set(PrintSettings s) => setState(() {
    _s = s;
    _changed = true;
  });

  Future<void> _save() async {
    setState(() => _busy = true);
    final ok = await runGuarded(
      context,
      () => _current.save(AppScope.of(context).db),
    );
    if (!mounted) return;
    if (!ok) return setState(() => _busy = false);
    showSuccess(context, 'حُفظت إعدادات الطباعة');
    Navigator.of(context).pop();
  }

  Future<void> _test() async {
    setState(() => _busy = true);
    final ok = await runGuarded(
      context,
      () => AppScope.of(context).printer.printTest(_current),
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) showSuccess(context, 'أُرسلت فاتورة تجريبية للطابعة');
  }

  Future<void> _pickBluetooth() async {
    final picked = await showSheet<(String, String)>(
      context,
      title: 'اختر الطابعة',
      subtitle: 'الطابعات المربوطة بهذا الجوال',
      builder: (sheet) => FutureBuilder(
        future: BluetoothTransport.paired(),
        builder: (sheet, snap) {
          if (snap.hasError) {
            return EmptyState(
              icon: Icons.bluetooth_disabled,
              text: userMessage(snap.error!),
            );
          }
          final list = snap.data;
          if (list == null) {
            return const SizedBox(
              height: 160,
              child: Center(child: CircularProgressIndicator()),
            );
          }
          if (list.isEmpty) {
            return const EmptyState(
              icon: Icons.bluetooth_searching,
              text: 'لا توجد طابعة مربوطة بالجوال',
              hint:
                  'شغّل الطابعة، واربطها من إعدادات Bluetooth في الجوال. '
                  'الرمز غالبًا 0000 أو 1234.',
            );
          }
          return Column(
            children: [
              for (final d in list)
                SheetOption(
                  title: d.name,
                  subtitle: bidi(d.macAdress),
                  selected: d.macAdress == _s?.btAddress,
                  onTap: () => Navigator.pop(sheet, (d.macAdress, d.name)),
                ),
            ],
          );
        },
      ),
    );
    if (picked != null) {
      _set(_s!.copyWith(btAddress: picked.$1, btName: picked.$2));
    }
  }

  Widget _field(
    TextEditingController c,
    String label, {
    TextInputType? type,
    String? hint,
    bool ltr = false,
    int lines = 1,
  }) => TextField(
    controller: c,
    // نص صريح، فلا يفتح Enter سطرًا في خانة تلتف على أكثر من سطر.
    keyboardType: type ?? TextInputType.text,
    minLines: 1,
    maxLines: lines,
    textDirection: ltr ? TextDirection.ltr : null,
    textAlign: ltr ? TextAlign.right : TextAlign.start,
    decoration: InputDecoration(labelText: label, hintText: hint),
    onChanged: (_) => setState(() => _changed = true),
  );

  @override
  Widget build(BuildContext context) {
    final s = _s;
    if (!can(SessionScope.of(context), Permission.printerSettings)) {
      return const Scaffold(
        appBar: BoxBar(title: 'الطباعة وبيانات الفاتورة'),
        body: EmptyState(
          icon: Icons.lock_outline,
          text: 'إعدادات الطباعة ليست من صلاحياتك',
          hint: 'اطلبها من مالك الصيدلية.',
        ),
      );
    }
    return LeaveGuard(
      dirty: _changed && !_busy,
      child: Scaffold(
        appBar: const BoxBar(title: 'الطباعة وبيانات الفاتورة'),
        bottomNavigationBar: BottomAction(
          child: SaveButton(busy: _busy, onPressed: _changed ? _save : null),
        ),
        body: s == null
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: pagePadding(context, top: 14),
                children: [
                  Shelf(
                    title: 'أعلى الفاتورة',
                    margin: EdgeInsets.zero,
                    divided: false,
                    padding: const EdgeInsets.all(16),
                    children: [
                      _field(_name, 'اسم الصيدلية'),
                      const SizedBox(height: 12),
                      _field(_phone, 'الهاتف', type: TextInputType.phone),
                      const SizedBox(height: 12),
                      _field(_address, 'العنوان'),
                      const SizedBox(height: 12),
                      _field(_footer, 'سطر أسفل الفاتورة', lines: 3),
                    ],
                  ),
                  Shelf(
                    title: 'الطابعة',
                    divided: false,
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                    children: [
                      for (final k in PrinterKind.values)
                        SheetOption(
                          title: k.label,
                          subtitle: k.hint,
                          selected: k == s.kind,
                          onTap: () => _set(s.copyWith(kind: k)),
                        ),
                      if (s.kind == PrinterKind.bluetooth) ...[
                        const SizedBox(height: 4),
                        OutlinedButton(
                          onPressed: _busy ? null : _pickBluetooth,
                          child: Text(
                            s.btAddress.isEmpty
                                ? 'اختيار الطابعة'
                                : 'الطابعة: ${s.btName.isEmpty ? s.btAddress : s.btName}',
                          ),
                        ),
                        const SizedBox(height: 8),
                      ],
                      if (s.kind == PrinterKind.network) ...[
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              flex: 2,
                              child: _field(
                                _host,
                                'عنوان IP',
                                type: TextInputType.url,
                                hint: '192.168.1.50',
                                ltr: true,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: _field(
                                _port,
                                'المنفذ',
                                type: TextInputType.number,
                                ltr: true,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                      ],
                      if (s.kind != PrinterKind.system) ...[
                        const FieldLabel('عرض الورق', top: 8),
                        ChoiceRow<int>(
                          options: const {58: '58 ملم', 80: '80 ملم'},
                          selected: s.paperMm,
                          onChanged: (v) => _set(s.copyWith(paperMm: v)),
                        ),
                      ],
                    ],
                  ),
                  Shelf(
                    children: [
                      SwitchListTile(
                        value: s.autoPrint,
                        onChanged: (v) => _set(s.copyWith(autoPrint: v)),
                        title: const Text('طباعة الفاتورة بعد كل بيع'),
                        subtitle: const Text('بدون ضغط زر الطباعة'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  OutlinedButton(
                    onPressed: _busy ? null : _test,
                    child: const Text('طباعة فاتورة تجريبية'),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'إعدادات الطابعة لهذا الجهاز وحده، فقد يكون لكل جهاز '
                    'طابعة مختلفة.',
                    textAlign: TextAlign.center,
                    style: context.texts.bodySmall,
                  ),
                ],
              ),
      ),
    );
  }
}
