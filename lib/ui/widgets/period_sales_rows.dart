import 'package:material_ui/material_ui.dart';

import '../../data/repo/period_sales.dart';
import 'common.dart';

/// عدد فواتير الفترة وما أُلغي فيها، بنفس الكلمات في كل شاشة وتقرير.
List<Widget> salesCountRows(PeriodSales s) => [
  InfoRow('عدد الفواتير', '${s.count}'),
  if (s.voided > 0) InfoRow('فواتير ملغاة (غير محسوبة)', '${s.voided}'),
  if (s.earlierVoids > 0)
    InfoRow(
      'إلغاء فواتير سابقة (${s.earlierVoids})',
      (-s.earlierVoided).format(),
    ),
];
