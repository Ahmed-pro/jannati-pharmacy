import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../core/money.dart';
import '../../../core/permissions.dart';
import '../../../data/db/database.dart';
import '../../../data/repo/customers_repo.dart';
import '../../widgets/common.dart';

class CustomerFormScreen extends StatefulWidget {
  const CustomerFormScreen({super.key, this.existing});
  final Customer? existing;

  @override
  State<CustomerFormScreen> createState() => _CustomerFormScreenState();
}

class _CustomerFormScreenState extends State<CustomerFormScreen> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.existing?.name);
  late final _phone = TextEditingController(text: widget.existing?.phone);
  late final _notes = TextEditingController(text: widget.existing?.notes);
  late final _limit = TextEditingController(
    text: widget.existing?.creditLimit == null
        ? ''
        : Money(widget.existing!.creditLimit!).toInput(),
  );
  bool _saving = false;

  /// ما في الشاشة نصًا واحدًا، فيُعرف عند الخروج إن تغيّر شيء.
  String get _typed =>
      [_name, _phone, _notes, _limit].map((c) => c.text).join('\u0000');
  late final _opened = _typed;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _notes.dispose();
    _limit.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final input = CustomerInput(
      name: _name.text,
      phone: _phone.text,
      notes: _notes.text,
      creditLimit: _limit.text.trim().isEmpty ? null : Money.parse(_limit.text),
    );
    setState(() => _saving = true);
    final ok = await runGuarded(context, () async {
      final e = widget.existing;
      if (e == null) {
        await s.customers.create(ctx, input);
      } else {
        await s.customers.update(ctx, e.id, e.rev, input);
      }
    });
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) {
      showSuccess(
        context,
        widget.existing == null ? 'أُضيف الزبون' : 'حُفظ التعديل',
      );
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final e = widget.existing;
    return LeaveGuard(
      dirty: !_saving && _typed != _opened,
      child: Scaffold(
        appBar: BoxBar(title: e == null ? 'زبون جديد' : 'تعديل الزبون'),
        bottomNavigationBar: BottomAction(
          child: SaveButton(busy: _saving, onPressed: _save),
        ),
        body: Form(
          key: _form,
          onChanged: () => setState(() {}),
          child: ListView(
            padding: pagePadding(context, top: 16),
            children: [
              TextFormField(
                controller: _name,
                autofocus: e == null,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(labelText: 'اسم الزبون *'),
                validator: (v) =>
                    (v ?? '').trim().isEmpty ? 'اكتب اسم الزبون' : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _phone,
                keyboardType: TextInputType.phone,
                textDirection: TextDirection.ltr,
                textAlign: TextAlign.right,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(labelText: 'الهاتف'),
              ),
              const SizedBox(height: 12),
              MoneyField(
                controller: _limit,
                label: 'سقف الدين',
                helper: 'اتركه فارغًا لدين بلا حد',
                required: false,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _notes,
                maxLines: 2,
                decoration: const InputDecoration(labelText: 'ملاحظات'),
              ),
              if (e != null && can(ctx, Permission.reversePayments)) ...[
                const SizedBox(height: 20),
                HideButton(
                  name: e.name,
                  hidden: e.archived,
                  onSet: ({required hidden}) =>
                      s.customers.setArchived(ctx, e.id, e.rev, hidden),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
