import 'package:drift/isolate.dart' show DriftRemoteException;
import 'package:drift/native.dart' show SqliteException;

/// خطأ في قواعد العمل، برسالة عربية جاهزة للعرض.
class BusinessException implements Exception {
  const BusinessException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// يحوّل أي خطأ إلى رسالة عربية مفهومة للمستخدم.
String userMessage(Object error) {
  if (error is BusinessException) return error.message;
  if (error is String) return error;
  if (error is DriftRemoteException) return userMessage(error.remoteCause);
  if (error is SqliteException) return _sqliteMessage(error.message);
  return 'حدث خطأ غير متوقع: $error';
}

String _sqliteMessage(String m) {
  if (m.contains('INSUFFICIENT_STOCK')) {
    return 'الكمية المتوفرة غير كافية لإتمام العملية';
  }
  if (m.contains('EXPIRED_BATCH')) return 'لا يمكن بيع دواء منتهي الصلاحية';
  if (m.contains('IMMUTABLE_RECORD')) {
    return 'لا يمكن تعديل أو حذف سجل مالي أو مخزني. استخدم زر الإلغاء أو الحذف';
  }
  if (m.contains('ARCHIVE_INSTEAD_OF_DELETE')) {
    return 'لا يمكن الحذف، ويمكن الإخفاء بدلًا منه';
  }
  if (m.contains('REV_MUST_INCREMENT')) {
    return 'تم تعديل هذه البيانات من مكان آخر. أعد فتح الشاشة وحاول مجددًا';
  }
  if (m.contains('REVERSAL_MISMATCH')) return 'الحذف لا يطابق الحركة الأصلية';
  if (m.contains('BARCODE_TAKEN') ||
      (m.contains('UNIQUE') && m.contains('barcode'))) {
    return 'هذا الباركود مستخدم لدواء آخر';
  }
  if (m.contains('UNIQUE') && m.contains('voids')) {
    return 'هذه الفاتورة ملغاة مسبقًا';
  }
  if (m.contains('UNIQUE') && m.contains('reverses_id')) {
    return 'هذا السجل محذوف مسبقًا';
  }
  if (m.contains('FOREIGN KEY')) return 'البيانات مرتبطة بسجل غير موجود';
  if (m.contains('CHECK')) return 'البيانات المدخلة غير صالحة';
  return 'خطأ في قاعدة البيانات: $m';
}
