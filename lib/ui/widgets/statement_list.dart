import 'package:material_ui/material_ui.dart';

import '../../core/dates.dart';
import '../../data/repo/statement.dart';
import '../theme.dart';
import 'common.dart';

/// كشف حساب، الأحدث أولًا. الضغط على السطر يفتح فاتورته أو تفاصيل دفعته.
class StatementList extends StatelessWidget {
  const StatementList({super.key, required this.entries, required this.onTap});

  final List<StatementEntry> entries;
  final ValueChanged<StatementEntry> onTap;

  @override
  Widget build(BuildContext context) => Shelf(
    title: 'كشف الحساب',
    children: [
      if (entries.isEmpty)
        Padding(
          padding: const EdgeInsets.all(18),
          child: Text(
            'لا حركات بعد',
            style: context.texts.bodyMedium?.copyWith(
              color: context.appColors.muted,
            ),
          ),
        ),
      for (final e in entries.reversed) _row(context, e),
    ],
  );

  Widget _row(BuildContext context, StatementEntry e) {
    final t = context.texts;
    final faint = e.removed
        ? TextStyle(
            color: context.appColors.muted,
            decoration: TextDecoration.lineThrough,
          )
        : null;
    return ListTile(
      onTap: () => onTap(e),
      title: Text(e.description, style: faint),
      subtitle: Text(
        joinText([dayText(localDateOf(e.at)), e.byName, e.note]),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(
            bidi(
              e.debit.isPositive
                  ? '+${e.debit.format()}'
                  : '-${e.credit.format()}',
            ),
            style: t.titleSmall?.merge(faint),
          ),
          Text(
            e.removed ? 'محذوفة' : 'الرصيد ${bidi(e.balance.format())}',
            style: t.bodySmall,
          ),
        ],
      ),
    );
  }
}

/// تفاصيل دفعة في كشف الحساب، ومعها حذفها إن سُجلت بالخطأ.
Future<void> openStatementPayment(
  BuildContext context,
  StatementEntry e, {
  required String party,
  Future<void> Function(String reason)? remove,
}) => showSheet<void>(
  context,
  title: '${e.description} ${(e.debit + e.credit).format()}',
  subtitle: party,
  builder: (sheet) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      InfoRow('التاريخ', dateTimeText(e.at)),
      if (e.byName != null) InfoRow('سجّلها', e.byName!),
      if (e.note != null) InfoRow('ملاحظة', e.note!),
      if (e.removed)
        const InfoRow('الحالة', 'محذوفة، لا تُحسب')
      else
        InfoRow('الرصيد بعدها', e.balance.format()),
      if (remove != null && !e.removed) ...[
        const SizedBox(height: 14),
        OutlinedButton(
          style: OutlinedButton.styleFrom(foregroundColor: sheet.colors.error),
          onPressed: () async {
            final why = await askReason(
              sheet,
              title: 'حذف الدفعة',
              message: 'لا تُحسب بعدها في أي يوم، ويرجع الرصيد كما كان قبلها',
              reasons: const ['مبلغ خاطئ', 'سُجلت مرتين', 'حساب آخر'],
              confirm: 'حذف الدفعة',
            );
            if (why == null || !sheet.mounted) return;
            final ok = await runGuarded(sheet, () => remove(why));
            if (!ok || !sheet.mounted) return;
            Navigator.pop(sheet);
            showSuccess(context, 'حُذفت الدفعة');
          },
          child: const Text('حذف الدفعة'),
        ),
      ],
    ],
  ),
);
