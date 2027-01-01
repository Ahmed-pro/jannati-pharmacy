import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../core/money.dart';
import '../../../core/units.dart';
import '../../../data/db/database.dart';
import '../../../data/repo/health_service.dart';
import '../../../data/repo/medicines_repo.dart';
import '../../../data/repo/stock_service.dart';
import '../../widgets/common.dart';
import '../sales/invoice_detail_screen.dart';
import 'medicine_detail_screen.dart';
import 'medicine_form_screen.dart';

/// يعرض سبب الربح بالسالب والكميات الغلط، ويصحّحها أو يفتح مكان تصحيحها.
class HealthScreen extends StatefulWidget {
  const HealthScreen({super.key});

  @override
  State<HealthScreen> createState() => _HealthScreenState();
}

class _HealthScreenState extends State<HealthScreen> {
  HealthReport? _r;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    HealthReport? r;
    await runGuarded(
      context,
      () async => r = await AppScope.of(context).health.check(),
    );
    if (mounted && r != null) setState(() => _r = r);
  }

  Future<void> _open(Widget screen) async {
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => screen));
    if (mounted) await _load();
  }

  Future<void> _fix(HealthReport r) async {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    if (!await confirmDialog(
          context,
          title: 'تصحيح الأرباح',
          message:
              'التكلفة تُحسب من سعر الشراء المكتوب في بطاقة كل دواء. '
              'أسعار البيع والكميات والفواتير لا تتغير.',
          confirm: 'صحّح',
        ) ||
        !mounted) {
      return;
    }
    setState(() => _busy = true);
    final ok = await runGuarded(context, () => s.health.fixAll(ctx));
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) {
      showSuccess(context, 'تم التصحيح');
      await _load();
    }
  }

  Widget _section(String title, String hint, List<Widget> children) => Card(
    margin: const EdgeInsets.only(top: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          title: Text(
            title,
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          subtitle: Text(hint),
        ),
        ...children,
      ],
    ),
  );

  /// أول 50 فقط، والباقي عدد.
  List<Widget> _some<T>(List<T> all, Widget Function(T) tile) => [
    for (final x in all.take(50)) tile(x),
    if (all.length > 50) ListTile(title: Text('و${all.length - 50} غيرها')),
  ];

  Widget _card(Medicine m) {
    final u = HealthService.badUnit(m.saleUnits, Money(m.purchasePrice));
    return ListTile(
      title: Text(m.tradeName),
      subtitle: u == null
          ? null
          : Text(
              '${u.name.isEmpty ? '' : '${u.name}: '}'
              'شراء ${m.costOf(u.factor).format()} • بيع ${u.price.format()}',
            ),
      trailing: const Icon(Icons.edit_outlined),
      onTap: () => _open(MedicineFormScreen(existing: m)),
    );
  }

  Widget _sale(LossLine l) => ListTile(
    title: Text(bidi(l.medicineName)),
    subtitle: Text(
      '${formatDateTime(l.line.createdAt)}\n'
      'بيع ${Money(l.line.lineTotal).format()} • تكلفة ${l.cost.format()}'
      '${l.cardCost == null ? '' : '، والصحيح ${l.cardCost!.format()}'}',
    ),
    isThreeLine: true,
    onTap: () => _open(InvoiceDetailScreen(invoiceId: l.line.invoiceId)),
  );

  @override
  Widget build(BuildContext context) {
    final r = _r;
    return Scaffold(
      appBar: AppBar(title: const Text('فحص الأرباح والمخزون')),
      body: r == null
          ? const Center(child: CircularProgressIndicator())
          : r.ok
          ? const EmptyState(
              icon: Icons.check_circle_outline,
              text: 'كل شيء سليم: لا مبيعات بخسارة ولا كميات بالسالب ولا باركود مكرر',
            )
          : ListView(
              padding: const EdgeInsets.all(12),
              children: [
                if (r.canFix) ...[
                  FilledButton.icon(
                    onPressed: _busy ? null : () => _fix(r),
                    icon: const Icon(Icons.auto_fix_high),
                    label: const Text('صحّح الكل'),
                  ),
                  if (r.recovered.isPositive)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        'الربح المسجل سيزيد ${r.recovered.format()}',
                        textAlign: TextAlign.center,
                      ),
                    ),
                ],
                if (r.cards.isNotEmpty)
                  _section(
                    'سعر الشراء أكبر من البيع (${r.cards.length})',
                    'صحّح هذه أولًا: افتح الدواء وعدّل السعر أو الوحدة',
                    _some(r.cards, _card),
                  ),
                if (r.negative.isNotEmpty)
                  _section(
                    'كمية بالسالب (${r.negative.length})',
                    'افتح الدواء واكتب الموجود على الرف',
                    _some(r.negative, _card),
                  ),
                if (r.sameBarcode.isNotEmpty)
                  _section(
                    'نفس الباركود لأكثر من دواء (${r.sameBarcode.length})',
                    'غالبًا أُضيف الدواء على جهازين. انقل الكمية لواحد منهم '
                        'وأرشف الثاني، أو صحّح الباركود',
                    _some(
                      r.sameBarcode,
                      (m) => ListTile(
                        title: Text(m.tradeName),
                        subtitle: Text('الباركود ${m.barcode}'),
                        onTap: () =>
                            _open(MedicineDetailScreen(medicineId: m.id)),
                      ),
                    ),
                  ),
                if (r.batches.isNotEmpty)
                  _section(
                    'كميات تكلفتها غلط (${r.batches.length})',
                    'تُصحّح من سعر الشراء في البطاقة',
                    _some(
                      r.batches,
                      (x) => ListTile(
                        title: Text(x.medicine.tradeName),
                        subtitle: Text(
                          '${describeQty(x.batch.qty, x.medicine.saleUnits)} • '
                          'التكلفة ${x.batch.unitCost.format()}، والصحيح '
                          '${Money(x.medicine.purchasePrice).format()}',
                        ),
                        onTap: () =>
                            _open(MedicineFormScreen(existing: x.medicine)),
                      ),
                    ),
                  ),
                if (r.fixable.isNotEmpty)
                  _section(
                    'مبيعات ربحها غلط (${r.fixable.length})',
                    'تكلفتها المسجلة أكبر من سعر الشراء في البطاقة',
                    _some(r.fixable.toList(), _sale),
                  ),
                if (r.other.isNotEmpty)
                  _section(
                    'مبيعات بخسارة (${r.other.length})',
                    'بيعت بأقل من سعر الشراء. إن كان السعر غلط عدّل البطاقة '
                        'أو الفاتورة',
                    _some(r.other.toList(), _sale),
                  ),
              ],
            ),
    );
  }
}
