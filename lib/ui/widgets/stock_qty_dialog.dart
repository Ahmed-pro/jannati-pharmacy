import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/units.dart';

/// كمية بالوحدة الأساسية والسبب.
typedef StockQty = ({int qty, String reason});

/// يسأل عن كمية بخانة لكل وحدة (علبة، شريط، حبة) ويحسب المجموع لحاله،
/// فلا يحتاج المستخدم ضرب عدد العلب بعدد الحبات.
Future<StockQty?> askStockQty(
  BuildContext context, {
  required String title,
  required List<SaleUnit> units,
  required List<String> reasons,
  int current = 0,
  bool prefill = true,
  int min = 0,
  int? max,
  String confirm = 'حفظ',
}) => showDialog<StockQty>(
  context: context,
  builder: (_) => _StockQtyDialog(
    title: title,
    units: [...units]..sort((a, b) => b.factor - a.factor),
    reasons: reasons,
    current: current,
    prefill: prefill,
    min: min,
    max: max,
    confirm: confirm,
  ),
);

class _StockQtyDialog extends StatefulWidget {
  const _StockQtyDialog({
    required this.title,
    required this.units,
    required this.reasons,
    required this.current,
    required this.prefill,
    required this.min,
    required this.max,
    required this.confirm,
  });
  final String title;

  /// من الأكبر للأصغر.
  final List<SaleUnit> units;
  final List<String> reasons;
  final int current;
  final bool prefill;
  final int min;
  final int? max;
  final String confirm;

  @override
  State<_StockQtyDialog> createState() => _StockQtyDialogState();
}

class _StockQtyDialogState extends State<_StockQtyDialog> {
  late final List<TextEditingController> _counts;
  late final _reason = TextEditingController(text: widget.reasons.first);
  String? _error;

  @override
  void initState() {
    super.initState();
    var left = widget.prefill && widget.current > 0 ? widget.current : 0;
    _counts = [
      for (final u in widget.units)
        () {
          final n = left ~/ u.factor;
          left %= u.factor;
          return TextEditingController(text: '$n');
        }(),
    ];
  }

  @override
  void dispose() {
    for (final c in _counts) {
      c.dispose();
    }
    _reason.dispose();
    super.dispose();
  }

  int _count(int i) => int.tryParse(_counts[i].text) ?? 0;

  int get _total {
    var t = 0;
    for (final (i, u) in widget.units.indexed) {
      t += _count(i) * u.factor;
    }
    return t;
  }

  void _step(int i, int by) => setState(() {
    final n = _count(i) + by;
    _counts[i].text = '${n < 0 ? 0 : n}';
    _error = null;
  });

  void _save() {
    final total = _total;
    final reason = _reason.text.trim();
    final max = widget.max;
    final error = total < widget.min
        ? 'اكتب الكمية'
        : max != null && total > max
        ? 'الموجود ${describeQty(max, widget.units)} فقط'
        : reason.isEmpty
        ? 'اكتب السبب'
        : null;
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    Navigator.pop(context, (qty: total, reason: reason));
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final base = widget.units.last;
    return AlertDialog(
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('الموجود الآن: ${describeQty(widget.current, widget.units)}'),
            for (final (i, u) in widget.units.indexed)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            u.name.isEmpty ? 'الكمية' : u.name,
                            style: t.textTheme.titleMedium,
                          ),
                          if (u.factor > 1)
                            Text(
                              '${u.factor} ${base.name}',
                              style: t.textTheme.bodySmall,
                            ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'إنقاص ${u.name}',
                      icon: const Icon(Icons.remove_circle_outline),
                      onPressed: () => _step(i, -1),
                    ),
                    SizedBox(
                      width: 72,
                      child: TextField(
                        key: ValueKey('qty-${u.name}'),
                        controller: _counts[i],
                        textAlign: TextAlign.center,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                          LengthLimitingTextInputFormatter(6),
                        ],
                        onTap: () => _counts[i].selection = TextSelection(
                          baseOffset: 0,
                          extentOffset: _counts[i].text.length,
                        ),
                        onChanged: (_) => setState(() => _error = null),
                      ),
                    ),
                    IconButton(
                      tooltip: 'زيادة ${u.name}',
                      icon: const Icon(Icons.add_circle_outline),
                      onPressed: () => _step(i, 1),
                    ),
                  ],
                ),
              ),
            if (widget.units.length > 1)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  'المجموع: $_total ${base.name}',
                  textAlign: TextAlign.center,
                  style: t.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              children: [
                for (final r in widget.reasons)
                  ChoiceChip(
                    label: Text(r),
                    selected: _reason.text == r,
                    showCheckmark: false,
                    onSelected: (_) => setState(() => _reason.text = r),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _reason,
              onChanged: (_) => setState(() => _error = null),
              decoration: const InputDecoration(labelText: 'السبب'),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _error!,
                  style: TextStyle(color: t.colorScheme.error),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('إلغاء'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size(100, 44)),
          onPressed: _save,
          child: Text(widget.confirm),
        ),
      ],
    );
  }
}
