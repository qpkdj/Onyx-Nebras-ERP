import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import '../database/db_helper.dart';
import '../services/thermal_printer_service.dart';

class SalesScreen extends StatefulWidget {
  const SalesScreen({super.key});

  @override
  State<SalesScreen> createState() => _SalesScreenState();
}

class _SalesScreenState extends State<SalesScreen> {
  List _invoices = [];

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    final data = await DbHelper.instance.getInvoices('sale');
    if (mounted) setState(() => _invoices = data);
  }

  void _showAddInvoiceDialog() {
    final customerCtrl = TextEditingController();
    final totalCtrl = TextEditingController();
    String status = 'مدفوعة';

    showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('فاتورة مبيعات جديدة'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: customerCtrl, decoration: const InputDecoration(labelText: 'اسم العميل')),
              TextField(controller: totalCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'الإجمالي')),
              DropdownButtonFormField<String>(
                value: status,
                decoration: const InputDecoration(labelText: 'الحالة'),
                items: const [
                  DropdownMenuItem(value: 'مدفوعة', child: Text('مدفوعة')),
                  DropdownMenuItem(value: 'آجل', child: Text('آجل')),
                ],
                onChanged: (v) => status = v ?? 'مدفوعة',
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.white),
              onPressed: () async {
                final amount = double.tryParse(totalCtrl.text.trim()) ?? 0.0;
                if (customerCtrl.text.trim().isEmpty || amount <= 0) return;
                final now = DateTime.now();
                final no = 'INV-${now.millisecondsSinceEpoch.toString().substring(7)}';
                await DbHelper.instance.insertInvoice({
                  'invoice_no': no,
                  'kind': 'sale',
                  'party_name': customerCtrl.text.trim(),
                  'date': '${now.day}/${now.month}/${now.year}',
                  'total': amount,
                  'status': status,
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
            const Text('المبيعات والفواتير', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: AppTheme.textDark)),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.white),
              onPressed: _showAddInvoiceDialog,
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
                DataColumn(label: Text('طباعة')),
              ],
              rows: _invoices.map((inv) {
                final isPaid = inv['status'] == 'مدفوعة';
                final color = isPaid ? AppTheme.successGreen : AppTheme.accentGold;
                final total = (inv['total'] as num?)?.toDouble() ?? 0.0;
                return DataRow(cells: [
                  DataCell(Text('${inv['invoice_no']}', style: const TextStyle(fontWeight: FontWeight.bold))),
                  DataCell(Text('${inv['party_name']}')),
                  DataCell(Text('${inv['date']}')),
                  DataCell(Text('\$${total.toStringAsFixed(2)}')),
                  DataCell(Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(color: color.withOpacity(0.15), borderRadius: BorderRadius.circular(12)),
                    child: Text('${inv['status']}', style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.bold)),
                  )),
                  DataCell(
                    IconButton(
                      icon: const Icon(Icons.print, color: AppTheme.primaryTeal),
                      tooltip: 'طباعة حرارية 80mm',
                      onPressed: () {
                        ThermalPrinterService.printInvoice(
                          invoiceNo: '${inv['invoice_no']}',
                          customerName: '${inv['party_name']}',
                          date: '${inv['date']}',
                          total: total,
                          status: '${inv['status']}',
                        );
                      },
                    ),
                  ),
                ]);
              }).toList(),
            ),
          ),
        ),
      ],
    );
  }
}
