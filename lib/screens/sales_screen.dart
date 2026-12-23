import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

class SalesScreen extends StatelessWidget {
  const SalesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final invoices = [
      {'id': 'INV-1001', 'customer': 'مؤسسة النور التجارية', 'date': '22/12/2026', 'total': '\$4,200.00', 'status': 'مدفوعة'},
      {'id': 'INV-1002', 'customer': 'محلات الأمل', 'date': '23/12/2026', 'total': '\$1,850.00', 'status': 'آجل'},
      {'id': 'INV-1003', 'customer': 'عميل نقدي', 'date': '23/12/2026', 'total': '\$640.00', 'status': 'مدفوعة'},
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('المبيعات والفواتير', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: AppTheme.textDark)),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.white),
              onPressed: () {},
              icon: const Icon(Icons.add_shopping_cart, size: 16),
              label: const Text('فاتورة مبيعات جديدة', style: TextStyle(fontSize: 12)),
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
                DataColumn(label: Text('العميل')),
                DataColumn(label: Text('التاريخ')),
                DataColumn(label: Text('الإجمالي')),
                DataColumn(label: Text('الحالة')),
              ],
              rows: invoices.map((inv) {
                final isPaid = inv['status'] == 'مدفوعة';
                final color = isPaid ? AppTheme.successGreen : AppTheme.accentGold;
                return DataRow(cells: [
                  DataCell(Text(inv['id'] ?? '', style: const TextStyle(fontWeight: FontWeight.bold))),
                  DataCell(Text(inv['customer'] ?? '')),
                  DataCell(Text(inv['date'] ?? '')),
                  DataCell(Text(inv['total'] ?? '')),
                  DataCell(Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(color: color.withOpacity(0.15), borderRadius: BorderRadius.circular(12)),
                    child: Text(inv['status'] ?? '', style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.bold)),
                  )),
                ]);
              }).toList(),
            ),
          ),
        ),
      ],
    );
  }
}
