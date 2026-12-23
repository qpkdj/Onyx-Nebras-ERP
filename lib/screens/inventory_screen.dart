import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

class InventoryScreen extends StatelessWidget {
  const InventoryScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final items = [
      {'barcode': '6281001', 'name': 'صنف رقم 1 - إلكترونيات', 'qty': '45', 'price': '\$120.00'},
      {'barcode': '6281002', 'name': 'صنف رقم 2 - إكسسوارات', 'qty': '180', 'price': '\$15.00'},
      {'barcode': '6281003', 'name': 'صنف رقم 3 - أجهزة شبكات', 'qty': '12', 'price': '\$85.00'},
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('المخازن والمستودعات › الأصناف', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: AppTheme.textDark)),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.white),
              onPressed: () {},
              icon: const Icon(Icons.qr_code_scanner, size: 16),
              label: const Text('إضافة صنف', style: TextStyle(fontSize: 12)),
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
                DataColumn(label: Text('الباركود')),
                DataColumn(label: Text('اسم الصنف')),
                DataColumn(label: Text('الكمية المتاحة')),
                DataColumn(label: Text('سعر البيع')),
              ],
              rows: items.map((item) {
                return DataRow(cells: [
                  DataCell(Text(item['barcode'] ?? '')),
                  DataCell(Text(item['name'] ?? '', style: const TextStyle(fontWeight: FontWeight.bold))),
                  DataCell(Text(item['qty'] ?? '')),
                  DataCell(Text(item['price'] ?? '', style: const TextStyle(color: AppTheme.successGreen, fontWeight: FontWeight.bold))),
                ]);
              }).toList(),
            ),
          ),
        ),
      ],
    );
  }
}
