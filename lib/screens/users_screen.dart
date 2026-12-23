import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

class UsersScreen extends StatelessWidget {
  const UsersScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final users = [
      {'name': 'المدير المالي', 'role': 'صلاحيات كاملة', 'status': 'نشط'},
      {'name': 'محاسب المبيعات', 'role': 'فواتير وسندات', 'status': 'نشط'},
      {'name': 'أمين المخزن', 'role': 'المخازن والأصناف', 'status': 'نشط'},
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('إدارة المستخدمين والصلاحيات', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: AppTheme.textDark)),
        const SizedBox(height: 16),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: Colors.grey.shade200)),
          child: Column(
            children: users.map((u) {
              return ListTile(
                leading: const CircleAvatar(backgroundColor: AppTheme.sidebarBg, child: Icon(Icons.person, color: AppTheme.accentGold)),
                title: Text(u['name'] ?? '', style: const TextStyle(fontWeight: FontWeight.bold)),
                subtitle: Text(u['role'] ?? ''),
                trailing: Text(u['status'] ?? '', style: const TextStyle(color: AppTheme.successGreen, fontWeight: FontWeight.bold, fontSize: 12)),
              );
            }).toList(),
          ),
        ),
      ],
    );
  }
}
