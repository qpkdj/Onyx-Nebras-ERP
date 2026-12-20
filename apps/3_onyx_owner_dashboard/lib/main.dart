import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'owner_utils.dart';
import 'screens/activations_review_screen.dart';
import 'screens/agents_management_screen.dart';
import 'screens/notifications_screen.dart';
import 'screens/owner_chat_screen.dart';

// تُمرَّر عند البناء عبر:
// --dart-define=SUPABASE_URL=https://xxxx.supabase.co
// --dart-define=SUPABASE_ANON_KEY=eyJ...
const String _supabaseUrl = String.fromEnvironment('SUPABASE_URL');
const String _supabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  bool configured = false;
  if (_supabaseUrl.trim().isNotEmpty && _supabaseAnonKey.trim().isNotEmpty) {
    await Supabase.initialize(
      url: _supabaseUrl.trim(),
      anonKey: _supabaseAnonKey.trim(),
    );
    configured = true;
  }

  runApp(OnyxOwnerApp(supabaseConfigured: configured));
}

class OnyxOwnerApp extends StatelessWidget {
  final bool supabaseConfigured;

  const OnyxOwnerApp({super.key, required this.supabaseConfigured});

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.dark(
      primary: OwnerColors.gold,
      onPrimary: Colors.black,
      secondary: OwnerColors.teal,
      onSecondary: Colors.black,
      surface: OwnerColors.surface,
      onSurface: OwnerColors.textPrimary,
      error: OwnerColors.danger,
    );

    return MaterialApp(
      title: 'لوحة تحكم أونكس نبراس',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        colorScheme: scheme,
        scaffoldBackgroundColor: OwnerColors.background,
        appBarTheme: const AppBarTheme(
          backgroundColor: OwnerColors.surface,
          foregroundColor: OwnerColors.textPrimary,
          elevation: 0,
          centerTitle: false,
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: OwnerColors.surfaceLight,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: OwnerColors.border),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: OwnerColors.border),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: OwnerColors.gold, width: 1.5),
          ),
        ),
        snackBarTheme: const SnackBarThemeData(
          backgroundColor: OwnerColors.surfaceLight,
          contentTextStyle: TextStyle(color: OwnerColors.textPrimary),
        ),
      ),
      builder: (context, child) => Directionality(
        textDirection: TextDirection.rtl,
        child: child ?? const SizedBox.shrink(),
      ),
      home: supabaseConfigured
          ? const OwnerAuthGate()
          : const _MissingConfigScreen(),
    );
  }
}

class _MissingConfigScreen extends StatelessWidget {
  const _MissingConfigScreen();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: OwnerColors.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: OwnerColors.warning),
            ),
            child: const Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.settings_rounded, color: OwnerColors.warning, size: 44),
                SizedBox(height: 12),
                Text(
                  'إعدادات Supabase غير مضبوطة',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
                SizedBox(height: 8),
                Text(
                  'مرّر المتغيرين SUPABASE_URL وSUPABASE_ANON_KEY عند البناء عبر --dart-define أو داخل ملف بناء التطبيق.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: OwnerColors.textMuted),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class OwnerAuthGate extends StatefulWidget {
  const OwnerAuthGate({super.key});

  @override
  State<OwnerAuthGate> createState() => _OwnerAuthGateState();
}

class _OwnerAuthGateState extends State<OwnerAuthGate> {
  final _supabase = Supabase.instance.client;
  late final Stream<AuthState> _authStream;

  @override
  void initState() {
    super.initState();
    _authStream = _supabase.auth.onAuthStateChange;
  }

  Future?> _fetchOwnerProfile(String userId) async {
    final row = await _supabase
        .from('agents')
        .select('id, full_name_ar, full_name, role, is_active')
        .eq('auth_user_id', userId)
        .maybeSingle();
    if (row == null) return null;
    if (row['role']?.toString() != 'owner' || row['is_active'] != true) {
      return null;
    }
    return Map<String, dynamic>.from(row);
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<AuthState>(
      stream: _authStream,
      builder: (context, _) {
        final session = _supabase.auth.currentSession;
        if (session == null) {
          return const OwnerLoginScreen();
        }

        return FutureBuilder?>(
          future: _fetchOwnerProfile(session.user.id),
          builder: (context, snap) {
            if (snap.connectionState == ConnectionState.waiting) {
              return const Scaffold(
                body: Center(child: CircularProgressIndicator()),
              );
            }
            if (snap.hasError) {
              return _UnauthorizedScreen(
                message: 'تعذّر التحقق من صلاحية الحساب: ${snap.error}',
                onSignOut: () => _supabase.auth.signOut(),
              );
            }
            final owner = snap.data;
            if (owner == null) {
              return _UnauthorizedScreen(
                message:
                    'هذا الحساب لا يملك صلاحية المطور (role = owner وis_active = true) داخل جدول agents.',
                onSignOut: () => _supabase.auth.signOut(),
              );
            }
            return OwnerHomeShell(ownerProfile: owner);
          },
        );
      },
    );
  }
}

class _UnauthorizedScreen extends StatelessWidget {
  final String message;
  final Future<void> Function() onSignOut;

  const _UnauthorizedScreen({required this.message, required this.onSignOut});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.lock_rounded, color: OwnerColors.danger, size: 52),
              const SizedBox(height: 12),
              const Text(
                'صلاحية غير مصرح بها',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Text(
                message,
                textAlign: TextAlign.center,
                style: const TextStyle(color: OwnerColors.textMuted),
              ),
              const SizedBox(height: 20),
              ElevatedButton.icon(
                onPressed: onSignOut,
                icon: const Icon(Icons.logout_rounded),
                label: const Text('تسجيل الخروج'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class OwnerLoginScreen extends StatefulWidget {
  const OwnerLoginScreen({super.key});

  @override
  State<OwnerLoginScreen> createState() => _OwnerLoginScreenState();
}

class _OwnerLoginScreenState extends State<OwnerLoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _emailCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  bool _loading = false;
  bool _obscure = true;
  String? _error;

  @override
  void dispose() {
    _emailCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }

  Future<void> _signIn() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await Supabase.instance.client.auth.signInWithPassword(
        email: _emailCtrl.text.trim(),
        password: _passCtrl.text,
      );
    } on AuthException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: OwnerColors.surface,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: OwnerColors.border),
                ),
                child: Form(
                  key: _formKey,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(18),
                        child: Image.asset(
                          'lib/logo/owner_icon.jpeg',
                          package: 'onyx_core',
                          width: 78,
                          height: 78,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => const Icon(
                            Icons.admin_panel_settings_rounded,
                            size: 64,
                            color: OwnerColors.gold,
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      const Text(
                        'لوحة تحكم المطور',
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'أونكس نبراس — إدارة الموزعين والمستخدمين',
                        style: TextStyle(color: OwnerColors.textMuted),
                      ),
                      const SizedBox(height: 24),
                      TextFormField(
                        controller: _emailCtrl,
                        keyboardType: TextInputType.emailAddress,
                        decoration: const InputDecoration(
                          labelText: 'البريد الإلكتروني',
                          prefixIcon: Icon(Icons.email_rounded),
                        ),
                        validator: (v) => (v == null || !v.contains('@'))
                            ? 'أدخل بريداً إلكترونياً صحيحاً'
                            : null,
                      ),
                      const SizedBox(height: 14),
                      TextFormField(
                        controller: _passCtrl,
                        obscureText: _obscure,
                        decoration: InputDecoration(
                          labelText: 'كلمة المرور',
                          prefixIcon: const Icon(Icons.lock_rounded),
                          suffixIcon: IconButton(
                            onPressed: () =>
                                setState(() => _obscure = !_obscure),
                            icon: Icon(
                              _obscure
                                  ? Icons.visibility_rounded
                                  : Icons.visibility_off_rounded,
                            ),
                          ),
                        ),
                        validator: (v) => (v == null || v.length < 6)
                            ? 'كلمة المرور قصيرة'
                            : null,
                      ),
                      if (_error != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          _error!,
                          style: const TextStyle(color: OwnerColors.danger),
                          textAlign: TextAlign.center,
                        ),
                      ],
                      const SizedBox(height: 20),
                      SizedBox(
                        width: double.infinity,
                        height: 48,
                        child: FilledButton(
                          onPressed: _loading ? null : _signIn,
                          child: _loading
                              ? const SizedBox(
                                  width: 22,
                                  height: 22,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Text(
                                  'دخول إلى لوحة المطور',
                                  style: TextStyle(fontWeight: FontWeight.bold),
                                ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class OwnerHomeShell extends StatefulWidget {
  final Map<String, dynamic> ownerProfile;

  const OwnerHomeShell({super.key, required this.ownerProfile});

  @override
  State<OwnerHomeShell> createState() => _OwnerHomeShellState();
}

class _OwnerHomeShellState extends State<OwnerHomeShell>
    with WidgetsBindingObserver {
  final _supabase = Supabase.instance.client;

  int _selectedIndex = 0;
  String? _focusedActivationId;
  Timer? _heartbeatTimer;

  late final Stream<List>> _notificationsStream;
  late final Stream<List>> _chatStream;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    _notificationsStream = _supabase
        .from('owner_notifications')
        .stream(primaryKey: ['id'])
        .order('created_at', ascending: false);

    _chatStream = _supabase
        .from('chat_messages')
        .stream(primaryKey: ['id'])
        .order('created_at', ascending: false);

    _sendHeartbeat(true);
    _heartbeatTimer = Timer.periodic(
      const Duration(minutes: 2),
      (_) => _sendHeartbeat(true),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _sendHeartbeat(true);
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _sendHeartbeat(false);
    }
  }

  Future<void> _sendHeartbeat(bool online) async {
    try {
      await _supabase.rpc('agent_heartbeat', params: {'p_online': online});
    } catch (_) {
      // تجاهل الأخطاء العابرة للشبكة
    }
  }

  @override
  void dispose() {
    _heartbeatTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _openChatForAgent(String agentId, {String? agentName}) async {
    String displayName = agentName ?? 'موزع';
    if (agentName == null || agentName.trim().isEmpty) {
      try {
        final row = await _supabase
            .from('agents')
            .select('full_name_ar, full_name')
            .eq('id', agentId)
            .maybeSingle();
        if (row != null) {
          displayName =
              (row['full_name_ar'] ?? row['full_name'] ?? 'موزع').toString();
        }
      } catch (_) {}
    }

    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => OwnerChatConversationScreen(
          agentId: agentId,
          agentName: displayName,
        ),
      ),
    );
  }

  void _openActivation(String activationId) {
    setState(() {
      _focusedActivationId = activationId;
      _selectedIndex = 1;
    });
  }

  Widget _badgeIcon(IconData icon, int count) {
    if (count <= 0) return Icon(icon);
    return Badge(
      label: Text(count > 99 ? '99+' : '$count'),
      backgroundColor: OwnerColors.danger,
      child: Icon(icon),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ownerName = (widget.ownerProfile['full_name_ar'] ??
            widget.ownerProfile['full_name'] ??
            'المطور')
        .toString();

    final pages = <Widget>[
      NotificationsScreen(
        onOpenActivation: _openActivation,
        onOpenAgentChat: (agentId) => _openChatForAgent(agentId),
      ),
      ActivationsReviewScreen(
        focusedActivationId: _focusedActivationId,
        onClearFocus: () {
          if (_focusedActivationId != null) {
            setState(() => _focusedActivationId = null);
          }
        },
      ),
      AgentsManagementScreen(
        onOpenAgentChat: (agentId, agentName) =>
            _openChatForAgent(agentId, agentName: agentName),
      ),
      OwnerChatListScreen(
        onOpenAgentChat: (agentId, agentName) =>
            _openChatForAgent(agentId, agentName: agentName),
      ),
    ];

    return StreamBuilder<List>>(
      stream: _notificationsStream,
      builder: (context, notifSnap) {
        final unreadNotifs = (notifSnap.data ?? const [])
            .where((n) => n['is_read'] != true)
            .length;

        return StreamBuilder<List>>(
          stream: _chatStream,
          builder: (context, chatSnap) {
            final unreadChats = (chatSnap.data ?? const [])
                .where(
                  (m) =>
                      m['sender_role']?.toString() == 'agent' &&
                      m['is_read'] != true,
                )
                .length;

            return Scaffold(
              appBar: AppBar(
                title: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'أونكس نبراس — المطور',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Text(
                      ownerName,
                      style: const TextStyle(
                        fontSize: 12,
                        color: OwnerColors.gold,
                      ),
                    ),
                  ],
                ),
                actions: [
                  IconButton(
                    tooltip: 'تسجيل الخروج',
                    onPressed: () async {
                      await _sendHeartbeat(false);
                      await _supabase.auth.signOut();
                    },
                    icon: const Icon(Icons.logout_rounded),
                  ),
                ],
              ),
              body: IndexedStack(index: _selectedIndex, children: pages),
              bottomNavigationBar: NavigationBar(
                selectedIndex: _selectedIndex,
                backgroundColor: OwnerColors.surface,
                indicatorColor: OwnerColors.gold.withAlpha(45),
                onDestinationSelected: (index) {
                  setState(() => _selectedIndex = index);
                },
                destinations: [
                  NavigationDestination(
                    icon: _badgeIcon(Icons.notifications_outlined, unreadNotifs),
                    selectedIcon:
                        _badgeIcon(Icons.notifications_rounded, unreadNotifs),
                    label: 'الإشعارات',
                  ),
                  const NavigationDestination(
                    icon: Icon(Icons.verified_user_outlined),
                    selectedIcon: Icon(Icons.verified_user_rounded),
                    label: 'المستخدمون',
                  ),
                  const NavigationDestination(
                    icon: Icon(Icons.people_alt_outlined),
                    selectedIcon: Icon(Icons.people_alt_rounded),
                    label: 'الموزعون',
                  ),
                  NavigationDestination(
                    icon: _badgeIcon(Icons.chat_outlined, unreadChats),
                    selectedIcon: _badgeIcon(Icons.chat_rounded, unreadChats),
                    label: 'المراسلة',
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}
