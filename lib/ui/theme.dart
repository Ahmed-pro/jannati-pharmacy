import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';

/// هوية التطبيق: علبة دواء من صيدلية جنتي.
///
/// - الألوان من الشعار: أزرق الصليب للتنقل والأزرار، وأخضر الورقة لإتمام البيع
///   وقبض المال، وأزرق الكبسولة للتحديد.
/// - كل شاشة وجه علبة: اسمها بخط اللافتات، وتحته «التركيز»، الرقم الذي يُفتح
///   القسم من أجله.
/// - الكبسولة شكل ما يُضغط أو يُختار. ما عداها سطوح هادئة بخطوط رفيعة.
const brandBlue = Color(0xFF015B8D);
const brandNavy = Color(0xFF014F88);
const brandSky = Color(0xFF018CCD);
const brandGreen = Color(0xFF259E2A);

/// خط النصوص والأرقام وأسماء الأدوية.
const textFont = 'Plex';

/// خط اللافتات: اسم الصيدلية وأسماء الشاشات والأقسام.
const signFont = 'Kufi';

/// ألوان دلالية تتغير حسب الوضع الفاتح/الليلي.
@immutable
class AppColors extends ThemeExtension<AppColors> {
  const AppColors({
    required this.success,
    required this.successContainer,
    required this.onSuccessContainer,
    required this.onSuccess,
    required this.warning,
    required this.warningContainer,
    required this.onWarningContainer,
    required this.shelf,
    required this.capsule,
    required this.capsuleContainer,
    required this.muted,
  });

  /// أخضر الورقة: إتمام البيع، المقبوض، والموجود.
  final Color success;
  final Color onSuccess;
  final Color successContainer;
  final Color onSuccessContainer;

  /// ما يحتاج انتباهًا قبل أن يصير مشكلة: قرب الانتهاء وقلة الكمية.
  final Color warning;
  final Color warningContainer;
  final Color onWarningContainer;

  /// أرضية الشاشة تحت السطوح البيضاء.
  final Color shelf;

  /// أزرق الكبسولة: المحدد الآن.
  final Color capsule;
  final Color capsuleContainer;

  /// النص الثانوي.
  final Color muted;

  static const light = AppColors(
    success: Color(0xFF1A7D27),
    onSuccess: Colors.white,
    successContainer: Color(0xFFDFF3E1),
    onSuccessContainer: Color(0xFF0F5E1A),
    warning: Color(0xFFA84B00),
    warningContainer: Color(0xFFFFEFD9),
    onWarningContainer: Color(0xFF8A3D00),
    shelf: Color(0xFFEAF1F5),
    capsule: Color(0xFF0279B3),
    capsuleContainer: Color(0xFFD9EFFA),
    muted: Color(0xFF4E6675),
  );

  static const dark = AppColors(
    success: Color(0xFF79D682),
    onSuccess: Color(0xFF06320C),
    successContainer: Color(0xFF164A1E),
    onSuccessContainer: Color(0xFFC5F0C9),
    warning: Color(0xFFFFB066),
    warningContainer: Color(0xFF50300F),
    onWarningContainer: Color(0xFFFFDDB8),
    shelf: Color(0xFF08141C),
    capsule: Color(0xFF7CC4EE),
    capsuleContainer: Color(0xFF123E57),
    muted: Color(0xFF9DB4C2),
  );

  @override
  AppColors copyWith() => this;

  @override
  AppColors lerp(AppColors? other, double t) {
    if (other == null) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return AppColors(
      success: l(success, other.success),
      onSuccess: l(onSuccess, other.onSuccess),
      successContainer: l(successContainer, other.successContainer),
      onSuccessContainer: l(onSuccessContainer, other.onSuccessContainer),
      warning: l(warning, other.warning),
      warningContainer: l(warningContainer, other.warningContainer),
      onWarningContainer: l(onWarningContainer, other.onWarningContainer),
      shelf: l(shelf, other.shelf),
      capsule: l(capsule, other.capsule),
      capsuleContainer: l(capsuleContainer, other.capsuleContainer),
      muted: l(muted, other.muted),
    );
  }
}

extension AppThemeX on BuildContext {
  AppColors get appColors =>
      Theme.of(this).extension<AppColors>() ?? AppColors.light;
  ColorScheme get colors => Theme.of(this).colorScheme;
  TextTheme get texts => Theme.of(this).textTheme;
}

const _lightScheme = ColorScheme(
  brightness: Brightness.light,
  primary: brandBlue,
  onPrimary: Colors.white,
  primaryContainer: Color(0xFFDCEBF4),
  onPrimaryContainer: Color(0xFF06405F),
  // الأخضر للمال المقبوض والبيع المكتمل فقط (AppColors.success)، فلا تأخذه
  // عناصر التحكم العادية.
  secondary: Color(0xFF0279B3),
  onSecondary: Colors.white,
  secondaryContainer: Color(0xFFDCEBF4),
  onSecondaryContainer: Color(0xFF06405F),
  tertiary: Color(0xFF0279B3),
  onTertiary: Colors.white,
  tertiaryContainer: Color(0xFFD9EFFA),
  onTertiaryContainer: Color(0xFF06405F),
  error: Color(0xFFB3261E),
  onError: Colors.white,
  errorContainer: Color(0xFFFBE4E1),
  onErrorContainer: Color(0xFF8C1D16),
  surface: Colors.white,
  onSurface: Color(0xFF0C2B40),
  onSurfaceVariant: Color(0xFF4E6675),
  surfaceContainerLowest: Colors.white,
  surfaceContainerLow: Color(0xFFF6F9FB),
  surfaceContainer: Color(0xFFF0F5F8),
  surfaceContainerHigh: Color(0xFFE8EFF4),
  surfaceContainerHighest: Color(0xFFDFE9EF),
  outline: Color(0xFF7D94A2),
  outlineVariant: Color(0xFFD9E4EA),
  inverseSurface: Color(0xFF0C2B40),
  onInverseSurface: Color(0xFFF0F5F8),
  inversePrimary: Color(0xFF7CC4EE),
);

const _darkScheme = ColorScheme(
  brightness: Brightness.dark,
  primary: Color(0xFF7CC4EE),
  onPrimary: Color(0xFF032B40),
  primaryContainer: Color(0xFF123E57),
  onPrimaryContainer: Color(0xFFD3ECFA),
  secondary: Color(0xFF7CC4EE),
  onSecondary: Color(0xFF032B40),
  secondaryContainer: Color(0xFF123E57),
  onSecondaryContainer: Color(0xFFD3ECFA),
  tertiary: Color(0xFF7CC4EE),
  onTertiary: Color(0xFF032B40),
  tertiaryContainer: Color(0xFF123E57),
  onTertiaryContainer: Color(0xFFD3ECFA),
  error: Color(0xFFFF9C92),
  onError: Color(0xFF4A0B07),
  errorContainer: Color(0xFF5C1813),
  onErrorContainer: Color(0xFFFFD9D5),
  surface: Color(0xFF0F1F2A),
  onSurface: Color(0xFFE4EEF4),
  onSurfaceVariant: Color(0xFF9DB4C2),
  surfaceContainerLowest: Color(0xFF0A1720),
  surfaceContainerLow: Color(0xFF122430),
  surfaceContainer: Color(0xFF162A37),
  surfaceContainerHigh: Color(0xFF1B313F),
  surfaceContainerHighest: Color(0xFF223B4A),
  outline: Color(0xFF6C8696),
  outlineVariant: Color(0xFF223744),
  inverseSurface: Color(0xFFE4EEF4),
  onInverseSurface: Color(0xFF0C2B40),
  inversePrimary: brandBlue,
);

TextTheme _texts(ColorScheme c) {
  TextStyle plex(double size, FontWeight w, [double height = 1.45]) =>
      TextStyle(
        fontFamily: textFont,
        fontSize: size,
        fontWeight: w,
        height: height,
        letterSpacing: 0,
        color: c.onSurface,
      );
  TextStyle sign(double size, [double height = 1.5]) => TextStyle(
    fontFamily: signFont,
    fontFamilyFallback: const [textFont],
    fontSize: size,
    fontWeight: FontWeight.w700,
    height: height,
    letterSpacing: 0,
    color: c.onSurface,
  );
  const regular = FontWeight.w400;
  const medium = FontWeight.w500;
  const bold = FontWeight.w700;
  return TextTheme(
    displaySmall: plex(36, bold, 1.2),
    headlineLarge: plex(32, bold, 1.25),
    headlineMedium: plex(28, bold, 1.25),
    headlineSmall: sign(22),
    titleLarge: sign(19),
    titleMedium: plex(17, bold),
    titleSmall: plex(15, bold),
    bodyLarge: plex(16.5, medium),
    bodyMedium: plex(15, regular, 1.5),
    bodySmall: plex(13, regular, 1.5).copyWith(color: c.onSurfaceVariant),
    labelLarge: plex(15.5, bold),
    labelMedium: plex(13, medium),
    labelSmall: plex(12, medium),
  );
}

ThemeData buildTheme([Brightness brightness = Brightness.light]) {
  final dark = brightness == Brightness.dark;
  final c = dark ? _darkScheme : _lightScheme;
  final x = dark ? AppColors.dark : AppColors.light;
  final t = _texts(c);
  final field = BorderRadius.circular(12);
  final block = RoundedRectangleBorder(borderRadius: BorderRadius.circular(16));
  const capsule = StadiumBorder();
  final press = t.labelLarge!.copyWith(fontSize: 16.5, height: 1.2);

  OutlineInputBorder line(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: field,
        borderSide: BorderSide(color: color, width: width),
      );

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: c,
    fontFamily: textFont,
    textTheme: t,
    primaryTextTheme: t,
    scaffoldBackgroundColor: x.shelf,
    extensions: [x],
    splashFactory: InkSparkle.splashFactory,
    iconTheme: IconThemeData(color: c.onSurfaceVariant, size: 24),
    appBarTheme: AppBarTheme(
      backgroundColor: c.surface,
      surfaceTintColor: Colors.transparent,
      foregroundColor: c.onSurface,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleSpacing: 16,
      toolbarHeight: 60,
      titleTextStyle: t.titleLarge,
      iconTheme: IconThemeData(color: c.onSurface, size: 24),
      actionsIconTheme: IconThemeData(color: c.onSurfaceVariant, size: 24),
      shape: Border(bottom: BorderSide(color: c.outlineVariant)),
    ),
    listTileTheme: ListTileThemeData(
      selectedColor: c.primary,
      selectedTileColor: c.primaryContainer,
      iconColor: c.onSurfaceVariant,
      titleTextStyle: t.bodyLarge,
      subtitleTextStyle: t.bodyMedium!.copyWith(
        fontSize: 14,
        color: c.onSurfaceVariant,
      ),
      leadingAndTrailingTextStyle: t.bodyMedium,
      contentPadding: const EdgeInsetsDirectional.only(start: 16, end: 16),
      minVerticalPadding: 10,
      horizontalTitleGap: 14,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(54),
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
        elevation: 0,
        textStyle: press,
        shape: capsule,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size.fromHeight(50),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
        foregroundColor: c.primary,
        side: BorderSide(color: c.outline.withValues(alpha: 0.55)),
        textStyle: press.copyWith(fontSize: 15.5),
        shape: capsule,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: c.primary,
        minimumSize: const Size(56, 44),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        textStyle: press.copyWith(fontSize: 15.5),
        shape: capsule,
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(minimumSize: const Size(46, 46)),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: c.primary,
      foregroundColor: c.onPrimary,
      elevation: 3,
      focusElevation: 3,
      hoverElevation: 3,
      highlightElevation: 1,
      extendedTextStyle: press,
      extendedPadding: const EdgeInsets.symmetric(horizontal: 22),
      shape: capsule,
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: dark ? c.surfaceContainer : c.surfaceContainerLow,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
      hintStyle: t.bodyLarge!.copyWith(
        fontWeight: FontWeight.w400,
        color: c.onSurfaceVariant,
      ),
      labelStyle: t.bodyLarge!.copyWith(
        fontWeight: FontWeight.w400,
        color: c.onSurfaceVariant,
      ),
      floatingLabelStyle: t.bodyLarge!.copyWith(color: c.primary),
      helperStyle: t.bodySmall,
      helperMaxLines: 3,
      errorMaxLines: 3,
      border: line(c.outlineVariant),
      enabledBorder: line(c.outlineVariant),
      focusedBorder: line(c.primary, 2),
      errorBorder: line(c.error),
      focusedErrorBorder: line(c.error, 2),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: c.surface,
      surfaceTintColor: Colors.transparent,
      margin: const EdgeInsets.symmetric(vertical: 5),
      clipBehavior: Clip.antiAlias,
      shape: block,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: c.surface,
      surfaceTintColor: Colors.transparent,
      titleTextStyle: t.titleLarge,
      contentTextStyle: t.bodyMedium!.copyWith(fontSize: 15.5),
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: c.surface,
      modalBackgroundColor: c.surface,
      surfaceTintColor: Colors.transparent,
      dragHandleColor: c.outline.withValues(alpha: 0.5),
      dragHandleSize: const Size(36, 4),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: c.inverseSurface,
      contentTextStyle: t.bodyLarge!.copyWith(color: c.onInverseSurface),
      actionTextColor: c.inversePrimary,
      insetPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: c.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 6,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      labelTextStyle: WidgetStatePropertyAll(t.bodyLarge),
    ),
    // مساحة اللمس (48) أعلى من الكبسولة، فتفصل بين صفوفها بلا runSpacing.
    chipTheme: ChipThemeData(
      shape: capsule,
      side: BorderSide(color: c.outlineVariant),
      backgroundColor: c.surface,
      selectedColor: c.primary,
      checkmarkColor: c.onPrimary,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      labelStyle: t.labelLarge!.copyWith(
        fontSize: 14.5,
        fontWeight: FontWeight.w500,
        color: WidgetStateColor.resolveWith(
          (s) => s.contains(WidgetState.selected)
              ? c.onPrimary
              : s.contains(WidgetState.disabled)
              ? c.onSurface.withValues(alpha: 0.4)
              : c.onSurface,
        ),
      ),
      secondaryLabelStyle: t.labelLarge!.copyWith(
        fontSize: 14.5,
        fontWeight: FontWeight.w500,
        color: c.onPrimary,
      ),
      iconTheme: IconThemeData(
        size: 18,
        color: WidgetStateColor.resolveWith(
          (s) => s.contains(WidgetState.selected)
              ? c.onPrimary
              : c.onSurfaceVariant,
        ),
      ),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        shape: const WidgetStatePropertyAll(capsule),
        side: WidgetStatePropertyAll(BorderSide(color: c.outlineVariant)),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 8, vertical: 12),
        ),
        textStyle: WidgetStatePropertyAll(
          t.labelLarge!.copyWith(fontSize: 14.5, fontWeight: FontWeight.w500),
        ),
        backgroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? c.primary : c.surface,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? c.onPrimary : c.onSurface,
        ),
      ),
    ),
    tabBarTheme: TabBarThemeData(
      labelStyle: t.titleSmall,
      unselectedLabelStyle: t.titleSmall!.copyWith(fontWeight: FontWeight.w500),
      labelColor: c.primary,
      unselectedLabelColor: c.onSurfaceVariant,
      indicatorColor: c.primary,
      indicatorSize: TabBarIndicatorSize.label,
      dividerColor: c.outlineVariant,
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? c.onPrimary : c.outline,
      ),
      trackOutlineColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? c.primary : c.outline,
      ),
    ),
    dividerTheme: DividerThemeData(
      color: c.outlineVariant,
      space: 1,
      thickness: 1,
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: c.primary),
    datePickerTheme: DatePickerThemeData(
      backgroundColor: c.surface,
      surfaceTintColor: Colors.transparent,
      headerHeadlineStyle: t.headlineMedium,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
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
            Text('المظهر', style: context.texts.bodyLarge),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<ThemeMode>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: ThemeMode.system, label: Text('تلقائي')),
                  ButtonSegment(value: ThemeMode.light, label: Text('فاتح')),
                  ButtonSegment(value: ThemeMode.dark, label: Text('ليلي')),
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
