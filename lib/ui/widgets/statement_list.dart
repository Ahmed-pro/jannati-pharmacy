import 'package:material_ui/material_ui.dart';

import '../../data/repo/statement.dart';
import 'common.dart';

/// كشف حساب (الأحدث أولًا) مع زر عكس اختياري للقيود القابلة للعكس.
class StatementList extends StatelessWidget {
  const StatementList({
    super.key,
    required this.entries,
    this.onReverse,
    this.debitColor,
  });

  final List<StatementEntry> entries;
  final void Function(StatementEntry)? onReverse;
  final Color? debitColor;

  @override
  Widget build(BuildContext context) {
    if (entries.isEmpty) {
      return const Card(child: ListTile(title: Text('لا توجد حركات')));
    }
    return Card(
      child: Column(
        children: [
          for (final e in entries.reversed)
            ListTile(
              dense: true,
              title: Text(e.description),
              subtitle: Text([formatDateTime(e.at), ?e.byName].join(' • ')),
              onLongPress: onReverse != null && e.reversible
                  ? () => onReverse!(e)
                  : null,
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        e.debit.isPositive
                            ? '+${e.debit.format()}'
                            : '-${e.credit.format()}',
                        textDirection: TextDirection.ltr,
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: e.debit.isPositive ? debitColor : null,
                        ),
                      ),
                      Text(
                        'الرصيد: ${e.balance.format()}',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ],
                  ),
                  if (onReverse != null && e.reversible)
                    IconButton(
                      tooltip: 'عكس',
                      icon: const Icon(Icons.undo, size: 20),
                      onPressed: () => onReverse!(e),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
