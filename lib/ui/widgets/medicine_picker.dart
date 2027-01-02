import 'package:material_ui/material_ui.dart';

import '../../app_services.dart';
import '../../core/permissions.dart';
import '../../core/units.dart';
import '../../data/repo/medicines_repo.dart';
import '../screens/barcode_scanner_screen.dart';
import '../screens/inventory/medicine_form_screen.dart';
import 'common.dart';
import 'live.dart';

/// اختيار دواء بالاسم أو بمسح الباركود، ومنه إضافة دواء غير موجود.
Future<MedicineStock?> pickMedicine(
  BuildContext context, {
  String title = 'اختر الدواء',
}) => Navigator.of(context).push<MedicineStock>(
  MaterialPageRoute(builder: (_) => _MedicinePicker(title: title)),
);

class _MedicinePicker extends StatefulWidget {
  const _MedicinePicker({required this.title});
  final String title;

  @override
  State<_MedicinePicker> createState() => _MedicinePickerState();
}

class _MedicinePickerState extends State<_MedicinePicker> {
  final _q = TextEditingController();
  final _focus = FocusNode();
  String _query = '';

  @override
  void initState() {
    super.initState();
    _focus.requestFocus();
  }

  @override
  void dispose() {
    _q.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _scan() async {
    final code = await scanBarcode(context, title: 'امسح باركود الدواء');
    if (code == null || !mounted) return;
    final s = AppScope.of(context);
    final found = await s.medicines.findByBarcode(code);
    if (!mounted) return;
    if (found.length == 1) {
      final m = await s.medicines.stockOf(found.single.id);
      if (mounted) Navigator.pop(context, m);
      return;
    }
    _q.text = code;
    setState(() => _query = code);
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final add = can(SessionScope.of(context), Permission.manageInventory);
    return Scaffold(
      appBar: BoxBar(
        title: widget.title,
        bottom: SearchCapsule(
          hint: 'اسم الدواء أو الباركود',
          controller: _q,
          focusNode: _focus,
          onChanged: (v) => setState(() => _query = v.trim()),
          onScan: _scan,
        ),
      ),
      body: Live<List<MedicineStock>>(
        on: _query,
        watch: () => s.medicines.watchStock(query: _query, limit: 60),
        builder: (context, list) {
          if (list == null) {
            return const Center(child: CircularProgressIndicator());
          }
          if (list.isEmpty) {
            return EmptyState(
              icon: Icons.search_off,
              text: 'لا دواء بهذا الاسم أو الباركود',
              hint: add ? 'أضفه الآن، ثم اختره من القائمة' : null,
              action: add ? 'دواء جديد' : null,
              onAction: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const MedicineFormScreen(),
                ),
              ),
            );
          }
          return ListView(
            padding: pagePadding(context, top: 12),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            children: [
              Shelf(
                margin: EdgeInsets.zero,
                children: [
                  for (final m in list)
                    ListTile(
                      title: Text(bidi(m.medicine.tradeName)),
                      subtitle: m.medicine.scientificName == null
                          ? null
                          : Text(
                              m.medicine.scientificName!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                      trailing: Text(
                        m.sellableQty > 0
                            ? describeQty(m.sellableQty, m.medicine.saleUnits)
                            : 'غير متوفر',
                      ),
                      onTap: () => Navigator.pop(context, m),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}
