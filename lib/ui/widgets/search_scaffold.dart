import 'package:material_ui/material_ui.dart';

import 'design.dart';

/// شاشة قائمة لها بحث: رأسها كامل، ووقت البحث يبقى حقله وحده فتتسع للنتائج.
class SearchScaffold extends StatefulWidget {
  const SearchScaffold({
    super.key,
    required this.title,
    this.strength,
    this.actions,
    required this.hint,
    this.controller,
    this.onScan,
    this.floatingActionButton,
    this.bottom,
    required this.builder,
  });

  final String title;
  final Widget? strength;
  final List<Widget>? actions;
  final String hint;

  /// يُعطى لمن يكتب في البحث من خارجه، كمسح الباركود.
  final TextEditingController? controller;
  final VoidCallback? onScan;
  final Widget? floatingActionButton;

  /// شريط ثابت أسفل الشاشة.
  final Widget? bottom;

  /// [query] النص المكتوب الآن بلا فراغات حوله.
  final Widget Function(BuildContext context, String query) builder;

  @override
  State<SearchScaffold> createState() => _SearchScaffoldState();
}

class _SearchScaffoldState extends State<SearchScaffold> {
  late final _q = widget.controller ?? TextEditingController();
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _q.addListener(_refresh);
    _focus.addListener(_refresh);
  }

  @override
  void dispose() {
    _q.removeListener(_refresh);
    if (widget.controller == null) _q.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final query = _q.text.trim();
    final searching = _focus.hasFocus || query.isNotEmpty;
    return Scaffold(
      appBar: BoxBar(
        title: widget.title,
        strength: widget.strength,
        actions: widget.actions,
        collapsed: searching,
        bottom: SearchCapsule(
          hint: widget.hint,
          controller: _q,
          focusNode: _focus,
          onClose: _focus.unfocus,
          onScan: widget.onScan,
        ),
      ),
      // وقت الكتابة لا يغطي الزر العائم النتائج.
      floatingActionButton: _focus.hasFocus
          ? null
          : widget.floatingActionButton,
      bottomNavigationBar: widget.bottom,
      body: widget.builder(context, query),
    );
  }
}
