import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import '../../../app_services.dart';
import '../../../data/import/classification.dart';
import '../../../data/import/medicine_import.dart';
import '../../../data/import/xlsx.dart';
import '../../../data/db/database.dart';
import '../../../data/repo/medicines_repo.dart';
import '../../widgets/common.dart';
import 'inventory_screen.dart';

/// استيراد الأدوية من ملف Excel حسب النموذج.
class ImportMedicinesScreen extends StatefulWidget {
  const ImportMedicinesScreen({super.key});

  @override
  State<ImportMedicinesScreen> createState() => _ImportMedicinesScreenState();
}

class _ImportMedicinesScreenState extends State<ImportMedicinesScreen> {
  ImportPlan? _plan;
  ClassificationPlan? _classes;
  String? _fileName;
  bool _busy = false;

  MedicineImporter get _importer => MedicineImporter(AppScope.of(context).db);

  Future<void> _shareTemplate() async {
    await runGuarded(context, () async {
      final f = File(p.join(Directory.systemTemp.path, 'نموذج-الأدوية.xlsx'));
      final used = await AppScope.of(context).medicines.usedCategories();
      await f.writeAsBytes(importTemplate(used), flush: true);
      await SharePlus.instance.share(
        ShareParams(files: [XFile(f.path)], subject: 'نموذج استيراد الأدوية'),
      );
    });
  }

  /// ملف بأسماء الأدوية الموجودة، يختار المستخدم تصنيفها ويرفعه من هنا.
  Future<void> _shareClassification() async {
    setState(() => _busy = true);
    await runGuarded(context, () async {
      final bytes = await MedicineClassifier(AppScope.of(context).db).export();
      final f = File(p.join(Directory.systemTemp.path, 'تصنيف-الأدوية.xlsx'));
      await f.writeAsBytes(bytes, flush: true);
      await SharePlus.instance.share(
        ShareParams(files: [XFile(f.path)], subject: 'تصنيف الأدوية'),
      );
    });
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _applyClasses() async {
    final ctx = SessionScope.of(context);
    final db = AppScope.of(context).db;
    setState(() => _busy = true);
    var n = 0;
    final ok = await runGuarded(context, () async {
      n = await MedicineClassifier(db).apply(ctx, _classes!);
    });
    if (!mounted) return;
    setState(() => _busy = false);
    if (!ok) return;
    showSuccess(context, 'تم تصنيف $n صنف');
    Navigator.pop(context);
  }

  Future<void> _pick() async {
    final picked = await FilePicker.pickFile();
    if (picked == null || !mounted) return;
    setState(() => _busy = true);
    await runGuarded(context, () async {
      final db = AppScope.of(context).db;
      final bytes = await picked.readAsBytes();
      final classes = await _readClasses(db, bytes);
      final plan = classes == null ? await _importer.plan(bytes) : null;
      if (!mounted) return;
      setState(() {
        _plan = plan;
        _classes = classes;
        _fileName = picked.name;
      });
    });
    if (mounted) setState(() => _busy = false);
  }

  /// ملف تصنيف، أو null إن كان ملف أدوية (أو ليس Excel، ورسالته من الاستيراد).
  static Future<ClassificationPlan?> _readClasses(
    AppDatabase db,
    Uint8List bytes,
  ) async {
    final List<List<String>> sheet;
    try {
      sheet = readXlsx(bytes);
    } on XlsxException {
      return null;
    }
    if (!MedicineClassifier.matches(sheet)) return null;
    return MedicineClassifier(db).plan(sheet);
  }

  Future<void> _apply() async {
    final plan = _plan!;
    final back = plan.restored.length;
    if (!await confirmDialog(
      context,
      title: 'تأكيد الاستيراد',
      message:
          'إضافة ${plan.newCount} صنف جديد، '
          '${back == 0 ? '' : 'وإرجاع $back من المؤرشف، '}'
          'وتسجيل ${plan.totalQty} وحدة '
          'كرصيد افتتاحي بتكلفة ${plan.totalCost.format()}؟',
      confirm: 'استيراد',
    )) {
      return;
    }
    if (!mounted) return;
    final ctx = SessionScope.of(context);
    setState(() => _busy = true);
    final ok = await runGuarded(context, () => _importer.apply(ctx, plan));
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) {
      showSuccess(context, 'تم استيراد ${plan.rows.length} صنف');
      final left = await AppScope.of(context).medicines
          .watchStock(filter: StockFilter.unsplit)
          .first;
      if (!mounted) return;
      final split =
          left.isNotEmpty &&
          await confirmDialog(
            context,
            title: 'كم شريط وكم حبة؟',
            message:
                'عندك أدوية بالعلبة بدون تقسيم. تحدد الآن كم شريط بالعلبة '
                'وكم حبة بالشريط؟ الأسعار تُحسب وحدها.',
            confirm: 'أحدد الآن',
          );
      if (!mounted) return;
      final nav = Navigator.of(context)..pop();
      if (split) {
        nav.push(
          MaterialPageRoute<void>(
            builder: (_) => Scaffold(
              appBar: AppBar(title: const Text('أدوية بدون تقسيم')),
              body: const InventoryScreen(initialFilter: StockFilter.unsplit),
            ),
          ),
        );
      }
    }
  }

  Widget _errors(ThemeData t, List<String> errors) => Card(
    color: t.colorScheme.errorContainer,
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'صحّح هذه الأخطاء في الملف ثم ارفعه مرة ثانية:',
            style: t.textTheme.titleSmall,
          ),
          const SizedBox(height: 8),
          for (final e in errors.take(30)) Text('• $e'),
          if (errors.length > 30) Text('… و${errors.length - 30} أخطاء أخرى'),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final plan = _plan;
    return Scaffold(
      appBar: AppBar(title: const Text('استيراد الأدوية من Excel')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            '1. حمّل النموذج وافتحه في Excel أو Google Sheets.\n'
            '2. اكتب أدويتك سطرًا لكل صنف (احذف سطري المثال).\n'
            '3. السعر والكمية لنفس «نوع الوحدة»: علبة سعرها 47 وعندك منها 3 '
            'تكتب الكمية 3، وليس عدد الحبات.\n'
            '4. اكتب كم شريط بالعلبة وكم حبة بالشريط، والتطبيق يحسب سعر الشريط '
            'والحبة من سعر العلبة (أو اكتب السعر بنفسك).\n'
            '5. اختر التصنيف الرئيسي ثم الفرعي من القائمة في كل سطر '
            '(اختياري).\n'
            '6. ارفع الملف هنا. يفحص التطبيق كل الأسطر أولًا، ولا يُدخل '
            'شيئًا إن وُجد خطأ واحد.',
          ),
          const SizedBox(height: 16),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
            ),
            onPressed: _busy ? null : _shareTemplate,
            icon: const Icon(Icons.download_outlined),
            label: const Text('تنزيل النموذج'),
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
            ),
            onPressed: _busy ? null : _pick,
            icon: const Icon(Icons.upload_file),
            label: const Text('اختيار ملف Excel'),
          ),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'تصنيف الأدوية الموجودة',
                    style: t.textTheme.titleMedium,
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'ملف بأدويتك كلها: اختر لكل دواء تصنيفه من القائمة، '
                    'واكتب مادته الفعالة وتركيزها (بين المادتين +)، ثم ارفعه '
                    'من زر «اختيار ملف Excel». '
                    'الكميات والأسعار لا تتغير.',
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _shareClassification,
                    icon: const Icon(Icons.category_outlined),
                    label: const Text('تنزيل ملف التصنيف'),
                  ),
                ],
              ),
            ),
          ),
          if (_busy)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: CircularProgressIndicator()),
            ),
          if (_classes case final c?) ...[
            const SizedBox(height: 16),
            Text(_fileName ?? '', style: t.textTheme.titleMedium),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    InfoRow('أدوية يتغير تصنيفها', '${c.categories}'),
                    InfoRow('أدوية يتغير اسمها العلمي', '${c.names}'),
                    InfoRow(
                      'أدوية تُكتب مادتها أو تركيزها أو شكلها',
                      '${c.compositions}',
                    ),
                    InfoRow('بلا تغيير', '${c.unchanged}'),
                    if (c.newSubstances.isNotEmpty)
                      Text(
                        'مواد فعالة جديدة، تأكد من كتابتها:\n'
                        '${c.newSubstances.join('، ')}',
                      ),
                  ],
                ),
              ),
            ),
            if (c.errors.isNotEmpty)
              _errors(t, c.errors)
            else if (c.rows.isNotEmpty)
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                ),
                onPressed: _busy ? null : _applyClasses,
                icon: const Icon(Icons.check),
                label: Text('حفظ تصنيف ${c.rows.length} صنف'),
              ),
          ],
          if (plan != null) ...[
            const SizedBox(height: 16),
            Text(_fileName ?? '', style: t.textTheme.titleMedium),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    InfoRow('أصناف جديدة', '${plan.newCount}'),
                    InfoRow(
                      'أصناف موجودة (تُضاف الكمية لها)',
                      '${plan.existingCount}',
                    ),
                    if (plan.splitCount > 0)
                      InfoRow(
                        'أصناف موجودة تُقسم علبتها لحبات/شرائط',
                        '${plan.splitCount}',
                      ),
                    InfoRow('إجمالي الكمية', '${plan.totalQty}'),
                    InfoRow(
                      'تكلفة المخزون',
                      plan.totalCost.format(),
                      bold: true,
                    ),
                  ],
                ),
              ),
            ),
            if (plan.restored.isNotEmpty)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'أدوية مؤرشفة ترجع للمخزون (${plan.restored.length}):',
                        style: t.textTheme.titleSmall,
                      ),
                      const Text(
                        'أرشفتها من قبل وهي في الملف، فترجع تظهر في البيع.',
                      ),
                      const SizedBox(height: 8),
                      for (final r in plan.restored.take(10))
                        InfoRow(
                          r.input.tradeName,
                          r.leftover == null ? '' : 'فيه من قبل ${r.leftover}',
                        ),
                      if (plan.restored.length > 10)
                        Text('… و${plan.restored.length - 10} غيرها'),
                    ],
                  ),
                ),
              ),
            if (plan.priceChanges.isNotEmpty)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'أدوية تغيّر سعر بيعها (${plan.priceChanges.length}):',
                        style: t.textTheme.titleSmall,
                      ),
                      const Text(
                        'إن بقي عندك كمية قديمة، يبيع التطبيق حسب اختيارك في '
                        'الإعدادات ← «دواء له أكثر من سعر».',
                      ),
                      const SizedBox(height: 8),
                      for (final r in plan.priceChanges.take(10))
                        InfoRow(
                          r.input.tradeName,
                          'كان ${r.oldPrice!.format()} وصار ${r.filePrice.format()}',
                        ),
                      if (plan.priceChanges.length > 10)
                        Text('… و${plan.priceChanges.length - 10} غيرها'),
                    ],
                  ),
                ),
              ),
            if (plan.largest.isNotEmpty)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'أعلى الأصناف قيمة (سعر الشراء × الكمية) – راجعها:',
                        style: t.textTheme.titleSmall,
                      ),
                      const SizedBox(height: 8),
                      for (final r in plan.largest)
                        InfoRow(
                          '${r.input.tradeName}: '
                          '${r.fileCost.format()} × ${r.fileQty}',
                          r.fileTotal.format(),
                        ),
                    ],
                  ),
                ),
              ),
            if (plan.errors.isNotEmpty)
              _errors(t, plan.errors)
            else
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                ),
                onPressed: _busy ? null : _apply,
                icon: const Icon(Icons.check),
                label: Text('استيراد ${plan.rows.length} صنف'),
              ),
          ],
        ],
      ),
    );
  }
}
