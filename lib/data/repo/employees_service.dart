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
import 'audit.dart';
import 'cashbox_service.dart';
import 'master_support.dart';
import 'purchases_service.dart' show reversePaymentsFor;
import 'statement.dart';
import 'user_names.dart';

const payTypeLabels = {
  'daily': 'يومي',
  'weekly': 'أسبوعي',
  'monthly': 'شهري',
  'hourly': 'بالساعة',
};

const payTypeUnit = {
  'daily': 'لليوم',
  'weekly': 'للأسبوع',
  'monthly': 'للشهر',
  'hourly': 'للساعة',
};

const ledgerTypeLabels = {
  'earning': 'استحقاق',
  'advance': 'سلفة',
  'deduction': 'خصم',
  'payment': 'دفعة راتب',
  'reversal': 'عكس',
};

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
    required this.payType,
    required this.rate,
    required this.balance,
    required this.onShift,
  });
  final Employee employee;
  final String? payType;
  final Money rate;

  /// المستحق للموظف (سالب = عليه للصيدلية، مثل سلفة أكبر من المستحق).
  final Money balance;
  final bool onShift;
}

/// دوام واحد: حضور مع انصراف (أو مفتوح).
class Shift {
  const Shift({required this.checkIn, this.checkOut});
  final AttendanceEvent checkIn;
  final AttendanceEvent? checkOut;

  bool get open => checkOut == null;
  String get day => localDateOf(checkIn.at);
  int get minutes =>
      checkOut == null ? 0 : (checkOut!.at - checkIn.at) ~/ 60000;
}

/// جزء من فترة الاحتساب تسري عليه طريقة أجر واحدة.
class SettlementSegment {
  const SettlementSegment({
    required this.term,
    required this.from,
    required this.to,
    required this.amount,
    required this.description,
  });
  final EmployeePayTerm term;
  final String from;
  final String to;
  final Money amount;
  final String description;
}

class SettlementPreview {
  const SettlementPreview({
    required this.from,
    required this.to,
    required this.segments,
  });
  final String from;
  final String to;
  final List<SettlementSegment> segments;
  Money get total => segments.fold(const Money.zero(), (a, s) => a + s.amount);
}

/// تقريب نصف للأعلى لقسمة موجبة.
int _divRound(int a, int b) => (a * 2 + b) ~/ (b * 2);

/// الموظفون والرواتب.
///
/// - طريقة الأجر سجلات بتاريخ سريان؛ التغيير سجل جديد يسري من تاريخه،
///   والقديم يبقى كما هو ويُطبق على فتراته فقط.
/// - الاحتساب يقسم الفترة حسب الطريقة السارية في كل جزء.
/// - الفترة المحتسبة مقفلة: لا يُضاف إليها حضور ولا تُغيّر طريقة أجرها
///   إلا بعكس آخر احتساب.
/// - كل سلفة/خصم/دفعة قيد مستقل، والصرف النقدي يدخل الصندوق.
class EmployeesService {
  EmployeesService(this.db, {this.clock = const Clock()})
    : audit = AuditLogger(db, clock: clock);

  final AppDatabase db;
  final Clock clock;
  final AuditLogger audit;

  // ---------------------------------------------------------------- الموظف

  Future<String> create(
    SessionContext ctx,
    EmployeeInput input, {
    required String payType,
    required Money rate,
  }) async {
    requirePermission(ctx, Permission.managePayroll);
    final name = requireText(input.name, 'اسم الموظف');
    final hire = parseFullDate(input.hireDate);
    if (hire == null) throw const BusinessException('تاريخ التوظيف غير صحيح');
    _checkTerms(payType, rate);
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
      await _insertTerm(ctx, id, payType, rate, hire, now);
      await audit.log(
        ctx,
        'employee_create',
        entityTable: 'employees',
        entityId: id,
        details: {'name': name, 'pay_type': payType, 'rate': rate.agorot},
      );
    });
    return id;
  }

  /// تعديل الاسم والهاتف، وتاريخ التوظيف فقط قبل أول احتساب.
  Future<void> update(
    SessionContext ctx,
    String id,
    int expectedRev,
    EmployeeInput input,
  ) async {
    requirePermission(ctx, Permission.managePayroll);
    final name = requireText(input.name, 'اسم الموظف');
    final hire = parseFullDate(input.hireDate);
    if (hire == null) throw const BusinessException('تاريخ التوظيف غير صحيح');
    await db.transaction(() async {
      final e = await get(id);
      if (hire != e.hireDate && await settledThrough(id) != null) {
        throw const BusinessException(
          'لا يمكن تغيير تاريخ التوظيف بعد احتساب مستحقات',
        );
      }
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
    });
  }

  Future<void> setArchived(
    SessionContext ctx,
    String id,
    int expectedRev,
    bool archived,
  ) async {
    requirePermission(ctx, Permission.managePayroll);
    if (archived && !(await balance(id)).isZero) {
      throw const BusinessException(
        'لا يمكن أرشفة موظف حسابه غير صفري. سوِّ الحساب أولًا',
      );
    }
    await _write(
      ctx,
      id,
      expectedRev,
      EmployeesCompanion(archived: Value(archived)),
      archived ? 'employee_archive' : 'employee_unarchive',
    );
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

  Stream<Employee> watchOne(String id) =>
      (db.select(db.employees)..where((t) => t.id.equals(id))).watchSingle();

  Stream<List<EmployeeSummary>> watchAll({bool includeArchived = false}) {
    final today = todayLocal();
    return db
        .customSelect(
          'SELECT e.*, '
          '(SELECT pay_type FROM employee_pay_terms t WHERE t.employee_id = e.id '
          ' AND t.effective_from <= ?1 ORDER BY t.effective_from DESC LIMIT 1) AS pay_type, '
          '(SELECT rate FROM employee_pay_terms t WHERE t.employee_id = e.id '
          ' AND t.effective_from <= ?1 ORDER BY t.effective_from DESC LIMIT 1) AS rate, '
          '($_balanceSql) AS balance, '
          '($_onShiftSql) AS on_shift '
          'FROM employees e WHERE (?2 OR e.archived = 0) ORDER BY e.archived, e.name',
          variables: [
            Variable.withString(today),
            Variable.withBool(includeArchived),
          ],
          readsFrom: {
            db.employees,
            db.employeePayTerms,
            db.employeeLedger,
            db.attendanceEvents,
          },
        )
        .watch()
        .map(
          (rows) => [
            for (final r in rows)
              EmployeeSummary(
                employee: db.employees.map(r.data),
                payType: r.readNullable<String>('pay_type'),
                rate: Money(r.readNullable<int>('rate') ?? 0),
                balance: Money(r.read<int>('balance')),
                onShift: r.read<bool>('on_shift'),
              ),
          ],
        );
  }

  // ---------------------------------------------------------- طريقة الأجر

  void _checkTerms(String payType, Money rate) {
    if (!payTypeLabels.containsKey(payType)) {
      throw const BusinessException('اختر طريقة احتساب الأجر');
    }
    if (!rate.isPositive) throw const BusinessException('أدخل قيمة الأجر');
  }

  Future<String> _insertTerm(
    SessionContext ctx,
    String employeeId,
    String payType,
    Money rate,
    String from,
    int now,
  ) async {
    final id = newId();
    await db
        .into(db.employeePayTerms)
        .insert(
          EmployeePayTermsCompanion.insert(
            id: id,
            createdAt: now,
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

  Future<List<EmployeePayTerm>> terms(String employeeId) =>
      (db.select(db.employeePayTerms)
            ..where((t) => t.employeeId.equals(employeeId))
            ..orderBy([(t) => OrderingTerm.asc(t.effectiveFrom)]))
          .get();

  Stream<List<EmployeePayTerm>> watchTerms(String employeeId) =>
      (db.select(db.employeePayTerms)
            ..where((t) => t.employeeId.equals(employeeId))
            ..orderBy([(t) => OrderingTerm.desc(t.effectiveFrom)]))
          .watch();

  /// تغيير طريقة الأجر أو قيمته من تاريخ معيّن. السجلات السابقة لا تتغير.
  Future<String> changePayTerms(
    SessionContext ctx, {
    required String employeeId,
    required String payType,
    required Money rate,
    required String effectiveFrom,
  }) async {
    requirePermission(ctx, Permission.managePayroll);
    _checkTerms(payType, rate);
    final from = parseFullDate(effectiveFrom);
    if (from == null) throw const BusinessException('تاريخ السريان غير صحيح');
    return db.transaction(() async {
      final e = await get(employeeId);
      if (from.compareTo(e.hireDate) < 0) {
        throw const BusinessException('تاريخ السريان قبل تاريخ التوظيف');
      }
      final settled = await settledThrough(employeeId);
      if (settled != null && from.compareTo(settled) <= 0) {
        throw BusinessException(
          'الفترة حتى $settled محتسبة. الطريقة الجديدة تسري من ${addDays(settled, 1)} أو بعده',
        );
      }
      final all = await terms(employeeId);
      if (all.any((t) => t.effectiveFrom == from)) {
        throw const BusinessException('يوجد تغيير أجر بنفس تاريخ السريان');
      }
      final id = await _insertTerm(
        ctx,
        employeeId,
        payType,
        rate,
        from,
        clock.nowMs(),
      );
      await audit.log(
        ctx,
        'employee_pay_terms',
        entityTable: 'employee_pay_terms',
        entityId: id,
        details: {'pay_type': payType, 'rate': rate.agorot, 'from': from},
      );
      return id;
    });
  }

  // ------------------------------------------------------------- الحضور

  /// الأحداث الفعالة (غير المعكوسة وغير العاكسة) مرتبة زمنيًا ومقسمة لدوامات.
  Future<List<Shift>> shifts(String employeeId) async {
    final rows = await db
        .customSelect(
          'SELECT a.* FROM attendance_events a WHERE a.employee_id = ? '
          'AND a.reverses_id IS NULL '
          'AND NOT EXISTS (SELECT 1 FROM attendance_events r WHERE r.reverses_id = a.id) '
          'ORDER BY a.at, a.kind',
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

  Stream<List<Shift>> watchShifts(String employeeId) async* {
    yield await shifts(employeeId);
    await for (final _ in db.tableUpdates(
      TableUpdateQuery.onTable(db.attendanceEvents),
    )) {
      yield await shifts(employeeId);
    }
  }

  Future<Shift?> openShift(String employeeId) async {
    final all = await shifts(employeeId);
    return all.isNotEmpty && all.last.open ? all.last : null;
  }

  Future<void> _ensureOpenPeriod(String employeeId, String day) async {
    final settled = await settledThrough(employeeId);
    if (settled != null && day.compareTo(settled) <= 0) {
      throw BusinessException(
        'الفترة حتى $settled محتسبة ومقفلة. لتعديل الحضور فيها اعكس آخر احتساب أولًا',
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
      if (e.archived) throw const BusinessException('الموظف مؤرشف');
      if (await openShift(employeeId) != null) {
        throw const BusinessException(
          'الموظف مسجّل حضوره مسبقًا. سجّل الانصراف أولًا',
        );
      }
      if (t > clock.nowMs() + 60000) {
        throw const BusinessException('لا يمكن تسجيل حضور في المستقبل');
      }
      await _ensureOpenPeriod(employeeId, localDateOf(t));
      final all = await shifts(employeeId);
      if (all.isNotEmpty && all.last.checkOut!.at > t) {
        throw const BusinessException('وقت الحضور قبل آخر انصراف مسجل');
      }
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
        throw const BusinessException(
          'مدة الدوام أكثر من 24 ساعة. اعكس الحضور وسجّل الدوام يدويًا',
        );
      }
      await _ensureOpenPeriod(employeeId, open.day);
      final id = await _insertEvent(ctx, employeeId, 'check_out', t);
      await audit.log(
        ctx,
        'check_out',
        entityTable: 'attendance_events',
        entityId: id,
      );
      return id;
    });
  }

  /// تسجيل دوام سابق (نسي الموظف التسجيل).
  Future<void> addManualShift(
    SessionContext ctx,
    String employeeId, {
    required int start,
    required int end,
  }) {
    requirePermission(ctx, Permission.manageAttendance);
    return db.transaction(() async {
      if (end <= start) {
        throw const BusinessException(
          'وقت الانصراف يجب أن يكون بعد وقت الحضور',
        );
      }
      if ((end - start) ~/ 60000 > maxShiftMinutes) {
        throw const BusinessException('مدة الدوام أكثر من 24 ساعة');
      }
      if (end > clock.nowMs() + 60000) {
        throw const BusinessException('لا يمكن تسجيل دوام في المستقبل');
      }
      final e = await get(employeeId);
      if (localDateOf(start).compareTo(e.hireDate) < 0) {
        throw const BusinessException('تاريخ الدوام قبل تاريخ التوظيف');
      }
      await _ensureOpenPeriod(employeeId, localDateOf(start));
      for (final s in await shifts(employeeId)) {
        final sEnd = s.checkOut?.at ?? clock.nowMs();
        if (start < sEnd && end > s.checkIn.at) {
          throw const BusinessException('هذا الدوام يتداخل مع دوام مسجل');
        }
      }
      final inId = await _insertEvent(ctx, employeeId, 'check_in', start);
      await _insertEvent(ctx, employeeId, 'check_out', end);
      await audit.log(
        ctx,
        'manual_shift',
        entityTable: 'attendance_events',
        entityId: inId,
        details: {'start': start, 'end': end},
      );
    });
  }

  /// عكس دوام خاطئ (حضوره وانصرافه) بأحداث عاكسة؛ الأصل يبقى.
  Future<void> reverseShift(
    SessionContext ctx,
    String employeeId,
    String checkInId,
    String reason,
  ) {
    requirePermission(ctx, Permission.manageAttendance);
    final why = requireText(reason, 'سبب العكس');
    return db.transaction(() async {
      final s = (await shifts(employeeId))
          .where((s) => s.checkIn.id == checkInId)
          .firstOrNull;
      if (s == null) throw const BusinessException('الدوام غير موجود أو معكوس');
      await _ensureOpenPeriod(employeeId, s.day);
      await _insertEvent(
        ctx,
        employeeId,
        'check_in',
        s.checkIn.at,
        reverses: s.checkIn.id,
      );
      if (s.checkOut != null) {
        await _insertEvent(
          ctx,
          employeeId,
          'check_out',
          s.checkOut!.at,
          reverses: s.checkOut!.id,
        );
      }
      await audit.log(
        ctx,
        'shift_reverse',
        entityTable: 'attendance_events',
        entityId: checkInId,
        details: {'reason': why},
      );
    });
  }

  // ------------------------------------------------------------ الاحتساب

  /// آخر يوم محتسب (أحدث استحقاق دوري غير معكوس)، أو null.
  Future<String?> settledThrough(String employeeId) async {
    final r = await db
        .customSelect(
          'SELECT MAX(l.period_to) AS d FROM employee_ledger l '
          "WHERE l.employee_id = ? AND l.type = 'earning' AND l.period_to IS NOT NULL "
          'AND NOT EXISTS (SELECT 1 FROM employee_ledger r WHERE r.reverses_id = l.id)',
          variables: [Variable.withString(employeeId)],
        )
        .getSingle();
    return r.readNullable<String>('d');
  }

  /// معاينة الاحتساب من بعد آخر فترة محتسبة حتى [toDate].
  Future<SettlementPreview> preview(String employeeId, String toDate) async {
    final to = parseFullDate(toDate);
    if (to == null) {
      throw const BusinessException('تاريخ نهاية الفترة غير صحيح');
    }
    if (to.compareTo(todayLocal()) > 0) {
      throw const BusinessException('لا يمكن احتساب فترة لم تنتهِ بعد');
    }
    final e = await get(employeeId);
    final settled = await settledThrough(employeeId);
    final from = settled == null ? e.hireDate : addDays(settled, 1);
    if (to.compareTo(from) < 0) {
      throw BusinessException(
        settled == null
            ? 'نهاية الفترة قبل تاريخ التوظيف (${e.hireDate})'
            : 'الفترة حتى $settled محتسبة مسبقًا',
      );
    }
    final allShifts = await shifts(employeeId);
    final open = allShifts.where((s) => s.open && s.day.compareTo(to) <= 0);
    if (open.isNotEmpty) {
      throw BusinessException(
        'يوجد حضور بدون انصراف بتاريخ ${open.first.day}. سجّل الانصراف أو اعكسه أولًا',
      );
    }
    final ts = await terms(employeeId);
    if (ts.isEmpty) throw const BusinessException('لا توجد طريقة أجر للموظف');

    final segments = <SettlementSegment>[];
    for (var i = 0; i < ts.length; i++) {
      final t = ts[i];
      // أول طريقة تغطي ما قبلها أيضًا (لو عُدّل تاريخ التوظيف للخلف).
      final tFrom = i == 0 ? from : t.effectiveFrom;
      final tTo = i + 1 < ts.length ? addDays(ts[i + 1].effectiveFrom, -1) : to;
      final sFrom = tFrom.compareTo(from) > 0 ? tFrom : from;
      final sTo = tTo.compareTo(to) < 0 ? tTo : to;
      if (sFrom.compareTo(sTo) > 0) continue;
      segments.add(_segment(t, sFrom, sTo, allShifts));
    }
    return SettlementPreview(from: from, to: to, segments: segments);
  }

  SettlementSegment _segment(
    EmployeePayTerm t,
    String from,
    String to,
    List<Shift> allShifts,
  ) {
    final rate = t.rate;
    final inRange = allShifts.where(
      (s) => !s.open && s.day.compareTo(from) >= 0 && s.day.compareTo(to) <= 0,
    );
    final rateTxt = Money(rate).format();
    switch (t.payType) {
      case 'daily':
        final days = inRange.map((s) => s.day).toSet().length;
        return SettlementSegment(
          term: t,
          from: from,
          to: to,
          amount: Money(rate * days),
          description: '$days يوم × $rateTxt',
        );
      case 'hourly':
        final minutes = inRange.fold<int>(0, (a, s) => a + s.minutes);
        final h = minutes ~/ 60;
        final m = minutes % 60;
        return SettlementSegment(
          term: t,
          from: from,
          to: to,
          amount: Money(_divRound(rate * minutes, 60)),
          description: '$h ساعة${m > 0 ? ' و$m دقيقة' : ''} × $rateTxt',
        );
      case 'weekly':
        final days = daysInclusive(from, to);
        return SettlementSegment(
          term: t,
          from: from,
          to: to,
          amount: Money(_divRound(rate * days, 7)),
          description: days % 7 == 0
              ? '${days ~/ 7} أسبوع × $rateTxt'
              : '$days يوم من أسابيع × $rateTxt',
        );
      default: // monthly
        var amount = 0;
        var fullMonths = 0;
        var extraDays = 0;
        var cursor = from;
        while (cursor.compareTo(to) <= 0) {
          final mEnd = monthEnd(cursor);
          final chunkEnd = mEnd.compareTo(to) < 0 ? mEnd : to;
          final days = daysInclusive(cursor, chunkEnd);
          final monthDays = daysInclusive(monthStart(cursor), mEnd);
          if (days == monthDays) {
            amount += rate;
            fullMonths++;
          } else {
            amount += _divRound(rate * days, monthDays);
            extraDays += days;
          }
          cursor = addDays(chunkEnd, 1);
        }
        final parts = [
          if (fullMonths > 0) '$fullMonths شهر',
          if (extraDays > 0) '$extraDays يوم (نسبي)',
        ];
        return SettlementSegment(
          term: t,
          from: from,
          to: to,
          amount: Money(amount),
          description: '${parts.join(' + ')} × $rateTxt',
        );
    }
  }

  /// ترحيل الاحتساب. [expectedFrom] من المعاينة: إن تغيّر (احتساب آخر تم
  /// بين المعاينة والتأكيد) تُرفض العملية بدل احتساب الفترة مرتين.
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
          'تغيّرت الفترة المحتسبة منذ المعاينة. أعد فتح الاحتساب',
        );
      }
      if (!p.total.isPositive) {
        throw const BusinessException('لا يوجد مستحق في هذه الفترة');
      }
      final now = clock.nowMs();
      for (final s in p.segments) {
        if (!s.amount.isPositive) continue;
        await db
            .into(db.employeeLedger)
            .insert(
              EmployeeLedgerCompanion.insert(
                id: newId(),
                createdAt: now,
                createdBy: ctx.userId,
                deviceId: ctx.deviceId,
                employeeId: employeeId,
                type: 'earning',
                amount: s.amount.agorot,
                periodFrom: Value(s.from),
                periodTo: Value(s.to),
                payTermId: Value(s.term.id),
                note: Value(
                  '${payTypeLabels[s.term.payType]}: ${s.description}',
                ),
              ),
            );
      }
      await audit.log(
        ctx,
        'payroll_settle',
        entityTable: 'employees',
        entityId: employeeId,
        details: {'from': p.from, 'to': p.to, 'total': p.total.agorot},
      );
      return p;
    });
  }

  // ------------------------------------------------- السلف والخصم والصرف

  Future<bool> _exists(String id) async =>
      await (db.select(
        db.employeeLedger,
      )..where((t) => t.id.equals(id))).getSingleOrNull() !=
      null;

  Future<void> _ledger(
    SessionContext ctx, {
    required String id,
    required String employeeId,
    required String type,
    required Money amount,
    String? note,
    String? paymentId,
    String? reverses,
  }) => db
      .into(db.employeeLedger)
      .insert(
        EmployeeLedgerCompanion.insert(
          id: id,
          createdAt: clock.nowMs(),
          createdBy: ctx.userId,
          deviceId: ctx.deviceId,
          employeeId: employeeId,
          type: type,
          amount: amount.agorot,
          paymentId: Value(paymentId),
          reversesId: Value(reverses),
          note: Value(clean(note)),
        ),
      );

  Future<void> _payment(
    SessionContext ctx, {
    required String id,
    required String employeeId,
    required String ledgerId,
    required String purpose,
    required String method,
    required Money amount,
    String? note,
  }) {
    final now = clock.nowMs();
    return db
        .into(db.payments)
        .insert(
          PaymentsCompanion.insert(
            id: id,
            createdAt: now,
            createdBy: ctx.userId,
            deviceId: ctx.deviceId,
            direction: 'out',
            method: method,
            amount: amount.agorot,
            partyType: 'employee',
            partyId: Value(employeeId),
            purpose: purpose,
            sourceTable: const Value('employee_ledger'),
            sourceId: Value(ledgerId),
            confirmedAt: Value(method == 'cash' ? null : now),
            note: Value(clean(note)),
          ),
        );
  }

  /// صرف مبلغ للموظف: دفعة راتب (لا تتجاوز المستحق) أو سلفة.
  Future<String> pay(
    SessionContext ctx, {
    required String id,
    required String employeeId,
    required Money amount,
    required String method,
    bool advance = false,
    String? note,
  }) {
    requirePermission(ctx, Permission.managePayroll);
    if (!amount.isPositive) throw const BusinessException('أدخل مبلغًا صحيحًا');
    if (!paidMethods.contains(method)) {
      throw const BusinessException('اختر طريقة الدفع');
    }
    return db.transaction(() async {
      if (await _exists(id)) return id;
      if (!advance) {
        final due = await balance(employeeId);
        if (amount > due) {
          throw BusinessException(
            due.isPositive
                ? 'المبلغ أكبر من مستحق الموظف (${due.format()}). للصرف المسبق استخدم «سلفة»'
                : 'لا يوجد مستحق للموظف. احتسب المستحقات أولًا أو سجّل سلفة',
          );
        }
      }
      if (method == 'cash') await ensureCashAvailable(db, amount);
      final payId = newId();
      await _ledger(
        ctx,
        id: id,
        employeeId: employeeId,
        type: advance ? 'advance' : 'payment',
        amount: amount,
        note: note,
        paymentId: payId,
      );
      await _payment(
        ctx,
        id: payId,
        employeeId: employeeId,
        ledgerId: id,
        purpose: advance ? 'employee_advance' : 'salary',
        method: method,
        amount: amount,
        note: note,
      );
      await audit.log(
        ctx,
        advance ? 'employee_advance' : 'salary_payment',
        entityTable: 'employee_ledger',
        entityId: id,
        details: {'amount': amount.agorot, 'method': method},
      );
      return id;
    });
  }

  /// خصم (يُنقص المستحق) أو مكافأة/استحقاق إضافي (يزيده). بدون حركة نقدية.
  Future<String> adjust(
    SessionContext ctx, {
    required String id,
    required String employeeId,
    required Money amount,
    required bool deduction,
    required String note,
  }) {
    requirePermission(ctx, Permission.managePayroll);
    if (!amount.isPositive) throw const BusinessException('أدخل مبلغًا صحيحًا');
    final why = requireText(note, deduction ? 'سبب الخصم' : 'سبب المكافأة');
    return db.transaction(() async {
      if (await _exists(id)) return id;
      await _ledger(
        ctx,
        id: id,
        employeeId: employeeId,
        type: deduction ? 'deduction' : 'earning',
        amount: amount,
        note: why,
      );
      await audit.log(
        ctx,
        deduction ? 'employee_deduction' : 'employee_bonus',
        entityTable: 'employee_ledger',
        entityId: id,
        details: {'amount': amount.agorot},
      );
      return id;
    });
  }

  /// عكس قيد خاطئ بقيد عاكس (ومعه دفعته إن وُجدت). الاستحقاق الدوري
  /// يُعكس من الأحدث فقط حتى لا تبقى فجوة غير محتسبة.
  Future<void> reverseEntry(
    SessionContext ctx,
    String ledgerId,
    String reason,
  ) {
    requirePermission(ctx, Permission.managePayroll);
    final why = requireText(reason, 'سبب العكس');
    return db.transaction(() async {
      final l = await (db.select(
        db.employeeLedger,
      )..where((t) => t.id.equals(ledgerId))).getSingleOrNull();
      if (l == null || l.type == 'reversal') {
        throw const BusinessException('القيد غير موجود');
      }
      final done = await (db.select(
        db.employeeLedger,
      )..where((t) => t.reversesId.equals(ledgerId))).getSingleOrNull();
      if (done != null) throw const BusinessException('هذا القيد معكوس مسبقًا');
      if (l.type == 'earning' && l.periodTo != null) {
        final latest = await settledThrough(l.employeeId);
        if (latest != l.periodTo) {
          throw BusinessException('اعكس الاحتساب الأحدث أولًا (حتى $latest)');
        }
      }
      final rid = newId();
      await _ledger(
        ctx,
        id: rid,
        employeeId: l.employeeId,
        type: 'reversal',
        amount: Money(l.amount),
        note: 'عكس ${ledgerTypeLabels[l.type]}: $why',
        reverses: l.id,
      );
      await reversePaymentsFor(ctx, db, 'employee_ledger', l.id, clock.nowMs());
      await audit.log(
        ctx,
        'employee_ledger_reverse',
        entityTable: 'employee_ledger',
        entityId: rid,
        details: {'reverses': ledgerId, 'reason': why},
      );
    });
  }

  // ------------------------------------------------------ الرصيد والكشف

  /// المستحق = استحقاقات − سلف − خصومات − دفعات، والعكس بعكس إشارة أصله.
  static const _signSql =
      "CASE WHEN l.type = 'earning' THEN l.amount "
      "WHEN l.type IN ('advance', 'deduction', 'payment') THEN -l.amount "
      "WHEN o.type = 'earning' THEN -l.amount "
      'ELSE l.amount END';

  static const _balanceSql =
      'SELECT COALESCE(SUM($_signSql), 0) FROM employee_ledger l '
      'LEFT JOIN employee_ledger o ON o.id = l.reverses_id '
      'WHERE l.employee_id = e.id';

  static const _onShiftSql =
      "SELECT COALESCE((SELECT a.kind = 'check_in' FROM attendance_events a "
      'WHERE a.employee_id = e.id AND a.reverses_id IS NULL '
      'AND NOT EXISTS (SELECT 1 FROM attendance_events r WHERE r.reverses_id = a.id) '
      'ORDER BY a.at DESC, a.kind ASC LIMIT 1), 0)';

  Future<Money> balance(String employeeId) async {
    final r = await db
        .customSelect(
          'SELECT ($_balanceSql) AS b FROM employees e WHERE e.id = ?',
          variables: [Variable.withString(employeeId)],
        )
        .getSingle();
    return Money(r.read<int>('b'));
  }

  Stream<Money> watchBalance(String employeeId) => db
      .customSelect(
        'SELECT ($_balanceSql) AS b FROM employees e WHERE e.id = ?',
        variables: [Variable.withString(employeeId)],
        readsFrom: {db.employeeLedger, db.employees},
      )
      .watchSingle()
      .map((r) => Money(r.read<int>('b')));

  /// كشف حساب الموظف: "مدين" = يزيد المستحق له، "دائن" = ينقصه.
  Stream<List<StatementEntry>> watchStatement(String employeeId) => db
      .customSelect(
        'SELECT l.*, o.type AS orig_type, '
        '${userNameSql('l.created_by')} AS by_name, '
        'EXISTS (SELECT 1 FROM employee_ledger r WHERE r.reverses_id = l.id) AS reversed, '
        '(SELECT method FROM payments p WHERE p.id = l.payment_id) AS method '
        'FROM employee_ledger l LEFT JOIN employee_ledger o ON o.id = l.reverses_id '
        'WHERE l.employee_id = ? ORDER BY l.created_at, l.rowid',
        variables: [Variable.withString(employeeId)],
        readsFrom: {db.employeeLedger, db.payments, db.appUsers},
      )
      .watch()
      .map((rows) {
        var bal = const Money.zero();
        final out = <StatementEntry>[];
        for (final r in rows) {
          final l = db.employeeLedger.map(r.data);
          final amount = Money(l.amount);
          final orig = r.readNullable<String>('orig_type');
          final up =
              l.type == 'earning' ||
              (l.type == 'reversal' && orig != 'earning');
          bal = up ? bal + amount : bal - amount;
          final method = r.readNullable<String>('method');
          final period = l.periodFrom == null
              ? ''
              : ' (${l.periodFrom} إلى ${l.periodTo})';
          final label = l.type == 'earning' && l.periodFrom == null
              ? 'مكافأة / استحقاق إضافي'
              : ledgerTypeLabels[l.type]!;
          out.add(
            StatementEntry(
              byName: r.readNullable<String>('by_name'),
              at: l.createdAt,
              description: [
                '$label$period',
                if (method != null) paymentMethodLabels[method] ?? method,
                if (l.note != null) l.note!,
              ].join(' – '),
              debit: up ? amount : const Money.zero(),
              credit: up ? const Money.zero() : amount,
              balance: bal,
              sourceId: l.id,
              kind: l.type,
              reversible: l.type != 'reversal' && !r.read<bool>('reversed'),
            ),
          );
        }
        return out;
      });
}
