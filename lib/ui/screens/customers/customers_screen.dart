import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../core/money.dart';
import '../../../core/plural.dart';
import '../../../data/repo/customers_repo.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/live.dart';
import '../../widgets/search_scaffold.dart';
import 'customer_detail_screen.dart';
import 'customer_form_screen.dart';

/// الزبائن وما على كل واحد. أصحاب الديون أولًا عند اختيارهم.
class CustomersScreen extends StatefulWidget {
  const CustomersScreen({super.key});

  @override
  State<CustomersScreen> createState() => _CustomersScreenState();
}

class _CustomersScreenState extends State<CustomersScreen> {
  bool _onlyDebt = false;
  bool _hidden = false;

  void _add() => Navigator.of(
    context,
  ).push(MaterialPageRoute<void>(builder: (_) => const CustomerFormScreen()));

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return Live<(Money, int)>(
      watch: s.customers.watchTotalDebts,
      builder: (context, debts) => SearchScaffold(
        title: 'الزبائن',
        strength: Strength(
          debts?.$1.format() ?? '—',
          label: debts == null || debts.$2 == 0
              ? 'لا ديون'
              : 'ديون على ${afterWord(customersText(debts.$2))}',
        ),
        hint: 'ابحث بالاسم أو الهاتف',
        floatingActionButton: FloatingActionButton.extended(
          onPressed: _add,
          icon: const Icon(Icons.person_add_alt),
          label: const Text('زبون جديد'),
        ),
        builder: (context, query) => Live<List<CustomerSummary>>(
          on: (query, _onlyDebt),
          watch: () => s.customers.watchAll(
            query: query,
            onlyWithDebt: _onlyDebt,
            includeArchived: true,
          ),
          builder: (context, all) => all == null
              ? const Center(child: CircularProgressIndicator())
              : _list(
                  [
                    for (final x in all)
                      if (!x.customer.archived) x,
                  ],
                  [
                    for (final x in all)
                      if (x.customer.archived) x,
                  ],
                  query,
                ),
        ),
      ),
    );
  }

  Widget _list(
    List<CustomerSummary> list,
    List<CustomerSummary> hidden,
    String query,
  ) {
    if (list.isEmpty && hidden.isEmpty && !_onlyDebt) {
      return query.isNotEmpty
          ? EmptyState(
              icon: Icons.search_off,
              text: 'لا زبون بهذا الاسم أو الرقم',
              action: 'زبون جديد',
              onAction: _add,
            )
          : EmptyState(
              icon: Icons.people_alt_outlined,
              text: 'لا زبائن بعد',
              hint: 'أضف زبونًا لتبيعه بالدين وتتابع ما عليه',
              action: 'زبون جديد',
              onAction: _add,
            );
    }
    return ListView(
      padding: pagePadding(context, top: 12, bottom: 96),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        ChoiceRow<bool>(
          options: const {false: 'الكل', true: 'عليهم دين'},
          selected: _onlyDebt,
          onChanged: (v) => setState(() => _onlyDebt = v),
        ),
        const SizedBox(height: 12),
        if (list.isEmpty)
          EmptyState(
            icon: Icons.task_alt,
            text: _onlyDebt ? 'لا ديون على أحد' : 'لا زبائن في القائمة',
          )
        else
          Shelf(
            margin: EdgeInsets.zero,
            children: [for (final x in list) CustomerRow(x, onTap: _open)],
          ),
        HiddenRows(
          label: 'الزبائن المخفيون',
          open: _hidden,
          onToggle: () => setState(() => _hidden = !_hidden),
          children: [for (final x in hidden) CustomerRow(x, onTap: _open)],
        ),
      ],
    );
  }

  void _open(CustomerSummary x) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => CustomerDetailScreen(customerId: x.customer.id),
    ),
  );
}

/// زبون في قائمة: اسمه ورقمه وما عليه.
class CustomerRow extends StatelessWidget {
  const CustomerRow(this.x, {super.key, required this.onTap});
  final CustomerSummary x;
  final ValueChanged<CustomerSummary> onTap;

  @override
  Widget build(BuildContext context) => ListTile(
    title: Text(bidi(x.customer.name)),
    subtitle: x.customer.phone == null
        ? null
        : Text(
            x.customer.phone!,
            textDirection: TextDirection.ltr,
            textAlign: TextAlign.right,
          ),
    trailing: x.balance.isZero
        ? null
        : PartyBalance(x.balance, owes: 'عليه', owed: 'له'),
    onTap: () => onTap(x),
  );
}

/// رصيد زبون أو مورد في آخر سطره، وتحته لمن هو.
class PartyBalance extends StatelessWidget {
  const PartyBalance(
    this.balance, {
    super.key,
    required this.owes,
    required this.owed,
  });
  final Money balance;

  /// معنى الرصيد الموجب، ومعنى السالب.
  final String owes;
  final String owed;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisAlignment: MainAxisAlignment.center,
    crossAxisAlignment: CrossAxisAlignment.end,
    children: [
      Text(
        (balance.isNegative ? -balance : balance).format(),
        style: context.texts.titleSmall,
      ),
      Text(balance.isNegative ? owed : owes, style: context.texts.bodySmall),
    ],
  );
}
