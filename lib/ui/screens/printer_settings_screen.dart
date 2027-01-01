import 'package:material_ui/material_ui.dart';

import '../../app_services.dart';
import '../../core/errors.dart';
import '../../core/permissions.dart';
import '../../printing/print_settings.dart';
import '../../printing/printer_service.dart';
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

  Future<void> _save() async {
    setState(() => _busy = true);
    final ok = await runGuarded(
      context,
      () => _current.save(AppScope.of(context).db),
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) showSuccess(context, 'تم حفظ إعدادات الطباعة');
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
    final picked = await showModalBottomSheet<(String, String)>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => FutureBuilder(
        future: BluetoothTransport.paired(),
        builder: (ctx, snap) {
          if (snap.hasError) {
            return EmptyState(
              icon: Icons.bluetooth_disabled,
              text: userMessage(snap.error!),
            );
          }
          if (!snap.hasData) {
            return const SizedBox(
              height: 160,
              child: Center(child: CircularProgressIndicator()),
            );
          }
          final list = snap.data!;
          if (list.isEmpty) {
            return const EmptyState(
              icon: Icons.bluetooth_searching,
              text:
                  'لا توجد طابعات مقترنة. اقرن الطابعة أولًا من إعدادات '
                  'Bluetooth في الجهاز (الرمز غالبًا 0000 أو 1234).',
            );
          }
          return ListView(
            shrinkWrap: true,
            children: [
              for (final d in list)
                ListTile(
                  leading: const Icon(Icons.print),
                  title: Text(d.name),
                  subtitle: Text(
                    d.macAdress,
                    textDirection: TextDirection.ltr,
                    textAlign: TextAlign.right,
                  ),
                  onTap: () => Navigator.pop(ctx, (d.macAdress, d.name)),
                ),
            ],
          );
        },
      ),
    );
    if (picked != null) {
      setState(
        () => _s = _s!.copyWith(btAddress: picked.$1, btName: picked.$2),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctx = SessionScope.of(context);
    final s = _s;
    if (!can(ctx, Permission.printerSettings)) {
      return Scaffold(
        appBar: AppBar(title: const Text('الطباعة')),
        body: const EmptyState(
          icon: Icons.lock_outline,
          text: 'إعدادات الطباعة للمالك والصيدلي.',
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('الطباعة وبيانات الفاتورة')),
      body: s == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(
                  'رأس الفاتورة',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _name,
                  decoration: const InputDecoration(labelText: 'اسم الصيدلية'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _phone,
                  keyboardType: TextInputType.phone,
                  decoration: const InputDecoration(labelText: 'الهاتف'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _address,
                  decoration: const InputDecoration(labelText: 'العنوان'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _footer,
                  decoration: const InputDecoration(
                    labelText: 'سطر أسفل الفاتورة',
                  ),
                ),
                const Divider(height: 32),
                Text('الطابعة', style: Theme.of(context).textTheme.titleMedium),
                RadioGroup<PrinterKind>(
                  groupValue: s.kind,
                  onChanged: (k) => setState(() => _s = s.copyWith(kind: k)),
                  child: Column(
                    children: [
                      for (final k in PrinterKind.values)
                        RadioListTile<PrinterKind>(
                          value: k,
                          title: Text(k.label),
                          subtitle: Text(k.hint),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Text('عرض الورق:'),
                    const SizedBox(width: 12),
                    SegmentedButton<int>(
                      segments: const [
                        ButtonSegment(value: 58, label: Text('58 ملم')),
                        ButtonSegment(value: 80, label: Text('80 ملم')),
                      ],
                      selected: {s.paperMm},
                      onSelectionChanged: (v) =>
                          setState(() => _s = s.copyWith(paperMm: v.first)),
                    ),
                  ],
                ),
                if (s.kind == PrinterKind.bluetooth) ...[
                  const SizedBox(height: 12),
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.bluetooth),
                      title: Text(
                        s.btAddress.isEmpty
                            ? 'لم تُختر طابعة بعد'
                            : (s.btName.isEmpty ? s.btAddress : s.btName),
                      ),
                      subtitle: s.btAddress.isEmpty
                          ? null
                          : Text(
                              s.btAddress,
                              textDirection: TextDirection.ltr,
                              textAlign: TextAlign.right,
                            ),
                      trailing: TextButton(
                        onPressed: _busy ? null : _pickBluetooth,
                        child: const Text('اختيار'),
                      ),
                    ),
                  ),
                ],
                if (s.kind == PrinterKind.network) ...[
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: TextField(
                          controller: _host,
                          textDirection: TextDirection.ltr,
                          textAlign: TextAlign.right,
                          keyboardType: TextInputType.url,
                          decoration: const InputDecoration(
                            labelText: 'عنوان IP',
                            hintText: '192.168.1.50',
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: _port,
                          textDirection: TextDirection.ltr,
                          textAlign: TextAlign.right,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'المنفذ',
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 8),
                SwitchListTile(
                  value: s.autoPrint,
                  onChanged: (v) =>
                      setState(() => _s = s.copyWith(autoPrint: v)),
                  title: const Text('طباعة الفاتورة تلقائيًا بعد كل بيع'),
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(52),
                  ),
                  onPressed: _busy ? null : _save,
                  icon: const Icon(Icons.save_outlined),
                  label: const Text('حفظ'),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                  ),
                  onPressed: _busy ? null : _test,
                  icon: const Icon(Icons.print_outlined),
                  label: const Text('طباعة فاتورة تجريبية'),
                ),
                const SizedBox(height: 12),
                Text(
                  'الإعدادات خاصة بهذا الجهاز. الفاتورة تُطبع كصورة، '
                  'فتظهر العربية صحيحة على أي طابعة حرارية تدعم ESC/POS.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
    );
  }
}
