import 'package:material_ui/material_ui.dart';

import '../../app_services.dart';
import '../../core/money.dart';
import '../../core/units.dart';
import '../../data/repo/medicines_repo.dart';

/// نافذة اختيار صنف بالبحث (اسم أو باركود).
Future<MedicineStock?> pickMedicine(BuildContext context) {
  return showModalBottomSheet<MedicineStock>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => const _Picker(),
  );
}

class _Picker extends StatefulWidget {
  const _Picker();

  @override
  State<_Picker> createState() => _PickerState();
}

class _PickerState extends State<_Picker> {
  final _q = TextEditingController();

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.8,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: TextField(
                controller: _q,
                autofocus: true,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  hintText: 'اسم الصنف أو الباركود',
                  prefixIcon: Icon(Icons.search),
                ),
              ),
            ),
            Expanded(
              child: FutureBuilder<List<MedicineStock>>(
                future: s.medicines.searchStock(_q.text, limit: 50),
                builder: (context, snap) {
                  final list = snap.data ?? const <MedicineStock>[];
                  if (snap.connectionState == ConnectionState.done &&
                      list.isEmpty) {
                    return const Center(
                      child: Text('لا نتائج. أضف الصنف أولًا من شاشة الأدوية'),
                    );
                  }
                  return ListView.builder(
                    itemCount: list.length,
                    itemBuilder: (_, i) {
                      final m = list[i];
                      return ListTile(
                        title: Text(m.medicine.tradeName),
                        subtitle: Text(m.medicine.scientificName ?? ''),
                        trailing: Text(
                          'المتوفر ${describeQty(m.sellableQty, m.medicine.saleUnits)}\n${Money(m.medicine.salePrice).format()}',
                          textAlign: TextAlign.end,
                        ),
                        onTap: () => Navigator.pop(context, m),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
