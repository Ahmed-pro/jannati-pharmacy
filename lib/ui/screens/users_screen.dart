import 'package:material_ui/material_ui.dart';

import '../../app_services.dart';
import '../../auth/auth_gateway.dart';
import '../../auth/auth_service.dart';
import '../../auth/local_auth_gateway.dart';
import '../../core/permissions.dart';
import '../widgets/common.dart';

/// المستخدمون والصلاحيات (للمالك، في النسخة المحلية):
/// كل موظف له اسم دخول وكلمة مرور، ودور، وصلاحيات يختارها المالك.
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

  void _reload() => setState(() => _members = _gw.listMembers());

  Future<void> _open([MemberProfile? m]) async {
    final changed = await Navigator.of(
      context,
    ).push<bool>(MaterialPageRoute(builder: (_) => UserFormScreen(member: m)));
    if (changed == true) _reload();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('المستخدمون والصلاحيات')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _open(),
        icon: const Icon(Icons.person_add_alt_1),
        label: const Text('إضافة موظف'),
      ),
      body: FutureBuilder<List<MemberProfile>>(
        future: _members,
        builder: (context, snap) {
          final list = snap.data;
          if (list == null) {
            return const Center(child: CircularProgressIndicator());
          }
          return ListView(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(4, 0, 4, 8),
                child: Text(
                  'كل موظف يدخل باسمه وكلمة مروره على هذا الجهاز، '
                  'ويرى فقط ما سمحت له به. كل عملية تُسجل باسم من نفذها.',
                ),
              ),
              for (final m in list)
                Card(
                  child: ListTile(
                    leading: CircleAvatar(
                      child: Icon(
                        m.role == 'owner'
                            ? Icons.admin_panel_settings_outlined
                            : Icons.person_outline,
                      ),
                    ),
                    title: Text(m.displayName),
                    subtitle: Text(
                      '${m.email} · ${roleLabels[m.role] ?? m.role}'
                      '${m.permissions != null && m.role != 'owner' ? ' (مخصص)' : ''}',
                    ),
                    trailing: m.active
                        ? const Icon(Icons.chevron_left)
                        : const Chip(label: Text('موقوف')),
                    onTap: () => _open(m),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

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

  /// الأرباح تكشف سعر الشراء، فالصلاحيتان مرتبطتان.
  void _toggle(Permission p, bool on) => setState(() {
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
    if (ok && mounted) {
      showSuccess(context, _isNew ? 'تمت إضافة الموظف' : 'تم الحفظ');
      Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(_isNew ? 'إضافة موظف' : widget.member!.displayName),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _name,
            decoration: const InputDecoration(labelText: 'اسم الموظف'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _login,
            enabled: _isNew,
            textDirection: TextDirection.ltr,
            textAlign: TextAlign.right,
            decoration: const InputDecoration(
              labelText: 'اسم الدخول',
              helperText: 'بالإنجليزي دون مسافات، مثل: ali',
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _password,
            obscureText: true,
            textDirection: TextDirection.ltr,
            textAlign: TextAlign.right,
            decoration: InputDecoration(
              labelText: _isNew ? 'كلمة المرور' : 'كلمة مرور جديدة (اختياري)',
              helperText: '6 أحرف على الأقل',
            ),
          ),
          if (_isOwner) ...[
            const SizedBox(height: 16),
            const Card(
              child: ListTile(
                leading: Icon(Icons.admin_panel_settings_outlined),
                title: Text('المالك يملك كل الصلاحيات'),
              ),
            ),
          ] else ...[
            const SizedBox(height: 16),
            Text('الدور', style: t.textTheme.titleMedium),
            const SizedBox(height: 8),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'cashier', label: Text('كاشير')),
                ButtonSegment(value: 'pharmacist', label: Text('صيدلي')),
              ],
              selected: {_role},
              onSelectionChanged: (s) => setState(() {
                _role = s.first;
                _perms = {...defaultPermissions(_role)};
              }),
            ),
            const SizedBox(height: 4),
            Text(
              'اختيار الدور يضبط الصلاحيات الافتراضية، ويمكنك تعديلها تحت.',
              style: t.textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            Text('الصلاحيات', style: t.textTheme.titleMedium),
            Card(
              child: Column(
                children: [
                  for (final p in Permission.values)
                    CheckboxListTile(
                      value: _perms.contains(p),
                      title: Text(p.label),
                      onChanged: (v) => _toggle(p, v == true),
                    ),
                ],
              ),
            ),
            if (!_isNew)
              Card(
                child: SwitchListTile(
                  value: _active,
                  title: const Text('الحساب مفعّل'),
                  subtitle: const Text('الحساب الموقوف لا يستطيع الدخول'),
                  onChanged: (v) => setState(() => _active = v),
                ),
              ),
          ],
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _save,
            icon: const Icon(Icons.save_outlined),
            label: const Text('حفظ'),
          ),
        ],
      ),
    );
  }
}
