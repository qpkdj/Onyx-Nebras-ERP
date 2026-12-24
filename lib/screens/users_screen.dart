import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import '../theme/app_theme.dart';
import '../database/db_helper.dart';

class UsersScreen extends StatefulWidget {
  const UsersScreen({super.key});

  @override
  State<UsersScreen> createState() => _UsersScreenState();
}

class _UsersScreenState extends State<UsersScreen> {
  // 0: المستخدمون, 1: مصفوفة الصلاحيات, 2: سجل النشاط والتدقيق
  int _activeTab = 0;
  bool _loading = true;

  List> _users = [];
  List> _logs = [];
  final Map<String, Map<String, bool>> _permissionsMatrix = {};

  String _searchQuery = '';
  String _roleFilter = 'الكل';
  String _selectedRoleForMatrix = 'مدير عام';
  final _searchCtrl = TextEditingController();

  static const List<String> _roles = [
    'مدير عام',
    'مدير فرع',
    'محاسب',
    'كاشير',
    'أمين مخزن',
  ];

  static const List> _permissionDefs = [
    {'key': 'pos_sales', 'label': 'المبيعات ونقطة البيع (POS)'},
    {'key': 'edit_prices', 'label': 'تعديل الأسعار ومنح الخصومات'},
    {'key': 'purchases', 'label': 'المشتريات وفواتير الموردين'},
    {'key': 'inventory', 'label': 'إدارة المخزون والجرد'},
    {'key': 'treasury', 'label': 'الخزينة وإصدار السندات'},
    {'key': 'delete_vouchers', 'label': 'إلغاء وحذف السندات والفواتير'},
    {'key': 'reports', 'label': 'عرض التقارير والكشوفات'},
    {'key': 'profit_loss', 'label': 'الاطلاع على الأرباح والخسائر (P&L)'},
    {'key': 'manage_users', 'label': 'إدارة المستخدمين والصلاحيات'},
    {'key': 'settings_backup', 'label': 'الإعدادات والنسخ الاحتياطي'},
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

  Future<void> _ensureTables() async {
    final db = await DbHelper.instance.database;

    await db.execute('''
      CREATE TABLE IF NOT EXISTS erp_users (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        full_name TEXT NOT NULL,
        username TEXT UNIQUE NOT NULL,
        pin_code TEXT NOT NULL,
        role TEXT NOT NULL,
        branch TEXT NOT NULL DEFAULT 'الفرع الرئيسي',
        is_active INTEGER NOT NULL DEFAULT 1,
        created_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS role_permissions (
        role TEXT NOT NULL,
        perm_key TEXT NOT NULL,
        allowed INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (role, perm_key)
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS audit_logs (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        actor TEXT NOT NULL,
        action TEXT NOT NULL,
        details TEXT NOT NULL,
        created_at TEXT NOT NULL
      )
    ''');

    final existingUsers = await db.query('erp_users');
    if (existingUsers.isEmpty) {
      final now = DateTime.now();
      await db.insert('erp_users', {
        'full_name': 'المدير العام (Admin)',
        'username': 'admin',
        'pin_code': '1234',
        'role': 'مدير عام',
        'branch': 'الفرع الرئيسي',
        'is_active': 1,
        'created_at': '${now.day}/${now.month}/${now.year}',
      });
      await _logAction(db, 'النظام', 'تهيئة', 'إنشاء حساب المدير العام الافتراضي (admin)');
    }

    final existingPerms = await db.query('role_permissions');
    if (existingPerms.isEmpty) {
      for (final role in _roles) {
        for (final p in _permissionDefs) {
          final key = p['key']!;
          bool allow = false;
          if (role == 'مدير عام') {
            allow = true;
          } else if (role == 'مدير فرع') {
            allow = key != 'manage_users' && key != 'settings_backup';
          } else if (role == 'محاسب') {
            allow = ['purchases', 'treasury', 'reports', 'profit_loss'].contains(key);
          } else if (role == 'كاشير') {
            allow = ['pos_sales'].contains(key);
          } else if (role == 'أمين مخزن') {
            allow = ['inventory', 'purchases'].contains(key);
          }
          await db.insert('role_permissions', {
            'role': role,
            'perm_key': key,
            'allowed': allow ? 1 : 0,
          });
        }
      }
    }
  }

  Future<void> _logAction(dynamic db, String actor, String action, String details) async {
    final now = DateTime.now();
    final ts = '${now.day}/${now.month}/${now.year} ${now.hour}:${now.minute.toString().padLeft(2, '0')}';
    await db.insert('audit_logs', {
      'actor': actor,
      'action': action,
      'details': details,
      'created_at': ts,
    });
  }

  Future<void> _initAndLoad() async {
    await _ensureTables();
    final db = await DbHelper.instance.database;
    final users = await db.query('erp_users', orderBy: 'id ASC');
    final perms = await db.query('role_permissions');
    final logs = await db.query('audit_logs', orderBy: 'id DESC', limit: 120);

    _permissionsMatrix.clear();
    for (final role in _roles) {
      _permissionsMatrix[role] = {};
    }
    for (final row in perms) {
      final r = '${row['role']}';
      final k = '${row['perm_key']}';
      _permissionsMatrix.putIfAbsent(r, () => {})[k] = (row['allowed'] as int? ?? 0) == 1;
    }

    if (!mounted) return;
    setState(() {
      _users = users;
      _logs = logs;
      _loading = false;
    });
  }

  // ─────────────────────────────────────────────
  // تصدير سجل النشاط PDF
  // ─────────────────────────────────────────────
  Future<void> _printAuditLogsPdf() async {
    final doc = pw.Document();
    final now = DateTime.now();

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(24),
        build: (pw.Context context) => [
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text('ONYX NEBRAS ULTRA ERP', style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold)),
                  pw.Text('System Audit & Activity Log', style: const pw.TextStyle(fontSize: 11)),
                ],
              ),
              pw.Text('Date: ${now.day}/${now.month}/${now.year}', style: const pw.TextStyle(fontSize: 10)),
            ],
          ),
          pw.Divider(),
          pw.SizedBox(height: 10),
          pw.TableHelper.fromTextArray(
            headers: ['Time', 'Actor', 'Action', 'Details'],
            data: _logs.map((l) => [
              '${l['created_at']}',
              '${l['actor']}',
              '${l['action']}',
              '${l['details']}',
            ]).toList(),
          ),
        ],
      ),
    );

    await Printing.layoutPdf(
      onLayout: (PdfPageFormat format) async => doc.save(),
      name: 'audit_logs.pdf',
    );
  }

  // ─────────────────────────────────────────────
  // إضافة / تعديل مستخدم
  // ─────────────────────────────────────────────
  void _showUserDialog({Map<String, dynamic>? existing}) {
    final isDark = AppTheme.isDark;
    final surfaceColor = isDark ? AppTheme.darkSurface : Colors.white;
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;

    final nameCtrl = TextEditingController(text: existing?['full_name'] ?? '');
    final userCtrl = TextEditingController(text: existing?['username'] ?? '');
    final pinCtrl = TextEditingController(text: existing?['pin_code'] ?? '');
    final branchCtrl = TextEditingController(text: existing?['branch'] ?? 'الفرع الرئيسي');
    String role = existing?['role'] ?? 'كاشير';

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            backgroundColor: surfaceColor,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            title: Text(
              existing == null ? 'إضافة مستخدم جديد' : 'تعديل بيانات المستخدم',
              style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.bold, color: titleColor),
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(labelText: 'الاسم الكامل *'),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: userCtrl,
                    enabled: existing == null,
                    decoration: const InputDecoration(labelText: 'اسم الدخول (Username) *'),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: pinCtrl,
                    obscureText: true,
                    decoration: const InputDecoration(labelText: 'كلمة المرور / رمز PIN *'),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    value: _roles.contains(role) ? role : _roles.first,
                    dropdownColor: surfaceColor,
                    decoration: const InputDecoration(labelText: 'الدور الوظيفي'),
                    items: _roles.map((r) => DropdownMenuItem(value: r, child: Text(r))).toList(),
                    onChanged: (v) => setDialogState(() => role = v ?? role),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: branchCtrl,
                    decoration: const InputDecoration(labelText: 'الفرع'),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.white),
                onPressed: () async {
                  final fullName = nameCtrl.text.trim();
                  final username = userCtrl.text.trim();
                  final pin = pinCtrl.text.trim();
                  final branch = branchCtrl.text.trim().isEmpty ? 'الفرع الرئيسي' : branchCtrl.text.trim();

                  if (fullName.isEmpty || username.isEmpty || pin.isEmpty) {
                    _showMsg('أكمل الاسم واسم الدخول وكلمة المرور', AppTheme.accentGold);
                    return;
                  }

                  final db = await DbHelper.instance.database;
                  try {
                    if (existing == null) {
                      final now = DateTime.now();
                      await db.insert('erp_users', {
                        'full_name': fullName,
                        'username': username,
                        'pin_code': pin,
                        'role': role,
                        'branch': branch,
                        'is_active': 1,
                        'created_at': '${now.day}/${now.month}/${now.year}',
                      });
                      await _logAction(db, 'المدير', 'إضافة مستخدم', 'إضافة المستخدم ($username) بدور [$role]');
                    } else {
                      await db.update(
                        'erp_users',
                        {
                          'full_name': fullName,
                          'pin_code': pin,
                          'role': role,
                          'branch': branch,
                        },
                        where: 'id = ?',
                        whereArgs: [existing['id']],
                      );
                      await _logAction(db, 'المدير', 'تعديل مستخدم', 'تحديث بيانات المستخدم ($username) - الدور [$role]');
                    }
                    if (ctx.mounted) Navigator.pop(ctx);
                    await _initAndLoad();
                    _showMsg(existing == null ? 'تمت إضافة المستخدم بنجاح' : 'تم تحديث البيانات بنجاح', AppTheme.successGreen);
                  } catch (_) {
                    _showMsg('اسم الدخول مسجل مسبقاً', AppTheme.dangerRed);
                  }
                },
                child: Text(existing == null ? 'إضافة' : 'حفظ التعديلات'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _toggleUserActive(Map<String, dynamic> user) async {
    final username = '${user['username']}';
    if (username == 'admin') {
      _showMsg('لا يمكن تجميد حساب المدير العام الأساسي', AppTheme.accentGold);
      return;
    }
    final isActive = (user['is_active'] as int? ?? 1) == 1;
    final db = await DbHelper.instance.database;
    await db.update('erp_users', {'is_active': isActive ? 0 : 1}, where: 'id = ?', whereArgs: [user['id']]);
    await _logAction(db, 'المدير', isActive ? 'تجميد حساب' : 'تفعيل حساب', 'تغيير حالة المستخدم ($username)');
    await _initAndLoad();
    _showMsg(isActive ? 'تم تجميد حساب $username' : 'تم تفعيل حساب $username', AppTheme.primaryTeal);
  }

  Future<void> _deleteUser(Map<String, dynamic> user) async {
    final username = '${user['username']}';
    if (username == 'admin') {
      _showMsg('لا يمكن حذف حساب المدير العام الأساسي', AppTheme.dangerRed);
      return;
    }
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: AppTheme.isDark ? AppTheme.darkSurface : Colors.white,
          title: const Text('تأكيد حذف المستخدم'),
          content: Text('هل أنت متأكد من حذف حساب ($username) نهائياً؟'),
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
    await _logAction(db, 'المدير', 'حذف مستخدم', 'حذف حساب المستخدم ($username)');
    await _initAndLoad();
    _showMsg('تم حذف المستخدم $username', AppTheme.successGreen);
  }

  Future<void> _togglePermission(String role, String permKey, bool value) async {
    if (role == 'مدير عام' && permKey == 'manage_users' && !value) {
      _showMsg('لا يمكن سحب صلاحية إدارة المستخدمين من المدير العام', AppTheme.accentGold);
      return;
    }
    final db = await DbHelper.instance.database;
    await db.update(
      'role_permissions',
      {'allowed': value ? 1 : 0},
      where: 'role = ? AND perm_key = ?',
      whereArgs: [role, permKey],
    );
    setState(() {
      _permissionsMatrix.putIfAbsent(role, () => {})[permKey] = value;
    });
    await _logAction(db, 'المدير', 'تعديل صلاحية', 'دور [$role] - $permKey => ${value ? 'مسموح' : 'ممنوع'}');
  }

  void _showMsg(String text, Color color) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(backgroundColor: color, content: Text(text)));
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

    final activeCount = _users.where((u) => (u['is_active'] as int? ?? 1) == 1).length;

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
                  'المستخدمون • مصفوفة الصلاحيات (RBAC) • سجل النشاط والتدقيق',
                  style: TextStyle(fontSize: 11.5, color: mutedColor),
                ),
              ],
            ),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.white),
              onPressed: () => _showUserDialog(),
              icon: const Icon(Icons.person_add_alt_1_rounded, size: 18),
              label: const Text('إضافة مستخدم', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        ),
        const SizedBox(height: 14),
        GridView.count(
          crossAxisCount: isWide ? 4 : 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: isWide ? 2.15 : 1.5,
          children: [
            _statCard('إجمالي المستخدمين', '${_users.length}', Icons.groups_rounded, AppTheme.primaryTeal, isDark, isWide),
            _statCard('الحسابات النشطة', '$activeCount', Icons.verified_user_rounded, AppTheme.successGreen, isDark, isWide),
            _statCard('الأدوار الوظيفية', '${_roles.length}', Icons.admin_panel_settings_rounded, AppTheme.accentGold, isDark, isWide),
            _statCard('أحداث التدقيق', '${_logs.length}', Icons.history_rounded, AppTheme.brightTeal, isDark, isWide),
          ],
        ),
        const SizedBox(height: 14),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(color: surfaceColor, borderRadius: BorderRadius.circular(12), border: Border.all(color: borderColor)),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _tabPill('المستخدمون (${_users.length})', Icons.people_alt_rounded, 0, isDark),
                _tabPill('مصفوفة الصلاحيات', Icons.security_rounded, 1, isDark),
                _tabPill('سجل النشاط (${_logs.length})', Icons.fact_check_rounded, 2, isDark),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        if (_activeTab == 0)
          _buildUsersTab(isDark, isWide)
        else if (_activeTab == 1)
          _buildPermissionsMatrixTab(isDark, isWide)
        else
          _buildAuditLogTab(isDark, isWide),
      ],
    );
  }

  // ─────────────────────────────────────────────
  // 1. تبويبة المستخدمين
  // ─────────────────────────────────────────────
  Widget _buildUsersTab(bool isDark, bool isWide) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final innerBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;
    final accentIcon = isDark ? AppTheme.lightGold : AppTheme.primaryTeal;

    final filtered = _users.where((u) {
      if (_roleFilter != 'الكل' && '${u['role']}' != _roleFilter) return false;
      if (_searchQuery.isEmpty) return true;
      final q = _searchQuery.toLowerCase();
      return '${u['full_name']}'.toLowerCase().contains(q) ||
          '${u['username']}'.toLowerCase().contains(q) ||
          '${u['branch']}'.toLowerCase().contains(q);
    }).toList();

    return Container(
      padding: EdgeInsets.all(isWide ? 16 : 12),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _searchCtrl,
            decoration: InputDecoration(
              hintText: 'ابحث بالاسم، اسم الدخول، أو الفرع...',
              prefixIcon: Icon(Icons.search_rounded, color: accentIcon),
              isDense: true,
            ),
            onChanged: (v) => setState(() => _searchQuery = v.trim()),
          ),
          const SizedBox(height: 10),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: ['الكل', ..._roles].map((r) {
                final active = _roleFilter == r;
                return Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: InkWell(
                    onTap: () => setState(() => _roleFilter = r),
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                      decoration: BoxDecoration(
                        color: active ? AppTheme.primaryTeal : innerBg,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: active ? AppTheme.primaryTeal : borderColor),
                      ),
                      child: Text(
                        r,
                        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: active ? Colors.white : mutedColor),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 12),
          if (filtered.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 28),
              child: Center(child: Text('لا يوجد مستخدمون مطابقون', style: TextStyle(color: mutedColor))),
            )
          else
            ...filtered.map((u) {
              final isActive = (u['is_active'] as int? ?? 1) == 1;
              final statusColor = isActive ? AppTheme.successGreen : AppTheme.dangerRed;
              return Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(color: innerBg, borderRadius: BorderRadius.circular(12), border: Border.all(color: borderColor)),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 19,
                      backgroundColor: statusColor.withOpacity(isDark ? 0.22 : 0.14),
                      child: Icon(Icons.person_rounded, color: statusColor, size: 20),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('${u['full_name']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: titleColor)),
                          Text('@${u['username']} • ${u['role']} • ${u['branch']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.5, color: mutedColor)),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(color: statusColor.withOpacity(0.15), borderRadius: BorderRadius.circular(8)),
                      child: Text(isActive ? 'نشط' : 'مجمّد', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: statusColor)),
                    ),
                    PopupMenuButton<String>(
                      icon: Icon(Icons.more_vert_rounded, color: accentIcon, size: 19),
                      color: isDark ? AppTheme.darkSurface : Colors.white,
                      onSelected: (val) {
                        if (val == 'edit') _showUserDialog(existing: u);
                        if (val == 'toggle') _toggleUserActive(u);
                        if (val == 'delete') _deleteUser(u);
                      },
                      itemBuilder: (_) => [
                        const PopupMenuItem(value: 'edit', child: Text('تعديل البيانات')),
                        PopupMenuItem(value: 'toggle', child: Text(isActive ? 'تجميد الحساب' : 'تفعيل الحساب')),
                        const PopupMenuItem(value: 'delete', child: Text('حذف المستخدم', style: TextStyle(color: AppTheme.dangerRed))),
                      ],
                    ),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }

  // ─────────────────────────────────────────────
  // 2. تبويبة مصفوفة الصلاحيات (RBAC)
  // ─────────────────────────────────────────────
  Widget _buildPermissionsMatrixTab(bool isDark, bool isWide) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final innerBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;
    final surfaceColor = isDark ? AppTheme.darkSurface : Colors.white;

    final rolePerms = _permissionsMatrix[_selectedRoleForMatrix] ?? {};

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(isWide ? 18 : 14),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 10,
            children: [
              Text('مصفوفة الصلاحيات حسب الدور الوظيفي', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: titleColor)),
              SizedBox(
                width: 200,
                child: DropdownButtonFormField<String>(
                  value: _selectedRoleForMatrix,
                  dropdownColor: surfaceColor,
                  decoration: const InputDecoration(labelText: 'اختر الدور', isDense: true),
                  items: _roles.map((r) => DropdownMenuItem(value: r, child: Text(r))).toList(),
                  onChanged: (v) => setState(() => _selectedRoleForMatrix = v ?? _selectedRoleForMatrix),
                ),
              ),
            ],
          ),
          const Divider(height: 22),
          ..._permissionDefs.map((p) {
            final key = p['key']!;
            final label = p['label']!;
            final allowed = rolePerms[key] ?? false;

            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(color: innerBg, borderRadius: BorderRadius.circular(12), border: Border.all(color: borderColor)),
              child: SwitchListTile(
                contentPadding: EdgeInsets.zero,
                activeColor: AppTheme.successGreen,
                title: Text(label, style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: titleColor)),
                subtitle: Text(
                  allowed ? 'مسموح لهذا الدور' : 'غير مصرح لهذا الدور',
                  style: TextStyle(fontSize: 11, color: allowed ? AppTheme.successGreen : mutedColor),
                ),
                value: allowed,
                onChanged: (v) => _togglePermission(_selectedRoleForMatrix, key, v),
              ),
            );
          }),
        ],
      ),
    );
  }

  // ─────────────────────────────────────────────
  // 3. تبويبة سجل النشاط والتدقيق (Audit Log)
  // ─────────────────────────────────────────────
  Widget _buildAuditLogTab(bool isDark, bool isWide) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final innerBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(isWide ? 16 : 12),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 10,
            runSpacing: 10,
            children: [
              Text('سجل النشاط والتدقيق الأمني (Audit Log)', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.bold, color: titleColor)),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.white),
                onPressed: _printAuditLogsPdf,
                icon: const Icon(Icons.picture_as_pdf_rounded, size: 17),
                label: const Text('تصدير PDF'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (_logs.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 28),
              child: Center(child: Text('لا توجد أحداث مسجلة بعد', style: TextStyle(color: mutedColor))),
            )
          else
            ..._logs.map((l) {
              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(color: innerBg, borderRadius: BorderRadius.circular(10), border: Border.all(color: borderColor)),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 16,
                      backgroundColor: AppTheme.primaryTeal.withOpacity(0.18),
                      child: const Icon(Icons.history_rounded, color: AppTheme.primaryTeal, size: 17),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('${l['action']} — ${l['actor']}', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5, color: titleColor)),
                          Text('${l['details']}', style: TextStyle(fontSize: 11, color: mutedColor)),
                        ],
                      ),
                    ),
                    Text('${l['created_at']}', style: TextStyle(fontSize: 10, color: mutedColor)),
                  ],
                ),
              );
            }),
        ],
      ),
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
            decoration: BoxDecoration(color: color.withOpacity(isDark ? 0.22 : 0.12), borderRadius: BorderRadius.circular(12)),
            child: Icon(icon, color: color, size: isWide ? 22 : 19),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: isWide ? 11 : 10, color: mutedColor, fontWeight: FontWeight.bold)),
                const SizedBox(height: 2),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text(value, style: TextStyle(fontSize: isWide ? 17 : 15, fontWeight: FontWeight.w800, color: titleColor)),
                ),
              ],
            ),
          ),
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
        decoration: BoxDecoration(gradient: active ? AppTheme.tealGradient : null, borderRadius: BorderRadius.circular(10)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: active ? AppTheme.lightGold : inactiveColor),
            const SizedBox(width: 5),
            Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: active ? Colors.white : inactiveColor)),
          ],
        ),
      ),
    );
  }
}
