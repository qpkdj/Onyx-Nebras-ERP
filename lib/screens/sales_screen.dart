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
  List _catalogItems = [];

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    final invData = await DbHelper.instance.getInvoices('sale');
    final itemData = await DbHelper.instance.getItems();
    if (mounted) {
      setState(() {
        _invoices = invData;
        _catalogItems = itemData;
      });
    }
  }

  void _showDetailedInvoiceDialog() {
    final customerCtrl = TextEditingController(text: 'عميل نقدي');
    final discountCtrl = TextEditingController(text: '0');
    String paymentMethod = 'نقدي';
    List cartLines = [];

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          double subtotal = 0;
          for (final l in cartLines) {
            subtotal += (l['line_total'] as num?)?.toDouble() ?? 0.0;
          }
          final discount = double.tryParse(discountCtrl.text.trim()) ?? 0.0;
          final netTotal = (subtotal - discount).clamp(0.0, double.infinity);

          return Directionality(
            textDirection: TextDirection.rtl,
            child: AlertDialog(
              title: const Text('فاتورة مبيعات تفصيلية (خصم تلقائي من المخزن)', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
              content: SizedBox(
                width: 480,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: TextField(controller: customerCtrl, decoration: const InputDecoration(labelText: 'اسم العميل', isDense: true)),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              value: paymentMethod,
                              decoration: const InputDecoration(labelText: 'طريقة الدفع', isDense: true),
                              items: const [
                                DropdownMenuItem(value: 'نقدي', child: Text('نقدي')),
                                DropdownMenuItem(value: 'آجل', child: Text('آجل')),
                                DropdownMenuItem(value: 'تحويل بنكي', child: Text('تحويل بنكي')),
                              ],
                              onChanged: (v) => setDialogState(() => paymentMethod = v ?? 'نقدي'),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      const Text('اختر صنفاً لإضافته للفاتورة:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: _catalogItems.map((item) {
                          final barcode = '${item['barcode']}';
                          final name = '${item['name']}';
                          final price = (item['price'] as num?)?.toDouble() ?? 0.0;
                          final stock = (item['qty'] as num?)?.toInt() ?? 0;
                          return ActionChip(
                            label: Text('$name ($stock)', style: const TextStyle(fontSize: 11)),
                            onPressed: () {
                              setDialogState(() {
                                final existing = cartLines.indexWhere((e) => e['barcode'] == barcode);
                                if (existing >= 0) {
                                  final newQty = (cartLines[existing]['qty'] as int) + 1;
                                  cartLines[existing]['qty'] = newQty;
                                  cartLines[existing]['line_total'] = newQty * price;
                                } else {
                                  cartLines.add({
                                    'barcode': barcode,
                                    'item_name': name,
                                    'qty': 1,
                                    'price': price,
                                    'discount': 0.0,
                                    'line_total': price,
                                  });
                                }
                              });
                            },
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 12),
                      if (cartLines.isNotEmpty)
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(color: AppTheme.canvasBg, borderRadius: BorderRadius.circular(8)),
                          child: Column(
                            children: cartLines.asMap().entries.map((entry) {
                              final idx = entry.key;
                              final l = entry.value;
                              return Row(
                                children: [
                                  Expanded(child: Text('${l['item_name']}', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold))),
                                  IconButton(
                                    icon: const Icon(Icons.remove_circle_outline, size: 18),
                                    onPressed: () {
                                      setDialogState(() {
                                        final q = (l['qty'] as int) - 1;
                                        if (q <= 0) {
                                          cartLines.removeAt(idx);
                                        } else {
                                          l['qty'] = q;
                                          l['line_total'] = q * ((l['price'] as num).toDouble());
                                        }
                                      });
                                    },
                                  ),
                                  Text('${l['qty']}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                                  IconButton(
                                    icon: const Icon(Icons.add_circle_outline, size: 18),
                                    onPressed: () {
                                      setDialogState(() {
                                        final q = (l['qty'] as int) + 1;
                                        l['qty'] = q;
                                        l['line_total'] = q * ((l['price'] as num).toDouble());
                                      });
                                    },
                                  ),
                                  Text('\$${((l['line_total'] as num).toDouble()).toStringAsFixed(2)}', style: const TextStyle(fontSize: 11)),
                                ],
                              );
                            }).toList(),
                          ),
                        ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: discountCtrl,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(labelText: 'خصم على الفاتورة', isDense: true),
                              onChanged: (_) => setDialogState(() {}),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Text('الصافي: \$${netTotal.toStringAsFixed(2)}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: AppTheme.primaryTeal)),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.white),
                  onPressed: () async {
                    if (cartLines.isEmpty || customerCtrl.text.trim().isEmpty) return;
                    final now = DateTime.now();
                    final no = 'INV-${now.millisecondsSinceEpoch.toString().substring(7)}';
                    await DbHelper.instance.insertDetailedInvoice(
                      {
                        'invoice_no': no,
                        'kind': 'sale',
                        'party_name': customerCtrl.text.trim(),
                        'date': '${now.day}/${now.month}/${now.year}',
                        'subtotal': subtotal,
                        'discount': discount,
                        'total': netTotal,
                        'payment_method': paymentMethod,
                        'status': paymentMethod == 'آجل' ? 'آجل' : 'مدفوعة',
                      },
                      cartLines,
                    );
                    if (ctx.mounted) Navigator.pop(ctx);
                    _loadData();
                  },
                  icon: const Icon(Icons.save, size: 16),
                  label: const Text('حفظ وترحيل'),
                ),
              ],
            ),
          );
        },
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
              onPressed: _showDetailedInvoiceDialog,
              icon: const Icon(Icons.add_shopping_cart, size: 16),
              label: const Text('فاتورة تفصيلية جديدة', style: TextStyle(fontSize: 12)),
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
                DataColumn(label: Text('الدفع')),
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
                  DataCell(Text('${inv['payment_method'] ?? 'نقدي'}')),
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
                      tooltip: 'طباعة حرارية تفصيلية 80mm',
                      onPressed: () async {
                        final lines = await DbHelper.instance.getInvoiceItems('${inv['invoice_no']}');
                        ThermalPrinterService.printInvoice(
                          invoiceNo: '${inv['invoice_no']}',
                          customerName: '${inv['party_name']}',
                          date: '${inv['date']}',
                          total: total,
                          status: '${inv['status']}',
                          lines: lines,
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
