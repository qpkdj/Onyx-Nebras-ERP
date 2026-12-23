import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

class AppTheme {
  static const Color sidebarBg = Color(0xFF1A282D);
  static const Color topBarBg = Color(0xFF1E2D32);
  static const Color canvasBg = Color(0xFFF3F6F6);
  static const Color primaryTeal = Color(0xFF1E6E74);
  static const Color accentGold = Color(0xFFD1A44E);
  static const Color textDark = Color(0xFF1A282D);
  static const Color textMuted = Color(0xFF6B7C82);
  static const Color successGreen = Color(0xFF1E8E6E);
  static const Color dangerRed = Color(0xFFD9534F);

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
    );
  }
}
