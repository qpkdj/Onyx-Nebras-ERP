import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

class AppTheme {
  // الهوية الأساسية الفاخرة لـ Onyx Nebras Ultra ERP
  static const Color sidebarBg = Color(0xFF0E171A);
  static const Color topBarBg = Color(0xFF132024);
  static const Color canvasBg = Color(0xFFF1F5F6);
  static const Color cardBg = Colors.white;

  static const Color primaryTeal = Color(0xFF0F6B70);
  static const Color brightTeal = Color(0xFF1A939A);
  static const Color accentGold = Color(0xFFD4A64A);
  static const Color lightGold = Color(0xFFF0CB7B);

  static const Color textDark = Color(0xFF102024);
  static const Color textMuted = Color(0xFF63767D);
  static const Color successGreen = Color(0xFF108A65);
  static const Color dangerRed = Color(0xFFD64545);
  static const Color borderLight = Color(0xFFE3ECEE);

  static const LinearGradient tealGradient = LinearGradient(
    colors: [Color(0xFF0B4E52), Color(0xFF17858B)],
    begin: Alignment.topRight,
    end: Alignment.bottomLeft,
  );

  static const LinearGradient goldGradient = LinearGradient(
    colors: [Color(0xFFB8882F), Color(0xFFE5BE67)],
    begin: Alignment.topRight,
    end: Alignment.bottomLeft,
  );

  static const LinearGradient darkExecutiveGradient = LinearGradient(
    colors: [Color(0xFF0E171A), Color(0xFF182C32)],
    begin: Alignment.topRight,
    end: Alignment.bottomLeft,
  );

  static List<BoxShadow> softShadow = [
    BoxShadow(
      color: const Color(0xFF0E171A).withOpacity(0.06),
      blurRadius: 18,
      offset: const Offset(0, 6),
    ),
  ];

  static BoxDecoration cardDecoration({Color color = Colors.white, double radius = 16}) {
    return BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: borderLight, width: 1),
      boxShadow: softShadow,
    );
  }

  static ThemeData get lightTheme {
    return ThemeData(
      useMaterial3: true,
      scaffoldBackgroundColor: canvasBg,
      textTheme: GoogleFonts.cairoTextTheme(),
      colorScheme: ColorScheme.fromSeed(
        seedColor: primaryTeal,
        primary: primaryTeal,
        secondary: accentGold,
        surface: Colors.white,
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          elevation: 0,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: const Color(0xFFF7FAFB),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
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
}
