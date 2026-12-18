/// تحويل صورة الفاتورة إلى أوامر ESC/POS للطابعات الحرارية.
///
/// أغلب الطابعات الحرارية لا تدعم الحروف العربية كنص، لذلك نرسم الفاتورة
/// صورةً ونرسلها كنقاط (raster) بالأمر GS v 0، وهو مدعوم في كل طابعات
/// ESC/POS تقريبًا.
library;

import 'dart:typed_data';

/// عدد النقاط في السطر حسب عرض الورق (203 نقطة/إنش).
int dotsForPaper(int paperMm) => paperMm >= 80 ? 576 : 384;

/// العرض القابل للطباعة بالملم.
double printableMmForPaper(int paperMm) => paperMm >= 80 ? 72 : 48;

/// صورة أحادية اللون: كل بت نقطة (1 = أسود)، صفوف متتالية.
class MonoImage {
  MonoImage(this.width, this.height, this.bits)
    : assert(bits.length == ((width + 7) ~/ 8) * height);
  final int width;
  final int height;
  final Uint8List bits;
  int get bytesPerRow => (width + 7) ~/ 8;

  bool isBlack(int x, int y) =>
      (bits[y * bytesPerRow + (x >> 3)] & (0x80 >> (x & 7))) != 0;
}

/// يحوّل صورة RGBA إلى أبيض وأسود، ويقص العرض إلى [maxWidth] نقطة
/// والأسطر البيضاء في النهاية (توفير ورق).
MonoImage toMono(
  Uint8List rgba,
  int width,
  int height, {
  required int maxWidth,
  int threshold = 160,
}) {
  if (rgba.length < width * height * 4) {
    throw ArgumentError('حجم الصورة لا يطابق أبعادها');
  }
  final w = width < maxWidth ? width : maxWidth;
  final bpr = (w + 7) ~/ 8;
  final out = Uint8List(bpr * height);
  var lastInk = -1;
  for (var y = 0; y < height; y++) {
    var rowInk = false;
    for (var x = 0; x < w; x++) {
      final i = (y * width + x) * 4;
      final a = rgba[i + 3];
      // الشفاف = ورق أبيض. الإضاءة بأوزان صحيحة (بدون double).
      final lum =
          (rgba[i] * 299 + rgba[i + 1] * 587 + rgba[i + 2] * 114) ~/ 1000;
      final ink = a >= 128 && lum < threshold;
      if (ink) {
        out[y * bpr + (x >> 3)] |= 0x80 >> (x & 7);
        rowInk = true;
      }
    }
    if (rowInk) lastInk = y;
  }
  final h = lastInk + 1;
  return MonoImage(w, h, Uint8List.sublistView(out, 0, bpr * h));
}

/// أوامر طباعة الصورة كاملة: تهيئة، الصورة على دفعات، تقديم الورق، القص.
Uint8List escPosRaster(
  MonoImage img, {
  int bandRows = 128,
  int feedLines = 4,
  bool cut = true,
}) {
  final b = BytesBuilder(copy: false);
  b.add(const [0x1B, 0x40]); // ESC @ تهيئة
  final bpr = img.bytesPerRow;
  for (var y = 0; y < img.height; y += bandRows) {
    final rows = (img.height - y) < bandRows ? img.height - y : bandRows;
    b.add([
      0x1D, 0x76, 0x30, 0x00, // GS v 0, وضع عادي
      bpr & 0xFF, bpr >> 8,
      rows & 0xFF, rows >> 8,
    ]);
    b.add(Uint8List.sublistView(img.bits, y * bpr, (y + rows) * bpr));
  }
  b.add([0x1B, 0x64, feedLines]); // ESC d n تقديم الورق
  if (cut) {
    // GS V B قص جزئي (تتجاهله الطابعات بدون قاطع).
    b.add(const [0x1D, 0x56, 0x42, 0x00]);
  }
  return b.toBytes();
}
