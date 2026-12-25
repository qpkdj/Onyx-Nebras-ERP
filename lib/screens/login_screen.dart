import 'package:flutter/material.dart';
import 'package:sqflite/sqflite.dart';
import '../theme/app_theme.dart';
import '../database/db_helper.dart';
import 'dashboard_screen.dart';

typedef JsonMap = Map<String, dynamic>;
typedef BoolMap = Map<String, bool>;
typedef SqlRow = Map<String, Object?>;

Color _tint(Color color, double opacity) {
  final alpha = (opacity * 255).round().clamp(0, 255);
  return color.withAlpha(alpha);
}

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _userCtrl = TextEditingController(text: 'admin');
  final _passCtrl = TextEditingController(text: '1234');
  final _pinCtrl = TextEditingController();

  bool _obscurePassword = true;
  bool _loading = false;
  bool _usePinLogin = false;
  List<JsonMap> _users = [];

  @override
  void initState() {
    super.initState();
    _initAuthTablesAndLoad();
  }

  @override
  void dispose() {
    _userCtrl.dispose();
    _passCtrl.dispose();
    _pinCtrl.dispose();
    super.dispose();
  }

  Future<void> _ensureAuthTables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS erp_users (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        full_name TEXT NOT NULL DEFAULT '',
        username TEXT UNIQUE NOT NULL,
        password TEXT NOT NULL,
        pin TEXT NOT NULL DEFAULT '1234',
        role TEXT NOT NULL,
        is_active INTEGER NOT NULL DEFAULT 1,
        created_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS role_permissions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        role TEXT NOT NULL,
        permission_key TEXT NOT NULL,
        allowed INTEGER NOT NULL DEFAULT 1,
        UNIQUE(role, permission_key)
      )
    ''');

    final countRes = await db.rawQuery('SELECT COUNT(*) as c FROM erp_users');
    final count =
        countRes.isEmpty ? 0 : (countRes.first['c'] as num?)?.toInt() ?? 0;

    if (count == 0) {
      final SqlRow defaultAdmin = {
        'full_name': 'المدير العام',
        'username': 'admin',
        'password': '1234',
        'pin': '1234',
        'role': 'مدير عام',
        'is_active': 1,
        'created_at': DateTime.now().toIso8601String(),
      };
      await db.insert(
        'erp_users',
        defaultAdmin,
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    }
  }

  Future<void> _initAuthTablesAndLoad() async {
    try {
      final db = await DbHelper.instance.database;
      await _ensureAuthTables(db);

      final rows = await db.query(
        'erp_users',
        where: 'is_active = ?',
        whereArgs: [1],
        orderBy: 'id ASC',
      );

      if (!mounted) return;
      setState(() {
        _users = rows.map((e) => JsonMap.from(e)).toList();
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _users = [];
      });
    }
  }

  Future<BoolMap> _loadRolePermissions(
    String role, {
    String username = '',
  }) async {
    final normalizedRole = role.trim().toLowerCase();
    final normalizedUser = username.trim().toLowerCase();

    if (normalizedRole == 'مدير عام' ||
        normalizedRole == 'admin' ||
        normalizedUser == 'admin') {
      final BoolMap allAllowed = {
        'dashboard': true,
        'accounts': true,
        'sales': true,
        'purchases': true,
        'inventory': true,
        'treasury': true,
        'reports': true,
        'users': true,
        'settings': true,
      };
      return allAllowed;
    }

    final BoolMap perms = {
      'dashboard': true,
      'accounts': false,
      'sales': false,
      'purchases': false,
      'inventory': false,
      'treasury': false,
      'reports': false,
      'users': false,
      'settings': false,
    };

    try {
      final db = await DbHelper.instance.database;
      final rows = await db.query(
        'role_permissions',
        where: 'role = ?',
        whereArgs: [role],
      );

      for (final row in rows) {
        final key = '${row['permission_key'] ?? ''}';
        if (perms.containsKey(key)) {
          final allowedVal = row['allowed'];
          perms[key] = allowedVal == 1 ||
              allowedVal == true ||
              '$allowedVal' == '1' ||
              '$allowedVal'.toLowerCase() == 'true';
        }
      }
    } catch (_) {
      // في حال تعذر قراءة الصلاحيات يبقى الدخول محصوراً بالرئيسية فقط
    }

    return perms;
  }

  Future<JsonMap?> _authenticateFromErpUsers({
    required String username,
    required String password,
    required String pin,
    required bool byPin,
  }) async {
    final db = await DbHelper.instance.database;
    await _ensureAuthTables(db);

    List<SqlRow> rows;
    if (byPin) {
      rows = await db.query(
        'erp_users',
        where: 'pin = ? AND is_active = ?',
        whereArgs: [pin, 1],
        limit: 1,
      );
    } else {
      rows = await db.query(
        'erp_users',
        where: 'LOWER(username) = LOWER(?) AND password = ? AND is_active = ?',
        whereArgs: [username, password, 1],
        limit: 1,
      );
    }

    if (rows.isEmpty) return null;

    final userRow = JsonMap.from(rows.first);
    final role = '${userRow['role'] ?? 'مستخدم'}';
    final resolvedUsername = '${userRow['username'] ?? ''}';
    final perms = await _loadRolePermissions(
      role,
      username: resolvedUsername,
    );

    final JsonMap result = {
      'id': userRow['id'],
      'full_name': '${userRow['full_name'] ?? resolvedUsername}',
      'username': resolvedUsername,
      'role': role,
      'is_active': userRow['is_active'] ?? 1,
      'permissions': perms,
    };
    return result;
  }

  Future<void> _submitLogin() async {
    final username = _userCtrl.text.trim();
    final password = _passCtrl.text.trim();
    final pin = _pinCtrl.text.trim();

    if (_usePinLogin) {
      if (pin.isEmpty) {
        _showError('أدخل رمز PIN السريع للمتابعة');
        return;
      }
    } else {
      if (username.isEmpty || password.isEmpty) {
        _showError('أدخل اسم المستخدم وكلمة المرور');
        return;
      }
    }

    setState(() => _loading = true);

    try {
      JsonMap? user = await _authenticateFromErpUsers(
        username: username,
        password: password,
        pin: pin,
        byPin: _usePinLogin,
      );

      // احتياط لحساب المدير الافتراضي فقط إذا لم يوجد صف admin أصلاً في الجدول
      if (user == null &&
          !_usePinLogin &&
          username.toLowerCase() == 'admin' &&
          password == '1234') {
        try {
          final db = await DbHelper.instance.database;
          final existingAdmin = await db.query(
            'erp_users',
            columns: ['id'],
            where: 'LOWER(username) = ?',
            whereArgs: ['admin'],
            limit: 1,
          );
          if (existingAdmin.isEmpty) {
            final adminPerms = await _loadRolePermissions(
              'مدير عام',
              username: 'admin',
            );
            user = {
              'id': 1,
              'full_name': 'المدير العام',
              'username': 'admin',
              'role': 'مدير عام',
              'is_active': 1,
              'permissions': adminPerms,
            };
          }
        } catch (_) {
          // تجاهل والاعتماد على رسالة الخطأ المعتادة
        }
      }

      if (!mounted) return;

      if (user == null) {
        setState(() => _loading = false);
        _showError(
          _usePinLogin
              ? 'رمز PIN غير صحيح أو الحساب موقوف'
              : 'بيانات الدخول غير صحيحة أو الحساب موقوف',
        );
        return;
      }

      final JsonMap activeUser = user;
      setState(() => _loading = false);
      Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(
          builder: (_) => DashboardScreen(currentUser: activeUser),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      _showError('تعذر إتمام تسجيل الدخول: $e');
    }
  }

  void _showError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: AppTheme.dangerRed,
        content: Text(message),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDark;
    final width = MediaQuery.sizeOf(context).width;
    final isWide = width >= 820;

    final bgColor = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final surfaceColor = isDark ? AppTheme.darkSurface : Colors.white;
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: bgColor,
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: isWide ? 460 : 400),
                child: Container(
                  padding: const EdgeInsets.all(24),
                  decoration: BoxDecoration(
                    color: surfaceColor,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: borderColor),
                    boxShadow: [
                      BoxShadow(
                        color: _tint(Colors.black, isDark ? 0.35 : 0.06),
                        blurRadius: 24,
                        offset: const Offset(0, 10),
                      ),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          gradient: AppTheme.goldGradient,
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(15),
                          child: Image.asset(
                            'assets/images/logo.png',
                            width: 68,
                            height: 68,
                            fit: BoxFit.cover,
                            errorBuilder: (ctx, err, stack) => Container(
                              width: 68,
                              height: 68,
                              color: const Color(0xFF061B1F),
                              child: const Icon(
                                Icons.layers_rounded,
                                color: AppTheme.lightGold,
                                size: 34,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Text(
                        'أونكس نبراس ERP',
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w900,
                          color: titleColor,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'تسجيل الدخول إلى النظام المحاسبي',
                        style: TextStyle(fontSize: 12.5, color: mutedColor),
                      ),
                      const SizedBox(height: 18),
                      Container(
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          color: isDark
                              ? AppTheme.darkCanvasBg
                              : AppTheme.canvasBg,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: borderColor),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: InkWell(
                                borderRadius: BorderRadius.circular(9),
                                onTap: () =>
                                    setState(() => _usePinLogin = false),
                                child: Container(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 9),
                                  decoration: BoxDecoration(
                                    gradient: !_usePinLogin
                                        ? AppTheme.tealGradient
                                        : null,
                                    borderRadius: BorderRadius.circular(9),
                                  ),
                                  child: Text(
                                    'حساب وكلمة مرور',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                      color: !_usePinLogin
                                          ? Colors.white
                                          : mutedColor,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            Expanded(
                              child: InkWell(
                                borderRadius: BorderRadius.circular(9),
                                onTap: () =>
                                    setState(() => _usePinLogin = true),
                                child: Container(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 9),
                                  decoration: BoxDecoration(
                                    gradient: _usePinLogin
                                        ? AppTheme.tealGradient
                                        : null,
                                    borderRadius: BorderRadius.circular(9),
                                  ),
                                  child: Text(
                                    'دخول سريع PIN',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                      color: _usePinLogin
                                          ? Colors.white
                                          : mutedColor,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      if (!_usePinLogin) ...[
                        TextField(
                          controller: _userCtrl,
                          textInputAction: TextInputAction.next,
                          decoration: const InputDecoration(
                            labelText: 'اسم المستخدم',
                            prefixIcon: Icon(Icons.person_outline_rounded),
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _passCtrl,
                          obscureText: _obscurePassword,
                          textInputAction: TextInputAction.done,
                          onSubmitted: (_) => _submitLogin(),
                          decoration: InputDecoration(
                            labelText: 'كلمة المرور',
                            prefixIcon: const Icon(Icons.lock_outline_rounded),
                            suffixIcon: IconButton(
                              onPressed: () => setState(
                                () => _obscurePassword = !_obscurePassword,
                              ),
                              icon: Icon(
                                _obscurePassword
                                    ? Icons.visibility_outlined
                                    : Icons.visibility_off_outlined,
                              ),
                            ),
                          ),
                        ),
                      ] else ...[
                        TextField(
                          controller: _pinCtrl,
                          obscureText: true,
                          keyboardType: TextInputType.number,
                          textInputAction: TextInputAction.done,
                          onSubmitted: (_) => _submitLogin(),
                          decoration: const InputDecoration(
                            labelText: 'رمز PIN السريع',
                            prefixIcon: Icon(Icons.pin_outlined),
                          ),
                        ),
                      ],
                      const SizedBox(height: 18),
                      SizedBox(
                        width: double.infinity,
                        height: 46,
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.primaryTeal,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          onPressed: _loading ? null : _submitLogin,
                          child: _loading
                              ? const SizedBox(
                                  width: 22,
                                  height: 22,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.4,
                                    color: Colors.white,
                                  ),
                                )
                              : const Text(
                                  'دخول إلى النظام',
                                  style: TextStyle(
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                        ),
                      ),
                      if (_users.isNotEmpty) ...[
                        const SizedBox(height: 16),
                        Align(
                          alignment: Alignment.centerRight,
                          child: Text(
                            'حسابات نشطة (${_users.length}):',
                            style: TextStyle(fontSize: 11, color: mutedColor),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: _users.take(4).map((u) {
                            final uname = '${u['username'] ?? ''}';
                            final role = '${u['role'] ?? ''}';
                            return ActionChip(
                              label: Text(
                                '$uname ($role)',
                                style: const TextStyle(fontSize: 10.5),
                              ),
                              onPressed: () {
                                setState(() {
                                  _usePinLogin = false;
                                  _userCtrl.text = uname;
                                });
                              },
                            );
                          }).toList(),
                        ),
                      ],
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
