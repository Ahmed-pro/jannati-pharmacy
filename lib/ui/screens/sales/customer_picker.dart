import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../data/repo/customers_repo.dart';
import '../../widgets/common.dart';
import '../../widgets/live.dart';
import '../customers/customers_screen.dart' show CustomerRow;

/// اختيار زبون، أو إضافة زبون جديد بسرعة. يعيد (المعرّف، الاسم).
Future<(String, String)?> pickCustomer(BuildContext context) =>
    Navigator.of(context).push<(String, String)>(
      MaterialPageRoute(builder: (_) => const _CustomerPicker()),
    );

class _CustomerPicker extends StatefulWidget {
  const _CustomerPicker();

  @override
  State<_CustomerPicker> createState() => _CustomerPickerState();
}

class _CustomerPickerState extends State<_CustomerPicker> {
  final _q = TextEditingController();
  final _focus = FocusNode();
  String _query = '';

  @override
  void dispose() {
    _q.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _addNew() async {
    final added = await showSheet<(String, String)>(
      context,
      title: 'زبون جديد',
      builder: (_) => _QuickCustomer(name: _query),
    );
    if (added != null && mounted) Navigator.pop(context, added);
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return Scaffold(
      appBar: BoxBar(
        title: 'لمن هذه الفاتورة؟',
        bottom: SearchCapsule(
          hint: 'اسم الزبون أو هاتفه',
          controller: _q,
          focusNode: _focus,
          onChanged: (v) => setState(() => _query = v.trim()),
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _addNew,
        icon: const Icon(Icons.person_add_alt_1),
        label: const Text('زبون جديد'),
      ),
      body: Live<List<CustomerSummary>>(
        on: _query,
        watch: () => s.customers.watchAll(query: _query),
        builder: (context, list) {
          if (list == null) {
            return const Center(child: CircularProgressIndicator());
          }
          if (list.isEmpty) {
            return EmptyState(
              icon: _query.isEmpty
                  ? Icons.people_alt_outlined
                  : Icons.search_off,
              text: _query.isEmpty
                  ? 'لا زبائن بعد'
                  : 'لا زبون بهذا الاسم أو الرقم',
              hint: 'أضفه من زر «زبون جديد»',
            );
          }
          return ShelfListView(
            bottom: 96,
            count: list.length,
            row: (i) => CustomerRow(
              list[i],
              onTap: (x) =>
                  Navigator.pop(context, (x.customer.id, x.customer.name)),
            ),
          );
        },
      ),
    );
  }
}

class _QuickCustomer extends StatefulWidget {
  const _QuickCustomer({required this.name});
  final String name;

  @override
  State<_QuickCustomer> createState() => _QuickCustomerState();
}

class _QuickCustomerState extends State<_QuickCustomer> {
  late final _name = TextEditingController(text: widget.name);
  final _phone = TextEditingController();
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'اكتب اسم الزبون');
      return;
    }
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    setState(() => _saving = true);
    String? id;
    final ok = await runGuarded(context, () async {
      id = await s.customers.create(
        ctx,
        CustomerInput(name: name, phone: _phone.text),
      );
    });
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) Navigator.pop(context, (id!, name));
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      TextField(
        controller: _name,
        autofocus: true,
        textInputAction: TextInputAction.next,
        onChanged: (_) => setState(() => _error = null),
        decoration: InputDecoration(labelText: 'الاسم *', errorText: _error),
      ),
      const SizedBox(height: 12),
      TextField(
        controller: _phone,
        keyboardType: TextInputType.phone,
        textDirection: TextDirection.ltr,
        textAlign: TextAlign.right,
        onSubmitted: (_) => _save(),
        decoration: const InputDecoration(labelText: 'الهاتف'),
      ),
      const SizedBox(height: 18),
      SaveButton(busy: _saving, onPressed: _save),
    ],
  );
}
