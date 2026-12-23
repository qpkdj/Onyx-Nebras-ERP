import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

class UsersScreen extends StatefulWidget {
  const UsersScreen({super.key});

  @override
  State<UsersScreen> createState() => _UsersScreenState();
}

class _UsersScreenState extends State<UsersScreen> {
  final List _users = [
    {
      'name': 'المدير المالي',
      'username': 'admin',
      'role': 'مدير نظام',
      'status': 'نشط',
      'permissions': 'كافة الصلاحيات',
      'last_login': 'اليوم • 09:15 ص',
      'invoices': 42,
      'vouchers': 18,
    },
    {
      'name': 'خالد - موزع ومندوب',
      'username': 'khalid_agent',
      'role': 'موزع / مندوب',
      'status': 'نشط',
      'permissions': 'المبيعات + السندات + العملاء',
      'last_login': 'اليوم • 11:40 ص',
      'invoices': 27,
      'vouchers': 9,
    },
    {
      'name': 'أمين المخزن',
      'username': 'store_keeper',
      'role': 'مخازن',
      'status': 'نشط',
      'permissions': 'الأصناف + الجرد + الباركود',
      'last_login': 'أمس • 04:20 م',
      'invoices': 11,
      'vouchers': 0,
    },
  ];

  void _showUserStatement(Map user) {
    showDialog(
      context: context,
      builder: (ctx) => Directionality(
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
                    Text('كشف المستخدم: ${user['name']}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
                    Text('@${user['username']}  •  ${user['role']}', style: const TextStyle(fontSize: 11, color: AppTheme.textMuted)),
                  ],
                ),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _infoRow('حالة الحساب', '${user['status']}', AppTheme.successGreen),
              _infoRow('آخر دخول', '${user['last_login']}', AppTheme.textDark),
              _infoRow('الصلاحيات الممنوحة', '${user['permissions']}', AppTheme.primaryTeal),
              const Divider(height: 20),
              Row(
                children: [
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(color: AppTheme.primaryTeal.withOpacity(0.1), borderRadius: BorderRadius.circular(12)),
                      child: Column(
                        children: [
                          const Text('فواتير منجزة', style: TextStyle(fontSize: 11, color: AppTheme.primaryTeal, fontWeight: FontWeight.bold)),
                          Text('${user['invoices']}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: AppTheme.primaryTeal)),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(color: AppTheme.accentGold.withOpacity(0.14), borderRadius: BorderRadius.circular(12)),
                      child: Column(
                        children: [
                          const Text('سندات مسجلة', style: TextStyle(fontSize: 11, color: Color(0xFF9C7221), fontWeight: FontWeight.bold)),
                          Text('${user['vouchers']}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: Color(0xFF9C7221))),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق')),
          ],
        ),
      ),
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
                decoration: const InputDecoration(labelText: 'الدور والصلاحية'),
                items: const [
                  DropdownMenuItem(value: 'مدير نظام', child: Text('مدير نظام (كامل)')),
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
                    'status': 'نشط',
                    'permissions': role == 'مدير نظام' ? 'كافة الصلاحيات' : 'صلاحيات مخصصة حسب الدور',
                    'last_login': 'لم يسجل دخول بعد',
                    'invoices': 0,
                    'vouchers': 0,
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

  Widget _infoRow(String label, String value, Color color) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(fontSize: 12.5, color: AppTheme.textMuted)),
          Text(value, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold, color: color)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isWide = MediaQuery.of(context).size.width >= 950;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('إدارة المستخدمين وكشوف النشاط', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: AppTheme.textDark)),
                Text('إدارة الصلاحيات، الأدوار، ومتابعة كشف عمل كل مستخدم', style: TextStyle(fontSize: 12, color: AppTheme.textMuted)),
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
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: isWide ? 3 : 1,
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
            childAspectRatio: isWide ? 1.85 : 2.5,
          ),
          itemCount: _users.length,
          itemBuilder: (context, index) {
            final u = _users[index] as Map;
            return InkWell(
              onTap: () => _showUserStatement(u),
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
                          decoration: BoxDecoration(color: AppTheme.successGreen.withOpacity(0.14), borderRadius: BorderRadius.circular(8)),
                          child: Text('${u['status']}', style: const TextStyle(color: AppTheme.successGreen, fontSize: 10.5, fontWeight: FontWeight.bold)),
                        ),
                      ],
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('فواتير: ${u['invoices']}  |  سندات: ${u['vouchers']}', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: AppTheme.textDark)),
                        const Row(
                          children: [
                            Text('كشف المستخدم', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: AppTheme.primaryTeal)),
                            SizedBox(width: 4),
                            Icon(Icons.arrow_back_ios_new_rounded, size: 12, color: AppTheme.primaryTeal),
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
