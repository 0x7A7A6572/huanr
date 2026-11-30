import 'package:material_ui/material_ui.dart';

/// hotel_booking 模板配色体系（Best-Flutter-UI-Templates）。
/// 常量名保持换日原语义，值映射到模板色板：
/// canvas=#F6F6F6 底、primary=#54D3C2 青绿、softTeal=浅青容器、ink=正文、muted=次级。
const Color brand = Color(0xFF34877F);
const Color primary = Color(0xFF54D3C2);
const Color canvas = Color(0xFFF6F6F6);
const Color ink = Color(0xFF17262A);
const Color muted = Color(0xFF8A9B99);
const Color softTeal = Color(0xFFDFF3F0);

/// hotel_booking 模板原版色板补充。
class HotelAppTheme {
  HotelAppTheme._();

  static const String fontName = 'WorkSans';
  static const Color primaryColor = Color(0xFF54D3C2);
  static const Color background = Color(0xFFF6F6F6);
  static const Color white = Color(0xFFFFFFFF);
  static const Color darkerText = Color(0xFF17262A);
  static const Color divider = Color(0xFFE0E0E0);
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
