import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import '../database/db_helper.dart';
import 'dashboard_screen.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _userCtrl = TextEditingController(text: 'admin');
  final _passCtrl = TextEditingController();
  bool _obscure = true;
  bool _loading = false;
  String? _errorText;
  List> _users = [];

  @override
  void initState() {
    super.initState();
    _loadUsers();
  }

  @override
  void dispose() {
    _userCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadUsers() async {
    try {
      final db = await DbHelper.instance.database;
      final erpRows = await db.query(
        'erp_users',
        where: 'is_active = 1',
        orderBy: 'id ASC',
      );
      if (erpRows.isNotEmpty) {
        if (!mounted) return;
        setState(() {
          _users = erpRows.map((e) => Map<String, dynamic>.from(e)).toList();
          if (_userCtrl.text.trim().isEmpty) {
            _userCtrl.text = '${_users.first['username']}';
          }
        });
        return;
      }
    } catch (_) {
      // في حال لم يكن جدول erp_users مُنشأ بعد، نعتمد على DbHelper.getUsers()
    }

    try {
      final rows = await DbHelper.instance.getUsers();
      if (!mounted) return;
      setState(() {
        _users = rows
            .map((e) => Map<String, dynamic>.from(e as Map))
            .where((u) => '${u['is_active'] ?? 1}' != '0')
            .toList();
      });
    } catch (_) {}
  }

  Future?> _authenticateFromErpUsers(
    String username,
    String password,
  ) async {
    try {
      final db = await DbHelper.instance.database;
      final rows = await db.query(
        'erp_users',
        where: 'username = ? AND (password = ? OR pin = ?)',
        whereArgs: [username, password, password],
        limit: 1,
      );
      if (rows.isEmpty) return null;

      final user = Map<String, dynamic>.from(rows.first);
      if ('${user['is_active'] ?? 1}' == '0') {
        return {'__blocked__': true};
      }
      return user;
    } catch (_) {
      return null;
    }
  }

  Future> _loadRolePermissions(String role) async {
    final Map<String, bool> perms = {};
    try {
      final db = await DbHelper.instance.database;
      final rows = await db.query(
        'role_permissions',
        where: 'role = ?',
        whereArgs: [role],
      );
      for (final r in rows) {
        final key = '${r['permission_key'] ?? r['module'] ?? r['screen'] ?? ''}';
        if (key.isEmpty) continue;
        final allowedVal = r['allowed'] ?? r['is_allowed'] ?? r['can_view'] ?? 1;
        perms[key] = '$allowedVal' == '1' || allowedVal == true;
      }
    } catch (_) {
      // إذا لم يوجد جدول role_permissions، تُمرَّر خريطة فارغة ويتعامل DashboardScreen بالصلاحيات الافتراضية
    }
    return perms;
  }

  Future<void> _login() async {
    final username = _userCtrl.text.trim();
    final password = _passCtrl.text.trim();
    if (username.isEmpty || password.isEmpty) {
      setState(() => _errorText = 'أدخل اسم المستخدم وكلمة المرور');
      return;
    }

    setState(() {
      _loading = true;
      _errorText = null;
    });

    Map<String, dynamic>? user =
        await _authenticateFromErpUsers(username, password);

    if (user != null && user['__blocked__'] == true) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _errorText = 'هذا الحساب موقوف حالياً، تواصل مع المدير العام';
      });
      return;
    }

    // الرجوع التلقائي إلى الدالة الأصلية في DbHelper إذا لم يوجد تطابق في erp_users
    if (user == null) {
      final fallback =
          await DbHelper.instance.authenticateUser(username, password);
      if (fallback != null) {
        user = Map<String, dynamic>.from(fallback);
      }
    }

    if (!mounted) return;

    if (user == null) {
      setState(() {
        _loading = false;
        _errorText = 'بيانات الدخول غير صحيحة أو الحساب موقوف';
      });
      return;
    }

    final role = '${user['role'] ?? 'مدير عام'}';
    final permissions = await _loadRolePermissions(role);

    final userWithPerms = Map<String, dynamic>.from(user)
      ..['permissions'] = permissions;

    if (!mounted) return;
    setState(() => _loading = false);
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => DashboardScreen(currentUser: userWithPerms),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isWide = MediaQuery.of(context).size.width >= 850;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        body: Container(
          width: double.infinity,
          height: double.infinity,
          decoration:
              const BoxDecoration(gradient: AppTheme.darkExecutiveGradient),
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 920),
                child: Container(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(24),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withOpacity(0.35),
                        blurRadius: 32,
                        offset: const Offset(0, 14),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(24),
                    child: isWide
                        ? Row(
                            children: [
                              Expanded(flex: 5, child: _buildBrandPanel()),
                              Expanded(flex: 5, child: _buildFormPanel()),
                            ],
                          )
                        : Column(
                            children: [
                              _buildBrandPanel(),
                              _buildFormPanel(),
                            ],
                          ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBrandPanel() {
    return Container(
      padding: const EdgeInsets.all(32),
      decoration: const BoxDecoration(gradient: AppTheme.tealGradient),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              gradient: AppTheme.goldGradient,
              borderRadius: BorderRadius.circular(18),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: Image.asset(
                'assets/images/logo.png',
                width: 68,
                height: 68,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => Container(
                  width: 68,
                  height: 68,
                  color: AppTheme.sidebarBg,
                  child: const Icon(
                    Icons.layers_rounded,
                    color: AppTheme.lightGold,
                    size: 36,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 22),
          const Text(
            'ONYX NEBRAS',
            style: TextStyle(
              color: Colors.white,
              fontSize: 26,
              fontWeight: FontWeight.w900,
              letterSpacing: 1,
            ),
          ),
          const Text(
            'ULTRA ERP',
            style: TextStyle(
              color: AppTheme.lightGold,
              fontSize: 18,
              fontWeight: FontWeight.bold,
              letterSpacing: 2,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            'نظام محاسبي وإداري متكامل يعمل محلياً بسرعة فائقة بدون إنترنت، مع قيود مزدوجة تلقائية، نقطة بيع، باركود، ونسخ احتياطي مشفر.',
            style: TextStyle(
              color: Colors.white.withOpacity(0.85),
              fontSize: 13,
              height: 1.6,
            ),
          ),
          const SizedBox(height: 24),
          _featureBadge(
            Icons.offline_bolt_rounded,
            'Offline-First • قاعدة بيانات SQLite محلية',
          ),
          const SizedBox(height: 8),
          _featureBadge(
            Icons.verified_user_rounded,
            'حماية HWID • صلاحيات مستخدمين دقيقة',
          ),
          const SizedBox(height: 8),
          _featureBadge(
            Icons.analytics_rounded,
            'تقارير ذكية فورية • طباعة حرارية و PDF',
          ),
        ],
      ),
    );
  }

  Widget _featureBadge(IconData icon, String text) {
    return Row(
      children: [
        Icon(icon, color: AppTheme.lightGold, size: 17),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildFormPanel() {
    return Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Text(
            'تسجيل الدخول',
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w800,
              color: AppTheme.textDark,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'اختر حسابك وأدخل كلمة المرور للمتابعة',
            style: TextStyle(fontSize: 12.5, color: AppTheme.textMuted),
          ),
          const SizedBox(height: 18),
          if (_users.isNotEmpty) ...[
            const Text(
              'اختيار سريع:',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.bold,
                color: AppTheme.textMuted,
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: _users.map((u) {
                final uname = '${u['username']}';
                final role = '${u['role'] ?? uname}';
                final selected = _userCtrl.text.trim() == uname;
                return InkWell(
                  onTap: () => setState(() {
                    _userCtrl.text = uname;
                    _errorText = null;
                  }),
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: selected ? AppTheme.primaryTeal : AppTheme.canvasBg,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: selected
                            ? AppTheme.primaryTeal
                            : AppTheme.borderLight,
                      ),
                    ),
                    child: Text(
                      role,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: selected ? Colors.white : AppTheme.textDark,
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 14),
          ],
          TextField(
            controller: _userCtrl,
            decoration: const InputDecoration(
              labelText: 'اسم المستخدم',
              prefixIcon:
                  Icon(Icons.person_outline_rounded, color: AppTheme.primaryTeal),
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _passCtrl,
            obscureText: _obscure,
            onSubmitted: (_) => _login(),
            decoration: InputDecoration(
              labelText: 'كلمة المرور (الافتراضية: 1234)',
              prefixIcon: const Icon(
                Icons.lock_outline_rounded,
                color: AppTheme.primaryTeal,
              ),
              suffixIcon: IconButton(
                icon: Icon(
                  _obscure
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                ),
                onPressed: () => setState(() => _obscure = !_obscure),
              ),
            ),
          ),
          if (_errorText != null) ...[
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppTheme.dangerRed.withOpacity(0.1),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppTheme.dangerRed.withOpacity(0.3)),
              ),
              child: Text(
                _errorText!,
                style: const TextStyle(
                  color: AppTheme.dangerRed,
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primaryTeal,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 15),
              ),
              onPressed: _loading ? null : _login,
              icon: _loading
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.login_rounded, size: 19),
              label: Text(
                _loading ? 'جاري التحقق...' : 'دخول إلى النظام',
                style:
                    const TextStyle(fontSize: 14.5, fontWeight: FontWeight.bold),
              ),
            ),
          ),
          const SizedBox(height: 16),
          const Center(
            child: Text(
              'نبراس SofT  •  الإصدار التنفيذي 2026',
              style: TextStyle(fontSize: 11, color: AppTheme.textMuted),
            ),
          ),
        ],
      ),
    );
  }
}
