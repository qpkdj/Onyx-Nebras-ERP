import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import '../database/db_helper.dart';

class PurchasesScreen extends StatefulWidget {
  const PurchasesScreen({super.key});

  @override
  State<PurchasesScreen> createState() => _PurchasesScreenState();
}

class _PurchasesScreenState extends State<PurchasesScreen> {
  // 0: فاتورة شراء جديدة, 1: سجل الفواتير, 2: كشف الموردين
  int _activeTab = 0;

  List _items = [];
  List> _invoices = [];
  final Map<String, List>> _invoiceLinesMap = {};
  final List> _cart = [];

  bool _loading = true;
  int _statusFilter = 0; // 0: الكل, 1: مدفوعة, 2: آجل, 3: مرتجع
  String _searchQuery = '';
  String _itemSearch = '';

  final _supplierCtrl = TextEditingController();
  final _discountCtrl = TextEditingController(text: '0');
  final _noteCtrl = TextEditingController();
  final _searchCtrl = TextEditingController();
  final _itemSearchCtrl = TextEditingController();

  String _paymentMethod = 'نقدي';
  String _status = 'مدفوعة';

  static const List<String> _paymentMethods = [
    'نقدي',
    'تحويل بنكي',
    'فيزا / ماستركارد',
    'آجل (ذمم موردين)',
  ];

  @override
  void initState() {
    super.initState();
    _initAndLoad();
  }

  @override
  void dispose() {
    _supplierCtrl.dispose();
    _discountCtrl.dispose();
    _noteCtrl.dispose();
    _searchCtrl.dispose();
    _itemSearchCtrl.dispose();
    super.dispose();
  }

  Future<void> _ensureTables() async {
    final db = await DbHelper.instance.database;
    await db.execute('''
      CREATE TABLE IF NOT EXISTS purchase_invoices (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        invoice_no TEXT UNIQUE NOT NULL,
        supplier_name TEXT NOT NULL,
        total REAL NOT NULL,
        discount REAL NOT NULL DEFAULT 0,
        payment_method TEXT NOT NULL,
        status TEXT NOT NULL,
        note TEXT,
        date TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS purchase_items (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        invoice_no TEXT NOT NULL,
        barcode TEXT NOT NULL,
        item_name TEXT NOT NULL,
        qty INTEGER NOT NULL,
        unit_cost REAL NOT NULL,
        line_total REAL NOT NULL
      )
    ''');
  }

  Future<void> _initAndLoad() async {
    await _ensureTables();
    final db = await DbHelper.instance.database;

    final items = await DbHelper.instance.getItems();
    final invRows = await db.query('purchase_invoices', orderBy: 'id DESC');

    final Map<String, List>> linesCache = {};
    for (final inv in invRows) {
      final no = '${inv['invoice_no']}';
      final lines = await db.query(
        'purchase_items',
        where: 'invoice_no = ?',
        whereArgs: [no],
      );
      linesCache[no] = lines;
    }

    if (!mounted) return;
    setState(() {
      _items = items;
      _invoices = invRows;
      _invoiceLinesMap
        ..clear()
        ..addAll(linesCache);
      _loading = false;
    });
  }

  double get _subTotal {
    double s = 0.0;
    for (final c in _cart) {
      s += (c['unit_cost'] as double) * (c['qty'] as int);
    }
    return s;
  }

  double get _discount =>
      (double.tryParse(_discountCtrl.text.trim()) ?? 0.0).clamp(0.0, _subTotal);
  double get _netTotal => (_subTotal - _discount).clamp(0.0, double.infinity);

  void _addItemToCart(Map item) {
    final barcode = '${item['barcode']}';
    final name = '${item['name']}';
    final defaultCost = (item['cost'] as num?)?.toDouble() ??
        ((item['price'] as num?)?.toDouble() ?? 0.0) * 0.7;

    final idx = _cart.indexWhere((c) => c['barcode'] == barcode);
    setState(() {
      if (idx >= 0) {
        _cart[idx]['qty'] = (_cart[idx]['qty'] as int) + 1;
      } else {
        _cart.add({
          'barcode': barcode,
          'item_name': name,
          'qty': 1,
          'unit_cost': double.parse(defaultCost.toStringAsFixed(2)),
        });
      }
    });
  }

  void _editCartItemDialog(int index) {
    final isDark = AppTheme.isDark;
    final row = _cart[index];
    final qtyCtrl = TextEditingController(text: '${row['qty']}');
    final costCtrl = TextEditingController(text: '${row['unit_cost']}');

    showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: isDark ? AppTheme.darkSurface : Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          title: Text(
            'تعديل: ${row['item_name']}',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.bold,
              color: isDark ? AppTheme.darkTextPrimary : AppTheme.textDark,
            ),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: qtyCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'الكمية المشتراة'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: costCtrl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'تكلفة الوحدة (\$)'),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primaryTeal,
                foregroundColor: Colors.white,
              ),
              onPressed: () {
                final q = int.tryParse(qtyCtrl.text.trim()) ?? 1;
                final c = double.tryParse(costCtrl.text.trim()) ?? 0.0;
                if (q <= 0 || c < 0) return;
                setState(() {
                  _cart[index]['qty'] = q;
                  _cart[index]['unit_cost'] = c;
                });
                Navigator.pop(ctx);
              },
              child: const Text('تطبيق'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _savePurchaseInvoice() async {
    final supplier = _supplierCtrl.text.trim();
    if (supplier.isEmpty) {
      _showMsg('يرجى إدخال اسم المورد', AppTheme.accentGold);
      return;
    }
    if (_cart.isEmpty) {
      _showMsg('أضف صنفاً واحداً على الأقل إلى فاتورة الشراء', AppTheme.accentGold);
      return;
    }

    final now = DateTime.now();
    final invoiceNo = 'PUR-${now.millisecondsSinceEpoch.toString().substring(6)}';
    final dateStr = '${now.day}/${now.month}/${now.year}';
    final status = _paymentMethod == 'آجل (ذمم موردين)' ? 'آجل' : _status;
    final total = _netTotal;
    final disc = _discount;
    final note = _noteCtrl.text.trim();

    final db = await DbHelper.instance.database;
    await db.transaction((txn) async {
      await txn.insert('purchase_invoices', {
        'invoice_no': invoiceNo,
        'supplier_name': supplier,
        'total': total,
        'discount': disc,
        'payment_method': _paymentMethod,
        'status': status,
        'note': note,
        'date': dateStr,
      });

      for (final c in _cart) {
        final barcode = '${c['barcode']}';
        final qty = c['qty'] as int;
        final unitCost = c['unit_cost'] as double;
        await txn.insert('purchase_items', {
          'invoice_no': invoiceNo,
          'barcode': barcode,
          'item_name': '${c['item_name']}',
          'qty': qty,
          'unit_cost': unitCost,
          'line_total': qty * unitCost,
        });
        await txn.rawUpdate(
          'UPDATE items SET qty = qty + ? WHERE barcode = ?',
          [qty, barcode],
        );
      }
    });

    setState(() {
      _cart.clear();
      _supplierCtrl.clear();
      _discountCtrl.text = '0';
      _noteCtrl.clear();
      _paymentMethod = 'نقدي';
      _status = 'مدفوعة';
    });

    await _initAndLoad();
    _showMsg('تم حفظ فاتورة المشتريات $invoiceNo ورفع رصيد المخزن بنجاح', AppTheme.successGreen);
  }

  Future<void> _returnPurchaseInvoice(Map<String, dynamic> inv) async {
    final invoiceNo = '${inv['invoice_no']}';
    if (inv['status'] == 'مرتجع') {
      _showMsg('هذه الفاتورة تم إرجاعها مسبقاً', AppTheme.accentGold);
      return;
    }

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: AppTheme.isDark ? AppTheme.darkSurface : Colors.white,
          title: const Text('تأكيد مرتجع مشتريات'),
          content: Text('هل تريد إرجاع الفاتورة $invoiceNo وخصم كمياتها من المخزن تلقائياً؟'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: AppTheme.dangerRed, foregroundColor: Colors.white),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('تأكيد المرتجع'),
            ),
          ],
        ),
      ),
    );

    if (confirm != true) return;

    final db = await DbHelper.instance.database;
    final lines = _invoiceLinesMap[invoiceNo] ?? [];
    await db.transaction((txn) async {
      await txn.update(
        'purchase_invoices',
        {'status': 'مرتجع'},
        where: 'invoice_no = ?',
        whereArgs: [invoiceNo],
      );
      for (final line in lines) {
        final barcode = '${line['barcode']}';
        final qty = (line['qty'] as num?)?.toInt() ?? 0;
        await txn.rawUpdate(
          'UPDATE items SET qty = CASE WHEN qty - ? < 0 THEN 0 ELSE qty - ? END WHERE barcode = ?',
          [qty, qty, barcode],
        );
      }
    });

    await _initAndLoad();
    _showMsg('تم عمل مرتجع للفاتورة $invoiceNo وخصم الكميات من المخزن', AppTheme.successGreen);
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

    double totalPurchases = 0.0;
    double paidPurchases = 0.0;
    double creditPurchases = 0.0;
    double returnedPurchases = 0.0;

    for (final inv in _invoices) {
      final t = (inv['total'] as num?)?.toDouble() ?? 0.0;
      final st = '${inv['status']}';
      if (st == 'مرتجع') {
        returnedPurchases += t;
      } else {
        totalPurchases += t;
        if (st == 'مدفوعة') {
          paidPurchases += t;
        } else {
          creditPurchases += t;
        }
      }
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
                  'المشتريات والموردين',
                  style: TextStyle(
                    fontSize: isWide ? 20 : 17.5,
                    fontWeight: FontWeight.w800,
                    color: titleColor,
                  ),
                ),
                Text(
                  'فواتير متعددة الأصناف • توريد تلقائي للمخزن • كشف حساب الموردين • مرتجعات',
                  style: TextStyle(fontSize: 11.5, color: mutedColor),
                ),
              ],
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: surfaceColor,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: borderColor),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _tabPill('فاتورة جديدة', Icons.add_shopping_cart_rounded, 0, isDark),
                    _tabPill('سجل الفواتير (${_invoices.length})', Icons.receipt_long_rounded, 1, isDark),
                    _tabPill('الموردين', Icons.local_shipping_rounded, 2, isDark),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        GridView.count(
          crossAxisCount: isWide ? 4 : 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: isWide ? 2.15 : 1.5,
          children: [
            _statCard('صافي المشتريات', '\$${totalPurchases.toStringAsFixed(2)}', Icons.shopping_bag_rounded, AppTheme.primaryTeal, isDark, isWide),
            _statCard('المدفوع للموردين', '\$${paidPurchases.toStringAsFixed(2)}', Icons.check_circle_rounded, AppTheme.successGreen, isDark, isWide),
            _statCard('الآجل (ذمم علينا)', '\$${creditPurchases.toStringAsFixed(2)}', Icons.schedule_rounded, AppTheme.accentGold, isDark, isWide),
            _statCard('المرتجعات', '\$${returnedPurchases.toStringAsFixed(2)}', Icons.assignment_return_rounded, AppTheme.dangerRed, isDark, isWide),
          ],
        ),
        const SizedBox(height: 14),
        if (_activeTab == 0)
          _buildNewPurchaseTab(isDark, isWide)
        else if (_activeTab == 1)
          _buildInvoicesTab(isDark, isWide)
        else
          _buildSuppliersTab(isDark, isWide),
      ],
    );
  }

  // ─────────────────────────────────────────────
  // 1. فاتورة مشتريات جديدة (متعددة الأصناف)
  // ─────────────────────────────────────────────
  Widget _buildNewPurchaseTab(bool isDark, bool isWide) {
    if (isWide) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(flex: 3, child: _buildItemsPicker(isDark, isWide)),
          const SizedBox(width: 14),
          Expanded(flex: 2, child: _buildPurchaseCartPanel(isDark)),
        ],
      );
    }
    return Column(
      children: [
        _buildPurchaseCartPanel(isDark),
        const SizedBox(height: 14),
        _buildItemsPicker(isDark, isWide),
      ],
    );
  }

  Widget _buildItemsPicker(bool isDark, bool isWide) {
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
              hintText: 'ابحث باسم الصنف أو الباركود لإضافته للفاتورة...',
              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              prefixIcon: Icon(Icons.search_rounded, color: accentIcon, size: 20),
            ),
            onChanged: (v) => setState(() => _itemSearch = v.trim()),
          ),
          const SizedBox(height: 12),
          if (filtered.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 28),
              child: Center(
                child: Text('لا توجد أصناف مطابقة في المخزن', style: TextStyle(color: mutedColor)),
              ),
            )
          else
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: isWide ? 3 : 2,
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: isWide ? 1.55 : 1.38,
              ),
              itemCount: filtered.length,
              itemBuilder: (ctx, i) {
                final it = filtered[i] as Map;
                final qty = (it['qty'] as num?)?.toInt() ?? 0;
                final price = (it['price'] as num?)?.toDouble() ?? 0.0;
                return InkWell(
                  onTap: () => _addItemToCart(it),
                  borderRadius: BorderRadius.circular(14),
                  child: Container(
                    padding: const EdgeInsets.all(10),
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
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Text(
                                '${it['name']}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5, color: titleColor),
                              ),
                            ),
                            Icon(Icons.add_box_rounded, color: accentIcon, size: 20),
                          ],
                        ),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text('الرصيد: $qty', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: mutedColor)),
                            Text('بيع: \$${price.toStringAsFixed(0)}', style: TextStyle(fontSize: 11, color: accentIcon, fontWeight: FontWeight.bold)),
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

  Widget _buildPurchaseCartPanel(bool isDark) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final innerBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;
    final surfaceColor = isDark ? AppTheme.darkSurface : Colors.white;
    final accentIcon = isDark ? AppTheme.lightGold : AppTheme.primaryTeal;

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
                  Icon(Icons.inventory_rounded, color: accentIcon, size: 20),
                  const SizedBox(width: 6),
                  Text('أصناف التوريد (${_cart.length})', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5, color: titleColor)),
                ],
              ),
              if (_cart.isNotEmpty)
                TextButton(
                  onPressed: () => setState(() => _cart.clear()),
                  child: const Text('تفريغ', style: TextStyle(color: AppTheme.dangerRed, fontSize: 12)),
                ),
            ],
          ),
          const Divider(height: 16),
          TextField(
            controller: _supplierCtrl,
            decoration: const InputDecoration(
              labelText: 'اسم المورد *',
              isDense: true,
              prefixIcon: Icon(Icons.local_shipping_outlined, size: 18),
            ),
          ),
          const SizedBox(height: 10),
          if (_cart.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 20),
              child: Center(
                child: Text('اضغط على الأصناف لإضافتها وتعديل تكلفة الشراء', style: TextStyle(color: mutedColor, fontSize: 12)),
              ),
            )
          else
            ...List.generate(_cart.length, (i) {
              final c = _cart[i];
              final lineTotal = (c['unit_cost'] as double) * (c['qty'] as int);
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
                      child: InkWell(
                        onTap: () => _editCartItemDialog(i),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('${c['item_name']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5, color: titleColor)),
                            Text('الكمية: ${c['qty']} × \$${(c['unit_cost'] as double).toStringAsFixed(2)}  (اضغط للتعديل)', style: TextStyle(fontSize: 10.5, color: accentIcon)),
                          ],
                        ),
                      ),
                    ),
                    Text('\$${lineTotal.toStringAsFixed(2)}', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5, color: titleColor)),
                    IconButton(
                      constraints: const BoxConstraints(),
                      padding: const EdgeInsets.only(right: 6),
                      icon: const Icon(Icons.close_rounded, color: AppTheme.dangerRed, size: 18),
                      onPressed: () => setState(() => _cart.removeAt(i)),
                    ),
                  ],
                ),
              );
            }),
          const Divider(height: 16),
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  value: _paymentMethod,
                  isExpanded: true,
                  dropdownColor: surfaceColor,
                  decoration: const InputDecoration(labelText: 'طريقة الدفع', isDense: true),
                  items: _paymentMethods.map((m) => DropdownMenuItem(value: m, child: Text(m, style: const TextStyle(fontSize: 12)))).toList(),
                  onChanged: (v) {
                    setState(() {
                      _paymentMethod = v ?? 'نقدي';
                      _status = _paymentMethod == 'آجل (ذمم موردين)' ? 'آجل' : 'مدفوعة';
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
            controller: _noteCtrl,
            decoration: const InputDecoration(labelText: 'ملاحظات (اختياري)', isDense: true, prefixIcon: Icon(Icons.notes_rounded, size: 18)),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: innerBg, borderRadius: BorderRadius.circular(12), border: Border.all(color: borderColor)),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('صافي فاتورة الشراء', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: titleColor)),
                Text('\$${_netTotal.toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16, color: AppTheme.successGreen)),
              ],
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primaryTeal,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 12),
              ),
              onPressed: _savePurchaseInvoice,
              icon: const Icon(Icons.save_rounded, size: 18),
              label: const Text('حفظ الفاتورة ورفع المخزون', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ),
        ],
      ),
    );
  }

  // ─────────────────────────────────────────────
  // 2. سجل فواتير المشتريات والمرتجعات
  // ─────────────────────────────────────────────
  Widget _buildInvoicesTab(bool isDark, bool isWide) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final innerBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;
    final accentIcon = isDark ? AppTheme.lightGold : AppTheme.primaryTeal;

    final filtered = _invoices.where((inv) {
      final st = '${inv['status']}';
      if (_statusFilter == 1 && st != 'مدفوعة') return false;
      if (_statusFilter == 2 && st != 'آجل') return false;
      if (_statusFilter == 3 && st != 'مرتجع') return false;
      if (_searchQuery.isEmpty) return true;
      final q = _searchQuery.toLowerCase();
      return '${inv['supplier_name']}'.toLowerCase().contains(q) || '${inv['invoice_no']}'.toLowerCase().contains(q);
    }).toList();

    return Container(
      padding: EdgeInsets.all(isWide ? 16 : 12),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        children: [
          TextField(
            controller: _searchCtrl,
            decoration: InputDecoration(
              hintText: 'ابحث باسم المورد أو رقم الفاتورة...',
              prefixIcon: Icon(Icons.search_rounded, color: accentIcon),
            ),
            onChanged: (v) => setState(() => _searchQuery = v.trim()),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _filterChip('الكل (${_invoices.length})', 0, AppTheme.primaryTeal, isDark),
              _filterChip('مدفوعة', 1, AppTheme.successGreen, isDark),
              _filterChip('آجل', 2, AppTheme.accentGold, isDark),
              _filterChip('مرتجع', 3, AppTheme.dangerRed, isDark),
            ],
          ),
          const SizedBox(height: 12),
          if (filtered.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 28),
              child: Center(child: Text('لا توجد فواتير مشتريات مطابقة', style: TextStyle(color: mutedColor))),
            )
          else
            ...filtered.map((inv) {
              final no = '${inv['invoice_no']}';
              final st = '${inv['status']}';
              final total = (inv['total'] as num?)?.toDouble() ?? 0.0;
              final lines = _invoiceLinesMap[no] ?? [];
              final color = st == 'مدفوعة'
                  ? AppTheme.successGreen
                  : (st == 'مرتجع' ? AppTheme.dangerRed : AppTheme.accentGold);

              return Container(
                margin: const EdgeInsets.only(bottom: 10),
                decoration: BoxDecoration(
                  color: innerBg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: borderColor),
                ),
                child: Theme(
                  data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                  child: ExpansionTile(
                    tilePadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                    leading: CircleAvatar(
                      radius: 17,
                      backgroundColor: color.withOpacity(isDark ? 0.22 : 0.14),
                      child: Icon(Icons.local_shipping_rounded, color: color, size: 17),
                    ),
                    title: Text('${inv['supplier_name']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: titleColor)),
                    subtitle: Text('$no  •  ${inv['date']}  •  ${inv['payment_method']}', style: TextStyle(fontSize: 10.5, color: mutedColor)),
                    trailing: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text('\$${total.toStringAsFixed(2)}', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5, color: titleColor)),
                        Text(st, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: color)),
                      ],
                    ),
                    children: [
                      const Divider(height: 1),
                      Padding(
                        padding: const EdgeInsets.all(10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            ...lines.map((l) => Padding(
                                  padding: const EdgeInsets.symmetric(vertical: 3),
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      Expanded(
                                        child: Text('${l['item_name']}  (×${l['qty']})', style: TextStyle(fontSize: 12, color: titleColor)),
                                      ),
                                      Text('\$${((l['line_total'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2)}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: mutedColor)),
                                    ],
                                  ),
                                )),
                            if (st != 'مرتجع') ...[
                              const SizedBox(height: 8),
                              Align(
                                alignment: Alignment.centerLeft,
                                child: TextButton.icon(
                                  onPressed: () => _returnPurchaseInvoice(inv),
                                  icon: const Icon(Icons.assignment_return_rounded, color: AppTheme.dangerRed, size: 17),
                                  label: const Text('عمل مرتجع مشتريات', style: TextStyle(color: AppTheme.dangerRed, fontWeight: FontWeight.bold, fontSize: 12)),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }),
        ],
      ),
    );
  }

  // ─────────────────────────────────────────────
  // 3. كشف حساب الموردين
  // ─────────────────────────────────────────────
  Widget _buildSuppliersTab(bool isDark, bool isWide) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final innerBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;

    final Map<String, Map<String, dynamic>> summary = {};
    for (final inv in _invoices) {
      if (inv['status'] == 'مرتجع') continue;
      final name = '${inv['supplier_name']}'.trim();
      final total = (inv['total'] as num?)?.toDouble() ?? 0.0;
      final isPaid = inv['status'] == 'مدفوعة';

      summary.putIfAbsent(
        name,
        () => {'name': name, 'count': 0, 'total': 0.0, 'paid': 0.0, 'credit': 0.0},
      );
      summary[name]!['count'] = (summary[name]!['count'] as int) + 1;
      summary[name]!['total'] = (summary[name]!['total'] as double) + total;
      if (isPaid) {
        summary[name]!['paid'] = (summary[name]!['paid'] as double) + total;
      } else {
        summary[name]!['credit'] = (summary[name]!['credit'] as double) + total;
      }
    }

    final suppliers = summary.values.toList();

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(isWide ? 16 : 12),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: suppliers.isEmpty
          ? Padding(
              padding: const EdgeInsets.symmetric(vertical: 28),
              child: Center(child: Text('لا توجد حسابات موردين مسجلة حتى الآن', style: TextStyle(color: mutedColor))),
            )
          : Column(
              children: suppliers.map((s) {
                final credit = s['credit'] as double;
                return Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(color: innerBg, borderRadius: BorderRadius.circular(12), border: Border.all(color: borderColor)),
                  child: Row(
                    children: [
                      CircleAvatar(
                        backgroundColor: (credit > 0 ? AppTheme.accentGold : AppTheme.successGreen).withOpacity(isDark ? 0.22 : 0.14),
                        child: Icon(Icons.store_rounded, color: credit > 0 ? AppTheme.accentGold : AppTheme.successGreen, size: 19),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('${s['name']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: titleColor)),
                            Text('${s['count']} فواتير • مدفوع: \$${(s['paid'] as double).toStringAsFixed(2)}', style: TextStyle(fontSize: 11, color: mutedColor)),
                          ],
                        ),
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text('\$${(s['total'] as double).toStringAsFixed(2)}', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5, color: titleColor)),
                          Text(
                            credit > 0 ? 'متبقي: \$${credit.toStringAsFixed(2)}' : 'مسدد بالكامل',
                            style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: credit > 0 ? AppTheme.dangerRed : AppTheme.successGreen),
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
    );
  }

  Widget _statCard(String title, String value, IconData icon, Color color, bool isDark, bool isWide) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;

    return Container(
      padding: EdgeInsets.all(isWide ? 14 : 10),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Row(
        children: [
          Container(
            padding: EdgeInsets.all(isWide ? 10 : 8),
            decoration: BoxDecoration(color: color.withOpacity(isDark ? 0.22 : 0.12), borderRadius: BorderRadius.circular(12)),
            child: Icon(icon, color: color, size: isWide ? 22 : 19),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: isWide ? 11 : 10, color: mutedColor, fontWeight: FontWeight.bold)),
                const SizedBox(height: 2),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text(value, style: TextStyle(fontSize: isWide ? 18 : 16, fontWeight: FontWeight.w800, color: titleColor)),
                ),
              ],
            ),
          ),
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
    final active = _statusFilter == index;
    return InkWell(
      onTap: () => setState(() => _statusFilter = index),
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
