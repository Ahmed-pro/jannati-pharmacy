import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../core/money.dart';
import '../../../core/units.dart';
import '../../../data/db/database.dart';
import '../../../data/repo/health_service.dart';
import '../../../data/repo/medicines_repo.dart';
import '../../../data/repo/stock_service.dart';
import '../../theme.dart';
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
              'التكلفة تُحسب من سعر الشراء المكتوب في كل دواء. '
              'أسعار البيع والكميات والفواتير لا تتغير.',
          confirm: 'صحّح الكل',
        ) ||
        !mounted) {
      return;
    }
    setState(() => _busy = true);
    final ok = await runGuarded(context, () => s.health.fixAll(ctx));
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) {
      showSuccess(context, 'صُحّحت الأرباح');
      await _load();
    }
  }

  /// أول 50 فقط، والباقي عدد.
  Widget _section<T>(
    String title,
    String hint,
    List<T> all,
    Widget Function(T) row,
  ) => Padding(
    padding: const EdgeInsets.only(top: 20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ShelfTitle('$title (${all.length})'),
        Text(hint, style: context.texts.bodyMedium),
        Shelf(
          margin: const EdgeInsets.only(top: 8),
          children: [
            for (final x in all.take(50)) row(x),
            if (all.length > 50)
              ListTile(title: Text('و${all.length - 50} غيرها')),
          ],
        ),
      ],
    ),
  );

  Widget _card(Medicine m) {
    final u = HealthService.badUnit(m.saleUnits, Money(m.purchasePrice));
    return ListTile(
      title: Text(bidi(m.tradeName)),
      subtitle: u == null
          ? null
          : Text(
              '${u.name.isEmpty ? '' : 'ال${u.name}: '}'
              'شراء ${m.costOf(u.factor).format()}، بيع ${u.price.format()}',
            ),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => _open(MedicineFormScreen(existing: m)),
    );
  }

  Widget _sale(LossLine l) => ListTile(
    title: Text(bidi(l.medicineName)),
    subtitle: Text(
      '${dateTimeText(l.line.createdAt)}\n'
      'بيع ${Money(l.line.lineTotal).format()}، التكلفة ${l.cost.format()}'
      '${l.cardCost == null ? '' : '، والصحيح ${l.cardCost!.format()}'}',
    ),
    trailing: const Icon(Icons.chevron_right),
    onTap: () => _open(InvoiceDetailScreen(invoiceId: l.line.invoiceId)),
  );

  @override
  Widget build(BuildContext context) {
    final r = _r;
    return Scaffold(
      appBar: const BoxBar(title: 'فحص الأرباح والكميات'),
      bottomNavigationBar: r == null || !r.canFix
          ? null
          : BottomAction(
              top: !r.recovered.isPositive
                  ? null
                  : Text(
                      'الربح المسجل يزيد ${r.recovered.format()} بعد التصحيح',
                      textAlign: TextAlign.center,
                      style: context.texts.bodyMedium,
                    ),
              child: SaveButton(
                label: 'صحّح الكل',
                busy: _busy,
                onPressed: () => _fix(r),
              ),
            ),
      body: r == null
          ? const Center(child: CircularProgressIndicator())
          : r.ok
          ? const EmptyState(
              icon: Icons.task_alt,
              text: 'كل شيء سليم',
              hint: 'لا مبيعات بخسارة، ولا كميات بالسالب، ولا باركود مكرر.',
            )
          : ListView(
              padding: pagePadding(context),
              children: [
                if (r.cards.isNotEmpty)
                  _section(
                    'سعر الشراء أكبر من البيع',
                    'صحّح هذه أولًا: افتح الدواء وعدّل السعر أو الوحدة.',
                    r.cards,
                    _card,
                  ),
                if (r.negative.isNotEmpty)
                  _section(
                    'كمية بالسالب',
                    'افتح الدواء واكتب الموجود على الرف.',
                    r.negative,
                    _card,
                  ),
                if (r.sameBarcode.isNotEmpty)
                  _section(
                    'نفس الباركود لأكثر من دواء',
                    'غالبًا أُضيف الدواء على جهازين. انقل الكمية لواحد منهما '
                        'وأخفِ الثاني، أو صحّح الباركود.',
                    r.sameBarcode,
                    (m) => ListTile(
                      title: Text(bidi(m.tradeName)),
                      subtitle: Text('الباركود ${m.barcode}'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () =>
                          _open(MedicineDetailScreen(medicineId: m.id)),
                    ),
                  ),
                if (r.batches.isNotEmpty)
                  _section(
                    'كميات تكلفتها غلط',
                    'تُصحّح من سعر الشراء المكتوب في الدواء.',
                    r.batches,
                    (x) => ListTile(
                      title: Text(bidi(x.medicine.tradeName)),
                      subtitle: Text(
                        '${describeQty(x.batch.qty, x.medicine.saleUnits)}، '
                        'التكلفة ${x.batch.unitCost.format()}، والصحيح '
                        '${Money(x.medicine.purchasePrice).format()}',
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () =>
                          _open(MedicineFormScreen(existing: x.medicine)),
                    ),
                  ),
                if (r.fixable.isNotEmpty)
                  _section(
                    'مبيعات ربحها غلط',
                    'تكلفتها المسجلة أكبر من سعر الشراء المكتوب في الدواء.',
                    r.fixable.toList(),
                    _sale,
                  ),
                if (r.other.isNotEmpty)
                  _section(
                    'مبيعات بخسارة',
                    'بيعت بأقل من سعر الشراء. إن كان السعر غلط عدّل الدواء '
                        'أو الفاتورة.',
                    r.other.toList(),
                    _sale,
                  ),
              ],
            ),
    );
  }
}
