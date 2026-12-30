import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'database/db_helper.dart';
import 'screens/activation_login_screen.dart';
import 'screens/login_screen.dart';
import 'services/auto_backup_service.dart';
import 'services/cloud_sync_service.dart';
import 'services/license_service.dart';
import 'theme/app_theme.dart';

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
    CloudSyncService.instance.stopAutoSync();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (CloudSyncService.instance.isAutoSyncRunning) {
        unawaited(CloudSyncService.instance.syncNow(silent: true));
      }
      return;
    }

    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _safeAutoBackup(onClose: true);
      if (CloudSyncService.instance.isAutoSyncRunning) {
        unawaited(CloudSyncService.instance.syncNow(silent: true));
      }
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
          home: LicenseGate(
            homeBuilder: (_) => const LoginScreen(),
          ),
        );
      },
    );
  }
}

class LicenseGate extends StatefulWidget {
  final Widget Function(LocalLicenseInfo license) homeBuilder;

  const LicenseGate({
    super.key,
    required this.homeBuilder,
  });

  @override
  State<LicenseGate> createState() => _LicenseGateState();
}

class _LicenseGateState extends State<LicenseGate> {
  bool _checking = true;
  bool _syncingInitial = false;
  LocalLicenseInfo? _license;
  String? _notice;
  String? _fatalError;

  @override
  void initState() {
    super.initState();
    _verifyLicense();
  }

  Future<void> _bootstrapCloudSync(
    LocalLicenseInfo license, {
    required bool waitBeforeEnter,
  }) async {
    if (!CloudSyncService.instance.isConfigured) {
      if (mounted) {
        setState(() {
          _license = license;
          _notice = null;
          _fatalError = null;
          _syncingInitial = false;
        });
      }
      return;
    }

    if (waitBeforeEnter) {
      if (mounted) {
        setState(() {
          _syncingInitial = true;
          _notice = null;
          _fatalError = null;
        });
      }
      try {
        await CloudSyncService.instance
            .syncNow(silent: true)
            .timeout(const Duration(seconds: 20));
      } catch (e) {
        debugPrint('Initial cloud sync error: $e');
      } finally {
        if (mounted) {
          setState(() {
            _license = license;
            _syncingInitial = false;
          });
        }
      }
      if (mounted) {
        CloudSyncService.instance.startAutoSync();
      }
      return;
    }

    CloudSyncService.instance.startAutoSync();
    unawaited(CloudSyncService.instance.syncNow(silent: true));
  }

  Future<void> _verifyLicense() async {
    if (mounted) {
      setState(() {
        _checking = true;
        _syncingInitial = false;
        _fatalError = null;
      });
    }

    try {
      final res = await LicenseService.checkStoredLicenseGate();
      if (!mounted) return;
      final activeLicense = (res.ok && res.license != null) ? res.license : null;

      setState(() {
        _checking = false;
        if (activeLicense != null) {
          _license = activeLicense;
          _notice = null;
        } else {
          _license = null;
          // لا نُظهر رسالة خطأ عند فتح النظام لأول مرة قبل التفعيل
          _notice = (res.status == 'missing' || res.message.isEmpty)
              ? null
              : res.message;
        }
      });

      if (activeLicense != null) {
        unawaited(_bootstrapCloudSync(activeLicense, waitBeforeEnter: false));
      } else {
        CloudSyncService.instance.stopAutoSync();
      }
    } catch (e) {
      debugPrint('License verification error: $e');
      CloudSyncService.instance.stopAutoSync();
      if (!mounted) return;
      setState(() {
        _checking = false;
        _syncingInitial = false;
        _license = null;
        _fatalError = 'تعذر فحص الترخيص بسبب خطأ داخلي في قاعدة البيانات: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final textColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;

    if (_checking || _syncingInitial) {
      return Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          backgroundColor: bgColor,
          body: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const CircularProgressIndicator(color: AppTheme.primaryTeal),
                const SizedBox(height: 16),
                Text(
                  _syncingInitial
                      ? 'جارٍ مزامنة بيانات المنشأة من السيرفر...'
                      : 'جارٍ التحقق من حالة الترخيص...',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.bold,
                    color: textColor,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    if (_fatalError != null) {
      return Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          backgroundColor: bgColor,
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.error_outline_rounded,
                    color: AppTheme.dangerRed,
                    size: 48,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    _fatalError!,
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 13, color: textColor),
                  ),
                  const SizedBox(height: 16),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.primaryTeal,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: _verifyLicense,
                    icon: const Icon(Icons.refresh_rounded),
                    label: const Text('إعادة المحاولة'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final activeLicense = _license;
    if (activeLicense != null) {
      return widget.homeBuilder(activeLicense);
    }

    return ActivationLoginScreen(
      key: ValueKey(_notice ?? 'activation_first_run'),
      initialNotice: _notice,
      onActivated: (license) {
        unawaited(_bootstrapCloudSync(license, waitBeforeEnter: true));
      },
    );
  }
}
