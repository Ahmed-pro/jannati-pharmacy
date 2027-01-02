import 'dart:convert';

import 'package:drift/drift.dart';

import '../../core/clock.dart';
import '../../core/dates.dart';
import '../../core/errors.dart';
import '../../core/ids.dart';
import '../../core/money.dart';
import '../../core/payment_methods.dart';
import '../../core/permissions.dart';
import '../../core/session.dart';
import '../db/database.dart';
import '../live.dart';
import 'audit.dart';
import 'cashbox_service.dart';
import 'master_support.dart';
import 'payroll.dart';
import 'purchases_service.dart' show reversePaymentsFor;
import 'record_marks.dart';
import 'user_names.dart';

export 'payroll.dart';

/// أقصى مدة لدوام واحد.
const maxShiftMinutes = 24 * 60;

class EmployeeInput {
  const EmployeeInput({required this.name, this.phone, required this.hireDate});
  final String name;
  final String? phone;

  /// كما يكتبه المستخدم (يوم/شهر/سنة أو سنة-شهر-يوم).
  final String hireDate;
}

class EmployeeSummary {
  const EmployeeSummary({
    required this.employee,
    required this.term,
    required this.balance,
    required this.dues,
    required this.openShift,
  });
  final Employee employee;

  /// الأجر الساري اليوم.
  final EmployeePayTerm? term;

  /// المسجل في حسابه: رواتب ومكافآت ناقص المصروف والسلف والخصم.
  final Money balance;

  /// ما استحقه ولم يُسجل بعد.
  final PayDues dues;
  final Shift? openShift;

  String? get payType => term?.payType;
  Money get rate => Money(term?.rate ?? 0);
  bool get onShift => openShift != null;

  /// المستحق له حتى اليوم (سالب = عليه للصيدلية، مثل سلفة أكبر من راتبه).
  Money get due => balance + dues.amount;
}

/// حركة واحدة في حساب الموظف. راتب فترة تغيّر فيها الأجر أكثر من سجل، ويظهر
/// حركة واحدة.
class PayEntry {
  const PayEntry({
    required this.rows,
    required this.balance,
    this.method,
    this.byName,
    this.edited = false,
  });
  final List<EmployeeLedgerData> rows;

  /// الرصيد بعد الحركة.
  final Money balance;

  /// طريقة الدفع، أو null إن لم يمر المبلغ بحسابات الصيدلية.
  final String? method;
  final String? byName;

  /// في المحذوفات: حلّت مكانها حركة معدّلة، ولم تُحذف.
  final bool edited;

  EmployeeLedgerData get _first => rows.first;
  String get id => _first.id;
  String get type => _first.type;
  int get at => _first.createdAt;
  String? get from => _first.periodFrom;
  String? get to => rows.last.periodTo;
  String? get note => _first.note;
  Money get amount => Money(rows.fold(0, (a, r) => a + r.amount));

  /// راتب فترة، لا مكافأة.
  bool get isSalary => type == 'earning' && _first.periodTo != null;

  /// يزيد المستحق للموظف.
  bool get adds => type == 'earning';
  bool get isPaid => type == 'payment' || type == 'advance';

  String get title => switch (type) {
    'earning' => isSalary ? 'راتب' : 'مكافأة',
    'advance' => 'سلفة',
    'deduction' => 'خصم',
    _ => 'صرف راتب',
  };
}

/// كل ما تعرضه صفحة الموظف، محسوبًا مرة واحدة.
class EmployeeAccount extends EmployeeSummary {
  const EmployeeAccount({
    required super.employee,
    required super.term,
    required super.balance,
    required super.dues,
    required super.openShift,
    required this.terms,
    required this.shifts,
    required this.settled,
    required this.entries,
    required this.removed,
  });

  /// بالترتيب، الأقدم أولًا.
  final List<EmployeePayTerm> terms;
  final List<Shift> shifts;

  /// آخر يوم سُجل راتبه.
  final String? settled;

  /// الحركات السارية، الأقدم أولًا.
  final List<PayEntry> entries;

  /// المحذوف وما قبل التعديل، الأحدث أولًا.
  final List<PayEntry> removed;
}

/// الموظفون والرواتب.
///
/// - الأجر سجلات بتاريخ سريان؛ الأجر الجديد سجل جديد يسري من تاريخه، والقديم
///   يبقى لفتراته. تصحيح أجر سُجل غلطًا علامة في سجل التدقيق.
/// - المستحق يُحسب حيًا ([payDues])، ويُسجل راتب الفترة عند صرفه.
/// - كل سلفة وخصم ومكافأة ودفعة قيد مستقل. التعديل عكس القيد وتسجيل بديله في
///   معاملة واحدة، والحذف عكسه. القيد المعكوس لا يظهر ولا يُحسب.
/// - يوم من راتب مسجل إن تغيّر دوامه أو أجره يُعاد حساب راتبه بنفس فترته.
class EmployeesService {
  EmployeesService(this.db, {this.clock = const Clock()})
    : audit = AuditLogger(db, clock: clock);

  final AppDatabase db;
  final Clock clock;
  final AuditLogger audit;

  // ---------------------------------------------------------------- الموظف

  /// [payFrom] أول يوم يُحسب منه راتبه، إن لم يكن يوم التوظيف.
  Future<String> create(
    SessionContext ctx,
    EmployeeInput input, {
    required String payType,
    required Money rate,
    String? payFrom,
  }) async {
    requirePermission(ctx, Permission.managePayroll);
    final (name, hire) = _checkInput(input);
    _checkTerms(payType, rate);
    final from = _checkPayFrom(payFrom, hire);
    final id = newId();
    await db.transaction(() async {
      final now = clock.nowMs();
      await db
          .into(db.employees)
          .insert(
            EmployeesCompanion.insert(
              id: id,
              createdAt: now,
              createdBy: ctx.userId,
              deviceId: ctx.deviceId,
              updatedAt: now,
              updatedBy: ctx.userId,
              updatedDeviceId: ctx.deviceId,
              name: name,
              phone: Value(clean(input.phone)),
              hireDate: hire,
            ),
          );
      await _insertTerm(ctx, id, payType, rate, from ?? hire);
      await audit.log(
        ctx,
        'employee_create',
        entityTable: 'employees',
        entityId: id,
        details: {'name': name, 'pay_type': payType, 'rate': rate.agorot},
      );
      if (from != null && from != hire) await _markPayStart(ctx, id, from);
    });
    return id;
  }

  /// تعديل الاسم والهاتف وتاريخ التوظيف، وأول يوم يُحسب منه الراتب.
  Future<void> update(
    SessionContext ctx,
    String id,
    int expectedRev,
    EmployeeInput input, {
    String? payFrom,
  }) async {
    requirePermission(ctx, Permission.managePayroll);
    final (name, hire) = _checkInput(input);
    final from = _checkPayFrom(payFrom, hire);
    await db.transaction(() async {
      await _write(
        ctx,
        id,
        expectedRev,
        EmployeesCompanion(
          name: Value(name),
          phone: Value(clean(input.phone)),
          hireDate: Value(hire),
        ),
        'employee_update',
      );
      if (from == null) return;
      final settled = await settledThrough(id);
      if (from == await _payFrom(hire, id, settled)) return;
      if (settled != null && from.compareTo(settled) <= 0) {
        throw BusinessException(
          'راتبه مسجل حتى $settled. اختر يومًا بعده، أو احذف الراتب المسجل أولًا',
        );
      }
      await _markPayStart(ctx, id, from);
    });
  }

  (String, String) _checkInput(EmployeeInput input) {
    final name = requireText(input.name, 'اسم الموظف');
    final hire = parseFullDate(input.hireDate);
    if (hire == null) throw const BusinessException('تاريخ التوظيف غير صحيح');
    return (name, hire);
  }

  String? _checkPayFrom(String? payFrom, String hire) {
    if (payFrom == null) return null;
    final from = parseFullDate(payFrom);
    if (from == null) {
      throw const BusinessException('تاريخ بداية الحساب غير صحيح');
    }
    if (from.compareTo(hire) < 0) {
      throw const BusinessException('بداية حساب الراتب قبل تاريخ التوظيف');
    }
    return from;
  }

  Future<void> _markPayStart(SessionContext ctx, String id, String from) =>
      audit.log(
        ctx,
        payStart,
        entityTable: 'employees',
        entityId: id,
        details: {'from': from},
      );

  /// أرشفة من ترك العمل. عند إرجاعه [payFrom] أول يوم يُحسب منه راتبه، فلا
  /// تُحسب له أشهر غيابه.
  Future<void> setArchived(
    SessionContext ctx,
    String id,
    int expectedRev,
    bool archived, {
    String? payFrom,
  }) async {
    requirePermission(ctx, Permission.managePayroll);
    await db.transaction(() async {
      if (archived) {
        final bal = await balance(id);
        if (!bal.isZero) {
          throw BusinessException(
            bal.isPositive
                ? 'له ${bal.format()} لم تُصرف. اصرفها أولًا ثم أنهِ عمله'
                : 'عليه ${(-bal).format()} سلف لم تُسدد. سجّلها خصمًا أو '
                      'احذفها أولًا ثم أنهِ عمله',
          );
        }
      }
      await _write(
        ctx,
        id,
        expectedRev,
        EmployeesCompanion(archived: Value(archived)),
        archived ? 'employee_archive' : 'employee_unarchive',
      );
      if (!archived && payFrom != null) {
        final from = parseFullDate(payFrom);
        if (from == null) throw const BusinessException('التاريخ غير صحيح');
        await _markPayStart(ctx, id, from);
      }
    });
  }

  Future<void> _write(
    SessionContext ctx,
    String id,
    int expectedRev,
    EmployeesCompanion changes,
    String action,
  ) {
    return db.transaction(() async {
      final n =
          await (db.update(
            db.employees,
          )..where((t) => t.id.equals(id) & t.rev.equals(expectedRev))).write(
            changes.copyWith(
              rev: Value(expectedRev + 1),
              updatedAt: Value(clock.nowMs()),
              updatedBy: Value(ctx.userId),
              updatedDeviceId: Value(ctx.deviceId),
            ),
          );
      if (n != 1) throw staleEdit;
      await audit.log(ctx, action, entityTable: 'employees', entityId: id);
    });
  }

  Future<Employee> get(String id) =>
      (db.select(db.employees)..where((t) => t.id.equals(id))).getSingle();

  List<ResultSetImplementation<dynamic, dynamic>> get _tables => [
    db.employees,
    db.employeePayTerms,
    db.employeeLedger,
    db.attendanceEvents,
    db.auditLog,
  ];

  Stream<List<EmployeeSummary>> watchAll({bool includeArchived = false}) =>
      liveQuery(db, _tables, () async {
        final list =
            await (db.select(db.employees)
                  ..where(
                    (t) => includeArchived
                        ? const Constant(true)
                        : t.archived.equals(false),
                  )
                  ..orderBy([
                    (t) => OrderingTerm.asc(t.archived),
                    (t) => OrderingTerm.asc(t.name),
                  ]))
                .get();
        return [for (final e in list) await _summary(e)];
      });

  Future<EmployeeSummary> _summary(Employee e) async {
    final ts = await terms(e.id);
    final settled = await settledThrough(e.id);
    final start = await _payFrom(e.hireDate, e.id, settled);
    final sh = await shifts(e.id);
    final today = todayLocal();
    return EmployeeSummary(
      employee: e,
      term: termOn(ts, today),
      balance: await balance(e.id),
      dues: e.archived ? PayDues(start: start) : payDues(ts, sh, start, today),
      openShift: sh.isNotEmpty && sh.last.open ? sh.last : null,
    );
  }

  Stream<EmployeeAccount> watchAccount(String employeeId) => liveQuery(db, [
    ..._tables,
    db.payments,
    db.appUsers,
  ], () => account(employeeId));

  Future<EmployeeAccount> account(String employeeId) async {
    final s = await _summary(await get(employeeId));
    final (entries, removed) = await _entries(employeeId);
    return EmployeeAccount(
      employee: s.employee,
      term: s.term,
      balance: s.balance,
      dues: s.dues,
      openShift: s.openShift,
      terms: await terms(employeeId),
      shifts: await shifts(employeeId),
      settled: await settledThrough(employeeId),
      entries: entries,
      removed: removed,
    );
  }

  // ---------------------------------------------------------------- الأجر

  void _checkTerms(String payType, Money rate) {
    if (!payTypeLabels.containsKey(payType)) {
      throw const BusinessException('اختر نوع الراتب');
    }
    if (!rate.isPositive) throw const BusinessException('اكتب مبلغ الراتب');
  }

  Future<String> _insertTerm(
    SessionContext ctx,
    String employeeId,
    String payType,
    Money rate,
    String from,
  ) async {
    final id = newId();
    await db
        .into(db.employeePayTerms)
        .insert(
          EmployeePayTermsCompanion.insert(
            id: id,
            createdAt: clock.nowMs(),
            createdBy: ctx.userId,
            deviceId: ctx.deviceId,
            employeeId: employeeId,
            payType: payType,
            rate: rate.agorot,
            effectiveFrom: from,
          ),
        );
    return id;
  }

  /// آخر علامة من نوع [action] لكل سجل.
  Future<Map<String, Map<String, Object?>>> _marks(String action) async {
    final rows = await db
        .customSelect(
          'SELECT entity_id AS id, details AS d FROM audit_log '
          'WHERE action = ? ORDER BY created_at, rowid',
          variables: [Variable.withString(action)],
        )
        .get();
    return {
      for (final r in rows)
        r.read<String>('id'):
            jsonDecode(r.read<String>('d')) as Map<String, Object?>,
    };
  }

  Future<List<EmployeePayTerm>> _rawTerms(String employeeId) => (db.select(
    db.employeePayTerms,
  )..where((t) => t.employeeId.equals(employeeId))).get();

  /// أجور الموظف بعد التصحيح، الأقدم أولًا.
  Future<List<EmployeePayTerm>> terms(String employeeId) async {
    final marks = await _marks(payTermFix);
    return [
      for (final t in await _rawTerms(employeeId))
        if (marks[t.id] case final m?) ...[
          if (m['deleted'] != true)
            t.copyWith(
              payType: m['pay_type']! as String,
              rate: m['rate']! as int,
              effectiveFrom: m['from']! as String,
            ),
        ] else
          t,
    ]..sort((a, b) => a.effectiveFrom.compareTo(b.effectiveFrom));
  }

  /// أجر جديد يسري من [effectiveFrom]؛ ما قبله يبقى بأجره.
  ///
  /// من يوم داخل راتب مسجل: يُرفض، إلا مع [recalc] فيُعاد حساب ذلك الراتب.
  Future<void> changePayTerms(
    SessionContext ctx, {
    required String employeeId,
    required String payType,
    required Money rate,
    required String effectiveFrom,
    bool recalc = false,
  }) async {
    requirePermission(ctx, Permission.managePayroll);
    _checkTerms(payType, rate);
    final from = parseFullDate(effectiveFrom);
    if (from == null) {
      throw const BusinessException('تاريخ بداية الراتب غير صحيح');
    }
    await db.transaction(() async {
      final e = await get(employeeId);
      if (from.compareTo(e.hireDate) < 0) {
        throw const BusinessException('بداية الراتب قبل تاريخ التوظيف');
      }
      final settled = await settledThrough(employeeId);
      if (!recalc && settled != null && from.compareTo(settled) <= 0) {
        throw BusinessException(
          'راتبه مسجل حتى $settled. الراتب الجديد يبدأ من '
          '${addDays(settled, 1)} أو بعده',
        );
      }
      final old = await terms(employeeId);
      if (!recalc && old.any((t) => t.effectiveFrom == from)) {
        throw const BusinessException(
          'يوجد راتب آخر يبدأ من نفس اليوم. صحّحه بدل إضافة جديد',
        );
      }
      // لا يتكرر تاريخ في الجدول: سجل بهذا التاريخ (ولو محذوفًا) يُصحَّح.
      final same =
          old.where((t) => t.effectiveFrom == from).firstOrNull ??
          (await _rawTerms(employeeId))
              .where((t) => t.effectiveFrom == from)
              .firstOrNull;
      if (same != null) {
        await _markTerm(ctx, same.id, payType, rate, from);
      } else {
        final id = await _insertTerm(ctx, employeeId, payType, rate, from);
        await audit.log(
          ctx,
          'employee_pay_terms',
          entityTable: 'employee_pay_terms',
          entityId: id,
          details: {'pay_type': payType, 'rate': rate.agorot, 'from': from},
        );
      }
      await _recalcTerms(ctx, employeeId, old);
    });
  }

  /// تصحيح أجر سُجل غلطًا: نوعه أو قيمته أو يوم سريانه. الرواتب المسجلة به
  /// يُعاد حسابها.
  Future<void> fixPayTerm(
    SessionContext ctx, {
    required String employeeId,
    required String termId,
    required String payType,
    required Money rate,
    required String effectiveFrom,
  }) async {
    requirePermission(ctx, Permission.managePayroll);
    _checkTerms(payType, rate);
    final from = parseFullDate(effectiveFrom);
    if (from == null) {
      throw const BusinessException('تاريخ بداية الراتب غير صحيح');
    }
    await db.transaction(() async {
      final old = await terms(employeeId);
      if (!old.any((t) => t.id == termId)) {
        throw const BusinessException('هذا الراتب محذوف');
      }
      if (old.any((t) => t.id != termId && t.effectiveFrom == from)) {
        throw const BusinessException('يوجد راتب آخر يبدأ من نفس اليوم');
      }
      await _markTerm(ctx, termId, payType, rate, from);
      await _recalcTerms(ctx, employeeId, old);
    });
  }

  /// حذف أجر سُجل غلطًا، فيسري ما قبله مكانه.
  Future<void> removePayTerm(
    SessionContext ctx, {
    required String employeeId,
    required String termId,
  }) async {
    requirePermission(ctx, Permission.managePayroll);
    await db.transaction(() async {
      final old = await terms(employeeId);
      if (!old.any((t) => t.id == termId)) return;
      if (old.length == 1) {
        throw const BusinessException('هذا راتبه الوحيد. صحّحه بدل حذفه');
      }
      await audit.log(
        ctx,
        payTermFix,
        entityTable: 'employee_pay_terms',
        entityId: termId,
        details: {'deleted': true},
      );
      await _recalcTerms(ctx, employeeId, old);
    });
  }

  Future<void> _markTerm(
    SessionContext ctx,
    String termId,
    String payType,
    Money rate,
    String from,
  ) => audit.log(
    ctx,
    payTermFix,
    entityTable: 'employee_pay_terms',
    entityId: termId,
    details: {'pay_type': payType, 'rate': rate.agorot, 'from': from},
  );

  // --------------------------------------------------------------- الدوام

  /// الأحداث السارية مرتبة زمنيًا ومقسمة لدوامات. عند تساوي الوقت الانصراف
  /// أولًا: دوام ينتهي لحظة بداية التالي.
  Future<List<Shift>> shifts(String employeeId) async {
    final rows = await db
        .customSelect(
          'SELECT a.* FROM attendance_events a WHERE a.employee_id = ? '
          'AND a.reverses_id IS NULL '
          'AND NOT EXISTS (SELECT 1 FROM attendance_events r WHERE r.reverses_id = a.id) '
          'ORDER BY a.at, a.kind DESC',
          variables: [Variable.withString(employeeId)],
          readsFrom: {db.attendanceEvents},
        )
        .get();
    final out = <Shift>[];
    AttendanceEvent? open;
    for (final r in rows) {
      final ev = db.attendanceEvents.map(r.data);
      if (ev.kind == 'check_in') {
        if (open != null) out.add(Shift(checkIn: open));
        open = ev;
      } else if (open != null) {
        out.add(Shift(checkIn: open, checkOut: ev));
        open = null;
      }
      // انصراف بلا حضور (من جهازين) يُتجاهل في الاحتساب.
    }
    if (open != null) out.add(Shift(checkIn: open));
    return out;
  }

  Future<Shift?> openShift(String employeeId) async {
    final all = await shifts(employeeId);
    return all.isNotEmpty && all.last.open ? all.last : null;
  }

  /// يوم من راتب مسجل لا يتغير دوامه إلا بإعادة حساب الراتب ([recalc]).
  Future<void> _ensureEditable(
    SessionContext ctx,
    String employeeId,
    String day, {
    required bool recalc,
  }) async {
    final settled = await settledThrough(employeeId);
    if (settled == null || day.compareTo(settled) > 0) return;
    if (!recalc) {
      throw BusinessException(
        'راتبه مسجل حتى $settled. تعديل دوام هذه الأيام يعيد حساب راتبها',
      );
    }
    if (day != todayLocal() && !can(ctx, Permission.managePayroll)) {
      throw BusinessException(
        'راتبه مسجل حتى $settled. تعديل دوام هذه الأيام لمن عنده صلاحية الرواتب',
      );
    }
  }

  Future<String> _insertEvent(
    SessionContext ctx,
    String employeeId,
    String kind,
    int at, {
    String? reverses,
  }) async {
    final id = newId();
    await db
        .into(db.attendanceEvents)
        .insert(
          AttendanceEventsCompanion.insert(
            id: id,
            createdAt: clock.nowMs(),
            createdBy: ctx.userId,
            deviceId: ctx.deviceId,
            employeeId: employeeId,
            kind: kind,
            at: at,
            reversesId: Value(reverses),
          ),
        );
    return id;
  }

  Future<String> checkIn(SessionContext ctx, String employeeId, {int? at}) {
    requirePermission(ctx, Permission.manageAttendance);
    final t = at ?? clock.nowMs();
    return db.transaction(() async {
      final e = await get(employeeId);
      if (e.archived) {
        throw const BusinessException('هذا الموظف مخفي. أظهره أولًا');
      }
      final all = await shifts(employeeId);
      if (all.isNotEmpty && all.last.open) {
        throw const BusinessException(
          'الموظف مسجّل حضوره مسبقًا. سجّل الانصراف أولًا',
        );
      }
      if (t > clock.nowMs() + 60000) {
        throw const BusinessException('لا يمكن تسجيل حضور في المستقبل');
      }
      if (all.isNotEmpty && all.last.checkOut!.at > t) {
        throw const BusinessException('وقت الحضور قبل آخر انصراف مسجل');
      }
      await _ensureEditable(ctx, employeeId, localDateOf(t), recalc: true);
      final id = await _insertEvent(ctx, employeeId, 'check_in', t);
      await audit.log(
        ctx,
        'check_in',
        entityTable: 'attendance_events',
        entityId: id,
      );
      return id;
    });
  }

  Future<String> checkOut(SessionContext ctx, String employeeId, {int? at}) {
    requirePermission(ctx, Permission.manageAttendance);
    final t = at ?? clock.nowMs();
    return db.transaction(() async {
      final open = await openShift(employeeId);
      if (open == null) {
        throw const BusinessException('لا يوجد حضور مفتوح لهذا الموظف');
      }
      if (t <= open.checkIn.at) {
        throw const BusinessException(
          'وقت الانصراف يجب أن يكون بعد وقت الحضور',
        );
      }
      if (t > clock.nowMs() + 60000) {
        throw const BusinessException('لا يمكن تسجيل انصراف في المستقبل');
      }
      if ((t - open.checkIn.at) ~/ 60000 > maxShiftMinutes) {
        throw BusinessException(
          'حضوره مسجل من ${open.day} بدون انصراف. افتح تقويم الدوام وحدد '
          'وقت انصراف ذلك اليوم',
        );
      }
      await _ensureEditable(ctx, employeeId, open.day, recalc: true);
      final id = await _insertEvent(ctx, employeeId, 'check_out', t);
      await audit.log(
        ctx,
        'check_out',
        entityTable: 'attendance_events',
        entityId: id,
      );
      await _recalcDay(ctx, employeeId, open.day);
      return id;
    });
  }

  void _checkSpan(int start, int end) {
    if (end <= start) {
      throw const BusinessException('وقت الانصراف يجب أن يكون بعد وقت الحضور');
    }
    if ((end - start) ~/ 60000 > maxShiftMinutes) {
      throw const BusinessException('مدة الدوام أكثر من 24 ساعة');
    }
    if (end > clock.nowMs() + 60000) {
      throw const BusinessException('لا يمكن تسجيل دوام في المستقبل');
    }
  }

  void _checkOverlap(Iterable<Shift> others, int start, int end) {
    for (final s in others) {
      final sEnd = s.checkOut?.at ?? clock.nowMs();
      if (start < sEnd && end > s.checkIn.at) {
        throw BusinessException('هذا الدوام يتداخل مع دوام مسجل يوم ${s.day}');
      }
    }
  }

  /// تسجيل دوام سابق (نسي الموظف التسجيل).
  Future<void> addManualShift(
    SessionContext ctx,
    String employeeId, {
    required int start,
    required int end,
  }) => addShifts(ctx, employeeId, [(start: start, end: end)]);

  /// تسجيل دوام عدة أيام دفعة واحدة. [recalc] يسمح بأيام من راتب مسجل ويعيد
  /// حسابه.
  Future<void> addShifts(
    SessionContext ctx,
    String employeeId,
    List<({int start, int end})> spans, {
    bool recalc = false,
  }) {
    requirePermission(ctx, Permission.manageAttendance);
    return db.transaction(() async {
      final e = await get(employeeId);
      final had = await shifts(employeeId);
      final days = <String>{};
      String? first;
      for (final (:start, :end) in spans) {
        _checkSpan(start, end);
        final day = localDateOf(start);
        if (day.compareTo(e.hireDate) < 0) {
          throw BusinessException(
            'تاريخ الدوام قبل تاريخ التوظيف (${e.hireDate})',
          );
        }
        await _ensureEditable(ctx, employeeId, day, recalc: recalc);
        _checkOverlap(had, start, end);
        final id = await _insertEvent(ctx, employeeId, 'check_in', start);
        await _insertEvent(ctx, employeeId, 'check_out', end);
        first ??= id;
        days.add(day);
      }
      for (var i = 0; i < spans.length; i++) {
        for (final b in spans.skip(i + 1)) {
          if (spans[i].start < b.end && spans[i].end > b.start) {
            throw const BusinessException('يومان من الأيام المختارة متداخلان');
          }
        }
      }
      if (first == null) return;
      await audit.log(
        ctx,
        'manual_shift',
        entityTable: 'attendance_events',
        entityId: first,
        details: {
          'start': spans.first.start,
          'end': spans.first.end,
          if (spans.length > 1) 'days': days.toList(),
        },
      );
      for (final d in days) {
        await _recalcDay(ctx, employeeId, d);
      }
    });
  }

  Future<Shift> _shift(String employeeId, String checkInId) async {
    final s = (await shifts(employeeId))
        .where((s) => s.checkIn.id == checkInId)
        .firstOrNull;
    if (s == null) throw const BusinessException('الدوام غير موجود أو محذوف');
    return s;
  }

  Future<void> _reverseEvents(
    SessionContext ctx,
    String employeeId,
    Shift s,
  ) async {
    for (final ev in [s.checkIn, ?s.checkOut]) {
      await _insertEvent(ctx, employeeId, ev.kind, ev.at, reverses: ev.id);
    }
  }

  /// تعديل وقت دوام مسجل، أو تحديد انصراف دوام بقي مفتوحًا.
  Future<void> editShift(
    SessionContext ctx,
    String employeeId,
    String checkInId, {
    required int start,
    required int end,
  }) {
    requirePermission(ctx, Permission.manageAttendance);
    return db.transaction(() async {
      final s = await _shift(employeeId, checkInId);
      if (s.checkIn.at == start && s.checkOut?.at == end) return;
      _checkSpan(start, end);
      final day = localDateOf(start);
      for (final d in {s.day, day}) {
        await _ensureEditable(ctx, employeeId, d, recalc: true);
      }
      _checkOverlap(
        (await shifts(employeeId)).where((x) => x.checkIn.id != checkInId),
        start,
        end,
      );
      await _reverseEvents(ctx, employeeId, s);
      final id = await _insertEvent(ctx, employeeId, 'check_in', start);
      await _insertEvent(ctx, employeeId, 'check_out', end);
      await audit.log(
        ctx,
        'shift_edit',
        entityTable: 'attendance_events',
        entityId: id,
        details: {'from': checkInId, 'start': start, 'end': end},
      );
      for (final d in {s.day, day}) {
        await _recalcDay(ctx, employeeId, d);
      }
    });
  }

  /// حذف دوام (حضوره وانصرافه) بأحداث عاكسة؛ الأصل يبقى في السجل.
  Future<void> reverseShift(
    SessionContext ctx,
    String employeeId,
    String checkInId, [
    String reason = 'حذف',
  ]) {
    requirePermission(ctx, Permission.manageAttendance);
    return db.transaction(() async {
      final s = await _shift(employeeId, checkInId);
      await _ensureEditable(ctx, employeeId, s.day, recalc: true);
      await _reverseEvents(ctx, employeeId, s);
      await audit.log(
        ctx,
        'shift_reverse',
        entityTable: 'attendance_events',
        entityId: checkInId,
        details: {'reason': reason},
      );
      await _recalcDay(ctx, employeeId, s.day);
    });
  }

  // --------------------------------------------------------------- الراتب

  static final _live = liveRecordSql('employee_ledger', 'l');

  /// رواتب الفترات المسجلة السارية، الأقدم أولًا.
  Future<List<EmployeeLedgerData>> _salaryRows(String employeeId) => db
      .customSelect(
        'SELECT l.* FROM employee_ledger l WHERE l.employee_id = ? '
        "AND l.type = 'earning' AND l.period_to IS NOT NULL AND $_live "
        'ORDER BY l.period_from, l.rowid',
        variables: [Variable.withString(employeeId)],
      )
      .map((r) => db.employeeLedger.map(r.data))
      .get();

  /// آخر يوم سُجل راتبه، أو null.
  Future<String?> settledThrough(String employeeId) async {
    String? last;
    for (final r in await _salaryRows(employeeId)) {
      if (last == null || r.periodTo!.compareTo(last) > 0) last = r.periodTo;
    }
    return last;
  }

  /// أول يوم لم يُحسب راتبه: بعد آخر راتب، أو البداية التي حددها المستخدم.
  Future<String> _payFrom(String hire, String id, String? settled) async {
    final mark = (await _marks(payStart))[id]?['from'] as String?;
    if (settled == null) return mark ?? hire;
    final next = addDays(settled, 1);
    return mark != null && mark.compareTo(next) > 0 ? mark : next;
  }

  /// راتب الموظف من بعد آخر راتب مسجل (أو [fromDate]) حتى [toDate]. الدوام
  /// المفتوح لا يُحسب، ويُضاف لراتب فترته عند تسجيل انصرافه.
  Future<SettlementPreview> preview(
    String employeeId,
    String toDate, {
    String? fromDate,
  }) async {
    final to = parseFullDate(toDate);
    if (to == null) {
      throw const BusinessException('تاريخ نهاية الفترة غير صحيح');
    }
    final e = await get(employeeId);
    final settled = await settledThrough(employeeId);
    final from = fromDate ?? await _payFrom(e.hireDate, employeeId, settled);
    if (settled != null &&
        (from.compareTo(settled) <= 0 || to.compareTo(settled) <= 0)) {
      throw BusinessException('راتبه مسجل من قبل حتى $settled');
    }
    if (to.compareTo(from) < 0) {
      throw BusinessException('نهاية الفترة قبل بدايتها ($from)');
    }
    final ts = await terms(employeeId);
    if (ts.isEmpty) {
      throw const BusinessException(
        'لا راتب مكتوب لهذا الموظف. اكتبه من «تعديل»',
      );
    }
    final sh = await shifts(employeeId);
    final today = todayLocal();
    if (to.compareTo(today) > 0) {
      // راتب ثابت يُصرف قبل انتهاء أسبوعه أو شهره بيوم أو أكثر.
      final end = payDues(ts, sh, from, today).runningEnd;
      if (end == null || to.compareTo(end) > 0) {
        throw const BusinessException('لا يُحسب راتب أيام لم تأتِ بعد');
      }
    }
    return SettlementPreview(
      from: from,
      to: to,
      segments: paySegments(ts, sh, from, to),
    );
  }

  /// تسجيل راتب فترة دون صرفه. [expectedFrom] من المعاينة: إن سُجل راتب آخر
  /// بعدها تُرفض العملية بدل تسجيل الفترة مرتين.
  Future<SettlementPreview> settle(
    SessionContext ctx,
    String employeeId, {
    required String toDate,
    required String expectedFrom,
  }) {
    requirePermission(ctx, Permission.managePayroll);
    return db.transaction(() async {
      final p = await preview(employeeId, toDate);
      if (p.from != expectedFrom) {
        throw const BusinessException(
          'تغيّر راتبه منذ فتحت الصفحة. ارجع وافتحها من جديد',
        );
      }
      await _post(ctx, employeeId, p, clock.nowMs());
      return p;
    });
  }

  Future<void> _post(
    SessionContext ctx,
    String employeeId,
    SettlementPreview p,
    int at,
  ) async {
    if (!p.total.isPositive) {
      throw const BusinessException('لا يوجد مستحق في هذه الفترة');
    }
    await _insertSegments(ctx, employeeId, p.segments, at);
    await audit.log(
      ctx,
      'payroll_settle',
      entityTable: 'employees',
      entityId: employeeId,
      details: {'from': p.from, 'to': p.to, 'total': p.total.agorot},
    );
  }

  Future<void> _insertSegments(
    SessionContext ctx,
    String employeeId,
    List<SettlementSegment> segments,
    int at,
  ) async {
    for (final s in segments) {
      if (!s.amount.isPositive) continue;
      await _ledger(
        ctx,
        id: newId(),
        employeeId: employeeId,
        type: 'earning',
        amount: s.amount,
        at: at,
        note: '${payTypeLabels[s.term.payType]}: ${s.description}',
        segment: s,
      );
    }
  }

  /// صرف راتب بخطوة واحدة: يسجل راتب الفترة [from] إلى [to] ثم المبلغ المدفوع.
  ///
  /// بلا [to]: صرف من المستحق المسجل فقط. [amount] صفر: الراتب كله خُصم من
  /// سلف سابقة ولا يُصرف شيء. [method] فارغة: دُفع من خارج حسابات الصيدلية.
  Future<void> paySalary(
    SessionContext ctx, {
    required String id,
    required String employeeId,
    String? from,
    String? to,
    required Money amount,
    required String? method,
    int? at,
    String? note,
  }) {
    requirePermission(ctx, Permission.managePayroll);
    if (amount.isNegative) throw const BusinessException('أدخل مبلغًا صحيحًا');
    _checkMethod(method);
    final t = _checkTime(at);
    return db.transaction(() async {
      if (await _exists(id)) return;
      if (to != null) {
        final p = await preview(employeeId, to, fromDate: from);
        await _post(ctx, employeeId, p, t);
      } else if (amount.isZero) {
        throw const BusinessException('أدخل مبلغًا صحيحًا');
      }
      if (amount.isZero) return;
      await _pay(
        ctx,
        id: id,
        employeeId: employeeId,
        amount: amount,
        method: method,
        advance: false,
        note: note,
        at: t + 1,
      );
    });
  }

  // ------------------------------------------ إعادة حساب راتب مسجل

  static const _deleted = 'حذف';
  static const _edited = 'تعديل';
  static const _recalculated = 'إعادة حساب';

  /// تغيّر دوام [day]: يُعاد حساب الراتب المسجل الذي يشمله، بنفس فترته وتاريخه.
  Future<void> _recalcDay(
    SessionContext ctx,
    String employeeId,
    String day,
  ) async {
    final rows = await _salaryRows(employeeId);
    if (rows.every((r) => r.periodTo!.compareTo(day) < 0)) return;
    final ts = await terms(employeeId);
    final t = termOn(ts, day);
    if (t == null || !paidByAttendance(t.payType)) return;
    final sh = await shifts(employeeId);
    final row = rows
        .where(
          (r) =>
              r.periodFrom!.compareTo(day) <= 0 &&
              r.periodTo!.compareTo(day) >= 0,
        )
        .firstOrNull;
    if (row != null) {
      return _replaceRow(
        ctx,
        row,
        paySegments(ts, sh, row.periodFrom!, row.periodTo!),
      );
    }
    // يوم قبل آخر راتب ولا يشمله راتب، لأنه كان بلا دوام.
    final e = await get(employeeId);
    if (day.compareTo(await _payFrom(e.hireDate, employeeId, null)) < 0) return;
    final after = rows.firstWhere((r) => r.periodFrom!.compareTo(day) > 0);
    await _insertSegments(
      ctx,
      employeeId,
      paySegments(ts, sh, day, day),
      after.createdAt,
    );
  }

  /// الرواتب المسجلة التي يتغير حسابها لو صارت الأجور [next] بدل [old].
  Future<List<(EmployeeLedgerData, List<SettlementSegment>)>> _affected(
    String employeeId,
    List<EmployeePayTerm> old,
    List<EmployeePayTerm> next,
  ) async {
    final sh = await shifts(employeeId);
    String basis(List<EmployeePayTerm> ts, String a, String b) => [
      for (final s in paySegments(ts, const [], a, b))
        '${s.from}|${s.to}|${s.term.payType}|${s.term.rate}',
    ].join(',');
    return [
      for (final r in await _salaryRows(employeeId))
        if (basis(old, r.periodFrom!, r.periodTo!) !=
            basis(next, r.periodFrom!, r.periodTo!))
          (r, paySegments(next, sh, r.periodFrom!, r.periodTo!)),
    ];
  }

  Future<void> _recalcTerms(
    SessionContext ctx,
    String employeeId,
    List<EmployeePayTerm> old,
  ) async {
    final changed = await _affected(employeeId, old, await terms(employeeId));
    for (final (row, segments) in changed) {
      await _replaceRow(ctx, row, segments);
    }
  }

  /// كم تتغير الرواتب المسجلة لو سرى هذا الأجر من [from]: بدل [termId]، أو
  /// أجرًا جديدًا.
  Future<Money> payChangeEffect(
    String employeeId, {
    String? termId,
    required String payType,
    required Money rate,
    required String from,
  }) async {
    final old = await terms(employeeId);
    final base = old.where((t) => t.id == termId).firstOrNull ?? old.first;
    final next = [
      for (final t in old)
        if (t.id != termId && t.effectiveFrom != from) t,
      base.copyWith(payType: payType, rate: rate.agorot, effectiveFrom: from),
    ]..sort((a, b) => a.effectiveFrom.compareTo(b.effectiveFrom));
    var diff = const Money.zero();
    for (final (row, segments) in await _affected(employeeId, old, next)) {
      diff += sumSegments(segments) - Money(row.amount);
    }
    return diff;
  }

  Future<void> _replaceRow(
    SessionContext ctx,
    EmployeeLedgerData row,
    List<SettlementSegment> segments,
  ) async {
    final next = segments.where((s) => s.amount.isPositive).toList();
    if (next.length == 1 &&
        next.first.amount.agorot == row.amount &&
        next.first.from == row.periodFrom &&
        next.first.to == row.periodTo &&
        row.note ==
            '${payTypeLabels[next.first.term.payType]}: ${next.first.description}') {
      return;
    }
    await _reverseRow(ctx, row, _recalculated);
    await _insertSegments(ctx, row.employeeId, next, row.createdAt);
    await audit.log(
      ctx,
      'payroll_recalc',
      entityTable: 'employee_ledger',
      entityId: row.id,
      details: {'was': row.amount, 'now': sumSegments(next).agorot},
    );
  }

  // ---------------------------------------- السلف والخصم والصرف والتعديل

  Future<bool> _exists(String id) async =>
      await (db.select(
        db.employeeLedger,
      )..where((t) => t.id.equals(id))).getSingleOrNull() !=
      null;

  void _checkMethod(String? method) {
    if (method != null && !paidMethods.contains(method)) {
      throw const BusinessException('اختر طريقة الدفع');
    }
  }

  int _checkTime(int? at) {
    final now = clock.nowMs();
    if (at == null) return now;
    if (localDateOf(at).compareTo(todayLocal()) > 0) {
      throw const BusinessException('التاريخ لا يمكن أن يكون في المستقبل');
    }
    return at;
  }

  Future<void> _ledger(
    SessionContext ctx, {
    required String id,
    required String employeeId,
    required String type,
    required Money amount,
    required int at,
    String? note,
    String? paymentId,
    String? reverses,
    SettlementSegment? segment,
  }) => db
      .into(db.employeeLedger)
      .insert(
        EmployeeLedgerCompanion.insert(
          id: id,
          createdAt: at,
          createdBy: ctx.userId,
          deviceId: ctx.deviceId,
          employeeId: employeeId,
          type: type,
          amount: amount.agorot,
          periodFrom: Value(segment?.from),
          periodTo: Value(segment?.to),
          payTermId: Value(segment?.term.id),
          paymentId: Value(paymentId),
          reversesId: Value(reverses),
          note: Value(clean(note)),
        ),
      );

  /// صرف مبلغ للموظف: من راتبه المسجل (لا يتجاوز المستحق) أو سلفة.
  Future<String> pay(
    SessionContext ctx, {
    required String id,
    required String employeeId,
    required Money amount,
    required String? method,
    bool advance = false,
    String? note,
    int? at,
  }) {
    requirePermission(ctx, Permission.managePayroll);
    _checkMethod(method);
    final t = _checkTime(at);
    return db.transaction(() async {
      if (await _exists(id)) return id;
      await _pay(
        ctx,
        id: id,
        employeeId: employeeId,
        amount: amount,
        method: method,
        advance: advance,
        note: note,
        at: t,
      );
      return id;
    });
  }

  Future<void> _pay(
    SessionContext ctx, {
    required String id,
    required String employeeId,
    required Money amount,
    required String? method,
    required bool advance,
    required String? note,
    required int at,
  }) async {
    if (!amount.isPositive) throw const BusinessException('أدخل مبلغًا صحيحًا');
    if (!advance) {
      final due = await balance(employeeId);
      if (amount > due) {
        throw BusinessException(
          due.isPositive
              ? 'المبلغ أكبر من مستحق الموظف (${due.format()}). الزيادة سجّلها «سلفة»'
              : 'لا يوجد مستحق للموظف. للصرف المسبق سجّل «سلفة»',
        );
      }
    }
    if (method == 'cash') await ensureCashAvailable(db, amount);
    final payId = method == null ? null : newId();
    await _ledger(
      ctx,
      id: id,
      employeeId: employeeId,
      type: advance ? 'advance' : 'payment',
      amount: amount,
      at: at,
      note: note,
      paymentId: payId,
    );
    if (payId != null) {
      await db
          .into(db.payments)
          .insert(
            PaymentsCompanion.insert(
              id: payId,
              createdAt: at,
              createdBy: ctx.userId,
              deviceId: ctx.deviceId,
              direction: 'out',
              method: method!,
              amount: amount.agorot,
              partyType: 'employee',
              partyId: Value(employeeId),
              purpose: advance ? 'employee_advance' : 'salary',
              sourceTable: const Value('employee_ledger'),
              sourceId: Value(id),
              confirmedAt: Value(method == 'cash' ? null : at),
              note: Value(clean(note)),
            ),
          );
    }
    await audit.log(
      ctx,
      advance ? 'employee_advance' : 'salary_payment',
      entityTable: 'employee_ledger',
      entityId: id,
      details: {'amount': amount.agorot, 'method': method},
    );
  }

  /// خصم (يُنقص المستحق) أو مكافأة (تزيده). بدون حركة نقدية.
  Future<String> adjust(
    SessionContext ctx, {
    required String id,
    required String employeeId,
    required Money amount,
    required bool deduction,
    required String note,
    int? at,
  }) {
    requirePermission(ctx, Permission.managePayroll);
    final t = _checkTime(at);
    return db.transaction(() async {
      if (await _exists(id)) return id;
      await _adjust(
        ctx,
        id: id,
        employeeId: employeeId,
        amount: amount,
        deduction: deduction,
        note: note,
        at: t,
      );
      return id;
    });
  }

  Future<void> _adjust(
    SessionContext ctx, {
    required String id,
    required String employeeId,
    required Money amount,
    required bool deduction,
    required String? note,
    required int at,
  }) async {
    if (!amount.isPositive) throw const BusinessException('أدخل مبلغًا صحيحًا');
    final why = requireText(note, deduction ? 'سبب الخصم' : 'سبب المكافأة');
    await _ledger(
      ctx,
      id: id,
      employeeId: employeeId,
      type: deduction ? 'deduction' : 'earning',
      amount: amount,
      at: at,
      note: why,
    );
    await audit.log(
      ctx,
      deduction ? 'employee_deduction' : 'employee_bonus',
      entityTable: 'employee_ledger',
      entityId: id,
      details: {'amount': amount.agorot},
    );
  }

  Future<EmployeeLedgerData> _entry(String ledgerId) async {
    final l = await (db.select(
      db.employeeLedger,
    )..where((t) => t.id.equals(ledgerId))).getSingleOrNull();
    if (l == null || l.type == 'reversal') {
      throw const BusinessException('الحركة غير موجودة');
    }
    final done = await (db.select(
      db.employeeLedger,
    )..where((t) => t.reversesId.equals(ledgerId))).getSingleOrNull();
    if (done != null) throw const BusinessException('هذه الحركة محذوفة مسبقًا');
    return l;
  }

  Future<void> _reverseRow(
    SessionContext ctx,
    EmployeeLedgerData l,
    String why,
  ) async {
    final rid = newId();
    final now = clock.nowMs();
    await _ledger(
      ctx,
      id: rid,
      employeeId: l.employeeId,
      type: 'reversal',
      amount: Money(l.amount),
      at: now,
      note: why,
      reverses: l.id,
    );
    await reversePaymentsFor(ctx, db, 'employee_ledger', l.id, now);
    await audit.log(
      ctx,
      'employee_ledger_reverse',
      entityTable: 'employee_ledger',
      entityId: rid,
      details: {'reverses': l.id, 'reason': why},
    );
  }

  /// سجلات الراتب الذي منه [l]: سُجلت معًا بنفس الوقت.
  Future<List<EmployeeLedgerData>> _salaryOf(EmployeeLedgerData l) async => [
    for (final r in await _salaryRows(l.employeeId))
      if (r.createdAt == l.createdAt) r,
  ];

  /// حذف حركة بقيد عاكس (ومعها دفعتها إن وُجدت). راتب الفترة يُحذف من الأحدث
  /// حتى لا تبقى أيام بلا راتب.
  Future<void> reverseEntry(
    SessionContext ctx,
    String ledgerId, [
    String reason = _deleted,
  ]) {
    requirePermission(ctx, Permission.managePayroll);
    final why = requireText(reason, 'سبب الحذف');
    return db.transaction(() async {
      final l = await _entry(ledgerId);
      if (l.type == 'earning' && l.periodTo != null) {
        final rows = await _salaryOf(l);
        final latest = await settledThrough(l.employeeId);
        if (rows.every((r) => r.periodTo != latest)) {
          throw BusinessException(
            'احذف راتب الفترة الأحدث أولًا (حتى $latest)',
          );
        }
        for (final r in rows) {
          await _reverseRow(ctx, r, why);
        }
        return;
      }
      await _reverseRow(ctx, l, why);
    });
  }

  /// تعديل سلفة أو خصم أو مكافأة أو دفعة راتب: يعكسها ويسجل بديلها معًا.
  Future<void> editEntry(
    SessionContext ctx,
    String ledgerId, {
    required String newId,
    required Money amount,
    String? method,
    String? note,
    int? at,
  }) {
    requirePermission(ctx, Permission.managePayroll);
    _checkMethod(method);
    if (at != null) _checkTime(at);
    return db.transaction(() async {
      if (await _exists(newId)) return;
      final l = await _entry(ledgerId);
      if (l.periodTo != null) {
        throw const BusinessException('راتب الفترة يُعدّل بتغيير أيامه');
      }
      await _reverseRow(ctx, l, _edited);
      if (l.type == 'advance' || l.type == 'payment') {
        await _pay(
          ctx,
          id: newId,
          employeeId: l.employeeId,
          amount: amount,
          method: method,
          advance: l.type == 'advance',
          note: note,
          at: at ?? l.createdAt,
        );
      } else {
        await _adjust(
          ctx,
          id: newId,
          employeeId: l.employeeId,
          amount: amount,
          deduction: l.type == 'deduction',
          note: note,
          at: at ?? l.createdAt,
        );
      }
      await audit.log(
        ctx,
        'employee_entry_edit',
        entityTable: 'employee_ledger',
        entityId: newId,
        details: {'from': l.id, 'was': l.amount, 'now': amount.agorot},
      );
    });
  }

  /// تغيير أيام راتب مسجل، فيُحسب من جديد.
  Future<void> editSalary(
    SessionContext ctx,
    String ledgerId, {
    required String from,
    required String to,
  }) {
    requirePermission(ctx, Permission.managePayroll);
    return db.transaction(() async {
      final l = await _entry(ledgerId);
      if (l.periodTo == null) {
        throw const BusinessException('هذه الحركة ليست راتبًا عن أيام');
      }
      final rows = await _salaryOf(l);
      final ids = {for (final r in rows) r.id};
      final others = [
        for (final r in await _salaryRows(l.employeeId))
          if (!ids.contains(r.id)) r,
      ];
      if (to.compareTo(from) < 0) {
        throw BusinessException('نهاية الفترة قبل بدايتها ($from)');
      }
      final oldTo = rows.last.periodTo!;
      if (to != oldTo &&
          others.any((r) => r.periodFrom!.compareTo(oldTo) > 0)) {
        throw const BusinessException(
          'بعده راتب مسجل، فلا تتغير نهايته. عدّل الراتب الأحدث أو احذفه أولًا',
        );
      }
      for (final r in others) {
        if (r.periodFrom!.compareTo(to) <= 0 &&
            r.periodTo!.compareTo(from) >= 0) {
          throw BusinessException(
            'هذه الأيام ضمن راتب آخر مسجل (${r.periodFrom} إلى ${r.periodTo})',
          );
        }
      }
      final ts = await terms(l.employeeId);
      final sh = await shifts(l.employeeId);
      final today = todayLocal();
      if (to.compareTo(today) > 0 && to != oldTo) {
        final end = payDues(ts, sh, from, today).runningEnd;
        if (end == null || to.compareTo(end) > 0) {
          throw const BusinessException('لا يُحسب راتب أيام لم تأتِ بعد');
        }
      }
      final segments = paySegments(ts, sh, from, to);
      if (!sumSegments(segments).isPositive) {
        throw const BusinessException('لا يوجد مستحق في هذه الفترة');
      }
      for (final r in rows) {
        await _reverseRow(ctx, r, _edited);
      }
      await _insertSegments(ctx, l.employeeId, segments, l.createdAt);
      await audit.log(
        ctx,
        'employee_entry_edit',
        entityTable: 'employee_ledger',
        entityId: l.id,
        details: {
          'from': '${rows.first.periodFrom}..$oldTo',
          'to': '$from..$to',
          'now': sumSegments(segments).agorot,
        },
      );
    });
  }

  // ------------------------------------------------------ الرصيد والحركات

  /// المسجل في حسابه = رواتب ومكافآت − سلف − خصم − مصروف. المحذوف لا يُحسب.
  Future<Money> balance(String employeeId) async {
    final r = await db
        .customSelect(
          "SELECT COALESCE(SUM(CASE l.type WHEN 'earning' THEN l.amount "
          'ELSE -l.amount END), 0) AS b FROM employee_ledger l '
          'WHERE l.employee_id = ? AND $_live',
          variables: [Variable.withString(employeeId)],
        )
        .getSingle();
    return Money(r.read<int>('b'));
  }

  Future<(List<PayEntry>, List<PayEntry>)> _entries(String employeeId) async {
    final rows = await db
        .customSelect(
          'SELECT l.*, ${userNameSql('l.created_by')} AS by_name, '
          '(SELECT method FROM payments p WHERE p.id = l.payment_id) AS method, '
          "(SELECT COALESCE(r.note, '') FROM employee_ledger r "
          'WHERE r.reverses_id = l.id) AS gone '
          'FROM employee_ledger l '
          'WHERE l.employee_id = ? AND l.reverses_id IS NULL '
          "ORDER BY l.created_at, l.type <> 'earning', l.period_from, l.rowid",
          variables: [Variable.withString(employeeId)],
        )
        .get();
    final entries = <PayEntry>[];
    final removed = <PayEntry>[];
    var bal = const Money.zero();
    for (final r in rows) {
      final l = db.employeeLedger.map(r.data);
      final gone = r.readNullable<String>('gone');
      final amount = Money(l.amount);
      if (gone == null) bal = l.type == 'earning' ? bal + amount : bal - amount;
      final list = gone == null ? entries : removed;
      final last = list.lastOrNull;
      final edited = gone == _edited || gone == _recalculated;
      final join =
          l.periodTo != null &&
          last != null &&
          last.isSalary &&
          last.at == l.createdAt &&
          last.edited == edited;
      if (join) list.removeLast();
      list.add(
        PayEntry(
          rows: [if (join) ...last.rows, l],
          balance: bal,
          method: r.readNullable<String>('method'),
          byName: r.readNullable<String>('by_name'),
          edited: edited,
        ),
      );
    }
    return (entries, removed.reversed.toList());
  }
}
