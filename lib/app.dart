import 'package:material_ui/material_ui.dart';

import 'app_theme.dart';
import 'data/huanri_store.dart';
import 'presentation/screens.dart';

/// 全局导航 key：通知栏广告点击后需要从原生回调里打开资料。
final GlobalKey<NavigatorState> huanriNavigatorKey = GlobalKey<NavigatorState>();

class HuanriApp extends StatelessWidget {
  const HuanriApp({required this.store, super.key});

  final HuanriStore store;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: huanriNavigatorKey,
      title: '广告学习法',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        scaffoldBackgroundColor: canvas,
        colorScheme: ColorScheme.fromSeed(seedColor: primary).copyWith(
          primary: primary,
          surface: Colors.white,
          onSurface: ink,
        ),
        fontFamily: HotelAppTheme.fontName,
        appBarTheme: const AppBarTheme(
          backgroundColor: canvas,
          foregroundColor: ink,
          elevation: 0,
          centerTitle: false,
        ),
        cardTheme: CardThemeData(
          color: Colors.white,
          elevation: 2,
          shadowColor: Colors.black.withValues(alpha: 0.08),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          margin: EdgeInsets.zero,
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            backgroundColor: primary,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(32)),
            textStyle: const TextStyle(
                fontFamily: HotelAppTheme.fontName,
                fontWeight: FontWeight.w600,
                fontSize: 15),
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: Colors.white,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide.none,
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide.none,
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: primary, width: 1.5),
          ),
          contentPadding: const EdgeInsets.all(14),
        ),
        chipTheme: ChipThemeData(
          backgroundColor: Colors.white,
          selectedColor: softTeal,
          labelStyle: const TextStyle(color: ink, fontSize: 12),
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20)),
          side: const BorderSide(color: Color(0xFFE0E6F2)),
          showCheckmark: false,
        ),
      ),
      home: HomePage(store: store),
    );
  }
}
