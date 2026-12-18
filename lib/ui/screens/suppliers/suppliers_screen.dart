import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../core/permissions.dart';
import '../../../data/repo/suppliers_repo.dart';
import '../../widgets/common.dart';
import 'supplier_detail_screen.dart';
import 'supplier_form_screen.dart';

class SuppliersScreen extends StatefulWidget {
  const SuppliersScreen({super.key});

  @override
  State<SuppliersScreen> createState() => _SuppliersScreenState();
}

class _SuppliersScreenState extends State<SuppliersScreen> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    return Scaffold(
      floatingActionButton: can(ctx, Permission.managePurchases)
          ? FloatingActionButton.extended(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const SupplierFormScreen()),
              ),
              icon: const Icon(Icons.add),
              label: const Text('مورد جديد'),
            )
          : null,
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: TextField(
              controller: _search,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                hintText: 'ابحث باسم المورد أو الهاتف',
                prefixIcon: Icon(Icons.search),
              ),
            ),
          ),
          Expanded(
            child: StreamBuilder<List<SupplierSummary>>(
              stream: s.suppliers.watchAll(query: _search.text),
              builder: (context, snap) {
                final list = snap.data;
                if (list == null) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (list.isEmpty) {
                  return const EmptyState(
                    icon: Icons.store_outlined,
                    text: 'لا يوجد موردون',
                  );
                }
                return ListView.separated(
                  padding: const EdgeInsets.only(bottom: 88),
                  itemCount: list.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (_, i) {
                    final x = list[i];
                    return ListTile(
                      leading: const CircleAvatar(child: Icon(Icons.store)),
                      title: Text(x.supplier.name),
                      subtitle: x.supplier.phone == null
                          ? null
                          : Text(
                              x.supplier.phone!,
                              textDirection: TextDirection.ltr,
                            ),
                      trailing: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          const Text('المستحق', style: TextStyle(fontSize: 12)),
                          Text(
                            x.balance.format(),
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: x.balance.isPositive
                                  ? Theme.of(context).colorScheme.error
                                  : null,
                            ),
                          ),
                        ],
                      ),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) =>
                              SupplierDetailScreen(supplierId: x.supplier.id),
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
