import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

class UsersScreen extends StatefulWidget {
  const UsersScreen({super.key});

  @override
  State<UsersScreen> createState() => _UsersScreenState();
}

class _UsersScreenState extends State<UsersScreen> {
  String _searchQuery = '';
  String _roleFilter = 'الكل';

  final List _users = [
    {
      'name': 'المدير المالي',
      'username': 'admin',
      'role': 'مدير نظام',
      'active': true,
      'last_login': 'اليوم • 09:15 ص',
      'invoices': 42,
      'vouchers': 18,
      'p_sales': true,
      'p_purchases': true,
      'p_inventory': true,
      'p_reports': true,
      'p_settings': true,
    },
    {
      'name': 'خالد - موزع ومندوب',
      'username': 'khalid_agent',
      'role': 'موزع / مندوب',
      'active': true,
      'last_login': 'اليوم • 11:40 ص',
      'invoices': 27,
      'vouchers': 9,
      'p_sales': true,
      'p_purchases': false,
      'p_inventory': false,
      'p_reports': true,
      'p_settings': false,
    },
    {
      'name': 'أمين المخزن',
      'username': 'store_keeper',
      'role': 'مخازن',
      'active': true,
      'last_login': 'أمس • 04:20 م',
      'invoices': 11,
      'vouchers': 0,
      'p_sales': false,
      'p_purchases': true,
      'p_inventory': true,
      'p_reports': true,
      'p_settings': false,
    },
  ];

  void _showUserDetailsDialog(Map user) {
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
                    SwitchListTile(
                      dense: true,
                      title: const Text('حالة الحساب (نشط)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                      value: user['active'] == true,
                      activeColor: AppTheme.successGreen,
                      onChanged: (v) {
                        setDialogState(() => user['active'] = v);
                        setState(() {});
                      },
                    ),
                    const Divider(),
                    const Align(
                      alignment: Alignment.centerRight,
                      child: Text('الصلاحيات التفصيلية:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5, color: AppTheme.primaryTeal)),
                    ),
                    _permSwitch(user, 'p_sales', 'المبيعات ونقطة البيع', setDialogState),
                    _permSwitch(user, 'p_purchases', 'المشتريات والموردين', setDialogState),
                    _permSwitch(user, 'p_inventory', 'المخازن والباركود', setDialogState),
                    _permSwitch(user, 'p_reports', 'التقارير والتحليل المالي', setDialogState),
                    _permSwitch(user, 'p_settings', 'الإعدادات والنسخ الاحتياطي', setDialogState),
                  ],
                ),
              ),
            ),
            actions: [
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.white),
                onPressed: () => Navigator.pop(ctx),
                child: const Text('تم'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _permSwitch(Map user, String key, String label, StateSetter setDialogState) {
    return SwitchListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      title: Text(label, style: const TextStyle(fontSize: 12.5)),
      value: user[key] == true,
      activeColor: AppTheme.primaryTeal,
      onChanged: (v) {
        setDialogState(() => user[key] = v);
        setState(() {});
      },
    );
  }

  void _showAddUserDialog() {
    final nameCtrl = TextEditingController();
    final userCtrl = TextEditingController();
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
              onPressed: () {
                if (nameCtrl.text.trim().isEmpty || userCtrl.text.trim().isEmpty) return;
                setState(() {
                  _users.add({
                    'name': nameCtrl.text.trim(),
                    'username': userCtrl.text.trim(),
                    'role': role,
                    'active': true,
                    'last_login': 'لم يسجل دخول بعد',
                    'invoices': 0,
                    'vouchers': 0,
                    'p_sales': role != 'مخازن',
                    'p_purchases': role == 'مدير نظام' || role == 'مخازن',
                    'p_inventory': role == 'مدير نظام' || role == 'مخازن',
                    'p_reports': role == 'مدير نظام',
                    'p_settings': role == 'مدير نظام',
                  });
                });
                Navigator.pop(ctx);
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
                Text('التحكم في الأدوار، تفعيل/إيقاف الحسابات، وصلاحيات كل شاشة', style: TextStyle(fontSize: 12, color: AppTheme.textMuted)),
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
            final isActive = u['active'] == true;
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
                        Text('فواتير: ${u['invoices']}  |  سندات: ${u['vouchers']}', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: AppTheme.textDark)),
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
