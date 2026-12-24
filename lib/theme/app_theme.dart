import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

class AppTheme {
  // الهوية التنفيذية الأساسية
  static const Color primaryTeal = Color(0xFF0F6B6E);
  static const Color brightTeal = Color(0xFF1A9699);
  static const Color sidebarBg = Color(0xFF0A1D24);
  static const Color accentGold = Color(0xFFD4A23E);
  static const Color lightGold = Color(0xFFF3D27A);

  // ألوان الوضع الفاتح
  static const Color canvasBg = Color(0xFFF4F7F8);
  static const Color borderLight = Color(0xFFE0E8EA);
  static const Color textDark = Color(0xFF12262B);
  static const Color textMuted = Color(0xFF6B7F85);

  // ألوان الوضع الداكن التنفيذي
  static const Color darkCanvasBg = Color(0xFF0B1519);
  static const Color darkSurface = Color(0xFF132229);
  static const Color darkBorder = Color(0xFF213740);
  static const Color darkTextPrimary = Color(0xFFEAF2F4);
  static const Color darkTextMuted = Color(0xFF93AAB2);

  // ألوان الحالات
  static const Color successGreen = Color(0xFF1FA67A);
  static const Color dangerRed = Color(0xFFD94B4B);

  // متحكم عالمي للوضع الداكن/الفاتح
  static final ValueNotifier<ThemeMode> themeModeNotifier =
      ValueNotifier<ThemeMode>(ThemeMode.light);

  static bool get isDark => themeModeNotifier.value == ThemeMode.dark;

  static const LinearGradient tealGradient = LinearGradient(
    colors: [Color(0xFF0D5C5F), Color(0xFF18888B)],
    begin: Alignment.topRight,
    end: Alignment.bottomLeft,
  );

  static const LinearGradient darkExecutiveGradient = LinearGradient(
    colors: [Color(0xFF08181F), Color(0xFF0E2933)],
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
  );

  static const LinearGradient goldGradient = LinearGradient(
    colors: [Color(0xFFC7932E), Color(0xFFF0CB69)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static List<BoxShadow> get softShadow => [
        BoxShadow(
          color: Colors.black.withOpacity(0.05),
          blurRadius: 14,
          offset: const Offset(0, 4),
        ),
      ];

  static BoxDecoration cardDecoration({bool dark = false}) => BoxDecoration(
        color: dark ? darkSurface : Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: dark ? darkBorder : borderLight),
        boxShadow: softShadow,
      );

  static ThemeData get lightTheme {
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      scaffoldBackgroundColor: canvasBg,
      colorScheme: ColorScheme.fromSeed(
        seedColor: primaryTeal,
        brightness: Brightness.light,
      ),
      textTheme: GoogleFonts.cairoTextTheme(),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: Colors.white,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: borderLight),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: borderLight),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: primaryTeal, width: 1.6),
        ),
      ),
    );
  }

  static ThemeData get darkTheme {
    final base = ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      scaffoldBackgroundColor: darkCanvasBg,
      colorScheme: ColorScheme.fromSeed(
        seedColor: brightTeal,
        brightness: Brightness.dark,
        surface: darkSurface,
      ),
    );
    return base.copyWith(
      textTheme: GoogleFonts.cairoTextTheme(base.textTheme).apply(
        bodyColor: darkTextPrimary,
        displayColor: darkTextPrimary,
      ),
      cardColor: darkSurface,
      dividerColor: darkBorder,
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: darkCanvasBg,
        labelStyle: const TextStyle(color: darkTextMuted),
        hintStyle: const TextStyle(color: darkTextMuted),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: darkBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: darkBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: accentGold, width: 1.6),
        ),
      ),
    );
  }
}
