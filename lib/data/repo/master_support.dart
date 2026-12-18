import '../../core/errors.dart';

/// تنظيف نص اختياري: فارغ ⇒ null.
String? clean(String? s) {
  final t = s?.trim();
  return (t == null || t.isEmpty) ? null : t;
}

String requireText(String? s, String field) {
  final t = clean(s);
  if (t == null) throw BusinessException('$field مطلوب');
  return t;
}

/// يُرمى عند محاولة حفظ تعديل على نسخة قديمة من السجل (عدّله شخص آخر).
const staleEdit = BusinessException(
  'تم تعديل هذه البيانات من مكان آخر. أعد فتحها وحاول مجددًا',
);
