import 'package:flutter/material.dart';
import 'package:barcode_widget/barcode_widget.dart';
import '../theme/app_theme.dart';
import '../database/db_helper.dart';

class InventoryScreen extends StatefulWidget {
  const InventoryScreen({super.key});

  @override
  State<InventoryScreen> createState() => _InventoryScreenState();
}

class _InventoryScreenState extends State<InventoryScreen> {
  List _items = [];

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    final data = await DbHelper.instance.getItems();
    if (mounted) setState(() => _items = data);
  }

  void _showBarcodeDialog(String code, String name, double price) {
    showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text(name, textAlign: TextAlign.center, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              BarcodeWidget(
                barcode: Barcode.code128(),
                data: code,
                width: 220,
                height: 80,
              ),
              const SizedBox(height: 10),
              Text('السعر: \$${price.toStringAsFixed(2)}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: AppTheme.primaryTeal)),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق')),
          ],
        ),
      ),
    );
  }

  void _showAddItemDialog() {
    final barcodeCtrl = TextEditingController();
    final nameCtrl = TextEditingController();
    final qtyCtrl = TextEditingController(text: '1');
    final priceCtrl = TextEditingController();

    showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('إضافة صنف جديد'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: barcodeCtrl, decoration: const InputDecoration(labelText: 'الباركود')),
              TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'اسم الصنف')),
              TextField(controller: qtyCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'الكمية')),
              TextField(controller: priceCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'سعر البيع')),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.white),
              onPressed: () async {
                if (barcodeCtrl.text.trim().isEmpty || nameCtrl.text.trim().isEmpty) return;
                await DbHelper.instance.insertItem({
                  'barcode': barcodeCtrl.text.trim(),
                  'name': nameCtrl.text.trim(),
                  'qty': int.tryParse(qtyCtrl.text.trim()) ?? 0,
                  'price': double.tryParse(priceCtrl.text.trim()) ?? 0.0,
                });
                if (ctx.mounted) Navigator.pop(ctx);
                _loadData();
              },
              child: const Text('حفظ الصنف'),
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
            const Text('المخازن والمستودعات › الأصناف', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: AppTheme.textDark)),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.white),
              onPressed: _showAddItemDialog,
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
                DataColumn(label: Text('عرض الملصق')),
              ],
              rows: _items.map((item) {
                final price = (item['price'] as num?)?.toDouble() ?? 0.0;
                final code = '${item['barcode']}';
                final name = '${item['name']}';
                return DataRow(cells: [
                  DataCell(Text(code)),
                  DataCell(Text(name, style: const TextStyle(fontWeight: FontWeight.bold))),
                  DataCell(Text('${item['qty']}')),
                  DataCell(Text('\$${price.toStringAsFixed(2)}', style: const TextStyle(color: AppTheme.successGreen, fontWeight: FontWeight.bold))),
                  DataCell(
                    IconButton(
                      icon: const Icon(Icons.qr_code_2, color: AppTheme.primaryTeal),
                      tooltip: 'عرض الباركود',
                      onPressed: () => _showBarcodeDialog(code, name, price),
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
