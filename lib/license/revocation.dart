/// مصدر قائمة الأجهزة الموقوفة. null = لم يُعرف (لا شبكة أو خطأ): لا يغيّر شيئًا.
abstract class RevocationSource {
  Future<bool?> isRevoked(String deviceCode);
}
