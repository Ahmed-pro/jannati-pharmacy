import 'package:material_ui/material_ui.dart';

import '../../core/demo_build.dart';
import '../theme.dart';

/// اسم البرنامج، في شاشاته وتحت أيقونته.
const brandName = 'تطبيق جنتي';

/// اسم الصيدلية على الفاتورة والتقارير، حتى يُكتب غيره في الإعدادات.
const defaultPharmacyName = isDemoBuild ? 'صيدليتي' : 'صيدلية جنتي';

/// رقم النسخة الظاهر تحت اسم المبرمج، كما في pubspec.yaml (يطابقه اختبار).
const appVersion = '2.2.1';

/// الشعار كاملًا بألوانه، على التقارير المطبوعة.
const brandLogoAsset = 'assets/brand/janaty_logo.png';

/// «تطبيق جنتي»: كلمة «تطبيق» بخط قريب من الشعار، ثم الشعار نفسه.
/// للوضع الليلي نسخة منه بألوان أفتح. كل صوره من tool/brand_assets.py.
class BrandName extends StatelessWidget {
  /// سطر واحد، لرأس الرئيسية.
  const BrandName.line({super.key}) : _cover = false;

  /// الشعار كاملًا مع JANATY، لصفحات ما قبل الدخول.
  const BrandName.cover({super.key}) : _cover = true;

  final bool _cover;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final width = _cover ? 236.0 : 102.0;
    final children = [
      Text(
        'تطبيق',
        // جزء من الشعار، فلا يكبر وحده.
        textScaler: TextScaler.noScaling,
        style: TextStyle(
          fontFamily: 'Janaty',
          fontSize: _cover ? 27 : 25,
          height: 1.2,
          color: dark ? const Color(0xFF7CC4EE) : brandNavy,
        ),
      ),
      SizedBox.square(dimension: _cover ? 3 : 7),
      Image.asset(
        'assets/brand/janaty_${_cover ? 'logo' : 'word'}${dark ? '_dark' : ''}.png',
        width: width,
        height: width * 564 / 1657,
        filterQuality: FilterQuality.medium,
      ),
    ];
    return Semantics(
      label: brandName,
      excludeSemantics: true,
      child: _cover
          ? Column(mainAxisSize: MainAxisSize.min, children: children)
          : Row(mainAxisSize: MainAxisSize.min, children: children),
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
