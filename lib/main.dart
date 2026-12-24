import 'package:flutter/material.dart';
import 'theme/app_theme.dart';
import 'database/db_helper.dart';
import 'screens/login_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await DbHelper.instance.database;

  // استرجاع الوضع الداكن/الفاتح المحفوظ في SQLite
  final settings = await DbHelper.instance.getAllSettings();
  final savedDark = '${settings['dark_mode'] ?? '0'}' == '1';
  AppTheme.themeModeNotifier.value =
      savedDark ? ThemeMode.dark : ThemeMode.light;

  runApp(const OnyxNebrasApp());
}

class OnyxNebrasApp extends StatelessWidget {
  const OnyxNebrasApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: AppTheme.themeModeNotifier,
      builder: (_, mode, __) {
        return MaterialApp(
          title: 'أونكس نبراس - Onyx Nebras Ultra ERP',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.lightTheme,
          darkTheme: AppTheme.darkTheme,
          themeMode: mode,
          builder: (context, child) {
            final mediaQuery = MediaQuery.of(context);
            return MediaQuery(
              data: mediaQuery.copyWith(
                textScaler: mediaQuery.textScaler.clamp(
                  minScaleFactor: 0.85,
                  maxScaleFactor: 1.08,
                ),
              ),
              child: child ?? const SizedBox.shrink(),
            );
          },
          home: const LoginScreen(),
        );
      },
    );
  }
}
