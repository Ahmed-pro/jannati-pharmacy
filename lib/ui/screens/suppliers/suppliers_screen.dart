import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../core/money.dart';
import '../../../core/plural.dart';
import '../../../data/repo/suppliers_repo.dart';
import '../../widgets/common.dart';
import '../../widgets/live.dart';
import '../../widgets/search_scaffold.dart';
import '../customers/customers_screen.dart' show PartyBalance;
import 'supplier_detail_screen.dart';
import 'supplier_form_screen.dart';

/// الموردون وما لكل واحد.
class SuppliersScreen extends StatefulWidget {
  const SuppliersScreen({super.key});

  @override
  State<SuppliersScreen> createState() => _SuppliersScreenState();
}

class _SuppliersScreenState extends State<SuppliersScreen> {
  bool _hidden = false;

  void _add() => Navigator.of(
    context,
  ).push(MaterialPageRoute<void>(builder: (_) => const SupplierFormScreen()));

  void _open(SupplierSummary x) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => SupplierDetailScreen(supplierId: x.supplier.id),
    ),
  );

  Widget _row(SupplierSummary x) => ListTile(
    title: Text(bidi(x.supplier.name)),
    subtitle: x.supplier.phone == null
        ? null
        : Text(
            x.supplier.phone!,
            textDirection: TextDirection.ltr,
            textAlign: TextAlign.right,
          ),
    trailing: x.balance.isZero
        ? null
        : PartyBalance(x.balance, owes: 'المستحق له', owed: 'لك عنده'),
    onTap: () => _open(x),
  );

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return Live<List<SupplierSummary>>(
      watch: () => s.suppliers.watchAll(includeArchived: true),
      builder: (context, everyone) {
        final owed = [
          for (final x in everyone ?? const <SupplierSummary>[])
            if (x.balance.isPositive) x.balance,
        ];
        return SearchScaffold(
          title: 'الموردون',
          strength: Strength(
            everyone == null
                ? '—'
                : owed.fold(const Money.zero(), (a, b) => a + b).format(),
            label: owed.isEmpty
                ? 'لا مستحقات عليك'
                : 'عليك إلى ${afterWord(suppliersText(owed.length))}',
          ),
          hint: 'ابحث باسم المورد أو الهاتف',
          floatingActionButton: everyone == null || everyone.isEmpty
              ? null
              : FloatingActionButton.extended(
                  onPressed: _add,
                  icon: const Icon(Icons.add),
                  label: const Text('مورد جديد'),
                ),
          builder: (context, query) => Live<List<SupplierSummary>>(
            on: query,
            watch: () =>
                s.suppliers.watchAll(query: query, includeArchived: true),
            builder: (context, all) {
              if (all == null) {
                return const Center(child: CircularProgressIndicator());
              }
              if (all.isEmpty) {
                return EmptyState(
                  icon: query.isEmpty ? Icons.store_outlined : Icons.search_off,
                  text: query.isEmpty
                      ? 'لا موردين بعد'
                      : 'لا مورد بهذا الاسم أو الرقم',
                  hint: query.isEmpty
                      ? 'أضف من تشتري منه لتسجل فواتيره وما عليك له'
                      : null,
                  action: 'مورد جديد',
                  onAction: _add,
                );
              }
              return ListView(
                padding: pagePadding(context, top: 12, bottom: 96),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                children: [
                  Shelf(
                    margin: EdgeInsets.zero,
                    children: [
                      for (final x in all)
                        if (!x.supplier.archived) _row(x),
                    ],
                  ),
                  HiddenRows(
                    label: 'الموردون المخفيون',
                    open: _hidden,
                    onToggle: () => setState(() => _hidden = !_hidden),
                    children: [
                      for (final x in all)
                        if (x.supplier.archived) _row(x),
                    ],
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }
}
