import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/money.dart';
import '../../core/units.dart';
import '../theme.dart';
import 'common.dart';

/// كم شريط في العلبة وكم حبة في الشريط، وأسعارها المحسوبة من سعر العلبة.
class BoxSplitInput {
  final strips = TextEditingController();
  final perStrip = TextEditingController();
  final stripPrice = TextEditingController();
  final piecePrice = TextEditingController();
  bool _stripEdited = false;
  bool _pieceEdited = false;

  /// اسم أصغر وحدة عند التقسيم لحبات.
  String pieceName = 'حبة';

  /// أكبر وحدة: علبة (فيها شرائط وحبات) أو شريط (فيه حبات فقط).
  String top = 'علبة';

  /// يعبّئ التقسيم الحالي لصنف مقسّم.
  void load(List<SaleUnit> units, int box) {
    final strip = units.where((u) => u.name == 'شريط').firstOrNull;
    final base = units.firstWhere((u) => u.factor == 1);
    if (top != 'شريط' && strip != null && box % strip.factor == 0) {
      strips.text = '${box ~/ strip.factor}';
      stripPrice.text = strip.price.toInput();
    }
    if (base.name != 'شريط' && base.name != top) {
      perStrip.text = '${box ~/ (stripCount ?? 1)}';
      piecePrice.text = base.price.toInput();
    }
  }

  /// عدد الشرائط، أو null لعلبة من شريط واحد أو بدون شرائط.
  int? get stripCount {
    if (top == 'شريط') return null;
    final n = int.tryParse(strips.text) ?? 0;
    return n > 1 ? n : null;
  }

  /// كل حبات العلبة = الشرائط × حبات الشريط.
  int? get pieceCount {
    final n = int.tryParse(perStrip.text) ?? 0;
    return n > 1 ? n * (stripCount ?? 1) : null;
  }

  /// كم وحدة صغيرة في العلبة. 1 = تُباع كاملة فقط.
  int get factor => pieceCount ?? stripCount ?? 1;
  bool get splits => factor > 1;
  String get baseName => pieceCount != null ? pieceName : 'شريط';

  /// يعيد حساب السعرين، ويترك ما كتبه المستخدم بيده.
  void recalc(Money? box, {bool countsChanged = false}) {
    if (countsChanged) _stripEdited = _pieceEdited = false;
    void fill(TextEditingController c, int? parts, bool edited) {
      if (edited) return;
      c.text = parts == null || box == null || !box.isPositive
          ? ''
          : suggestPartPrice(box, parts).toInput();
    }

    fill(stripPrice, stripCount, _stripEdited);
    fill(piecePrice, pieceCount, _pieceEdited);
  }

  /// الوحدات من الأصغر للأكبر بعد تعبئة الأسعار.
  List<SaleUnit> units(Money box) => [
    if (pieceCount != null)
      SaleUnit(name: pieceName, factor: 1, price: _price(piecePrice)),
    if (stripCount != null)
      SaleUnit(
        name: 'شريط',
        factor: factor ~/ stripCount!,
        price: _price(stripPrice),
      ),
    SaleUnit(name: top, factor: factor, price: box),
  ];

  Money _price(TextEditingController c) =>
      Money.tryParse(c.text) ?? const Money.zero();

  void dispose() {
    for (final c in [strips, perStrip, stripPrice, piecePrice]) {
      c.dispose();
    }
  }
}

class BoxSplitFields extends StatelessWidget {
  const BoxSplitFields({
    super.key,
    required this.input,
    required this.salePrice,
    required this.onChanged,
    this.purchasePrice,
  });

  final BoxSplitInput input;

  /// سعرا العلبة. سعر الشراء null = لا يُعرض.
  final Money? salePrice;
  final Money? purchasePrice;
  final VoidCallback onChanged;

  Widget _count(TextEditingController c, String label) => TextFormField(
    controller: c,
    keyboardType: TextInputType.number,
    inputFormatters: [
      FilteringTextInputFormatter.digitsOnly,
      LengthLimitingTextInputFormatter(4),
    ],
    decoration: InputDecoration(labelText: label),
    onChanged: (_) {
      input.recalc(salePrice, countsChanged: true);
      onChanged();
    },
  );

  @override
  Widget build(BuildContext context) {
    final cost = purchasePrice;
    String part(int parts) =>
        Money((cost!.agorot * 2 + parts) ~/ (parts * 2)).format();
    final (strips, pieces) = (input.stripCount, input.pieceCount);
    final facts = joinText([
      if (strips != null && pieces != null)
        'ال${input.top} فيها $pieces ${input.pieceName}',
      if (cost != null && strips != null) 'شراء الشريط ${part(strips)}',
      if (cost != null && pieces != null)
        'شراء ال${input.pieceName} ${part(pieces)}',
    ]);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            if (input.top != 'شريط') ...[
              Expanded(child: _count(input.strips, 'كم شريط بالعلبة؟')),
              const SizedBox(width: 8),
            ],
            Expanded(child: _count(input.perStrip, 'كم حبة بالشريط؟')),
          ],
        ),
        if (input.splits) ...[
          const SizedBox(height: 12),
          Row(
            children: [
              if (input.stripCount != null)
                Expanded(
                  child: MoneyField(
                    controller: input.stripPrice,
                    label: 'سعر بيع الشريط',
                    allowZero: false,
                    onChanged: (_) => input._stripEdited = true,
                  ),
                ),
              if (input.stripCount != null && input.pieceCount != null)
                const SizedBox(width: 8),
              if (input.pieceCount != null)
                Expanded(
                  child: MoneyField(
                    controller: input.piecePrice,
                    label: 'سعر بيع الحبة',
                    allowZero: false,
                    onChanged: (_) => input._pieceEdited = true,
                  ),
                ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              [
                if (facts.isNotEmpty) facts,
                'سعر البيع محسوب من سعر ال${input.top}، وتقدر تغيّره.',
              ].join('\n'),
              style: context.texts.bodySmall,
            ),
          ),
        ],
      ],
    );
  }
}
