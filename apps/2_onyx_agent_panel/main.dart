import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:onyx_core/phone_smart_parser.dart';
import 'package:onyx_core/sectors_config.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// تُمرَّر تلقائياً عند البناء عبر GitHub Actions:
// --dart-define=SUPABASE_URL=...
// --dart-define=SUPABASE_ANON_KEY=...
const String _supabaseUrl = String.fromEnvironment('SUPABASE_URL');
const String _supabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');

const List<String> _sectorIds = <String>[
  'mobile_electronics',
  'supermarket',
  'household_goods',
  'workshops_heavy',
  'apparel_fashion',
  'pharmacies_hospitals',
  'libraries_stationery',
  'cosmetics_perfumes',
];

class _AgentColors {
  _AgentColors._();

  static const Color background = Color(0xFF0B1117);
  static const Color surface = Color(0xFF141C26);
  static const Color surfaceLight = Color(0xFF1D2735);
  static const Color gold = Color(0xFFD4AF37);
  static const Color teal = Color(0xFF00BFA5);
  static const Color danger = Color(0xFFEF5350);
  static const Color warning = Color(0xFFFFB300);
  static const Color textPrimary = Color(0xFFF3F6FA);
  static const Color textMuted = Color(0xFF90A0B5);
  static const Color border = Color(0xFF263344);
}

String _formatDateTime(dynamic raw) {
  if (raw == null) return '-';
  final parsed = DateTime.tryParse(raw.toString());
  if (parsed == null) return raw.toString();
  final local = parsed.toLocal();
  final y = local.year.toString().padLeft(4, '0');
  final m = local.month.toString().padLeft(2, '0');
  final d = local.day.toString().padLeft(2, '0');
  final hh = local.hour.toString().padLeft(2, '0');
  final mm = local.minute.toString().padLeft(2, '0');
  return '$y-$m-$d  $hh:$mm';
}

String _resolveStatus(Map<String, dynamic> row) {
  final raw = row['status']?.toString().trim().toLowerCase() ?? '';
  if (raw.isNotEmpty) return raw;
  final serial = row['license_serial']?.toString().trim() ?? '';
  return serial.isNotEmpty ? 'active' : 'pending';
}

String _statusLabelAr(String status) {
  switch (status.toLowerCase()) {
    case 'active':
      return 'نشط';
    case 'suspended':
      return 'موقوف مؤقتاً';
    case 'revoked':
      return 'ملغى';
    case 'expired':
      return 'منتهي';
    default:
      return 'قيد المراجعة';
  }
}

Color _statusColor(String status) {
  switch (status.toLowerCase()) {
    case 'active':
      return _AgentColors.teal;
    case 'suspended':
      return _AgentColors.warning;
    case 'revoked':
    case 'expired':
      return _AgentColors.danger;
    default:
      return const Color(0xFF42A5F5);
  }
}

String? _normalizeKycPath(String? raw) {
  if (raw == null) return null;
  var path = raw.trim();
  if (path.isEmpty) return null;
  while (path.startsWith('/')) {
    path = path.substring(1);
  }
  const prefix = 'kyc_documents/';
  if (path.startsWith(prefix)) {
    path = path.substring(prefix.length);
  }
  return path.isEmpty ? null : path;
}

String _extractFunctionError(Object error) {
  if (error is FunctionException) {
    final details = error.details;
    if (details is Map && details['error'] != null) {
      return details['error'].toString();
    }
    if (details != null && details.toString().trim().isNotEmpty) {
      return details.toString();
    }
    return error.reasonPhrase ?? 'خطأ من الخادم (${error.status})';
  }
  return error.toString();
}

Future<void> _copyWithSnack(
  BuildContext context,
  String text,
  String message,
) async {
  await Clipboard.setData(ClipboardData(text: text));
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(message),
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 2),
    ),
  );
}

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

  runApp(OnyxAgentApp(supabaseConfigured: configured));
}

class OnyxAgentApp extends StatelessWidget {
  final bool supabaseConfigured;

  const OnyxAgentApp({super.key, required this.supabaseConfigured});

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.dark(
      primary: _AgentColors.gold,
      onPrimary: Colors.black,
      secondary: _AgentColors.teal,
      onSecondary: Colors.black,
      surface: _AgentColors.surface,
      onSurface: _AgentColors.textPrimary,
      error: _AgentColors.danger,
    );

    return MaterialApp(
      title: 'لوحة الموزع — أونكس نبراس',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        colorScheme: scheme,
        scaffoldBackgroundColor: _AgentColors.background,
        appBarTheme: const AppBarTheme(
          backgroundColor: _AgentColors.surface,
          foregroundColor: _AgentColors.textPrimary,
          elevation: 0,
          centerTitle: false,
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: _AgentColors.surfaceLight,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: _AgentColors.border),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: _AgentColors.border),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: _AgentColors.gold, width: 1.5),
          ),
        ),
        snackBarTheme: const SnackBarThemeData(
          backgroundColor: _AgentColors.surfaceLight,
          contentTextStyle: TextStyle(color: _AgentColors.textPrimary),
        ),
      ),
      builder: (context, child) => Directionality(
        textDirection: TextDirection.rtl,
        child: child ?? const SizedBox.shrink(),
      ),
      home: supabaseConfigured
          ? const AgentAuthGate()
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
              color: _AgentColors.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: _AgentColors.warning),
            ),
            child: const Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.settings_rounded, color: _AgentColors.warning, size: 44),
                SizedBox(height: 12),
                Text(
                  'إعدادات Supabase غير مضبوطة',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
                SizedBox(height: 8),
                Text(
                  'مرّر SUPABASE_URL وSUPABASE_ANON_KEY عند البناء عبر --dart-define أو عبر GitHub Repository Secrets.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: _AgentColors.textMuted),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// =============================================================================
// بوابة التحقق من هوية الموزع
// =============================================================================

class AgentAuthGate extends StatefulWidget {
  const AgentAuthGate({super.key});

  @override
  State<AgentAuthGate> createState() => _AgentAuthGateState();
}

class _AgentAuthGateState extends State<AgentAuthGate> {
  final _supabase = Supabase.instance.client;
  late final Stream<AuthState> _authStream;

  @override
  void initState() {
    super.initState();
    _authStream = _supabase.auth.onAuthStateChange;
  }

  Future?> _fetchAgentProfile(String userId) async {
    final row = await _supabase
        .from('agents')
        .select()
        .eq('auth_user_id', userId)
        .maybeSingle();
    if (row == null) return null;
    return Map<String, dynamic>.from(row);
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<AuthState>(
      stream: _authStream,
      builder: (context, _) {
        final session = _supabase.auth.currentSession;
        if (session == null) {
          return const AgentLoginScreen();
        }

        return FutureBuilder?>(
          future: _fetchAgentProfile(session.user.id),
          builder: (context, snap) {
            if (snap.connectionState == ConnectionState.waiting) {
              return const Scaffold(
                body: Center(child: CircularProgressIndicator()),
              );
            }
            if (snap.hasError) {
              return _BlockedAgentScreen(
                title: 'تعذّر التحقق من الحساب',
                message: snap.error.toString(),
                onSignOut: () => _supabase.auth.signOut(),
              );
            }

            final agent = snap.data;
            if (agent == null) {
              return _BlockedAgentScreen(
                title: 'الحساب غير مرتبط بسجل موزع',
                message:
                    'تواصل مع المطور لربط معرّف حسابك (auth_user_id) داخل جدول الموزعين في النظام.',
                onSignOut: () => _supabase.auth.signOut(),
              );
            }

            if (agent['is_active'] != true) {
              return _BlockedAgentScreen(
                title: 'الحساب موقوف مؤقتاً',
                message:
                    'تم إيقاف هذا الحساب من قبل المطور. يرجى التواصل مع الإدارة لإعادة التفعيل.',
                onSignOut: () => _supabase.auth.signOut(),
              );
            }

            return AgentHomeShell(initialAgent: agent);
          },
        );
      },
    );
  }
}

class _BlockedAgentScreen extends StatelessWidget {
  final String title;
  final String message;
  final Future<void> Function() onSignOut;

  const _BlockedAgentScreen({
    required this.title,
    required this.message,
    required this.onSignOut,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.lock_rounded, color: _AgentColors.danger, size: 52),
              const SizedBox(height: 12),
              Text(
                title,
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              Text(
                message,
                textAlign: TextAlign.center,
                style: const TextStyle(color: _AgentColors.textMuted),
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

class AgentLoginScreen extends StatefulWidget {
  const AgentLoginScreen({super.key});

  @override
  State<AgentLoginScreen> createState() => _AgentLoginScreenState();
}

class _AgentLoginScreenState extends State<AgentLoginScreen> {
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
                  color: _AgentColors.surface,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: _AgentColors.border),
                ),
                child: Form(
                  key: _formKey,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(18),
                        child: Image.asset(
                          'lib/logo/agent_icon.jpeg',
                          package: 'onyx_core',
                          width: 78,
                          height: 78,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => Container(
                            width: 78,
                            height: 78,
                            color: _AgentColors.teal.withAlpha(35),
                            child: const Icon(
                              Icons.storefront_rounded,
                              size: 46,
                              color: _AgentColors.teal,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      const Text(
                        'بوابة الموزعين والوكلاء',
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'أونكس نبراس — إصدار التفعيلات ومراسلة المطور',
                        style: TextStyle(color: _AgentColors.textMuted),
                        textAlign: TextAlign.center,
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
                          style: const TextStyle(color: _AgentColors.danger),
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
                                  'تسجيل الدخول',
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

// =============================================================================
// الهيكل الرئيسي للوحة الموزع (3 تبويبات مع Realtime)
// =============================================================================

class AgentHomeShell extends StatefulWidget {
  final Map<String, dynamic> initialAgent;

  const AgentHomeShell({super.key, required this.initialAgent});

  @override
  State<AgentHomeShell> createState() => _AgentHomeShellState();
}

class _AgentHomeShellState extends State<AgentHomeShell>
    with WidgetsBindingObserver {
  final _supabase = Supabase.instance.client;

  late final String _agentId;
  late final Stream<List>> _agentRowStream;
  late final Stream<List>> _chatStream;

  Timer? _heartbeatTimer;
  int _selectedIndex = 0;
  DateTime? _lastViewedChatAt;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    _agentId = widget.initialAgent['id'].toString();
    _agentRowStream = _supabase
        .from('agents')
        .stream(primaryKey: ['id'])
        .eq('id', _agentId);

    _chatStream = _supabase
        .from('chat_messages')
        .stream(primaryKey: ['id'])
        .eq('agent_id', _agentId)
        .order('created_at', ascending: true);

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
      // تجاهل أخطاء الشبكة المؤقتة
    }
  }

  Future<void> _markChatReadIfSupported() async {
    _lastViewedChatAt = DateTime.now().toUtc();
    try {
      await _supabase.rpc('mark_agent_chat_read');
    } catch (_) {
      // يعمل الإخفاء المحلي للشارة طوال الجلسة حتى لو لم تُنفَّذ دالة RPC بعد
    }
  }

  @override
  void dispose() {
    _heartbeatTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Widget _badgeIcon(IconData icon, int count) {
    if (count <= 0) return Icon(icon);
    return Badge(
      label: Text(count > 99 ? '99+' : '$count'),
      backgroundColor: _AgentColors.danger,
      child: Icon(icon),
    );
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List>>(
      stream: _agentRowStream,
      builder: (context, agentSnap) {
        final agent = (agentSnap.data != null && agentSnap.data!.isNotEmpty)
            ? agentSnap.data!.first
            : widget.initialAgent;

        if (agent['is_active'] != true) {
          return _BlockedAgentScreen(
            title: 'تم إيقاف هذا الحساب',
            message:
                'أوقف المطور صلاحية هذا الموزع. تواصل معه عبر القناة المعتمدة لإعادة التفعيل.',
            onSignOut: () async {
              await _sendHeartbeat(false);
              await _supabase.auth.signOut();
            },
          );
        }

        final name =
            (agent['full_name_ar'] ?? agent['full_name'] ?? 'موزع').toString();
        final code = (agent['agent_code'] ?? '-').toString();

        return StreamBuilder<List>>(
          stream: _chatStream,
          builder: (context, chatSnap) {
            final messages = chatSnap.data ?? const >[];

            final unreadFromOwner = messages.where((m) {
              if (m['sender_role']?.toString() != 'owner') return false;
              if (m['is_read'] == true) return false;
              if (_selectedIndex == 2) return false;
              final dt = DateTime.tryParse(m['created_at']?.toString() ?? '');
              if (_lastViewedChatAt != null &&
                  dt != null &&
                  !dt.toUtc().isAfter(_lastViewedChatAt!)) {
                return false;
              }
              return true;
            }).length;

            final pages = <Widget>[
              _NewActivationTab(
                agent: agent,
                onOpenMyActivations: () => setState(() => _selectedIndex = 1),
              ),
              _MyActivationsTab(agentId: _agentId),
              _AgentChatTab(
                agentId: _agentId,
                messages: messages,
                onOpened: _markChatReadIfSupported,
              ),
            ];

            return Scaffold(
              appBar: AppBar(
                title: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'أونكس نبراس — لوحة الموزع',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Text(
                      '$name • $code',
                      style: const TextStyle(
                        fontSize: 12,
                        color: _AgentColors.gold,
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
                backgroundColor: _AgentColors.surface,
                indicatorColor: _AgentColors.gold.withAlpha(45),
                onDestinationSelected: (index) {
                  setState(() => _selectedIndex = index);
                  if (index == 2) {
                    _markChatReadIfSupported();
                  }
                },
                destinations: [
                  const NavigationDestination(
                    icon: Icon(Icons.vpn_key_outlined),
                    selectedIcon: Icon(Icons.vpn_key_rounded),
                    label: 'تفعيل جديد',
                  ),
                  const NavigationDestination(
                    icon: Icon(Icons.devices_outlined),
                    selectedIcon: Icon(Icons.devices_rounded),
                    label: 'تفعيلاتي',
                  ),
                  NavigationDestination(
                    icon: _badgeIcon(Icons.chat_outlined, unreadFromOwner),
                    selectedIcon: _badgeIcon(Icons.chat_rounded, unreadFromOwner),
                    label: 'المطور',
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

// =============================================================================
// 1) تبويب إصدار تفعيل جديد وتوليد السريال عبر license_generator
// =============================================================================

class _NewActivationTab extends StatefulWidget {
  final Map<String, dynamic> agent;
  final VoidCallback onOpenMyActivations;

  const _NewActivationTab({
    required this.agent,
    required this.onOpenMyActivations,
  });

  @override
  State<_NewActivationTab> createState() => _NewActivationTabState();
}

class _NewActivationTabState extends State<_NewActivationTab> {
  final _supabase = Supabase.instance.client;
  final _formKey = GlobalKey<FormState>();

  final _companyCtrl = TextEditingController();
  final _fullNameCtrl = TextEditingController();
  final _nationalIdCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _googleCtrl = TextEditingController();
  final _hwidCtrl = TextEditingController();
  final _frontPathCtrl = TextEditingController();
  final _backPathCtrl = TextEditingController();

  String _sectorId = _sectorIds.first;
  String _platform = 'android';
  int _expiresInDays = 0; // 0 = ترخيص دائم
  bool _sendToChat = true;
  bool _submitting = false;
  bool _showKycPaths = false;

  @override
  void dispose() {
    _companyCtrl.dispose();
    _fullNameCtrl.dispose();
    _nationalIdCtrl.dispose();
    _phoneCtrl.dispose();
    _googleCtrl.dispose();
    _hwidCtrl.dispose();
    _frontPathCtrl.dispose();
    _backPathCtrl.dispose();
    super.dispose();
  }

  Future<void> _pasteHwid() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final raw = data?.text?.trim() ?? '';
    if (raw.isEmpty) return;
    setState(() {
      _hwidCtrl.text = raw.toUpperCase().replaceAll(RegExp(r'\s+'), '');
    });
  }

  String? _validateKycPathInput(String? value) {
    final clean = _normalizeKycPath(value);
    if (clean == null) return null;
    if (clean.startsWith('http://') ||
        clean.startsWith('https://') ||
        clean.contains('..')) {
      return 'استخدم المسار النسبي داخل kyc_documents فقط';
    }
    final isOwner = widget.agent['role']?.toString() == 'owner';
    final agentId = widget.agent['id']?.toString() ?? '';
    if (!isOwner && !clean.startsWith('$agentId/')) {
      return 'يجب أن يبدأ المسار بـ $agentId/';
    }
    return null;
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;

    final isOwner = widget.agent['role']?.toString() == 'owner';
    final used = (widget.agent['licenses_used'] as num?)?.toInt() ?? 0;
    final quota = (widget.agent['license_quota'] as num?)?.toInt() ?? 0;
    if (!isOwner && used >= quota) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('انتهت حصة التفعيلات الخاصة بك. راسل المطور لزيادتها.'),
        ),
      );
      return;
    }

    final defaultIso =
        (widget.agent['country_iso']?.toString().trim().isNotEmpty ?? false)
            ? widget.agent['country_iso'].toString().trim()
            : 'YE';
    final parsedPhone = PhoneSmartParser.parse(
      _phoneCtrl.text.trim(),
      defaultIso: defaultIso,
    );

    final hwid = _hwidCtrl.text.trim().toUpperCase().replaceAll(RegExp(r'\s+'), '');
    final frontPath = _normalizeKycPath(_frontPathCtrl.text);
    final backPath = _normalizeKycPath(_backPathCtrl.text);

    setState(() => _submitting = true);
    try {
      final res = await _supabase.functions.invoke(
        'license_generator',
        body: {
          'action': 'generate',
          'device_hwid': hwid,
          'platform': _platform,
          'sector_id': _sectorId,
          'company_name': _companyCtrl.text.trim().isEmpty
              ? _fullNameCtrl.text.trim()
              : _companyCtrl.text.trim(),
          'full_name_id': _fullNameCtrl.text.trim(),
          'national_id': _nationalIdCtrl.text.trim().isEmpty
              ? null
              : _nationalIdCtrl.text.trim(),
          'id_front_url': frontPath,
          'id_back_url': backPath,
          'country_code': parsedPhone.dialCode,
          'phone_number': parsedPhone.nationalNumber,
          'google_account': _googleCtrl.text.trim().isEmpty
              ? null
              : _googleCtrl.text.trim(),
          if (_expiresInDays > 0) 'expires_in_days': _expiresInDays,
          'send_to_chat': _sendToChat,
        },
      );

      final data = res.data;
      if (data is! Map) {
        throw Exception('استجابة غير متوقعة من الخادم');
      }

      final serial = data['license_serial']?.toString() ?? '';
      final alreadyExisted = data['already_existed'] == true;

      if (!mounted) return;
      await _showSerialResultDialog(
        serial: serial,
        hwid: hwid,
        alreadyExisted: alreadyExisted,
      );

      if (!alreadyExisted) {
        _companyCtrl.clear();
        _fullNameCtrl.clear();
        _nationalIdCtrl.clear();
        _phoneCtrl.clear();
        _googleCtrl.clear();
        _hwidCtrl.clear();
        _frontPathCtrl.clear();
        _backPathCtrl.clear();
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('فشل إصدار السريال: ${_extractFunctionError(e)}'),
          duration: const Duration(seconds: 4),
        ),
      );
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _showSerialResultDialog({
    required String serial,
    required String hwid,
    required bool alreadyExisted,
  }) async {
    await showDialog(
      context: context,
      builder: (_) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: _AgentColors.surface,
          title: Row(
            children: [
              Icon(
                alreadyExisted ? Icons.info_rounded : Icons.verified_rounded,
                color: alreadyExisted ? _AgentColors.warning : _AgentColors.teal,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  alreadyExisted
                      ? 'الجهاز مفعّل مسبقاً'
                      : 'تم توليد السريال بنجاح',
                  style: const TextStyle(fontSize: 17),
                ),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                alreadyExisted
                    ? 'تم العثور على ترخيص مسجّل لنفس بصمة الجهاز والمنصة:'
                    : 'سلّم هذا السريال للعميل. تم إرسال إشعار للمطور لمراجعة التوثيق.',
                style: const TextStyle(
                  color: _AgentColors.textMuted,
                  fontSize: 13,
                ),
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: _AgentColors.gold.withAlpha(28),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: _AgentColors.gold),
                ),
                child: SelectableText(
                  serial.isEmpty ? '-' : serial,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1.1,
                    color: _AgentColors.gold,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'HWID: $hwid',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 11,
                  color: _AgentColors.textMuted,
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.of(context).pop();
                widget.onOpenMyActivations();
              },
              child: const Text('عرض تفعيلاتي'),
            ),
            FilledButton.icon(
              onPressed: () async {
                await _copyWithSnack(
                  context,
                  serial,
                  'تم نسخ السريال: $serial',
                );
              },
              icon: const Icon(Icons.copy_rounded, size: 18),
              label: const Text('نسخ السريال'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final agent = widget.agent;
    final isOwner = agent['role']?.toString() == 'owner';
    final used = (agent['licenses_used'] as num?)?.toInt() ?? 0;
    final quota = (agent['license_quota'] as num?)?.toInt() ?? 0;
    final remaining = (quota - used) < 0 ? 0 : (quota - used);
    final ratio =
        (!isOwner && quota > 0) ? (used / quota).clamp(0.0, 1.0) : 0.0;
    final agentId = agent['id']?.toString() ?? '';

    return SingleChildScrollView(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // بطاقة الحصة والرصيد
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: _AgentColors.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: (!isOwner && remaining == 0)
                    ? _AgentColors.danger
                    : _AgentColors.gold.withAlpha(110),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.workspace_premium_rounded,
                        color: _AgentColors.gold),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        isOwner
                            ? 'وضع المطور (حصة غير محدودة)'
                            : 'حصة التفعيلات: $used / $quota',
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 15,
                        ),
                      ),
                    ),
                    if (!isOwner)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: (remaining == 0
                                  ? _AgentColors.danger
                                  : _AgentColors.teal)
                              .withAlpha(35),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          'المتبقي: $remaining',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: remaining == 0
                                ? _AgentColors.danger
                                : _AgentColors.teal,
                          ),
                        ),
                      ),
                  ],
                ),
                if (!isOwner) ...[
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: LinearProgressIndicator(
                      value: ratio,
                      minHeight: 7,
                      backgroundColor: _AgentColors.surfaceLight,
                      color: remaining == 0
                          ? _AgentColors.danger
                          : _AgentColors.gold,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 14),

          // نموذج التفعيل
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: _AgentColors.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: _AgentColors.border),
            ),
            child: Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'بيانات العميل والجهاز',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: _AgentColors.gold,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _companyCtrl,
                    decoration: const InputDecoration(
                      labelText: 'اسم المحل / المنشأة (اختياري)',
                      prefixIcon: Icon(Icons.store_rounded),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _fullNameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'الاسم الكامل حسب الهوية *',
                      prefixIcon: Icon(Icons.person_rounded),
                    ),
                    validator: (v) =>
                        (v == null || v.trim().length < 3)
                            ? 'أدخل الاسم الكامل للعميل'
                            : null,
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _nationalIdCtrl,
                    decoration: const InputDecoration(
                      labelText: 'رقم الهوية أو الجواز (اختياري)',
                      prefixIcon: Icon(Icons.badge_rounded),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _phoneCtrl,
                    keyboardType: TextInputType.phone,
                    decoration: const InputDecoration(
                      labelText: 'رقم هاتف العميل (يدعم +967 أو المحلي) *',
                      prefixIcon: Icon(Icons.phone_rounded),
                    ),
                    validator: (v) => (v == null || v.trim().length < 7)
                        ? 'أدخل رقم هاتف صحيح'
                        : null,
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _googleCtrl,
                    keyboardType: TextInputType.emailAddress,
                    decoration: const InputDecoration(
                      labelText: 'حساب Google للعميل (اختياري)',
                      prefixIcon: Icon(Icons.alternate_email_rounded),
                    ),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    value: _sectorId,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'القطاع التجاري *',
                      prefixIcon: Icon(Icons.category_rounded),
                    ),
                    items: _sectorIds.map((id) {
                      final s = OnyxSectorsConfig.resolveById(id);
                      return DropdownMenuItem<String>(
                        value: id,
                        child: Row(
                          children: [
                            Icon(s.icon, size: 18, color: s.accentColor),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                s.name(isArabic: true),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      );
                    }).toList(),
                    onChanged: (v) {
                      if (v != null) setState(() => _sectorId = v);
                    },
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          value: _platform,
                          decoration: const InputDecoration(
                            labelText: 'المنصة *',
                          ),
                          items: const [
                            DropdownMenuItem(
                              value: 'android',
                              child: Text('Android'),
                            ),
                            DropdownMenuItem(
                              value: 'windows',
                              child: Text('Windows'),
                            ),
                            DropdownMenuItem(
                              value: 'web',
                              child: Text('Web'),
                            ),
                          ],
                          onChanged: (v) {
                            if (v != null) setState(() => _platform = v);
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: DropdownButtonFormField<int>(
                          value: _expiresInDays,
                          decoration: const InputDecoration(
                            labelText: 'مدة الترخيص',
                          ),
                          items: const [
                            DropdownMenuItem(value: 0, child: Text('دائم')),
                            DropdownMenuItem(value: 30, child: Text('30 يوماً')),
                            DropdownMenuItem(
                              value: 180,
                              child: Text('6 أشهر'),
                            ),
                            DropdownMenuItem(value: 365, child: Text('سنة')),
                          ],
                          onChanged: (v) {
                            if (v != null) setState(() => _expiresInDays = v);
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _hwidCtrl,
                    decoration: InputDecoration(
                      labelText: 'بصمة جهاز العميل HWID *',
                      prefixIcon: const Icon(Icons.memory_rounded),
                      suffixIcon: IconButton(
                        tooltip: 'لصق من الحافظة',
                        onPressed: _pasteHwid,
                        icon: const Icon(Icons.content_paste_rounded),
                      ),
                    ),
                    validator: (v) {
                      final clean =
                          (v ?? '').trim().replaceAll(RegExp(r'\s+'), '');
                      if (clean.length < 6) {
                        return 'أدخل بصمة HWID صحيحة (6 خانات فأكثر)';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 10),
                  InkWell(
                    onTap: () =>
                        setState(() => _showKycPaths = !_showKycPaths),
                    borderRadius: BorderRadius.circular(10),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(
                        children: [
                          Icon(
                            _showKycPaths
                                ? Icons.expand_less_rounded
                                : Icons.expand_more_rounded,
                            color: _AgentColors.textMuted,
                          ),
                          const SizedBox(width: 4),
                          const Text(
                            'مسارات صور الهوية في kyc_documents (اختياري)',
                            style: TextStyle(
                              fontSize: 12,
                              color: _AgentColors.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (_showKycPaths) ...[
                    const SizedBox(height: 6),
                    TextFormField(
                      controller: _frontPathCtrl,
                      decoration: InputDecoration(
                        labelText: 'مسار وجه الهوية',
                        hintText: '$agentId/folder/front.jpg',
                      ),
                      validator: _validateKycPathInput,
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: _backPathCtrl,
                      decoration: InputDecoration(
                        labelText: 'مسار خلف الهوية',
                        hintText: '$agentId/folder/back.jpg',
                      ),
                      validator: _validateKycPathInput,
                    ),
                  ],
                  const SizedBox(height: 6),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      'إرفاق السريال في محادثة المطور تلقائياً',
                      style: TextStyle(fontSize: 13),
                    ),
                    value: _sendToChat,
                    onChanged: (v) => setState(() => _sendToChat = v),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    height: 50,
                    child: FilledButton.icon(
                      onPressed: _submitting ? null : _submit,
                      icon: _submitting
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.vpn_key_rounded),
                      label: const Text(
                        'توليد سريال وتفعيل الجهاز',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// =============================================================================
// 2) تبويب تفعيلاتي (سجل العملاء المرتبطين بهذا الموزع فقط)
// =============================================================================

class _MyActivationsTab extends StatefulWidget {
  final String agentId;

  const _MyActivationsTab({required this.agentId});

  @override
  State<_MyActivationsTab> createState() => _MyActivationsTabState();
}

class _MyActivationsTabState extends State<_MyActivationsTab> {
  final _supabase = Supabase.instance.client;
  final _searchCtrl = TextEditingController();
  late final Stream<List>> _stream;
  String _filter = 'all';

  @override
  void initState() {
    super.initState();
    _stream = _supabase
        .from('erp_activations')
        .stream(primaryKey: ['id'])
        .eq('agent_id', widget.agentId)
        .order('created_at', ascending: false);
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  void _openDetail(Map<String, dynamic> row) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: _AgentColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _AgentActivationDetailSheet(row: row),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
          child: TextField(
            controller: _searchCtrl,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: 'ابحث باسم العميل، الهاتف، HWID أو السريال...',
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: _searchCtrl.text.isEmpty
                  ? null
                  : IconButton(
                      onPressed: () {
                        _searchCtrl.clear();
                        setState(() {});
                      },
                      icon: const Icon(Icons.close_rounded),
                    ),
            ),
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Row(
            children: [
              _chip('all', 'الكل'),
              const SizedBox(width: 8),
              _chip('active', 'نشط'),
              const SizedBox(width: 8),
              _chip('pending', 'قيد المراجعة'),
              const SizedBox(width: 8),
              _chip('suspended', 'موقوف'),
              const SizedBox(width: 8),
              _chip('revoked', 'ملغى'),
            ],
          ),
        ),
        Expanded(
          child: StreamBuilder<List>>(
            stream: _stream,
            builder: (context, snap) {
              if (snap.connectionState == ConnectionState.waiting) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snap.hasError) {
                return Center(
                  child: Text(
                    'خطأ في قراءة التفعيلات: ${snap.error}',
                    style: const TextStyle(color: _AgentColors.danger),
                  ),
                );
              }

              final q = _searchCtrl.text.trim().toLowerCase();
              final rows = (snap.data ?? const []).where((r) {
                final st = _resolveStatus(r);
                if (_filter != 'all' && st != _filter) return false;
                if (q.isNotEmpty) {
                  final text = [
                    r['full_name_id'],
                    r['national_id'],
                    r['phone_number'],
                    r['device_hwid'],
                    r['license_serial'],
                    r['sector_id'],
                  ].map((e) => (e ?? '').toString().toLowerCase()).join(' ');
                  if (!text.contains(q)) return false;
                }
                return true;
              }).toList();

              if (rows.isEmpty) {
                return const Center(
                  child: Text(
                    'لا توجد تفعيلات مطابقة حتى الآن',
                    style: TextStyle(color: _AgentColors.textMuted),
                  ),
                );
              }

              return ListView.separated(
                padding: const EdgeInsets.all(12),
                itemCount: rows.length,
                separatorBuilder: (_, __) => const SizedBox(height: 10),
                itemBuilder: (context, index) {
                  final r = rows[index];
                  final sector = OnyxSectorsConfig.resolveById(
                    r['sector_id']?.toString(),
                  );
                  final status = _resolveStatus(r);
                  final statusColor = _statusColor(status);
                  final verified = r['is_verified_by_owner'] == true;
                  final serial = (r['license_serial'] ?? '').toString().trim();

                  return Material(
                    color: _AgentColors.surface,
                    borderRadius: BorderRadius.circular(14),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () => _openDetail(r),
                      child: Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: _AgentColors.border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                CircleAvatar(
                                  backgroundColor:
                                      sector.accentColor.withAlpha(40),
                                  child: Icon(
                                    sector.icon,
                                    color: sector.accentColor,
                                    size: 20,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        r['full_name_id']?.toString() ??
                                            'بدون اسم',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 15,
                                        ),
                                      ),
                                      Text(
                                        '${sector.name(isArabic: true)} • ${r['platform'] ?? '-'}',
                                        style: const TextStyle(
                                          fontSize: 12,
                                          color: _AgentColors.textMuted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: statusColor.withAlpha(35),
                                    borderRadius: BorderRadius.circular(20),
                                  ),
                                  child: Text(
                                    _statusLabelAr(status),
                                    style: TextStyle(
                                      color: statusColor,
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                _pill(
                                  Icons.memory_rounded,
                                  r['device_hwid']?.toString() ?? '-',
                                  _AgentColors.textMuted,
                                ),
                                if (serial.isNotEmpty)
                                  _pill(
                                    Icons.vpn_key_rounded,
                                    serial,
                                    _AgentColors.gold,
                                  ),
                                _pill(
                                  verified
                                      ? Icons.verified_rounded
                                      : Icons.hourglass_bottom_rounded,
                                  verified
                                      ? 'موثّق من المطور'
                                      : 'بانتظار توثيق المطور',
                                  verified
                                      ? _AgentColors.teal
                                      : _AgentColors.warning,
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _chip(String value, String label) {
    return ChoiceChip(
      label: Text(label),
      selected: _filter == value,
      onSelected: (_) => setState(() => _filter = value),
    );
  }

  Widget _pill(IconData icon, String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: _AgentColors.surfaceLight,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: color),
          const SizedBox(width: 4),
          Text(label, style: TextStyle(fontSize: 11, color: color)),
        ],
      ),
    );
  }
}

class _AgentActivationDetailSheet extends StatefulWidget {
  final Map<String, dynamic> row;

  const _AgentActivationDetailSheet({required this.row});

  @override
  State<_AgentActivationDetailSheet> createState() =>
      _AgentActivationDetailSheetState();
}

class _AgentActivationDetailSheetState
    extends State<_AgentActivationDetailSheet> {
  final _supabase = Supabase.instance.client;
  Future<String?>? _frontFuture;
  Future<String?>? _backFuture;

  @override
  void initState() {
    super.initState();
    _frontFuture = _sign(widget.row['id_front_url']?.toString());
    _backFuture = _sign(widget.row['id_back_url']?.toString());
  }

  Future<String?> _sign(String? rawPath) async {
    final clean = _normalizeKycPath(rawPath);
    if (clean == null || clean.startsWith('http')) return null;
    return _supabase.storage.from('kyc_documents').createSignedUrl(clean, 300);
  }

  Widget _info(String label, dynamic value, {bool copyable = false}) {
    final text = (value ?? '').toString().trim();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 110,
            child: Text(
              label,
              style: const TextStyle(
                color: _AgentColors.textMuted,
                fontSize: 13,
              ),
            ),
          ),
          Expanded(child: Text(text.isEmpty ? '-' : text)),
          if (copyable && text.isNotEmpty)
            IconButton(
              visualDensity: VisualDensity.compact,
              onPressed: () =>
                  _copyWithSnack(context, text, 'تم النسخ: $label'),
              icon: const Icon(Icons.copy_rounded, size: 17),
            ),
        ],
      ),
    );
  }

  Widget _kycThumb(String label, Future<String?>? future) {
    return Expanded(
      child: FutureBuilder<String?>(
        future: future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return Container(
              height: 110,
              decoration: BoxDecoration(
                color: _AgentColors.surfaceLight,
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Center(child: CircularProgressIndicator()),
            );
          }
          if (snap.hasError || snap.data == null) {
            return Container(
              height: 110,
              decoration: BoxDecoration(
                color: _AgentColors.surfaceLight,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: _AgentColors.border),
              ),
              child: Center(
                child: Text(
                  'لا توجد $label',
                  style: const TextStyle(
                    fontSize: 11,
                    color: _AgentColors.textMuted,
                  ),
                ),
              ),
            );
          }
          return ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Image.network(
              snap.data!,
              height: 110,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => Container(
                height: 110,
                color: _AgentColors.surfaceLight,
                child: const Icon(Icons.broken_image_rounded),
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.row;
    final sector = OnyxSectorsConfig.resolveById(r['sector_id']?.toString());
    final status = _resolveStatus(r);
    final hasAnyKyc =
        (r['id_front_url']?.toString().trim().isNotEmpty ?? false) ||
            (r['id_back_url']?.toString().trim().isNotEmpty ?? false);

    return Directionality(
      textDirection: TextDirection.rtl,
      child: DraggableScrollableSheet(
        initialChildSize: 0.78,
        maxChildSize: 0.95,
        minChildSize: 0.45,
        expand: false,
        builder: (_, ctrl) => ListView(
          controller: ctrl,
          padding: const EdgeInsets.all(18),
          children: [
            Center(
              child: Container(
                width: 44,
                height: 4,
                decoration: BoxDecoration(
                  color: _AgentColors.border,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              r['full_name_id']?.toString() ?? 'تفاصيل التفعيل',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 10),
            if (hasAnyKyc) ...[
              Row(
                children: [
                  _kycThumb('وجه الهوية', _frontFuture),
                  const SizedBox(width: 10),
                  _kycThumb('خلف الهوية', _backFuture),
                ],
              ),
              const SizedBox(height: 12),
            ],
            const Divider(color: _AgentColors.border),
            _info('الحالة', _statusLabelAr(status)),
            _info(
              'التوثيق',
              r['is_verified_by_owner'] == true
                  ? 'موثّق من المطور'
                  : 'بانتظار مراجعة المطور',
            ),
            _info('القطاع', sector.name(isArabic: true)),
            _info('المنصة', r['platform']),
            _info('رقم الهوية', r['national_id'], copyable: true),
            _info(
              'الهاتف',
              '${r['country_code'] ?? ''} ${r['phone_number'] ?? ''}'.trim(),
              copyable: true,
            ),
            _info('حساب Google', r['google_account'], copyable: true),
            _info('HWID', r['device_hwid'], copyable: true),
            _info('السريال', r['license_serial'], copyable: true),
            _info('تاريخ التفعيل', _formatDateTime(r['created_at'])),
            if (r['expires_at'] != null)
              _info('تاريخ الانتهاء', _formatDateTime(r['expires_at'])),
          ],
        ),
      ),
    );
  }
}

// =============================================================================
// 3) تبويب المراسلة الفورية مع المطور عبر chat_messages
// =============================================================================

class _AgentChatTab extends StatefulWidget {
  final String agentId;
  final List> messages;
  final VoidCallback onOpened;

  const _AgentChatTab({
    required this.agentId,
    required this.messages,
    required this.onOpened,
  });

  @override
  State<_AgentChatTab> createState() => _AgentChatTabState();
}

class _AgentChatTabState extends State<_AgentChatTab> {
  final _supabase = Supabase.instance.client;
  final _msgCtrl = TextEditingController();
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => widget.onOpened());
  }

  @override
  void dispose() {
    _msgCtrl.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _msgCtrl.text.trim();
    if (text.isEmpty || _sending) return;

    setState(() => _sending = true);
    try {
      // متوافق حرفياً مع سياسة chat_agent_insert في rls_policies.sql
      await _supabase.from('chat_messages').insert({
        'agent_id': widget.agentId,
        'sender_role': 'agent',
        'message_text': text,
        'is_serial_payload': false,
        'is_read': false,
      });
      _msgCtrl.clear();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('فشل إرسال الرسالة: $e')),
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final messages = widget.messages;

    return Column(
      children: [
        Expanded(
          child: messages.isEmpty
              ? const Center(
                  child: Text(
                    'لا توجد رسائل بعد. راسل المطور مباشرة من هنا.',
                    style: TextStyle(color: _AgentColors.textMuted),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(12),
                  itemCount: messages.length,
                  itemBuilder: (context, index) {
                    final m = messages[index];
                    final isMine = m['sender_role']?.toString() == 'agent';
                    final isSerial = m['is_serial_payload'] == true;
                    final body = (m['message_text'] ?? '').toString();

                    return Align(
                      alignment: isMine
                          ? Alignment.centerRight
                          : Alignment.centerLeft,
                      child: Container(
                        margin: const EdgeInsets.symmetric(vertical: 4),
                        padding: const EdgeInsets.all(12),
                        constraints: BoxConstraints(
                          maxWidth: MediaQuery.of(context).size.width * 0.82,
                        ),
                        decoration: BoxDecoration(
                          color: isSerial
                              ? _AgentColors.gold.withAlpha(35)
                              : (isMine
                                  ? _AgentColors.teal.withAlpha(42)
                                  : _AgentColors.surfaceLight),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: isSerial
                                ? _AgentColors.gold
                                : _AgentColors.border,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (isSerial)
                              const Padding(
                                padding: EdgeInsets.only(bottom: 4),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.vpn_key_rounded,
                                      size: 14,
                                      color: _AgentColors.gold,
                                    ),
                                    SizedBox(width: 4),
                                    Text(
                                      'سريال تفعيل',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.bold,
                                        color: _AgentColors.gold,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            SelectableText(body),
                            const SizedBox(height: 6),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  _formatDateTime(m['created_at']),
                                  style: const TextStyle(
                                    fontSize: 10,
                                    color: _AgentColors.textMuted,
                                  ),
                                ),
                                if (isSerial) ...[
                                  const SizedBox(width: 8),
                                  InkWell(
                                    onTap: () => _copyWithSnack(
                                      context,
                                      body,
                                      'تم نسخ بيانات السريال',
                                    ),
                                    child: const Icon(
                                      Icons.copy_rounded,
                                      size: 14,
                                      color: _AgentColors.gold,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
        Container(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
          color: _AgentColors.surface,
          child: SafeArea(
            top: false,
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _msgCtrl,
                    minLines: 1,
                    maxLines: 4,
                    decoration: const InputDecoration(
                      hintText: 'اكتب رسالتك للمطور...',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
                  onPressed: _sending ? null : _send,
                  style: IconButton.styleFrom(
                    backgroundColor: _AgentColors.gold,
                    foregroundColor: Colors.black,
                  ),
                  icon: _sending
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.send_rounded),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
