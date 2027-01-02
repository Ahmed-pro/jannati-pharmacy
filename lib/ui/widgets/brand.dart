import 'package:material_ui/material_ui.dart';

import '../../core/demo_build.dart';
import '../theme.dart';

/// اسم البرنامج، في شاشاته وتحت أيقونته.
const brandName = 'تطبيق جنتي';

/// اسم الصيدلية على الفاتورة والتقارير، حتى يُكتب غيره في الإعدادات.
const defaultPharmacyName = isDemoBuild ? 'صيدليتي' : 'صيدلية جنتي';

/// رقم النسخة الظاهر تحت اسم المبرمج، كما في pubspec.yaml (يطابقه اختبار).
const appVersion = '2.2.1';

/// شعار الصيدلية، على التقارير المطبوعة.
const pharmacyLogoAsset = 'assets/brand/jannati_emblem.png';

/// أيقونة البرنامج: كلمة «جنتي» ونقاطها كبسولات. مصدرها design/janati_icon.svg.
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, required this.size});
  final double size;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(size * 0.24),
    child: Image.asset(
      'assets/brand/janati_mark.png',
      width: size,
      height: size,
      filterQuality: FilterQuality.medium,
      excludeFromSemantics: true,
    ),
  );
}

/// [brandName] بخط أيقونته. ملف الخط فيه حروف هذا الاسم وحدها.
class BrandName extends StatelessWidget {
  const BrandName({super.key, required this.size});
  final double size;

  @override
  Widget build(BuildContext context) => Text(
    brandName,
    maxLines: 1,
    style: TextStyle(
      fontFamily: 'Janati',
      fontSize: size,
      height: 1.3,
      color: context.colors.primary,
    ),
  );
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
