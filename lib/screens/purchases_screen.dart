import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import '../database/db_helper.dart';

class PurchasesScreen extends StatefulWidget {
  const PurchasesScreen({super.key});

  @override
  State<PurchasesScreen> createState() => _PurchasesScreenState();
}

class _PurchasesScreenState extends State<PurchasesScreen> {
  int _mode = 0; // 0: فاتورة شراء جديدة, 1: سجل المشتريات
  List _purchases = [];
  List _catalogItems = [];
  List _cart = [];

  final _searchCtrl = TextEditingController();
  final _supplierCtrl = TextEditingController(text: 'مورد عام');
  final _discountCtrl = TextEditingController(text: '0');
  String _paymentMethod = 'نقدي';
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    final purData = await DbHelper.instance.getInvoices('purchase');
    final itemData = await DbHelper.instance.getItems();
    if (!mounted) return;
    setState(() {
      _purchases = purData;
      _catalogItems = itemData;
    });
  }

  double get _subtotal {
    double s = 0;
    for (final l in _cart) {
      s += (l['line_total'] as num?)?.toDouble() ?? 0.0;
    }
    return s;
  }

  double get _discount => double.tryParse(_discountCtrl.text.trim()) ?? 0.0;
  double get _netTotal => (_subtotal - _discount).clamp(0.0, double.infinity);

  void _addToCart(Map item) {
    final barcode = '${item['barcode']}';
    final name = '${item['name']}';
    final costPrice = (item['price'] as num?)?.toDouble() ?? 0.0;
    setState(() {
      final idx = _cart.indexWhere((e) => e['barcode'] == barcode);
      if (idx >= 0) {
        final q = (_cart[idx]['qty'] as int) + 1;
        final p = (_cart[idx]['price'] as num).toDouble();
        _cart[idx]['qty'] = q;
        _cart[idx]['line_total'] = q * p;
      } else {
        _cart.add({
          'barcode': barcode,
          'item_name': name,
          'qty': 1,
          'price': costPrice,
          'discount': 0.0,
          'line_total': costPrice,
        });
      }
    });
  }

  Future<void> _savePurchase() async {
    if (_cart.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('أضف صنفاً واحداً على الأقل إلى فاتورة الشراء')),
      );
      return;
    }
    final now = DateTime.now();
    final no = 'PUR-${now.millisecondsSinceEpoch.toString().substring(7)}';
    final dateStr = '${now.day}/${now.month}/${now.year}';
    final status = _paymentMethod == 'آجل' ? 'آجل' : 'مكتمل';
    final supplier = _supplierCtrl.text.trim().isEmpty ? 'مورد عام' : _supplierCtrl.text.trim();

    await DbHelper.instance.insertDetailedInvoice(
      {
        'invoice_no': no,
        'kind': 'purchase',
        'party_name': supplier,
        'date': dateStr,
        'subtotal': _subtotal,
        'discount': _discount,
        'total': _netTotal,
        'currency': 'USD',
        'payment_method': _paymentMethod,
        'status': status,
      },
      List.from(_cart),
    );

    if (mounted) {
      setState(() {
        _cart = [];
        _discountCtrl.text = '0';
        _supplierCtrl.text = 'مورد عام';
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.successGreen,
          content: Text('تم حفظ فاتورة المشتريات $no وتوريد الكميات إلى المخزن بنجاح'),
        ),
      );
    }
    await _loadData();
  }

  @override
  Widget build(BuildContext context) {
    final isWide = MediaQuery.of(context).size.width >= 950;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('المشتريات والموردين', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: AppTheme.textDark)),
                Text('توريد أصناف جديدة مع زيادة تلقائية في رصيد المخزن', style: TextStyle(fontSize: 12, color: AppTheme.textMuted)),
              ],
            ),
            Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: AppTheme.borderLight)),
              child: Row(
                children: [
                  _modePill('فاتورة شراء', Icons.add_shopping_cart_rounded, 0),
                  _modePill('السجل (${_purchases.length})', Icons.history_rounded, 1),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        if (_mode == 0) _buildPurchaseWorkspace(isWide) else _buildHistory(),
      ],
    );
  }

  Widget _modePill(String label, IconData icon, int index) {
    final active = _mode == index;
    return InkWell(
      onTap: () {
        setState(() => _mode = index);
        if (index == 1) _loadData();
      },
      borderRadius: BorderRadius.circular(10),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          gradient: active ? AppTheme.goldGradient : null,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            Icon(icon, size: 16, color: active ? AppTheme.sidebarBg : AppTheme.textMuted),
            const SizedBox(width: 6),
            Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: active ? AppTheme.sidebarBg : AppTheme.textMuted)),
          ],
        ),
      ),
    );
  }

  Widget _buildPurchaseWorkspace(bool isWide) {
    final filtered = _catalogItems.where((it) {
      if (_searchQuery.isEmpty) return true;
      final q = _searchQuery.toLowerCase();
      return '${it['name']}'.toLowerCase().contains(q) || '${it['barcode']}'.toLowerCase().contains(q);
    }).toList();

    final productsPanel = Container(
      padding: const EdgeInsets.all(16),
      decoration: AppTheme.cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _searchCtrl,
            decoration: const InputDecoration(
              hintText: 'ابحث عن صنف لتوريده إلى المخزن...',
              prefixIcon: Icon(Icons.search_rounded, color: AppTheme.accentGold),
            ),
            onChanged: (v) => setState(() => _searchQuery = v.trim()),
          ),
          const SizedBox(height: 16),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: isWide ? 3 : 2,
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              childAspectRatio: 1.25,
            ),
            itemCount: filtered.length,
            itemBuilder: (context, index) {
              final item = filtered[index];
              final price = (item['price'] as num?)?.toDouble() ?? 0.0;
              final qty = (item['qty'] as num?)?.toInt() ?? 0;
              return InkWell(
                onTap: () => _addToCart(item as Map),
                borderRadius: BorderRadius.circular(14),
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppTheme.canvasBg,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppTheme.borderLight),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: AppTheme.primaryTeal.withOpacity(0.12),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text('الرصيد: $qty', style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: AppTheme.primaryTeal)),
                          ),
                          const Icon(Icons.add_box_rounded, color: AppTheme.accentGold, size: 22),
                        ],
                      ),
                      Text('${item['name']}', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: AppTheme.textDark)),
                      Text('\$${price.toStringAsFixed(2)}', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: AppTheme.textDark)),
                    ],
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );

    final cartPanel = Container(
      padding: const EdgeInsets.all(18),
      decoration: AppTheme.cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text('تفاصيل فاتورة التوريد', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: AppTheme.textDark)),
              if (_cart.isNotEmpty)
                TextButton(
                  onPressed: () => setState(() => _cart = []),
                  child: const Text('تفريغ', style: TextStyle(color: AppTheme.dangerRed, fontSize: 12)),
                ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(controller: _supplierCtrl, decoration: const InputDecoration(labelText: 'اسم المورد', prefixIcon: Icon(Icons.local_shipping_outlined))),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            value: _paymentMethod,
            decoration: const InputDecoration(labelText: 'طريقة السداد', prefixIcon: Icon(Icons.payments_outlined)),
            items: const [
              DropdownMenuItem(value: 'نقدي', child: Text('نقدي (من الصندوق)')),
              DropdownMenuItem(value: 'آجل', child: Text('آجل (ذمم الموردين)')),
              DropdownMenuItem(value: 'تحويل بنكي', child: Text('تحويل بنكي')),
            ],
            onChanged: (v) => setState(() => _paymentMethod = v ?? 'نقدي'),
          ),
          const Divider(height: 22),
          if (_cart.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 28),
              child: Center(
                child: Text('اضغط على أي صنف لإضافته إلى فاتورة الشراء', style: TextStyle(color: AppTheme.textMuted, fontSize: 12)),
              ),
            )
          else
            ..._cart.asMap().entries.map((entry) {
              final idx = entry.key;
              final l = entry.value;
              final price = (l['price'] as num).toDouble();
              final lineTotal = (l['line_total'] as num).toDouble();
              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(color: AppTheme.canvasBg, borderRadius: BorderRadius.circular(10)),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('${l['item_name']}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                          Text('التكلفة: \$${price.toStringAsFixed(2)}', style: const TextStyle(fontSize: 10, color: AppTheme.textMuted)),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.remove_circle_outline, size: 18, color: AppTheme.dangerRed),
                      onPressed: () {
                        setState(() {
                          final q = (l['qty'] as int) - 1;
                          if (q <= 0) {
                            _cart.removeAt(idx);
                          } else {
                            l['qty'] = q;
                            l['line_total'] = q * price;
                          }
                        });
                      },
                    ),
                    Text('${l['qty']}', style: const TextStyle(fontWeight: FontWeight.bold)),
                    IconButton(
                      icon: const Icon(Icons.add_circle_outline, size: 18, color: AppTheme.primaryTeal),
                      onPressed: () {
                        setState(() {
                          final q = (l['qty'] as int) + 1;
                          l['qty'] = q;
                          l['line_total'] = q * price;
                        });
                      },
                    ),
                    SizedBox(
                      width: 60,
                      child: Text('\$${lineTotal.toStringAsFixed(2)}', textAlign: TextAlign.end, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                    ),
                  ],
                ),
              );
            }),
          const Divider(height: 22),
          TextField(
            controller: _discountCtrl,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'خصم المورد (\$)', prefixIcon: Icon(Icons.discount_outlined)),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(gradient: AppTheme.darkExecutiveGradient, borderRadius: BorderRadius.circular(14)),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('صافي فاتورة الشراء', style: TextStyle(color: Colors.white70, fontSize: 13)),
                Text('\$${_netTotal.toStringAsFixed(2)}', style: const TextStyle(color: AppTheme.lightGold, fontSize: 22, fontWeight: FontWeight.w800)),
              ],
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(backgroundColor: AppTheme.accentGold, foregroundColor: AppTheme.sidebarBg, padding: const EdgeInsets.symmetric(vertical: 14)),
              onPressed: _savePurchase,
              icon: const Icon(Icons.inventory_rounded, size: 18),
              label: const Text('اعتماد وتوريد إلى المخزن', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ),
        ],
      ),
    );

    if (isWide) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(flex: 3, child: productsPanel),
          const SizedBox(width: 18),
          Expanded(flex: 2, child: cartPanel),
        ],
      );
    }
    return Column(
      children: [
        productsPanel,
        const SizedBox(height: 16),
        cartPanel,
      ],
    );
  }

  Widget _buildHistory() {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: AppTheme.cardDecoration(),
      child: Column(
        children: _purchases.map((inv) {
          final isPaid = inv['status'] == 'مكتمل' || inv['status'] == 'مدفوعة';
          final color = isPaid ? AppTheme.successGreen : AppTheme.accentGold;
          final total = (inv['total'] as num?)?.toDouble() ?? 0.0;
          return Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(color: AppTheme.canvasBg, borderRadius: BorderRadius.circular(14), border: Border.all(color: AppTheme.borderLight)),
            child: Row(
              children: [
                CircleAvatar(
                  backgroundColor: AppTheme.accentGold.withOpacity(0.15),
                  child: const Icon(Icons.shopping_bag_rounded, color: AppTheme.accentGold, size: 20),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${inv['party_name']}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                      Text('${inv['invoice_no']}  •  ${inv['date']}  •  ${inv['payment_method'] ?? 'نقدي'}', style: const TextStyle(fontSize: 11, color: AppTheme.textMuted)),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text('\$${total.toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                    Text('${inv['status']}', style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.bold)),
                  ],
                ),
              ],
            ),
          );
        }).toList(),
      ),
    );
  }
}
