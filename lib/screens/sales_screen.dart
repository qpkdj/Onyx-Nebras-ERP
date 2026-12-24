import 'package:flutter/material.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import '../theme/app_theme.dart';
import '../database/db_helper.dart';
import '../services/thermal_printer_service.dart';
import '../widgets/scanner_dialog.dart';

class SalesScreen extends StatefulWidget {
  const SalesScreen({super.key});

  @override
  State<SalesScreen> createState() => _SalesScreenState();
}

class _SalesScreenState extends State<SalesScreen> {
  int _mode = 0; // 0: نقطة البيع POS, 1: سجل الفواتير
  List _invoices = [];
  List _catalogItems = [];
  List _cart = [];

  final _searchCtrl = TextEditingController();
  final _customerCtrl = TextEditingController(text: 'عميل نقدي');
  final _discountCtrl = TextEditingController(text: '0');
  String _paymentMethod = 'نقدي';
  String _searchQuery = '';

  final stt.SpeechToText _speech = stt.SpeechToText();
  bool _isListening = false;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    final invData = await DbHelper.instance.getInvoices('sale');
    final itemData = await DbHelper.instance.getItems();
    if (!mounted) return;
    setState(() {
      _invoices = invData;
      _catalogItems = itemData;
    });
  }

  Future<void> _toggleVoiceSearch() async {
    if (_isListening) {
      await _speech.stop();
      setState(() => _isListening = false);
      return;
    }
    final available = await _speech.initialize();
    if (!available) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('الميكروفون غير متاح أو لم يتم منح الإذن')),
        );
      }
      return;
    }
    setState(() => _isListening = true);
    _speech.listen(
      localeId: 'ar_SA',
      onResult: (res) {
        if (!mounted) return;
        setState(() {
          _searchCtrl.text = res.recognizedWords;
          _searchQuery = res.recognizedWords.trim();
        });
      },
    );
  }

  Future<void> _scanAndAddToCart() async {
    final code = await showDialog<String>(
      context: context,
      builder: (_) => const BarcodeScannerDialog(),
    );
    if (code == null || !mounted) return;

    final matchIndex = _catalogItems.indexWhere(
      (it) => '${it['barcode']}'.trim().toLowerCase() == code.trim().toLowerCase(),
    );

    if (matchIndex >= 0) {
      final item = _catalogItems[matchIndex] as Map;
      _addToCart(item);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.successGreen,
          content: Text('تمت إضافة (${item['name']}) إلى السلة تلقائياً'),
          duration: const Duration(seconds: 2),
        ),
      );
    } else {
      setState(() {
        _searchCtrl.text = code;
        _searchQuery = code;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.accentGold,
          content: Text('لم يُعثر على صنف مطابق للباركود: $code'),
        ),
      );
    }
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
    final price = (item['price'] as num?)?.toDouble() ?? 0.0;
    setState(() {
      final idx = _cart.indexWhere((e) => e['barcode'] == barcode);
      if (idx >= 0) {
        final q = (_cart[idx]['qty'] as int) + 1;
        _cart[idx]['qty'] = q;
        _cart[idx]['line_total'] = q * price;
      } else {
        _cart.add({
          'barcode': barcode,
          'item_name': name,
          'qty': 1,
          'price': price,
          'discount': 0.0,
          'line_total': price,
        });
      }
    });
  }

  Future<void> _saveAndMaybePrint({required bool printAfter}) async {
    if (_cart.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('أضف صنفاً واحداً على الأقل إلى السلة')),
      );
      return;
    }
    final now = DateTime.now();
    final no = 'INV-${now.millisecondsSinceEpoch.toString().substring(7)}';
    final dateStr = '${now.day}/${now.month}/${now.year}';
    final status = _paymentMethod == 'آجل' ? 'آجل' : 'مدفوعة';
    final customer = _customerCtrl.text.trim().isEmpty ? 'عميل نقدي' : _customerCtrl.text.trim();
    final savedLines = List.from(_cart);
    final total = _netTotal;

    await DbHelper.instance.insertDetailedInvoice(
      {
        'invoice_no': no,
        'kind': 'sale',
        'party_name': customer,
        'date': dateStr,
        'subtotal': _subtotal,
        'discount': _discount,
        'total': total,
        'currency': 'USD',
        'payment_method': _paymentMethod,
        'status': status,
      },
      savedLines,
    );

    if (mounted) {
      setState(() {
        _cart = [];
        _discountCtrl.text = '0';
        _customerCtrl.text = 'عميل نقدي';
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.successGreen,
          content: Text('تم حفظ الفاتورة $no وترحيلها للمخزن والحسابات بنجاح'),
        ),
      );
    }
    await _loadData();

    if (printAfter) {
      await ThermalPrinterService.printInvoice(
        invoiceNo: no,
        customerName: customer,
        date: dateStr,
        total: total,
        status: status,
        lines: savedLines,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDark;
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final surfaceColor = isDark ? AppTheme.darkSurface : Colors.white;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;
    final isWide = MediaQuery.of(context).size.width >= 950;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('المبيعات ونقطة البيع', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: titleColor)),
                Text('إضافة فورية بالصوت أو مسح الباركود بالكاميرا مع خصم تلقائي من المخزن', style: TextStyle(fontSize: 12, color: mutedColor)),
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
                children: [
                  _modePill('نقطة البيع (POS)', Icons.point_of_sale_rounded, 0, isDark),
                  _modePill('سجل الفواتير (${_invoices.length})', Icons.receipt_long_rounded, 1, isDark),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        if (_mode == 0) _buildPosWorkspace(isWide, isDark) else _buildInvoicesHistory(isDark),
      ],
    );
  }

  Widget _modePill(String label, IconData icon, int index, bool isDark) {
    final active = _mode == index;
    final inactiveColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;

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
          gradient: active ? AppTheme.tealGradient : null,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            Icon(icon, size: 16, color: active ? AppTheme.lightGold : inactiveColor),
            const SizedBox(width: 6),
            Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: active ? Colors.white : inactiveColor)),
          ],
        ),
      ),
    );
  }

  Widget _buildPosWorkspace(bool isWide, bool isDark) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final innerBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;
    final accentIcon = isDark ? AppTheme.lightGold : AppTheme.primaryTeal;

    final filtered = _catalogItems.where((it) {
      if (_searchQuery.isEmpty) return true;
      final q = _searchQuery.toLowerCase();
      return '${it['name']}'.toLowerCase().contains(q) || '${it['barcode']}'.toLowerCase().contains(q);
    }).toList();

    final productsPanel = Container(
      padding: const EdgeInsets.all(16),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _searchCtrl,
            decoration: InputDecoration(
              hintText: 'ابحث بالاسم، بالصوت، أو امسح الباركود لإضافة الصنف...',
              prefixIcon: Icon(Icons.search_rounded, color: accentIcon),
              suffixIcon: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    icon: Icon(_isListening ? Icons.mic_rounded : Icons.mic_none_rounded, color: _isListening ? AppTheme.dangerRed : accentIcon),
                    tooltip: 'بحث صوتي بالميكروفون',
                    onPressed: _toggleVoiceSearch,
                  ),
                  IconButton(
                    icon: Icon(Icons.qr_code_scanner_rounded, color: accentIcon),
                    tooltip: 'مسح وإضافة فورية للسلة',
                    onPressed: _scanAndAddToCart,
                  ),
                ],
              ),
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
              final low = qty <= 15;
              return InkWell(
                onTap: () => _addToCart(item as Map),
                borderRadius: BorderRadius.circular(14),
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: innerBg,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: borderColor),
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
                              color: (low ? AppTheme.dangerRed : AppTheme.successGreen).withOpacity(isDark ? 0.22 : 0.12),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              'متاح: $qty',
                              style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: low ? AppTheme.dangerRed : AppTheme.successGreen),
                            ),
                          ),
                          Icon(Icons.add_circle_rounded, color: accentIcon, size: 22),
                        ],
                      ),
                      Text('${item['name']}', maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: titleColor)),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text('\$${price.toStringAsFixed(2)}', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: accentIcon)),
                          Text('${item['barcode']}', style: TextStyle(fontSize: 9.5, color: mutedColor)),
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

    final cartPanel = Container(
      padding: const EdgeInsets.all(18),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('سلة الفاتورة الحالية', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: titleColor)),
              if (_cart.isNotEmpty)
                TextButton(
                  onPressed: () => setState(() => _cart = []),
                  child: const Text('تفريغ', style: TextStyle(color: AppTheme.dangerRed, fontSize: 12)),
                ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(controller: _customerCtrl, decoration: const InputDecoration(labelText: 'اسم العميل', prefixIcon: Icon(Icons.person_outline_rounded))),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            value: _paymentMethod,
            dropdownColor: isDark ? AppTheme.darkSurface : Colors.white,
            decoration: const InputDecoration(labelText: 'طريقة الدفع', prefixIcon: Icon(Icons.payments_outlined)),
            items: const [
              DropdownMenuItem(value: 'نقدي', child: Text('نقدي (الصندوق)')),
              DropdownMenuItem(value: 'آجل', child: Text('آجل (ذمم العملاء)')),
              DropdownMenuItem(value: 'تحويل بنكي', child: Text('تحويل بنكي / بطاقة')),
            ],
            onChanged: (v) => setState(() => _paymentMethod = v ?? 'نقدي'),
          ),
          const Divider(height: 22),
          if (_cart.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 28),
              child: Center(
                child: Text('اضغط على أي صنف أو امسح باركوده لإضافته للسلة', style: TextStyle(color: mutedColor, fontSize: 12)),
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
                          Text('${l['item_name']}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: titleColor)),
                          Text('\$${price.toStringAsFixed(2)} للوحدة', style: TextStyle(fontSize: 10, color: mutedColor)),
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
                    Text('${l['qty']}', style: TextStyle(fontWeight: FontWeight.bold, color: titleColor)),
                    IconButton(
                      icon: Icon(Icons.add_circle_outline, size: 18, color: accentIcon),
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
                      child: Text('\$${lineTotal.toStringAsFixed(2)}', textAlign: TextAlign.end, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: titleColor)),
                    ),
                  ],
                ),
              );
            }),
          const Divider(height: 22),
          TextField(
            controller: _discountCtrl,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'خصم على الفاتورة (\$)', prefixIcon: Icon(Icons.discount_outlined)),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(gradient: AppTheme.darkExecutiveGradient, borderRadius: BorderRadius.circular(14)),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('الإجمالي الصافي', style: TextStyle(color: Colors.white70, fontSize: 13)),
                Text('\$${_netTotal.toStringAsFixed(2)}', style: const TextStyle(color: AppTheme.lightGold, fontSize: 22, fontWeight: FontWeight.w800)),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(vertical: 14)),
                  onPressed: () => _saveAndMaybePrint(printAfter: false),
                  icon: const Icon(Icons.check_circle_rounded, size: 18),
                  label: const Text('حفظ وترحيل', style: TextStyle(fontWeight: FontWeight.bold)),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(backgroundColor: AppTheme.accentGold, foregroundColor: AppTheme.sidebarBg, padding: const EdgeInsets.symmetric(vertical: 14)),
                  onPressed: () => _saveAndMaybePrint(printAfter: true),
                  icon: const Icon(Icons.print_rounded, size: 18),
                  label: const Text('حفظ + طباعة', style: TextStyle(fontWeight: FontWeight.bold)),
                ),
              ),
            ],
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

  Widget _buildInvoicesHistory(bool isDark) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final innerBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;
    final accentIcon = isDark ? AppTheme.lightGold : AppTheme.primaryTeal;

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        children: _invoices.map((inv) {
          final isPaid = inv['status'] == 'مدفوعة';
          final color = isPaid ? AppTheme.successGreen : AppTheme.accentGold;
          final total = (inv['total'] as num?)?.toDouble() ?? 0.0;
          return Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: innerBg,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: borderColor),
            ),
            child: Row(
              children: [
                CircleAvatar(
                  backgroundColor: color.withOpacity(isDark ? 0.22 : 0.14),
                  child: Icon(Icons.receipt_long_rounded, color: color, size: 20),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${inv['party_name']}', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: titleColor)),
                      Text('${inv['invoice_no']}  •  ${inv['date']}  •  ${inv['payment_method'] ?? 'نقدي'}', style: TextStyle(fontSize: 11, color: mutedColor)),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text('\$${total.toStringAsFixed(2)}', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: titleColor)),
                    Text('${inv['status']}', style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.bold)),
                  ],
                ),
                const SizedBox(width: 10),
                IconButton(
                  icon: Icon(Icons.print_rounded, color: accentIcon),
                  tooltip: 'طباعة حرارية 80mm',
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
              ],
            ),
          );
        }).toList(),
      ),
    );
  }
}
