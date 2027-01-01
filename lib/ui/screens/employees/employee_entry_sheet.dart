import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../core/dates.dart';
import '../../../core/ids.dart';
import '../../../core/money.dart';
import '../../../core/payment_methods.dart';
import '../../../data/repo/employees_service.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/date_field.dart';
import '../../widgets/method_picker.dart';

/// وقت حركة بتاريخ [day]: الآن إن كان اليوم، والوقت الأصلي إن لم يتغيّر يومها.
int? stampFor(String day, [int? original]) {
  if (original != null && localDateOf(original) == day) return original;
  if (day == todayLocal()) return null;
  final d = DateTime.parse(day);
  return DateTime(d.year, d.month, d.day, 12).millisecondsSinceEpoch;
}

/// "المستحق الآن 150 ₪"
String dueText(Money due) => due.isPositive
    ? 'المستحق الآن ${due.format()}'
    : due.isNegative
    ? 'على الموظف الآن ${(-due).format()}'
    : 'لا مستحقات الآن';

/// يقول الرصيد بعد الحركة، فلا يرجع المستخدم ليتأكد.
Future<void> showEmployeeDone(
  BuildContext context,
  String employeeId,
  String what,
) async {
  final a = await AppScope.of(context).employees.account(employeeId);
  if (context.mounted) showSuccess(context, '$what. ${dueText(a.due)}');
}

enum EntryKind {
  advance('سلفة', 'صرف سلفة'),
  deduction('خصم', 'تسجيل خصم'),
  bonus('مكافأة', 'تسجيل مكافأة'),
  payment('صرف راتب', 'صرف');

  const EntryKind(this.label, this.action);
  final String label;
  final String action;

  bool get paysOut => this == advance || this == payment;
}

/// سلفة أو خصم أو مكافأة جديدة، أو تعديل حركة مسجلة.
Future<void> openEntry(
  BuildContext context,
  EmployeeAccount account,
  EntryKind kind, {
  PayEntry? editing,
}) async {
  final done = await showSheet<String>(
    context,
    title: editing == null ? kind.label : 'تعديل ${kind.label}',
    subtitle: editing == null
        ? '${account.employee.name}، ${dueText(account.due)}'
        : account.employee.name,
    builder: (_) => _EntryForm(account: account, kind: kind, editing: editing),
  );
  if (done != null && context.mounted) {
    await showEmployeeDone(context, account.employee.id, done);
  }
}

class _EntryForm extends StatefulWidget {
  const _EntryForm({required this.account, required this.kind, this.editing});
  final EmployeeAccount account;
  final EntryKind kind;
  final PayEntry? editing;

  @override
  State<_EntryForm> createState() => _EntryFormState();
}

class _EntryFormState extends State<_EntryForm> {
  static const _other = 'سبب آخر';
  static const _absence = 'غياب';

  final _form = GlobalKey<FormState>();
  final _id = newId();
  late final _amount = TextEditingController(
    text: widget.editing?.amount.toInput(),
  );
  late final List<String> _reasons = switch (widget.kind) {
    EntryKind.deduction => const [_absence, 'تأخير', 'سحب بضاعة', _other],
    EntryKind.bonus => const ['مكافأة', 'دوام إضافي', 'عيدية', _other],
    _ => const [],
  };
  late String _reason = _reasons.isEmpty
      ? ''
      : widget.editing == null
      ? _reasons.first
      : _reasons.contains(widget.editing!.note)
      ? widget.editing!.note!
      : _other;
  late final _note = TextEditingController(
    text: _reasons.isEmpty || _reason == _other ? widget.editing?.note : null,
  );
  late String _day = widget.editing == null
      ? todayLocal()
      : localDateOf(widget.editing!.at);
  late String? _method = widget.editing == null
      ? 'cash'
      : widget.editing!.method;
  bool _saving = false;

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final s = AppScope.of(context).employees;
    final ctx = SessionScope.of(context);
    final amount = Money.parse(_amount.text);
    final typed = _note.text.trim();
    final note = _reasons.isEmpty || _reason == _other ? typed : _reason;
    final old = widget.editing;
    final id = widget.account.employee.id;
    final at = stampFor(_day, old?.at);
    setState(() => _saving = true);
    final ok = await runGuarded(context, () async {
      if (old != null) {
        await s.editEntry(
          ctx,
          old.id,
          newId: _id,
          amount: amount,
          method: widget.kind.paysOut ? _method : null,
          note: note,
          at: at,
        );
      } else if (widget.kind.paysOut) {
        await s.pay(
          ctx,
          id: _id,
          employeeId: id,
          amount: amount,
          method: _method,
          advance: widget.kind == EntryKind.advance,
          note: note,
          at: at,
        );
      } else {
        await s.adjust(
          ctx,
          id: _id,
          employeeId: id,
          amount: amount,
          deduction: widget.kind == EntryKind.deduction,
          note: note,
          at: at,
        );
      }
    });
    if (!mounted) return;
    setState(() => _saving = false);
    if (!ok) return;
    final what = old != null
        ? 'عُدّلت الحركة إلى ${amount.format()}'
        : switch (widget.kind) {
            EntryKind.advance => 'صُرفت سلفة ${amount.format()}',
            EntryKind.deduction => 'سُجل خصم ${amount.format()}',
            EntryKind.bonus => 'سُجلت مكافأة ${amount.format()}',
            EntryKind.payment => 'صُرف ${amount.format()}',
          };
    Navigator.pop(context, what);
  }

  @override
  Widget build(BuildContext context) {
    final term = widget.account.term;
    final oneDay = term == null ? null : dayValue(term);
    final amount = Money.tryParse(_amount.text);
    return Form(
      key: _form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MoneyField(
            controller: _amount,
            label: 'المبلغ',
            allowZero: false,
            big: true,
            autofocus: true,
            onChanged: (_) => setState(() {}),
          ),
          if (_reasons.isNotEmpty) ...[
            FieldLabel(
              widget.kind == EntryKind.deduction ? 'سبب الخصم' : 'عن ماذا؟',
            ),
            ChoiceRow<String>(
              options: {for (final r in _reasons) r: r},
              selected: _reason,
              onChanged: (r) => setState(() => _reason = r),
            ),
            if (_reason == _other) ...[
              const SizedBox(height: 12),
              TextFormField(
                controller: _note,
                decoration: const InputDecoration(labelText: 'السبب'),
                validator: (v) =>
                    (v ?? '').trim().isEmpty ? 'اكتب السبب' : null,
              ),
            ],
          ],
          if (_reason == _absence && oneDay != null) ...[
            const FieldLabel('كم يوم غاب؟'),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (half, name) in const [
                  (1, 'نصف يوم'),
                  (2, 'يوم'),
                  (4, 'يومان'),
                  (6, '3 أيام'),
                ])
                  Builder(
                    builder: (context) {
                      final v = Money((oneDay.agorot * half + 1) ~/ 2);
                      return ChoiceChip(
                        label: Text('$name، ${v.format()}'),
                        showCheckmark: false,
                        selected: amount == v,
                        onSelected: (_) =>
                            setState(() => _amount.text = v.toInput()),
                      );
                    },
                  ),
              ],
            ),
          ],
          if (widget.kind.paysOut) ...[
            const FieldLabel('دُفعت من'),
            PaidFrom(
              value: _method,
              outside: true,
              onChanged: (m) => setState(() => _method = m),
            ),
          ],
          const SizedBox(height: 16),
          DateField(
            label: 'التاريخ',
            value: _day,
            last: DateTime.now(),
            onChanged: (d) => setState(() => _day = d),
          ),
          if (_reasons.isEmpty) ...[
            const SizedBox(height: 12),
            TextFormField(
              controller: _note,
              decoration: const InputDecoration(labelText: 'ملاحظة (اختياري)'),
            ),
          ],
          const SizedBox(height: 20),
          if (widget.editing == null && widget.kind.paysOut)
            MoneyButton(
              label: amount == null || !amount.isPositive
                  ? widget.kind.action
                  : '${widget.kind.action} ${amount.format()}',
              busy: _saving,
              onPressed: _save,
            )
          else
            FilledButton(
              onPressed: _saving ? null : _save,
              child: Text(
                widget.editing != null
                    ? 'حفظ التعديل'
                    : amount == null || !amount.isPositive
                    ? widget.kind.action
                    : '${widget.kind.action} ${amount.format()}',
              ),
            ),
        ],
      ),
    );
  }
}

/// تفاصيل حركة، ومنها تعديلها أو حذفها.
Future<void> openEntryDetails(
  BuildContext context,
  EmployeeAccount account,
  PayEntry e, {
  bool removed = false,
}) => showSheet<void>(
  context,
  title: '${e.title} ${e.amount.format()}',
  subtitle: account.employee.name,
  builder: (sheet) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (e.isSalary) InfoRow('عن الأيام', rangeText(e.from!, e.to!)),
      if (e.note != null)
        InfoRow(
          e.isSalary
              ? 'الحساب'
              : e.isPaid
              ? 'ملاحظة'
              : 'السبب',
          e.note!,
        ),
      if (e.isPaid)
        InfoRow(
          'دُفعت من',
          e.method == null
              ? 'خارج حسابات الصيدلية'
              : paymentMethodLabels[e.method] ?? e.method!,
        ),
      InfoRow('التاريخ', dateTimeText(e.at)),
      if (e.byName != null) InfoRow('سجّلها', e.byName!),
      if (!removed) InfoRow('الرصيد بعدها', e.balance.format()),
      if (!removed) ...[
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: FilledButton(
                onPressed: () {
                  Navigator.pop(sheet);
                  if (e.isSalary) {
                    _openSalaryEdit(context, account, e);
                  } else {
                    openEntry(context, account, switch (e.type) {
                      'advance' => EntryKind.advance,
                      'deduction' => EntryKind.deduction,
                      'payment' => EntryKind.payment,
                      _ => EntryKind.bonus,
                    }, editing: e);
                  }
                },
                child: const Text('تعديل'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(54),
                  foregroundColor: sheet.colors.error,
                ),
                onPressed: () {
                  Navigator.pop(sheet);
                  _remove(context, account, e);
                },
                child: const Text('حذف'),
              ),
            ),
          ],
        ),
      ],
    ],
  ),
);

Future<void> _remove(
  BuildContext context,
  EmployeeAccount account,
  PayEntry e,
) async {
  final amount = e.amount.format();
  final ok = await confirmDialog(
    context,
    title: 'حذف ${e.title} $amount؟',
    message: switch (e.type) {
      'payment' || 'advance' =>
        e.method == null
            ? 'تختفي من حسابه، ويبقى أثرها في «المحذوف».'
            : 'يرجع $amount إلى حساب '
                  '«${paymentMethodLabels[e.method] ?? e.method}»، وتختفي '
                  'الحركة من حساب الموظف.',
      'earning' when e.isSalary =>
        'ترجع أيامه غير محسوبة، فتقدر تحسبها من جديد. المبلغ الذي صُرف '
            'يبقى مسجلًا، احذفه وحده إن كان غلطًا.',
      _ => 'تختفي من حسابه، ويبقى أثرها في «المحذوف».',
    },
    confirm: 'حذف',
    danger: true,
  );
  if (!ok || !context.mounted) return;
  final s = AppScope.of(context).employees;
  final ctx = SessionScope.of(context);
  if (await runGuarded(context, () => s.reverseEntry(ctx, e.id)) &&
      context.mounted) {
    await showEmployeeDone(
      context,
      account.employee.id,
      'حُذفت الحركة ($amount)',
    );
  }
}

Future<void> _openSalaryEdit(
  BuildContext context,
  EmployeeAccount account,
  PayEntry e,
) async {
  final done = await showSheet<String>(
    context,
    title: 'تعديل أيام الراتب',
    subtitle: 'يُحسب من جديد حسب الأيام والأجر',
    builder: (_) => _SalaryDays(account: account, entry: e),
  );
  if (done != null && context.mounted) {
    await showEmployeeDone(context, account.employee.id, done);
  }
}

class _SalaryDays extends StatefulWidget {
  const _SalaryDays({required this.account, required this.entry});
  final EmployeeAccount account;
  final PayEntry entry;

  @override
  State<_SalaryDays> createState() => _SalaryDaysState();
}

class _SalaryDaysState extends State<_SalaryDays> {
  late String _from = widget.entry.from!;
  late String _to = widget.entry.to!;
  bool _saving = false;

  Future<void> _save(Money total) async {
    final s = AppScope.of(context).employees;
    final ctx = SessionScope.of(context);
    setState(() => _saving = true);
    final ok = await runGuarded(
      context,
      () => s.editSalary(ctx, widget.entry.id, from: _from, to: _to),
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) Navigator.pop(context, 'صار الراتب ${total.format()}');
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.account;
    final segments = _from.compareTo(_to) > 0
        ? const <SettlementSegment>[]
        : paySegments(a.terms, a.shifts, _from, _to);
    final total = sumSegments(segments);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DateField(
          label: 'من يوم',
          value: _from,
          first: DateTime.parse(a.employee.hireDate),
          onChanged: (d) => setState(() => _from = d),
        ),
        const SizedBox(height: 12),
        DateField(
          label: 'إلى يوم',
          value: _to,
          first: DateTime.parse(a.employee.hireDate),
          onChanged: (d) => setState(() => _to = d),
        ),
        const SizedBox(height: 12),
        for (final x in segments) InfoRow(x.description, x.amount.format()),
        InfoRow('الراتب', total.format(), bold: true),
        const SizedBox(height: 14),
        FilledButton(
          onPressed: _saving || segments.isEmpty ? null : () => _save(total),
          child: const Text('حفظ التعديل'),
        ),
      ],
    );
  }
}
