import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'core/constants/app_constants.dart';
import 'core/db/local_database.dart';
import 'core/i18n/app_localizations.dart';
import 'core/sync/supabase_service.dart';
import 'core/sync/sync_engine.dart';
import 'core/theme/app_theme.dart';
import 'features/activation/activation_screen.dart';
import 'features/auth/staff_login_screen.dart';
import 'features/shell/app_shell.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await LocalDatabase.instance.database;
  await AppLocalizations.loadFromDb();
  await SupabaseService.instance.initialize();
  await SyncEngine.instance.init();
  runApp(const OnyxNebrasApp());
}

class OnyxNebrasApp extends StatefulWidget {
  const OnyxNebrasApp({super.key});

  @override
  State<OnyxNebrasApp> createState() => _OnyxNebrasAppState();
}

class _OnyxNebrasAppState extends State<OnyxNebrasApp> {
  bool _loading = true;
  bool _activated = false;
  Map<String, dynamic>? _currentUser;
  String _lang = AppLocalizations.currentLanguage;

  @override
  void initState() {
    super.initState();
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    final String? act = await LocalDatabase.instance.getMeta('activation_status');
    final bool isAct = act == 'active' || act == 'trial';
    if (!mounted) return;
    setState(() {
      _activated = isAct;
      _lang = AppLocalizations.currentLanguage;
      _loading = false;
    });
  }

  Future<void> _toggleLanguage() async {
    await AppLocalizations.toggleLanguage();
    if (!mounted) return;
    setState(() {
      _lang = AppLocalizations.currentLanguage;
    });
  }

  void _onActivated() {
    setState(() {
      _activated = true;
    });
  }

  void _onLogin(Map<String, dynamic> user) {
    setState(() {
      _currentUser = user;
    });
  }

  void _onLogout() {
    setState(() {
      _currentUser = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final bool isAr = _lang == 'ar';
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: isAr ? AppConstants.appNameAr : AppConstants.appNameEn,
      theme: AppTheme.light(),
      locale: Locale(isAr ? 'ar' : 'en'),
      supportedLocales: const <Locale>[
        Locale('ar'),
        Locale('en'),
      ],
      localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      builder: (BuildContext context, Widget? child) {
        return Directionality(
          textDirection: isAr ? TextDirection.rtl : TextDirection.ltr,
          child: child ?? const SizedBox.shrink(),
        );
      },
      home: _buildHome(isAr),
    );
  }

  Widget _buildHome(bool isAr) {
    if (_loading) {
      return Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const CircularProgressIndicator(),
              const SizedBox(height: 16),
              Text(
                isAr ? 'جارٍ تشغيل أونكس نبراس...' : 'Starting Onyx Nebras ERP...',
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
              ),
            ],
          ),
        ),
      );
    }

    if (!_activated) {
      return ActivationScreen(
        onActivated: _onActivated,
        onToggleLanguage: _toggleLanguage,
      );
    }

    if (_currentUser == null) {
      return StaffLoginScreen(
        onLoginSuccess: _onLogin,
        onToggleLanguage: _toggleLanguage,
      );
    }

    return AppShell(
      currentUser: _currentUser!,
      onLogout: _onLogout,
      onToggleLanguage: _toggleLanguage,
    );
  }
}
