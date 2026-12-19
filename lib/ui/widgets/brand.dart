import 'package:material_ui/material_ui.dart';

/// اسم الصيدلية الظاهر في التطبيق.
const brandShort = 'جنتي';
const brandName = 'صيدلية جنتي';

const _teal = Color(0xFF0F766E);
const _mint = Color(0xFF34B39A);

/// شعار «جنتي»: مربع بزوايا دائرية بتدرج أخضر، والاسم بخط عريض
/// مع رمز صليب طبي صغير.
class BrandLogo extends StatelessWidget {
  const BrandLogo({super.key, this.size = 96});
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.26),
        gradient: const LinearGradient(
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
          colors: [_mint, _teal],
        ),
        boxShadow: [
          BoxShadow(
            color: _teal.withValues(alpha: 0.25),
            blurRadius: size * 0.12,
            offset: Offset(0, size * 0.05),
          ),
        ],
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned(
            top: size * 0.12,
            left: size * 0.14,
            child: Icon(
              Icons.add_rounded,
              size: size * 0.22,
              color: Colors.white.withValues(alpha: 0.85),
            ),
          ),
          Padding(
            padding: EdgeInsets.only(top: size * 0.1),
            child: Text(
              brandShort,
              textDirection: TextDirection.rtl,
              style: TextStyle(
                fontFamily: 'Tajawal',
                fontWeight: FontWeight.w700,
                fontSize: size * 0.36,
                height: 1,
                color: Colors.white,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// الشعار مع اسم الصيدلية تحته.
class BrandHeader extends StatelessWidget {
  const BrandHeader({super.key, this.size = 88, this.subtitle});
  final double size;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        BrandLogo(size: size),
        const SizedBox(height: 12),
        Text(
          brandName,
          textAlign: TextAlign.center,
          style: t.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.bold,
            color: t.brightness == Brightness.dark
                ? t.colorScheme.primary
                : _teal,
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
