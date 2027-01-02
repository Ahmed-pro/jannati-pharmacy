import 'package:material_ui/material_ui.dart';

import '../../core/demo_build.dart';

/// اسم البرنامج، في شاشاته وتحت أيقونته.
const brandName = 'تطبيق جنتي';

/// اسم الصيدلية على الفاتورة والتقارير، حتى يُكتب غيره في الإعدادات.
const defaultPharmacyName = isDemoBuild ? 'صيدليتي' : 'صيدلية جنتي';

/// رقم النسخة الظاهر تحت اسم المبرمج، كما في pubspec.yaml (يطابقه اختبار).
const appVersion = '2.3.0';

/// الشعار كاملًا بألوانه، على التقارير المطبوعة.
const brandLogoAsset = 'assets/brand/janaty_logo.png';

/// شعار «جنتي» صغيرًا، وللوضع الليلي نسخة بألوان أفتح. صوره من
/// tool/brand_assets.py.
class BrandLogo extends StatelessWidget {
  /// الكلمة وحدها، لرأس الرئيسية.
  const BrandLogo.word({super.key, required this.width, this.onDark = false})
    : _file = 'word';

  /// الشعار كاملًا مع JANATY، لصفحات ما قبل الدخول.
  const BrandLogo.full({super.key, required this.width})
    : _file = 'logo',
      onDark = false;

  final double width;
  final String _file;

  /// فوق سطح غامق ولو كان الوضع فاتحًا.
  final bool onDark;

  @override
  Widget build(BuildContext context) {
    final dark = onDark || Theme.of(context).brightness == Brightness.dark;
    return Image.asset(
      'assets/brand/janaty_$_file${dark ? '_dark' : ''}.png',
      width: width,
      height: width * 564 / 1657,
      filterQuality: FilterQuality.medium,
      semanticLabel: brandName,
    );
  }
}

/// توقيع المطوّر بخط صغير.
class DeveloperCredit extends StatelessWidget {
  const DeveloperCredit({super.key});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Text.rich(
        TextSpan(
          text: 'تصميم وبرمجة: ',
          children: [
            TextSpan(
              text: 'Ahmed Pro',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                color: t.colorScheme.primary,
              ),
            ),
            const TextSpan(text: '\nالنسخة $appVersion'),
          ],
        ),
        textAlign: TextAlign.center,
        style: t.textTheme.bodySmall?.copyWith(
          color: t.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}
