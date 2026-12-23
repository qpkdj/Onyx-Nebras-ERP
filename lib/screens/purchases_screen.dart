import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import '../database/db_helper.dart';

class PurchasesScreen extends StatefulWidget {
  const PurchasesScreen({super.key});

  @override
  State<PurchasesScreen> createState() => _PurchasesScreenState();
}

class _PurchasesScreenState extends State<PurchasesScreen> {
  List> _orders = [];

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    final data = await DbHelper.instance.getInvoices('purchase');
    if (mounted) setState(() => _orders = data);
  }

  void _showAddPurchaseDialog() {
    final supplierCtrl = TextEditingController();
    final totalCtrl = TextEditingController();

    showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('فاتورة مشتريات جديدة'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: supplierCtrl, decoration: const InputDecoration(labelText: 'اسم المورد')),
              TextField(controller: totalCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'الإجمالي')),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.white),
              onPressed: () async {
                final amount = double.tryParse(totalCtrl.text.trim()) ?? 0.0;
                if (supplierCtrl.text.trim().isEmpty || amount <= 0) return;
                final now = DateTime.now();
                final no = 'PUR-${now.millisecondsSinceEpoch.toString().substring(7)}';
                await DbHelper.instance.insertInvoice({
                  'invoice_no': no,
                  'kind': 'purchase',
                  'party_name': supplierCtrl.text.trim(),
                  'date': '${now.day}/${now.month}/${now.year}',
                  'total': amount,
                  'status': 'مكتمل',
                });
                if (ctx.mounted) Navigator.pop(ctx);
                _loadData();
              },
              child: const Text('حفظ الفاتورة'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('المشتريات والموردين', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: AppTheme.textDark)),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.white),
              onPressed: _showAddPurchaseDialog,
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
              rows: _orders.map((o) {
                final total = (o['total'] as num?)?.toDouble() ?? 0.0;
                return DataRow(cells: [
                  DataCell(Text('${o['invoice_no']}', style: const TextStyle(fontWeight: FontWeight.bold))),
                  DataCell(Text('${o['party_name']}')),
                  DataCell(Text('${o['date']}')),
                  DataCell(Text('\$${total.toStringAsFixed(2)}')),
                  DataCell(Text('${o['status']}', style: const TextStyle(color: AppTheme.primaryTeal, fontWeight: FontWeight.bold))),
                ]);
              }).toList(),
            ),
          ),
        ),
      ],
    );
  }
}
