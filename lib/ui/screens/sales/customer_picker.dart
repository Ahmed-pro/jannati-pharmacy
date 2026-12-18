import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../data/repo/customers_repo.dart';
import '../../widgets/common.dart';

/// اختيار زبون أو إضافة زبون جديد بسرعة. يعيد (المعرّف، الاسم).
Future<(String, String)?> pickCustomer(BuildContext context) {
  return showModalBottomSheet<(String, String)>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => const _CustomerPicker(),
  );
}

class _CustomerPicker extends StatefulWidget {
  const _CustomerPicker();

  @override
  State<_CustomerPicker> createState() => _CustomerPickerState();
}

class _CustomerPickerState extends State<_CustomerPicker> {
  final _q = TextEditingController();

  Future<void> _addNew() async {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final name = TextEditingController(text: _q.text);
    final phone = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (dctx) => AlertDialog(
        title: const Text('زبون جديد'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: name,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'الاسم *'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: phone,
              keyboardType: TextInputType.phone,
              textDirection: TextDirection.ltr,
              decoration: const InputDecoration(labelText: 'الهاتف'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dctx, false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(100, 44)),
            onPressed: () => Navigator.pop(dctx, true),
            child: const Text('حفظ'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    String? id;
    final saved = await runGuarded(context, () async {
      id = await s.customers.create(
        ctx,
        CustomerInput(name: name.text, phone: phone.text),
      );
    });
    if (saved && mounted) Navigator.pop(context, (id!, name.text.trim()));
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.75,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _q,
                      autofocus: true,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(
                        hintText: 'اسم الزبون أو هاتفه',
                        prefixIcon: Icon(Icons.search),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    tooltip: 'زبون جديد',
                    onPressed: _addNew,
                    icon: const Icon(Icons.person_add_alt_1),
                  ),
                ],
              ),
            ),
            Expanded(
              child: FutureBuilder<List<CustomerSummary>>(
                future: s.customers.search(_q.text),
                builder: (context, snap) {
                  final list = snap.data ?? const <CustomerSummary>[];
                  if (snap.connectionState == ConnectionState.done &&
                      list.isEmpty) {
                    return const Center(
                      child: Text('لا نتائج. أضف زبونًا جديدًا'),
                    );
                  }
                  return ListView.builder(
                    itemCount: list.length,
                    itemBuilder: (_, i) {
                      final c = list[i];
                      return ListTile(
                        leading: const CircleAvatar(child: Icon(Icons.person)),
                        title: Text(c.customer.name),
                        subtitle: c.customer.phone == null
                            ? null
                            : Text(
                                c.customer.phone!,
                                textDirection: TextDirection.ltr,
                              ),
                        trailing: c.balance.isPositive
                            ? Text(
                                'عليه ${c.balance.format()}',
                                style: TextStyle(
                                  color: Theme.of(context).colorScheme.error,
                                ),
                              )
                            : null,
                        onTap: () => Navigator.pop(context, (
                          c.customer.id,
                          c.customer.name,
                        )),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
