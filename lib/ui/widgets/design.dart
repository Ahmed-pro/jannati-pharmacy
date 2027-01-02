import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../theme.dart';

/// قطع التصميم المشتركة. فكرتها علبة الدواء وشريطه: اسم كبير وتحته «التركيز»،
/// وأيام في جيوب شريط، وكبسولة لما يُقسم.

/// دلالة اللون: معلومة، جيد، يحتاج انتباهًا، مشكلة.
enum Tint { info, good, warn, bad, quiet }

/// لون ممتلئ ونصه، ولون خفيف ونصه.
({Color solid, Color onSolid, Color soft, Color onSoft}) tintColors(
  BuildContext context,
  Tint tone,
) {
  final c = context.colors;
  final x = context.appColors;
  return switch (tone) {
    Tint.info => (
      solid: c.primary,
      onSolid: c.onPrimary,
      soft: c.primaryContainer,
      onSoft: c.onPrimaryContainer,
    ),
    Tint.good => (
      solid: x.success,
      onSolid: x.onSuccess,
      soft: x.successContainer,
      onSoft: x.onSuccessContainer,
    ),
    Tint.warn => (
      solid: x.warning,
      onSolid: c.surface,
      soft: x.warningContainer,
      onSoft: x.onWarningContainer,
    ),
    Tint.bad => (
      solid: c.error,
      onSolid: c.onError,
      soft: c.errorContainer,
      onSoft: c.onErrorContainer,
    ),
    Tint.quiet => (
      solid: c.surfaceContainerHighest,
      onSolid: c.onSurface,
      soft: c.surfaceContainer,
      onSoft: c.onSurfaceVariant,
    ),
  };
}

/// «التركيز»: الرقم الذي تُفتح الشاشة من أجله، مطبوع كما على علبة الدواء.
class Strength extends StatelessWidget {
  const Strength(
    this.value, {
    super.key,
    this.label,
    this.tint = Tint.info,
    this.size = 17,
  });

  final String value;
  final String? label;
  final Tint tint;
  final double size;

  @override
  Widget build(BuildContext context) {
    final t = tintColors(context, tint);
    // الرقم لا يُقص أبدًا: يصغر إن ضاق المكان، والوصف يأخذ ما بقي.
    return LayoutBuilder(
      builder: (context, box) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: box.maxWidth),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Container(
                padding: EdgeInsets.fromLTRB(size * 0.6, 2, size * 0.6, 3),
                decoration: BoxDecoration(
                  color: t.soft,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  bidi(value),
                  maxLines: 1,
                  style: TextStyle(
                    fontFamily: textFont,
                    fontSize: size,
                    height: 1.35,
                    fontWeight: FontWeight.w700,
                    color: t.onSoft,
                  ),
                ),
              ),
            ),
          ),
          if (label != null)
            Flexible(
              child: Padding(
                padding: const EdgeInsetsDirectional.only(start: 10),
                child: Text(
                  label!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.texts.bodyMedium?.copyWith(
                    color: context.appColors.muted,
                    height: 1.35,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// القسم داخل الشاشة الرئيسية: [onMenu] يفتح قائمة الأقسام.
class ShellScope extends InheritedWidget {
  const ShellScope({super.key, required this.onMenu, required super.child});
  final VoidCallback onMenu;

  static ShellScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ShellScope>();

  @override
  bool updateShouldNotify(ShellScope old) => false;
}

/// زر قائمة الأقسام.
class SectionsButton extends StatelessWidget {
  const SectionsButton({super.key, required this.onPressed});
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: 'كل الأقسام',
    icon: const Icon(Icons.menu),
    onPressed: onPressed,
  );
}

/// أيقونة داخل مربع مدوّر بلون خفيف.
class IconBubble extends StatelessWidget {
  const IconBubble(this.icon, {super.key, required this.color, this.size = 42});
  final IconData icon;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.13),
      borderRadius: BorderRadius.circular(size * 0.32),
    ),
    child: Icon(icon, color: color, size: size * 0.52),
  );
}

/// رأس الشاشة: اسمها، وتحته التركيز إن وُجد.
class BoxBar extends StatelessWidget implements PreferredSizeWidget {
  const BoxBar({
    super.key,
    required this.title,
    this.strength,
    this.actions,
    this.bottom,
    this.leading,
    this.entity = false,
    this.collapsed = false,
  });

  final String title;
  final Widget? strength;
  final List<Widget>? actions;
  final PreferredSizeWidget? bottom;
  final Widget? leading;

  /// اسم دواء أو شخص أو رقم فاتورة، لا اسم قسم: بخط النصوص.
  final bool entity;

  /// وقت البحث: يبقى [bottom] وحده فتتسع الشاشة للنتائج.
  final bool collapsed;

  double get _height => collapsed
      ? 0
      : strength == null
      ? 60
      : 96;

  @override
  Size get preferredSize =>
      Size.fromHeight(_height + (bottom?.preferredSize.height ?? 0));

  @override
  Widget build(BuildContext context) {
    if (collapsed) {
      return AppBar(
        toolbarHeight: 0,
        automaticallyImplyLeading: false,
        bottom: bottom,
      );
    }
    final t = context.texts;
    final open = ShellScope.maybeOf(context)?.onMenu;
    final menu = open != null ? SectionsButton(onPressed: open) : null;
    final hasLeading =
        leading != null ||
        menu != null ||
        (ModalRoute.of(context)?.impliesAppBarDismissal ?? false);
    return AppBar(
      toolbarHeight: _height,
      leading: leading ?? menu,
      titleSpacing: hasLeading ? 4 : 16,
      // الارتفاع ثابت، فالخط المكبّر جدًا يُحد هنا فقط.
      title: MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.2,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (entity)
              _EntityTitle(bidi(title))
            else
              Text(
                bidi(title),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.titleLarge,
              ),
            if (strength != null) ...[const SizedBox(height: 4), strength!],
          ],
        ),
      ),
      actions: actions,
      bottom: bottom,
    );
  }
}

/// اسم دواء أو شخص في العنوان. الطويل يظهر كاملًا على سطرين أصغر، لأن آخره
/// (التركيز والعدد) هو ما يفرّقه عن غيره.
class _EntityTitle extends StatelessWidget {
  const _EntityTitle(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final style = context.texts.titleLarge!.copyWith(
      fontFamily: textFont,
      fontSize: 20,
      height: 1.4,
    );
    return LayoutBuilder(
      builder: (context, box) {
        final line = TextPainter(
          text: TextSpan(text: text, style: style),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: 1,
        )..layout(maxWidth: box.maxWidth);
        final fits = !line.didExceedMaxLines;
        line.dispose();
        return Text(
          text,
          maxLines: fits ? 1 : 2,
          overflow: TextOverflow.ellipsis,
          style: fits ? style : style.copyWith(fontSize: 15.5, height: 1.25),
        );
      },
    );
  }
}

/// كبسولة الشعار بنصفيها: بحث، ومسح باركود إن وُجد [onScan]. تحت اسم الشاشة.
class SearchCapsule extends StatefulWidget implements PreferredSizeWidget {
  const SearchCapsule({
    super.key,
    required this.hint,
    this.controller,
    this.focusNode,
    this.onChanged,
    this.onSubmitted,
    this.onClose,
    this.onTap,
    this.onScan,
    this.scanLabel = 'مسح الباركود بالكاميرا',
    this.strong = false,
  }) : assert(controller != null || onTap != null);

  final String hint;
  final TextEditingController? controller;
  final FocusNode? focusNode;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  /// زر × والحقل فارغ: إنهاء البحث. بدونه يظهر الزر حين يوجد ما يُمسح فقط.
  final VoidCallback? onClose;

  /// بلا كتابة هنا: الضغط يفتح شاشة البحث.
  final VoidCallback? onTap;
  final VoidCallback? onScan;
  final String scanLabel;

  /// كبسولة البيع بلونها الكامل. غيرها أهدأ.
  final bool strong;

  @override
  Size get preferredSize => Size.fromHeight(strong ? 74 : 66);

  @override
  State<SearchCapsule> createState() => _SearchCapsuleState();
}

class _SearchCapsuleState extends State<SearchCapsule> {
  late final _focus = widget.focusNode ?? FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(_refresh);
  }

  @override
  void dispose() {
    _focus.removeListener(_refresh);
    if (widget.focusNode == null) _focus.dispose();
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  void _clear() {
    if (widget.controller!.text.isEmpty) {
      widget.onClose?.call();
      return;
    }
    // بعد إغلاق لوحة المفاتيح لا تُفتح من جديد لمسح الكلمة.
    final typing = _focus.hasFocus;
    widget.controller!.clear();
    widget.onChanged?.call('');
    if (typing) _focus.requestFocus();
  }

  Widget _field(Color ink) => ValueListenableBuilder(
    valueListenable: widget.controller!,
    builder: (context, v, _) => TextField(
      controller: widget.controller,
      focusNode: _focus,
      onChanged: widget.onChanged,
      onSubmitted: widget.onSubmitted,
      textInputAction: TextInputAction.search,
      style: context.texts.bodyLarge,
      textAlignVertical: TextAlignVertical.center,
      decoration: InputDecoration(
        hintText: widget.hint,
        hintMaxLines: 1,
        filled: false,
        isCollapsed: true,
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
        prefixIcon: Icon(Icons.search, color: ink),
        prefixIconConstraints: const BoxConstraints(minWidth: 52),
        suffixIcon:
            v.text.isEmpty && !(widget.onClose != null && _focus.hasFocus)
            ? null
            : IconButton(
                tooltip: 'مسح البحث',
                icon: const Icon(Icons.close),
                onPressed: _clear,
              ),
      ),
    ),
  );

  Widget _fake(Color ink) => InkWell(
    onTap: widget.onTap,
    child: Padding(
      padding: const EdgeInsetsDirectional.only(start: 18),
      child: Row(
        children: [
          Icon(Icons.search, color: ink),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              widget.hint,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.texts.bodyLarge?.copyWith(
                color: context.colors.onSurfaceVariant,
                fontWeight: FontWeight.w400,
              ),
            ),
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final strong = widget.strong;
    final lit = strong || _focus.hasFocus;
    final ink = lit ? c.primary : c.onSurfaceVariant;
    return Padding(
      padding: pagePadding(context, top: 2, bottom: strong ? 16 : 14),
      child: SizedBox(
        height: strong ? 56 : 50,
        child: Material(
          color: strong ? c.surface : c.surfaceContainerLow,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(
              color: lit ? c.primary : c.outlineVariant,
              width: lit ? 2 : 1,
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: widget.onTap != null ? _fake(ink) : _field(ink)),
              if (widget.onScan != null)
                Tooltip(
                  message: widget.scanLabel,
                  child: Material(
                    color: strong ? c.primary : c.primaryContainer,
                    child: InkWell(
                      onTap: widget.onScan,
                      child: SizedBox(
                        width: strong ? 86 : 68,
                        child: Icon(
                          Icons.qr_code_scanner,
                          color: strong ? c.onPrimary : c.onPrimaryContainer,
                          size: strong ? 27 : 24,
                          semanticLabel: widget.scanLabel,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// هوامش الصفحة، وعلى الشاشات العريضة يبقى المحتوى بعرض مقروء في الوسط.
EdgeInsets pagePadding(
  BuildContext context, {
  double top = 0,
  double bottom = 24,
}) {
  final w = MediaQuery.sizeOf(context).width;
  final side = w > 752 ? (w - 720) / 2 : 16.0;
  return EdgeInsets.fromLTRB(side, top, side, bottom);
}

/// رفّ: مجموعة أسطر على سطح واحد، وعنوانها فوقه.
class Shelf extends StatelessWidget {
  const Shelf({
    super.key,
    this.title,
    this.trailing,
    required this.children,
    this.divided = true,
    this.padding = EdgeInsets.zero,
    this.margin = const EdgeInsets.only(top: 18),
  });

  final String? title;
  final Widget? trailing;
  final List<Widget> children;

  /// خط رفيع بين الأسطر.
  final bool divided;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry margin;

  @override
  Widget build(BuildContext context) => Padding(
    padding: margin,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (title != null)
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(4, 0, 0, 6),
            child: Row(
              children: [
                Expanded(child: ShelfTitle(title!)),
                ?trailing,
              ],
            ),
          ),
        Material(
          color: context.colors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(color: context.colors.outlineVariant),
          ),
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: padding,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (i, w) in children.indexed) ...[
                  if (divided && i > 0)
                    const Divider(indent: 16, endIndent: 16),
                  w,
                ],
              ],
            ),
          ),
        ),
      ],
    ),
  );
}

/// قائمة طويلة على رفّ واحد: لا تُبنى إلا أسطرها الظاهرة. [top] و[end] ما
/// قبلها وما بعدها.
class ShelfListView extends StatelessWidget {
  const ShelfListView({
    super.key,
    required this.count,
    required this.row,
    this.top = const [],
    this.end = const [],
    this.bottom = 24,
  });
  final int count;
  final Widget Function(int i) row;
  final List<Widget> top;
  final List<Widget> end;
  final double bottom;

  @override
  Widget build(BuildContext context) {
    final side = pagePadding(context).copyWith(top: 0, bottom: 0);
    return CustomScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        SliverPadding(
          padding: side.copyWith(top: 12),
          sliver: SliverList.list(children: top),
        ),
        SliverPadding(
          padding: side,
          sliver: DecoratedSliver(
            decoration: BoxDecoration(
              color: context.colors.surface,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: context.colors.outlineVariant),
            ),
            sliver: SliverList.separated(
              itemCount: count,
              itemBuilder: (_, i) =>
                  Material(type: MaterialType.transparency, child: row(i)),
              separatorBuilder: (_, _) =>
                  const Divider(indent: 16, endIndent: 16),
            ),
          ),
        ),
        SliverPadding(
          padding: side.copyWith(bottom: bottom),
          sliver: SliverList.list(children: end),
        ),
      ],
    );
  }
}

class ShelfTitle extends StatelessWidget {
  const ShelfTitle(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: context.texts.titleLarge?.copyWith(fontSize: 15.5, height: 1.7),
  );
}

/// جزء من كل: مبلغه واسمه ولونه.
class MeterPart {
  const MeterPart(this.label, this.value, this.text, this.color);
  final String label;
  final int value;
  final String text;
  final Color color;
}

/// الكبسولة: كل واحد مقسوم لأجزائه، وتحته اسم كل جزء ومبلغه.
class CapsuleMeter extends StatelessWidget {
  const CapsuleMeter({super.key, required this.parts, this.height = 10});
  final List<MeterPart> parts;
  final double height;

  @override
  Widget build(BuildContext context) {
    final shown = parts.where((p) => p.value > 0).toList();
    final still = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      label: shown.map((p) => '${p.label} ${p.text}').join('، '),
      excludeSemantics: true,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(height),
        child: SizedBox(
          height: height,
          child: shown.isEmpty
              ? ColoredBox(
                  color: context.colors.surfaceContainerHigh,
                  child: const SizedBox.expand(),
                )
              : TweenAnimationBuilder<double>(
                  tween: Tween(begin: still ? 1 : 0, end: 1),
                  duration: still
                      ? Duration.zero
                      : const Duration(milliseconds: 420),
                  curve: Curves.easeOutCubic,
                  builder: (context, v, child) => Align(
                    alignment: AlignmentDirectional.centerStart,
                    widthFactor: 1,
                    child: FractionallySizedBox(
                      widthFactor: v,
                      alignment: AlignmentDirectional.centerStart,
                      child: child,
                    ),
                  ),
                  child: Row(
                    children: [
                      for (final (i, p) in shown.indexed) ...[
                        if (i > 0) const SizedBox(width: 2),
                        Expanded(
                          // أصغر جزء يبقى مرئيًا.
                          flex: _flex(p.value, shown),
                          child: ColoredBox(
                            color: p.color,
                            child: const SizedBox.expand(),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
        ),
      ),
    );
  }

  static int _flex(int v, List<MeterPart> all) {
    final total = all.fold(0, (a, p) => a + p.value);
    final f = v * 1000 ~/ total;
    return f < 18 ? 18 : f;
  }
}

/// أجزاء [CapsuleMeter] بالاسم والمبلغ: لا يعتمد الفهم على اللون وحده.
class MeterLegend extends StatelessWidget {
  const MeterLegend(this.parts, {super.key});
  final List<MeterPart> parts;

  @override
  Widget build(BuildContext context) {
    final t = context.texts;
    return LayoutBuilder(
      builder: (context, box) {
        // عمودان إن اتسع المكان للاسم والمبلغ كاملين.
        const gap = 20.0;
        final two =
            parts.length > 1 &&
            (box.maxWidth - gap) / 2 >
                14 * MediaQuery.textScalerOf(context).scale(10);
        final w = two ? (box.maxWidth - gap) / 2 : box.maxWidth;
        return Wrap(
          spacing: gap,
          runSpacing: 7,
          children: [
            for (final p in parts)
              SizedBox(
                width: w,
                child: Row(
                  children: [
                    Swatch(p.color),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        p.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.bodyMedium?.copyWith(
                          color: context.appColors.muted,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      bidi(p.text),
                      style: t.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

/// سطر ينتظر فعلًا: أيقونة بلون دلالتها ونص يكفي وحده.
class AttentionRow extends StatelessWidget {
  const AttentionRow({
    super.key,
    required this.icon,
    required this.tint,
    required this.text,
    this.hint,
    required this.onTap,
  });
  final IconData icon;
  final Tint tint;
  final String text;
  final String? hint;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = tintColors(context, tint);
    return ListTile(
      leading: Container(
        width: 42,
        height: 42,
        decoration: BoxDecoration(
          color: t.soft,
          borderRadius: BorderRadius.circular(13),
        ),
        child: Icon(icon, size: 22, color: t.onSoft),
      ),
      title: Text(text),
      subtitle: hint == null
          ? null
          : Text(hint!, maxLines: 2, overflow: TextOverflow.ellipsis),
      onTap: onTap,
    );
  }
}

/// علامة لون صغيرة قبل اسم الجزء.
class Swatch extends StatelessWidget {
  const Swatch(this.color, {super.key});
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    width: 16,
    height: 8,
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(4),
    ),
  );
}

/// وسم قصير بلون خفيف: حالة أو نوع.
class Tag extends StatelessWidget {
  const Tag(this.text, {super.key, this.tint = Tint.quiet, this.icon});
  final String text;
  final Tint tint;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final t = tintColors(context, tint);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2),
      decoration: BoxDecoration(
        color: t.soft,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 15, color: t.onSoft),
            const SizedBox(width: 5),
          ],
          Flexible(
            child: Text(
              text,
              style: context.texts.labelMedium?.copyWith(color: t.onSoft),
            ),
          ),
        ],
      ),
    );
  }
}

/// سطران آخر صف القائمة، كالمبلغ والرصيد تحته. ListTile يحد ارتفاع آخره،
/// فيصغر السطران قليلًا مع خط الجوال الكبير بدل أن يُقصا.
class RowEnd extends StatelessWidget {
  const RowEnd({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    alignment: AlignmentDirectional.centerEnd,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: children,
    ),
  );
}

/// سطر "عنوان: قيمة".
class InfoRow extends StatelessWidget {
  const InfoRow(
    this.label,
    this.value, {
    super.key,
    this.bold = false,
    this.color,
    this.swatch,
    this.hint,
  });
  final String label;
  final String value;
  final bool bold;
  final Color? color;
  final Color? swatch;

  /// توضيح صغير تحت العنوان.
  final String? hint;

  @override
  Widget build(BuildContext context) {
    final t = context.texts;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (swatch != null)
            Padding(
              padding: const EdgeInsetsDirectional.only(top: 8, end: 10),
              child: Swatch(swatch!),
            ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: bold
                      ? t.titleMedium?.copyWith(fontSize: 16)
                      : t.bodyMedium?.copyWith(color: context.appColors.muted),
                ),
                if (hint != null) Text(hint!, style: t.bodySmall),
              ],
            ),
          ),
          const SizedBox(width: 12),
          // القيمة بعرضها، والعنوان يأخذ الباقي.
          ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.sizeOf(context).width * 0.55,
            ),
            child: Text(
              bidi(value),
              textAlign: TextAlign.end,
              style: (bold ? t.titleMedium : t.bodyLarge)?.copyWith(
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// كبسولة الشعار بنصفين: يوم دوام، أو يوم مضى من أسبوع الراتب.
class Pill extends StatelessWidget {
  const Pill({
    super.key,
    this.full = true,
    this.width = 30,
    this.height = 15,
    this.color,
  });

  /// فارغ: جيب لم يُستهلك بعد.
  final bool full;
  final double width;
  final double height;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final ink = color ?? context.appColors.capsule;
    return Container(
      width: width,
      height: height,
      decoration: ShapeDecoration(
        shape: StadiumBorder(
          side: BorderSide(
            color: full ? ink : c.outlineVariant,
            width: full ? 1.5 : 1,
          ),
        ),
        color: full ? null : c.surfaceContainer,
        gradient: full
            ? LinearGradient(
                begin: AlignmentDirectional.centerStart,
                end: AlignmentDirectional.centerEnd,
                colors: [ink, ink, c.surface, c.surface],
                stops: const [0, 0.5, 0.5, 1],
              )
            : null,
      ),
    );
  }
}

/// شريط دواء: كم مضى من الأسبوع أو الشهر. الشهر خط واحد لأن جيوبه كثيرة.
class BlisterStrip extends StatelessWidget {
  const BlisterStrip({super.key, required this.done, required this.total});
  final int done;
  final int total;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: total <= 7
        ? Row(
            children: [
              for (var i = 0; i < total; i++) ...[
                if (i > 0) const SizedBox(width: 6),
                Expanded(
                  child: Pill(full: i < done, width: double.infinity),
                ),
              ],
            ],
          )
        : ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: LinearProgressIndicator(
              value: done / total,
              minHeight: 10,
              color: context.appColors.capsule,
              backgroundColor: context.colors.surfaceContainerHigh,
            ),
          ),
  );
}

/// عدد يُزاد وينقص بزرين كبيرين حوله.
class CountStepper extends StatelessWidget {
  const CountStepper({
    super.key,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    required this.text,
  });
  final int value;
  final int min;
  final int max;
  final ValueChanged<int> onChanged;
  final String text;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(5),
    decoration: ShapeDecoration(
      color: context.colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: context.colors.outlineVariant),
      ),
    ),
    child: Row(
      children: [
        IconButton.filledTonal(
          tooltip: 'أقل',
          onPressed: value > min ? () => onChanged(value - 1) : null,
          icon: const Icon(Icons.remove),
        ),
        Expanded(
          child: Text(
            text,
            textAlign: TextAlign.center,
            style: context.texts.titleMedium,
          ),
        ),
        IconButton.filledTonal(
          tooltip: 'أكثر',
          onPressed: value < max ? () => onChanged(value + 1) : null,
          icon: const Icon(Icons.add),
        ),
      ],
    ),
  );
}

/// يوم أو شهر يُتنقل بينه وما قبله وما بعده. null = لا شيء في تلك الجهة.
class PeriodBar extends StatelessWidget {
  const PeriodBar({
    super.key,
    required this.label,
    required this.unit,
    required this.onPrevious,
    required this.onNext,
    this.onTap,
  });
  final String label;

  /// "اليوم" أو "الشهر"، لقارئ الشاشة.
  final String unit;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;

  /// فتح التقويم.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final style = context.texts.titleMedium;
    return Row(
      children: [
        IconButton(
          tooltip: '$unit السابق',
          icon: const Icon(Icons.chevron_left),
          onPressed: onPrevious,
        ),
        Expanded(
          child: onTap == null
              ? Text(label, textAlign: TextAlign.center, style: style)
              : TextButton(
                  onPressed: onTap,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Flexible(child: Text(label, style: style)),
                      const SizedBox(width: 8),
                      const Icon(Icons.calendar_month_outlined, size: 20),
                    ],
                  ),
                ),
        ),
        IconButton(
          tooltip: '$unit التالي',
          icon: const Icon(Icons.chevron_right),
          onPressed: onNext,
        ),
      ],
    );
  }
}

/// عدد في سطر قائمة: − العدد +. الضغط على العدد يكتبه.
class QtyStepper extends StatelessWidget {
  const QtyStepper({
    super.key,
    required this.text,
    required this.onLess,
    required this.onMore,
    this.onText,
    this.last = false,
    this.lessLabel = 'أقل',
    this.moreLabel = 'أكثر',
    this.style,
    this.minWidth = 58,
  });
  final String text;
  final VoidCallback? onLess;
  final VoidCallback? onMore;
  final VoidCallback? onText;

  /// آخر واحد: «أقل» تحذف السطر.
  final bool last;
  final String lessLabel;
  final String moreLabel;
  final TextStyle? style;
  final double minWidth;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    Widget button(
      IconData icon,
      String label,
      VoidCallback? onTap,
      Color ink,
    ) => IconButton(
      tooltip: label,
      style: IconButton.styleFrom(minimumSize: const Size(44, 44)),
      onPressed: onTap,
      icon: Icon(icon, size: 21, color: onTap == null ? c.outline : ink),
    );
    return Material(
      color: c.surfaceContainerLow,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: c.outlineVariant),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          button(
            last ? Icons.delete_outline : Icons.remove,
            last ? 'حذف' : lessLabel,
            onLess,
            last ? c.error : c.primary,
          ),
          Flexible(
            child: InkWell(
              onTap: onText,
              child: Container(
                constraints: BoxConstraints(minWidth: minWidth, minHeight: 44),
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(text, style: style ?? context.texts.titleSmall),
                ),
              ),
            ),
          ),
          button(Icons.add, moreLabel, onMore, c.primary),
        ],
      ),
    );
  }
}

/// سطر يُختار داخل نافذة: سطح خفيف بزوايا، واسم، وقيمة في آخره.
///
/// [selected] لاختيار واحد من عدة أسطر له شرح: علامة في أوله، والمختار مظلل.
class SheetOption extends StatelessWidget {
  const SheetOption({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
    this.icon,
    this.onTap,
    this.enabled = true,
    this.selected,
  });
  final bool? selected;
  final String title;
  final String? subtitle;
  final String? trailing;
  final IconData? icon;
  final VoidCallback? onTap;
  final bool enabled;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Material(
      color: selected == true
          ? tintColors(context, Tint.info).soft
          : context.colors.surfaceContainerLow,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: selected == true
              ? context.colors.primary
              : context.colors.outlineVariant,
        ),
      ),
      child: ListTile(
        enabled: enabled,
        selected: selected ?? false,
        minTileHeight: 58,
        leading: switch (selected) {
          null => icon == null ? null : Icon(icon),
          final on => Icon(
            on ? Icons.radio_button_checked : Icons.radio_button_unchecked,
            color: on ? context.colors.primary : null,
          ),
        },
        title: Text(bidi(title)),
        subtitle: subtitle == null ? null : Text(subtitle!),
        trailing: trailing == null
            ? null
            : Text(
                bidi(trailing!),
                style: context.texts.titleMedium?.copyWith(
                  color: enabled ? null : Theme.of(context).disabledColor,
                ),
              ),
        onTap: onTap,
      ),
    ),
  );
}

/// خيارات كثيرة قصيرة في أعمدة متساوية، كجيوب الشريط.
class ChoiceGrid<T> extends StatelessWidget {
  const ChoiceGrid({
    super.key,
    required this.options,
    required this.selected,
    required this.onChanged,
    this.columns = 3,
  });
  final Map<T, String> options;
  final T? selected;
  final ValueChanged<T> onChanged;
  final int columns;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    Widget cell(MapEntry<T, String> e) {
      final on = e.key == selected;
      return Expanded(
        child: Semantics(
          button: true,
          selected: on,
          child: Material(
            color: on ? c.primary : c.surface,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(color: on ? c.primary : c.outlineVariant),
            ),
            child: InkWell(
              onTap: () => onChanged(e.key),
              child: Container(
                height: 46,
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    e.value,
                    style: context.texts.labelLarge?.copyWith(
                      fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                      color: on ? c.onPrimary : c.onSurface,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    final all = options.entries.toList();
    return Column(
      children: [
        for (var i = 0; i < all.length; i += columns) ...[
          if (i > 0) const SizedBox(height: 8),
          Row(
            children: [
              for (var k = i; k < i + columns; k++) ...[
                if (k > i) const SizedBox(width: 8),
                if (k < all.length)
                  cell(all[k])
                else
                  const Expanded(child: SizedBox.shrink()),
              ],
            ],
          ),
        ],
      ],
    );
  }
}

/// زر الشاشة الأهم، ثابت أسفلها فوق لوحة المفاتيح.
class BottomAction extends StatelessWidget {
  const BottomAction({super.key, required this.child, this.top});
  final Widget child;

  /// سطر فوق الزر، مثل المجموع.
  final Widget? top;

  @override
  Widget build(BuildContext context) => Padding(
    // في مكان الشريط السفلي لا ترفعه لوحة المفاتيح وحدها.
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: Material(
      color: context.colors.surface,
      shape: Border(top: BorderSide(color: context.colors.outlineVariant)),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: pagePadding(context, top: 10, bottom: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (top != null) ...[top!, const SizedBox(height: 8)],
              child,
            ],
          ),
        ),
      ),
    ),
  );
}

/// زر حفظ نموذج: يدور وقت الحفظ ولا يُضغط مرتين.
class SaveButton extends StatelessWidget {
  const SaveButton({
    super.key,
    this.label = 'حفظ',
    required this.busy,
    required this.onPressed,
  });
  final String label;
  final bool busy;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => FilledButton(
    style: FilledButton.styleFrom(
      disabledBackgroundColor: busy ? context.colors.primary : null,
    ),
    onPressed: busy ? null : onPressed,
    child: busy
        ? SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(
              strokeWidth: 2.5,
              color: context.colors.onPrimary,
            ),
          )
        : Text(label),
  );
}

/// زر أخير هادئ لما يزيل شيئًا: حذف، إخفاء، إلغاء.
class DangerButton extends StatelessWidget {
  const DangerButton(this.label, {super.key, required this.onPressed});
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => TextButton(
    style: TextButton.styleFrom(
      foregroundColor: context.colors.error,
      minimumSize: const Size.fromHeight(48),
    ),
    onPressed: onPressed,
    child: Text(label),
  );
}

/// زر يُتم حركة مال: أخضر، ويدور وقت الحفظ.
class MoneyButton extends StatelessWidget {
  const MoneyButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.busy = false,
    this.icon,
  });
  final String label;
  final VoidCallback? onPressed;
  final bool busy;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final x = context.appColors;
    final spinner = SizedBox(
      width: 22,
      height: 22,
      child: CircularProgressIndicator(strokeWidth: 2.5, color: x.onSuccess),
    );
    return FilledButton(
      style: FilledButton.styleFrom(
        backgroundColor: x.success,
        foregroundColor: x.onSuccess,
        disabledBackgroundColor: busy ? x.success : null,
      ),
      onPressed: busy ? null : onPressed,
      child: busy
          ? spinner
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 22),
                  const SizedBox(width: 8),
                ],
                Flexible(child: Text(label, textAlign: TextAlign.center)),
              ],
            ),
    );
  }
}

/// مكان فارغ يقول ما الذي يظهر فيه وكيف يبدأ.
class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.text,
    this.hint,
    this.action,
    this.onAction,
  });
  final IconData icon;
  final String text;
  final String? hint;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final t = context.texts;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // جيب فارغ من شريط دواء.
            Container(
              width: 96,
              height: 56,
              decoration: BoxDecoration(
                color: context.colors.surfaceContainer,
                borderRadius: BorderRadius.circular(28),
                border: Border.all(color: context.colors.outlineVariant),
              ),
              child: Icon(icon, size: 26, color: context.colors.outline),
            ),
            const SizedBox(height: 14),
            Text(
              text,
              textAlign: TextAlign.center,
              style: t.titleMedium?.copyWith(fontSize: 16),
            ),
            if (hint != null) ...[
              const SizedBox(height: 4),
              Text(
                hint!,
                textAlign: TextAlign.center,
                style: t.bodyMedium?.copyWith(color: context.appColors.muted),
              ),
            ],
            if (action != null) ...[
              const SizedBox(height: 16),
              FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size(160, 50)),
                onPressed: onAction,
                child: Text(action!),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// نافذة من أسفل الشاشة: عنوان ومحتوى وزر، وترتفع فوق لوحة المفاتيح.
///
/// [dismissible] = false لما لا يجوز إغلاقه بلمسة خاطئة.
Future<T?> showSheet<T>(
  BuildContext context, {
  required String title,
  String? subtitle,
  bool dismissible = true,
  required WidgetBuilder builder,
}) => showModalBottomSheet<T>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: dismissible,
  isDismissible: dismissible,
  enableDrag: dismissible,
  constraints: const BoxConstraints(maxWidth: 600),
  builder: (sheet) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(sheet).bottom),
    child: SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(20, dismissible ? 0 : 20, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(bidi(title), style: sheet.texts.titleLarge),
            if (subtitle != null)
              Text(
                subtitle,
                style: sheet.texts.bodyMedium?.copyWith(
                  color: sheet.appColors.muted,
                ),
              ),
            const SizedBox(height: 14),
            Builder(builder: builder),
          ],
        ),
      ),
    ),
  ),
);

/// كبسولات اختيار متجاورة. مسافة الصفوف من مساحة لمس الكبسولة (48)، وتزيد
/// مع خط الجوال الكبير لأن الكبسولة تملأ مساحتها.
class ChipWrap extends StatelessWidget {
  const ChipWrap({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: ((MediaQuery.textScalerOf(context).scale(10) - 10) * 2).clamp(
      0,
      10,
    ),
    children: children,
  );
}

/// خانتان جنب بعض، وتحت بعض حين يضيق المكان عن اسميهما (جوال صغير أو خط
/// كبير). [need] أقل عرض يكفي الخانة الواحدة.
class FieldPair extends StatelessWidget {
  const FieldPair(this.first, this.second, {super.key, this.need = 112});
  final Widget first;
  final Widget second;
  final double need;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) =>
        (box.maxWidth - 10) / 2 <
            need * MediaQuery.textScalerOf(context).scale(10) / 10
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [first, const SizedBox(height: 12), second],
          )
        : Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: first),
              const SizedBox(width: 10),
              Expanded(child: second),
            ],
          ),
  );
}

/// اختيار واحد من قائمة قصيرة بكبسولات. [T] قد تكون null كخيار.
class ChoiceRow<T> extends StatelessWidget {
  const ChoiceRow({
    super.key,
    required this.options,
    required this.selected,
    required this.onChanged,
    this.icons = const {},
  });

  final Map<T, String> options;
  final T selected;
  final ValueChanged<T> onChanged;
  final Map<T, IconData> icons;

  @override
  Widget build(BuildContext context) => ChipWrap(
    children: [
      for (final e in options.entries)
        ChoiceChip(
          avatar: icons[e.key] == null
              ? null
              : Icon(
                  icons[e.key],
                  size: 18,
                  color: selected == e.key
                      ? context.colors.onPrimary
                      : context.colors.onSurfaceVariant,
                ),
          label: Text(e.value),
          selected: selected == e.key,
          showCheckmark: false,
          onSelected: (_) => onChanged(e.key),
        ),
    ],
  );
}

/// عنوان حقل أو مجموعة خيارات داخل نموذج.
class FieldLabel extends StatelessWidget {
  const FieldLabel(this.text, {super.key, this.top = 18});
  final String text;
  final double top;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(top: top, bottom: 6),
    child: Text(text, style: context.texts.titleSmall),
  );
}
