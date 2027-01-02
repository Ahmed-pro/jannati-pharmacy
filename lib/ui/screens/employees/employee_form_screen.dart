import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../core/dates.dart';
import '../../../core/money.dart';
import '../../../data/db/database.dart';
import '../../../data/repo/employees_service.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/date_field.dart';
import '../../widgets/live.dart';
import 'employees_screen.dart';

/// موظف جديد، أو كل ما يُعدّل في موظف: بياناته، راتبه، وبداية حسابه.
class EmployeeFormScreen extends StatefulWidget {
  const EmployeeFormScreen({super.key, this.existing});
  final EmployeeAccount? existing;

  @override
  State<EmployeeFormScreen> createState() => _EmployeeFormScreenState();
}

class _EmployeeFormScreenState extends State<EmployeeFormScreen> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: _old?.name);
  late final _phone = TextEditingController(text: _old?.phone);
  final _rate = TextEditingController();
  late String _hire = _old?.hireDate ?? todayLocal();

  /// أول يوم يُحسب منه الراتب. null = لم يغيّره المستخدم.
  String? _start;
  String _payType = 'monthly';
  bool _saving = false;

  /// ما في الشاشة نصًا واحدًا، فيُعرف عند الخروج إن تغيّر شيء.
  String get _typed => [
    _name.text,
    _phone.text,
    _rate.text,
    _hire,
    _start,
    _payType,
  ].join('\u0000');
  late final _opened = _typed;

  Employee? get _old => widget.existing?.employee;
  String get _payFrom => _start ?? widget.existing?.dues.start ?? _hire;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _rate.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final s = AppScope.of(context).employees;
    final ctx = SessionScope.of(context);
    final input = EmployeeInput(
      name: _name.text,
      phone: _phone.text,
      hireDate: _hire,
    );
    setState(() => _saving = true);
    final ok = await runGuarded(context, () async {
      final e = _old;
      if (e == null) {
        await s.create(
          ctx,
          input,
          payType: _payType,
          rate: Money.parse(_rate.text),
          payFrom: _start,
        );
      } else {
        // الراتب يُعدّل من نفس الصفحة، فقد تغيّر رقم النسخة.
        final rev = (await s.get(e.id)).rev;
        await s.update(ctx, e.id, rev, input, payFrom: _start);
      }
    });
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) {
      showSuccess(context, _old == null ? 'أُضيف الموظف' : 'حُفظ التعديل');
      Navigator.pop(context);
    }
  }

  Future<void> _archive(EmployeeAccount a) async {
    final e = a.employee;
    if (a.due.isPositive && !a.dues.amount.isZero) {
      final sure = await confirmDialog(
        context,
        title: 'راتب لم يُصرف: ${a.due.format()}',
        message:
            'اصرف الراتب أولًا ثم أنهِ العمل. إن أنهيته الآن لن يُحسب راتب '
            'الأيام من ${dayText(a.dues.start)}.',
        confirm: 'إنهاء العمل بلا صرف',
        danger: true,
      );
      if (!sure) return;
    } else {
      final sure = await confirmDialog(
        context,
        title: 'إنهاء عمل ${e.name}؟',
        message:
            'يتوقف حساب راتبه وينتقل إلى «الموظفون السابقون». كل حركاته '
            'تبقى محفوظة، وتقدر ترجعه متى شئت.',
        confirm: 'إنهاء العمل',
        danger: true,
      );
      if (!sure) return;
    }
    if (!mounted) return;
    final s = AppScope.of(context).employees;
    final ctx = SessionScope.of(context);
    final ok = await runGuarded(
      context,
      () async => s.setArchived(ctx, e.id, (await s.get(e.id)).rev, true),
    );
    if (ok && mounted) {
      showSuccess(context, 'انتهى عمل ${e.name}');
      Navigator.pop(context);
    }
  }

  Future<void> _restore(EmployeeAccount a) async {
    final day = await pickDay(
      context,
      todayLocal(),
      title: 'أول يوم يُحسب منه راتبه',
      first: DateTime.parse(a.employee.hireDate),
    );
    if (day == null || !mounted) return;
    final s = AppScope.of(context).employees;
    final ctx = SessionScope.of(context);
    final id = a.employee.id;
    final ok = await runGuarded(
      context,
      () async =>
          s.setArchived(ctx, id, (await s.get(id)).rev, false, payFrom: day),
    );
    if (ok && mounted) {
      showSuccess(context, 'رجع ${a.employee.name} للعمل');
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isNew = _old == null;
    return LeaveGuard(
      dirty: !_saving && _typed != _opened,
      child: Scaffold(
        appBar: BoxBar(title: isNew ? 'موظف جديد' : 'تعديل الموظف'),
        bottomNavigationBar: BottomAction(
          child: FilledButton(
            onPressed: _saving ? null : _save,
            child: Text(isNew ? 'إضافة الموظف' : 'حفظ التعديل'),
          ),
        ),
        body: Form(
          key: _form,
          onChanged: () => setState(() {}),
          child: ListView(
            padding: pagePadding(context),
            children: [
              Shelf(
                margin: const EdgeInsets.only(top: 14),
                padding: const EdgeInsets.all(16),
                divided: false,
                children: [
                  TextFormField(
                    controller: _name,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(labelText: 'الاسم'),
                    validator: (v) =>
                        (v ?? '').trim().isEmpty ? 'اكتب اسم الموظف' : null,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _phone,
                    keyboardType: TextInputType.phone,
                    textDirection: TextDirection.ltr,
                    textAlign: TextAlign.right,
                    decoration: const InputDecoration(
                      labelText: 'رقم الهاتف (اختياري)',
                    ),
                  ),
                  const SizedBox(height: 12),
                  DateField(
                    label: 'تاريخ التوظيف',
                    value: _hire,
                    last: DateTime.now().add(const Duration(days: 60)),
                    onChanged: (d) => setState(() {
                      _hire = d;
                      if (_start != null && _start!.compareTo(d) < 0) {
                        _start = null;
                      }
                    }),
                  ),
                ],
              ),
              if (isNew)
                Shelf(
                  title: 'الراتب',
                  padding: const EdgeInsets.all(16),
                  divided: false,
                  children: [
                    PayTypePicker(
                      selected: _payType,
                      onChanged: (v) => setState(() => _payType = v),
                    ),
                    const SizedBox(height: 14),
                    MoneyField(
                      controller: _rate,
                      label: 'كم ${payTypeUnit[_payType]}؟',
                      allowZero: false,
                    ),
                    const SizedBox(height: 12),
                    _startField(),
                  ],
                )
              else
                // الراتب يُعدّل من هنا فيظهر التغيير فورًا.
                Live<EmployeeAccount>(
                  watch: () =>
                      AppScope.of(context).employees.watchAccount(_old!.id),
                  builder: (context, v) {
                    final a = v ?? widget.existing!;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _Terms(a),
                        Shelf(
                          padding: const EdgeInsets.all(16),
                          divided: false,
                          children: [_startField()],
                        ),
                        const SizedBox(height: 20),
                        if (a.employee.archived)
                          OutlinedButton(
                            onPressed: () => _restore(a),
                            child: const Text('إرجاعه للعمل'),
                          )
                        else
                          TextButton(
                            style: TextButton.styleFrom(
                              foregroundColor: context.colors.error,
                            ),
                            onPressed: () => _archive(a),
                            child: const Text('إنهاء عمل الموظف'),
                          ),
                      ],
                    );
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _startField() {
    final settled = widget.existing?.settled;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DateField(
          label: 'حساب الراتب يبدأ من',
          value: _payFrom,
          first: DateTime.parse(settled == null ? _hire : addDays(settled, 1)),
          last: DateTime.now().add(const Duration(days: 60)),
          onChanged: (d) => setState(() => _start = d),
        ),
        const SizedBox(height: 6),
        Text(
          settled == null
              ? 'الأسبوع والشهر يُعدّان من هذا اليوم، وما قبله بلا راتب.'
              : 'الراتب محسوب حتى ${dayText(settled)}. غيّر هذا اليوم إن '
                    'كانت بعدها أيام بلا راتب.',
          style: context.texts.bodySmall,
        ),
      ],
    );
  }
}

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
  Widget build(BuildContext context) => ChoiceRow<String>(
    options: payTypeLabels,
    selected: selected,
    onChanged: onChanged,
  );
}

/// راتب الموظف الآن وما قبله، وتغييره أو تصحيحه.
class _Terms extends StatelessWidget {
  const _Terms(this.a);
  final EmployeeAccount a;

  @override
  Widget build(BuildContext context) {
    final now = a.term;
    return Shelf(
      title: 'الراتب',
      children: [
        for (final t in a.terms.reversed)
          ListTile(
            title: Text(payText(t)),
            subtitle: Text(
              t.id == now?.id
                  ? 'يسري الآن، من ${dateText(t.effectiveFrom)}'
                  : t.effectiveFrom.compareTo(todayLocal()) > 0
                  ? 'يبدأ ${dateText(t.effectiveFrom)}'
                  : 'من ${dateText(t.effectiveFrom)}',
            ),
            trailing: TextButton(
              onPressed: () => _openTerm(context, a, t),
              child: const Text('تصحيح'),
            ),
          ),
        ListTile(
          title: Text(
            'تغيير الراتب',
            style: context.texts.labelLarge?.copyWith(
              color: context.colors.primary,
            ),
          ),
          subtitle: const Text('زيادة أو نوع راتب جديد من يوم تحدده'),
          onTap: () => _openTerm(context, a, null),
        ),
      ],
    );
  }
}

Future<void> _openTerm(
  BuildContext context,
  EmployeeAccount a,
  EmployeePayTerm? fixing,
) async {
  final done = await showSheet<String>(
    context,
    title: fixing == null ? 'تغيير الراتب' : 'تصحيح الراتب',
    subtitle: fixing == null
        ? 'ما قبل يوم التغيير يبقى بالراتب القديم'
        : 'إن كان مكتوبًا غلطًا من الأصل',
    builder: (_) => _TermForm(a: a, fixing: fixing),
  );
  if (done != null && context.mounted) showSuccess(context, done);
}

class _TermForm extends StatefulWidget {
  const _TermForm({required this.a, this.fixing});
  final EmployeeAccount a;

  /// الأجر الذي يُصحَّح، أو null لأجر جديد.
  final EmployeePayTerm? fixing;

  @override
  State<_TermForm> createState() => _TermFormState();
}

class _TermFormState extends State<_TermForm> {
  final _form = GlobalKey<FormState>();
  late String _type =
      widget.fixing?.payType ?? widget.a.term?.payType ?? 'monthly';
  late final _rate = TextEditingController(
    text: widget.fixing == null ? null : Money(widget.fixing!.rate).toInput(),
  );
  late String _from = widget.fixing?.effectiveFrom ?? _nextStart;
  bool _saving = false;

  /// كم تتغير الرواتب المسجلة بهذا التعديل.
  Money _effect = const Money.zero();

  /// بداية أول أسبوع أو شهر لم يُحسب: التغيير لا يقسم فترة جارية.
  String get _nextStart {
    final d = widget.a.dues;
    if (d.runningEnd case final end?) return addDays(end, 1);
    final today = todayLocal();
    return d.start.compareTo(today) > 0 ? d.start : today;
  }

  @override
  void dispose() {
    _rate.dispose();
    super.dispose();
  }

  int _asked = 0;

  Future<void> _refresh() async {
    final rate = Money.tryParse(_rate.text);
    final mine = ++_asked;
    if (rate == null || !rate.isPositive) {
      setState(() => _effect = const Money.zero());
      return;
    }
    final v = await AppScope.of(context).employees.payChangeEffect(
      widget.a.employee.id,
      termId: widget.fixing?.id,
      payType: _type,
      rate: rate,
      from: _from,
    );
    // كتابة أسرع من الحساب: النتيجة الأخيرة فقط.
    if (mounted && mine == _asked) setState(() => _effect = v);
  }

  void _set(VoidCallback change) {
    setState(change);
    _refresh();
  }

  Future<void> _do(Future<void> Function() op, String done) async {
    setState(() => _saving = true);
    final ok = await runGuarded(context, op);
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) Navigator.pop(context, done);
  }

  void _save() {
    if (!_form.currentState!.validate()) return;
    final s = AppScope.of(context).employees;
    final ctx = SessionScope.of(context);
    final id = widget.a.employee.id;
    final rate = Money.parse(_rate.text);
    final fixing = widget.fixing;
    _do(
      () => fixing == null
          ? s.changePayTerms(
              ctx,
              employeeId: id,
              payType: _type,
              rate: rate,
              effectiveFrom: _from,
              recalc: true,
            )
          : s.fixPayTerm(
              ctx,
              employeeId: id,
              termId: fixing.id,
              payType: _type,
              rate: rate,
              effectiveFrom: _from,
            ),
      'صار الراتب ${rate.format()} ${payTypeUnit[_type]}',
    );
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.a;
    final fixing = widget.fixing;
    final s = AppScope.of(context).employees;
    final ctx = SessionScope.of(context);
    return Form(
      key: _form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PayTypePicker(
            selected: _type,
            onChanged: (v) => _set(() => _type = v),
          ),
          const SizedBox(height: 14),
          MoneyField(
            controller: _rate,
            label: 'كم ${payTypeUnit[_type]}؟',
            allowZero: false,
            big: true,
            onChanged: (_) => _set(() {}),
          ),
          const SizedBox(height: 12),
          DateField(
            label: 'يسري من يوم',
            value: _from,
            first: DateTime.parse(a.employee.hireDate),
            onChanged: (d) => _set(() => _from = d),
          ),
          if (!_effect.isZero)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                'تاريخ السريان داخل رواتب مسجلة، فيُعاد حسابها: '
                '${_effect.isPositive ? 'تزيد ${_effect.format()}' : 'تنقص ${(-_effect).format()}'}.',
                style: context.texts.bodyMedium?.copyWith(
                  color: context.appColors.warning,
                ),
              ),
            ),
          const SizedBox(height: 18),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: Text(fixing == null ? 'تغيير الراتب' : 'حفظ التصحيح'),
          ),
          if (fixing != null && a.terms.length > 1)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: TextButton(
                style: TextButton.styleFrom(
                  foregroundColor: context.colors.error,
                ),
                onPressed: _saving
                    ? null
                    : () => _do(
                        () => s.removePayTerm(
                          ctx,
                          employeeId: a.employee.id,
                          termId: fixing.id,
                        ),
                        'حُذف الراتب المسجل غلطًا',
                      ),
                child: const Text('حذف هذا الراتب'),
              ),
            ),
        ],
      ),
    );
  }
}
