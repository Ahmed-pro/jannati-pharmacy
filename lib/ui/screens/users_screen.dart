import 'package:material_ui/material_ui.dart';

import '../../app_services.dart';
import '../../auth/auth_gateway.dart';
import '../../auth/auth_service.dart';
import '../../auth/local_auth_gateway.dart';
import '../../core/permissions.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// من يدخل البرنامج وما يُسمح له به (للمالك، في النسخة المحلية).
class UsersScreen extends StatefulWidget {
  const UsersScreen({super.key});

  @override
  State<UsersScreen> createState() => _UsersScreenState();
}

class _UsersScreenState extends State<UsersScreen> {
  late Future<List<MemberProfile>> _members;

  LocalAuthGateway get _gw => AppScope.of(context).localGateway!;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _members = _gw.listMembers();
  }

  /// غيّر المالك صلاحياته عن المعتاد لعمله.
  static bool _custom(MemberProfile m) {
    final own = parsePermissions(m.permissions);
    if (own == null || m.role == 'owner') return false;
    final usual = {for (final p in defaultPermissions(m.role)) p.name};
    return own.length != usual.length || !own.containsAll(usual);
  }

  Future<void> _open([MemberProfile? m]) async {
    final changed = await Navigator.of(
      context,
    ).push<bool>(MaterialPageRoute(builder: (_) => UserFormScreen(member: m)));
    if (changed == true && mounted) {
      setState(() => _members = _gw.listMembers());
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: const BoxBar(title: 'المستخدمون والصلاحيات'),
    floatingActionButton: FloatingActionButton.extended(
      onPressed: _open,
      icon: const Icon(Icons.add),
      label: const Text('مستخدم جديد'),
    ),
    body: FutureBuilder<List<MemberProfile>>(
      future: _members,
      builder: (context, snap) {
        final list = snap.data;
        if (list == null) {
          return const Center(child: CircularProgressIndicator());
        }
        return ShelfListView(
          bottom: 96,
          top: const [
            Padding(
              padding: EdgeInsets.fromLTRB(4, 0, 4, 12),
              child: Text(
                'كل واحد يدخل باسمه وكلمة مروره، ويرى ما سمحت له به فقط. كل '
                'عملية تُسجل باسم من عملها.',
              ),
            ),
          ],
          count: list.length,
          row: (i) {
            final m = list[i];
            return ListTile(
              title: Text(bidi(m.displayName)),
              subtitle: Text(
                joinText([
                  bidi(m.email),
                  if (_custom(m)) 'صلاحيات مخصصة',
                  if (!m.active) 'موقوف',
                ]),
              ),
              trailing: Tag(
                roleLabels[m.role] ?? m.role,
                tint: m.active ? Tint.info : Tint.quiet,
              ),
              onTap: () => _open(m),
            );
          },
        );
      },
    ),
  );
}

/// الصلاحيات مجموعة حسب ما تفتحه، فتُقرأ بسرعة.
const _groups = {
  'البيع والزبائن': [
    Permission.sell,
    Permission.giveDiscount,
    Permission.voidInvoices,
    Permission.collectDebts,
  ],
  'الأدوية والشراء': [
    Permission.manageInventory,
    Permission.managePurchases,
    Permission.viewPurchasePrice,
    Permission.viewCosts,
  ],
  'المال والتقارير': [
    Permission.viewCashbox,
    Permission.manageCash,
    Permission.manageExpenses,
    Permission.reversePayments,
    Permission.viewReports,
  ],
  'الموظفون': [Permission.manageAttendance, Permission.managePayroll],
  'المعلومات الطبية': [Permission.editMedical, Permission.approveMedical],
  'هذا الجهاز': [
    Permission.backupData,
    Permission.restoreData,
    Permission.printerSettings,
  ],
};

class UserFormScreen extends StatefulWidget {
  const UserFormScreen({super.key, this.member});

  final MemberProfile? member;

  @override
  State<UserFormScreen> createState() => _UserFormScreenState();
}

class _UserFormScreenState extends State<UserFormScreen> {
  late final _name = TextEditingController(text: widget.member?.displayName);
  late final _login = TextEditingController(text: widget.member?.email);
  final _password = TextEditingController();
  late String _role = widget.member?.role ?? 'cashier';
  late bool _active = widget.member?.active ?? true;
  late Set<Permission> _perms = _initialPerms();
  bool _busy = false;
  bool _changed = false;
  bool _hide = true;

  bool get _isNew => widget.member == null;
  bool get _isOwner => widget.member?.role == 'owner';

  Set<Permission> _initialPerms() {
    final custom = parsePermissions(widget.member?.permissions);
    if (custom == null) return {...defaultPermissions(_role)};
    return {
      for (final p in Permission.values)
        if (custom.contains(p.name)) p,
      if (custom.contains(Permission.viewCosts.name))
        Permission.viewPurchasePrice,
    };
  }

  void _edit(VoidCallback change) => setState(() {
    change();
    _changed = true;
  });

  /// الأرباح تكشف سعر الشراء، فالصلاحيتان مرتبطتان.
  void _toggle(Permission p, bool on) => _edit(() {
    on ? _perms.add(p) : _perms.remove(p);
    if (on && p == Permission.viewCosts) {
      _perms.add(Permission.viewPurchasePrice);
    }
    if (!on && p == Permission.viewPurchasePrice) {
      _perms.remove(Permission.viewCosts);
    }
  });

  @override
  void dispose() {
    _name.dispose();
    _login.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final gw = AppScope.of(context).localGateway!;
    final perms = encodePermissions(Permission.values.where(_perms.contains));
    setState(() => _busy = true);
    final ok = await runGuarded(context, () async {
      if (_isNew) {
        await gw.addMember(
          name: _name.text,
          login: _login.text,
          password: _password.text,
          role: _role,
          permissions: perms,
        );
      } else {
        final uid = widget.member!.uid;
        await gw.updateMember(
          uid,
          name: _name.text,
          role: _isOwner ? null : _role,
          permissions: _isOwner ? null : perms,
          active: _isOwner ? null : _active,
        );
        if (_password.text.isNotEmpty) {
          await gw.setPassword(uid, _password.text);
        }
      }
    });
    if (!mounted) return;
    if (!ok) return setState(() => _busy = false);
    showSuccess(context, _isNew ? 'أُضيف ${_name.text.trim()}' : 'حُفظ');
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.texts;
    return LeaveGuard(
      dirty: _changed && !_busy,
      child: Scaffold(
        appBar: BoxBar(
          title: _isNew ? 'مستخدم جديد' : widget.member!.displayName,
          entity: !_isNew,
        ),
        bottomNavigationBar: BottomAction(
          child: SaveButton(
            label: _isNew ? 'إضافة المستخدم' : 'حفظ',
            busy: _busy,
            onPressed: _isNew || _changed ? _save : null,
          ),
        ),
        body: ListView(
          padding: pagePadding(context, top: 14),
          children: [
            Shelf(
              margin: EdgeInsets.zero,
              divided: false,
              padding: const EdgeInsets.all(16),
              children: [
                TextField(
                  controller: _name,
                  decoration: const InputDecoration(labelText: 'الاسم'),
                  onChanged: (_) => _edit(() {}),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _login,
                  enabled: _isNew,
                  textDirection: TextDirection.ltr,
                  textAlign: TextAlign.right,
                  decoration: const InputDecoration(
                    labelText: 'اسم الدخول',
                    helperText: 'بالإنجليزي بلا فراغات، مثل ali',
                  ),
                  onChanged: (_) => _edit(() {}),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _password,
                  obscureText: _hide,
                  textDirection: TextDirection.ltr,
                  textAlign: TextAlign.right,
                  decoration: InputDecoration(
                    labelText: _isNew
                        ? 'كلمة المرور'
                        : 'كلمة مرور جديدة (اختياري)',
                    helperText: '6 أحرف على الأقل',
                    suffixIcon: IconButton(
                      tooltip: _hide ? 'إظهار' : 'إخفاء',
                      icon: Icon(
                        _hide
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                      ),
                      onPressed: () => setState(() => _hide = !_hide),
                    ),
                  ),
                  onChanged: (_) => _edit(() {}),
                ),
              ],
            ),
            if (_isOwner)
              const Shelf(
                children: [
                  ListTile(
                    leading: Icon(Icons.verified_user_outlined),
                    title: Text('المالك له كل الصلاحيات'),
                  ),
                ],
              )
            else ...[
              Shelf(
                title: 'عمله في الصيدلية',
                divided: false,
                padding: const EdgeInsets.all(16),
                children: [
                  ChoiceRow<String>(
                    options: {
                      for (final r in const ['cashier', 'pharmacist'])
                        r: roleLabels[r]!,
                    },
                    selected: _role,
                    onChanged: (r) => _edit(() {
                      _role = r;
                      _perms = {...defaultPermissions(r)};
                    }),
                  ),
                  Text(
                    'يختار لك الصلاحيات المناسبة، وتغيّر منها ما تريد تحت.',
                    style: t.bodySmall,
                  ),
                ],
              ),
              for (final MapEntry(key: title, value: list) in _groups.entries)
                Shelf(
                  title: title,
                  divided: false,
                  children: [
                    for (final p in list)
                      CheckboxListTile(
                        value: _perms.contains(p),
                        title: Text(p.label),
                        onChanged: (v) => _toggle(p, v == true),
                      ),
                  ],
                ),
              if (!_isNew)
                Shelf(
                  children: [
                    SwitchListTile(
                      value: _active,
                      title: const Text('يستطيع الدخول'),
                      subtitle: const Text(
                        'أوقفه إذا ترك العمل. عملياته السابقة تبقى باسمه.',
                      ),
                      onChanged: (v) => _edit(() => _active = v),
                    ),
                  ],
                ),
            ],
          ],
        ),
      ),
    );
  }
}
