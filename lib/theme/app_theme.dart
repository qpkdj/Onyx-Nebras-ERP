import 'package:flutter/material.dart';

class AppTheme {
  AppTheme._();

  /// لتفعيل خط عربي مضمّن محلياً (مثل Cairo أو Tajawal) بعد إضافته في assets/fonts/
  /// وفي pubspec.yaml، اكتب اسمه هنا بدلاً من null.
  static const String? customFontFamily = null;

  static const List<String> _fontFallbacks = [
    'Cairo',
    'Tajawal',
    'Segoe UI',
    'Tahoma',
    'Arial',
    'Roboto',
    'Noto Sans Arabic',
  ];

  // متحكم الوضع الفاتح والداكن المشترك بين جميع الشاشات
  static final ValueNotifier<ThemeMode> themeModeNotifier =
      ValueNotifier<ThemeMode>(ThemeMode.light);

  static bool get isDark => themeModeNotifier.value == ThemeMode.dark;

  static void setDarkMode(bool dark) {
    themeModeNotifier.value = dark ? ThemeMode.dark : ThemeMode.light;
  }

  static void toggleTheme() {
    setDarkMode(!isDark);
  }

  // ألوان الهوية الأساسية (تيل عميق + ذهبي معدني)
  static const Color primaryTeal = Color(0xFF0B4F55);
  static const Color darkTeal = Color(0xFF07363B);
  static const Color brightTeal = Color(0xFF147A82);

  static const Color accentGold = Color(0xFFD4AF37);
  static const Color lightGold = Color(0xFFF3D574);

  static const Color successGreen = Color(0xFF1E8E5A);
  static const Color dangerRed = Color(0xFFD64545);
  static const Color warningAmber = Color(0xFFE0911F);

  // ألوان الوضع الفاتح
  static const Color canvasBg = Color(0xFFF4F6F8);
  static const Color surfaceWhite = Color(0xFFFFFFFF);
  static const Color textDark = Color(0xFF18242A);
  static const Color textMuted = Color(0xFF60707A);
  static const Color borderLight = Color(0xFFDCE3E8);

  // ألوان الوضع الداكن
  static const Color darkCanvasBg = Color(0xFF0D1418);
  static const Color darkSurface = Color(0xFF152026);
  static const Color darkTextPrimary = Color(0xFFF2F5F7);
  static const Color darkTextMuted = Color(0xFF9FB0BA);
  static const Color darkBorder = Color(0xFF253640);

  // تدرجات الهوية
  static const LinearGradient tealGradient = LinearGradient(
    colors: [darkTeal, primaryTeal, brightTeal],
    begin: Alignment.centerRight,
    end: Alignment.centerLeft,
  );

  static const LinearGradient goldGradient = LinearGradient(
    colors: [Color(0xFFB8891B), accentGold, lightGold],
    begin: Alignment.topRight,
    end: Alignment.bottomLeft,
  );

  /// تنسيق موحّد للبطاقات في جميع شاشات النظام
  static BoxDecoration cardDecoration({bool? dark, double radius = 14}) {
    final useDark = dark ?? isDark;
    return BoxDecoration(
      color: useDark ? darkSurface : surfaceWhite,
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(
        color: useDark ? darkBorder : borderLight,
        width: 1,
      ),
      boxShadow: useDark
          ? const [
              BoxShadow(
                color: Color(0x40000000),
                blurRadius: 12,
                offset: Offset(0, 4),
              ),
            ]
          : const [
              BoxShadow(
                color: Color(0x120B4F55),
                blurRadius: 10,
                offset: Offset(0, 3),
              ),
            ],
    );
  }

  static ThemeData get lightTheme => _buildTheme(dark: false);

  static ThemeData get darkTheme => _buildTheme(dark: true);

  static ThemeData _buildTheme({required bool dark}) {
    final bg = dark ? darkCanvasBg : canvasBg;
    final surface = dark ? darkSurface : surfaceWhite;
    final textMain = dark ? darkTextPrimary : textDark;
    final textSub = dark ? darkTextMuted : textMuted;
    final border = dark ? darkBorder : borderLight;
    final inputFill = dark ? const Color(0xFF10191E) : const Color(0xFFF9FBFC);
    final focusColor = dark ? lightGold : primaryTeal;

    final colorScheme = dark
        ? const ColorScheme.dark(
            primary: brightTeal,
            onPrimary: Colors.white,
            secondary: accentGold,
            onSecondary: Color(0xFF18242A),
            surface: darkSurface,
            onSurface: darkTextPrimary,
            error: dangerRed,
            onError: Colors.white,
            outline: darkBorder,
          )
        : const ColorScheme.light(
            primary: primaryTeal,
            onPrimary: Colors.white,
            secondary: accentGold,
            onSecondary: Color(0xFF18242A),
            surface: surfaceWhite,
            onSurface: textDark,
            error: dangerRed,
            onError: Colors.white,
            outline: borderLight,
          );

    return ThemeData(
      useMaterial3: true,
      brightness: dark ? Brightness.dark : Brightness.light,
      fontFamily: customFontFamily,
      fontFamilyFallback: _fontFallbacks,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: bg,
      canvasColor: surface,
      dividerColor: border,
      textTheme: _buildTextTheme(textMain, textSub),
      appBarTheme: AppBarTheme(
        backgroundColor: dark ? darkSurface : primaryTeal,
        foregroundColor: Colors.white,
        elevation: 0,
        centerTitle: false,
        titleTextStyle: const TextStyle(
          fontFamily: customFontFamily,
          fontFamilyFallback: _fontFallbacks,
          fontSize: 17,
          fontWeight: FontWeight.w800,
          color: Colors.white,
        ),
        iconTheme: const IconThemeData(color: Colors.white),
      ),
      cardTheme: CardThemeData(
        color: surface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: border, width: 1),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: border, width: 1),
        ),
        titleTextStyle: TextStyle(
          fontFamily: customFontFamily,
          fontFamilyFallback: _fontFallbacks,
          fontSize: 16.5,
          fontWeight: FontWeight.w800,
          color: textMain,
        ),
        contentTextStyle: TextStyle(
          fontFamily: customFontFamily,
          fontFamilyFallback: _fontFallbacks,
          fontSize: 13.5,
          color: textMain,
        ),
      ),
      dividerTheme: DividerThemeData(
        color: border,
        thickness: 1,
        space: 1,
      ),
      inputDecorationTheme: InputDecorationThemeData(
        filled: true,
        fillColor: inputFill,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        labelStyle: TextStyle(
          fontFamily: customFontFamily,
          fontFamilyFallback: _fontFallbacks,
          fontSize: 12.5,
          color: textSub,
        ),
        hintStyle: TextStyle(
          fontFamily: customFontFamily,
          fontFamilyFallback: _fontFallbacks,
          fontSize: 12.5,
          color: textSub,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(11),
          borderSide: BorderSide(color: border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(11),
          borderSide: BorderSide(color: border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(11),
          borderSide: BorderSide(color: focusColor, width: 1.5),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(11),
          borderSide: const BorderSide(color: dangerRed),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(11),
          borderSide: const BorderSide(color: dangerRed, width: 1.5),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: primaryTeal,
          foregroundColor: Colors.white,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          textStyle: const TextStyle(
            fontFamily: customFontFamily,
            fontFamilyFallback: _fontFallbacks,
            fontSize: 13,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: dark ? lightGold : primaryTeal,
          side: BorderSide(color: border),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          textStyle: const TextStyle(
            fontFamily: customFontFamily,
            fontFamilyFallback: _fontFallbacks,
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: dark ? lightGold : primaryTeal,
          textStyle: const TextStyle(
            fontFamily: customFontFamily,
            fontFamilyFallback: _fontFallbacks,
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      checkboxTheme: CheckboxThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
        side: BorderSide(color: border, width: 1.4),
        fillColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return primaryTeal;
          }
          return Colors.transparent;
        }),
        checkColor: const WidgetStatePropertyAll<Color>(Colors.white),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return lightGold;
          }
          return textSub;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return primaryTeal;
          }
          return border;
        }),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: inputFill,
        selectedColor: dark ? const Color(0xFF1F4E54) : const Color(0xFFD6ECEE),
        side: BorderSide(color: border),
        labelStyle: TextStyle(
          fontFamily: customFontFamily,
          fontFamilyFallback: _fontFallbacks,
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          color: textMain,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(9),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: primaryTeal,
        contentTextStyle: const TextStyle(
          fontFamily: customFontFamily,
          fontFamilyFallback: _fontFallbacks,
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: Colors.white,
        ),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: border),
        ),
        textStyle: TextStyle(
          fontFamily: customFontFamily,
          fontFamilyFallback: _fontFallbacks,
          fontSize: 12.5,
          color: textMain,
        ),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: dark ? const Color(0xFF263842) : darkTeal,
          borderRadius: BorderRadius.circular(8),
        ),
        textStyle: const TextStyle(
          fontFamily: customFontFamily,
          fontFamilyFallback: _fontFallbacks,
          fontSize: 11.5,
          color: Colors.white,
        ),
      ),
      listTileTheme: ListTileThemeData(
        iconColor: dark ? lightGold : primaryTeal,
        textColor: textMain,
      ),
    );
  }

  static TextTheme _buildTextTheme(Color primaryColor, Color mutedColor) {
    return TextTheme(
      displaySmall: TextStyle(
        fontFamily: customFontFamily,
        fontFamilyFallback: _fontFallbacks,
        fontSize: 26,
        fontWeight: FontWeight.w800,
        color: primaryColor,
      ),
      headlineSmall: TextStyle(
        fontFamily: customFontFamily,
        fontFamilyFallback: _fontFallbacks,
        fontSize: 20,
        fontWeight: FontWeight.w800,
        color: primaryColor,
      ),
      titleLarge: TextStyle(
        fontFamily: customFontFamily,
        fontFamilyFallback: _fontFallbacks,
        fontSize: 18,
        fontWeight: FontWeight.w700,
        color: primaryColor,
      ),
      titleMedium: TextStyle(
        fontFamily: customFontFamily,
        fontFamilyFallback: _fontFallbacks,
        fontSize: 15,
        fontWeight: FontWeight.w700,
        color: primaryColor,
      ),
      titleSmall: TextStyle(
        fontFamily: customFontFamily,
        fontFamilyFallback: _fontFallbacks,
        fontSize: 13.5,
        fontWeight: FontWeight.w600,
        color: primaryColor,
      ),
      bodyLarge: TextStyle(
        fontFamily: customFontFamily,
        fontFamilyFallback: _fontFallbacks,
        fontSize: 14,
        fontWeight: FontWeight.w500,
        color: primaryColor,
      ),
      bodyMedium: TextStyle(
        fontFamily: customFontFamily,
        fontFamilyFallback: _fontFallbacks,
        fontSize: 13,
        fontWeight: FontWeight.normal,
        color: primaryColor,
      ),
      bodySmall: TextStyle(
        fontFamily: customFontFamily,
        fontFamilyFallback: _fontFallbacks,
        fontSize: 11.5,
        fontWeight: FontWeight.normal,
        color: mutedColor,
      ),
      labelLarge: TextStyle(
        fontFamily: customFontFamily,
        fontFamilyFallback: _fontFallbacks,
        fontSize: 13,
        fontWeight: FontWeight.w700,
        color: primaryColor,
      ),
    );
  }
}
