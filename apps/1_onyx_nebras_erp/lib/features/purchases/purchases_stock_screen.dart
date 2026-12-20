import 'dart:math';
import 'package:flutter/material.dart';
import 'package:sqflite/sqflite.dart';
import '../../core/i18n/app_localizations.dart';
import '../../core/local_db/local_database.dart';
import '../../core/sync_engine/sync_engine.dart';
import '../permissions/staff_permissions_screen.dart';
import '../pos_sales/pos_print_bridge.dart';
import '../settings/printer_config_service.dart';
import '../settings/printer_settings_screen.dart';

class _StockDocLine {
  final String itemId;
  final String nameAr;
  final String nameEn;
  String barcode;
  final double currentQty;
  double qty;
  double unitCost;
  final double salePrice;
  String expiryDate;

  _StockDocLine({
    required this.itemId,
    required this.nameAr,
    required this.nameEn,
    required this.barcode,
    required this.currentQty,
    required this.qty,
    required this.unitCost,
    required this.salePrice,
    this.expiryDate = '',
  });

  double get lineTotal => qty * unitCost;

  _StockDocLine clone() => _StockDocLine(
        itemId: itemId,
        nameAr: nameAr,
        nameEn: nameEn,
        barcode: barcode,
        currentQty: currentQty,
        qty: qty,
        unitCost: unitCost,
        salePrice: salePrice,
        expiryDate: expiryDate,
      );
}

class PurchasesStockScreen extends StatefulWidget {
  final Map<String, dynamic> activationRecord;
  final StaffSession staffSession;
  final SyncEngine syncEngine;
  final String initialMode; // purchase | stock_in | stock_out

  const PurchasesStockScreen({
    super.key,
    required this.activationRecord,
    required this.staffSession,
    required this.syncEngine,
    this.initialMode = 'purchase',
  });

  @override
  State<PurchasesStockScreen> createState() => _PurchasesStockScreenState();
}

class _PurchasesStockScreenState extends State<PurchasesStockScreen> {
  static const String _allGroups = '__all__';
  static const double _wideBreakpoint = 900;

  final _localDb = LocalDatabase.instance;
  final _lc = LocaleController.instance;
  final _rng = Random();

  final _searchCtrl = TextEditingController();
  final _searchFocus = FocusNode();
  final _discountCtrl = TextEditingController();
  final _refCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();

  late String _mode; // purchase | stock_in | stock_out
  PrinterSettings _printerSettings = const PrinterSettings();

  bool _loading = true;
  bool _saving = false;
  bool _printing = false;
  bool _updateItemCost = true;
  int _mobileTab = 0;

  List> _groups = [];
  List> _items = [];
  List> _suppliers = [];
  List> _branches = [];

  final List<_StockDocLine> _lines = [];
  String _selectedGroupId = _allGroups;
  String _searchText = '';
  String? _selectedBranchId;
  String? _selectedPartnerId;
  String _paymentMethod = 'cash'; // cash | credit | visa | mastercard
  double _discountValue = 0.0;

  String? _lastSavedInvoiceId;
  List<_StockDocLine> _lastSavedLines = const [];
  String _lastSavedMode = 'purchase';

  String get _tenantId => widget.activationRecord['id']?.toString() ?? '';
  String get _currency => _printerSettings.receiptCurrency.trim();
  bool get _isPurchase => _mode == 'purchase';
  bool get _isStockIn => _mode == 'stock_in';
  bool get _isStockOut => _mode == 'stock_out';
  bool get _addsStock => _isPurchase || _isStockIn;

  String _t(String ar, String en) => _lc.isArabic ? ar : en;

  @override
  void initState() {
    super.initState();
    _mode = _normalizeMode(widget.initialMode);
    _loadSettings();
    _loadData();
  }

  @override
  void didUpdateWidget(covariant PurchasesStockScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialMode != widget.initialMode) {
      setState(() => _mode = _normalizeMode(widget.initialMode));
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _searchFocus.dispose();
    _discountCtrl.dispose();
    _refCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  String _normalizeMode(String m) {
    if (m == 'stock_in' || m == 'stock_out') return m;
    return 'purchase';
  }

  Future<Set<String>> _getTableColumns(
    DatabaseExecutor executor,
    String table,
  ) async {
    try {
      final rows = await executor.rawQuery('PRAGMA table_info("$table")');
      return rows
          .map((r) => r['name']?.toString() ?? '')
          .where((s) => s.isNotEmpty)
          .toSet();
    } catch (_) {
      return {};
    }
  }

  String _genId(String prefix) {
    final ts = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    final rnd = _rng.nextInt(0xFFFFF).toRadixString(36).padLeft(4, '0');
    return '${prefix}_${ts}_$rnd';
  }

  String _fmtMoney(double v) {
    final s = v.toStringAsFixed(2);
    return _currency.isEmpty ? s : '$s $_currency';
  }

  String _fmtQty(double q) => q.toStringAsFixed(q % 1 == 0 ? 0 : 2);

  double _readItemCost(Map<String, dynamic> it) {
    final cost = (it['cost_price'] as num?)?.toDouble() ??
        (it['purchase_price'] as num?)?.toDouble();
    if (cost != null && cost > 0) return cost;
    return (it['sale_price'] as num?)?.toDouble() ?? 0.0;
  }

  double get _subtotal =>
      _lines.fold<double>(0.0, (sum, l) => sum + l.lineTotal);

  double get _netTotal =>
      (_subtotal - (_isPurchase ? _discountValue : 0.0))
          .clamp(0.0, double.infinity)
          .toDouble();

  double get _totalQty => _lines.fold<double>(0.0, (sum, l) => sum + l.qty);

  String _modeTitle(String m) {
    switch (m) {
      case 'stock_in':
        return _t('أمر توريد مخزني', 'Stock In');
      case 'stock_out':
        return _t('أمر صرف مخزني', 'Stock Out');
      default:
        return _t('فواتير المشتريات', 'Purchase Invoices');
    }
  }

  String _modePrefix(String m) {
    switch (m) {
      case 'stock_in':
        return 'SIN';
      case 'stock_out':
        return 'SOT';
      default:
        return 'PUR';
    }
  }

  Future<void> _loadSettings() async {
    final s = await PrinterConfigService.loadSettings();
    if (!mounted) return;
    setState(() => _printerSettings = s);
  }

  Future<void> _loadData() async {
    if (!mounted) return;
    setState(() => _loading = true);

    try {
      final db = await _localDb.database;

      List> groups = [];
      final grpCols = await _getTableColumns(db, 'item_groups');
      if (grpCols.isNotEmpty) {
        final hasTenant = grpCols.contains('tenant_id');
        groups = List>.from(
          await db.query(
            'item_groups',
            where: hasTenant ? 'tenant_id = ?' : null,
            whereArgs: hasTenant ? [_tenantId] : null,
            orderBy: grpCols.contains('name_ar') ? 'name_ar ASC' : null,
          ),
        );
      }

      List> items = [];
      final itemCols = await _getTableColumns(db, 'items');
      if (itemCols.isNotEmpty) {
        final hasTenant = itemCols.contains('tenant_id');
        items = List>.from(
          await db.query(
            'items',
            where: hasTenant ? 'tenant_id = ?' : null,
            whereArgs: hasTenant ? [_tenantId] : null,
            orderBy: itemCols.contains('name_ar') ? 'name_ar ASC' : null,
          ),
        );
      }

      List> suppliers = [];
      final partCols = await _getTableColumns(db, 'partners');
      if (partCols.isNotEmpty) {
        final hasTenant = partCols.contains('tenant_id');
        final typeCol = partCols.contains('partner_type')
            ? 'partner_type'
            : (partCols.contains('type') ? 'type' : null);

        final clauses = <String>[];
        final args = <Object?>[];
        if (hasTenant) {
          clauses.add('tenant_id = ?');
          args.add(_tenantId);
        }
        if (typeCol != null) {
          clauses.add("LOWER($typeCol) IN ('supplier', 'both')");
        }
        suppliers = List>.from(
          await db.query(
            'partners',
            where: clauses.isEmpty ? null : clauses.join(' AND '),
            whereArgs: args.isEmpty ? null : args,
            orderBy: partCols.contains('name_ar') ? 'name_ar ASC' : null,
          ),
        );
      }

      List> branches = [];
      final brCols = await _getTableColumns(db, 'branches');
      if (brCols.isNotEmpty) {
        final hasTenant = brCols.contains('tenant_id');
        branches = List>.from(
          await db.query(
            'branches',
            where: hasTenant ? 'tenant_id = ?' : null,
            whereArgs: hasTenant ? [_tenantId] : null,
            orderBy: brCols.contains('name_ar') ? 'name_ar ASC' : null,
          ),
        );
      }

      if (!mounted) return;
      setState(() {
        _groups = groups;
        _items = items;
        _suppliers = suppliers;
        _branches = branches;
        if (_selectedBranchId == null && branches.isNotEmpty) {
          _selectedBranchId = branches.first['id']?.toString();
        } else if (_selectedBranchId != null &&
            !branches.any((b) => b['id']?.toString() == _selectedBranchId)) {
          _selectedBranchId =
              branches.isNotEmpty ? branches.first['id']?.toString() : null;
        }
        if (_selectedPartnerId != null &&
            !suppliers.any((s) => s['id']?.toString() == _selectedPartnerId)) {
          _selectedPartnerId = null;
        }
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      _showMsg(_t('خطأ في التحميل: $e', 'Load error: $e'), isError: true);
    }
  }

  List> get _filteredItems {
    final q = _searchText.trim().toLowerCase();
    return _items.where((it) {
      if (_selectedGroupId != _allGroups &&
          it['group_id']?.toString() != _selectedGroupId) {
        return false;
      }
      if (q.isEmpty) return true;
      final nAr = (it['name_ar']?.toString() ?? '').toLowerCase();
      final nEn = (it['name_en']?.toString() ?? '').toLowerCase();
      final bc = (it['barcode']?.toString() ?? '').toLowerCase();
      final sku = (it['sku']?.toString() ?? '').toLowerCase();
      return nAr.contains(q) ||
          nEn.contains(q) ||
          bc.contains(q) ||
          sku.contains(q);
    }).toList();
  }

  void _addItem(Map<String, dynamic> it) {
    final id = it['id']?.toString() ?? '';
    if (id.isEmpty) return;

    setState(() {
      final idx = _lines.indexWhere((l) => l.itemId == id);
      if (idx >= 0) {
        _lines[idx].qty += 1;
      } else {
        _lines.add(
          _StockDocLine(
            itemId: id,
            nameAr: it['name_ar']?.toString() ?? '',
            nameEn: it['name_en']?.toString() ?? '',
            barcode: (it['barcode']?.toString() ?? '').trim(),
            currentQty: (it['current_qty'] as num?)?.toDouble() ?? 0.0,
            qty: 1,
            unitCost: _readItemCost(it),
            salePrice: (it['sale_price'] as num?)?.toDouble() ?? 0.0,
            expiryDate: it['expiry_date']?.toString() ?? '',
          ),
        );
      }
    });
  }

  void _onBarcodeSubmit(String raw) {
    final code = raw.trim().toLowerCase();
    if (code.isEmpty) return;
    Map<String, dynamic>? exact;
    for (final it in _items) {
      final bc = (it['barcode']?.toString() ?? '').trim().toLowerCase();
      final sku = (it['sku']?.toString() ?? '').trim().toLowerCase();
      if ((bc.isNotEmpty && bc == code) || (sku.isNotEmpty && sku == code)) {
        exact = it;
        break;
      }
    }
    if (exact != null) {
      _addItem(exact);
      _searchCtrl.clear();
      setState(() => _searchText = '');
      _searchFocus.requestFocus();
      return;
    }
    final filtered = _filteredItems;
    if (filtered.length == 1) {
      _addItem(filtered.first);
      _searchCtrl.clear();
      setState(() => _searchText = '');
      _searchFocus.requestFocus();
      return;
    }
    _showMsg(
      _t('لم يُعثر على صنف مطابق للباركود', 'No matching barcode'),
      isError: true,
    );
  }

  Future<void> _editLineDialog(_StockDocLine line) async {
    var qtyStr = _fmtQty(line.qty);
    var costStr = line.unitCost.toStringAsFixed(2);
    var expStr = line.expiryDate;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: _lc.direction,
        child: AlertDialog(
          backgroundColor: const Color(0xFF18222C),
          title: Text(
            _lc.pick(line.nameAr, line.nameEn),
            style: const TextStyle(color: Colors.amberAccent, fontSize: 15),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                initialValue: qtyStr,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                textDirection: TextDirection.ltr,
                style: const TextStyle(color: Colors.white),
                decoration: _inputDeco(_t('الكمية', 'Quantity')),
                onChanged: (v) => qtyStr = v,
              ),
              const SizedBox(height: 10),
              TextFormField(
                initialValue: costStr,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                textDirection: TextDirection.ltr,
                style: const TextStyle(color: Colors.white),
                decoration: _inputDeco(_t('سعر الوحدة / التكلفة', 'Unit Cost')),
                onChanged: (v) => costStr = v,
              ),
              if (_addsStock) ...[
                const SizedBox(height: 10),
                TextFormField(
                  initialValue: expStr,
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(color: Colors.white),
                  decoration: _inputDeco(
                    _t('تاريخ الانتهاء (YYYY-MM-DD)', 'Expiry (YYYY-MM-DD)'),
                  ),
                  onChanged: (v) => expStr = v,
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(
                _t('إلغاء', 'Cancel'),
                style: const TextStyle(color: Colors.white60),
              ),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.amber.shade700,
                foregroundColor: Colors.black,
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(_t('حفظ', 'Apply')),
            ),
          ],
        ),
      ),
    );

    if (ok != true || !mounted) return;
    final parsedQty = double.tryParse(qtyStr.trim());
    final parsedCost = double.tryParse(costStr.trim());
    if (parsedQty == null || parsedQty <= 0) {
      _showMsg(_t('الكمية غير صالحة', 'Invalid quantity'), isError: true);
      return;
    }
    if (parsedCost == null || parsedCost < 0) {
      _showMsg(_t('التكلفة غير صالحة', 'Invalid cost'), isError: true);
      return;
    }
    setState(() {
      line.qty = parsedQty;
      line.unitCost = parsedCost;
      line.expiryDate = expStr.trim();
    });
  }

  InputDecoration _inputDeco(String label) => InputDecoration(
        labelText: label,
        labelStyle: const TextStyle(color: Colors.white60, fontSize: 11.5),
        filled: true,
        fillColor: const Color(0xFF101820),
        isDense: true,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide.none,
        ),
      );

  void _clearDoc() {
    setState(() {
      _lines.clear();
      _discountCtrl.clear();
      _refCtrl.clear();
      _notesCtrl.clear();
      _discountValue = 0.0;
      _paymentMethod = 'cash';
      _selectedPartnerId = null;
    });
  }

  // ===================== الحفظ والطباعة الحرارية والباركود =====================

  Future<void> _printInvoiceThermal(
    String invoiceId, {
    bool forcePreview = false,
  }) async {
    if (_printing) return;
    setState(() => _printing = true);
    try {
      final company = PosPrintBridge.resolveCompanyName(
        widget.activationRecord,
        isArabic: _lc.isArabic,
      );
      await PrinterConfigService.printInvoiceFromDb(
        invoiceId: invoiceId,
        companyName: company,
        isArabic: _lc.isArabic,
        forcePreview: forcePreview,
      );
    } catch (e) {
      _showMsg(
        _t('تم حفظ المستند، لكن تعذرت الطباعة: $e', 'Print failed: $e'),
        isError: true,
      );
    } finally {
      if (mounted) setState(() => _printing = false);
    }
  }

  Future<void> _openBarcodeBatchSheet(List<_StockDocLine> sourceLines) async {
    if (sourceLines.isEmpty) {
      _showMsg(_t('لا توجد أصناف لطباعة ملصقاتها', 'No items for labels'),
          isError: true);
      return;
    }

    final working = sourceLines.map((l) => l.clone()).toList();
    final copiesMap = <String, int>{
      for (final l in working)
        l.itemId: l.qty.round().clamp(1, 500),
    };
    final settings = await PrinterConfigService.loadSettings();
    final company = PosPrintBridge.resolveCompanyName(
      widget.activationRecord,
      isArabic: _lc.isArabic,
    );

    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF141D26),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => Directionality(
        textDirection: _lc.direction,
        child: StatefulBuilder(
          builder: (ctx, setSheetState) {
            final totalLabels = copiesMap.entries
                .where((e) {
                  final ln = working.firstWhere((x) => x.itemId == e.key);
                  return ln.barcode.trim().isNotEmpty;
                })
                .fold<int>(0, (s, e) => s + e.value);

            Future<void> generateBarcodeForLine(_StockDocLine line) async {
              final newCode = PrinterConfigService.generateEan13Barcode();
              final db = await _localDb.database;
              final itemCols = await _getTableColumns(db, 'items');
              if (itemCols.contains('barcode')) {
                final whereParts = <String>['id = ?'];
                final whereArgs = <Object?>[line.itemId];
                if (itemCols.contains('tenant_id')) {
                  whereParts.add('tenant_id = ?');
                  whereArgs.add(_tenantId);
                }
                await db.update(
                  'items',
                  {'barcode': newCode},
                  where: whereParts.join(' AND '),
                  whereArgs: whereArgs,
                );
              }
              line.barcode = newCode;
              setSheetState(() {});
              await _loadData();
            }

            List<BarcodeLabelItem> collectLabels() {
              return working
                  .where((l) =>
                      l.barcode.trim().isNotEmpty &&
                      (copiesMap[l.itemId] ?? 0) > 0)
                  .map(
                    (l) => BarcodeLabelItem(
                      id: l.itemId,
                      name: _lc.pick(l.nameAr, l.nameEn),
                      barcode: l.barcode.trim(),
                      price: l.salePrice > 0 ? l.salePrice : l.unitCost,
                      expiryDate:
                          l.expiryDate.isNotEmpty ? l.expiryDate : null,
                      copies: copiesMap[l.itemId] ?? 1,
                    ),
                  )
                  .toList();
            }

            return DraggableScrollableSheet(
              initialChildSize: 0.72,
              minChildSize: 0.45,
              maxChildSize: 0.92,
              expand: false,
              builder: (_, scrollCtrl) => Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.qr_code_2_rounded,
                            color: Colors.tealAccent),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _t(
                              'طباعة ملصقات الباركود للأصناف المستلمة ($totalLabels)',
                              'Print Labels for Received Items ($totalLabels)',
                            ),
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.bold,
                              fontSize: 14.5,
                            ),
                          ),
                        ),
                        IconButton(
                          onPressed: () => Navigator.pop(ctx),
                          icon: const Icon(Icons.close, color: Colors.white70),
                        ),
                      ],
                    ),
                    Text(
                      '${_t("المقاس الحالي", "Label Size")}: '
                      '${settings.labelWidthMm.toStringAsFixed(0)}×${settings.labelHeightMm.toStringAsFixed(0)} mm  •  '
                      '${_t("الأعمدة", "Cols")}: ${settings.barcodeColumns}  •  '
                      '${settings.barcodeSymbology.toUpperCase()}',
                      style:
                          const TextStyle(color: Colors.white54, fontSize: 12),
                    ),
                    const Divider(color: Colors.white12, height: 18),
                    Expanded(
                      child: ListView.separated(
                        controller: scrollCtrl,
                        itemCount: working.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 6),
                        itemBuilder: (_, idx) {
                          final l = working[idx];
                          final hasBc = l.barcode.trim().isNotEmpty;
                          final c = copiesMap[l.itemId] ?? 1;
                          return Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFF18222C),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        _lc.pick(l.nameAr, l.nameEn),
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontWeight: FontWeight.w600,
                                          fontSize: 13,
                                        ),
                                      ),
                                      Text(
                                        hasBc
                                            ? '${l.barcode}  •  ${_fmtMoney(l.salePrice > 0 ? l.salePrice : l.unitCost)}'
                                            : _t('بدون باركود', 'No barcode'),
                                        style: TextStyle(
                                          color: hasBc
                                              ? Colors.white54
                                              : Colors.orangeAccent,
                                          fontSize: 11.5,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (!hasBc)
                                  TextButton.icon(
                                    onPressed: () => generateBarcodeForLine(l),
                                    icon: const Icon(
                                      Icons.auto_fix_high_rounded,
                                      color: Colors.amberAccent,
                                      size: 16,
                                    ),
                                    label: Text(
                                      _t('توليد', 'Generate'),
                                      style: const TextStyle(
                                        color: Colors.amberAccent,
                                        fontSize: 12,
                                      ),
                                    ),
                                  )
                                else
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      IconButton(
                                        constraints: const BoxConstraints(),
                                        padding: const EdgeInsets.all(6),
                                        onPressed: c > 0
                                            ? () => setSheetState(
                                                () => copiesMap[l.itemId] =
                                                    c - 1)
                                            : null,
                                        icon: const Icon(
                                          Icons.remove_circle_outline,
                                          color: Colors.white70,
                                          size: 20,
                                        ),
                                      ),
                                      SizedBox(
                                        width: 30,
                                        child: Text(
                                          '$c',
                                          textAlign: TextAlign.center,
                                          style: const TextStyle(
                                            color: Colors.tealAccent,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ),
                                      IconButton(
                                        constraints: const BoxConstraints(),
                                        padding: const EdgeInsets.all(6),
                                        onPressed: () => setSheetState(
                                          () => copiesMap[l.itemId] = c + 1,
                                        ),
                                        icon: const Icon(
                                          Icons.add_circle_outline,
                                          color: Colors.amberAccent,
                                          size: 20,
                                        ),
                                      ),
                                    ],
                                  ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      alignment: WrapAlignment.end,
                      children: [
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.cyanAccent,
                            side: const BorderSide(color: Colors.cyanAccent),
                          ),
                          onPressed: totalLabels == 0
                              ? null
                              : () async {
                                  final path = await PrinterConfigService
                                      .saveAndShareBarcodePdf(
                                    items: collectLabels(),
                                    settings: settings,
                                    companyName: company,
                                    isArabic: _lc.isArabic,
                                  );
                                  if (!mounted) return;
                                  _showMsg(_t('تم حفظ PDF:\n$path',
                                      'Saved PDF:\n$path'));
                                },
                          icon: const Icon(Icons.picture_as_pdf_rounded,
                              size: 17),
                          label: Text(_t('حفظ PDF', 'Save PDF')),
                        ),
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.white,
                            side: const BorderSide(color: Colors.white30),
                          ),
                          onPressed: totalLabels == 0
                              ? null
                              : () async {
                                  await PrinterConfigService.printBarcodeLabels(
                                    items: collectLabels(),
                                    settings: settings,
                                    companyName: company,
                                    isArabic: _lc.isArabic,
                                    forcePreview: true,
                                  );
                                },
                          icon: const Icon(Icons.visibility_rounded, size: 17),
                          label: Text(_t('معاينة', 'Preview')),
                        ),
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.teal.shade500,
                            foregroundColor: Colors.black,
                          ),
                          onPressed: totalLabels == 0
                              ? null
                              : () async {
                                  await PrinterConfigService.printBarcodeLabels(
                                    items: collectLabels(),
                                    settings: settings,
                                    companyName: company,
                                    isArabic: _lc.isArabic,
                                  );
                                },
                          icon: const Icon(Icons.print_rounded, size: 18),
                          label: Text(_t('طباعة الآن', 'Print Now')),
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
    );
  }

  Future<void> _saveDocument({
    bool printReceiptAfter = false,
    bool openLabelsAfter = false,
  }) async {
    if (_saving || _printing) return;
    if (_lines.isEmpty) {
      _showMsg(_t('أضف صنفاً واحداً على الأقل', 'Add at least one item'),
          isError: true);
      return;
    }

    if (_isPurchase &&
        _paymentMethod == 'credit' &&
        (_selectedPartnerId == null || _selectedPartnerId!.isEmpty)) {
      _showMsg(
        _t(
          'يرجى اختيار المورد عند الشراء الآجل',
          'Select a supplier for credit purchases',
        ),
        isError: true,
      );
      return;
    }

    final subtotal = _subtotal;
    final discount = _isPurchase
        ? _discountValue.clamp(0.0, subtotal).toDouble()
        : 0.0;
    final netTotal = (subtotal - discount).clamp(0.0, double.infinity).toDouble();
    final payMethod = _isPurchase ? _paymentMethod : 'cash';
    final paidAmount =
        (_isPurchase && _paymentMethod == 'credit') ? 0.0 : netTotal;

    final noteParts = <String>[];
    if (_refCtrl.text.trim().isNotEmpty) {
      noteParts.add('REF:${_refCtrl.text.trim()}');
    }
    if (_notesCtrl.text.trim().isNotEmpty) {
      noteParts.add(_notesCtrl.text.trim());
    }
    final combinedNote = noteParts.join(' | ');

    final invoiceId = _genId(_modePrefix(_mode));
    final nowIso = DateTime.now().toIso8601String();
    final docSnapshot = _lines.map((l) => l.clone()).toList();
    final currentMode = _mode;
    final addsStock = _addsStock;
    final partnerId = _selectedPartnerId;
    final branchId = _selectedBranchId;

    setState(() => _saving = true);

    try {
      final db = await _localDb.database;
      final invCols = await _getTableColumns(db, 'invoices');
      final lineCols = await _getTableColumns(db, 'invoice_items');
      final itemCols = await _getTableColumns(db, 'items');
      final partCols = await _getTableColumns(db, 'partners');

      if (invCols.isEmpty || lineCols.isEmpty) {
        throw Exception(
          _t('جداول الفواتير غير مهيأة محلياً', 'Invoice tables missing'),
        );
      }

      await db.transaction((txn) async {
        final invRow = <String, Object?>{
          'id': invoiceId,
          if (invCols.contains('tenant_id')) 'tenant_id': _tenantId,
          if (invCols.contains('branch_id')) 'branch_id': branchId,
          if (invCols.contains('partner_id')) 'partner_id': partnerId,
          if (invCols.contains('invoice_type')) 'invoice_type': currentMode,
          if (invCols.contains('payment_method')) 'payment_method': payMethod,
          if (invCols.contains('subtotal')) 'subtotal': subtotal,
          if (invCols.contains('discount')) 'discount': discount,
          if (invCols.contains('discount_amount')) 'discount_amount': discount,
          if (invCols.contains('paid_amount')) 'paid_amount': paidAmount,
          if (invCols.contains('total_amount')) 'total_amount': netTotal,
          if (invCols.contains('invoice_date')) 'invoice_date': nowIso,
          if (invCols.contains('notes')) 'notes': combinedNote,
          if (invCols.contains('note')) 'note': combinedNote,
          if (invCols.contains('created_at')) 'created_at': nowIso,
          if (invCols.contains('updated_at')) 'updated_at': nowIso,
          if (invCols.contains('sync_status')) 'sync_status': 'pending',
          if (invCols.contains('is_synced')) 'is_synced': 0,
        };
        await txn.insert(
          'invoices',
          invRow,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );

        for (final line in docSnapshot) {
          final lineRow = <String, Object?>{
            if (lineCols.contains('id')) 'id': _genId('LN'),
            if (lineCols.contains('tenant_id')) 'tenant_id': _tenantId,
            if (lineCols.contains('invoice_id')) 'invoice_id': invoiceId,
            if (lineCols.contains('item_id')) 'item_id': line.itemId,
            if (lineCols.contains('qty')) 'qty': line.qty,
            if (lineCols.contains('unit_price')) 'unit_price': line.unitCost,
            if (lineCols.contains('line_total')) 'line_total': line.lineTotal,
            if (lineCols.contains('created_at')) 'created_at': nowIso,
            if (lineCols.contains('sync_status')) 'sync_status': 'pending',
            if (lineCols.contains('is_synced')) 'is_synced': 0,
          };
          await txn.insert(
            'invoice_items',
            lineRow,
            conflictAlgorithm: ConflictAlgorithm.replace,
          );

          // تعديل المخزون (+ للتوريد/المشتريات، - للصرف)
          final whereParts = <String>['id = ?'];
          final whereArgs = <Object?>[line.itemId];
          if (itemCols.contains('tenant_id')) {
            whereParts.add('tenant_id = ?');
            whereArgs.add(_tenantId);
          }

          if (itemCols.contains('current_qty')) {
            final op = addsStock ? '+' : '-';
            await txn.rawUpdate(
              'UPDATE items SET current_qty = COALESCE(current_qty, 0) $op ? '
              'WHERE ${whereParts.join(" AND ")}',
              [line.qty, ...whereArgs],
            );
          }

          // تحديث سعر التكلفة أو تاريخ الانتهاء عند الشراء / التوريد
          if (addsStock) {
            final itemUpdates = <String, Object?>{};
            if (_updateItemCost && currentMode == 'purchase') {
              if (itemCols.contains('cost_price')) {
                itemUpdates['cost_price'] = line.unitCost;
              } else if (itemCols.contains('purchase_price')) {
                itemUpdates['purchase_price'] = line.unitCost;
              }
            }
            if (line.expiryDate.trim().isNotEmpty &&
                itemCols.contains('expiry_date')) {
              itemUpdates['expiry_date'] = line.expiryDate.trim();
            }
            if (itemUpdates.isNotEmpty) {
              await txn.update(
                'items',
                itemUpdates,
                where: whereParts.join(' AND '),
                whereArgs: whereArgs,
              );
            }
          }
        }

        // تحديث رصيد المورد عند الشراء الآجل
        if (currentMode == 'purchase' &&
            payMethod == 'credit' &&
            partnerId != null &&
            partnerId.isNotEmpty) {
          final balCol = partCols.contains('balance')
              ? 'balance'
              : (partCols.contains('current_balance')
                  ? 'current_balance'
                  : null);
          if (balCol != null) {
            final whereParts = <String>['id = ?'];
            final whereArgs = <Object?>[partnerId];
            if (partCols.contains('tenant_id')) {
              whereParts.add('tenant_id = ?');
              whereArgs.add(_tenantId);
            }
            await txn.rawUpdate(
              'UPDATE partners SET $balCol = COALESCE($balCol, 0) + ? '
              'WHERE ${whereParts.join(" AND ")}',
              [netTotal, ...whereArgs],
            );
          }
        }
      });

      _lastSavedInvoiceId = invoiceId;
      _lastSavedLines = docSnapshot;
      _lastSavedMode = currentMode;
      _clearDoc();
      await _loadData();

      if (!mounted) return;
      setState(() => _saving = false);

      final shortId =
          invoiceId.length > 8 ? invoiceId.substring(0, 8) : invoiceId;
      if (printReceiptAfter) {
        await _printInvoiceThermal(invoiceId);
      }

      if (!mounted) return;
      if (openLabelsAfter && addsStock) {
        await _openBarcodeBatchSheet(docSnapshot);
        return;
      }

      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              _t(
                'تم حفظ ${_modeTitle(currentMode)} #$shortId بنجاح',
                'Saved ${_modeTitle(currentMode)} #$shortId',
              ),
              textDirection: _lc.direction,
            ),
            backgroundColor: Colors.teal.shade700,
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 5),
            action: addsStock
                ? SnackBarAction(
                    label: _t('ملصقات باركود', 'Print Labels'),
                    textColor: Colors.amberAccent,
                    onPressed: () => _openBarcodeBatchSheet(docSnapshot),
                  )
                : SnackBarAction(
                    label: _t('طباعة السند', 'Print'),
                    textColor: Colors.amberAccent,
                    onPressed: () => _printInvoiceThermal(invoiceId),
                  ),
          ),
        );
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      _showMsg(_t('تعذر الحفظ: $e', 'Save failed: $e'), isError: true);
    }
  }

  void _showMsg(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(msg, textDirection: _lc.direction),
          backgroundColor:
              isError ? Colors.red.shade700 : Colors.teal.shade700,
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  // ===================== بناء الواجهة =====================

  Widget _buildItemsPanel() {
    final filtered = _filteredItems;
    return Column(
      children: [
        // شريط البحث ومبدّل نوع المستند
        Container(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
          color: const Color(0xFF141D26),
          child: Column(
            children: [
              Row(
                children: [
                  for (final m in [
                    ('purchase', _t('مشتريات', 'Purchase'), Colors.cyanAccent),
                    ('stock_in', _t('توريد +', 'Stock In'), Colors.tealAccent),
                    (
                      'stock_out',
                      _t('صرف -', 'Stock Out'),
                      Colors.orangeAccent
                    ),
                  ])
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 3),
                        child: ChoiceChip(
                          label: SizedBox(
                            width: double.infinity,
                            child: Text(
                              m.$2,
                              textAlign: TextAlign.center,
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                          selected: _mode == m.$1,
                          selectedColor: m.$3.withValues(alpha: 0.25),
                          side: BorderSide(
                            color: _mode == m.$1 ? m.$3 : Colors.white12,
                          ),
                          onSelected: (_) => setState(() => _mode = m.$1),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _searchCtrl,
                      focusNode: _searchFocus,
                      onChanged: (v) => setState(() => _searchText = v),
                      onSubmitted: _onBarcodeSubmit,
                      style:
                          const TextStyle(color: Colors.white, fontSize: 13.5),
                      decoration: InputDecoration(
                        hintText: _t(
                          'ابحث بالاسم أو امسح الباركود + Enter...',
                          'Search item or scan barcode...',
                        ),
                        hintStyle: const TextStyle(
                            color: Colors.white54, fontSize: 12),
                        prefixIcon: const Icon(
                          Icons.qr_code_scanner_rounded,
                          color: Colors.cyanAccent,
                          size: 20,
                        ),
                        filled: true,
                        fillColor: const Color(0xFF101820),
                        isDense: true,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  IconButton(
                    tooltip: _t('تحديث', 'Refresh'),
                    onPressed: _loadData,
                    icon: const Icon(Icons.refresh, color: Colors.cyanAccent),
                  ),
                ],
              ),
            ],
          ),
        ),

        if (_groups.isNotEmpty)
          Container(
            height: 42,
            color: const Color(0xFF141D26),
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              children: [
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 6),
                  child: ChoiceChip(
                    label: Text(_t('الكل', 'All')),
                    selected: _selectedGroupId == _allGroups,
                    selectedColor: Colors.amber.shade700,
                    onSelected: (_) =>
                        setState(() => _selectedGroupId = _allGroups),
                  ),
                ),
                ..._groups.map((g) {
                  final id = g['id']?.toString() ?? '';
                  return Padding(
                    padding: const EdgeInsetsDirectional.only(end: 6),
                    child: ChoiceChip(
                      label: Text(_lc.pick(
                          g['name_ar'] as String?, g['name_en'] as String?)),
                      selected: _selectedGroupId == id,
                      selectedColor: Colors.amber.shade700,
                      onSelected: (_) => setState(() => _selectedGroupId = id),
                    ),
                  );
                }),
              ],
            ),
          ),

        Expanded(
          child: filtered.isEmpty
              ? Center(
                  child: Text(
                    _t('لا توجد أصناف مطابقة', 'No items found'),
                    style: const TextStyle(color: Colors.white54),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(10),
                  itemCount: filtered.length,
                  itemBuilder: (_, idx) {
                    final it = filtered[idx];
                    final id = it['id']?.toString() ?? '';
                    final qty = (it['current_qty'] as num?)?.toDouble() ?? 0.0;
                    final cost = _readItemCost(it);
                    final bc = (it['barcode']?.toString() ?? '').trim();
                    final addedLine =
                        _lines.where((l) => l.itemId == id).firstOrNull;

                    return Card(
                      color: addedLine != null
                          ? const Color(0xFF1C2E39)
                          : const Color(0xFF18222C),
                      margin: const EdgeInsets.only(bottom: 6),
                      child: ListTile(
                        onTap: () => _addItem(it),
                        title: Text(
                          _lc.pick(it['name_ar'] as String?,
                              it['name_en'] as String?),
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: 13.5,
                          ),
                        ),
                        subtitle: Text(
                          '${bc.isEmpty ? _t("بدون باركود", "No barcode") : bc}'
                          '  •  ${_t("المتاح", "Stock")}: ${_fmtQty(qty)}'
                          '  •  ${_t("التكلفة", "Cost")}: ${_fmtMoney(cost)}',
                          style: const TextStyle(
                              color: Colors.white54, fontSize: 11.5),
                        ),
                        trailing: addedLine != null
                            ? Chip(
                                backgroundColor: Colors.tealAccent,
                                label: Text(
                                  '${_fmtQty(addedLine.qty)}',
                                  style: const TextStyle(
                                    color: Colors.black,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              )
                            : const Icon(
                                Icons.add_circle_outline_rounded,
                                color: Colors.amberAccent,
                              ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildDocPanel() {
    final validBranchId =
        _branches.any((b) => b['id']?.toString() == _selectedBranchId)
            ? _selectedBranchId
            : null;
    final validSupplierId =
        _suppliers.any((s) => s['id']?.toString() == _selectedPartnerId)
            ? _selectedPartnerId
            : null;
    final busy = _saving || _printing;

    return Container(
      color: const Color(0xFF141D26),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              children: [
                Row(
                  children: [
                    Icon(
                      _isStockOut
                          ? Icons.outbox_rounded
                          : Icons.move_to_inbox_rounded,
                      color:
                          _isStockOut ? Colors.orangeAccent : Colors.cyanAccent,
                      size: 19,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '${_modeTitle(_mode)} (${_fmtQty(_totalQty)})',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      tooltip: _t('تفريغ القائمة', 'Clear'),
                      onPressed: _lines.isEmpty ? null : _clearDoc,
                      icon: const Icon(
                        Icons.delete_sweep_rounded,
                        color: Colors.redAccent,
                        size: 20,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    if (_branches.isNotEmpty) ...[
                      Expanded(
                        child: DropdownButtonFormField<String?>(
                          value: validBranchId,
                          isExpanded: true,
                          dropdownColor: const Color(0xFF18222C),
                          style: const TextStyle(
                              color: Colors.white, fontSize: 12),
                          decoration: _inputDeco(_t('الفرع / المخزن', 'Branch')),
                          items: _branches
                              .map(
                                (b) => DropdownMenuItem<String?>(
                                  value: b['id']?.toString(),
                                  child: Text(
                                    _lc.pick(b['name_ar'] as String?,
                                        b['name_en'] as String?),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              )
                              .toList(),
                          onChanged: (v) =>
                              setState(() => _selectedBranchId = v),
                        ),
                      ),
                      const SizedBox(width: 6),
                    ],
                    if (_isPurchase || _isStockIn)
                      Expanded(
                        child: DropdownButtonFormField<String?>(
                          value: validSupplierId,
                          isExpanded: true,
                          dropdownColor: const Color(0xFF18222C),
                          style: const TextStyle(
                              color: Colors.white, fontSize: 12),
                          decoration: _inputDeco(
                            _isPurchase && _paymentMethod == 'credit'
                                ? _t('المورد *', 'Supplier *')
                                : _t('المورد (اختياري)', 'Supplier'),
                          ),
                          items: [
                            DropdownMenuItem<String?>(
                              value: null,
                              child: Text(_t('بدون مورد محدد', 'No supplier')),
                            ),
                            ..._suppliers.map(
                              (s) => DropdownMenuItem<String?>(
                                value: s['id']?.toString(),
                                child: Text(
                                  _lc.pick(s['name_ar'] as String?,
                                      s['name_en'] as String?),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                          ],
                          onChanged: (v) =>
                              setState(() => _selectedPartnerId = v),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          const Divider(color: Colors.white12, height: 1),
          Expanded(
            child: _lines.isEmpty
                ? Center(
                    child: Text(
                      _t('اختر الأصناف أو امسح الباركود لإضافتها للمستند',
                          'Select items or scan barcodes'),
                      style:
                          const TextStyle(color: Colors.white38, fontSize: 12.5),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(8),
                    itemCount: _lines.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 6),
                    itemBuilder: (_, idx) {
                      final line = _lines[idx];
                      return Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFF18222C),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: InkWell(
                                onTap: () => _editLineDialog(line),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      _lc.pick(line.nameAr, line.nameEn),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontWeight: FontWeight.w600,
                                        fontSize: 12.5,
                                      ),
                                    ),
                                    Text(
                                      '${_fmtQty(line.qty)} × ${_fmtMoney(line.unitCost)}'
                                      '${line.expiryDate.isNotEmpty ? " • EXP:${line.expiryDate}" : ""}',
                                      style: const TextStyle(
                                        color: Colors.white54,
                                        fontSize: 11,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            IconButton(
                              constraints: const BoxConstraints(),
                              padding: const EdgeInsets.all(4),
                              onPressed: () {
                                setState(() {
                                  if (line.qty <= 1) {
                                    _lines.removeAt(idx);
                                  } else {
                                    line.qty -= 1;
                                  }
                                });
                              },
                              icon: const Icon(
                                Icons.remove_circle_outline,
                                color: Colors.white70,
                                size: 19,
                              ),
                            ),
                            SizedBox(
                              width: 26,
                              child: Text(
                                _fmtQty(line.qty),
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: Colors.tealAccent,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                            IconButton(
                              constraints: const BoxConstraints(),
                              padding: const EdgeInsets.all(4),
                              onPressed: () => setState(() => line.qty += 1),
                              icon: const Icon(
                                Icons.add_circle_outline,
                                color: Colors.amberAccent,
                                size: 19,
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: const BoxDecoration(
              color: Color(0xFF18222C),
              border: Border(top: BorderSide(color: Colors.white12)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_isPurchase) ...[
                  Row(
                    children: [
                      for (final pm in [
                        ('cash', _t('كاش', 'Cash'), Colors.tealAccent),
                        ('credit', _t('آجل', 'Credit'), Colors.orangeAccent),
                        ('visa', _t('فيزا', 'Visa'), Colors.lightBlueAccent),
                        (
                          'mastercard',
                          _t('ماستر', 'Master'),
                          Colors.amberAccent
                        ),
                      ])
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 2),
                            child: ChoiceChip(
                              label: Text(
                                pm.$2,
                                style: const TextStyle(fontSize: 11),
                              ),
                              selected: _paymentMethod == pm.$1,
                              selectedColor: pm.$3.withValues(alpha: 0.25),
                              side: BorderSide(
                                color: _paymentMethod == pm.$1
                                    ? pm.$3
                                    : Colors.white12,
                              ),
                              onSelected: (_) =>
                                  setState(() => _paymentMethod = pm.$1),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _discountCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          textDirection: TextDirection.ltr,
                          onChanged: (v) => setState(() =>
                              _discountValue = double.tryParse(v.trim()) ?? 0),
                          style: const TextStyle(
                              color: Colors.white, fontSize: 12.5),
                          decoration: _inputDeco(_t('خصم المورد', 'Discount')),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: TextField(
                          controller: _refCtrl,
                          textDirection: TextDirection.ltr,
                          style: const TextStyle(
                              color: Colors.white, fontSize: 12.5),
                          decoration:
                              _inputDeco(_t('رقم فاتورة المورد', 'Ref #')),
                        ),
                      ),
                    ],
                  ),
                  CheckboxListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    activeColor: Colors.tealAccent,
                    title: Text(
                      _t('تحديث سعر التكلفة في بطاقة الصنف',
                          'Update item cost price on save'),
                      style: const TextStyle(color: Colors.white70, fontSize: 12),
                    ),
                    value: _updateItemCost,
                    onChanged: (v) =>
                        setState(() => _updateItemCost = v ?? true),
                  ),
                ] else ...[
                  TextField(
                    controller: _refCtrl,
                    textDirection: TextDirection.ltr,
                    style: const TextStyle(color: Colors.white, fontSize: 12.5),
                    decoration: _inputDeco(_t('رقم مرجعي (اختياري)', 'Ref #')),
                  ),
                  const SizedBox(height: 6),
                ],
                TextField(
                  controller: _notesCtrl,
                  style: const TextStyle(color: Colors.white, fontSize: 12),
                  decoration: _inputDeco(_t('ملاحظات...', 'Notes...')),
                ),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      _t('الإجمالي الصافي', 'Net Total'),
                      style: const TextStyle(
                        color: Colors.white70,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Text(
                      _fmtMoney(_netTotal),
                      style: const TextStyle(
                        color: Colors.amberAccent,
                        fontWeight: FontWeight.bold,
                        fontSize: 18,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.amber.shade700,
                        foregroundColor: Colors.black,
                      ),
                      onPressed: busy || _lines.isEmpty
                          ? null
                          : () => _saveDocument(),
                      icon: const Icon(Icons.save_rounded, size: 17),
                      label: Text(_t('حفظ', 'Save')),
                    ),
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.teal.shade500,
                        foregroundColor: Colors.black,
                      ),
                      onPressed: busy || _lines.isEmpty
                          ? null
                          : () => _saveDocument(printReceiptAfter: true),
                      icon: const Icon(Icons.print_rounded, size: 17),
                      label: Text(_t('حفظ وطباعة', 'Save & Print')),
                    ),
                    if (_addsStock)
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.cyanAccent,
                          side: const BorderSide(color: Colors.cyanAccent),
                        ),
                        onPressed: busy || _lines.isEmpty
                            ? null
                            : () => _saveDocument(openLabelsAfter: true),
                        icon: const Icon(Icons.qr_code_2_rounded, size: 17),
                        label: Text(_t('حفظ + باركود', 'Save + Labels')),
                      ),
                  ],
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
    return ValueListenableBuilder<Locale>(
      valueListenable: _lc.locale,
      builder: (context, _, __) {
        final isWide = MediaQuery.of(context).size.width >= _wideBreakpoint;
        return Directionality(
          textDirection: _lc.direction,
          child: Scaffold(
            backgroundColor: const Color(0xFF101820),
            appBar: AppBar(
              backgroundColor: const Color(0xFF18222C),
              elevation: 0,
              title: Text(
                _modeTitle(_mode),
                style: const TextStyle(fontSize: 15.5),
              ),
              actions: [
                if (_lastSavedLines.isNotEmpty &&
                    (_lastSavedMode == 'purchase' ||
                        _lastSavedMode == 'stock_in'))
                  IconButton(
                    tooltip: _t(
                      'طباعة باركود آخر مستند وارد',
                      'Print Labels for Last Receipt',
                    ),
                    onPressed: () => _openBarcodeBatchSheet(_lastSavedLines),
                    icon: const Icon(
                      Icons.qr_code_2_rounded,
                      color: Colors.tealAccent,
                    ),
                  ),
                if (_lastSavedInvoiceId != null)
                  IconButton(
                    tooltip: _t('طباعة آخر سند', 'Reprint Last Document'),
                    onPressed: _printing
                        ? null
                        : () => _printInvoiceThermal(_lastSavedInvoiceId!),
                    icon: const Icon(
                      Icons.receipt_long_rounded,
                      color: Colors.amberAccent,
                    ),
                  ),
                IconButton(
                  tooltip: _t('إعدادات الطابعات', 'Printer Settings'),
                  onPressed: () async {
                    await Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => PrinterSettingsScreen(
                          activationRecord: widget.activationRecord,
                          staffSession: widget.staffSession,
                          syncEngine: widget.syncEngine,
                        ),
                      ),
                    );
                    await _loadSettings();
                  },
                  icon: const Icon(Icons.settings_rounded,
                      color: Colors.white70),
                ),
              ],
            ),
            body: _loading
                ? const Center(
                    child: CircularProgressIndicator(color: Colors.amber),
                  )
                : isWide
                    ? Row(
                        children: [
                          Expanded(child: _buildItemsPanel()),
                          Container(width: 1, color: Colors.white12),
                          SizedBox(width: 420, child: _buildDocPanel()),
                        ],
                      )
                    : Column(
                        children: [
                          Container(
                            color: const Color(0xFF141D26),
                            child: Row(
                              children: [
                                Expanded(
                                  child: InkWell(
                                    onTap: () =>
                                        setState(() => _mobileTab = 0),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                          vertical: 10),
                                      decoration: BoxDecoration(
                                        border: Border(
                                          bottom: BorderSide(
                                            color: _mobileTab == 0
                                                ? Colors.amberAccent
                                                : Colors.transparent,
                                            width: 2.5,
                                          ),
                                        ),
                                      ),
                                      child: Text(
                                        _t('الأصناف', 'Items'),
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          color: _mobileTab == 0
                                              ? Colors.amberAccent
                                              : Colors.white60,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                Expanded(
                                  child: InkWell(
                                    onTap: () =>
                                        setState(() => _mobileTab = 1),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                          vertical: 10),
                                      decoration: BoxDecoration(
                                        border: Border(
                                          bottom: BorderSide(
                                            color: _mobileTab == 1
                                                ? Colors.tealAccent
                                                : Colors.transparent,
                                            width: 2.5,
                                          ),
                                        ),
                                      ),
                                      child: Text(
                                        '${_t("البنود", "Lines")} (${_fmtQty(_totalQty)})',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          color: _mobileTab == 1
                                              ? Colors.tealAccent
                                              : Colors.white60,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Expanded(
                            child: _mobileTab == 0
                                ? _buildItemsPanel()
                                : _buildDocPanel(),
                          ),
                        ],
                      ),
          ),
        );
      },
    );
  }
}
