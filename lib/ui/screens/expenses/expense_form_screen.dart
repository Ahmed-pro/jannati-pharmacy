import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../core/dates.dart';
import '../../../core/ids.dart';
import '../../../core/money.dart';
import '../../../data/db/database.dart';
import '../../../data/repo/expenses_service.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/date_field.dart';
import '../../widgets/live.dart';
import '../../widgets/method_picker.dart';

/// مصروف جديد أو تعديل [existing]: المبلغ، والتصنيف بضغطة، ومن أين دُفع.
class ExpenseFormScreen extends StatefulWidget {
  const ExpenseFormScreen({super.key, this.existing});
  final ExpenseView? existing;

  @override
  State<ExpenseFormScreen> createState() => _ExpenseFormScreenState();
}

class _ExpenseFormScreenState extends State<ExpenseFormScreen> {
  /// يُحجز عند فتح النموذج: الضغط المزدوج على حفظ لا يكرر المصروف.
  final _id = newId();
  late final Expense? _old = widget.existing?.expense;
  late final _amount = TextEditingController(
    text: _old == null ? '' : Money(_old.amount).toInput(),
  );
  late final _desc = TextEditingController(text: _old?.description);
  late String? _category = _old?.categoryId;
  late String _date = _old?.expenseDate ?? todayLocal();
  late String _method = widget.existing?.method ?? 'cash';
  bool _saving = false;
  String? _amountError;
  bool _noCategory = false;

  /// ما في الشاشة نصًا واحدًا، فيُعرف عند الخروج إن تغيّر شيء.
  String get _typed =>
      [_amount.text, _desc.text, _category, _date, _method].join('\u0000');
  late final _opened = _typed;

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
    final amount = Money.tryParse(_amount.text);
    setState(() {
      _amountError = amount == null || !amount.isPositive
          ? 'اكتب مبلغًا أكبر من صفر'
          : null;
      _noCategory = _category == null;
    });
    if (_amountError != null || _noCategory) return;
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    setState(() => _saving = true);
    final ok = await runGuarded(
      context,
      () => _old == null
          ? s.expenses.record(
              ctx,
              id: _id,
              categoryId: _category!,
              amount: amount!,
              date: _date,
              method: _method,
              description: _desc.text,
            )
          : s.expenses.edit(
              ctx,
              _old.id,
              id: _id,
              categoryId: _category!,
              amount: amount!,
              date: _date,
              method: _method,
              description: _desc.text,
            ),
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) {
      showSuccess(
        context,
        _old == null ? 'سُجل مصروف ${amount!.format()}' : 'حُفظ التعديل',
      );
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final amount = Money.tryParse(_amount.text);
    final warn = context.texts.bodyMedium;
    return LeaveGuard(
      dirty: !_saving && _typed != _opened,
      child: Scaffold(
        appBar: BoxBar(title: _old == null ? 'مصروف جديد' : 'تعديل المصروف'),
        bottomNavigationBar: BottomAction(
          child: MoneyButton(
            label: _old != null
                ? 'حفظ التعديل'
                : amount == null || !amount.isPositive
                ? 'تسجيل المصروف'
                : 'تسجيل مصروف ${amount.format()}',
            busy: _saving,
            onPressed: _save,
          ),
        ),
        body: ListView(
          padding: pagePadding(context, top: 16),
          children: [
            TextField(
              controller: _amount,
              autofocus: _old == null,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              textDirection: TextDirection.ltr,
              textAlign: TextAlign.right,
              style: context.texts.headlineMedium?.copyWith(height: 1.2),
              onChanged: (_) => setState(() => _amountError = null),
              decoration: InputDecoration(
                labelText: 'المبلغ',
                suffixText: '₪',
                errorText: _amountError,
              ),
            ),
            const FieldLabel('التصنيف'),
            Live<List<ExpenseCategory>>(
              watch: s.expenses.watchCategories,
              builder: (context, cats) => ChipWrap(
                children: [
                  for (final c in cats ?? const <ExpenseCategory>[])
                    ChoiceChip(
                      label: Text(c.name),
                      selected: _category == c.id,
                      showCheckmark: false,
                      onSelected: (_) => setState(() {
                        _category = c.id;
                        _noCategory = false;
                      }),
                    ),
                  ActionChip(
                    avatar: const Icon(Icons.add),
                    label: const Text('تصنيف جديد'),
                    onPressed: _addCategory,
                  ),
                ],
              ),
            ),
            if (_noCategory)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  'اختر تصنيفًا',
                  style: warn?.copyWith(color: context.colors.error),
                ),
              ),
            if (_category == ExpensesService.salariesCategoryId)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  'راتب الموظف المسجل يُصرف من قسم «الموظفون» حتى لا يُحسب '
                  'مرتين. هذا التصنيف لأجور عمال غير مسجلين.',
                  style: warn?.copyWith(color: context.appColors.warning),
                ),
              ),
            const FieldLabel('دُفع من'),
            PaidFrom(
              value: _method,
              onChanged: (m) => setState(() => _method = m!),
            ),
            const SizedBox(height: 18),
            DateField(
              label: 'التاريخ',
              value: _date,
              last: DateTime.now(),
              onChanged: (d) => setState(() => _date = d),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _desc,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(labelText: 'ملاحظة (اختياري)'),
            ),
          ],
        ),
      ),
    );
  }
}
