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
  // 0: نقطة البيع (POS), 1: سجل الفواتير
  int _activeTab = 0;

  List _items = [];
  List _invoices = [];
  final List> _cart = [];

  bool _loading = true;
  String _itemSearch = '';
  String _invoiceSearch = '';
  int _invoiceStatusFilter = 0; // 0: الكل, 1: مدفوعة, 2: آجل

  final _itemSearchCtrl = TextEditingController();
  final _invoiceSearchCtrl = TextEditingController();
  final _customerCtrl = TextEditingController(text: 'عميل نقدي');
  final _discountCtrl = TextEditingController(text: '0');
  final _paidCtrl = TextEditingController();

  String _paymentMethod = 'نقدي';
  String _invoiceStatus = 'مدفوعة';

  static const List<String> _paymentMethods = [
    'نقدي',
    'تحويل بنكي',
    'فيزا / ماستركارد',
    'آجل (ذمم)',
  ];

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  @override
  void dispose() {
    _itemSearchCtrl.dispose();
    _invoiceSearchCtrl.dispose();
    _customerCtrl.dispose();
    _discountCtrl.dispose();
    _paidCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    final items = await DbHelper.instance.getItems();
    final invs = await DbHelper.instance.getInvoices('sale');
    if (!mounted) return;
    setState(() {
      _items = items;
      _invoices = invs;
      _loading = false;
    });
  }

  double get _subTotal {
    double sum = 0.0;
    for (final c in _cart) {
      sum += (c['price'] as double) * (c['qty'] as int);
    }
    return sum;
  }

  double get _discount => (double.tryParse(_discountCtrl.text.trim()) ?? 0.0).clamp(0.0, _subTotal);
  double get _netTotal => (_subTotal - _discount).clamp(0.0, double.infinity);

  void _addToCart(Map item) {
    final barcode = '${item['barcode']}';
    final name = '${item['name']}';
    final price = (item['price'] as num?)?.toDouble() ?? 0.0;
    final stock = (item['qty'] as num?)?.toInt() ?? 0;

    if (stock <= 0) {
      _showMsg('الصنف ($name) نفد من المخزن!', AppTheme.dangerRed);
      return;
    }

    final idx = _cart.indexWhere((c) => c['barcode'] == barcode);
    setState(() {
      if (idx >= 0) {
        final nextQty = (_cart[idx]['qty'] as int) + 1;
        if (nextQty > stock) {
          _showMsg('الكمية المتاحة من ($name) هي $stock فقط', AppTheme.accentGold);
          return;
        }
        _cart[idx]['qty'] = nextQty;
      } else {
        _cart.add({
          'barcode': barcode,
          'name': name,
          'price': price,
          'qty': 1,
          'stock': stock,
        });
      }
    });
  }

  void _updateCartQty(int index, int delta) {
    final item = _cart[index];
    final nextQty = (item['qty'] as int) + delta;
    final maxStock = item['stock'] as int;

    setState(() {
      if (nextQty <= 0) {
        _cart.removeAt(index);
      } else if (nextQty > maxStock) {
        _showMsg('الكمية المتاحة هي $maxStock فقط', AppTheme.accentGold);
      } else {
        item['qty'] = nextQty;
      }
    });
  }

  void _clearCart() {
    setState(() {
      _cart.clear();
      _discountCtrl.text = '0';
      _paidCtrl.clear();
      _customerCtrl.text = 'عميل نقدي';
      _paymentMethod = 'نقدي';
      _invoiceStatus = 'مدفوعة';
    });
  }

  Future<void> _checkout({bool printAfter = false}) async {
    if (_cart.isEmpty) {
      _showMsg('السلة فارغة، أضف أصنافاً أولاً', AppTheme.accentGold);
      return;
    }

    final customer = _customerCtrl.text.trim().isEmpty ? 'عميل نقدي' : _customerCtrl.text.trim();
    final now = DateTime.now();
    final invoiceNo = 'INV-${now.millisecondsSinceEpoch.toString().substring(6)}';
    final dateStr = '${now.day}/${now.month}/${now.year}';
    final status = _paymentMethod == 'آجل (ذمم)' ? 'آجل' : _invoiceStatus;
    final total = _netTotal;
    final disc = _discount;

    final db = await DbHelper.instance.database;

    await db.transaction((txn) async {
      await txn.insert('invoices', {
        'invoice_no': invoiceNo,
        'type': 'sale',
        'party_name': customer,
        'date': dateStr,
        'total': total,
        'discount': disc,
        'payment_method': _paymentMethod,
        'status': status,
      });

      for (final c in _cart) {
        final barcode = '${c['barcode']}';
        final qty = c['qty'] as int;
        final price = c['price'] as double;
        await txn.insert('invoice_items', {
          'invoice_no': invoiceNo,
          'barcode': barcode,
          'name': '${c['name']}',
          'qty': qty,
          'price': price,
          'line_total': qty * price,
        });
        await txn.rawUpdate(
          'UPDATE items SET qty = CASE WHEN qty - ? < 0 THEN 0 ELSE qty - ? END WHERE barcode = ?',
          [qty, qty, barcode],
        );
      }
    });

    final savedLines = _cart
        .map((c) => {
              'name': c['name'],
              'qty': c['qty'],
              'price': c['price'],
              'line_total': (c['qty'] as int) * (c['price'] as double),
            })
        .toList();

    if (printAfter) {
      await ThermalPrinterService.printInvoice(
        invoiceNo: invoiceNo,
        customerName: customer,
        date: dateStr,
        total: total,
        status: status,
        lines: savedLines,
      );
    }

    _clearCart();
    await _loadData();
    _showMsg('تم حفظ فاتورة المبيعات $invoiceNo بنجاح', AppTheme.successGreen);
  }

  void _showMsg(String text, Color color) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(backgroundColor: color, content: Text(text)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDark;
    final isWide = MediaQuery.of(context).size.width >= 950;
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final surfaceColor = isDark ? AppTheme.darkSurface : Colors.white;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;

    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 60),
        child: Center(child: CircularProgressIndicator()),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 10,
          runSpacing: 10,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'المبيعات والفواتير (POS)',
                  style: TextStyle(fontSize: isWide ? 20 : 17.5, fontWeight: FontWeight.w800, color: titleColor),
                ),
                Text(
                  'نقطة بيع سريعة • دفع متعدد • خصم آلي من المخزون • طباعة حرارية',
                  style: TextStyle(fontSize: 11.5, color: mutedColor),
                ),
              ],
            ),
            Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: surfaceColor,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: borderColor),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _tabPill('نقطة البيع', Icons.point_of_sale_rounded, 0, isDark),
                  _tabPill('سجل الفواتير (${_invoices.length})', Icons.receipt_long_rounded, 1, isDark),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        if (_activeTab == 0)
          _buildPosTab(isDark, isWide)
        else
          _buildInvoicesTab(isDark, isWide),
      ],
    );
  }

  Widget _buildPosTab(bool isDark, bool isWide) {
    if (isWide) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(flex: 3, child: _buildProductsCatalog(isDark, isWide)),
          const SizedBox(width: 16),
          Expanded(flex: 2, child: _buildCartPanel(isDark)),
        ],
      );
    }
    return Column(
      children: [
        _buildCartPanel(isDark),
        const SizedBox(height: 14),
        _buildProductsCatalog(isDark, isWide),
      ],
    );
  }

  Widget _buildProductsCatalog(bool isDark, bool isWide) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final innerBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;
    final accentIcon = isDark ? AppTheme.lightGold : AppTheme.primaryTeal;

    final filtered = _items.where((it) {
      if (_itemSearch.isEmpty) return true;
      final q = _itemSearch.toLowerCase();
      return '${it['name']}'.toLowerCase().contains(q) || '${it['barcode']}'.toLowerCase().contains(q);
    }).toList();

    return Container(
      padding: EdgeInsets.all(isWide ? 16 : 12),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _itemSearchCtrl,
            decoration: InputDecoration(
              hintText: 'ابحث باسم الصنف أو امسح الباركود...',
              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              prefixIcon: Icon(Icons.qr_code_scanner_rounded, color: accentIcon, size: 20),
            ),
            onChanged: (v) => setState(() => _itemSearch = v.trim()),
          ),
          const SizedBox(height: 12),
          if (filtered.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 28),
              child: Center(child: Text('لا توجد أصناف مطابقة للبحث', style: TextStyle(color: mutedColor))),
            )
          else
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: isWide ? 3 : 2,
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: isWide ? 1.45 : 1.35,
              ),
              itemCount: filtered.length,
              itemBuilder: (ctx, i) {
                final it = filtered[i] as Map;
                final price = (it['price'] as num?)?.toDouble() ?? 0.0;
                final qty = (it['qty'] as num?)?.toInt() ?? 0;
                final outOfStock = qty <= 0;

                return InkWell(
                  onTap: () => _addToCart(it),
                  borderRadius: BorderRadius.circular(14),
                  child: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: innerBg,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: outOfStock ? AppTheme.dangerRed.withOpacity(0.5) : borderColor,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(
                                '${it['name']}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5, color: titleColor),
                              ),
                            ),
                            Icon(Icons.add_circle_rounded, color: outOfStock ? mutedColor : accentIcon, size: 20),
                          ],
                        ),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              '\$${price.toStringAsFixed(2)}',
                              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5, color: AppTheme.successGreen),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: (outOfStock ? AppTheme.dangerRed : AppTheme.primaryTeal).withOpacity(0.15),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                outOfStock ? 'نفد' : 'متاح: $qty',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                  color: outOfStock ? AppTheme.dangerRed : accentIcon,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _buildCartPanel(bool isDark) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final innerBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;
    final surfaceColor = isDark ? AppTheme.darkSurface : Colors.white;
    final accentIcon = isDark ? AppTheme.lightGold : AppTheme.primaryTeal;

    final paidVal = double.tryParse(_paidCtrl.text.trim()) ?? _netTotal;
    final change = (paidVal - _netTotal) > 0 ? (paidVal - _netTotal) : 0.0;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Icon(Icons.shopping_cart_rounded, color: accentIcon, size: 20),
                  const SizedBox(width: 6),
                  Text('سلة المبيعات (${_cart.length})', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5, color: titleColor)),
                ],
              ),
              if (_cart.isNotEmpty)
                TextButton(
                  onPressed: _clearCart,
                  child: const Text('تفريغ', style: TextStyle(color: AppTheme.dangerRed, fontSize: 12)),
                ),
            ],
          ),
          const Divider(height: 16),
          TextField(
            controller: _customerCtrl,
            decoration: const InputDecoration(
              labelText: 'اسم العميل',
              isDense: true,
              prefixIcon: Icon(Icons.person_outline_rounded, size: 18),
            ),
          ),
          const SizedBox(height: 10),
          if (_cart.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 22),
              child: Center(
                child: Text('اضغط على أي صنف لإضافته إلى الفاتورة', style: TextStyle(color: mutedColor, fontSize: 12)),
              ),
            )
          else
            ...List.generate(_cart.length, (i) {
              final c = _cart[i];
              final lineTotal = (c['price'] as double) * (c['qty'] as int);
              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: innerBg,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: borderColor),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('${c['name']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5, color: titleColor)),
                          Text('\$${(c['price'] as double).toStringAsFixed(2)}', style: TextStyle(fontSize: 10.5, color: mutedColor)),
                        ],
                      ),
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          constraints: const BoxConstraints(),
                          padding: const EdgeInsets.all(4),
                          icon: Icon(Icons.remove_circle_outline, size: 19, color: mutedColor),
                          onPressed: () => _updateCartQty(i, -1),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          child: Text('${c['qty']}', style: TextStyle(fontWeight: FontWeight.bold, color: titleColor)),
                        ),
                        IconButton(
                          constraints: const BoxConstraints(),
                          padding: const EdgeInsets.all(4),
                          icon: Icon(Icons.add_circle_outline, size: 19, color: accentIcon),
                          onPressed: () => _updateCartQty(i, 1),
                        ),
                      ],
                    ),
                    const SizedBox(width: 8),
                    Text('\$${lineTotal.toStringAsFixed(2)}', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5, color: titleColor)),
                  ],
                ),
              );
            }),
          const Divider(height: 18),
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  value: _paymentMethod,
                  isExpanded: true,
                  dropdownColor: surfaceColor,
                  decoration: const InputDecoration(labelText: 'طريقة الدفع', isDense: true),
                  items: _paymentMethods.map((m) => DropdownMenuItem(value: m, child: Text(m, style: const TextStyle(fontSize: 12.5)))).toList(),
                  onChanged: (v) {
                    setState(() {
                      _paymentMethod = v ?? 'نقدي';
                      _invoiceStatus = _paymentMethod == 'آجل (ذمم)' ? 'آجل' : 'مدفوعة';
                    });
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _discountCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'الخصم (\$)', isDense: true),
                  onChanged: (_) => setState(() {}),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _paidCtrl,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              labelText: 'المبلغ المدفوع من العميل (لحساب الباقي)',
              isDense: true,
              prefixIcon: Icon(Icons.payments_outlined, size: 18),
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: innerBg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: borderColor),
            ),
            child: Column(
              children: [
                _summaryRow('الإجمالي الفرعي', '\$${_subTotal.toStringAsFixed(2)}', mutedColor, titleColor),
                if (_discount > 0)
                  _summaryRow('الخصم', '-\$${_discount.toStringAsFixed(2)}', mutedColor, AppTheme.dangerRed),
                const Divider(height: 12),
                _summaryRow('الصافي المطلوب', '\$${_netTotal.toStringAsFixed(2)}', titleColor, AppTheme.successGreen, bold: true),
                if (_paidCtrl.text.trim().isNotEmpty && change > 0)
                  _summaryRow('الباقي للعميل', '\$${change.toStringAsFixed(2)}', mutedColor, AppTheme.accentGold),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.primaryTeal,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                  onPressed: () => _checkout(printAfter: false),
                  icon: const Icon(Icons.check_circle_rounded, size: 18),
                  label: const Text('حفظ الفاتورة', style: TextStyle(fontWeight: FontWeight.bold)),
                ),
              ),
              const SizedBox(width: 8),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.accentGold,
                  foregroundColor: AppTheme.sidebarBg,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                ),
                onPressed: () => _checkout(printAfter: true),
                icon: const Icon(Icons.print_rounded, size: 18),
                label: const Text('طباعة', style: TextStyle(fontWeight: FontWeight.bold)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildInvoicesTab(bool isDark, bool isWide) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final innerBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;
    final accentIcon = isDark ? AppTheme.lightGold : AppTheme.primaryTeal;

    final filtered = _invoices.where((inv) {
      final isPaid = inv['status'] == 'مدفوعة';
      if (_invoiceStatusFilter == 1 && !isPaid) return false;
      if (_invoiceStatusFilter == 2 && isPaid) return false;
      if (_invoiceSearch.isEmpty) return true;
      final q = _invoiceSearch.toLowerCase();
      return '${inv['party_name']}'.toLowerCase().contains(q) || '${inv['invoice_no']}'.toLowerCase().contains(q);
    }).toList();

    return Container(
      padding: EdgeInsets.all(isWide ? 16 : 12),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        children: [
          TextField(
            controller: _invoiceSearchCtrl,
            decoration: InputDecoration(
              hintText: 'ابحث باسم العميل أو رقم الفاتورة...',
              prefixIcon: Icon(Icons.search_rounded, color: accentIcon),
            ),
            onChanged: (v) => setState(() => _invoiceSearch = v.trim()),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _filterChip('الكل (${_invoices.length})', 0, AppTheme.primaryTeal, isDark),
              _filterChip('مدفوعة', 1, AppTheme.successGreen, isDark),
              _filterChip('آجل', 2, AppTheme.accentGold, isDark),
            ],
          ),
          const SizedBox(height: 12),
          if (filtered.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 28),
              child: Center(child: Text('لا توجد فواتير مطابقة', style: TextStyle(color: mutedColor))),
            )
          else
            ...filtered.map((inv) {
              final total = (inv['total'] as num?)?.toDouble() ?? 0.0;
              final isPaid = inv['status'] == 'مدفوعة';
              final statusColor = isPaid ? AppTheme.successGreen : AppTheme.accentGold;
              return Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: innerBg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: borderColor),
                ),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 17,
                      backgroundColor: statusColor.withOpacity(isDark ? 0.22 : 0.14),
                      child: Icon(Icons.receipt_long_rounded, color: statusColor, size: 18),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('${inv['party_name']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: titleColor)),
                          Text('${inv['invoice_no']} • ${inv['date']} • ${inv['payment_method'] ?? 'نقدي'}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.5, color: mutedColor)),
                        ],
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text('\$${total.toStringAsFixed(2)}', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5, color: titleColor)),
                        Text('${inv['status']}', style: TextStyle(color: statusColor, fontSize: 10.5, fontWeight: FontWeight.bold)),
                      ],
                    ),
                    IconButton(
                      icon: Icon(Icons.print_rounded, color: accentIcon, size: 20),
                      tooltip: 'إعادة طباعة',
                      onPressed: () async {
                        final lines = await DbHelper.instance.getInvoiceItems('${inv['invoice_no']}');
                        await ThermalPrinterService.printInvoice(
                          invoiceNo: '${inv['invoice_no']}',
                          customerName: '${inv['party_name']}',
                          date: '${inv['date']}',
                          total: total,
                          status: '${inv['status']}',
                          lines: lines,
                        );
                      },
                    ),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }

  Widget _summaryRow(String label, String value, Color labelColor, Color valueColor, {bool bold = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: TextStyle(fontSize: bold ? 13.5 : 12, fontWeight: bold ? FontWeight.bold : FontWeight.normal, color: labelColor)),
          Text(value, style: TextStyle(fontSize: bold ? 15 : 12.5, fontWeight: FontWeight.w800, color: valueColor)),
        ],
      ),
    );
  }

  Widget _tabPill(String label, IconData icon, int index, bool isDark) {
    final active = _activeTab == index;
    final inactiveColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;

    return InkWell(
      onTap: () => setState(() => _activeTab = index),
      borderRadius: BorderRadius.circular(10),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          gradient: active ? AppTheme.tealGradient : null,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: active ? AppTheme.lightGold : inactiveColor),
            const SizedBox(width: 5),
            Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: active ? Colors.white : inactiveColor)),
          ],
        ),
      ),
    );
  }

  Widget _filterChip(String label, int index, Color color, bool isDark) {
    final active = _invoiceStatusFilter == index;
    return InkWell(
      onTap: () => setState(() => _invoiceStatusFilter = index),
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          color: active ? color : (isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: active ? color : (isDark ? AppTheme.darkBorder : AppTheme.borderLight)),
        ),
        child: Text(
          label,
          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: active ? Colors.white : (isDark ? AppTheme.darkTextMuted : AppTheme.textMuted)),
        ),
      ),
    );
  }
}
