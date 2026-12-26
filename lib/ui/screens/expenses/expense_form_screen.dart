import 'package:material_ui/material_ui.dart';

import '../../theme.dart';

import '../../../app_services.dart';
import '../../../core/dates.dart';
import '../../../core/ids.dart';
import '../../../core/money.dart';
import '../../../core/payment_methods.dart';
import '../../../data/db/database.dart';
import '../../../data/repo/expenses_service.dart';
import '../../widgets/common.dart';
import '../../widgets/date_field.dart';
import '../../widgets/method_picker.dart';
import '../../widgets/payer_dialog.dart';

class ExpenseFormScreen extends StatefulWidget {
  const ExpenseFormScreen({super.key});

  @override
  State<ExpenseFormScreen> createState() => _ExpenseFormScreenState();
}

class _ExpenseFormScreenState extends State<ExpenseFormScreen> {
  final _form = GlobalKey<FormState>();

  /// يُحجز عند فتح النموذج: الضغط المزدوج على حفظ لا يكرر المصروف.
  final _id = newId();
  final _amount = TextEditingController();
  final _desc = TextEditingController();
  String? _category;
  String _date = todayLocal();
  String _method = 'cash';
  PayerInfo? _payer;
  bool _saving = false;

  @override
  void dispose() {
    _amount.dispose();
    _desc.dispose();
    super.dispose();
  }

  Future<void> _addCategory() async {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final name = await askText(
      context,
      title: 'تصنيف جديد',
      label: 'اسم التصنيف',
    );
    if (name == null || !mounted) return;
    String? id;
    final ok = await runGuarded(context, () async {
      id = await s.expenses.addCategory(ctx, name);
    });
    if (ok && mounted) setState(() => _category = id);
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final amount = Money.parse(_amount.text);
    if (!await confirmDialog(
      context,
      title: 'تأكيد المصروف',
      message:
          'تسجيل مصروف ${amount.format()} (${paymentMethodLabels[_method]}) '
          'بتاريخ $_date؟',
    )) {
      return;
    }
    if (!mounted) return;
    setState(() => _saving = true);
    final ok = await runGuarded(
      context,
      () => s.expenses.record(
        ctx,
        id: _id,
        categoryId: _category!,
        amount: amount,
        date: _date,
        method: _method,
        description: PayerInfo.join(_desc.text, _payer),
      ),
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) {
      showSuccess(context, 'تم تسجيل المصروف');
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('مصروف جديد')),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            StreamBuilder<List<ExpenseCategory>>(
              stream: s.expenses.watchCategories(),
              builder: (context, snap) {
                final cats = snap.data ?? const [];
                return Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        initialValue: cats.any((c) => c.id == _category)
                            ? _category
                            : null,
                        decoration: const InputDecoration(
                          labelText: 'التصنيف *',
                        ),
                        items: [
                          for (final c in cats)
                            DropdownMenuItem(value: c.id, child: Text(c.name)),
                        ],
                        onChanged: (v) => setState(() => _category = v),
                        validator: (v) => v == null ? 'اختر التصنيف' : null,
                      ),
                    ),
                    IconButton(
                      tooltip: 'تصنيف جديد',
                      onPressed: _addCategory,
                      icon: const Icon(Icons.add_circle_outline),
                    ),
                  ],
                );
              },
            ),
            if (_category == ExpensesService.salariesCategoryId)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  'رواتب الموظفين المسجلين تُصرف من شاشة «الموظفون والرواتب» '
                  'حتى لا تُحسب مرتين. استخدم هذا التصنيف لأجور عمال غير مسجلين فقط.',
                  style: TextStyle(color: context.appColors.warning),
                ),
              ),
            const SizedBox(height: 12),
            MoneyField(
              controller: _amount,
              label: 'المبلغ *',
              allowZero: false,
            ),
            const SizedBox(height: 12),
            DateField(
              label: 'التاريخ',
              value: _date,
              last: DateTime.now(),
              onChanged: (d) => setState(() => _date = d),
            ),
            const SizedBox(height: 12),
            const Text('طريقة الدفع'),
            const SizedBox(height: 6),
            MethodPicker(
              methods: paidMethods,
              selected: _method,
              onChanged: (m) => setState(() => _method = m),
              payer: _payer,
              onPayer: (p) => setState(() => _payer = p),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _desc,
              maxLines: 2,
              decoration: const InputDecoration(labelText: 'الوصف'),
            ),
            const SizedBox(height: 24),
            FilledButton(
              onPressed: _saving ? null : _save,
              child: const Text('حفظ المصروف'),
            ),
          ],
        ),
      ),
    );
  }
}
