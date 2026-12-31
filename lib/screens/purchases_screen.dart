import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import '../database/db_helper.dart';
import '../services/currency_service.dart';
import '../widgets/barcode_scanner_dialog.dart';

typedef _JsonMap = Map<String, dynamic>;
typedef _JsonList = List<_JsonMap>;
typedef _LinesCache = Map<String, _JsonList>;
typedef _SupplierMap = Map<String, _JsonMap>;

double _toDouble(dynamic value) {
  if (value == null) return 0.0;
  if (value is num) return value.toDouble();
  return double.tryParse('$value'.trim()) ?? 0.0;
}

int _toInt(dynamic value) {
  if (value == null) return 0;
  if (value is num) return value.toInt();
  return int.tryParse('$value'.trim()) ?? _toDouble(value).toInt();
}

_JsonList _toJsonList(dynamic raw) {
  final _JsonList result = [];
  if (raw is Iterable) {
    for (final item in raw) {
      if (item is Map) {
        result.add(_JsonMap.from(item));
      }
    }
  }
  return result;
}

Color _tint(Color color, double opacity) {
  final alpha = (opacity * 255).round().clamp(0, 255).toInt();
  return color.withAlpha(alpha);
}

class PurchasesScreen extends StatefulWidget {
  const PurchasesScreen({super.key});

  @override
  State<PurchasesScreen> createState() => _PurchasesScreenState();
}

class _PurchasesScreenState extends State<PurchasesScreen> {
  // 0: فاتورة شراء جديدة, 1: سجل الفواتير, 2: كشف الموردين
  int _activeTab = 0;

  _JsonList _items = [];
  _JsonList _invoices = [];
  final _LinesCache _invoiceLinesMap = {};
  final _JsonList _cart = [];

  bool _loading = true;
  bool _saving = false;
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
    try {
      await _ensureTables();
      try {
        await CurrencyService.instance.loadFromDb();
      } catch (_) {
        // المتابعة بالعملة الحالية المحملة بالذاكرة
      }
      final db = await DbHelper.instance.database;

      final rawItems = await DbHelper.instance.getItems();
      final rawInvoices =
          await db.query('purchase_invoices', orderBy: 'id DESC');

      final items = _toJsonList(rawItems);
      final invRows = _toJsonList(rawInvoices);

      final _LinesCache linesCache = {};
      for (final inv in invRows) {
        final no = '${inv['invoice_no'] ?? ''}';
        if (no.isEmpty) continue;
        final rawLines = await db.query(
          'purchase_items',
          where: 'invoice_no = ?',
          whereArgs: [no],
        );
        linesCache[no] = _toJsonList(rawLines);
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
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      _showMsg('تعذر تحميل بيانات المشتريات: $e', AppTheme.dangerRed);
    }
  }

  double get _subTotal {
    double s = 0.0;
    for (final c in _cart) {
      s += _toDouble(c['unit_cost']) * _toInt(c['qty']);
    }
    return s;
  }

  double get _discount {
    final parsed = double.tryParse(_discountCtrl.text.trim()) ?? 0.0;
    return parsed.clamp(0.0, _subTotal);
  }

  double get _netTotal => (_subTotal - _discount).clamp(0.0, double.infinity);

  void _addItemToCart(_JsonMap item) {
    final barcode = '${item['barcode'] ?? ''}';
    final name = '${item['name'] ?? ''}';
    final rawCost = item['cost'];
    final defaultCost = rawCost != null
        ? _toDouble(rawCost)
        : _toDouble(item['price']) * 0.7;

    final idx = _cart.indexWhere((c) => '${c['barcode']}' == barcode);
    setState(() {
      if (idx >= 0) {
        _cart[idx]['qty'] = _toInt(_cart[idx]['qty']) + 1;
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

  void _onItemSearchSubmitted(String value) {
    final query = value.trim();
    final lower = query.toLowerCase();
    if (lower.isEmpty) return;

    // 1) مطابقة الباركود المباشرة
    for (final it in _items) {
      final barcode = '${it['barcode'] ?? ''}'.trim().toLowerCase();
      if (barcode.isNotEmpty && barcode == lower) {
        _addItemToCart(it);
        _itemSearchCtrl.clear();
        setState(() => _itemSearch = '');
        _showMsg(
          'تمت إضافة «${it['name'] ?? ''}» إلى فاتورة الشراء',
          AppTheme.successGreen,
        );
        return;
      }
    }

    // 2) مطابقة الاسم الكامل
    for (final it in _items) {
      final name = '${it['name'] ?? ''}'.trim().toLowerCase();
      if (name.isNotEmpty && name == lower) {
        _addItemToCart(it);
        _itemSearchCtrl.clear();
        setState(() => _itemSearch = '');
        _showMsg(
          'تمت إضافة «${it['name'] ?? ''}» إلى فاتورة الشراء',
          AppTheme.successGreen,
        );
        return;
      }
    }

    setState(() => _itemSearch = query);
  }

  Future<void> _editCartItemDialog(int index) async {
    final row = _cart[index];
    final updated = await showDialog<_JsonMap>(
      context: context,
      builder: (ctx) => _EditCartItemDialog(
        itemName: '${row['item_name'] ?? ''}',
        initialQty: _toInt(row['qty']),
        initialCost: _toDouble(row['unit_cost']),
      ),
    );
    if (updated == null || !mounted) return;
    setState(() {
      _cart[index]['qty'] = _toInt(updated['qty']);
      _cart[index]['unit_cost'] = _toDouble(updated['unit_cost']);
    });
  }

  Future<void> _savePurchaseInvoice() async {
    if (_saving) return;

    final supplier = _supplierCtrl.text.trim();
    if (supplier.isEmpty) {
      _showMsg('يرجى إدخال اسم المورد', AppTheme.accentGold);
      return;
    }
    if (_cart.isEmpty) {
      _showMsg(
        'أضف صنفاً واحداً على الأقل إلى فاتورة الشراء',
        AppTheme.accentGold,
      );
      return;
    }

    final now = DateTime.now();
    final epochStr = now.millisecondsSinceEpoch.toString();
    final tail = epochStr.length > 6 ? epochStr.substring(6) : epochStr;
    final invoiceNo = 'PUR-$tail';
    final dateStr = '${now.day}/${now.month}/${now.year}';
    final status = _paymentMethod == 'آجل (ذمم موردين)' ? 'آجل' : _status;
    final total = _netTotal;
    final disc = _discount;
    final note = _noteCtrl.text.trim();

    setState(() => _saving = true);

    try {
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
          final barcode = '${c['barcode'] ?? ''}';
          final qty = _toInt(c['qty']);
          final unitCost = _toDouble(c['unit_cost']);
          await txn.insert('purchase_items', {
            'invoice_no': invoiceNo,
            'barcode': barcode,
            'item_name': '${c['item_name'] ?? ''}',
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

      if (!mounted) return;
      setState(() {
        _saving = false;
        _cart.clear();
        _supplierCtrl.clear();
        _discountCtrl.text = '0';
        _noteCtrl.clear();
        _paymentMethod = 'نقدي';
        _status = 'مدفوعة';
      });

      await _initAndLoad();
      _showMsg(
        'تم حفظ فاتورة المشتريات $invoiceNo ورفع رصيد المخزن بنجاح',
        AppTheme.successGreen,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      _showMsg('تعذر حفظ فاتورة المشتريات: $e', AppTheme.dangerRed);
    }
  }

  Future<void> _returnPurchaseInvoice(_JsonMap inv) async {
    final invoiceNo = '${inv['invoice_no'] ?? ''}';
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
          content: Text(
            'هل تريد إرجاع الفاتورة $invoiceNo وخصم كمياتها من المخزن تلقائياً؟',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('إلغاء'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.dangerRed,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('تأكيد المرتجع'),
            ),
          ],
        ),
      ),
    );

    if (confirm != true) return;

    try {
      final db = await DbHelper.instance.database;
      await db.transaction((txn) async {
        await txn.update(
          'purchase_invoices',
          {'status': 'مرتجع'},
          where: 'invoice_no = ?',
          whereArgs: [invoiceNo],
        );
        final rawLines = await txn.query(
          'purchase_items',
          where: 'invoice_no = ?',
          whereArgs: [invoiceNo],
        );
        final lines = _toJsonList(rawLines);
        for (final line in lines) {
          final barcode = '${line['barcode'] ?? ''}';
          final qty = _toInt(line['qty']);
          await txn.rawUpdate(
            'UPDATE items SET qty = CASE WHEN qty - ? < 0 THEN 0 ELSE qty - ? END WHERE barcode = ?',
            [qty, qty, barcode],
          );
        }
      });

      await _initAndLoad();
      _showMsg(
        'تم عمل مرتجع للفاتورة $invoiceNo وخصم الكميات من المخزن',
        AppTheme.successGreen,
      );
    } catch (e) {
      _showMsg('تعذر تنفيذ مرتجع المشتريات: $e', AppTheme.dangerRed);
    }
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
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final surfaceColor = isDark ? AppTheme.darkSurface : Colors.white;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;

    return ValueListenableBuilder<String>(
      valueListenable: CurrencyService.instance.codeNotifier,
      builder: (context, activeCurrency, _) {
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
          final t = _toDouble(inv['total']);
          final st = '${inv['status'] ?? ''}';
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

        return LayoutBuilder(
          builder: (context, constraints) {
            final isWide = constraints.maxWidth >= 820;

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
                            _tabPill(
                              'فاتورة جديدة',
                              Icons.add_shopping_cart_rounded,
                              0,
                              isDark,
                            ),
                            _tabPill(
                              'سجل الفواتير (${_invoices.length})',
                              Icons.receipt_long_rounded,
                              1,
                              isDark,
                            ),
                            _tabPill(
                              'الموردين',
                              Icons.local_shipping_rounded,
                              2,
                              isDark,
                            ),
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
                    _statCard(
                      'صافي المشتريات',
                      CurrencyService.instance.format(
                        totalPurchases,
                        currencyCode: activeCurrency,
                      ),
                      Icons.shopping_bag_rounded,
                      AppTheme.primaryTeal,
                      isDark,
                      isWide,
                    ),
                    _statCard(
                      'المدفوع للموردين',
                      CurrencyService.instance.format(
                        paidPurchases,
                        currencyCode: activeCurrency,
                      ),
                      Icons.check_circle_rounded,
                      AppTheme.successGreen,
                      isDark,
                      isWide,
                    ),
                    _statCard(
                      'الآجل (ذمم علينا)',
                      CurrencyService.instance.format(
                        creditPurchases,
                        currencyCode: activeCurrency,
                      ),
                      Icons.schedule_rounded,
                      AppTheme.accentGold,
                      isDark,
                      isWide,
                    ),
                    _statCard(
                      'المرتجعات',
                      CurrencyService.instance.format(
                        returnedPurchases,
                        currencyCode: activeCurrency,
                      ),
                      Icons.assignment_return_rounded,
                      AppTheme.dangerRed,
                      isDark,
                      isWide,
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                if (_activeTab == 0)
                  _buildNewPurchaseTab(isDark, isWide, activeCurrency)
                else if (_activeTab == 1)
                  _buildInvoicesTab(isDark, isWide, activeCurrency)
                else
                  _buildSuppliersTab(isDark, isWide, activeCurrency),
              ],
            );
          },
        );
      },
    );
  }

  // ─────────────────────────────────────────────
  // 1. فاتورة مشتريات جديدة (متعددة الأصناف)
  // ─────────────────────────────────────────────
  Widget _buildNewPurchaseTab(
    bool isDark,
    bool isWide,
    String activeCurrency,
  ) {
    if (isWide) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 3,
            child: _buildItemsPicker(isDark, isWide, activeCurrency),
          ),
          const SizedBox(width: 14),
          Expanded(
            flex: 2,
            child: _buildPurchaseCartPanel(isDark, activeCurrency),
          ),
        ],
      );
    }
    return Column(
      children: [
        _buildPurchaseCartPanel(isDark, activeCurrency),
        const SizedBox(height: 14),
        _buildItemsPicker(isDark, isWide, activeCurrency),
      ],
    );
  }

  Widget _buildItemsPicker(
    bool isDark,
    bool isWide,
    String activeCurrency,
  ) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final innerBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;
    final accentIcon = isDark ? AppTheme.lightGold : AppTheme.primaryTeal;

    final filtered = _items.where((it) {
      if (_itemSearch.isEmpty) return true;
      final q = _itemSearch.toLowerCase();
      return '${it['name'] ?? ''}'.toLowerCase().contains(q) ||
          '${it['barcode'] ?? ''}'.toLowerCase().contains(q);
    }).toList();

    return Container(
      padding: EdgeInsets.all(isWide ? 16 : 12),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _itemSearchCtrl,
            onSubmitted: _onItemSearchSubmitted,
            decoration: InputDecoration(
              hintText: 'ابحث باسم الصنف أو امسح الباركود لإضافته للفاتورة...',
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 10,
              ),
              prefixIcon:
                  Icon(Icons.search_rounded, color: accentIcon, size: 20),
              suffixIcon: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'تصوير / مسح الباركود بالكاميرا',
                    onPressed: () async {
                      final code = await BarcodeScannerSheet.scan(context);
                      if (code != null && code.trim().isNotEmpty) {
                        _itemSearchCtrl.text = code.trim();
                        _onItemSearchSubmitted(code.trim());
                      }
                    },
                    icon: Icon(Icons.camera_alt_rounded, color: accentIcon),
                  ),
                  if (_itemSearch.isNotEmpty)
                    IconButton(
                      onPressed: () {
                        _itemSearchCtrl.clear();
                        setState(() => _itemSearch = '');
                      },
                      icon: const Icon(Icons.clear_rounded),
                    ),
                ],
              ),
            ),
            onChanged: (v) => setState(() => _itemSearch = v.trim()),
          ),
          const SizedBox(height: 12),
          if (filtered.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 28),
              child: Center(
                child: Text(
                  'لا توجد أصناف مطابقة في المخزن',
                  style: TextStyle(color: mutedColor),
                ),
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
                final it = filtered[i];
                final qty = _toInt(it['qty']);
                final price = _toDouble(it['price']);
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
                                '${it['name'] ?? ''}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12.5,
                                  color: titleColor,
                                ),
                              ),
                            ),
                            Icon(
                              Icons.add_box_rounded,
                              color: accentIcon,
                              size: 20,
                            ),
                          ],
                        ),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'الرصيد: $qty',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                color: mutedColor,
                              ),
                            ),
                            const SizedBox(width: 4),
                            Flexible(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  'بيع: ${CurrencyService.instance.format(price, currencyCode: activeCurrency)}',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: accentIcon,
                                    fontWeight: FontWeight.bold,
                                  ),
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

  Widget _buildPurchaseCartPanel(bool isDark, String activeCurrency) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final innerBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;
    final surfaceColor = isDark ? AppTheme.darkSurface : Colors.white;
    final accentIcon = isDark ? AppTheme.lightGold : AppTheme.primaryTeal;
    final curSymbol = CurrencyService.symbolFor(activeCurrency);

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
                  Text(
                    'أصناف التوريد (${_cart.length})',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 14.5,
                      color: titleColor,
                    ),
                  ),
                ],
              ),
              if (_cart.isNotEmpty)
                TextButton(
                  onPressed: () => setState(() => _cart.clear()),
                  child: const Text(
                    'تفريغ',
                    style: TextStyle(color: AppTheme.dangerRed, fontSize: 12),
                  ),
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
                child: Text(
                  'اضغط على الأصناف لإضافتها وتعديل تكلفة الشراء',
                  style: TextStyle(color: mutedColor, fontSize: 12),
                ),
              ),
            )
          else
            ...List.generate(_cart.length, (i) {
              final c = _cart[i];
              final qty = _toInt(c['qty']);
              final cost = _toDouble(c['unit_cost']);
              final lineTotal = cost * qty;
              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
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
                            Text(
                              '${c['item_name'] ?? ''}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 12.5,
                                color: titleColor,
                              ),
                            ),
                            Text(
                              'الكمية: $qty × ${CurrencyService.instance.format(cost, currencyCode: activeCurrency)}  (اضغط للتعديل)',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style:
                                  TextStyle(fontSize: 10.5, color: accentIcon),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 110),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          CurrencyService.instance.format(
                            lineTotal,
                            currencyCode: activeCurrency,
                          ),
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 12.5,
                            color: titleColor,
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      constraints: const BoxConstraints(),
                      padding: const EdgeInsets.only(right: 6),
                      icon: const Icon(
                        Icons.close_rounded,
                        color: AppTheme.dangerRed,
                        size: 18,
                      ),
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
                child: InputDecorator(
                  decoration: const InputDecoration(
                    labelText: 'طريقة الدفع',
                    isDense: true,
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      value: _paymentMethod,
                      isExpanded: true,
                      isDense: true,
                      dropdownColor: surfaceColor,
                      items: _paymentMethods.map((m) {
                        return DropdownMenuItem<String>(
                          value: m,
                          child: Text(
                            m,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12),
                          ),
                        );
                      }).toList(),
                      onChanged: (v) {
                        if (v == null) return;
                        setState(() {
                          _paymentMethod = v;
                          _status = v == 'آجل (ذمم موردين)' ? 'آجل' : 'مدفوعة';
                        });
                      },
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _discountCtrl,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(
                    labelText: 'الخصم ($curSymbol)',
                    isDense: true,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _noteCtrl,
            decoration: const InputDecoration(
              labelText: 'ملاحظات (اختياري)',
              isDense: true,
              prefixIcon: Icon(Icons.notes_rounded, size: 18),
            ),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: innerBg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: borderColor),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'صافي فاتورة الشراء',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                    color: titleColor,
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      CurrencyService.instance.format(
                        _netTotal,
                        currencyCode: activeCurrency,
                      ),
                      style: const TextStyle(
                        fontWeight: FontWeight.w900,
                        fontSize: 16,
                        color: AppTheme.successGreen,
                      ),
                    ),
                  ),
                ),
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
              onPressed: _saving ? null : _savePurchaseInvoice,
              icon: const Icon(Icons.save_rounded, size: 18),
              label: Text(
                _saving ? 'جارٍ الحفظ...' : 'حفظ الفاتورة ورفع المخزون',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ─────────────────────────────────────────────
  // 2. سجل فواتير المشتريات والمرتجعات
  // ─────────────────────────────────────────────
  Widget _buildInvoicesTab(
    bool isDark,
    bool isWide,
    String activeCurrency,
  ) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final innerBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;
    final accentIcon = isDark ? AppTheme.lightGold : AppTheme.primaryTeal;

    final filtered = _invoices.where((inv) {
      final st = '${inv['status'] ?? ''}';
      if (_statusFilter == 1 && st != 'مدفوعة') return false;
      if (_statusFilter == 2 && st != 'آجل') return false;
      if (_statusFilter == 3 && st != 'مرتجع') return false;
      if (_searchQuery.isEmpty) return true;
      final q = _searchQuery.toLowerCase();
      return '${inv['supplier_name'] ?? ''}'.toLowerCase().contains(q) ||
          '${inv['invoice_no'] ?? ''}'.toLowerCase().contains(q);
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
              suffixIcon: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'تصوير رقم الفاتورة بالكاميرا',
                    onPressed: () async {
                      final code = await BarcodeScannerSheet.scan(context);
                      if (code != null && code.trim().isNotEmpty) {
                        _searchCtrl.text = code.trim();
                        setState(() => _searchQuery = code.trim());
                      }
                    },
                    icon: Icon(
                      Icons.qr_code_scanner_rounded,
                      color: accentIcon,
                    ),
                  ),
                  if (_searchQuery.isNotEmpty)
                    IconButton(
                      onPressed: () {
                        _searchCtrl.clear();
                        setState(() => _searchQuery = '');
                      },
                      icon: const Icon(Icons.clear_rounded),
                    ),
                ],
              ),
            ),
            onChanged: (v) => setState(() => _searchQuery = v.trim()),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _filterChip(
                'الكل (${_invoices.length})',
                0,
                AppTheme.primaryTeal,
                isDark,
              ),
              _filterChip('مدفوعة', 1, AppTheme.successGreen, isDark),
              _filterChip('آجل', 2, AppTheme.accentGold, isDark),
              _filterChip('مرتجع', 3, AppTheme.dangerRed, isDark),
            ],
          ),
          const SizedBox(height: 12),
          if (filtered.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 28),
              child: Center(
                child: Text(
                  'لا توجد فواتير مشتريات مطابقة',
                  style: TextStyle(color: mutedColor),
                ),
              ),
            )
          else
            ...filtered.map((inv) {
              final no = '${inv['invoice_no'] ?? ''}';
              final st = '${inv['status'] ?? ''}';
              final note = '${inv['note'] ?? ''}'.trim();
              final total = _toDouble(inv['total']);
              final lines = _invoiceLinesMap[no] ?? const [];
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
                  data: Theme.of(context).copyWith(
                    dividerColor: Colors.transparent,
                  ),
                  child: ExpansionTile(
                    tilePadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 4,
                    ),
                    leading: CircleAvatar(
                      radius: 17,
                      backgroundColor: _tint(color, isDark ? 0.22 : 0.14),
                      child: Icon(
                        Icons.local_shipping_rounded,
                        color: color,
                        size: 17,
                      ),
                    ),
                    title: Text(
                      '${inv['supplier_name'] ?? ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 13.5,
                        color: titleColor,
                      ),
                    ),
                    subtitle: Text(
                      '$no  •  ${inv['date'] ?? '-'}  •  ${inv['payment_method'] ?? ''}',
                      style: TextStyle(fontSize: 10.5, color: mutedColor),
                    ),
                    trailing: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 125),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              CurrencyService.instance.format(
                                total,
                                currencyCode: activeCurrency,
                              ),
                              style: TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 13.5,
                                color: titleColor,
                              ),
                            ),
                          ),
                          Text(
                            st,
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.bold,
                              color: color,
                            ),
                          ),
                        ],
                      ),
                    ),
                    children: [
                      const Divider(height: 1),
                      Padding(
                        padding: const EdgeInsets.all(10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            ...lines.map(
                              (l) => Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 3),
                                child: Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Expanded(
                                      child: Text(
                                        '${l['item_name'] ?? ''}  (×${_toInt(l['qty'])})',
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: titleColor,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    ConstrainedBox(
                                      constraints:
                                          const BoxConstraints(maxWidth: 120),
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        alignment: Alignment.centerLeft,
                                        child: Text(
                                          CurrencyService.instance.format(
                                            _toDouble(l['line_total']),
                                            currencyCode: activeCurrency,
                                          ),
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.bold,
                                            color: mutedColor,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            if (note.isNotEmpty) ...[
                              const SizedBox(height: 6),
                              Text(
                                'ملاحظة: $note',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: mutedColor,
                                ),
                              ),
                            ],
                            if (st != 'مرتجع') ...[
                              const SizedBox(height: 8),
                              Align(
                                alignment: Alignment.centerLeft,
                                child: TextButton.icon(
                                  onPressed: () => _returnPurchaseInvoice(inv),
                                  icon: const Icon(
                                    Icons.assignment_return_rounded,
                                    color: AppTheme.dangerRed,
                                    size: 17,
                                  ),
                                  label: const Text(
                                    'عمل مرتجع مشتريات',
                                    style: TextStyle(
                                      color: AppTheme.dangerRed,
                                      fontWeight: FontWeight.bold,
                                      fontSize: 12,
                                    ),
                                  ),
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
  Widget _buildSuppliersTab(
    bool isDark,
    bool isWide,
    String activeCurrency,
  ) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final innerBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;

    final _SupplierMap summary = {};
    for (final inv in _invoices) {
      if (inv['status'] == 'مرتجع') continue;
      final rawName = '${inv['supplier_name'] ?? ''}'.trim();
      final name = rawName.isEmpty ? 'مورد غير مسمى' : rawName;
      final total = _toDouble(inv['total']);
      final isPaid = inv['status'] == 'مدفوعة';

      if (!summary.containsKey(name)) {
        summary[name] = {
          'name': name,
          'count': 0,
          'total': 0.0,
          'paid': 0.0,
          'credit': 0.0,
        };
      }
      final current = summary[name]!;
      current['count'] = _toInt(current['count']) + 1;
      current['total'] = _toDouble(current['total']) + total;
      if (isPaid) {
        current['paid'] = _toDouble(current['paid']) + total;
      } else {
        current['credit'] = _toDouble(current['credit']) + total;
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
              child: Center(
                child: Text(
                  'لا توجد حسابات موردين مسجلة حتى الآن',
                  style: TextStyle(color: mutedColor),
                ),
              ),
            )
          : Column(
              children: suppliers.map((s) {
                final credit = _toDouble(s['credit']);
                final paid = _toDouble(s['paid']);
                final total = _toDouble(s['total']);
                final count = _toInt(s['count']);
                final badgeColor =
                    credit > 0 ? AppTheme.accentGold : AppTheme.successGreen;

                return Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: innerBg,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: borderColor),
                  ),
                  child: Row(
                    children: [
                      CircleAvatar(
                        backgroundColor:
                            _tint(badgeColor, isDark ? 0.22 : 0.14),
                        child: Icon(
                          Icons.store_rounded,
                          color: badgeColor,
                          size: 19,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${s['name'] ?? ''}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 13.5,
                                color: titleColor,
                              ),
                            ),
                            Text(
                              '$count فواتير • مدفوع: ${CurrencyService.instance.format(paid, currencyCode: activeCurrency)}',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 11, color: mutedColor),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 140),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(
                                CurrencyService.instance.format(
                                  total,
                                  currencyCode: activeCurrency,
                                ),
                                style: TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 13.5,
                                  color: titleColor,
                                ),
                              ),
                            ),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(
                                credit > 0
                                    ? 'متبقي: ${CurrencyService.instance.format(credit, currencyCode: activeCurrency)}'
                                    : 'مسدد بالكامل',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.bold,
                                  color: credit > 0
                                      ? AppTheme.dangerRed
                                      : AppTheme.successGreen,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
    );
  }

  Widget _statCard(
    String title,
    String value,
    IconData icon,
    Color color,
    bool isDark,
    bool isWide,
  ) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;

    return Container(
      padding: EdgeInsets.all(isWide ? 14 : 10),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Row(
        children: [
          Container(
            padding: EdgeInsets.all(isWide ? 10 : 8),
            decoration: BoxDecoration(
              color: _tint(color, isDark ? 0.22 : 0.12),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: color, size: isWide ? 22 : 19),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: isWide ? 11 : 10,
                    color: mutedColor,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 2),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text(
                    value,
                    style: TextStyle(
                      fontSize: isWide ? 18 : 16,
                      fontWeight: FontWeight.w800,
                      color: titleColor,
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
            Icon(
              icon,
              size: 15,
              color: active ? AppTheme.lightGold : inactiveColor,
            ),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: active ? Colors.white : inactiveColor,
              ),
            ),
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
          color: active
              ? color
              : (isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: active
                ? color
                : (isDark ? AppTheme.darkBorder : AppTheme.borderLight),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.bold,
            color: active
                ? Colors.white
                : (isDark ? AppTheme.darkTextMuted : AppTheme.textMuted),
          ),
        ),
      ),
    );
  }
}

class _EditCartItemDialog extends StatefulWidget {
  final String itemName;
  final int initialQty;
  final double initialCost;

  const _EditCartItemDialog({
    required this.itemName,
    required this.initialQty,
    required this.initialCost,
  });

  @override
  State<_EditCartItemDialog> createState() => _EditCartItemDialogState();
}

class _EditCartItemDialogState extends State<_EditCartItemDialog> {
  late final TextEditingController _qtyCtrl;
  late final TextEditingController _costCtrl;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _qtyCtrl = TextEditingController(text: '${widget.initialQty}');
    _costCtrl = TextEditingController(text: '${widget.initialCost}');
  }

  @override
  void dispose() {
    _qtyCtrl.dispose();
    _costCtrl.dispose();
    super.dispose();
  }

  void _apply() {
    final q = int.tryParse(_qtyCtrl.text.trim()) ?? 0;
    final c = double.tryParse(_costCtrl.text.trim());
    if (q <= 0 || c == null || c < 0) {
      setState(() => _errorText = 'أدخل كمية صحيحة أكبر من صفر وتكلفة غير سالبة');
      return;
    }
    Navigator.pop(context, <String, dynamic>{'qty': q, 'unit_cost': c});
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDark;
    return ValueListenableBuilder<String>(
      valueListenable: CurrencyService.instance.codeNotifier,
      builder: (context, activeCurrency, _) {
        final curSymbol = CurrencyService.symbolFor(activeCurrency);
        return Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            backgroundColor: isDark ? AppTheme.darkSurface : Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
            ),
            title: Text(
              'تعديل: ${widget.itemName}',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.bold,
                color: isDark ? AppTheme.darkTextPrimary : AppTheme.textDark,
              ),
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_errorText != null) ...[
                  Text(
                    _errorText!,
                    style: const TextStyle(
                      color: AppTheme.dangerRed,
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                TextField(
                  controller: _qtyCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'الكمية المشتراة',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _costCtrl,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(
                    labelText: 'تكلفة الوحدة ($curSymbol)',
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('إلغاء'),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryTeal,
                  foregroundColor: Colors.white,
                ),
                onPressed: _apply,
                child: const Text('تطبيق'),
              ),
            ],
          ),
        );
      },
    );
  }
}
// END_OF_PURCHASES_SCREEN
