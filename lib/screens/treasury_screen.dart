import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import '../database/db_helper.dart';

class TreasuryScreen extends StatefulWidget {
  const TreasuryScreen({super.key});

  @override
  State<TreasuryScreen> createState() => _TreasuryScreenState();
}

class _TreasuryScreenState extends State<TreasuryScreen> {
  List> _vouchers = [];

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    final data = await DbHelper.instance.getVouchers();
    if (mounted) setState(() => _vouchers = data);
  }

  void _showAddVoucherDialog(String type) {
    final partyCtrl = TextEditingController();
    final amountCtrl = TextEditingController();

    showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text('إضافة $type'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: partyCtrl, decoration: const InputDecoration(labelText: 'الجهة / البيان')),
              TextField(controller: amountCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'المبلغ')),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: type == 'سند قبض' ? AppTheme.successGreen : AppTheme.dangerRed,
                foregroundColor: Colors.white,
              ),
              onPressed: () async {
                final amount = double.tryParse(amountCtrl.text.trim()) ?? 0.0;
                if (partyCtrl.text.trim().isEmpty || amount <= 0) return;
                final now = DateTime.now();
                final prefix = type == 'سند قبض' ? 'RV' : 'PV';
                await DbHelper.instance.insertVoucher({
                  'voucher_no': '$prefix-${now.millisecondsSinceEpoch.toString().substring(7)}',
                  'type': type,
                  'party_name': partyCtrl.text.trim(),
                  'amount': amount,
                  'date': '${now.day}/${now.month}/${now.year}',
                });
                if (ctx.mounted) Navigator.pop(ctx);
                _loadData();
              },
              child: const Text('حفظ السند'),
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
            const Text('الخزينة والبنوك › السندات', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: AppTheme.textDark)),
            Row(
              children: [
                ElevatedButton(
                  style: ElevatedButton.styleFrom(backgroundColor: AppTheme.successGreen, foregroundColor: Colors.white),
                  onPressed: () => _showAddVoucherDialog('سند قبض'),
                  child: const Text('سند قبض', style: TextStyle(fontSize: 12)),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(backgroundColor: AppTheme.dangerRed, foregroundColor: Colors.white),
                  onPressed: () => _showAddVoucherDialog('سند صرف'),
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
              rows: _vouchers.map((v) {
                final isReceipt = v['type'] == 'سند قبض';
                final amount = (v['amount'] as num?)?.toDouble() ?? 0.0;
                return DataRow(cells: [
                  DataCell(Text('${v['voucher_no']}', style: const TextStyle(fontWeight: FontWeight.bold))),
                  DataCell(Text('${v['type']}')),
                  DataCell(Text('${v['party_name']}')),
                  DataCell(Text('${isReceipt ? '+' : '-'}\$${amount.toStringAsFixed(2)}', style: TextStyle(color: isReceipt ? AppTheme.successGreen : AppTheme.dangerRed, fontWeight: FontWeight.bold))),
                  DataCell(Text('${v['date']}')),
                ]);
              }).toList(),
            ),
          ),
        ),
      ],
    );
  }
}
