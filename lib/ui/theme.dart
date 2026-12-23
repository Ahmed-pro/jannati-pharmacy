import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';

/// ألوان الهوية مأخوذة من شعار جنتي: أزرق الصليب، وأزرق الكبسولة، وأخضر الورقة.
const brandBlue = Color(0xFF015B8D);
const brandNavy = Color(0xFF014F88);
const brandSky = Color(0xFF018CCD);
const brandGreen = Color(0xFF259E2A);

/// ألوان دلالية (نجاح، تنبيه) تتغير حسب الوضع الفاتح/الليلي.
@immutable
class AppColors extends ThemeExtension<AppColors> {
  const AppColors({
    required this.success,
    required this.successContainer,
    required this.warning,
    required this.warningContainer,
    required this.heroStart,
    required this.heroEnd,
  });

  final Color success;
  final Color successContainer;
  final Color warning;
  final Color warningContainer;
  final Color heroStart;
  final Color heroEnd;

  static const light = AppColors(
    success: Color(0xFF1B7F20),
    successContainer: Color(0xFFDDF3DE),
    warning: Color(0xFFC2410C),
    warningContainer: Color(0xFFFFEDD5),
    heroStart: brandNavy,
    heroEnd: Color(0xFF0277B5),
  );

  static const dark = AppColors(
    success: Color(0xFF7EDB82),
    successContainer: Color(0xFF17491B),
    warning: Color(0xFFFB923C),
    warningContainer: Color(0xFF4A2511),
    heroStart: Color(0xFF01406E),
    heroEnd: brandBlue,
  );

  @override
  AppColors copyWith() => this;

  @override
  AppColors lerp(AppColors? other, double t) {
    if (other == null) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return AppColors(
      success: l(success, other.success),
      successContainer: l(successContainer, other.successContainer),
      warning: l(warning, other.warning),
      warningContainer: l(warningContainer, other.warningContainer),
      heroStart: l(heroStart, other.heroStart),
      heroEnd: l(heroEnd, other.heroEnd),
    );
  }
}

extension AppColorsX on BuildContext {
  AppColors get appColors =>
      Theme.of(this).extension<AppColors>() ?? AppColors.light;
}

ThemeData buildTheme([Brightness brightness = Brightness.light]) {
  final dark = brightness == Brightness.dark;
  final base = ColorScheme.fromSeed(
    seedColor: brandBlue,
    brightness: brightness,
  );
  final scheme = dark
      ? base.copyWith(
          primary: const Color(0xFF7CC8F2),
          onPrimary: const Color(0xFF00304D),
          secondary: const Color(0xFF7EDB82),
          onSecondary: const Color(0xFF06390A),
          secondaryContainer: const Color(0xFF17491B),
          onSecondaryContainer: const Color(0xFFC8F2CA),
          surface: const Color(0xFF101922),
          surfaceContainerLowest: const Color(0xFF0A1118),
          surfaceContainerLow: const Color(0xFF15202B),
          surfaceContainer: const Color(0xFF192632),
          surfaceContainerHigh: const Color(0xFF1E2C39),
          surfaceContainerHighest: const Color(0xFF253543),
          outlineVariant: const Color(0xFF2A3C4B),
        )
      : base.copyWith(
          primary: brandBlue,
          secondary: const Color(0xFF1B7F20),
          onSecondary: Colors.white,
          secondaryContainer: const Color(0xFFDDF3DE),
          onSecondaryContainer: const Color(0xFF0B4A10),
          surface: Colors.white,
          surfaceContainerLowest: Colors.white,
          surfaceContainerLow: const Color(0xFFF4F7FA),
          surfaceContainer: const Color(0xFFEEF3F7),
          surfaceContainerHigh: const Color(0xFFE7EEF4),
          surfaceContainerHighest: const Color(0xFFE0E9F0),
          outlineVariant: const Color(0xFFDFE7ED),
        );
  final scaffold = dark ? const Color(0xFF0A1118) : const Color(0xFFF3F6F9);
  final cardColor = dark ? const Color(0xFF15202B) : Colors.white;
  final radius12 = BorderRadius.circular(14);

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    fontFamily: 'Tajawal',
    scaffoldBackgroundColor: scaffold,
    extensions: [dark ? AppColors.dark : AppColors.light],
    appBarTheme: AppBarTheme(
      backgroundColor: scaffold,
      surfaceTintColor: Colors.transparent,
      foregroundColor: scheme.onSurface,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        fontFamily: 'Tajawal',
        fontSize: 21,
        fontWeight: FontWeight.w700,
        color: scheme.onSurface,
      ),
    ),
    drawerTheme: DrawerThemeData(
      backgroundColor: cardColor,
      surfaceTintColor: Colors.transparent,
    ),
    listTileTheme: ListTileThemeData(
      shape: RoundedRectangleBorder(borderRadius: radius12),
      selectedColor: scheme.primary,
      selectedTileColor: scheme.primary.withValues(alpha: dark ? 0.14 : 0.08),
      iconColor: scheme.onSurfaceVariant,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(56),
        elevation: 0,
        textStyle: const TextStyle(
          fontFamily: 'Tajawal',
          fontSize: 18,
          fontWeight: FontWeight.bold,
        ),
        shape: RoundedRectangleBorder(borderRadius: radius12),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size.fromHeight(52),
        side: BorderSide(color: scheme.outlineVariant, width: 1.4),
        textStyle: const TextStyle(fontFamily: 'Tajawal', fontSize: 16),
        shape: RoundedRectangleBorder(borderRadius: radius12),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        textStyle: const TextStyle(
          fontFamily: 'Tajawal',
          fontSize: 16,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: dark ? const Color(0xFF192632) : const Color(0xFFF6F9FB),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      border: OutlineInputBorder(
        borderRadius: radius12,
        borderSide: BorderSide(color: scheme.outlineVariant),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: radius12,
        borderSide: BorderSide(color: scheme.outlineVariant),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: radius12,
        borderSide: BorderSide(color: scheme.primary, width: 2),
      ),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: cardColor,
      surfaceTintColor: Colors.transparent,
      margin: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: scheme.outlineVariant),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: cardColor,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: cardColor,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: radius12),
    ),
    chipTheme: ChipThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      side: BorderSide(color: scheme.outlineVariant),
    ),
    dividerTheme: DividerThemeData(color: scheme.outlineVariant, space: 1),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: scheme.primary,
      foregroundColor: scheme.onPrimary,
      elevation: 2,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
    ),
  );
}

/// وضع العرض (تلقائي/فاتح/ليلي)، محفوظ على الجهاز.
class ThemeController extends ValueNotifier<ThemeMode> {
  ThemeController._() : super(ThemeMode.system);
  static final instance = ThemeController._();

  static const _key = 'theme_mode';
  AppDatabase? _db;

  Future<void> load(AppDatabase db) async {
    _db = db;
    final v = await db.getSetting(_key);
    value = ThemeMode.values.firstWhere(
      (m) => m.name == v,
      orElse: () => ThemeMode.system,
    );
  }

  Future<void> set(ThemeMode mode) async {
    value = mode;
    await _db?.setSetting(_key, mode.name);
  }
}

/// اختيار الوضع: تلقائي / فاتح / ليلي.
class ThemeModeTile extends StatelessWidget {
  const ThemeModeTile({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: ThemeController.instance,
      builder: (context, mode, _) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.palette_outlined,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 16),
                Text('المظهر', style: Theme.of(context).textTheme.titleMedium),
              ],
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<ThemeMode>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(
                    value: ThemeMode.system,
                    icon: Icon(Icons.brightness_auto_outlined),
                    label: Text('تلقائي'),
                  ),
                  ButtonSegment(
                    value: ThemeMode.light,
                    icon: Icon(Icons.light_mode_outlined),
                    label: Text('فاتح'),
                  ),
                  ButtonSegment(
                    value: ThemeMode.dark,
                    icon: Icon(Icons.dark_mode_outlined),
                    label: Text('ليلي'),
                  ),
                ],
                selected: {mode},
                onSelectionChanged: (v) =>
                    ThemeController.instance.set(v.first),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
