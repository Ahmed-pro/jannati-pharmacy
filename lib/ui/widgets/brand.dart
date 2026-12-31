import 'package:material_ui/material_ui.dart';

import '../../core/demo_build.dart';
import '../theme.dart';

/// اسم الصيدلية الظاهر في التطبيق.
const brandName = isDemoBuild ? 'صيدليتي' : 'صيدلية جنتي';

/// رقم النسخة الظاهر تحت اسم المبرمج، كما في pubspec.yaml (يطابقه اختبار).
const appVersion = '2.1.1';

/// رمز الشعار بلا كتابة، للأحجام الصغيرة والتقارير.
const brandEmblemAsset = 'assets/brand/jannati_emblem.png';

/// الشعار الكامل مع اسم Janati Pharmacy.
const brandLogoAsset = 'assets/brand/jannati_logo.png';

/// شعار «جنتي» على بطاقة بيضاء، ليبقى بألوانه الأصلية في الوضعين
/// الفاتح والليلي وفوق التدرج الأزرق.
class BrandLogo extends StatelessWidget {
  const BrandLogo({super.key, this.size = 96, this.full = false});
  final double size;

  /// الشعار الكامل مع الاسم، أو الرمز فقط.
  final bool full;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      padding: EdgeInsets.all(size * 0.06),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(size * (full ? 0.16 : 0.26)),
        boxShadow: [
          BoxShadow(
            color: brandNavy.withValues(alpha: 0.16),
            blurRadius: size * 0.12,
            offset: Offset(0, size * 0.04),
          ),
        ],
      ),
      child: Image.asset(
        // نسخة العرض بلا اسم صيدلية حقيقية.
        full && !isDemoBuild ? brandLogoAsset : brandEmblemAsset,
        filterQuality: FilterQuality.medium,
        semanticLabel: 'شعار $brandName',
      ),
    );
  }
}

/// الشعار الكامل مع اسم الصيدلية تحته.
class BrandHeader extends StatelessWidget {
  const BrandHeader({super.key, this.size = 168, this.subtitle});
  final double size;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        BrandLogo(size: size, full: true),
        const SizedBox(height: 16),
        Text(
          brandName,
          textAlign: TextAlign.center,
          style: t.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.bold,
            color: t.colorScheme.primary,
          ),
        ),
        if (subtitle != null) ...[
          const SizedBox(height: 4),
          Text(
            subtitle!,
            textAlign: TextAlign.center,
            style: t.textTheme.titleMedium,
          ),
        ],
      ],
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
