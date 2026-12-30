import 'package:flutter/material.dart';
import '../core/theme/app_theme.dart';
import '../data/db_helper.dart';
import 'customers_screen.dart';
import 'inventory_screen.dart';

typedef _JsonMap = Map<String, dynamic>;

class _CartLine {
  final dynamic itemId;
  final String name;
  final String barcode;
  final double price;
  final double availableQty;
  double qty;
  String? serialNo;

  _CartLine({
    required this.itemId,
    required this.name,
    required this.barcode,
    required this.price,
    required this.availableQty,
    this.qty = 1,
    this.serialNo,
  });

  double get lineTotal => price * qty;
}

class PosScreen extends StatefulWidget {
  const PosScreen({super.key});

  @override
  State<PosScreen> createState() => _PosScreenState();
}

class _PosScreenState extends State<PosScreen> {
  final _searchCtrl = TextEditingController();
  final _discountCtrl = TextEditingController(text: '0');
  final _paidCtrl = TextEditingController(text: '0');
  final _noteCtrl = TextEditingController();

  bool _loading = true;
  bool _saving = false;
  String _query = '';
  String _paymentMethod = 'نقدي';
  int? _selectedCustomerId;

  List<_JsonMap> _items = [];
  List<_JsonMap> _customers = [];
  final List<_CartLine> _cart = [];

  static const List<String> _paymentMethods = [
    'نقدي',
    'آجل',
    'بطاقة (Visa / Mastercard)',
    'تحويل بنكي',
  ];

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _discountCtrl.dispose();
    _paidCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _ensurePosTables() async {
    final db = await DbHelper.instance.database;
    await db.execute('''
      CREATE TABLE IF NOT EXISTS contacts (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        type TEXT NOT NULL DEFAULT 'عميل',
        phone TEXT DEFAULT '',
        address TEXT DEFAULT '',
        balance REAL NOT NULL DEFAULT 0,
        notes TEXT DEFAULT '',
        created_at TEXT DEFAULT ''
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS sales_invoices (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        invoice_no TEXT NOT NULL,
        customer_id INTEGER,
        customer_name TEXT DEFAULT 'عميل نقدي',
        payment_method TEXT NOT NULL,
        subtotal REAL NOT NULL DEFAULT 0,
        discount REAL NOT NULL DEFAULT 0,
        total REAL NOT NULL DEFAULT 0,
        paid REAL NOT NULL DEFAULT 0,
        remaining REAL NOT NULL DEFAULT 0,
        note TEXT DEFAULT '',
        created_at TEXT DEFAULT ''
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS sales_invoice_items (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        invoice_id INTEGER NOT NULL,
        item_id INTEGER,
        item_name TEXT NOT NULL,
        barcode TEXT DEFAULT '',
        serial_no TEXT DEFAULT '',
        qty REAL NOT NULL DEFAULT 1,
        unit_price REAL NOT NULL DEFAULT 0,
        line_total REAL NOT NULL DEFAULT 0
      )
    ''');
  }

  Future<void> _loadData() async {
    setState(() => _loading = true);
    try {
      await _ensurePosTables();
      final db = await DbHelper.instance.database;
      final rawItems = await DbHelper.instance.getItems();
      final customerRows = await db.query(
        'contacts',
        where: 'type = ? OR type = ?',
        whereArgs: ['عميل', 'customer'],
        orderBy: 'id DESC',
      );
      if (!mounted) return;
      setState(() {
        _items = rawItems
            .where((e) => e is Map)
            .map((e) => _JsonMap.from(e as Map))
            .toList();
        _customers = customerRows.map((e) => _JsonMap.from(e)).toList();
        if (_selectedCustomerId != null &&
            !_customers.any((c) => c['id'] == _selectedCustomerId)) {
          _selectedCustomerId = null;
        }
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      _showSnack('تعذر تحميل بيانات نقطة البيع: $e', isError: true);
    }
  }

  String _itemName(_JsonMap it) =>
      '${it['name'] ?? it['item_name'] ?? 'صنف بدون اسم'}'.trim();

  String _itemBarcode(_JsonMap it) =>
      '${it['barcode'] ?? it['code'] ?? it['sku'] ?? ''}'.trim();

  double _itemPrice(_JsonMap it) {
    final raw = it['sale_price'] ?? it['price'] ?? it['unit_price'] ?? 0;
    return (raw is num) ? raw.toDouble() : (double.tryParse('$raw') ?? 0.0);
  }

  double _itemQty(_JsonMap it) {
    final raw = it['qty'] ?? it['quantity'] ?? it['stock'] ?? 0;
    return (raw is num) ? raw.toDouble() : (double.tryParse('$raw') ?? 0.0);
  }

  List<_JsonMap> get _filteredItems {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return _items;
    return _items.where((it) {
      final hay = '${_itemName(it)} ${_itemBarcode(it)}'.toLowerCase();
      return hay.contains(q);
    }).toList();
  }

  double get _subtotal => _cart.fold(0.0, (sum, l) => sum + l.lineTotal);
  double get _discount =>
      (double.tryParse(_discountCtrl.text.trim()) ?? 0.0).clamp(0.0, _subtotal);
  double get _netTotal => (_subtotal - _discount).clamp(0.0, double.infinity);

  double get _paidAmount {
    if (_paymentMethod == 'نقدي' ||
        _paymentMethod == 'بطاقة (Visa / Mastercard)' ||
        _paymentMethod == 'تحويل بنكي') {
      final parsed = double.tryParse(_paidCtrl.text.trim());
      if (parsed == null || parsed == 0) return _netTotal;
      return parsed;
    }
    return (double.tryParse(_paidCtrl.text.trim()) ?? 0.0).clamp(0.0, _netTotal);
  }

  double get _remaining => (_netTotal - _paidAmount).clamp(0.0, _netTotal);

  void _syncPaidIfCash() {
    if (_paymentMethod != 'آجل') {
      _paidCtrl.text = _netTotal.toStringAsFixed(2);
    }
  }

  void _addToCart(_JsonMap item, {String? serialNo}) {
    final id = item['id'];
    final name = _itemName(item);
    final barcode = _itemBarcode(item);
    final price = _itemPrice(item);
    final avail = _itemQty(item);

    setState(() {
      if (serialNo != null && serialNo.isNotEmpty) {
        final existsSerial = _cart.any((l) => l.serialNo == serialNo);
        if (existsSerial) {
          _showSnack('هذا الرقم التسلسلي مضاف مسبقاً للسلة.', isError: true);
          return;
        }
        _cart.add(
          _CartLine(
            itemId: id,
            name: name,
            barcode: barcode,
            price: price,
            availableQty: avail,
            qty: 1,
            serialNo: serialNo,
          ),
        );
      } else {
        final idx = _cart.indexWhere(
          (l) =>
              l.serialNo == null &&
              ((id != null && l.itemId == id) ||
                  (barcode.isNotEmpty && l.barcode == barcode) ||
                  l.name == name),
        );
        if (idx >= 0) {
          _cart[idx].qty += 1;
        } else {
          _cart.add(
            _CartLine(
              itemId: id,
              name: name,
              barcode: barcode,
              price: price,
              availableQty: avail,
              qty: 1,
            ),
          );
        }
      }
      _syncPaidIfCash();
    });
  }

  Future<void> _scanAndAdd() async {
    final code = await InventoryScreen.scanBarcode(context);
    if (!mounted || code == null || code.trim().isEmpty) return;
    final match = await InventoryScreen.findItemByCodeOrSerial(code.trim());
    if (!mounted) return;
    if (match == null) {
      _showSnack('لم يتم العثور على صنف مطابق للرمز: ${code.trim()}',
          isError: true);
      return;
    }
    _addToCart(match.item, serialNo: match.matchedSerial);
    _showSnack('تمت إضافة: ${_itemName(match.item)}');
  }

  Future<void> _quickAddCustomer() async {
    final created = await CustomersScreen.openQuickAddDialog(context);
    if (created == null || !mounted) return;
    await _loadData();
    if (!mounted) return;
    setState(() {
      _selectedCustomerId = created['id'] as int?;
    });
    _showSnack('تم إنشاء واختيار العميل: ${created['name']}');
  }

  String _selectedCustomerName() {
    if (_selectedCustomerId == null) return 'عميل نقدي';
    final found = _customers.firstWhere(
      (c) => c['id'] == _selectedCustomerId,
      orElse: () => <String, dynamic>{},
    );
    final name = '${found['name'] ?? ''}'.trim();
    return name.isEmpty ? 'عميل نقدي' : name;
  }

  Future<void> _completeSale() async {
    if (_cart.isEmpty) {
      _showSnack('أضف صنفاً واحداً على الأقل لإتمام البيع.', isError: true);
      return;
    }
    if (_paymentMethod == 'آجل' && _selectedCustomerId == null) {
      _showSnack('اختر عميلاً أو أنشئ حساب عميل جديد للبيع الآجل.',
          isError: true);
      return;
    }

    setState(() => _saving = true);
    try {
      final db = await DbHelper.instance.database;
      await _ensurePosTables();

      final now = DateTime.now();
      final invoiceNo =
          'INV-${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}-${now.millisecondsSinceEpoch.toString().substring(8)}';
      final subtotal = _subtotal;
      final discount = _discount;
      final total = _netTotal;
      final paid = _paidAmount;
      final remaining = _remaining;
      final customerName = _selectedCustomerName();

      await db.transaction((txn) async {
        final invId = await txn.insert('sales_invoices', {
          'invoice_no': invoiceNo,
          'customer_id': _selectedCustomerId,
          'customer_name': customerName,
          'payment_method': _paymentMethod,
          'subtotal': subtotal,
          'discount': discount,
          'total': total,
          'paid': paid,
          'remaining': remaining,
          'note': _noteCtrl.text.trim(),
          'created_at': now.toIso8601String(),
        });

        final itemColsInfo = await txn.rawQuery('PRAGMA table_info(items)');
        final itemCols = itemColsInfo
            .map((r) => '${r['name'] ?? ''}'.trim())
            .where((n) => n.isNotEmpty)
            .toSet();
        String qtyCol = '';
        for (final c in ['qty', 'quantity', 'stock']) {
          if (itemCols.contains(c)) {
            qtyCol = c;
            break;
          }
        }

        for (final line in _cart) {
          await txn.insert('sales_invoice_items', {
            'invoice_id': invId,
            'item_id': line.itemId,
            'item_name': line.name,
            'barcode': line.barcode,
            'serial_no': line.serialNo ?? '',
            'qty': line.qty,
            'unit_price': line.price,
            'line_total': line.lineTotal,
          });

          if (qtyCol.isNotEmpty && line.itemId != null && itemCols.contains('id')) {
            await txn.rawUpdate(
              'UPDATE items SET $qtyCol = MAX(0, $qtyCol - ?) WHERE id = ?',
              [line.qty, line.itemId],
            );
          }

          if (line.serialNo != null && line.serialNo!.isNotEmpty) {
            await txn.update(
              'item_serials',
              {'status': 'مباع'},
              where: 'LOWER(TRIM(serial_no)) = LOWER(TRIM(?))',
              whereArgs: [line.serialNo],
            );
          }
        }

        if (_selectedCustomerId != null && remaining > 0) {
          await txn.rawUpdate(
            'UPDATE contacts SET balance = balance + ? WHERE id = ?',
            [remaining, _selectedCustomerId],
          );
        }
      });

      if (!mounted) return;
      setState(() {
        _cart.clear();
        _discountCtrl.text = '0';
        _paidCtrl.text = '0';
        _noteCtrl.clear();
        _saving = false;
      });
      await _loadData();
      _showSnack('تم حفظ الفاتورة $invoiceNo بنجاح.');
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      _showSnack('تعذر حفظ الفاتورة: $e', isError: true);
    }
  }

  void _showSnack(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: isError ? AppTheme.dangerRed : AppTheme.primaryTeal,
        content: Text(msg),
      ),
    );
  }

  Widget _buildCatalogPane() {
    final isDark = AppTheme.isDark;
    final list = _filteredItems;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _searchCtrl,
                  onChanged: (v) => setState(() => _query = v),
                  decoration: InputDecoration(
                    hintText: 'ابحث باسم الصنف أو الباركود...',
                    prefixIcon: const Icon(Icons.search_rounded),
                    isDense: true,
                    suffixIcon: _query.isNotEmpty
                        ? IconButton(
                            onPressed: () {
                              _searchCtrl.clear();
                              setState(() => _query = '');
                            },
                            icon: const Icon(Icons.clear_rounded),
                          )
                        : null,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                style: IconButton.styleFrom(
                  backgroundColor: AppTheme.primaryTeal,
                  foregroundColor: Colors.white,
                ),
                tooltip: 'مسح باركود / سيريال',
                onPressed: _scanAndAdd,
                icon: const Icon(Icons.qr_code_scanner_rounded),
              ),
            ],
          ),
        ),
        Expanded(
          child: list.isEmpty
              ? const Center(child: Text('لا توجد أصناف مطابقة'))
              : GridView.builder(
                  padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 200,
                    mainAxisSpacing: 8,
                    crossAxisSpacing: 8,
                    childAspectRatio: 1.25,
                  ),
                  itemCount: list.length,
                  itemBuilder: (_, i) {
                    final it = list[i];
                    final qty = _itemQty(it);
                    final price = _itemPrice(it);
                    return InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => _addToCart(it),
                      child: Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: isDark ? AppTheme.darkSurface : Colors.white,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: isDark
                                ? AppTheme.darkBorder
                                : AppTheme.borderLight,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              _itemName(it),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  price.toStringAsFixed(2),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                    color: AppTheme.primaryTeal,
                                  ),
                                ),
                                Text(
                                  'متاح: ${qty.toStringAsFixed(qty == qty.roundToDouble() ? 0 : 1)}',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: qty > 0
                                        ? AppTheme.successGreen
                                        : AppTheme.dangerRed,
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
        ),
      ],
    );
  }

  Widget _buildCartPane() {
    final isDark = AppTheme.isDark;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;

    return Container(
      decoration: BoxDecoration(
        color: isDark ? AppTheme.darkSurface : Colors.white,
        border: Border(right: BorderSide(color: borderColor)),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(10),
            child: Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<int?>(
                    key: ValueKey('pos_cust_$_selectedCustomerId'),
                    initialValue: _selectedCustomerId,
                    isExpanded: true,
                    isDense: true,
                    decoration: const InputDecoration(
                      labelText: 'العميل',
                      prefixIcon: Icon(Icons.person_outline_rounded),
                      isDense: true,
                    ),
                    items: [
                      const DropdownMenuItem<int?>(
                        value: null,
                        child: Text('عميل نقدي'),
                      ),
                      ..._customers.map(
                        (c) => DropdownMenuItem<int?>(
                          value: c['id'] as int?,
                          child: Text(
                            '${c['name'] ?? ''}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ],
                    onChanged: (v) => setState(() => _selectedCustomerId = v),
                  ),
                ),
                const SizedBox(width: 6),
                IconButton.filledTonal(
                  tooltip: 'إنشاء حساب عميل جديد',
                  onPressed: _quickAddCustomer,
                  icon: const Icon(Icons.person_add_alt_1_rounded),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: _cart.isEmpty
                ? const Center(child: Text('السلة فارغة'))
                : ListView.separated(
                    padding: const EdgeInsets.all(8),
                    itemCount: _cart.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 6),
                    itemBuilder: (_, i) {
                      final line = _cart[i];
                      return Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: isDark
                              ? AppTheme.darkCanvasBg
                              : AppTheme.canvasBg,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: borderColor),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    line.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 12.5,
                                    ),
                                  ),
                                  Text(
                                    '${line.price.toStringAsFixed(2)}${line.serialNo != null ? "  •  S/N: ${line.serialNo}" : ""}',
                                    style: const TextStyle(fontSize: 11),
                                  ),
                                ],
                              ),
                            ),
                            if (line.serialNo == null) ...[
                              IconButton(
                                iconSize: 18,
                                onPressed: () => setState(() {
                                  if (line.qty > 1) {
                                    line.qty -= 1;
                                  } else {
                                    _cart.removeAt(i);
                                  }
                                  _syncPaidIfCash();
                                }),
                                icon: const Icon(Icons.remove_circle_outline),
                              ),
                              Text(
                                line.qty.toStringAsFixed(0),
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              IconButton(
                                iconSize: 18,
                                onPressed: () => setState(() {
                                  line.qty += 1;
                                  _syncPaidIfCash();
                                }),
                                icon: const Icon(Icons.add_circle_outline),
                              ),
                            ],
                            Text(
                              line.lineTotal.toStringAsFixed(2),
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 12.5,
                              ),
                            ),
                            IconButton(
                              iconSize: 18,
                              color: AppTheme.dangerRed,
                              onPressed: () => setState(() {
                                _cart.removeAt(i);
                                _syncPaidIfCash();
                              }),
                              icon: const Icon(Icons.delete_outline_rounded),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              children: [
                DropdownButtonFormField<String>(
                  key: ValueKey('pos_pay_$_paymentMethod'),
                  initialValue: _paymentMethod,
                  isDense: true,
                  decoration: const InputDecoration(
                    labelText: 'طريقة الدفع',
                    prefixIcon: Icon(Icons.payments_outlined),
                    isDense: true,
                  ),
                  items: _paymentMethods
                      .map((m) => DropdownMenuItem(value: m, child: Text(m)))
                      .toList(),
                  onChanged: (v) {
                    if (v == null) return;
                    setState(() {
                      _paymentMethod = v;
                      if (v == 'آجل') {
                        _paidCtrl.text = '0';
                      } else {
                        _paidCtrl.text = _netTotal.toStringAsFixed(2);
                      }
                    });
                  },
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _discountCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        onChanged: (_) => setState(_syncPaidIfCash),
                        decoration: const InputDecoration(
                          labelText: 'الخصم',
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _paidCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(
                          labelText: 'المدفوع',
                          isDense: true,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'الصافي: ${_netTotal.toStringAsFixed(2)}',
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      'المتبقي: ${_remaining.toStringAsFixed(2)}',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                        color: _remaining > 0
                            ? AppTheme.dangerRed
                            : AppTheme.successGreen,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.primaryTeal,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                    onPressed: _saving ? null : _completeSale,
                    icon: _saving
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.check_circle_outline_rounded),
                    label: const Text(
                      'إتمام البيع وحفظ الفاتورة',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.of(context).size.width >= 820;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('نقطة البيع (POS)'),
          actions: [
            IconButton(
              tooltip: 'إضافة عميل جديد',
              onPressed: _quickAddCustomer,
              icon: const Icon(Icons.person_add_alt_1_rounded),
            ),
            IconButton(
              tooltip: 'تحديث',
              onPressed: _loadData,
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : wide
                ? Row(
                    children: [
                      Expanded(flex: 6, child: _buildCatalogPane()),
                      Expanded(flex: 4, child: _buildCartPane()),
                    ],
                  )
                : Column(
                    children: [
                      Expanded(flex: 5, child: _buildCatalogPane()),
                      Expanded(flex: 5, child: _buildCartPane()),
                    ],
                  ),
      ),
    );
  }
}
