import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import 'brand.dart';
import 'design.dart';

/// صفحات ما قبل الدخول: وجه العلبة وعليه الشعار واسم الصيدلية، وتحته المطلوب
/// على رف واحد.
class EntryPage extends StatelessWidget {
  const EntryPage({
    super.key,
    this.title,
    this.message,
    this.bar,
    required this.children,
    this.logo = 120,
  });

  /// ما تطلبه الصفحة، تحت اسم الصيدلية.
  final String? title;
  final String? message;

  /// شريط علوي بزر رجوع، إن فُتحت من داخل البرنامج.
  final String? bar;
  final List<Widget> children;
  final double logo;

  @override
  Widget build(BuildContext context) {
    final t = context.texts;
    final c = context.colors;
    final w = MediaQuery.sizeOf(context).width;
    final side = w > 500 ? (w - 460) / 2 : 20.0;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: Theme.of(context).brightness == Brightness.dark
          ? SystemUiOverlayStyle.light
          : SystemUiOverlayStyle.dark,
      child: Scaffold(
        appBar: bar == null ? null : BoxBar(title: bar!),
        body: ListView(
          padding: EdgeInsets.zero,
          children: [
            Material(
              color: c.surface,
              shape: Border(bottom: BorderSide(color: c.outlineVariant)),
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(side, 28, side, 22),
                  child: Column(
                    children: [
                      BrandLogo(size: logo, full: true),
                      const SizedBox(height: 14),
                      Text(
                        brandName,
                        textAlign: TextAlign.center,
                        style: t.headlineSmall?.copyWith(
                          fontSize: 26,
                          color: c.primary,
                        ),
                      ),
                      if (title != null)
                        Text(
                          title!,
                          textAlign: TextAlign.center,
                          style: t.titleMedium,
                        ),
                      if (message != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          message!,
                          textAlign: TextAlign.center,
                          style: t.bodyMedium?.copyWith(
                            color: context.appColors.muted,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: EdgeInsets.fromLTRB(side, 20, side, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [...children, const DeveloperCredit()],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// حقل كلمة مرور بزر إظهار.
class PasswordField extends StatefulWidget {
  const PasswordField({
    super.key,
    required this.controller,
    required this.label,
    this.validator,
    this.onSubmitted,
    this.newPassword = false,
  });
  final TextEditingController controller;
  final String label;
  final FormFieldValidator<String>? validator;
  final ValueChanged<String>? onSubmitted;

  /// كلمة تُكتب لأول مرة، لا كلمة محفوظة في الجوال.
  final bool newPassword;

  @override
  State<PasswordField> createState() => _PasswordFieldState();
}

class _PasswordFieldState extends State<PasswordField> {
  bool _hide = true;

  @override
  Widget build(BuildContext context) => TextFormField(
    controller: widget.controller,
    obscureText: _hide,
    textDirection: TextDirection.ltr,
    textAlign: TextAlign.right,
    autofillHints: [
      widget.newPassword ? AutofillHints.newPassword : AutofillHints.password,
    ],
    validator: widget.validator,
    onFieldSubmitted: widget.onSubmitted,
    decoration: InputDecoration(
      labelText: widget.label,
      suffixIcon: IconButton(
        tooltip: _hide ? 'إظهار كلمة المرور' : 'إخفاء كلمة المرور',
        icon: Icon(
          _hide ? Icons.visibility_outlined : Icons.visibility_off_outlined,
        ),
        onPressed: () => setState(() => _hide = !_hide),
      ),
    ),
  );
}
