import 'package:material_ui/material_ui.dart';

import '../../core/dates.dart';
import '../../core/units.dart';
import '../../data/repo/medicines_repo.dart';
import '../theme.dart';
import 'common.dart';

/// يسأل كم تلف من كمية بصلاحية واحدة، بخانة لكل وحدة (علبة، شريط، حبة)، ولماذا.
/// المنتهية تبدأ بكل الموجود منها. الكمية المعادة بالوحدة الأصغر.
Future<({int qty, String reason})?> askDamage(
  BuildContext context, {
  required BatchStock batch,
  required List<SaleUnit> units,
}) => showSheet(
  context,
  title: 'تسجيل تلف',
  subtitle:
      'الموجود ${describeQty(batch.qty, units)}، '
      '${batchText(batch.batchNo, batch.expiryDate)}',
  builder: (_) => _DamageForm(
    batch: batch,
    units: [...units]..sort((a, b) => b.factor - a.factor),
  ),
);

class _DamageForm extends StatefulWidget {
  const _DamageForm({required this.batch, required this.units});
  final BatchStock batch;

  /// من الأكبر للأصغر.
  final List<SaleUnit> units;

  @override
  State<_DamageForm> createState() => _DamageFormState();
}

class _DamageFormState extends State<_DamageForm> {
  late final bool _expired =
      widget.batch.expiryDate.compareTo(todayLocal()) < 0;
  final _reason = GlobalKey<ReasonFieldState>();
  late final List<int> _counts;
  String? _error;

  @override
  void initState() {
    super.initState();
    var left = _expired ? widget.batch.qty : 0;
    _counts = [
      for (final u in widget.units)
        () {
          final n = left ~/ u.factor;
          left %= u.factor;
          return n;
        }(),
    ];
  }

  int get _total {
    var t = 0;
    for (final (i, u) in widget.units.indexed) {
      t += _counts[i] * u.factor;
    }
    return t;
  }

  void _set(int i, int n) => setState(() {
    _counts[i] = n < 0 ? 0 : n;
    _error = null;
  });

  Future<void> _type(int i, String name) async {
    final n = await askInt(
      context,
      title: name.isEmpty ? 'الكمية التالفة' : 'كم $name تالفة؟',
      label: 'العدد',
      initial: _counts[i],
    );
    if (n != null && mounted) _set(i, n);
  }

  void _save() {
    final total = _total;
    final have = widget.batch.qty;
    if (total == 0 || total > have) {
      setState(
        () => _error = total == 0
            ? 'حدد كم تلف'
            : 'الموجود ${describeQty(have, widget.units)} فقط',
      );
      return;
    }
    final reason = _reason.currentState!.read();
    if (reason != null) Navigator.pop(context, (qty: total, reason: reason));
  }

  @override
  Widget build(BuildContext context) {
    final t = context.texts;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, u) in widget.units.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        u.name.isEmpty ? 'الكمية' : u.name,
                        style: t.titleMedium,
                      ),
                      if (u.factor > 1)
                        Text(
                          '${u.factor} ${widget.units.last.name}',
                          style: t.bodySmall,
                        ),
                    ],
                  ),
                ),
                QtyStepper(
                  text: '${_counts[i]}',
                  lessLabel: 'إنقاص ${u.name}'.trim(),
                  moreLabel: 'زيادة ${u.name}'.trim(),
                  onLess: _counts[i] == 0
                      ? null
                      : () => _set(i, _counts[i] - 1),
                  onMore: () => _set(i, _counts[i] + 1),
                  onText: () => _type(i, u.name),
                ),
              ],
            ),
          ),
        const FieldLabel('السبب', top: 6),
        ReasonField(
          key: _reason,
          reasons: [
            if (_expired) 'منتهي الصلاحية',
            'تالف',
            'مكسور',
            if (!_expired) 'منتهي الصلاحية',
          ],
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              _error!,
              style: t.bodyMedium?.copyWith(color: context.colors.error),
            ),
          ),
        const SizedBox(height: 20),
        FilledButton(
          style: dangerStyle(context),
          onPressed: _save,
          child: const Text('تسجيل التلف'),
        ),
      ],
    );
  }
}
