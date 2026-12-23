import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

class AccountsScreen extends StatelessWidget {
  const AccountsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final accounts = [
      {'code': '1001', 'name': 'الصندوق الرئيسي', 'type': 'أصول', 'balance': '\$120,450.00'},
      {'code': '1002', 'name': 'بنك الكريمي', 'type': 'أصول', 'balance': '\$195,500.00'},
      {'code': '2001', 'name': 'الموردين', 'type': 'خصوم', 'balance': '\$42,300.00'},
      {'code': '4001', 'name': 'إيرادات المبيعات', 'type': 'إيرادات', 'balance': '\$428,500.00'},
      {'code': '5001', 'name': 'مصروفات الرواتب', 'type': 'مصروفات', 'balance': '\$85,000.00'},
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('الحسابات العامة › دليل الحسابات', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: AppTheme.textDark)),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.white),
              onPressed: () {},
              icon: const Icon(Icons.add, size: 16),
              label: const Text('حساب جديد', style: TextStyle(fontSize: 12)),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: Colors.grey.shade200)),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              columns: const [
                DataColumn(label: Text('رقم الحساب')),
                DataColumn(label: Text('اسم الحساب')),
                DataColumn(label: Text('النوع')),
                DataColumn(label: Text('الرصيد الحالي')),
              ],
              rows: accounts.map((a) {
                return DataRow(cells: [
                  DataCell(Text(a['code'] ?? '')),
                  DataCell(Text(a['name'] ?? '', style: const TextStyle(fontWeight: FontWeight.bold))),
                  DataCell(Text(a['type'] ?? '')),
                  DataCell(Text(a['balance'] ?? '', style: const TextStyle(color: AppTheme.primaryTeal, fontWeight: FontWeight.bold))),
                ]);
              }).toList(),
            ),
          ),
        ),
      ],
    );
  }
}
