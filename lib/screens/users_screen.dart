import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import '../database/db_helper.dart';

class UsersScreen extends StatefulWidget {
  const UsersScreen({super.key});

  @override
  State<UsersScreen> createState() => _UsersScreenState();
}

class _UsersScreenState extends State<UsersScreen> {
  String _searchQuery = '';
  String _roleFilter = 'الكل';
  List _users = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadUsers();
  }

  Future<void> _loadUsers() async {
    final rows = await DbHelper.instance.getUsers();
    if (!mounted) return;
    setState(() {
      _users = rows;
      _loading = false;
    });
  }

  void _showUserDetailsDialog(Map user) {
    final int id = (user['id'] as num).toInt();
    bool isActive = ((user['active'] as num?)?.toInt() ?? 1) == 1;
    bool pSales = ((user['p_sales'] as num?)?.toInt() ?? 0) == 1;
    bool pPurchases = ((user['p_purchases'] as num?)?.toInt() ?? 0) == 1;
    bool pInventory = ((user['p_inventory'] as num?)?.toInt() ?? 0) == 1;
    bool pReports = ((user['p_reports'] as num?)?.toInt() ?? 0) == 1;
    bool pSettings = ((user['p_settings'] as num?)?.toInt() ?? 0) == 1;
    final passCtrl = TextEditingController(text: '${user['password'] ?? '1234'}');

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            title: Row(
              children: [
                CircleAvatar(
                  backgroundColor: AppTheme.primaryTeal.withOpacity(0.14),
                  child: const Icon(Icons.person_rounded, color: AppTheme.primaryTeal),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${user['name']}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
                      Text('@${user['username']}  •  ${user['role']}', style: const TextStyle(fontSize: 11, color: AppTheme.textMuted)),
                    ],
                  ),
                ),
              ],
            ),
            content: SizedBox(
              width: 420,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: passCtrl,
                      decoration: const InputDecoration(labelText: 'كلمة المرور', prefixIcon: Icon(Icons.lock_outline_rounded)),
                    ),
                    const SizedBox(height: 8),
                    SwitchListTile(
                      dense: true,
                      title: const Text('حالة الحساب (نشط)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                      value: isActive,
                      activeColor: AppTheme.successGreen,
                      onChanged: (v) => setDialogState(() => isActive = v),
                    ),
                    const Divider(),
                    const Align(
                      alignment: Alignment.centerRight,
                      child: Text('الصلاحيات التفصيلية:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5, color: AppTheme.primaryTeal)),
                    ),
                    SwitchListTile(dense: true, contentPadding: EdgeInsets.zero, title: const Text('المبيعات ونقطة البيع', style: TextStyle(fontSize: 12.5)), value: pSales, activeColor: AppTheme.primaryTeal, onChanged: (v) => setDialogState(() => pSales = v)),
                    SwitchListTile(dense: true, contentPadding: EdgeInsets.zero, title: const Text('المشتريات والموردين', style: TextStyle(fontSize: 12.5)), value: pPurchases, activeColor: AppTheme.primaryTeal, onChanged: (v) => setDialogState(() => pPurchases = v)),
                    SwitchListTile(dense: true, contentPadding: EdgeInsets.zero, title: const Text('المخازن والباركود', style: TextStyle(fontSize: 12.5)), value: pInventory, activeColor: AppTheme.primaryTeal, onChanged: (v) => setDialogState(() => pInventory = v)),
                    SwitchListTile(dense: true, contentPadding: EdgeInsets.zero, title: const Text('التقارير والتحليل المالي', style: TextStyle(fontSize: 12.5)), value: pReports, activeColor: AppTheme.primaryTeal, onChanged: (v) => setDialogState(() => pReports = v)),
                    SwitchListTile(dense: true, contentPadding: EdgeInsets.zero, title: const Text('الإعدادات والنسخ الاحتياطي', style: TextStyle(fontSize: 12.5)), value: pSettings, activeColor: AppTheme.primaryTeal, onChanged: (v) => setDialogState(() => pSettings = v)),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.white),
                onPressed: () async {
                  await DbHelper.instance.updateUser(id, {
                    'password': passCtrl.text.trim().isEmpty ? '1234' : passCtrl.text.trim(),
                    'active': isActive ? 1 : 0,
                    'p_sales': pSales ? 1 : 0,
                    'p_purchases': pPurchases ? 1 : 0,
                    'p_inventory': pInventory ? 1 : 0,
                    'p_reports': pReports ? 1 : 0,
                    'p_settings': pSettings ? 1 : 0,
                  });
                  if (ctx.mounted) Navigator.pop(ctx);
                  await _loadUsers();
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(backgroundColor: AppTheme.successGreen, content: Text('تم تحديث صلاحيات المستخدم في SQLite')),
                    );
                  }
                },
                child: const Text('حفظ التغييرات'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showAddUserDialog() {
    final nameCtrl = TextEditingController();
    final userCtrl = TextEditingController();
    final passCtrl = TextEditingController(text: '1234');
    String role = 'كاشير / مبيعات';

    showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          title: const Text('إضافة مستخدم جديد', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'الاسم الكامل')),
              const SizedBox(height: 10),
              TextField(controller: userCtrl, decoration: const InputDecoration(labelText: 'اسم المستخدم (Login)')),
              const SizedBox(height: 10),
              TextField(controller: passCtrl, decoration: const InputDecoration(labelText: 'كلمة المرور')),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                value: role,
                decoration: const InputDecoration(labelText: 'الدور الوظيفي'),
                items: const [
                  DropdownMenuItem(value: 'مدير نظام', child: Text('مدير نظام')),
                  DropdownMenuItem(value: 'كاشير / مبيعات', child: Text('كاشير / مبيعات')),
                  DropdownMenuItem(value: 'موزع / مندوب', child: Text('موزع / مندوب')),
                  DropdownMenuItem(value: 'مخازن', child: Text('مخازن')),
                ],
                onChanged: (v) => role = v ?? 'كاشير / مبيعات',
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.white),
              onPressed: () async {
                if (nameCtrl.text.trim().isEmpty || userCtrl.text.trim().isEmpty) return;
                await DbHelper.instance.insertUser({
                  'name': nameCtrl.text.trim(),
                  'username': userCtrl.text.trim(),
                  'password': passCtrl.text.trim().isEmpty ? '1234' : passCtrl.text.trim(),
                  'role': role,
                  'active': 1,
                  'last_login': 'لم يسجل دخول بعد',
                  'p_sales': role != 'مخازن' ? 1 : 0,
                  'p_purchases': (role == 'مدير نظام' || role == 'مخازن') ? 1 : 0,
                  'p_inventory': (role == 'مدير نظام' || role == 'مخازن') ? 1 : 0,
                  'p_reports': role == 'مدير نظام' ? 1 : 0,
                  'p_settings': role == 'مدير نظام' ? 1 : 0,
                });
                if (ctx.mounted) Navigator.pop(ctx);
                await _loadUsers();
              },
              child: const Text('حفظ المستخدم'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(40),
          child: CircularProgressIndicator(color: AppTheme.primaryTeal),
        ),
      );
    }

    final isWide = MediaQuery.of(context).size.width >= 950;
    final filtered = _users.where((u) {
      if (_roleFilter != 'الكل' && u['role'] != _roleFilter) return false;
      if (_searchQuery.isEmpty) return true;
      final q = _searchQuery.toLowerCase();
      return '${u['name']}'.toLowerCase().contains(q) || '${u['username']}'.toLowerCase().contains(q);
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('إدارة المستخدمين والصلاحيات', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: AppTheme.textDark)),
                Text('محفوظة فعلياً في SQLite مع تحكم كامل بالدخول والصلاحيات', style: TextStyle(fontSize: 12, color: AppTheme.textMuted)),
              ],
            ),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12)),
              onPressed: _showAddUserDialog,
              icon: const Icon(Icons.person_add_rounded, size: 18),
              label: const Text('مستخدم جديد', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: AppTheme.cardDecoration(),
          child: Column(
            children: [
              TextField(
                decoration: const InputDecoration(
                  hintText: 'ابحث بالاسم أو اسم المستخدم...',
                  prefixIcon: Icon(Icons.search_rounded, color: AppTheme.primaryTeal),
                ),
                onChanged: (v) => setState(() => _searchQuery = v.trim()),
              ),
              const SizedBox(height: 10),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: ['الكل', 'مدير نظام', 'موزع / مندوب', 'كاشير / مبيعات', 'مخازن'].map((r) {
                    final active = _roleFilter == r;
                    return Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: InkWell(
                        onTap: () => setState(() => _roleFilter = r),
                        borderRadius: BorderRadius.circular(10),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          decoration: BoxDecoration(
                            color: active ? AppTheme.primaryTeal : AppTheme.canvasBg,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: active ? AppTheme.primaryTeal : AppTheme.borderLight),
                          ),
                          child: Text(r, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: active ? Colors.white : AppTheme.textMuted)),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: isWide ? 3 : 1,
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
            childAspectRatio: isWide ? 1.85 : 2.5,
          ),
          itemCount: filtered.length,
          itemBuilder: (context, index) {
            final u = filtered[index] as Map;
            final isActive = ((u['active'] as num?)?.toInt() ?? 1) == 1;
            return InkWell(
              onTap: () => _showUserDetailsDialog(u),
              borderRadius: BorderRadius.circular(16),
              child: Container(
                padding: const EdgeInsets.all(16),
                decoration: AppTheme.cardDecoration(),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(gradient: AppTheme.tealGradient, borderRadius: BorderRadius.circular(12)),
                          child: const Icon(Icons.person_rounded, color: AppTheme.lightGold, size: 24),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('${u['name']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                              Text('${u['role']}  •  @${u['username']}', style: const TextStyle(fontSize: 11, color: AppTheme.textMuted)),
                            ],
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: (isActive ? AppTheme.successGreen : AppTheme.dangerRed).withOpacity(0.14),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            isActive ? 'نشط' : 'موقوف',
                            style: TextStyle(color: isActive ? AppTheme.successGreen : AppTheme.dangerRed, fontSize: 10.5, fontWeight: FontWeight.bold),
                          ),
                        ),
                      ],
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text('آخر دخول: ${u['last_login'] ?? '-'}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, color: AppTheme.textMuted)),
                        ),
                        const Row(
                          children: [
                            Text('الصلاحيات', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: AppTheme.primaryTeal)),
                            SizedBox(width: 4),
                            Icon(Icons.tune_rounded, size: 13, color: AppTheme.primaryTeal),
                          ],
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}
