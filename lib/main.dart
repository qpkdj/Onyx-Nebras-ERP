import 'dart:io';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'theme/app_theme.dart';
import 'database/db_helper.dart';
import 'services/auto_backup_service.dart';
import 'screens/login_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  try {
    if (!kIsWeb &&
        (Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    }

    await DbHelper.instance.database;
    final settings = await DbHelper.instance.getAllSettings();
    final savedDark = '${settings['dark_mode'] ?? '0'}' == '1';
    AppTheme.themeModeNotifier.value =
        savedDark ? ThemeMode.dark : ThemeMode.light;
  } catch (e) {
    debugPrint('Startup initialization error: $e');
  }

  runApp(const OnyxNebrasApp());
}

class OnyxNebrasApp extends StatefulWidget {
  const OnyxNebrasApp({super.key});

  @override
  State<OnyxNebrasApp> createState() => _OnyxNebrasAppState();
}

class _OnyxNebrasAppState extends State<OnyxNebrasApp>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _safeAutoBackup(onClose: false);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _safeAutoBackup(onClose: true);
    }
  }

  void _safeAutoBackup({required bool onClose}) {
    try {
      AutoBackupService.instance.runIfDue(onClose: onClose);
    } catch (e) {
      debugPrint('AutoBackup error: $e');
    }
  }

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
                  maxScaleFactor: 1.05,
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
