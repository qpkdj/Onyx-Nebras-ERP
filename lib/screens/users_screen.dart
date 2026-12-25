import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import '../database/db_helper.dart';

typedef _JsonMap = Map<String, dynamic>;
typedef _BoolMap = Map<String, bool>;
typedef _SqlRow = Map<String, Object?>;

Color _tint(Color color, double opacity) {
  final alpha = (opacity * 255).round().clamp(0, 255);
  return color.withAlpha(alpha);
}

class _ModuleInfo {
  final String key;
  final String label;
  final IconData icon;

  const _ModuleInfo(this.key, this.label, this.icon);
}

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
  final _searchCtrl = TextEditingController();

  int _activeTab = 0; // 0: المستخدمون، 1: مصفوفة الصلاحيات
  bool _loading = true;
  bool _savingPerms = false;
  bool _loadingPerms = false;
  String _searchQuery = '';
  String _selectedRole = 'محاسب';

  List<_JsonMap> _users = [];
  _BoolMap _rolePerms = {};

  static const List<String> _roles = [
    'مدير عام',
    'المدير المالي',
    'محاسب',
    'أمين مخزن',
    'كاشير',
    'مستخدم',
  ];

  static const List<_ModuleInfo> _modules = [
    _ModuleInfo('dashboard', 'الرئيسية ولوحة التحكم', Icons.home_outlined),
    _ModuleInfo(
      'accounts',
      'الحسابات العامة',
      Icons.account_balance_wallet_outlined,
    ),
    _ModuleInfo('sales', 'المبيعات والفواتير', Icons.receipt_long_outlined),
    _ModuleInfo(
      'purchases',
      'المشتريات والموردين',
      Icons.shopping_cart_outlined,
    ),
    _ModuleInfo('inventory', 'المخازن والمستودعات', Icons.inventory_2_outlined),
    _ModuleInfo('treasury', 'الخزينة والبنوك', Icons.account_balance_outlined),
    _ModuleInfo('reports', 'القوائم والتقارير المالية', Icons.analytics_outlined),
    _ModuleInfo('users', 'إدارة المستخدمين', Icons.people_outline_rounded),
    _ModuleInfo('settings', 'الإعدادات والنسخ الاحتياطي', Icons.settings_outlined),
  ];

  @override
  void initState() {
    super.initState();
    _initAndLoad();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _initAndLoad() async {
    try {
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

      final rows = await db.query('erp_users', orderBy: 'id ASC');
      if (!mounted) return;
      setState(() {
        _users = rows.map((e) => _JsonMap.from(e)).toList();
        _loading = false;
      });

      await _loadRolePermissions(_selectedRole);
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      _showSnack('تعذر تحميل بيانات المستخدمين: $e', isError: true);
    }
  }

  Future<void> _reloadUsers() async {
    try {
      final db = await DbHelper.instance.database;
      final rows = await db.query('erp_users', orderBy: 'id ASC');
      if (!mounted) return;
      setState(() {
        _users = rows.map((e) => _JsonMap.from(e)).toList();
      });
    } catch (e) {
      _showSnack('تعذر تحديث قائمة المستخدمين: $e', isError: true);
    }
  }

  bool _isSuperAdminRole(String role) {
    final norm = role.trim().toLowerCase();
    return norm == 'مدير عام' || norm == 'admin';
  }

  _BoolMap _defaultPermissionsForRole(String role) {
    final _BoolMap base = {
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

    if (_isSuperAdminRole(role)) {
      for (final m in _modules) {
        base[m.key] = true;
      }
      return base;
    }

    switch (role) {
      case 'المدير المالي':
        base['accounts'] = true;
        base['sales'] = true;
        base['purchases'] = true;
        base['treasury'] = true;
        base['reports'] = true;
        break;
      case 'محاسب':
        base['accounts'] = true;
        base['sales'] = true;
        base['purchases'] = true;
        base['treasury'] = true;
        base['reports'] = true;
        break;
      case 'أمين مخزن':
        base['inventory'] = true;
        base['purchases'] = true;
        break;
      case 'كاشير':
        base['sales'] = true;
        break;
      default:
        break;
    }
    return base;
  }

  Future<void> _loadRolePermissions(String role) async {
    setState(() {
      _selectedRole = role;
      _loadingPerms = true;
    });

    try {
      final perms = _defaultPermissionsForRole(role);
      if (!_isSuperAdminRole(role)) {
        final db = await DbHelper.instance.database;
        final rows = await db.query(
          'role_permissions',
          where: 'role = ?',
          whereArgs: [role],
        );

        if (rows.isNotEmpty) {
          for (final m in _modules) {
            perms[m.key] = m.key == 'dashboard';
          }
          for (final row in rows) {
            final key = '${row['permission_key'] ?? ''}';
            if (perms.containsKey(key)) {
              final raw = row['allowed'];
              perms[key] = raw == 1 ||
                  raw == true ||
                  '$raw' == '1' ||
                  '$raw'.toLowerCase() == 'true';
            }
          }
        }
      }

      if (!mounted) return;
      setState(() {
        _rolePerms = perms;
        _loadingPerms = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loadingPerms = false);
      _showSnack('تعذر تحميل صلاحيات الدور: $e', isError: true);
    }
  }

  Future<void> _saveRolePermissions() async {
    if (_isSuperAdminRole(_selectedRole)) return;
    setState(() => _savingPerms = true);

    try {
      final db = await DbHelper.instance.database;
      await db.transaction((txn) async {
        for (final m in _modules) {
          final allowed = m.key == 'dashboard' || (_rolePerms[m.key] == true);
          await txn.rawInsert(
            '''
            INSERT OR REPLACE INTO role_permissions (role, permission_key, allowed)
            VALUES (?, ?, ?)
            ''',
            [_selectedRole, m.key, allowed ? 1 : 0],
          );
        }
      });

      if (!mounted) return;
      setState(() => _savingPerms = false);
      _showSnack('تم حفظ صلاحيات دور "$_selectedRole" بنجاح');
    } catch (e) {
      if (!mounted) return;
      setState(() => _savingPerms = false);
      _showSnack('تعذر حفظ الصلاحيات: $e', isError: true);
    }
  }

  Future<void> _openUserDialog({_JsonMap? existing}) async {
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _UserFormDialog(
        existing: existing,
        roles: _roles,
        currentUsername: '${widget.currentUser['username'] ?? ''}',
      ),
    );

    if (saved == true) {
      await _reloadUsers();
      _showSnack(
        existing == null
            ? 'تمت إضافة المستخدم بنجاح'
            : 'تم تحديث بيانات المستخدم بنجاح',
      );
    }
  }

  Future<void> _toggleUserActive(_JsonMap user) async {
    final uname = '${user['username'] ?? ''}'.toLowerCase();
    final currentUname = '${widget.currentUser['username'] ?? ''}'.toLowerCase();

    if (uname == 'admin' || uname == currentUname) {
      _showSnack(
        'لا يمكن إيقاف حساب المدير الرئيسي أو الحساب الحالي',
        isError: true,
      );
      return;
    }

    final id = (user['id'] as num?)?.toInt();
    if (id == null) return;

    final isActive = _isUserActive(user);
    try {
      final db = await DbHelper.instance.database;
      final _SqlRow values = {'is_active': isActive ? 0 : 1};
      await db.update('erp_users', values, where: 'id = ?', whereArgs: [id]);
      await _reloadUsers();
      _showSnack(isActive ? 'تم إيقاف الحساب' : 'تم تفعيل الحساب');
    } catch (e) {
      _showSnack('تعذر تعديل حالة الحساب: $e', isError: true);
    }
  }

  Future<void> _deleteUser(_JsonMap user) async {
    final uname = '${user['username'] ?? ''}'.toLowerCase();
    final currentUname = '${widget.currentUser['username'] ?? ''}'.toLowerCase();

    if (uname == 'admin' || uname == currentUname) {
      _showSnack(
        'لا يمكن حذف حساب المدير الرئيسي أو الحساب الحالي',
        isError: true,
      );
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('تأكيد الحذف'),
          content: Text(
            'هل أنت متأكد من حذف المستخدم "${user['full_name'] ?? user['username']}"؟',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('إلغاء'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.dangerRed,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('حذف'),
            ),
          ],
        ),
      ),
    );

    if (confirmed != true) return;
    final id = (user['id'] as num?)?.toInt();
    if (id == null) return;

    try {
      final db = await DbHelper.instance.database;
      await db.delete('erp_users', where: 'id = ?', whereArgs: [id]);
      await _reloadUsers();
      _showSnack('تم حذف المستخدم بنجاح');
    } catch (e) {
      _showSnack('تعذر حذف المستخدم: $e', isError: true);
    }
  }

  bool _isUserActive(_JsonMap user) {
    final val = user['is_active'];
    return val == 1 || val == true || '$val' == '1';
  }

  List<_JsonMap> get _filteredUsers {
    final q = _searchQuery.trim().toLowerCase();
    if (q.isEmpty) return _users;
    return _users.where((u) {
      final fullName = '${u['full_name'] ?? ''}'.toLowerCase();
      final username = '${u['username'] ?? ''}'.toLowerCase();
      final role = '${u['role'] ?? ''}'.toLowerCase();
      return fullName.contains(q) || username.contains(q) || role.contains(q);
    }).toList();
  }

  void _showSnack(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: isError ? AppTheme.dangerRed : AppTheme.primaryTeal,
        content: Text(message),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDark;
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;

    final totalCount = _users.length;
    final activeCount = _users.where(_isUserActive).length;
    final inactiveCount = totalCount - activeCount;

    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= 700;

        if (_loading) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 60),
            child: Center(child: CircularProgressIndicator()),
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildHeader(isDark, isWide, titleColor, mutedColor),
            const SizedBox(height: 14),
            GridView.count(
              crossAxisCount: isWide ? 4 : 2,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              childAspectRatio: isWide ? 2.3 : 1.9,
              children: [
                _statCard(
                  'إجمالي المستخدمين',
                  '$totalCount',
                  Icons.people_alt_rounded,
                  AppTheme.primaryTeal,
                  isDark,
                ),
                _statCard(
                  'الحسابات النشطة',
                  '$activeCount',
                  Icons.verified_user_rounded,
                  AppTheme.successGreen,
                  isDark,
                ),
                _statCard(
                  'الحسابات الموقوفة',
                  '$inactiveCount',
                  Icons.block_rounded,
                  inactiveCount > 0 ? AppTheme.dangerRed : AppTheme.brightTeal,
                  isDark,
                ),
                _statCard(
                  'الأدوار المعتمدة',
                  '${_roles.length}',
                  Icons.admin_panel_settings_rounded,
                  AppTheme.accentGold,
                  isDark,
                ),
              ],
            ),
            const SizedBox(height: 14),
            _buildTabSwitch(isDark, borderColor, mutedColor),
            const SizedBox(height: 14),
            if (_activeTab == 0)
              _buildUsersSection(
                isDark,
                isWide,
                titleColor,
                mutedColor,
                borderColor,
              )
            else
              _buildPermissionsSection(
                isDark,
                isWide,
                titleColor,
                mutedColor,
                borderColor,
              ),
          ],
        );
      },
    );
  }

  Widget _buildHeader(
    bool isDark,
    bool isWide,
    Color titleColor,
    Color mutedColor,
  ) {
    final addButton = ElevatedButton.icon(
      style: ElevatedButton.styleFrom(
        backgroundColor: AppTheme.primaryTeal,
        foregroundColor: Colors.white,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      onPressed: () => _openUserDialog(),
      icon: const Icon(Icons.person_add_alt_1_rounded, size: 19),
      label: const Text(
        'إضافة مستخدم',
        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
      ),
    );

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(isWide ? 18 : 14),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: isWide
          ? Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'إدارة المستخدمين والصلاحيات',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: titleColor,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        'تحكم كامل في الحسابات ورموز الدخول السريع PIN وصلاحيات كل دور',
                        style: TextStyle(fontSize: 12, color: mutedColor),
                      ),
                    ],
                  ),
                ),
                addButton,
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'إدارة المستخدمين والصلاحيات',
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w800,
                    color: titleColor,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  'إدارة الحسابات ورموز PIN وصلاحيات الأدوار',
                  style: TextStyle(fontSize: 11.5, color: mutedColor),
                ),
                const SizedBox(height: 12),
                SizedBox(width: double.infinity, child: addButton),
              ],
            ),
    );
  }

  Widget _buildTabSwitch(bool isDark, Color borderColor, Color mutedColor) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: isDark ? AppTheme.darkSurface : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: borderColor),
      ),
      child: Row(
        children: [
          Expanded(
            child: _tabButton(
              index: 0,
              label: 'المستخدمون (${_users.length})',
              icon: Icons.people_outline_rounded,
              mutedColor: mutedColor,
            ),
          ),
          Expanded(
            child: _tabButton(
              index: 1,
              label: 'صلاحيات الأدوار',
              icon: Icons.security_rounded,
              mutedColor: mutedColor,
            ),
          ),
        ],
      ),
    );
  }

  Widget _tabButton({
    required int index,
    required String label,
    required IconData icon,
    required Color mutedColor,
  }) {
    final active = _activeTab == index;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () {
        setState(() => _activeTab = index);
        if (index == 1) _loadRolePermissions(_selectedRole);
      },
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
        decoration: BoxDecoration(
          gradient: active ? AppTheme.tealGradient : null,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 17,
              color: active ? AppTheme.lightGold : mutedColor,
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.bold,
                  color: active ? Colors.white : mutedColor,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildUsersSection(
    bool isDark,
    bool isWide,
    Color titleColor,
    Color mutedColor,
    Color borderColor,
  ) {
    final list = _filteredUsers;

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(isWide ? 18 : 12),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _searchCtrl,
            onChanged: (v) => setState(() => _searchQuery = v),
            decoration: InputDecoration(
              hintText: 'ابحث بالاسم أو اسم المستخدم أو الدور...',
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: _searchQuery.isNotEmpty
                  ? IconButton(
                      onPressed: () {
                        _searchCtrl.clear();
                        setState(() => _searchQuery = '');
                      },
                      icon: const Icon(Icons.clear_rounded),
                    )
                  : null,
            ),
          ),
          const SizedBox(height: 14),
          if (list.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 30),
              child: Center(
                child: Text(
                  'لا يوجد مستخدمون مطابقون للبحث',
                  style: TextStyle(color: mutedColor, fontSize: 13),
                ),
              ),
            )
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: list.length,
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (ctx, idx) {
                final u = list[idx];
                return _buildUserCard(
                  u,
                  isDark,
                  isWide,
                  titleColor,
                  mutedColor,
                  borderColor,
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _buildUserCard(
    _JsonMap user,
    bool isDark,
    bool isWide,
    Color titleColor,
    Color mutedColor,
    Color borderColor,
  ) {
    final fullName = '${user['full_name'] ?? ''}'.trim();
    final username = '${user['username'] ?? ''}';
    final displayName = fullName.isEmpty ? username : fullName;
    final role = '${user['role'] ?? 'مستخدم'}';
    final active = _isUserActive(user);
    final isMainAdmin = username.toLowerCase() == 'admin';
    final currentUname = '${widget.currentUser['username'] ?? ''}'.toLowerCase();
    final isSelf = username.toLowerCase() == currentUname;
    final rowBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final statusColor = active ? AppTheme.successGreen : AppTheme.dangerRed;

    final actionRow = Wrap(
      spacing: 4,
      children: [
        IconButton(
          tooltip: 'تعديل البيانات',
          onPressed: () => _openUserDialog(existing: user),
          icon: Icon(
            Icons.edit_outlined,
            color: isDark ? AppTheme.lightGold : AppTheme.primaryTeal,
            size: 20,
          ),
        ),
        if (!isMainAdmin && !isSelf) ...[
          IconButton(
            tooltip: active ? 'إيقاف الحساب' : 'تفعيل الحساب',
            onPressed: () => _toggleUserActive(user),
            icon: Icon(
              active ? Icons.pause_circle_outline : Icons.play_circle_outline,
              color: active ? AppTheme.accentGold : AppTheme.successGreen,
              size: 20,
            ),
          ),
          IconButton(
            tooltip: 'حذف المستخدم',
            onPressed: () => _deleteUser(user),
            icon: const Icon(
              Icons.delete_outline_rounded,
              color: AppTheme.dangerRed,
              size: 20,
            ),
          ),
        ],
      ],
    );

    return Container(
      padding: EdgeInsets.symmetric(horizontal: isWide ? 14 : 10, vertical: 10),
      decoration: BoxDecoration(
        color: rowBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor),
      ),
      child: Row(
        children: [
          CircleAvatar(
            radius: 20,
            backgroundColor: isMainAdmin
                ? _tint(AppTheme.accentGold, 0.22)
                : _tint(AppTheme.primaryTeal, 0.16),
            child: Icon(
              isMainAdmin ? Icons.shield_rounded : Icons.person_rounded,
              color: isMainAdmin ? AppTheme.accentGold : AppTheme.primaryTeal,
              size: 20,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      displayName,
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 13.5,
                        color: titleColor,
                      ),
                    ),
                    _badge(role, AppTheme.primaryTeal, isDark),
                    _badge(active ? 'نشط' : 'موقوف', statusColor, isDark),
                    if (isSelf) _badge('أنت', AppTheme.accentGold, isDark),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  '@$username  •  PIN: ••••',
                  style: TextStyle(fontSize: 11.5, color: mutedColor),
                ),
              ],
            ),
          ),
          actionRow,
        ],
      ),
    );
  }

  Widget _badge(String text, Color color, bool isDark) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: _tint(color, isDark ? 0.22 : 0.12),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: _tint(color, 0.4)),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.bold,
          color: color,
        ),
      ),
    );
  }

  Widget _buildPermissionsSection(
    bool isDark,
    bool isWide,
    Color titleColor,
    Color mutedColor,
    Color borderColor,
  ) {
    final isAdminRole = _isSuperAdminRole(_selectedRole);

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(isWide ? 18 : 12),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'اختر الدور الوظيفي لتعديل صلاحياته:',
            style: TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 13.5,
              color: titleColor,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: _roles.map((r) {
              final selected = _selectedRole == r;
              return ChoiceChip(
                label: Text(
                  r,
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: selected
                        ? (isDark ? AppTheme.lightGold : AppTheme.primaryTeal)
                        : mutedColor,
                  ),
                ),
                selected: selected,
                onSelected: (_) => _loadRolePermissions(r),
                selectedColor: _tint(AppTheme.primaryTeal, 0.22),
              );
            }).toList(),
          ),
          const SizedBox(height: 14),
          if (isAdminRole)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: _tint(AppTheme.accentGold, isDark ? 0.16 : 0.1),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: _tint(AppTheme.accentGold, 0.45)),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.verified_user_rounded,
                    color: AppTheme.accentGold,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'دور "مدير عام" يمتلك جميع الصلاحيات تلقائياً ولا يمكن تقليصها.',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.bold,
                        color: titleColor,
                      ),
                    ),
                  ),
                ],
              ),
            )
          else if (_loadingPerms)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 30),
              child: Center(child: CircularProgressIndicator()),
            )
          else ...[
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: () {
                    setState(() {
                      for (final m in _modules) {
                        _rolePerms[m.key] = true;
                      }
                    });
                  },
                  icon: const Icon(Icons.done_all_rounded, size: 17),
                  label: const Text('تحديد الكل'),
                ),
                OutlinedButton.icon(
                  onPressed: () {
                    setState(() {
                      for (final m in _modules) {
                        _rolePerms[m.key] = m.key == 'dashboard';
                      }
                    });
                  },
                  icon: const Icon(Icons.remove_done_rounded, size: 17),
                  label: const Text('إلغاء الكل'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: _modules.length,
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: isWide ? 3 : 1,
                mainAxisExtent: 74,
                crossAxisSpacing: 10,
                mainAxisSpacing: 10,
              ),
              itemBuilder: (ctx, idx) {
                final mod = _modules[idx];
                final isDashboard = mod.key == 'dashboard';
                final enabled = isDashboard || (_rolePerms[mod.key] == true);
                final tileBg =
                    isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;

                return Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(
                    color: tileBg,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: enabled
                          ? _tint(AppTheme.primaryTeal, 0.5)
                          : borderColor,
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        mod.icon,
                        size: 20,
                        color: enabled ? AppTheme.primaryTeal : mutedColor,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          mod.label,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: enabled ? titleColor : mutedColor,
                          ),
                        ),
                      ),
                      Switch(
                        value: enabled,
                        activeThumbColor: AppTheme.primaryTeal,
                        onChanged: isDashboard
                            ? null
                            : (val) {
                                setState(() {
                                  _rolePerms[mod.key] = val;
                                });
                              },
                      ),
                    ],
                  ),
                );
              },
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: isWide ? 240 : double.infinity,
              height: 44,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryTeal,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onPressed: _savingPerms ? null : _saveRolePermissions,
                icon: _savingPerms
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.save_rounded, size: 19),
                label: Text(
                  _savingPerms ? 'جارٍ الحفظ...' : 'حفظ الصلاحيات',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _statCard(
    String title,
    String value,
    IconData icon,
    Color color,
    bool isDark,
  ) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: _tint(color, isDark ? 0.2 : 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: color, size: 19),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10.5,
                    color: mutedColor,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Text(
                  value,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: titleColor,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _UserFormDialog extends StatefulWidget {
  final _JsonMap? existing;
  final List<String> roles;
  final String currentUsername;

  const _UserFormDialog({
    required this.existing,
    required this.roles,
    required this.currentUsername,
  });

  @override
  State<_UserFormDialog> createState() => _UserFormDialogState();
}

class _UserFormDialogState extends State<_UserFormDialog> {
  late final TextEditingController _fullNameCtrl;
  late final TextEditingController _usernameCtrl;
  late final TextEditingController _passwordCtrl;
  late final TextEditingController _pinCtrl;

  late String _selectedRole;
  late bool _isActive;
  bool _obscurePass = true;
  bool _saving = false;
  String? _errorText;

  bool get _isEditing => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _fullNameCtrl = TextEditingController(text: '${e?['full_name'] ?? ''}');
    _usernameCtrl = TextEditingController(text: '${e?['username'] ?? ''}');
    _passwordCtrl = TextEditingController();
    _pinCtrl = TextEditingController(text: '${e?['pin'] ?? '1234'}');

    final existingRole = '${e?['role'] ?? ''}';
    if (existingRole.isNotEmpty && widget.roles.contains(existingRole)) {
      _selectedRole = existingRole;
    } else if (existingRole.isNotEmpty) {
      _selectedRole = widget.roles.last;
    } else {
      _selectedRole = 'محاسب';
    }

    final rawActive = e?['is_active'];
    _isActive = e == null ||
        rawActive == 1 ||
        rawActive == true ||
        '$rawActive' == '1';
  }

  @override
  void dispose() {
    _fullNameCtrl.dispose();
    _usernameCtrl.dispose();
    _passwordCtrl.dispose();
    _pinCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final fullName = _fullNameCtrl.text.trim();
    final username = _usernameCtrl.text.trim();
    final password = _passwordCtrl.text.trim();
    final pin = _pinCtrl.text.trim();

    if (fullName.isEmpty || username.isEmpty) {
      setState(() => _errorText = 'أدخل الاسم الكامل واسم المستخدم');
      return;
    }

    if (!_isEditing && password.isEmpty) {
      setState(() => _errorText = 'أدخل كلمة المرور للمستخدم الجديد');
      return;
    }

    if (pin.isEmpty || pin.length < 4) {
      setState(() => _errorText = 'أدخل رمز PIN من 4 أرقام على الأقل');
      return;
    }

    setState(() {
      _saving = true;
      _errorText = null;
    });

    try {
      final db = await DbHelper.instance.database;

      final existingRows = await db.query(
        'erp_users',
        where: 'LOWER(username) = LOWER(?)',
        whereArgs: [username],
      );

      if (!_isEditing && existingRows.isNotEmpty) {
        setState(() {
          _saving = false;
          _errorText = 'اسم المستخدم مستخدم مسبقاً';
        });
        return;
      }

      if (_isEditing) {
        final id = (widget.existing?['id'] as num?)?.toInt();
        if (existingRows.isNotEmpty) {
          final foundId = (existingRows.first['id'] as num?)?.toInt();
          if (foundId != id) {
            setState(() {
              _saving = false;
              _errorText = 'اسم المستخدم محجوز لحساب آخر';
            });
            return;
          }
        }

        final _SqlRow values = {
          'full_name': fullName,
          'username': username,
          'pin': pin,
          'role': _selectedRole,
          'is_active': _isActive ? 1 : 0,
        };
        if (password.isNotEmpty) {
          values['password'] = password;
        }
        await db.update('erp_users', values, where: 'id = ?', whereArgs: [id]);
      } else {
        final _SqlRow values = {
          'full_name': fullName,
          'username': username,
          'password': password,
          'pin': pin,
          'role': _selectedRole,
          'is_active': _isActive ? 1 : 0,
          'created_at': DateTime.now().toIso8601String(),
        };
        await db.insert('erp_users', values);
      }

      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _errorText = 'تعذر حفظ المستخدم: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final existingUname = '${widget.existing?['username'] ?? ''}'.toLowerCase();
    final isLockedAccount = _isEditing &&
        (existingUname == 'admin' ||
            existingUname == widget.currentUsername.toLowerCase());

    final roleItems = widget.roles.map((r) {
      return DropdownMenuItem<String>(
        value: r,
        child: Text(r),
      );
    }).toList();

    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: Text(_isEditing ? 'تعديل بيانات المستخدم' : 'إضافة مستخدم جديد'),
        content: SingleChildScrollView(
          child: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_errorText != null) ...[
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: _tint(AppTheme.dangerRed, 0.12),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: _tint(AppTheme.dangerRed, 0.4),
                      ),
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
                  const SizedBox(height: 12),
                ],
                TextField(
                  controller: _fullNameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'الاسم الكامل',
                    prefixIcon: Icon(Icons.badge_outlined),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _usernameCtrl,
                  enabled: !isLockedAccount,
                  decoration: const InputDecoration(
                    labelText: 'اسم المستخدم (Login)',
                    prefixIcon: Icon(Icons.person_outline_rounded),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _passwordCtrl,
                  obscureText: _obscurePass,
                  decoration: InputDecoration(
                    labelText: _isEditing
                        ? 'كلمة مرور جديدة (اتركها فارغة للإبقاء)'
                        : 'كلمة المرور',
                    prefixIcon: const Icon(Icons.lock_outline_rounded),
                    suffixIcon: IconButton(
                      onPressed: () =>
                          setState(() => _obscurePass = !_obscurePass),
                      icon: Icon(
                        _obscurePass
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _pinCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'رمز PIN السريع',
                    prefixIcon: Icon(Icons.pin_outlined),
                  ),
                ),
                const SizedBox(height: 10),
                InputDecorator(
                  decoration: const InputDecoration(
                    labelText: 'الدور الوظيفي',
                    prefixIcon: Icon(Icons.admin_panel_settings_outlined),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      isExpanded: true,
                      isDense: true,
                      value: _selectedRole,
                      items: roleItems,
                      onChanged: isLockedAccount
                          ? null
                          : (val) {
                              if (val != null) {
                                setState(() => _selectedRole = val);
                              }
                            },
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    'الحساب نشط',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                  ),
                  value: _isActive,
                  activeThumbColor: AppTheme.primaryTeal,
                  onChanged: isLockedAccount
                      ? null
                      : (v) => setState(() => _isActive = v),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.of(context).pop(false),
            child: const Text('إلغاء'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryTeal,
              foregroundColor: Colors.white,
            ),
            onPressed: _saving ? null : _save,
            child: Text(_saving ? 'جارٍ الحفظ...' : 'حفظ'),
          ),
        ],
      ),
    );
  }
}
