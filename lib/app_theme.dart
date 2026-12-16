import 'package:material_ui/material_ui.dart';

/// Orca 设计令牌（对齐 Orca 浅色主题的配色 / 圆角 / 间距 / 字体层级）。
///
/// 取值来自 Orca 主题变量：
/// background #FFFFFF、foreground #0A0A0A、primary #171717、primary-foreground #FAFAFA、
/// secondary/muted/accent #F5F5F5、muted-foreground #696969、border/input #E5E5E5、
/// ring #A1A1A1、radius 0.625rem (10px)、sidebar #FAFAFA。
const Color orcaBackground = Color(0xFFFFFFFF);
const Color orcaSidebar = Color(0xFFFAFAFA);
const Color orcaForeground = Color(0xFF0A0A0A);
const Color orcaCard = Color(0xFFFFFFFF);
const Color orcaPrimary = Color(0xFF171717);
const Color orcaPrimaryForeground = Color(0xFFFAFAFA);
const Color orcaSecondary = Color(0xFFF5F5F5);
const Color orcaSecondaryForeground = Color(0xFF171717);
const Color orcaMuted = Color(0xFFF5F5F5);
const Color orcaMutedForeground = Color(0xFF696969);
const Color orcaAccent = Color(0xFFF5F5F5);
const Color orcaAccentForeground = Color(0xFF171717);
const Color orcaBorder = Color(0xFFE5E5E5);
const Color orcaInput = Color(0xFFE5E5E5);
const Color orcaRing = Color(0xFFA1A1A1);
const Color orcaDestructive = Color(0xFFE40014);
const Color orcaSuccess = Color(0xFF16A34A);
const Color orcaWarning = Color(0xFFB75000);

/// Orca 圆角：--radius = 0.625rem。
const double orcaRadius = 10;
const double orcaRadiusSm = 8;
const double orcaRadiusLg = 12;

/// 间距基数（4px 栅格）。
const double orcaSpace1 = 4;
const double orcaSpace2 = 8;
const double orcaSpace3 = 12;
const double orcaSpace4 = 16;
const double orcaSpace5 = 20;
const double orcaSpace6 = 24;

// 兼容旧代码里的常量名，值统一映射到 Orca 中性色板。
const Color brand = orcaPrimary;
const Color primary = orcaPrimary;
const Color canvas = orcaBackground;
const Color ink = orcaForeground;
const Color muted = orcaMutedForeground;
const Color softTeal = orcaSecondary;

/// 旧模板命名保留（部分页面仍引用），值已对齐 Orca。
class HotelAppTheme {
  HotelAppTheme._();

  static const String fontName = 'Roboto';
  static const Color primaryColor = orcaPrimary;
  static const Color background = orcaBackground;
  static const Color white = Colors.white;
  static const Color darkerText = orcaForeground;
  static const Color divider = orcaBorder;
}

/// 模板的十六进制颜色工具。
class HexColor extends Color {
  HexColor(final String hexColor) : super(_getColorFromHex(hexColor));

  static int _getColorFromHex(String hexColor) {
    hexColor = hexColor.toUpperCase().replaceAll('#', '');
    if (hexColor.length == 6) {
      hexColor = 'FF$hexColor';
    }
    return int.parse(hexColor, radix: 16);
  }
}

/// Orca 风格的全局 ThemeData。
ThemeData buildOrcaTheme() {
  const ColorScheme scheme = ColorScheme.light(
    primary: orcaPrimary,
    onPrimary: orcaPrimaryForeground,
    primaryContainer: orcaSecondary,
    onPrimaryContainer: orcaForeground,
    secondary: orcaSecondary,
    onSecondary: orcaSecondaryForeground,
    secondaryContainer: orcaSecondary,
    onSecondaryContainer: orcaForeground,
    tertiary: orcaForeground,
    onTertiary: orcaPrimaryForeground,
    surface: orcaBackground,
    onSurface: orcaForeground,
    onSurfaceVariant: orcaMutedForeground,
    outline: orcaBorder,
    outlineVariant: orcaBorder,
    error: orcaDestructive,
    onError: Colors.white,
    shadow: Colors.black,
    scrim: Colors.black,
    surfaceTint: Colors.transparent,
  );

  const TextTheme textTheme = TextTheme(
    headlineMedium:
        TextStyle(fontSize: 24, fontWeight: FontWeight.w600, color: orcaForeground, height: 1.3),
    headlineSmall:
        TextStyle(fontSize: 22, fontWeight: FontWeight.w600, color: orcaForeground, height: 1.3),
    titleLarge:
        TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: orcaForeground, height: 1.35),
    titleMedium:
        TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: orcaForeground, height: 1.4),
    titleSmall:
        TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: orcaForeground, height: 1.4),
    bodyLarge:
        TextStyle(fontSize: 15, fontWeight: FontWeight.w400, color: orcaForeground, height: 1.5),
    bodyMedium:
        TextStyle(fontSize: 14, fontWeight: FontWeight.w400, color: orcaForeground, height: 1.5),
    bodySmall:
        TextStyle(fontSize: 12, fontWeight: FontWeight.w400, color: orcaMutedForeground, height: 1.5),
    labelLarge:
        TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: orcaForeground),
    labelMedium:
        TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: orcaForeground),
    labelSmall:
        TextStyle(fontSize: 11, fontWeight: FontWeight.w500, color: orcaMutedForeground),
  );

  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: orcaBackground,
    canvasColor: orcaBackground,
    textTheme: textTheme,
    splashFactory: InkRipple.splashFactory,
    appBarTheme: const AppBarTheme(
      backgroundColor: orcaBackground,
      foregroundColor: orcaForeground,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      toolbarHeight: 52,
      titleTextStyle: TextStyle(
        fontSize: 17,
        fontWeight: FontWeight.w600,
        color: orcaForeground,
      ),
      iconTheme: IconThemeData(color: orcaForeground, size: 22),
    ),
    cardTheme: CardThemeData(
      color: orcaCard,
      elevation: 0,
      margin: EdgeInsets.zero,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(orcaRadiusLg),
        side: const BorderSide(color: orcaBorder),
      ),
    ),
    dividerTheme: const DividerThemeData(
      color: orcaBorder,
      thickness: 1,
      space: 1,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: orcaPrimary,
        foregroundColor: orcaPrimaryForeground,
        disabledBackgroundColor: orcaSecondary,
        disabledForegroundColor: orcaMutedForeground,
        elevation: 0,
        minimumSize: const Size(0, 44),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(orcaRadius),
        ),
        textStyle: const TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: orcaForeground,
        backgroundColor: orcaBackground,
        side: const BorderSide(color: orcaBorder),
        minimumSize: const Size(0, 44),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(orcaRadius),
        ),
        textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: orcaForeground,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(orcaRadiusSm),
        ),
        textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        foregroundColor: orcaForeground,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(orcaRadiusSm),
        ),
      ),
    ),
    // 全局输入框不再自带边框：边框 / 圆角 / 背景统一由外层容器（OrcaInput）负责，
    // 内层 TextField 用 InputBorder.none，避免出现双层 border。
    inputDecorationTheme: const InputDecorationTheme(
      filled: false,
      isDense: true,
      hintStyle: TextStyle(color: orcaRing, fontSize: 14),
      labelStyle: TextStyle(color: orcaMutedForeground, fontSize: 13),
      prefixIconColor: orcaMutedForeground,
      suffixIconColor: orcaMutedForeground,
      contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      border: InputBorder.none,
      enabledBorder: InputBorder.none,
      focusedBorder: InputBorder.none,
      disabledBorder: InputBorder.none,
      errorBorder: InputBorder.none,
      focusedErrorBorder: InputBorder.none,
    ),
    chipTheme: ChipThemeData(
      backgroundColor: orcaSecondary,
      selectedColor: orcaPrimary,
      disabledColor: orcaSecondary,
      labelStyle: const TextStyle(
        color: orcaForeground,
        fontSize: 12,
        fontWeight: FontWeight.w500,
      ),
      secondaryLabelStyle: const TextStyle(
        color: orcaPrimaryForeground,
        fontSize: 12,
        fontWeight: FontWeight.w500,
      ),
      side: BorderSide.none,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(orcaRadiusSm),
      ),
      showCheckmark: false,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith<Color>((Set<WidgetState> states) {
        return Colors.white;
      }),
      trackColor: WidgetStateProperty.resolveWith<Color>((Set<WidgetState> states) {
        return states.contains(WidgetState.selected)
            ? orcaPrimary
            : const Color(0xFFE5E5E5);
      }),
      trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
      overlayColor: WidgetStateProperty.all(Colors.transparent),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: orcaBackground,
      modalBackgroundColor: orcaBackground,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      showDragHandle: false,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: orcaBackground,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(orcaRadiusLg),
        side: const BorderSide(color: orcaBorder),
      ),
      titleTextStyle: const TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.w600,
        color: orcaForeground,
      ),
      contentTextStyle: const TextStyle(
        fontSize: 14,
        height: 1.5,
        color: orcaForeground,
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: orcaPrimary,
      contentTextStyle: const TextStyle(
        fontSize: 13,
        color: orcaPrimaryForeground,
      ),
      behavior: SnackBarBehavior.floating,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(orcaRadius),
      ),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: orcaPrimary,
      linearTrackColor: orcaSecondary,
      circularTrackColor: orcaSecondary,
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: orcaPrimary,
      inactiveTrackColor: orcaBorder,
      thumbColor: orcaPrimary,
      overlayColor: orcaPrimary.withValues(alpha: 0.08),
      trackHeight: 3,
    ),
    listTileTheme: const ListTileThemeData(
      iconColor: orcaMutedForeground,
      textColor: orcaForeground,
      contentPadding: EdgeInsets.symmetric(horizontal: 16),
      minLeadingWidth: 24,
    ),
    splashColor: orcaForeground.withValues(alpha: 0.04),
    highlightColor: orcaForeground.withValues(alpha: 0.03),
  );
}
