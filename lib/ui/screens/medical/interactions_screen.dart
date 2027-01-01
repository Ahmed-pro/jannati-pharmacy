import 'package:material_ui/material_ui.dart';

import '../../../app_services.dart';
import '../../../core/medical.dart';
import '../../../core/permissions.dart';
import '../../../data/db/database.dart';
import '../../../data/repo/medical_repo.dart';
import '../../../data/repo/medicine_sheet.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/composition_fields.dart';
import '../../widgets/date_field.dart';
import '../../widgets/live.dart';
import '../../widgets/medical_widgets.dart';
import '../../widgets/search_scaffold.dart';

typedef _Data = ({List<MedicalRecord> records, Map<String, String> names});

/// التداخلات بين المواد الفعالة. ينبّه البرنامج وقت البيع إن اجتمعت مادتان
/// بينهما تداخل معتمد.
class InteractionsScreen extends StatefulWidget {
  const InteractionsScreen({super.key});

  @override
  State<InteractionsScreen> createState() => _InteractionsScreenState();
}

class _InteractionsScreenState extends State<InteractionsScreen> {
  bool _review = false;

  /// دفعات صغيرة: لا يعتمد أحد مئة تداخل بضغطة واحدة دون قراءتها.
  static const _batch = 20;

  Future<void> _open(_Data d, [MedicalRecord? r]) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => InteractionFormScreen(
        old: r,
        first: r == null ? null : (r.subjectId, d.names[r.subjectId] ?? ''),
        second: r == null ? null : (r.otherId!, d.names[r.otherId] ?? ''),
      ),
    ),
  );

  Future<void> _approve(List<MedicalRecord> records) async {
    final repo = AppScope.of(context).medical;
    final ctx = SessionScope.of(context);
    final last = await repo.lastPharmacist(ctx);
    if (!mounted) return;
    final name = await askText(
      context,
      title: 'اعتماد ${_count(records.length)}',
      label: 'اسم الصيدلي الذي راجعها',
      initial: last,
      confirm: 'اعتماد',
    );
    if (name == null || !mounted) return;
    final ok = await runGuarded(
      context,
      () => repo.approve(ctx, records, pharmacist: name),
    );
    if (ok && mounted) {
      showSuccess(context, 'اعتُمدت، وينبّه البرنامج عليها وقت البيع');
    }
  }

  static String _count(int n) => n == 1 ? 'تداخل واحد' : 'التداخلات ($n)';

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final ctx = SessionScope.of(context);
    final edit = can(ctx, Permission.editMedical);
    return Live<_Data>(
      watch: () =>
          liveQuery(s.db, [s.db.medicalInfo, s.db.substances], () async {
            int rank(MedicalRecord r) => Severity.of(r.value)?.index ?? 0;
            return (
              records: [
                for (final r in await s.medical.all())
                  if (r.kind == 'interaction' && r.otherId != null) r,
              ]..sort((a, b) => rank(a).compareTo(rank(b))),
              names: await s.medical.names(),
            );
          }),
      builder: (context, d) {
        final waiting = [
          for (final r in d?.records ?? const <MedicalRecord>[])
            if (!r.isApproved) r,
        ];
        final review = _review && waiting.isNotEmpty;
        return SearchScaffold(
          title: 'التداخلات بين الأدوية',
          hint: 'ابحث باسم المادة',
          floatingActionButton: !edit || d == null || review
              ? null
              : FloatingActionButton.extended(
                  onPressed: () => _open(d),
                  icon: const Icon(Icons.add),
                  label: const Text('تداخل جديد'),
                ),
          bottom: !review || !can(ctx, Permission.approveMedical)
              ? null
              : BottomAction(
                  child: FilledButton(
                    onPressed: () => _approve(waiting.take(_batch).toList()),
                    child: Text(
                      waiting.length > _batch
                          ? 'اعتماد هذه ($_batch)'
                          : 'اعتماد هذه (${waiting.length})',
                    ),
                  ),
                ),
          builder: (context, query) => d == null
              ? const Center(child: CircularProgressIndicator())
              : _list(d, query, waiting, review),
        );
      },
    );
  }

  Widget _list(
    _Data d,
    String query,
    List<MedicalRecord> waiting,
    bool review,
  ) {
    final key = nameKey(query);
    final list = review
        ? waiting.take(_batch).toList()
        : [
            for (final r in d.records)
              if (nameKey('${d.names[r.subjectId]} ${d.names[r.otherId]}')
                  .contains(key))
                r,
          ];
    if (list.isEmpty) {
      return EmptyState(
        icon: query.isEmpty ? Icons.compare_arrows : Icons.search_off,
        text: query.isEmpty ? 'لا تداخلات بعد' : 'لا تداخل بهذا الاسم',
        hint: query.isEmpty
            ? 'أضف مادتين لا تُعطيان معًا، فينبّه البرنامج إذا اجتمعتا في فاتورة.'
            : 'جرّب اسم المادة الفعالة، لا اسم الدواء',
      );
    }
    final edit = can(SessionScope.of(context), Permission.editMedical);
    return ShelfListView(
      bottom: 96,
      top: [
        if (waiting.isNotEmpty && query.isEmpty)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: ChoiceChip(
              label: Text('للمراجعة (${waiting.length})'),
              selected: review,
              showCheckmark: false,
              onSelected: (on) => setState(() => _review = on),
            ),
          ),
        if (review)
          const Padding(
            padding: EdgeInsets.fromLTRB(4, 12, 4, 0),
            child: Text('اقرأها، واضغط على أي واحد لتصحيحه، ثم اعتمدها.'),
          ),
        const SizedBox(height: 14),
      ],
      count: list.length,
      row: (i) {
        final r = list[i];
        final severity = Severity.of(r.value) ?? Severity.major;
        return ListTile(
          title: Text(
            '${bidi(d.names[r.subjectId] ?? '…')} مع '
            '${bidi(d.names[r.otherId] ?? '…')}',
          ),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (r.detail != null) Text(r.detail!),
              if (review) ...[
                const SizedBox(height: 4),
                Text('المصدر: ${r.source}', style: context.texts.bodySmall),
              ],
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  Tag(severity.label, tint: tintOf(severity.tone)),
                  if (!r.isApproved && !review)
                    const Tag('للمراجعة', tint: Tint.warn),
                ],
              ),
            ],
          ),
          trailing: edit ? const Icon(Icons.chevron_right) : null,
          onTap: edit ? () => _open(d, r) : null,
        );
      },
    );
  }
}

/// تداخل بين مادتين: المادتان، ودرجته، وماذا يحدث، ومصدره.
class InteractionFormScreen extends StatefulWidget {
  const InteractionFormScreen({super.key, this.old, this.first, this.second});
  final MedicalRecord? old;

  /// رقم المادة واسمها.
  final (String, String)? first;
  final (String, String)? second;

  @override
  State<InteractionFormScreen> createState() => _InteractionFormScreenState();
}

class _InteractionFormScreenState extends State<InteractionFormScreen> {
  late var _a = widget.first;
  late var _b = widget.second;
  late Severity? _severity = Severity.of(widget.old?.value);
  late final _detail = TextEditingController(text: widget.old?.detail);
  late final _source = TextEditingController(text: widget.old?.source);
  final _name = TextEditingController();
  bool _approve = true;
  bool _busy = false;
  bool _changed = false;
  String? _nameError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final last = await AppScope.of(context).medical
          .lastPharmacist(SessionScope.of(context));
      if (mounted && last != null) _name.text = last;
    });
  }

  @override
  void dispose() {
    _detail.dispose();
    _source.dispose();
    _name.dispose();
    super.dispose();
  }

  void _edit(VoidCallback change) => setState(() {
    change();
    _changed = true;
  });

  Future<void> _pick(ValueChanged<(String, String)> set) async {
    final s = await pickSubstance(context);
    if (s != null && mounted) _edit(() => set((s.id, s.name)));
  }

  Future<void> _save(bool approve) async {
    if (approve && _name.text.trim().isEmpty) {
      setState(() => _nameError = 'اكتب اسم الصيدلي الذي راجعها');
      return;
    }
    final repo = AppScope.of(context).medical;
    final ctx = SessionScope.of(context);
    setState(() => _busy = true);
    final ok = await runGuarded(context, () async {
      if (_a == null || _b == null) throw 'اختر المادتين';
      if (_severity == null) throw 'اختر درجة التداخل';
      final id = _changed || widget.old == null
          ? await repo.saveInteraction(
              ctx,
              _a!.$1,
              _b!.$1,
              _severity!,
              MedicalInput(
                detail: _detail.text,
                source: _source.text,
                sourceUrl: widget.old?.sourceUrl,
              ),
              old: widget.old,
            )
          : widget.old!.id;
      if (!approve) return;
      await repo.approve(ctx, [
        for (final r in await repo.all())
          if (r.id == id) r,
      ], pharmacist: _name.text);
    });
    if (!mounted) return;
    if (!ok) return setState(() => _busy = false);
    showSuccess(
      context,
      approve
          ? 'اعتُمد التداخل، وينبّه البرنامج عليه وقت البيع'
          : 'حُفظ، وينبّه البرنامج عليه بعد اعتماد الصيدلي',
    );
    Navigator.pop(context);
  }

  Future<void> _delete() async {
    final repo = AppScope.of(context).medical;
    final ctx = SessionScope.of(context);
    if (!await confirmDialog(
          context,
          title: 'حذف التداخل',
          message: 'لن ينبّه البرنامج إذا بيعت المادتان معًا.',
          confirm: 'حذف',
          danger: true,
        ) ||
        !mounted) {
      return;
    }
    if (await runGuarded(context, () => repo.remove(ctx, widget.old!)) &&
        mounted) {
      setState(() => _changed = false);
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final old = widget.old;
    final ctx = SessionScope.of(context);
    final canApprove = can(ctx, Permission.approveMedical);
    final approve = canApprove && _approve;
    return LeaveGuard(
      dirty: _changed && !_busy,
      child: Scaffold(
        appBar: BoxBar(title: old == null ? 'تداخل جديد' : 'تعديل التداخل'),
        bottomNavigationBar: BottomAction(
          child: SaveButton(
            label: approve ? 'حفظ واعتماد' : 'حفظ للمراجعة',
            busy: _busy,
            onPressed: _changed || old == null || (approve && !old.isApproved)
                ? () => _save(approve)
                : null,
          ),
        ),
        body: ListView(
          padding: pagePadding(context, top: 14),
          children: [
            Shelf(
              divided: false,
              margin: EdgeInsets.zero,
              padding: const EdgeInsets.all(16),
              children: [
                PickField(
                  label: 'المادة الأولى',
                  text: _a == null ? null : bidi(_a!.$2),
                  onTap: () => _pick((v) => _a = v),
                ),
                const SizedBox(height: 12),
                PickField(
                  label: 'المادة الثانية',
                  text: _b == null ? null : bidi(_b!.$2),
                  onTap: () => _pick((v) => _b = v),
                ),
                const FieldLabel('درجة التداخل'),
                ChoiceRow<Severity?>(
                  options: {for (final s in Severity.values) s: s.label},
                  selected: _severity,
                  onChanged: (v) => _edit(() => _severity = v),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _detail,
                  minLines: 2,
                  maxLines: 5,
                  decoration: const InputDecoration(
                    labelText: 'ماذا يحدث، وماذا نفعل',
                  ),
                  onChanged: (_) => _edit(() {}),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _source,
                  decoration: const InputDecoration(
                    labelText: 'المصدر',
                    helperText: 'النشرة أو المرجع ورقم الصفحة',
                  ),
                  onChanged: (_) => _edit(() {}),
                ),
              ],
            ),
            if (canApprove)
              ApprovalShelf(
                on: _approve,
                name: _name,
                error: _nameError,
                onChanged: (v) => setState(() {
                  _approve = v;
                  _nameError = null;
                }),
                hint: 'ينبّه البرنامج عليه فور الحفظ',
              ),
            if (old != null)
              Padding(
                padding: const EdgeInsets.only(top: 18),
                child: DangerButton('حذف التداخل', onPressed: _delete),
              ),
          ],
        ),
      ),
    );
  }
}
