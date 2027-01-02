import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import '../../../app_services.dart';
import '../../../core/plural.dart';
import '../../../data/import/classification.dart';
import '../../../data/import/medicine_import.dart';
import '../../../data/import/xlsx.dart';
import '../../../data/db/database.dart';
import '../../../data/repo/medicines_repo.dart';
import '../../theme.dart';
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
    showSuccess(context, 'حُفظ تصنيف ${medicinesText(n)}');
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
    final ctx = SessionScope.of(context);
    setState(() => _busy = true);
    final ok = await runGuarded(context, () => _importer.apply(ctx, plan));
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) {
      showSuccess(context, 'استُوردت ${medicinesText(plan.rows.length)}');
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
            builder: (_) =>
                const InventoryScreen(initialFilter: StockFilter.unsplit),
          ),
        );
      }
    }
  }

  /// خطوة من خطوات الملف.
  Widget _step(int n, String text) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 7),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Strength('$n', size: 14),
        const SizedBox(width: 12),
        Expanded(child: Text(text, style: context.texts.bodyMedium)),
      ],
    ),
  );

  /// ما في الملف قبل حفظه.
  Widget _summary(String title, List<Widget> rows) => Shelf(
    title: title,
    divided: false,
    padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
    children: rows,
  );

  Widget _errors(List<String> errors) =>
      _summary('صحّح الملف وارفعه مرة ثانية', [
        for (final e in errors.take(30))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Text(
              e,
              style: context.texts.bodyMedium?.copyWith(
                color: context.colors.error,
              ),
            ),
          ),
        if (errors.length > 30) Text('وأخطاء أخرى: ${errors.length - 30}'),
      ]);

  List<Widget> _start() => [
    Shelf(
      title: 'إضافة الأدوية من ملف',
      margin: EdgeInsets.zero,
      divided: false,
      padding: const EdgeInsets.fromLTRB(16, 9, 16, 16),
      children: [
        _step(1, 'نزّل الملف الجاهز وافتحه في Excel أو Google Sheets.'),
        _step(
          2,
          'اكتب سطرًا لكل دواء واحذف سطري المثال. السعر والكمية لنفس الوحدة: '
          'علبة سعرها 47 وعندك منها 3، تكتب الكمية 3.',
        ),
        _step(
          3,
          'اكتب كم شريط بالعلبة وكم حبة بالشريط، والبرنامج يحسب سعرهما من '
          'سعر العلبة.',
        ),
        _step(4, 'ارفع الملف هنا. يُفحص كله أولًا، ولا يدخل شيء إن وُجد خطأ.'),
        const SizedBox(height: 8),
        OutlinedButton(
          onPressed: _busy ? null : _shareTemplate,
          child: const Text('تنزيل الملف الجاهز'),
        ),
      ],
    ),
    Shelf(
      title: 'تصنيف الأدوية الموجودة',
      divided: false,
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          'ملف بأدويتك كلها: اختر لكل دواء تصنيفه من القائمة، واكتب مادته '
          'الفعالة وتركيزها (بين المادتين +)، ثم ارفعه من هنا. الكميات '
          'والأسعار لا تتغير.',
          style: context.texts.bodyMedium,
        ),
        const SizedBox(height: 12),
        OutlinedButton(
          onPressed: _busy ? null : _shareClassification,
          child: const Text('تنزيل ملف التصنيف'),
        ),
      ],
    ),
  ];

  List<Widget> _classesView(ClassificationPlan c) => [
    if (c.errors.isNotEmpty) _errors(c.errors),
    _summary(_fileName ?? 'ملف التصنيف', [
      InfoRow('أدوية يتغير تصنيفها', '${c.categories}'),
      InfoRow('أدوية يتغير اسمها العلمي', '${c.names}'),
      InfoRow('أدوية تُكتب مادتها أو تركيزها أو شكلها', '${c.compositions}'),
      InfoRow('بلا تغيير', '${c.unchanged}'),
    ]),
    if (c.newSubstances.isNotEmpty)
      _summary('مواد فعالة جديدة، تأكد من كتابتها', [
        Text(c.newSubstances.join('، ')),
      ]),
  ];

  List<Widget> _planView(ImportPlan plan) {
    Widget more(int n) => n > 0 ? Text('و$n غيرها') : const SizedBox.shrink();
    // ملف فيه خطأ لا يدخل منه شيء، فتظهر أخطاؤه وحدها.
    if (plan.errors.isNotEmpty) return [_errors(plan.errors)];
    return [
      _summary(_fileName ?? 'ملف الأدوية', [
        InfoRow('أدوية جديدة', '${plan.newCount}'),
        InfoRow('أدوية موجودة تُضاف الكمية لها', '${plan.existingCount}'),
        if (plan.splitCount > 0)
          InfoRow(
            'أدوية موجودة تُقسم علبتها لشرائط أو حبات',
            '${plan.splitCount}',
          ),
        InfoRow('مجموع الكمية', '${plan.totalQty}'),
        InfoRow('تكلفة المخزون', plan.totalCost.format(), bold: true),
      ]),
      if (plan.restored.isNotEmpty)
        _summary('أدوية مخفية ترجع للقائمة (${plan.restored.length})', [
          Text(
            'أخفيتها من قبل وهي في الملف، فترجع تظهر في البيع.',
            style: context.texts.bodyMedium,
          ),
          for (final r in plan.restored.take(10))
            InfoRow(
              bidi(r.input.tradeName),
              r.leftover == null ? '' : 'فيه من قبل ${r.leftover}',
            ),
          more(plan.restored.length - 10),
        ]),
      if (plan.priceChanges.isNotEmpty)
        _summary('أدوية تغيّر سعر بيعها (${plan.priceChanges.length})', [
          Text(
            'إن بقي عندك كمية قديمة، يبيع البرنامج حسب اختيارك في الإعدادات: '
            '«دواء له أكثر من سعر».',
            style: context.texts.bodyMedium,
          ),
          for (final r in plan.priceChanges.take(10))
            InfoRow(
              bidi(r.input.tradeName),
              'كان ${r.oldPrice!.format()} وصار ${r.filePrice.format()}',
            ),
          more(plan.priceChanges.length - 10),
        ]),
      if (plan.largest.isNotEmpty)
        _summary('أعلى الأدوية قيمة، راجعها', [
          for (final r in plan.largest)
            InfoRow(
              bidi(r.input.tradeName),
              r.fileTotal.format(),
              hint: '${r.fileQty} بسعر شراء ${r.fileCost.format()}',
            ),
        ]),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final (plan, classes) = (_plan, _classes);
    final save = plan != null && plan.errors.isEmpty
        ? ('استيراد ${medicinesText(plan.rows.length)}', _apply)
        : classes != null && classes.errors.isEmpty && classes.rows.isNotEmpty
        ? ('حفظ تصنيف ${medicinesText(classes.rows.length)}', _applyClasses)
        : null;
    return Scaffold(
      appBar: const BoxBar(title: 'استيراد من Excel'),
      bottomNavigationBar: BottomAction(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SaveButton(
              label: save?.$1 ?? 'اختيار ملف Excel',
              busy: _busy,
              onPressed: save?.$2 ?? _pick,
            ),
            if (save != null)
              TextButton(
                onPressed: _busy ? null : _pick,
                child: const Text('اختيار ملف آخر'),
              ),
          ],
        ),
      ),
      body: ListView(
        padding: pagePadding(context, top: 14),
        children: [
          if (classes != null)
            ..._classesView(classes)
          else if (plan != null)
            ..._planView(plan)
          else
            ..._start(),
        ],
      ),
    );
  }
}
