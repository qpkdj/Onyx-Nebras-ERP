import 'dart:math';
import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import '../database/db_helper.dart';

class UsersScreen extends StatefulWidget {
  final Map<String, dynamic> currentUser;

  const UsersScreen({
    super.key,
    required this.currentUser,
  });

  @override
  State<UsersScreen> createState() => _UsersScreenState();
}

class _UsersScreenState extends State<UsersScreen> {
  // 0: المستخدمون، 1: مصفوفة الصلاحيات
  int _activeTab = 0;
  bool _loading = true;
  bool _busy = false;

  List> _users = [];
  String _selectedRole = 'كاشير';
  Map<String, bool> _rolePerms = {};

  static const List<String> _roles = [
    'مدير عام',
    'محاسب',
    'كاشير',
    'أمين مخزن',
    'مشرف مبيعات',
  ];

  /// نفس مفاتيح الصلاحيات المستخدمة في DashboardScreen
  static const List<({String key, String label, IconData icon})> _modules = [
    (key: 'accounts', label: 'الحسابات العامة', icon: Icons.account_balance_wallet_outlined),
    (key: 'sales', label: 'المبيعات والفواتير', icon: Icons.receipt_long_outlined),
    (key: 'purchases', label: 'المشتريات والموردين', icon: Icons.shopping_cart_outlined),
    (key: 'inventory', label: 'المخازن والمستودعات', icon: Icons.inventory_2_outlined),
    (key: 'treasury', label: 'الخزينة والبنوك', icon: Icons.account_balance_outlined),
    (key: 'reports', label: 'القوائم والتقارير المالية', icon: Icons.analytics_outlined),
    (key: 'users', label: 'إدارة المستخدمين', icon: Icons.people_outline_rounded),
    (key: 'settings', label: 'الإعدادات والنسخ الاحتياطي', icon: Icons.settings_outlined),
  ];

  bool get _isAdmin {
    final role = '${widget.currentUser['role'] ?? ''}'.toLowerCase();
    final uname = '${widget.currentUser['username'] ?? ''}'.toLowerCase();
    return role.contains('مدير') || role.contains('admin') || uname == 'admin';
  }

  @override
  void initState() {
    super.initState();
    _initAndLoad();
  }

  String _generatePassword({int length = 8}) {
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghjkmnpqrstuvwxyz23456789@#';
    final rand = Random.secure();
    return List.generate(length, (_) => chars[rand.nextInt(chars.length)]).join();
  }

  Future<void> _ensureTables() async {
    final db = await DbHelper.instance.database;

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

    // إضافة مستخدم المدير الافتراضي إن كان الجدول فارغاً
    final countRes = await db.rawQuery('SELECT COUNT(*) as c FROM erp_users');
    final count = (countRes.first['c'] as int?) ?? 0;
    if (count == 0) {
      await db.insert('erp_users', {
        'full_name': 'المدير العام',
        'username': 'admin',
        'password': '1234',
        'pin': '1234',
        'role': 'مدير عام',
        'is_active': 1,
        'created_at': DateTime.now().toIso8601String(),
      });
    }
  }

  Future<void> _initAndLoad() async {
    await _ensureTables();
    final db = await DbHelper.instance.database;
    final rows = await db.query('erp_users', orderBy: 'id ASC');
    await _loadPermissionsForRole(_selectedRole, db: db);

    if (!mounted) return;
    setState(() {
      _users = rows.map((e) => Map<String, dynamic>.from(e)).toList();
      _loading = false;
    });
  }

  Future<void> _loadPermissionsForRole(String role, {dynamic db}) async {
    final database = db ?? await DbHelper.instance.database;
    final rows = await database.query(
      'role_permissions',
      where: 'role = ?',
      whereArgs: [role],
    );

    final Map<String, bool> map = {
      for (final m in _modules) m.key: role == 'مدير عام',
    };

    for (final r in rows) {
      final k = '${r['permission_key']}';
      if (map.containsKey(k)) {
        map[k] = '${r['allowed']}' == '1';
      }
    }

    if (!mounted) return;
    setState(() {
      _selectedRole = role;
      _rolePerms = map;
    });
  }

  Future<void> _togglePermission(String key, bool allowed) async {
    if (!_isAdmin) {
      _showMsg('هذه العملية متاحة للمدير العام فقط', AppTheme.dangerRed);
      return;
    }
    if (_selectedRole == 'مدير عام') {
      _showMsg('صلاحيات المدير العام مفعّلة دائماً ولا يمكن تعطيلها', AppTheme.accentGold);
      return;
    }

    setState(() => _rolePerms[key] = allowed);
    final db = await DbHelper.instance.database;
    await db.rawInsert(
      '''
      INSERT OR REPLACE INTO role_permissions (role, permission_key, allowed)
      VALUES (?, ?, ?)
      ''',
      [_selectedRole, key, allowed ? 1 : 0],
    );
  }

  Future<void> _saveAllRolePerms() async {
    if (!_isAdmin) {
      _showMsg('هذه العملية متاحة للمدير العام فقط', AppTheme.dangerRed);
      return;
    }
    if (_selectedRole == 'مدير عام') return;
    setState(() => _busy = true);
    final db = await DbHelper.instance.database;
    for (final entry in _rolePerms.entries) {
      await db.rawInsert(
        '''
        INSERT OR REPLACE INTO role_permissions (role, permission_key, allowed)
        VALUES (?, ?, ?)
        ''',
        [_selectedRole, entry.key, entry.value ? 1 : 0],
      );
    }
    if (!mounted) return;
    setState(() => _busy = false);
    _showMsg('تم حفظ صلاحيات دور ($_selectedRole) بنجاح', AppTheme.successGreen);
  }

  Future<void> _openUserDialog({Map<String, dynamic>? existing}) async {
    if (!_isAdmin) {
      _showMsg(
        'عذراً، إنشاء الموظفين وتعديل كلمات المرور متاح للمدير العام فقط',
        AppTheme.dangerRed,
      );
      return;
    }

    final isEdit = existing != null;
    final nameCtrl = TextEditingController(text: isEdit ? '${existing['full_name'] ?? ''}' : '');
    final userCtrl = TextEditingController(text: isEdit ? '${existing['username'] ?? ''}' : '');
    final passCtrl = TextEditingController(text: isEdit ? '${existing['password'] ?? ''}' : '');
    final pinCtrl = TextEditingController(text: isEdit ? '${existing['pin'] ?? '1234'}' : '1234');
    String role = isEdit ? '${existing['role'] ?? 'كاشير'}' : 'كاشير';
    if (!_roles.contains(role)) role = _roles.first;
    bool isActive = isEdit ? '${existing['is_active'] ?? 1}' != '0' : true;

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            backgroundColor: AppTheme.isDark ? AppTheme.darkSurface : Colors.white,
            title: Text(isEdit ? 'تعديل بيانات المستخدم' : 'إضافة مستخدم جديد'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(labelText: 'الاسم الكامل'),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: userCtrl,
                    enabled: !(isEdit && '${existing['username']}' == 'admin'),
                    decoration: const InputDecoration(labelText: 'اسم المستخدم (للدخول)'),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: passCtrl,
                    decoration: InputDecoration(
                      labelText: 'كلمة المرور',
                      suffixIcon: IconButton(
                        tooltip: 'توليد كلمة مرور عشوائية',
                        icon: const Icon(Icons.auto_awesome_rounded, color: AppTheme.primaryTeal),
                        onPressed: () {
                          setDlgState(() {
                            passCtrl.text = _generatePassword();
                          });
                        },
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: pinCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'رمز PIN السريع'),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    value: role,
                    dropdownColor: AppTheme.isDark ? AppTheme.darkSurface : Colors.white,
                    decoration: const InputDecoration(labelText: 'الدور الوظيفي'),
                    items: _roles.map((r) => DropdownMenuItem(value: r, child: Text(r))).toList(),
                    onChanged: (v) => setDlgState(() => role = v ?? role),
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    activeColor: AppTheme.successGreen,
                    title: const Text('الحساب نشط', style: TextStyle(fontSize: 13)),
                    value: isActive,
                    onChanged: (isEdit && '${existing['username']}' == 'admin')
                        ? null
                        : (v) => setDlgState(() => isActive = v),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('إلغاء'),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryTeal,
                  foregroundColor: Colors.white,
                ),
                onPressed: () async {
                  final u = userCtrl.text.trim();
                  final p = passCtrl.text.trim();
                  if (u.isEmpty || p.isEmpty) {
                    _showMsg('أدخل اسم المستخدم وكلمة المرور', AppTheme.dangerRed);
                    return;
                  }

                  final db = await DbHelper.instance.database;
                  try {
                    if (isEdit) {
                      await db.update(
                        'erp_users',
                        {
                          'full_name': nameCtrl.text.trim().isEmpty ? u : nameCtrl.text.trim(),
                          'username': u,
                          'password': p,
                          'pin': pinCtrl.text.trim().isEmpty ? '1234' : pinCtrl.text.trim(),
                          'role': role,
                          'is_active': isActive ? 1 : 0,
                        },
                        where: 'id = ?',
                        whereArgs: [existing['id']],
                      );
                    } else {
                      await db.insert('erp_users', {
                        'full_name': nameCtrl.text.trim().isEmpty ? u : nameCtrl.text.trim(),
                        'username': u,
                        'password': p,
                        'pin': pinCtrl.text.trim().isEmpty ? '1234' : pinCtrl.text.trim(),
                        'role': role,
                        'is_active': isActive ? 1 : 0,
                        'created_at': DateTime.now().toIso8601String(),
                      });
                    }
                    if (ctx.mounted) Navigator.pop(ctx, true);
                  } catch (e) {
                    _showMsg('اسم المستخدم موجود مسبقاً أو حدث خطأ', AppTheme.dangerRed);
                  }
                },
                child: Text(isEdit ? 'حفظ التعديلات' : 'إضافة'),
              ),
            ],
          ),
        ),
      ),
    );

    nameCtrl.dispose();
    userCtrl.dispose();
    passCtrl.dispose();
    pinCtrl.dispose();

    if (saved == true) {
      await _initAndLoad();
      _showMsg(
        isEdit ? 'تم تحديث بيانات المستخدم' : 'تمت إضافة المستخدم بنجاح',
        AppTheme.successGreen,
      );
    }
  }

  Future<void> _toggleUserActive(Map<String, dynamic> user) async {
    if (!_isAdmin) {
      _showMsg('هذه العملية متاحة للمدير العام فقط', AppTheme.dangerRed);
      return;
    }
    if ('${user['username']}' == 'admin') {
      _showMsg('لا يمكن إيقاف حساب المدير الرئيسي (admin)', AppTheme.accentGold);
      return;
    }
    final nextVal = '${user['is_active'] ?? 1}' == '1' ? 0 : 1;
    final db = await DbHelper.instance.database;
    await db.update(
      'erp_users',
      {'is_active': nextVal},
      where: 'id = ?',
      whereArgs: [user['id']],
    );
    await _initAndLoad();
    _showMsg(nextVal == 1 ? 'تم تفعيل الحساب' : 'تم إيقاف الحساب', AppTheme.primaryTeal);
  }

  Future<void> _deleteUser(Map<String, dynamic> user) async {
    if (!_isAdmin) {
      _showMsg('هذه العملية متاحة للمدير العام فقط', AppTheme.dangerRed);
      return;
    }
    if ('${user['username']}' == 'admin') {
      _showMsg('لا يمكن حذف حساب المدير الرئيسي (admin)', AppTheme.dangerRed);
      return;
    }
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: AppTheme.isDark ? AppTheme.darkSurface : Colors.white,
          title: const Text('تأكيد الحذف'),
          content: Text('هل تريد حذف المستخدم (${user['username']}) نهائياً؟'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: AppTheme.dangerRed, foregroundColor: Colors.white),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('حذف'),
            ),
          ],
        ),
      ),
    );
    if (confirm != true) return;

    final db = await DbHelper.instance.database;
    await db.delete('erp_users', where: 'id = ?', whereArgs: [user['id']]);
    await _initAndLoad();
    _showMsg('تم حذف المستخدم', AppTheme.primaryTeal);
  }

  void _showMsg(String text, Color color) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(backgroundColor: color, content: Text(text)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDark;
    final isWide = MediaQuery.of(context).size.width >= 950;
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final surfaceColor = isDark ? AppTheme.darkSurface : Colors.white;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;

    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 60),
        child: Center(child: CircularProgressIndicator()),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 10,
          runSpacing: 10,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'إدارة المستخدمين والصلاحيات',
                  style: TextStyle(fontSize: isWide ? 20 : 17.5, fontWeight: FontWeight.w800, color: titleColor),
                ),
                Text(
                  'التحكم بالحسابات (erp_users) ومصفوفة صلاحيات الأقسام (role_permissions)',
                  style: TextStyle(fontSize: 11.5, color: mutedColor),
                ),
              ],
            ),
            if (_activeTab == 0 && _isAdmin)
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.white),
                onPressed: () => _openUserDialog(),
                icon: const Icon(Icons.person_add_alt_1_rounded, size: 18),
                label: const Text('إضافة مستخدم', style: TextStyle(fontWeight: FontWeight.bold)),
              ),
          ],
        ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: surfaceColor,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: borderColor),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _tabPill('المستخدمون (${_users.length})', Icons.people_rounded, 0, isDark),
              if (_isAdmin)
                _tabPill('مصفوفة الصلاحيات', Icons.admin_panel_settings_rounded, 1, isDark),
            ],
          ),
        ),
        const SizedBox(height: 14),
        if (_activeTab == 0 || !_isAdmin)
          _buildUsersList(isDark, isWide)
        else
          _buildPermissionsMatrix(isDark, isWide),
      ],
    );
  }

  Widget _buildUsersList(bool isDark, bool isWide) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final innerBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(isWide ? 18 : 14),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        children: _users.map((u) {
          final isActive = '${u['is_active'] ?? 1}' != '0';
          final isRowAdmin = '${u['username']}' == 'admin';
          final statusColor = isActive ? AppTheme.successGreen : AppTheme.dangerRed;

          return Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: innerBg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: borderColor),
            ),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 19,
                  backgroundColor: statusColor.withOpacity(0.15),
                  child: Icon(
                    isRowAdmin ? Icons.shield_rounded : Icons.person_rounded,
                    color: statusColor,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${u['full_name'] ?? u['username']}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: titleColor),
                      ),
                      Text(
                        '${u['username']}  •  ${u['role']}  •  ${isActive ? 'نشط' : 'موقوف'}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11, color: mutedColor),
                      ),
                    ],
                  ),
                ),
                if (_isAdmin) ...[
                  IconButton(
                    tooltip: isActive ? 'إيقاف الحساب' : 'تفعيل الحساب',
                    icon: Icon(
                      isActive ? Icons.toggle_on_rounded : Icons.toggle_off_rounded,
                      color: statusColor,
                      size: 26,
                    ),
                    onPressed: isRowAdmin ? null : () => _toggleUserActive(u),
                  ),
                  IconButton(
                    tooltip: 'تعديل كلمة المرور والصلاحيات',
                    icon: Icon(Icons.edit_rounded, color: isDark ? AppTheme.lightGold : AppTheme.primaryTeal, size: 19),
                    onPressed: () => _openUserDialog(existing: u),
                  ),
                  IconButton(
                    tooltip: 'حذف',
                    icon: const Icon(Icons.delete_outline_rounded, color: AppTheme.dangerRed, size: 19),
                    onPressed: isRowAdmin ? null : () => _deleteUser(u),
                  ),
                ],
              ],
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildPermissionsMatrix(bool isDark, bool isWide) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final innerBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;
    final surfaceColor = isDark ? AppTheme.darkSurface : Colors.white;

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(isWide ? 18 : 14),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  value: _selectedRole,
                  dropdownColor: surfaceColor,
                  decoration: const InputDecoration(
                    labelText: 'اختر الدور لتعديل صلاحياته',
                    prefixIcon: Icon(Icons.badge_outlined),
                  ),
                  items: _roles.map((r) => DropdownMenuItem(value: r, child: Text(r))).toList(),
                  onChanged: (v) {
                    if (v != null) _loadPermissionsForRole(v);
                  },
                ),
              ),
              const SizedBox(width: 12),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryTeal,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                ),
                onPressed: (_busy || _selectedRole == 'مدير عام') ? null : _saveAllRolePerms,
                icon: const Icon(Icons.save_rounded, size: 18),
                label: const Text('حفظ الكل'),
              ),
            ],
          ),
          if (_selectedRole == 'مدير عام') ...[
            const SizedBox(height: 10),
            Text(
              'ملاحظة: دور المدير العام يملك جميع الصلاحيات تلقائياً لضمان عدم قفل النظام.',
              style: TextStyle(fontSize: 11.5, color: mutedColor),
            ),
          ],
          const Divider(height: 22),
          ..._modules.map((m) {
            final allowed = _rolePerms[m.key] ?? (_selectedRole == 'مدير عام');
            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              decoration: BoxDecoration(
                color: innerBg,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: borderColor),
              ),
              child: SwitchListTile(
                contentPadding: EdgeInsets.zero,
                secondary: Icon(m.icon, color: allowed ? AppTheme.primaryTeal : mutedColor),
                activeColor: AppTheme.successGreen,
                title: Text(
                  m.label,
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: titleColor),
                ),
                subtitle: Text(
                  'مفتاح الصلاحية: ${m.key}',
                  style: TextStyle(fontSize: 10.5, color: mutedColor),
                ),
                value: allowed,
                onChanged: _selectedRole == 'مدير عام'
                    ? null
                    : (v) => _togglePermission(m.key, v),
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _tabPill(String label, IconData icon, int index, bool isDark) {
    final active = _activeTab == index;
    final inactiveColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;

    return InkWell(
      onTap: () => setState(() => _activeTab = index),
      borderRadius: BorderRadius.circular(10),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          gradient: active ? AppTheme.tealGradient : null,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: active ? AppTheme.lightGold : inactiveColor),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: active ? Colors.white : inactiveColor,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
