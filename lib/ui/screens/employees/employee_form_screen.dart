import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../core/dates.dart';
import '../../../core/money.dart';
import '../../../data/db/database.dart';
import '../../../data/repo/employees_service.dart';
import '../../widgets/common.dart';
import '../../widgets/date_field.dart';

/// اختيار طريقة الأجر.
class PayTypePicker extends StatelessWidget {
  const PayTypePicker({
    super.key,
    required this.selected,
    required this.onChanged,
  });
  final String selected;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final e in payTypeLabels.entries)
        ChoiceChip(
          label: Text(e.value),
          selected: selected == e.key,
          showCheckmark: false,
          onSelected: (_) => onChanged(e.key),
        ),
    ],
  );
}

class EmployeeFormScreen extends StatefulWidget {
  const EmployeeFormScreen({super.key, this.existing});
  final Employee? existing;

  @override
  State<EmployeeFormScreen> createState() => _EmployeeFormScreenState();
}

class _EmployeeFormScreenState extends State<EmployeeFormScreen> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.existing?.name);
  late final _phone = TextEditingController(text: widget.existing?.phone);
  final _rate = TextEditingController();
  late String _hire = widget.existing?.hireDate ?? todayLocal();
  String _payType = 'monthly';
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _rate.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final input = EmployeeInput(
      name: _name.text,
      phone: _phone.text,
      hireDate: _hire,
    );
    setState(() => _saving = true);
    final ok = await runGuarded(context, () async {
      final e = widget.existing;
      if (e == null) {
        await s.employees.create(
          ctx,
          input,
          payType: _payType,
          rate: Money.parse(_rate.text),
        );
      } else {
        await s.employees.update(ctx, e.id, e.rev, input);
      }
    });
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) {
      showSuccess(context, 'تم الحفظ');
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isNew = widget.existing == null;
    return Scaffold(
      appBar: AppBar(title: Text(isNew ? 'موظف جديد' : 'تعديل الموظف')),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            TextFormField(
              controller: _name,
              decoration: const InputDecoration(labelText: 'الاسم *'),
              validator: (v) => (v ?? '').trim().isEmpty ? 'مطلوب' : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _phone,
              keyboardType: TextInputType.phone,
              textDirection: TextDirection.ltr,
              decoration: const InputDecoration(labelText: 'رقم الهاتف'),
            ),
            const SizedBox(height: 12),
            DateField(
              label: 'تاريخ التوظيف',
              value: _hire,
              last: DateTime.now().add(const Duration(days: 60)),
              onChanged: (d) => setState(() => _hire = d),
            ),
            if (isNew) ...[
              const SizedBox(height: 16),
              const Text('طريقة احتساب الأجر'),
              const SizedBox(height: 6),
              PayTypePicker(
                selected: _payType,
                onChanged: (v) => setState(() => _payType = v),
              ),
              const SizedBox(height: 12),
              MoneyField(
                controller: _rate,
                label: 'الأجر ${payTypeUnit[_payType]} *',
                allowZero: false,
              ),
            ] else
              const Padding(
                padding: EdgeInsets.only(top: 12),
                child: Text(
                  'لتغيير طريقة الأجر أو قيمته استخدم تبويب «طريقة الأجر» في صفحة الموظف.',
                ),
              ),
            const SizedBox(height: 24),
            FilledButton(
              onPressed: _saving ? null : _save,
              child: const Text('حفظ'),
            ),
          ],
        ),
      ),
    );
  }
}
