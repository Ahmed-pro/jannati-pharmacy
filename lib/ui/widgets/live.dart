import 'package:material_ui/material_ui.dart';

import '../../core/errors.dart';

export '../../data/live.dart';

/// بيانات حية على الشاشة. يشترك مرة واحدة مهما أُعيد البناء، ويقرأ من جديد
/// حين يتغيّر [on] فقط.
class Live<T> extends StatefulWidget {
  const Live({super.key, required this.watch, this.on, required this.builder});

  final Stream<T> Function() watch;

  /// ما تعتمد عليه القراءة: رقم السجل، اليوم، الفلتر. مجموعة قيم = record.
  final Object? on;

  /// القيمة null قبل أول قراءة.
  final Widget Function(BuildContext context, T? value) builder;

  @override
  State<Live<T>> createState() => _LiveState<T>();
}

class _LiveState<T> extends State<Live<T>> {
  late Stream<T> _stream = widget.watch();

  @override
  void didUpdateWidget(Live<T> old) {
    super.didUpdateWidget(old);
    if (old.on != widget.on) _stream = widget.watch();
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<T>(
    stream: _stream,
    builder: (context, snap) => snap.hasError
        ? Padding(
            padding: const EdgeInsets.all(16),
            child: Text(userMessage(snap.error!)),
          )
        : widget.builder(context, snap.data),
  );
}
