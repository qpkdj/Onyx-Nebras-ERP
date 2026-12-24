import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import '../database/db_helper.dart';

class UsersScreen extends StatefulWidget {
  const UsersScreen({super.key});

  @override
  State<UsersScreen> createState() => _UsersScreenState();
}

class _UsersScreenState extends State<UsersScreen> {
  List> _users = [];
  String _searchQuery = '';
  final _searchCtrl = TextEditingController();
  bool _loading = true;

  static const List<String> _roles = [
    'مدير النظام',
    'محاسب مالي',
    'كاشير / مبيعات',
    'أمين مخزن',
  ];

  @override
  void initState() {
    super.initState();
    _initAndLoad();
  }

  Future<void> _ensureTable() async {
    final db = await DbHelper.instance.database;
    await db.execute('''
      CREATE TABLE IF NOT EXISTS app_users (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        full_name TEXT NOT NULL,
        username TEXT UNIQUE NOT NULL,
        password TEXT NOT NULL,
        role TEXT NOT NULL,
        is_active INTEGER NOT NULL DEFAULT 1,
        created_at TEXT NOT NULL
      )
    ''');

    final rows = await db.query('app_users');
    if (rows.isEmpty) {
      final now = DateTime.now();
      await db.insert('app_users', {
        'full_name': 'المدير العام',
        'username': 'admin',
        'password': '123',
        'role': 'مدير النظام',
        'is_active': 1,
        'created_at': '${now.day}/${now.month}/${now.year}',
      });
    }
  }

  Future<void> _initAndLoad() async {
    await _ensureTable();
    final db = await DbHelper.instance.database;
    final rows = await db.query('app_users', orderBy: 'id ASC');
    if (!mounted) return;
    setState(() {
      _users = rows;
      _loading = false;
    });
  }

  Future<void> _toggleActive(Map<String, dynamic> user) async {
    final id = user['id'] as int;
    final current = (user['is_active'] as num?)?.toInt() ?? 1;
    final next = current == 1 ? 0 : 1;

    final db = await DbHelper.instance.database;
    await db.update('app_users', {'is_active': next}, where: 'id = ?', whereArgs: [id]);
    await _initAndLoad();
  }

  Future<void> _deleteUser(int id, String username) async {
    if (username.toLowerCase() == 'admin') {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('لا يمكن حذف حساب المدير الرئيسي (admin)')),
      );
      return;
    }
    final db = await DbHelper.instance.database;
    await db.delete('app_users', where: 'id = ?', whereArgs: [id]);
    await _initAndLoad();
  }

  void _showAddOrEditUserDialog({Map<String, dynamic>? existing}) {
    final isEdit = existing != null;
    final isDark = AppTheme.isDark;
    final surfaceColor = isDark ? AppTheme.darkSurface : Colors.white;
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;

    final nameCtrl = TextEditingController(text: isEdit ? '${existing['full_name']}' : '');
    final userCtrl = TextEditingController(text: isEdit ? '${existing['username']}' : '');
    final passCtrl = TextEditingController(text: isEdit ? '${existing['password']}' : '');
    String selectedRole = isEdit ? '${existing['role']}' : 'كاشير / مبيعات';

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            backgroundColor: surfaceColor,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            title: Row(
              children: [
                Icon(
                  isEdit ? Icons.manage_accounts_rounded : Icons.person_add_alt_1_rounded,
                  color: isDark ? AppTheme.lightGold : AppTheme.primaryTeal,
                ),
                const SizedBox(width: 8),
                Text(
                  isEdit ? 'تعديل بيانات المستخدم' : 'إضافة مستخدم جديد',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: titleColor),
                ),
              ],
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'الاسم الكامل',
                      prefixIcon: Icon(Icons.badge_outlined),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: userCtrl,
                    enabled: !isEdit,
                    decoration: const InputDecoration(
                      labelText: 'اسم الدخول (Username)',
                      prefixIcon: Icon(Icons.person_outline_rounded),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: passCtrl,
                    obscureText: true,
                    decoration: const InputDecoration(
                      labelText: 'كلمة المرور',
                      prefixIcon: Icon(Icons.lock_outline_rounded),
                    ),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    value: _roles.contains(selectedRole) ? selectedRole : _roles.first,
                    isExpanded: true,
                    dropdownColor: surfaceColor,
                    decoration: const InputDecoration(
                      labelText: 'الصلاحية / الدور الوظيفي',
                      prefixIcon: Icon(Icons.admin_panel_settings_outlined),
                    ),
                    items: _roles.map((r) => DropdownMenuItem(value: r, child: Text(r))).toList(),
                    onChanged: (v) => setDialogState(() => selectedRole = v ?? _roles.first),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryTeal,
                  foregroundColor: Colors.white,
                ),
                onPressed: () async {
                  final fullName = nameCtrl.text.trim();
                  final username = userCtrl.text.trim();
                  final password = passCtrl.text.trim();
                  if (fullName.isEmpty || username.isEmpty || password.isEmpty) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('أدخل جميع الحقول المطلوبة')),
                    );
                    return;
                  }

                  final db = await DbHelper.instance.database;
                  try {
                    if (isEdit) {
                      await db.update(
                        'app_users',
                        {
                          'full_name': fullName,
                          'password': password,
                          'role': selectedRole,
                        },
                        where: 'id = ?',
                        whereArgs: [existing['id']],
                      );
                    } else {
                      final now = DateTime.now();
                      await db.insert('app_users', {
                        'full_name': fullName,
                        'username': username,
                        'password': password,
                        'role': selectedRole,
                        'is_active': 1,
                        'created_at': '${now.day}/${now.month}/${now.year}',
                      });
                    }
                    if (ctx.mounted) Navigator.pop(ctx);
                    await _initAndLoad();
                  } catch (_) {
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('اسم الدخول مستخدم مسبقاً')),
                      );
                    }
                  }
                },
                icon: const Icon(Icons.save_rounded, size: 16),
                label: Text(isEdit ? 'تحديث' : 'حفظ'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Color _roleColor(String role) {
    switch (role) {
      case 'مدير النظام':
        return AppTheme.accentGold;
      case 'محاسب مالي':
        return AppTheme.primaryTeal;
      case 'كاشير / مبيعات':
        return AppTheme.successGreen;
      default:
        return AppTheme.brightTeal;
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDark;
    final isWide = MediaQuery.of(context).size.width >= 900;
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final innerBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;
    final accentIcon = isDark ? AppTheme.lightGold : AppTheme.primaryTeal;

    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 60),
        child: Center(child: CircularProgressIndicator()),
      );
    }

    final activeCount = _users.where((u) => ((u['is_active'] as num?)?.toInt() ?? 1) == 1).length;
    final filtered = _users.where((u) {
      if (_searchQuery.isEmpty) return true;
      final q = _searchQuery.toLowerCase();
      return '${u['full_name']}'.toLowerCase().contains(q) ||
          '${u['username']}'.toLowerCase().contains(q) ||
          '${u['role']}'.toLowerCase().contains(q);
    }).toList();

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
                  'التحكم في حسابات المحاسبين، الكاشير، وأمناء المخازن',
                  style: TextStyle(fontSize: 11.5, color: mutedColor),
                ),
              ],
            ),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primaryTeal,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              ),
              onPressed: () => _showAddOrEditUserDialog(),
              icon: const Icon(Icons.person_add_alt_1_rounded, size: 18),
              label: const Text('مستخدم جديد', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        ),
        const SizedBox(height: 14),
        GridView.count(
          crossAxisCount: isWide ? 3 : 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: isWide ? 2.4 : 1.6,
          children: [
            _statCard('إجمالي المستخدمين', '${_users.length}', Icons.people_alt_rounded, AppTheme.primaryTeal, isDark, isWide),
            _statCard('الحسابات النشطة', '$activeCount', Icons.verified_user_rounded, AppTheme.successGreen, isDark, isWide),
            _statCard('الحسابات الموقوفة', '${_users.length - activeCount}', Icons.block_rounded, AppTheme.dangerRed, isDark, isWide),
          ],
        ),
        const SizedBox(height: 14),
        Container(
          padding: EdgeInsets.all(isWide ? 16 : 12),
          decoration: AppTheme.cardDecoration(dark: isDark),
          child: Column(
            children: [
              TextField(
                controller: _searchCtrl,
                decoration: InputDecoration(
                  hintText: 'ابحث بالاسم، اسم الدخول، أو الصلاحية...',
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  prefixIcon: Icon(Icons.search_rounded, color: accentIcon, size: 20),
                ),
                onChanged: (v) => setState(() => _searchQuery = v.trim()),
              ),
              const SizedBox(height: 14),
              ...filtered.map((u) {
                final isActive = ((u['is_active'] as num?)?.toInt() ?? 1) == 1;
                final role = '${u['role']}';
                final roleColor = _roleColor(role);
                final username = '${u['username']}';

                return Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: EdgeInsets.symmetric(horizontal: isWide ? 14 : 10, vertical: 10),
                  decoration: BoxDecoration(
                    color: innerBg,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: borderColor),
                  ),
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: isWide ? 20 : 17,
                        backgroundColor: roleColor.withOpacity(isDark ? 0.22 : 0.14),
                        child: Icon(Icons.person_rounded, color: roleColor, size: 20),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${u['full_name']}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: titleColor),
                            ),
                            Text(
                              '@$username  •  $role',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 11, color: mutedColor),
                            ),
                          ],
                        ),
                      ),
                      Switch(
                        value: isActive,
                        activeColor: AppTheme.successGreen,
                        onChanged: username == 'admin' ? null : (_) => _toggleActive(u),
                      ),
                      IconButton(
                        constraints: const BoxConstraints(),
                        padding: const EdgeInsets.all(6),
                        icon: Icon(Icons.edit_outlined, color: accentIcon, size: 19),
                        tooltip: 'تعديل',
                        onPressed: () => _showAddOrEditUserDialog(existing: u),
                      ),
                      if (username != 'admin')
                        IconButton(
                          constraints: const BoxConstraints(),
                          padding: const EdgeInsets.all(6),
                          icon: const Icon(Icons.delete_outline_rounded, color: AppTheme.dangerRed, size: 19),
                          tooltip: 'حذف',
                          onPressed: () => _deleteUser(u['id'] as int, username),
                        ),
                    ],
                  ),
                );
              }),
            ],
          ),
        ),
      ],
    );
  }

  Widget _statCard(String title, String value, IconData icon, Color color, bool isDark, bool isWide) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;

    return Container(
      padding: EdgeInsets.all(isWide ? 14 : 10),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Row(
        children: [
          Container(
            padding: EdgeInsets.all(isWide ? 10 : 8),
            decoration: BoxDecoration(
              color: color.withOpacity(isDark ? 0.22 : 0.12),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: color, size: isWide ? 22 : 19),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: isWide ? 11 : 10, color: mutedColor, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 2),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text(
                    value,
                    style: TextStyle(fontSize: isWide ? 18 : 16, fontWeight: FontWeight.w800, color: titleColor),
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
