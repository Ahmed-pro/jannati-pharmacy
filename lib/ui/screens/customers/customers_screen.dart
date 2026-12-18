import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../core/money.dart';
import '../../../data/repo/customers_repo.dart';
import '../../widgets/common.dart';
import 'customer_detail_screen.dart';
import 'customer_form_screen.dart';

class CustomersScreen extends StatefulWidget {
  const CustomersScreen({super.key});

  @override
  State<CustomersScreen> createState() => _CustomersScreenState();
}

class _CustomersScreenState extends State<CustomersScreen> {
  final _search = TextEditingController();
  bool _onlyDebt = false;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final t = Theme.of(context);
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => Navigator.of(
          context,
        ).push(MaterialPageRoute(builder: (_) => const CustomerFormScreen())),
        icon: const Icon(Icons.person_add_alt),
        label: const Text('زبون جديد'),
      ),
      body: Column(
        children: [
          StreamBuilder<(Money, int)>(
            stream: s.customers.watchTotalDebts(),
            builder: (context, snap) {
              final (total, n) = snap.data ?? (const Money.zero(), 0);
              return Card(
                margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                color: t.colorScheme.secondaryContainer,
                child: ListTile(
                  leading: const Icon(Icons.account_balance_outlined),
                  title: const Text('إجمالي الديون على الزبائن'),
                  subtitle: Text('$n زبون مدين'),
                  trailing: Text(
                    total.format(),
                    style: t.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              );
            },
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: TextField(
              controller: _search,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                hintText: 'ابحث بالاسم أو الهاتف',
                prefixIcon: Icon(Icons.search),
              ),
            ),
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: FilterChip(
                label: const Text('عليهم دين فقط'),
                selected: _onlyDebt,
                onSelected: (v) => setState(() => _onlyDebt = v),
              ),
            ),
          ),
          Expanded(
            child: StreamBuilder<List<CustomerSummary>>(
              stream: s.customers.watchAll(
                query: _search.text,
                onlyWithDebt: _onlyDebt,
              ),
              builder: (context, snap) {
                final list = snap.data;
                if (list == null) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (list.isEmpty) {
                  return const EmptyState(
                    icon: Icons.people_alt_outlined,
                    text: 'لا يوجد زبائن',
                  );
                }
                return ListView.separated(
                  padding: const EdgeInsets.only(bottom: 88),
                  itemCount: list.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (_, i) {
                    final x = list[i];
                    return ListTile(
                      leading: const CircleAvatar(child: Icon(Icons.person)),
                      title: Text(x.customer.name),
                      subtitle: x.customer.phone == null
                          ? null
                          : Text(
                              x.customer.phone!,
                              textDirection: TextDirection.ltr,
                            ),
                      trailing: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          const Text('الدين', style: TextStyle(fontSize: 12)),
                          Text(
                            x.balance.format(),
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: x.balance.isPositive
                                  ? t.colorScheme.error
                                  : null,
                            ),
                          ),
                        ],
                      ),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) =>
                              CustomerDetailScreen(customerId: x.customer.id),
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
