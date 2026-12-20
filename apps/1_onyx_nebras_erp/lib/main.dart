import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'core/i18n/app_localizations.dart';
import 'core/local_db/local_database.dart';
import 'core/sync_engine/sync_engine.dart';
import 'features/activation/user_activation_screen.dart';
import 'features/auth/staff_login_screen.dart';
import 'features/permissions/staff_permissions_screen.dart';
import 'features/shell/app_shell.dart';
import 'features/shell/onyx_screen_router.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await LocalDatabase.instance.init();
  await LocaleController.instance.init();

  // أبقِ قيم Supabase.initialize الخاصة بمشروعك هنا أو مررها عبر --dart-define
  const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
  const supabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');
  if (supabaseUrl.isNotEmpty && supabaseAnonKey.isNotEmpty) {
    await Supabase.initialize(
      url: supabaseUrl,
      anonKey: supabaseAnonKey,
    );
  }

  runApp(const OnyxNebrasApp());
}

class OnyxNebrasApp extends StatelessWidget {
  const OnyxNebrasApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Locale>(
      valueListenable: LocaleController.instance.locale,
      builder: (context, currentLocale, _) {
        return MaterialApp(
          title: LocaleController.instance.tr('app_name'),
          debugShowCheckedModeBanner: false,
          locale: currentLocale,
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          themeMode: ThemeMode.dark,
          darkTheme: ThemeData.dark(useMaterial3: true).copyWith(
            colorScheme: ColorScheme.fromSeed(
              seedColor: Colors.amber,
              brightness: Brightness.dark,
            ),
            scaffoldBackgroundColor: const Color(0xFF101820),
          ),
          builder: (context, child) {
            return Directionality(
              textDirection: LocaleController.instance.direction,
              child: child ?? const SizedBox.shrink(),
            );
          },
          home: const _OnyxAppHost(),
        );
      },
    );
  }
}

class _OnyxAppHost extends StatefulWidget {
  const _OnyxAppHost();

  @override
  State<_OnyxAppHost> createState() => _OnyxAppHostState();
}

class _OnyxAppHostState extends State<_OnyxAppHost> {
  final _localDb = LocalDatabase.instance;

  AppLifecycleListener? _lifecycleListener;
  SyncEngine? _syncEngine;

  Map<String, dynamic>? _activationRecord;
  StaffSession? _staffSession;
  bool _initialDarkMode = true;
  bool _bootstrapped = false;

  @override
  void initState() {
    super.initState();
    _lifecycleListener = AppLifecycleListener(
      onDetach: () {
        _localDb.close(backupOnClose: true);
      },
    );
    _bootstrap();
  }

  @override
  void dispose() {
    _lifecycleListener?.dispose();
    _syncEngine?.dispose();
    super.dispose();
  }

  Future<void> _bootstrap() async {
    final savedDark = await _localDb.getMeta('dark_mode');
    final savedActivation = await _localDb.getSavedActivationRecord();

    if (savedActivation != null) {
      _setupSyncEngine(savedActivation);
    }

    if (!mounted) return;
    setState(() {
      _initialDarkMode = savedDark != 'false';
      _activationRecord = savedActivation;
      _bootstrapped = true;
    });
  }

  void _setupSyncEngine(Map<String, dynamic> activationRecord) {
    final tenantId = activationRecord['id']?.toString() ?? '';
    _syncEngine?.dispose();
    final engine = SyncEngine(tenantId: tenantId);
    _syncEngine = engine;
    unawaited(engine.startAutoSync());
  }

  Future<void> _handleActivated(Map<String, dynamic> record) async {
    await _localDb.saveActivationRecord(record);
    _setupSyncEngine(record);
    if (!mounted) return;
    setState(() {
      _activationRecord = record;
      _staffSession = null;
    });
  }

  void _handleSwitchUser() {
    setState(() => _staffSession = null);
  }

  @override
  Widget build(BuildContext context) {
    if (!_bootstrapped) {
      return const Scaffold(
        backgroundColor: Color(0xFF101820),
        body: Center(
          child: CircularProgressIndicator(color: Colors.amber),
        ),
      );
    }

    final activation = _activationRecord;
    final syncEngine = _syncEngine;

    if (activation == null || syncEngine == null) {
      return UserActivationScreen(onActivated: _handleActivated);
    }

    final session = _staffSession;
    if (session == null) {
      return StaffLoginScreen(
        activationRecord: activation,
        syncEngine: syncEngine,
        onAuthenticated: (authenticated) {
          setState(() => _staffSession = authenticated);
        },
      );
    }

    return ListenableBuilder(
      listenable: Listenable.merge([
        syncEngine.isOnline,
        syncEngine.pendingCount,
      ]),
      builder: (context, _) {
        return AppShell(
          activationRecord: activation,
          staffSession: session,
          onSwitchUser: _handleSwitchUser,
          isOnline: syncEngine.isOnline.value,
          pendingSyncCount: syncEngine.pendingCount.value,
          initialDarkMode: _initialDarkMode,
          onSyncNow: () async {
            await syncEngine.syncNow();
          },
          screenBuilder: (
            context,
            item,
            staffSession,
            activationRecord,
            openRouteById,
          ) {
            return buildOnyxScreen(
              context: context,
              item: item,
              session: staffSession,
              activation: activationRecord,
              syncEngine: syncEngine,
              openRouteById: openRouteById,
            );
          },
        );
      },
    );
  }
}
