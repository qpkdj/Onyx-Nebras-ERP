import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

class PurchasesScreen extends StatelessWidget {
  const PurchasesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final orders = [
      {'id': 'PUR-201', 'supplier': 'شركة الوفاء للاستيراد', 'date': '20/12/2026', 'total': '\$12,500.00', 'status': 'مكتمل'},
      {'id': 'PUR-202', 'supplier': 'مؤسسة الخليج', 'date': '22/12/2026', 'total': '\$3,400.00', 'status': 'قيد المراجعة'},
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('المشتريات والموردين', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: AppTheme.textDark)),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.white),
              onPressed: () {},
              icon: const Icon(Icons.add, size: 16),
              label: const Text('فاتورة مشتريات جديدة', style: TextStyle(fontSize: 12)),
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
                DataColumn(label: Text('رقم الفاتورة')),
                DataColumn(label: Text('المورد')),
                DataColumn(label: Text('التاريخ')),
                DataColumn(label: Text('الإجمالي')),
                DataColumn(label: Text('الحالة')),
              ],
              rows: orders.map((o) {
                return DataRow(cells: [
                  DataCell(Text(o['id'] ?? '', style: const TextStyle(fontWeight: FontWeight.bold))),
                  DataCell(Text(o['supplier'] ?? '')),
                  DataCell(Text(o['date'] ?? '')),
                  DataCell(Text(o['total'] ?? '')),
                  DataCell(Text(o['status'] ?? '', style: const TextStyle(color: AppTheme.primaryTeal, fontWeight: FontWeight.bold))),
                ]);
              }).toList(),
            ),
          ),
        ),
      ],
    );
  }
}
