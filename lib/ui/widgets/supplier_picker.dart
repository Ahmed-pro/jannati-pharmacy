import 'package:material_ui/material_ui.dart';

import '../../app_services.dart';
import '../../data/repo/suppliers_repo.dart';
import '../screens/suppliers/supplier_form_screen.dart';
import 'common.dart';
import 'live.dart';

/// اختيار مورد، ومنه إضافة مورد جديد. يعيد `(رقمه,)`، أو null إن أُغلقت.
///
/// [optional] يعرض «بلا مورد» ورقمه null.
Future<(String?,)?> pickSupplier(
  BuildContext context, {
  String? selected,
  bool optional = false,
}) => showSheet<(String?,)>(
  context,
  title: 'المورد',
  builder: (sheet) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (optional)
        SheetOption(
          title: 'بلا مورد',
          icon: selected == null ? Icons.check : null,
          onTap: () => Navigator.pop(sheet, (null,)),
        ),
      Live<List<SupplierSummary>>(
        watch: AppScope.of(context).suppliers.watchAll,
        builder: (context, list) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final x in list ?? const <SupplierSummary>[])
              SheetOption(
                title: x.supplier.name,
                icon: x.supplier.id == selected ? Icons.check : null,
                onTap: () => Navigator.pop(sheet, (x.supplier.id,)),
              ),
          ],
        ),
      ),
      SheetOption(
        title: 'مورد جديد',
        icon: Icons.add,
        onTap: () => Navigator.of(sheet).push(
          MaterialPageRoute<void>(builder: (_) => const SupplierFormScreen()),
        ),
      ),
    ],
  ),
);
