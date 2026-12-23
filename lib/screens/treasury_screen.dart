import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

class TreasuryScreen extends StatelessWidget {
  const TreasuryScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final vouchers = [
      {'id': 'RV-501', 'type': 'سند قبض', 'party': 'مؤسسة النور', 'amount': '+\$2,500.00', 'date': '23/12/2026'},
      {'id': 'PV-302', 'type': 'سند صرف', 'party': 'مصروف كهرباء', 'amount': '-\$320.00', 'date': '23/12/2026'},
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('الخزينة والبنوك › السندات', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: AppTheme.textDark)),
            Row(
              children: [
                ElevatedButton(
                  style: ElevatedButton.styleFrom(backgroundColor: AppTheme.successGreen, foregroundColor: Colors.white),
                  onPressed: () {},
                  child: const Text('سند قبض', style: TextStyle(fontSize: 12)),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(backgroundColor: AppTheme.dangerRed, foregroundColor: Colors.white),
                  onPressed: () {},
                  child: const Text('سند صرف', style: TextStyle(fontSize: 12)),
                ),
              ],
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
                DataColumn(label: Text('رقم السند')),
                DataColumn(label: Text('النوع')),
                DataColumn(label: Text('الجهة')),
                DataColumn(label: Text('المبلغ')),
                DataColumn(label: Text('التاريخ')),
              ],
              rows: vouchers.map((v) {
                final isReceipt = v['type'] == 'سند قبض';
                return DataRow(cells: [
                  DataCell(Text(v['id'] ?? '', style: const TextStyle(fontWeight: FontWeight.bold))),
                  DataCell(Text(v['type'] ?? '')),
                  DataCell(Text(v['party'] ?? '')),
                  DataCell(Text(v['amount'] ?? '', style: TextStyle(color: isReceipt ? AppTheme.successGreen : AppTheme.dangerRed, fontWeight: FontWeight.bold))),
                  DataCell(Text(v['date'] ?? '')),
                ]);
              }).toList(),
            ),
          ),
        ),
      ],
    );
  }
}
