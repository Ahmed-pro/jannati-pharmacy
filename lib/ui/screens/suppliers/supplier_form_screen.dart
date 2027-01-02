import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../data/db/database.dart';
import '../../../data/repo/suppliers_repo.dart';
import '../../widgets/common.dart';

class SupplierFormScreen extends StatefulWidget {
  const SupplierFormScreen({super.key, this.existing});
  final Supplier? existing;

  @override
  State<SupplierFormScreen> createState() => _SupplierFormScreenState();
}

class _SupplierFormScreenState extends State<SupplierFormScreen> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.existing?.name);
  late final _phone = TextEditingController(text: widget.existing?.phone);
  late final _address = TextEditingController(text: widget.existing?.address);
  late final _notes = TextEditingController(text: widget.existing?.notes);
  bool _saving = false;

  /// ما في الشاشة نصًا واحدًا، فيُعرف عند الخروج إن تغيّر شيء.
  String get _typed =>
      [_name, _phone, _address, _notes].map((c) => c.text).join('\u0000');
  late final _opened = _typed;

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final input = SupplierInput(
      name: _name.text,
      phone: _phone.text,
      address: _address.text,
      notes: _notes.text,
    );
    setState(() => _saving = true);
    final ok = await runGuarded(context, () async {
      final e = widget.existing;
      if (e == null) {
        await s.suppliers.create(ctx, input);
      } else {
        await s.suppliers.update(ctx, e.id, e.rev, input);
      }
    });
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) {
      showSuccess(
        context,
        widget.existing == null ? 'أُضيف المورد' : 'حُفظ التعديل',
      );
      Navigator.pop(context);
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _address.dispose();
    _notes.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final e = widget.existing;
    return LeaveGuard(
      dirty: !_saving && _typed != _opened,
      child: Scaffold(
        appBar: BoxBar(title: e == null ? 'مورد جديد' : 'تعديل المورد'),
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
                decoration: const InputDecoration(labelText: 'اسم المورد *'),
                validator: (v) =>
                    (v ?? '').trim().isEmpty ? 'اكتب اسم المورد' : null,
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
              TextFormField(
                controller: _address,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(labelText: 'العنوان'),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _notes,
                maxLines: 2,
                decoration: const InputDecoration(labelText: 'ملاحظات'),
              ),
              if (e != null) ...[
                const SizedBox(height: 20),
                HideButton(
                  name: e.name,
                  hidden: e.archived,
                  onSet: ({required hidden}) =>
                      s.suppliers.setArchived(ctx, e.id, e.rev, hidden),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
