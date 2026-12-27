import 'package:cloud_firestore/cloud_firestore.dart';

/// مصدر قائمة الأجهزة الموقوفة. null = لم يُعرف (لا شبكة أو خطأ): لا يغيّر شيئًا.
abstract class RevocationSource {
  Future<bool?> isRevoked(String deviceCode);
}

/// تقرأ مستند revoked_devices/{رقم الجهاز} من السيرفر. وجود المستند يعني
/// الإيقاف، إلا إذا كان فيه revoked: false (لرفع الإيقاف).
class FirestoreRevocationSource implements RevocationSource {
  FirestoreRevocationSource(this.firestore);

  final FirebaseFirestore firestore;

  @override
  Future<bool?> isRevoked(String deviceCode) async {
    try {
      final doc = await firestore
          .collection('revoked_devices')
          .doc(deviceCode)
          .get(const GetOptions(source: Source.server))
          .timeout(const Duration(seconds: 8));
      if (!doc.exists) return false;
      return doc.data()?['revoked'] != false;
    } catch (_) {
      return null;
    }
  }
}
