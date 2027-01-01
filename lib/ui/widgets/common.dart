import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors.dart';
import '../../core/money.dart';
import '../../core/sfx.dart';
import '../../core/format.dart';
import '../theme.dart';
import 'design.dart';

export '../../core/format.dart';
export 'design.dart';

/// رسالة خطأ واضحة في نافذة.
Future<void> showErrorDialog(BuildContext context, Object error) {
  Sounds.instance.play(Sfx.error);
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: Icon(Icons.error_outline, color: Theme.of(ctx).colorScheme.error),
      title: const Text('تعذر إتمام العملية'),
      content: Text(friendlyDates(userMessage(error))),
      actions: [
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size(100, 44)),
          onPressed: () => Navigator.pop(ctx),
          child: const Text('حسنًا'),
        ),
      ],
    ),
  );
}

/// تم: شريط أخضر أسفل الشاشة. [action] زر فيه لما قد يلزم بعدها، كالطباعة.
void showSuccess(
  BuildContext context,
  String message, {
  bool sound = true,
  String? action,
  VoidCallback? onAction,
}) {
  if (sound) Sounds.instance.play(Sfx.saved);
  final ink = context.appColors.onSuccess;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Row(
          children: [
            Icon(Icons.check_circle, color: ink),
            const SizedBox(width: 12),
            Expanded(
              child: Text(message, style: TextStyle(color: ink)),
            ),
          ],
        ),
        backgroundColor: context.appColors.success,
        duration: Duration(seconds: action == null ? 4 : 6),
        // بدونها يبقى الشريط ظاهرًا ويغطي الأزرار حتى يُضغط.
        persist: false,
        action: action == null
            ? null
            : SnackBarAction(
                label: action,
                textColor: ink,
                onPressed: onAction!,
              ),
      ),
    );
}

/// خبر قصير أسفل الشاشة.
void showNote(BuildContext context, String message) =>
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));

/// تنفيذ عملية مع إظهار الخطأ إن فشلت. يعيد true عند النجاح.
Future<bool> runGuarded(
  BuildContext context,
  Future<void> Function() op,
) async {
  try {
    await op();
    return true;
  } catch (e) {
    if (context.mounted) await showErrorDialog(context, e);
    return false;
  }
}

Future<bool> confirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  String confirm = 'تأكيد',
  String cancel = 'إلغاء',
  bool danger = false,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: Text(cancel),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            minimumSize: const Size(110, 44),
            backgroundColor: danger ? Theme.of(ctx).colorScheme.error : null,
          ),
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(confirm),
        ),
      ],
    ),
  );
  return ok == true;
}

/// صفحة فيها ما لم يُحفظ: الرجوع بالخطأ يسأل أولًا.
class LeaveGuard extends StatelessWidget {
  const LeaveGuard({super.key, required this.dirty, required this.child});
  final bool dirty;
  final Widget child;

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !dirty,
    onPopInvokedWithResult: (didPop, _) async {
      if (didPop) return;
      final leave = await confirmDialog(
        context,
        title: 'الخروج بدون حفظ',
        message: 'ما كتبته في هذه الصفحة لم يُحفظ بعد.',
        confirm: 'خروج بدون حفظ',
        cancel: 'متابعة',
        danger: true,
      );
      if (leave && context.mounted) Navigator.of(context).pop();
    },
    child: child,
  );
}

/// يطلب نصًا (سبب الإلغاء، ملاحظة...). الفارغ مقبول عند [optional].
Future<String?> askText(
  BuildContext context, {
  required String title,
  required String label,
  String confirm = 'حفظ',
  String? initial,
  bool optional = false,
  bool number = false,
}) {
  final c = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: c,
        autofocus: true,
        keyboardType: number
            ? const TextInputType.numberWithOptions(decimal: true)
            : null,
        decoration: InputDecoration(labelText: label),
        minLines: 1,
        maxLines: number ? 1 : 3,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('إلغاء'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size(100, 44)),
          onPressed: () {
            if (!optional && c.text.trim().isEmpty) return;
            Navigator.pop(ctx, c.text.trim());
          },
          child: Text(confirm),
        ),
      ],
    ),
  );
}

/// سبب بضغطة: أسباب جاهزة أولها محدد، و«سبب آخر» للكتابة. null = رجوع.
Future<String?> askReason(
  BuildContext context, {
  required String title,
  required List<String> reasons,
  required String confirm,
  String? message,
  bool danger = true,
}) => showSheet<String>(
  context,
  title: title,
  subtitle: message,
  builder: (_) =>
      _ReasonForm(reasons: reasons, confirm: confirm, danger: danger),
);

class _ReasonForm extends StatelessWidget {
  _ReasonForm({
    required this.reasons,
    required this.confirm,
    required this.danger,
  });
  final List<String> reasons;
  final String confirm;
  final bool danger;
  final _reason = GlobalKey<ReasonFieldState>();

  void _done(BuildContext context) {
    final r = _reason.currentState!.read();
    if (r != null) Navigator.pop(context, r);
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ReasonField(
        key: _reason,
        reasons: reasons,
        onSubmitted: () => _done(context),
      ),
      const SizedBox(height: 20),
      FilledButton(
        style: danger ? dangerStyle(context) : null,
        onPressed: () => _done(context),
        child: Text(confirm),
      ),
    ],
  );
}

/// زر ممتلئ لما لا يُرجع عنه.
ButtonStyle dangerStyle(BuildContext context) => FilledButton.styleFrom(
  backgroundColor: context.colors.error,
  foregroundColor: context.colors.onError,
);

/// أسباب جاهزة بكبسولات أولها محدد، و«سبب آخر» للكتابة.
class ReasonField extends StatefulWidget {
  const ReasonField({super.key, required this.reasons, this.onSubmitted});
  final List<String> reasons;
  final VoidCallback? onSubmitted;

  @override
  State<ReasonField> createState() => ReasonFieldState();
}

class ReasonFieldState extends State<ReasonField> {
  static const _other = 'سبب آخر';
  late String _picked = widget.reasons.first;
  final _text = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  /// السبب، أو null إن اختير «سبب آخر» ولم يُكتب، ويظهر ذلك تحته.
  String? read() {
    if (_picked != _other) return _picked;
    final typed = _text.text.trim();
    if (typed.isNotEmpty) return typed;
    setState(() => _error = 'اكتب السبب، أو اختر واحدًا من فوق');
    return null;
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ChoiceRow<String>(
        options: {for (final r in widget.reasons) r: r, _other: _other},
        selected: _picked,
        onChanged: (v) => setState(() => _picked = v),
      ),
      if (_picked == _other) ...[
        const SizedBox(height: 12),
        TextField(
          controller: _text,
          autofocus: true,
          onSubmitted: (_) => widget.onSubmitted?.call(),
          decoration: InputDecoration(labelText: 'السبب', errorText: _error),
        ),
      ],
    ],
  );
}

/// ما أُخفي من قائمة، مطويًا في آخرها.
class HiddenRows extends StatelessWidget {
  const HiddenRows({
    super.key,
    required this.label,
    required this.open,
    required this.onToggle,
    required this.children,
  });
  final String label;
  final bool open;
  final VoidCallback onToggle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => children.isEmpty
      ? const SizedBox.shrink()
      : Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 12),
            TextButton(
              onPressed: onToggle,
              child: Text(open ? 'طيّ $label' : '$label (${children.length})'),
            ),
            if (open) Shelf(margin: EdgeInsets.zero, children: children),
          ],
        );
}

/// إخفاء زبون أو مورد من القائمة أو إرجاعه إليها، آخر نموذج تعديله.
class HideButton extends StatelessWidget {
  const HideButton({
    super.key,
    required this.name,
    required this.hidden,
    required this.onSet,
  });
  final String name;
  final bool hidden;
  final Future<void> Function({required bool hidden}) onSet;

  Future<void> _tap(BuildContext context) async {
    if (!hidden &&
        !await confirmDialog(
          context,
          title: 'إخفاء $name',
          message:
              'لا يظهر في القائمة ولا في الاختيار. فواتيره وحسابه تبقى كما هي، '
              'وتقدر ترجعه من آخر القائمة.',
          confirm: 'إخفاء',
          danger: true,
        )) {
      return;
    }
    if (!context.mounted) return;
    final ok = await runGuarded(context, () => onSet(hidden: !hidden));
    if (!ok || !context.mounted) return;
    showSuccess(context, hidden ? 'رجع $name للقائمة' : 'أُخفي $name');
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => hidden
      ? OutlinedButton(
          onPressed: () => _tap(context),
          child: const Text('إرجاع للقائمة'),
        )
      : DangerButton('إخفاء من القائمة', onPressed: () => _tap(context));
}

/// يطلب عددًا صحيحًا.
Future<int?> askInt(
  BuildContext context, {
  required String title,
  required String label,
  int? initial,
  int min = 0,
}) {
  final c = TextEditingController(text: initial?.toString() ?? '');
  String? error;
  return showDialog<int>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: c,
          autofocus: true,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: InputDecoration(labelText: label, errorText: error),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(100, 44)),
            onPressed: () {
              final v = int.tryParse(c.text);
              if (v == null || v < min) {
                setState(() => error = 'أدخل رقمًا صحيحًا ($min أو أكثر)');
                return;
              }
              Navigator.pop(ctx, v);
            },
            child: const Text('موافق'),
          ),
        ],
      ),
    ),
  );
}

/// حقل مبلغ بالشيكل مع التحقق (لا يقبل أكثر من خانتين عشريتين).
class MoneyField extends StatelessWidget {
  const MoneyField({
    super.key,
    required this.controller,
    required this.label,
    this.required = true,
    this.allowZero = true,
    this.onChanged,
    this.big = false,
    this.autofocus = false,
    this.helper,
  });

  final TextEditingController controller;
  final String label;
  final bool required;
  final bool allowZero;
  final ValueChanged<String>? onChanged;

  /// المبلغ هو أهم ما في النافذة: بخط كبير.
  final bool big;
  final bool autofocus;
  final String? helper;

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      controller: controller,
      autofocus: autofocus,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.right,
      style: big
          ? context.texts.headlineMedium?.copyWith(height: 1.2)
          : context.texts.titleMedium,
      onChanged: onChanged,
      decoration: InputDecoration(
        labelText: label,
        suffixText: '₪',
        helperText: helper,
      ),
      validator: (v) {
        if ((v ?? '').trim().isEmpty) return required ? 'مطلوب' : null;
        final m = Money.tryParse(v!);
        if (m == null) return 'مبلغ غير صحيح (مثال: 12.50)';
        if (!allowZero && m.isZero) return 'يجب أن يكون أكبر من صفر';
        return null;
      },
    );
  }
}

String formatDateTime(int ms) => dateTimeText(ms);

/// لون تاريخ الصلاحية: أحمر منتهي، برتقالي قريب.
Color? expiryColor(
  BuildContext context,
  String expiry,
  String today,
  String near,
) {
  if (expiry.compareTo(today) < 0) return Theme.of(context).colorScheme.error;
  if (expiry.compareTo(near) <= 0) return context.appColors.warning;
  return null;
}
