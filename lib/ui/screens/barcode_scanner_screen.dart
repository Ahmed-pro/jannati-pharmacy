import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../core/sfx.dart';
import '../theme.dart';

/// يفتح الكاميرا ويعيد أول باركود يُقرأ، أو null عند الرجوع.
Future<String?> scanBarcode(BuildContext context, {String? title}) {
  return Navigator.of(context).push<String>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => BarcodeScannerScreen(title: title ?? 'امسح الباركود'),
    ),
  );
}

class BarcodeScannerScreen extends StatefulWidget {
  const BarcodeScannerScreen({super.key, required this.title});
  final String title;

  @override
  State<BarcodeScannerScreen> createState() => _BarcodeScannerScreenState();
}

class _BarcodeScannerScreenState extends State<BarcodeScannerScreen> {
  final _controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.noDuplicates,
    formats: const [
      BarcodeFormat.ean13,
      BarcodeFormat.ean8,
      BarcodeFormat.upcA,
      BarcodeFormat.upcE,
      BarcodeFormat.code128,
      BarcodeFormat.code39,
      BarcodeFormat.code93,
      BarcodeFormat.itf2of5,
      BarcodeFormat.codabar,
      BarcodeFormat.dataMatrix,
      BarcodeFormat.qrCode,
    ],
  );
  bool _done = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_done) return;
    for (final b in capture.barcodes) {
      final v = normalizeScannedCode(b.rawValue);
      if (v == null) continue;
      _done = true;
      Sounds.instance.play(Sfx.scan);
      Navigator.of(context).pop(v);
      return;
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: Colors.black,
        extendBodyBehindAppBar: true,
        appBar: AppBar(
          title: Text(
            widget.title,
            style: context.texts.titleLarge?.copyWith(color: Colors.white),
          ),
          backgroundColor: Colors.transparent,
          foregroundColor: Colors.white,
          iconTheme: const IconThemeData(color: Colors.white),
          actionsIconTheme: const IconThemeData(color: Colors.white),
          shape: const Border(),
          actions: [
            ValueListenableBuilder<MobileScannerState>(
              valueListenable: _controller,
              builder: (_, st, _) {
                final on = st.torchState == TorchState.on;
                return IconButton(
                  tooltip: on ? 'إطفاء الضوء' : 'تشغيل الضوء',
                  icon: Icon(on ? Icons.flash_on : Icons.flash_off),
                  onPressed: _controller.toggleTorch,
                );
              },
            ),
            const SizedBox(width: 8),
          ],
        ),
        body: LayoutBuilder(
          builder: (context, box) {
            final w = (box.maxWidth - 48).clamp(0.0, 420.0);
            final frame = Rect.fromCenter(
              center: Offset(box.maxWidth / 2, box.maxHeight * 0.42),
              width: w,
              height: w * 0.58,
            );
            return Stack(
              children: [
                Positioned.fill(
                  child: MobileScanner(
                    controller: _controller,
                    onDetect: _onDetect,
                    errorBuilder: (context, error) => _CameraError(
                      denied:
                          error.errorCode ==
                          MobileScannerErrorCode.permissionDenied,
                    ),
                  ),
                ),
                Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(painter: _FramePainter(frame)),
                  ),
                ),
                Positioned(
                  left: 24,
                  right: 24,
                  top: frame.bottom + 20,
                  child: Text(
                    'ضع باركود العلبة داخل الإطار',
                    textAlign: TextAlign.center,
                    style: context.texts.bodyLarge?.copyWith(
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// تعتيم ما حول الإطار، وزوايا الإطار واضحة.
class _FramePainter extends CustomPainter {
  const _FramePainter(this.frame);
  final Rect frame;

  @override
  void paint(Canvas canvas, Size size) {
    const radius = Radius.circular(28);
    final hole = RRect.fromRectAndRadius(frame, radius);
    canvas.drawPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(Offset.zero & size)
        ..addRRect(hole),
      Paint()..color = Colors.black.withValues(alpha: 0.55),
    );
    // الزوايا فقط: نقطع منتصف كل ضلع.
    final arm = frame.height * 0.3;
    canvas
      ..save()
      ..clipPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(Offset.zero & size)
          ..addRect(
            Rect.fromLTRB(
              frame.left + arm,
              frame.top - 8,
              frame.right - arm,
              frame.bottom + 8,
            ),
          )
          ..addRect(
            Rect.fromLTRB(
              frame.left - 8,
              frame.top + arm,
              frame.left + arm,
              frame.bottom - arm,
            ),
          )
          ..addRect(
            Rect.fromLTRB(
              frame.right - arm,
              frame.top + arm,
              frame.right + 8,
              frame.bottom - arm,
            ),
          ),
      )
      ..drawRRect(
        hole,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 5
          ..color = Colors.white,
      )
      ..restore();
  }

  @override
  bool shouldRepaint(_FramePainter old) => old.frame != frame;
}

class _CameraError extends StatelessWidget {
  const _CameraError({required this.denied});
  final bool denied;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Colors.black,
    child: Align(
      alignment: const Alignment(0, 0.55),
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Text(
          denied
              ? 'البرنامج ممنوع من الكاميرا. اسمح له من إعدادات الجوال، أو '
                    'ارجع واكتب رقم الباركود في البحث.'
              : 'تعذر فتح الكاميرا. ارجع واكتب رقم الباركود في البحث.',
          textAlign: TextAlign.center,
          style: context.texts.bodyLarge?.copyWith(color: Colors.white),
        ),
      ),
    ),
  );
}

/// تنظيف القيمة المقروءة: إزالة المسافات وأحرف التحكم. null إن كانت فارغة.
String? normalizeScannedCode(String? raw) {
  if (raw == null) return null;
  final v = raw.replaceAll(RegExp(r'[\x00-\x1F\x7F]'), '').trim();
  return v.isEmpty ? null : v;
}
