import 'dart:math';
import 'package:flutter/material.dart';
import 'package:sqflite/sqflite.dart';
import '../../core/i18n/app_localizations.dart';
import '../../core/local_db/local_database.dart';
import '../../core/sync_engine/sync_engine.dart';
import '../permissions/staff_permissions_screen.dart';
import '../settings/printer_config_service.dart';
import '../settings/printer_settings_screen.dart';
import 'pos_print_bridge.dart';

class _CartLine {
  final String itemId;
  final String nameAr;
  final String nameEn;
  final String barcode;
  final double stockQty;
  double qty;
  double unitPrice;

  _CartLine({
    required this.itemId,
    required this.nameAr,
    required this.nameEn,
    required this.barcode,
    required this.stockQty,
    required this.qty,
    required this.unitPrice,
  });

  double get lineTotal => qty * unitPrice;

  _CartLine clone() => _CartLine(
        itemId: itemId,
        nameAr: nameAr,
        nameEn: nameEn,
        barcode: barcode,
        stockQty: stockQty,
        qty: qty,
        unitPrice: unitPrice,
      );
}

class _ParkedCart {
  final String id;
  final DateTime parkedAt;
  final List<_CartLine> lines;
  final String? partnerId;
  final String? branchId;
  final String paymentMethod;
  final String discountText;
  final String notesText;

  const _ParkedCart({
    required this.id,
    required this.parkedAt,
    required this.lines,
    this.partnerId,
    this.branchId,
    required this.paymentMethod,
    required this.discountText,
    required this.notesText,
  });

  double get total => lines.fold<double>(0.0, (sum, l) => sum + l.lineTotal);
}

class PosScreen extends StatefulWidget {
  final Map<String, dynamic> activationRecord;
  final StaffSession staffSession;
  final SyncEngine syncEngine;
  final Future<void> Function(String invoiceId, Map<String, dynamic> summary)?
      onPrintReceipt;

  const PosScreen({
    super.key,
    required this.activationRecord,
    required this.staffSession,
    required this.syncEngine,
    this.onPrintReceipt,
  });

  @override
  State<PosScreen> createState() => _PosScreenState();
}

class _PosScreenState extends State<PosScreen> {
  static const String _allGroups = '__all__';
  static const double _wideBreakpoint = 900;

  final _localDb = LocalDatabase.instance;
  final _lc = LocaleController.instance;
  final _rng = Random();

  final _searchCtrl = TextEditingController();
  final _searchFocus = FocusNode();
  final _discountCtrl = TextEditingController();
  final _paidCtrl = TextEditingController();
  final _cardRefCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();

  PrinterSettings _printerSettings = const PrinterSettings();
  String? _lastSavedInvoiceId;
  Map<String, dynamic> _lastSavedSummary = const {};

  bool _loading = true;
  bool _saving = false;
  bool _isPrinting = false;

  List> _groups = [];
  List> _items = [];
  List> _customers = [];
  List> _branches = [];

  final List<_CartLine> _cart = [];
  final List<_ParkedCart> _parkedCarts = [];

  String _selectedGroupId = _allGroups;
  String _searchText = '';
  String? _selectedBranchId;
  String? _selectedPartnerId;
  String _paymentMethod = 'cash'; // cash | credit | visa | mastercard
  double _discountValue = 0.0;
  double? _paidAmountInput;
  int _mobileTab = 0; // 0 = الأصناف | 1 = السلة

  String get _tenantId => widget.activationRecord['id']?.toString() ?? '';
  String get _currency => _printerSettings.receiptCurrency.trim();
  String _t(String ar, String en) => _lc.isArabic ? ar : en;

  @override
  void initState() {
    super.initState();
    _loadPrinterSettings();
    _loadCatalog();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _searchFocus.dispose();
    _discountCtrl.dispose();
    _paidCtrl.dispose();
    _cardRefCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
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

  String _generateUniqueId(String prefix) {
    final ts = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    final rand = _rng.nextInt(0xFFFFF).toRadixString(36).padLeft(4, '0');
    return '${prefix}_${ts}_$rand';
  }

  String _fmtMoney(double value) {
    final s = value.toStringAsFixed(2);
    return _currency.isEmpty ? s : '$s $_currency';
  }

  String _fmtQty(double qty) => qty.toStringAsFixed(qty % 1 == 0 ? 0 : 2);

  double get _subtotal =>
      _cart.fold<double>(0.0, (sum, line) => sum + line.lineTotal);

  double get _netTotal =>
      (_subtotal - _discountValue).clamp(0.0, double.infinity).toDouble();

  double get _cartItemsCount =>
      _cart.fold<double>(0.0, (sum, line) => sum + line.qty);

  double get _cashChange {
    final paid = _paidAmountInput ?? _netTotal;
    return paid - _netTotal;
  }

  // ===================== تحميل البيانات والإعدادات =====================

  Future<void> _loadPrinterSettings() async {
    final loaded = await PrinterConfigService.loadSettings();
    if (!mounted) return;
    setState(() => _printerSettings = loaded);
  }

  Future<void> _loadCatalog() async {
    if (!mounted) return;
    setState(() => _loading = true);

    try {
      final db = await _localDb.database;

      // المجموعات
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

      // الأصناف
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

      // العملاء
      List> customers = [];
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
          clauses.add("LOWER($typeCol) IN ('customer', 'both')");
        }
        customers = List>.from(
          await db.query(
            'partners',
            where: clauses.isEmpty ? null : clauses.join(' AND '),
            whereArgs: args.isEmpty ? null : args,
            orderBy: partCols.contains('name_ar') ? 'name_ar ASC' : null,
          ),
        );
      }

      // الفروع
      List> branches = [];
      final branchCols = await _getTableColumns(db, 'branches');
      if (branchCols.isNotEmpty) {
        final hasTenant = branchCols.contains('tenant_id');
        branches = List>.from(
          await db.query(
            'branches',
            where: hasTenant ? 'tenant_id = ?' : null,
            whereArgs: hasTenant ? [_tenantId] : null,
            orderBy: branchCols.contains('name_ar') ? 'name_ar ASC' : null,
          ),
        );
      }

      if (!mounted) return;
      setState(() {
        _groups = groups;
        _items = items;
        _customers = customers;
        _branches = branches;
        if (_selectedBranchId == null && branches.isNotEmpty) {
          _selectedBranchId = branches.first['id']?.toString();
        } else if (_selectedBranchId != null &&
            !branches.any((b) => b['id']?.toString() == _selectedBranchId)) {
          _selectedBranchId =
              branches.isNotEmpty ? branches.first['id']?.toString() : null;
        }
        if (_selectedPartnerId != null &&
            !customers.any((c) => c['id']?.toString() == _selectedPartnerId)) {
          _selectedPartnerId = null;
        }
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      _showMsg(
        _t('خطأ في تحميل بيانات نقطة البيع: $e', 'Failed to load POS data: $e'),
        isError: true,
      );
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

  // ===================== التحكم بالطباعة التلقائية =====================

  Future<void> _toggleAutoPrint() async {
    final updated = await PosPrintBridge.toggleAutoPrint(_printerSettings);
    if (!mounted) return;
    setState(() => _printerSettings = updated);

    _showMsg(
      updated.autoPrintReceipt
          ? _t(
              'تم تفعيل الطباعة التلقائية (${updated.receiptPaperMm}mm)',
              'Auto-print enabled (${updated.receiptPaperMm}mm)',
            )
          : _t('تم إيقاف الطباعة التلقائية', 'Auto-print disabled'),
      color: updated.autoPrintReceipt
          ? Colors.teal.shade700
          : Colors.blueGrey.shade700,
      seconds: 2,
    );
  }

  Future<void> _reprintLastInvoice({bool forcePreview = false}) async {
    if (_isPrinting) return;
    final targetId = _lastSavedInvoiceId ??
        await PosPrintBridge.getLatestSaleInvoiceId(_tenantId);

    if (targetId == null || targetId.isEmpty) {
      _showMsg(
        _t(
          'لا توجد فاتورة بيع سابقة للطباعة',
          'No previous sale invoice found',
        ),
        isError: true,
      );
      return;
    }

    setState(() => _isPrinting = true);
    final outcome = await PosPrintBridge.dispatchFromPos(
      invoiceId: targetId,
      summary: _lastSavedSummary,
      activationRecord: widget.activationRecord,
      mode: forcePreview ? PosPrintMode.preview : PosPrintMode.print,
      onPrintReceipt: widget.onPrintReceipt,
      isArabicOverride: _lc.isArabic,
    );
    if (!mounted) return;
    setState(() => _isPrinting = false);

    PosPrintBridge.showOutcomeSnackBar(
      context: context,
      outcome: outcome,
      invoiceId: targetId,
      summary: _lastSavedSummary,
      activationRecord: widget.activationRecord,
      onPrintReceipt: widget.onPrintReceipt,
      isArabicOverride: _lc.isArabic,
    );
  }

  Future<void> _openPrinterSettings() async {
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
    await _loadPrinterSettings();
  }

  // ===================== عمليات السلة والباركود =====================

  void _addItemToCart(Map<String, dynamic> item) {
    final id = item['id']?.toString() ?? '';
    if (id.isEmpty) return;

    final stock = (item['current_qty'] as num?)?.toDouble() ?? 0.0;
    final price = (item['sale_price'] as num?)?.toDouble() ?? 0.0;

    setState(() {
      final idx = _cart.indexWhere((line) => line.itemId == id);
      if (idx >= 0) {
        _cart[idx].qty += 1;
      } else {
        _cart.add(
          _CartLine(
            itemId: id,
            nameAr: item['name_ar']?.toString() ?? '',
            nameEn: item['name_en']?.toString() ?? '',
            barcode: item['barcode']?.toString() ?? '',
            stockQty: stock,
            qty: 1,
            unitPrice: price,
          ),
        );
      }
    });
  }

  void _handleBarcodeSubmit(String raw) {
    final code = raw.trim();
    if (code.isEmpty) return;

    final lower = code.toLowerCase();
    Map<String, dynamic>? exactMatch;
    for (final it in _items) {
      final bc = (it['barcode']?.toString() ?? '').trim().toLowerCase();
      final sku = (it['sku']?.toString() ?? '').trim().toLowerCase();
      if ((bc.isNotEmpty && bc == lower) || (sku.isNotEmpty && sku == lower)) {
        exactMatch = it;
        break;
      }
    }

    if (exactMatch != null) {
      _addItemToCart(exactMatch);
      _searchCtrl.clear();
      setState(() => _searchText = '');
      _searchFocus.requestFocus();
      final name = _lc.pick(
        exactMatch['name_ar'] as String?,
        exactMatch['name_en'] as String?,
      );
      _showMsg(_t('أُضيف إلى السلة: $name', 'Added: $name'), seconds: 1);
      return;
    }

    final filtered = _filteredItems;
    if (filtered.length == 1) {
      _addItemToCart(filtered.first);
      _searchCtrl.clear();
      setState(() => _searchText = '');
      _searchFocus.requestFocus();
      return;
    }

    _showMsg(
      _t('لم يُعثر على صنف بهذا الباركود: $code', 'No item matched: $code'),
      isError: true,
      seconds: 2,
    );
    _searchFocus.requestFocus();
  }

  Future<void> _editCartLineDialog(_CartLine line) async {
    var qtyStr = _fmtQty(line.qty);
    var priceStr = line.unitPrice.toStringAsFixed(2);

    final saved = await showDialog<bool>(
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
                decoration: InputDecoration(
                  labelText: _t('الكمية', 'Quantity'),
                  labelStyle: const TextStyle(color: Colors.white60),
                  filled: true,
                  fillColor: const Color(0xFF101820),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide.none,
                  ),
                ),
                onChanged: (v) => qtyStr = v,
              ),
              const SizedBox(height: 10),
              TextFormField(
                initialValue: priceStr,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                textDirection: TextDirection.ltr,
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  labelText: _t('سعر الوحدة', 'Unit Price'),
                  labelStyle: const TextStyle(color: Colors.white60),
                  filled: true,
                  fillColor: const Color(0xFF101820),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide.none,
                  ),
                ),
                onChanged: (v) => priceStr = v,
              ),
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
              child: Text(_t('تحديث', 'Apply')),
            ),
          ],
        ),
      ),
    );

    if (saved != true || !mounted) return;
    final parsedQty = double.tryParse(qtyStr.trim());
    final parsedPrice = double.tryParse(priceStr.trim());
    if (parsedQty == null || parsedQty <= 0) {
      _showMsg(_t('الكمية غير صالحة', 'Invalid quantity'), isError: true);
      return;
    }
    if (parsedPrice == null || parsedPrice < 0) {
      _showMsg(_t('السعر غير صالح', 'Invalid price'), isError: true);
      return;
    }

    setState(() {
      line.qty = parsedQty;
      line.unitPrice = parsedPrice;
    });
  }

  void _clearCart() {
    setState(() {
      _cart.clear();
      _discountCtrl.clear();
      _paidCtrl.clear();
      _cardRefCtrl.clear();
      _notesCtrl.clear();
      _discountValue = 0.0;
      _paidAmountInput = null;
      _paymentMethod = 'cash';
      _selectedPartnerId = null;
    });
  }

  // ===================== تعليق واسترجاع الفواتير =====================

  void _parkCurrentCart() {
    if (_cart.isEmpty) {
      _showMsg(_t('السلة فارغة', 'Cart is empty'), isError: true);
      return;
    }

    setState(() {
      _parkedCarts.insert(
        0,
        _ParkedCart(
          id: _generateUniqueId('hold'),
          parkedAt: DateTime.now(),
          lines: _cart.map((l) => l.clone()).toList(),
          partnerId: _selectedPartnerId,
          branchId: _selectedBranchId,
          paymentMethod: _paymentMethod,
          discountText: _discountCtrl.text,
          notesText: _notesCtrl.text,
        ),
      );
    });
    _clearCart();
    _showMsg(
      _t('تم تعليق الفاتورة بنجاح', 'Invoice parked'),
      color: Colors.cyan.shade800,
    );
  }

  Future<void> _showParkedCartsDialog() async {
    if (_parkedCarts.isEmpty) {
      _showMsg(_t('لا توجد فواتير معلّقة حالياً', 'No parked invoices'));
      return;
    }

    await showDialog<void>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: _lc.direction,
        child: StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            backgroundColor: const Color(0xFF18222C),
            title: Text(
              '${_t("الفواتير المعلّقة", "Parked Invoices")} (${_parkedCarts.length})',
              style: const TextStyle(color: Colors.cyanAccent, fontSize: 15.5),
            ),
            content: SizedBox(
              width: 400,
              child: _parkedCarts.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        _t('لا توجد فواتير معلّقة', 'No parked invoices'),
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.white54),
                      ),
                    )
                  : ListView.separated(
                      shrinkWrap: true,
                      itemCount: _parkedCarts.length,
                      separatorBuilder: (_, __) =>
                          const Divider(color: Colors.white12, height: 1),
                      itemBuilder: (_, idx) {
                        final parked = _parkedCarts[idx];
                        final time =
                            parked.parkedAt.toString().substring(11, 16);
                        return ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            '${parked.lines.length} ${_t("أصناف", "items")} — ${_fmtMoney(parked.total)}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.bold,
                              fontSize: 13.5,
                            ),
                          ),
                          subtitle: Text(
                            '${_t("الساعة", "Time")}: $time'
                            '${parked.notesText.trim().isNotEmpty ? " • ${parked.notesText.trim()}" : ""}',
                            style: const TextStyle(
                              color: Colors.white54,
                              fontSize: 11.5,
                            ),
                          ),
                          trailing: Wrap(
                            spacing: 2,
                            children: [
                              IconButton(
                                tooltip: _t('استرجاع', 'Restore'),
                                onPressed: () {
                                  if (_cart.isNotEmpty) {
                                    _parkedCarts.add(
                                      _ParkedCart(
                                        id: _generateUniqueId('hold'),
                                        parkedAt: DateTime.now(),
                                        lines:
                                            _cart.map((l) => l.clone()).toList(),
                                        partnerId: _selectedPartnerId,
                                        branchId: _selectedBranchId,
                                        paymentMethod: _paymentMethod,
                                        discountText: _discountCtrl.text,
                                        notesText: _notesCtrl.text,
                                      ),
                                    );
                                  }
                                  setState(() {
                                    _parkedCarts.removeAt(idx);
                                    _cart
                                      ..clear()
                                      ..addAll(
                                        parked.lines.map((l) => l.clone()),
                                      );
                                    _selectedPartnerId = parked.partnerId;
                                    if (parked.branchId != null) {
                                      _selectedBranchId = parked.branchId;
                                    }
                                    _paymentMethod = parked.paymentMethod;
                                    _discountCtrl.text = parked.discountText;
                                    _discountValue = double.tryParse(
                                            parked.discountText.trim()) ??
                                        0.0;
                                    _notesCtrl.text = parked.notesText;
                                    _mobileTab = 1;
                                  });
                                  Navigator.pop(ctx);
                                },
                                icon: const Icon(
                                  Icons.restore_rounded,
                                  color: Colors.tealAccent,
                                ),
                              ),
                              IconButton(
                                tooltip: _t('حذف', 'Delete'),
                                onPressed: () {
                                  setState(() => _parkedCarts.removeAt(idx));
                                  setDialogState(() {});
                                },
                                icon: const Icon(
                                  Icons.delete_outline,
                                  color: Colors.redAccent,
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(
                  _t('إغلاق', 'Close'),
                  style: const TextStyle(color: Colors.white70),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ===================== حفظ الفاتورة والطباعة التلقائية =====================

  Future<void> _saveSaleInvoice({
    PosPrintMode printMode = PosPrintMode.auto,
  }) async {
    if (_saving || _isPrinting) return;

    if (_cart.isEmpty) {
      _showMsg(
        _t('أضف صنفاً واحداً على الأقل قبل الحفظ', 'Add at least one item'),
        isError: true,
      );
      return;
    }

    if (_paymentMethod == 'credit' &&
        (_selectedPartnerId == null || _selectedPartnerId!.isEmpty)) {
      _showMsg(
        _t(
          'يرجى اختيار العميل عند البيع الآجل (على الحساب)',
          'Please select a customer for credit sales',
        ),
        isError: true,
      );
      return;
    }

    final subtotal = _subtotal;
    final discount = _discountValue.clamp(0.0, subtotal).toDouble();
    final netTotal = (subtotal - discount).clamp(0.0, double.infinity).toDouble();
    final paidAmount = _paymentMethod == 'credit'
        ? 0.0
        : (_paymentMethod == 'cash'
            ? (_paidAmountInput ?? netTotal)
            : netTotal);

    if (_paymentMethod == 'cash' && paidAmount + 0.001 < netTotal) {
      _showMsg(
        _t(
          'المبلغ المدفوع أقل من صافي الفاتورة',
          'Paid amount is less than net total',
        ),
        isError: true,
      );
      return;
    }

    final cardRef = _cardRefCtrl.text.trim();
    final noteParts = <String>[];
    if (_notesCtrl.text.trim().isNotEmpty) {
      noteParts.add(_notesCtrl.text.trim());
    }
    if ((_paymentMethod == 'visa' || _paymentMethod == 'mastercard') &&
        cardRef.isNotEmpty) {
      noteParts.add('REF:$cardRef');
    }
    final combinedNote = noteParts.join(' | ');

    final invoiceId = _generateUniqueId('SAL');
    final nowIso = DateTime.now().toIso8601String();
    final cartSnapshot = _cart.map((l) => l.clone()).toList();
    final paymentMethod = _paymentMethod;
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
          _t(
            'جداول الفواتير غير مهيأة في قاعدة البيانات المحلية',
            'Invoice tables are missing in local database',
          ),
        );
      }

      await db.transaction((txn) async {
        final invRow = <String, Object?>{
          'id': invoiceId,
          if (invCols.contains('tenant_id')) 'tenant_id': _tenantId,
          if (invCols.contains('branch_id')) 'branch_id': branchId,
          if (invCols.contains('partner_id')) 'partner_id': partnerId,
          if (invCols.contains('invoice_type')) 'invoice_type': 'sale',
          if (invCols.contains('payment_method'))
            'payment_method': paymentMethod,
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

        for (final line in cartSnapshot) {
          final lineRow = <String, Object?>{
            if (lineCols.contains('id')) 'id': _generateUniqueId('LN'),
            if (lineCols.contains('tenant_id')) 'tenant_id': _tenantId,
            if (lineCols.contains('invoice_id')) 'invoice_id': invoiceId,
            if (lineCols.contains('item_id')) 'item_id': line.itemId,
            if (lineCols.contains('qty')) 'qty': line.qty,
            if (lineCols.contains('unit_price')) 'unit_price': line.unitPrice,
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

          // خصم الكمية من رصيد الصنف المحلي
          if (itemCols.contains('current_qty')) {
            final whereParts = <String>['id = ?'];
            final whereArgs = <Object?>[line.itemId];
            if (itemCols.contains('tenant_id')) {
              whereParts.add('tenant_id = ?');
              whereArgs.add(_tenantId);
            }
            await txn.rawUpdate(
              'UPDATE items SET current_qty = COALESCE(current_qty, 0) - ? '
              'WHERE ${whereParts.join(" AND ")}',
              [line.qty, ...whereArgs],
            );
          }
        }

        // تحديث رصيد العميل عند البيع الآجل (إن وُجد عمود الرصيد)
        if (paymentMethod == 'credit' &&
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

      // تحديث الواجهة وتفريغ السلة قبل إرسال أمر الطباعة لعزل أخطاء الطابعة عن الحفظ
      final summary = <String, dynamic>{
        'total_amount': netTotal,
        'subtotal': subtotal,
        'discount': discount,
        'payment_method': paymentMethod,
        'partner_id': partnerId,
        'branch_id': branchId,
        'items_count': cartSnapshot.length,
        if (cardRef.isNotEmpty) 'card_ref': cardRef,
      };

      _lastSavedInvoiceId = invoiceId;
      _lastSavedSummary = summary;
      _clearCart();
      await _loadCatalog();

      if (!mounted) return;
      setState(() {
        _saving = false;
        _isPrinting = true;
      });

      final printOutcome = await PosPrintBridge.dispatchFromPos(
        invoiceId: invoiceId,
        summary: summary,
        activationRecord: widget.activationRecord,
        mode: printMode,
        onPrintReceipt: widget.onPrintReceipt,
        isArabicOverride: _lc.isArabic,
      );

      if (!mounted) return;
      setState(() => _isPrinting = false);

      PosPrintBridge.showOutcomeSnackBar(
        context: context,
        outcome: printOutcome,
        invoiceId: invoiceId,
        summary: summary,
        activationRecord: widget.activationRecord,
        onPrintReceipt: widget.onPrintReceipt,
        isArabicOverride: _lc.isArabic,
      );
      _searchFocus.requestFocus();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _isPrinting = false;
      });
      _showMsg(
        _t('تعذر حفظ الفاتورة: $e', 'Failed to save invoice: $e'),
        isError: true,
        seconds: 5,
      );
    }
  }

  void _showMsg(
    String msg, {
    bool isError = false,
    Color? color,
    int seconds = 3,
  }) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(msg, textDirection: _lc.direction),
          backgroundColor:
              color ?? (isError ? Colors.red.shade700 : Colors.teal.shade700),
          behavior: SnackBarBehavior.floating,
          duration: Duration(seconds: seconds),
        ),
      );
  }

  // ===================== بناء الواجهة =====================

  Widget _buildCatalogPanel() {
    final filtered = _filteredItems;
    final cartQtyById = <String, double>{
      for (final l in _cart) l.itemId: l.qty,
    };

    return Column(
      children: [
        // شريط البحث / ماسح الباركود
        Container(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
          color: const Color(0xFF141D26),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _searchCtrl,
                  focusNode: _searchFocus,
                  onChanged: (v) => setState(() => _searchText = v),
                  onSubmitted: _handleBarcodeSubmit,
                  style: const TextStyle(color: Colors.white, fontSize: 13.5),
                  decoration: InputDecoration(
                    hintText: _t(
                      'ابحث بالاسم أو امسح الباركود واضغط Enter...',
                      'Search item or scan barcode + Enter...',
                    ),
                    hintStyle:
                        const TextStyle(color: Colors.white54, fontSize: 12),
                    prefixIcon: const Icon(
                      Icons.qr_code_scanner_rounded,
                      color: Colors.amberAccent,
                      size: 20,
                    ),
                    suffixIcon: _searchText.isNotEmpty
                        ? IconButton(
                            onPressed: () {
                              _searchCtrl.clear();
                              setState(() => _searchText = '');
                              _searchFocus.requestFocus();
                            },
                            icon: const Icon(
                              Icons.close,
                              color: Colors.white54,
                              size: 18,
                            ),
                          )
                        : null,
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
              const SizedBox(width: 8),
              IconButton(
                tooltip: _t('تحديث الأصناف', 'Refresh Items'),
                onPressed: _loadCatalog,
                icon: const Icon(Icons.refresh, color: Colors.cyanAccent),
              ),
            ],
          ),
        ),

        // شرائح مجموعات الأصناف
        if (_groups.isNotEmpty)
          Container(
            height: 44,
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
                  final selected = _selectedGroupId == id;
                  return Padding(
                    padding: const EdgeInsetsDirectional.only(end: 6),
                    child: ChoiceChip(
                      label: Text(
                        _lc.pick(
                          g['name_ar'] as String?,
                          g['name_en'] as String?,
                        ),
                      ),
                      selected: selected,
                      selectedColor: Colors.amber.shade700,
                      onSelected: (_) => setState(() => _selectedGroupId = id),
                    ),
                  );
                }),
              ],
            ),
          ),

        // شبكة الأصناف
        Expanded(
          child: filtered.isEmpty
              ? Center(
                  child: Text(
                    _t('لا توجد أصناف مطابقة', 'No matching items'),
                    style: const TextStyle(color: Colors.white54),
                  ),
                )
              : LayoutBuilder(
                  builder: (_, constraints) {
                    final cols = constraints.maxWidth >= 780
                        ? 4
                        : (constraints.maxWidth >= 520 ? 3 : 2);
                    return GridView.builder(
                      padding: const EdgeInsets.all(10),
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: cols,
                        mainAxisSpacing: 8,
                        crossAxisSpacing: 8,
                        childAspectRatio: 1.25,
                      ),
                      itemCount: filtered.length,
                      itemBuilder: (_, idx) {
                        final it = filtered[idx];
                        final id = it['id']?.toString() ?? '';
                        final name = _lc.pick(
                          it['name_ar'] as String?,
                          it['name_en'] as String?,
                        );
                        final price =
                            (it['sale_price'] as num?)?.toDouble() ?? 0.0;
                        final stock =
                            (it['current_qty'] as num?)?.toDouble() ?? 0.0;
                        final bc = (it['barcode']?.toString() ?? '').trim();
                        final inCartQty = cartQtyById[id] ?? 0.0;
                        final lowStock = stock <= 0;

                        return InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () => _addItemToCart(it),
                          child: Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: inCartQty > 0
                                  ? const Color(0xFF1C2F3A)
                                  : const Color(0xFF18222C),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: inCartQty > 0
                                    ? Colors.tealAccent.withValues(alpha: 0.7)
                                    : Colors.white12,
                              ),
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
                                        name,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontWeight: FontWeight.bold,
                                          fontSize: 12.8,
                                        ),
                                      ),
                                    ),
                                    if (inCartQty > 0)
                                      Container(
                                        margin: const EdgeInsetsDirectional.only(
                                          start: 4,
                                        ),
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: Colors.tealAccent,
                                          borderRadius:
                                              BorderRadius.circular(10),
                                        ),
                                        child: Text(
                                          _fmtQty(inCartQty),
                                          style: const TextStyle(
                                            color: Colors.black,
                                            fontWeight: FontWeight.bold,
                                            fontSize: 10.5,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                                if (bc.isNotEmpty)
                                  Text(
                                    bc,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    textDirection: TextDirection.ltr,
                                    style: const TextStyle(
                                      color: Colors.white38,
                                      fontSize: 10.5,
                                    ),
                                  ),
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Flexible(
                                      child: Text(
                                        _fmtMoney(price),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: Colors.amberAccent,
                                          fontWeight: FontWeight.bold,
                                          fontSize: 12.8,
                                        ),
                                      ),
                                    ),
                                    Text(
                                      '${_t("م", "Q")}:${_fmtQty(stock)}',
                                      style: TextStyle(
                                        color: lowStock
                                            ? Colors.orangeAccent
                                            : Colors.tealAccent,
                                        fontSize: 10.8,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _paymentChip({
    required String method,
    required String label,
    required IconData icon,
    required Color accent,
  }) {
    final selected = _paymentMethod == method;
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(9),
        onTap: () => setState(() => _paymentMethod = method),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
          decoration: BoxDecoration(
            color: selected
                ? accent.withValues(alpha: 0.2)
                : const Color(0xFF101820),
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
              color: selected ? accent : Colors.white12,
              width: selected ? 1.4 : 1.0,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: selected ? accent : Colors.white54, size: 17),
              const SizedBox(height: 2),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: selected ? accent : Colors.white70,
                  fontSize: 10.8,
                  fontWeight: selected ? FontWeight.bold : FontWeight.normal,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCartPanel() {
    final validBranchId =
        _branches.any((b) => b['id']?.toString() == _selectedBranchId)
            ? _selectedBranchId
            : null;
    final validPartnerId =
        _customers.any((c) => c['id']?.toString() == _selectedPartnerId)
            ? _selectedPartnerId
            : null;

    final isCardPayment =
        _paymentMethod == 'visa' || _paymentMethod == 'mastercard';
    final busy = _saving || _isPrinting;

    return Container(
      color: const Color(0xFF141D26),
      child: Column(
        children: [
          // ترويسة السلة + اختيار الفرع والعميل
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 10, 10, 6),
            child: Column(
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.shopping_cart_rounded,
                      color: Colors.amberAccent,
                      size: 19,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '${_t("السلة", "Cart")} (${_fmtQty(_cartItemsCount)})',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      tooltip: _t('تعليق الفاتورة', 'Park Invoice'),
                      constraints: const BoxConstraints(),
                      padding: const EdgeInsets.all(6),
                      onPressed: _cart.isEmpty ? null : _parkCurrentCart,
                      icon: const Icon(
                        Icons.pause_circle_outline_rounded,
                        color: Colors.cyanAccent,
                        size: 20,
                      ),
                    ),
                    IconButton(
                      tooltip: _t('إفراغ السلة', 'Clear Cart'),
                      constraints: const BoxConstraints(),
                      padding: const EdgeInsets.all(6),
                      onPressed: _cart.isEmpty ? null : _clearCart,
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
                          decoration: InputDecoration(
                            labelText: _t('الفرع', 'Branch'),
                            labelStyle: const TextStyle(
                                color: Colors.white54, fontSize: 11),
                            filled: true,
                            fillColor: const Color(0xFF101820),
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 8,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8),
                              borderSide: BorderSide.none,
                            ),
                          ),
                          items: _branches
                              .map(
                                (b) => DropdownMenuItem<String?>(
                                  value: b['id']?.toString(),
                                  child: Text(
                                    _lc.pick(
                                      b['name_ar'] as String?,
                                      b['name_en'] as String?,
                                    ),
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
                    Expanded(
                      child: DropdownButtonFormField<String?>(
                        value: validPartnerId,
                        isExpanded: true,
                        dropdownColor: const Color(0xFF18222C),
                        style:
                            const TextStyle(color: Colors.white, fontSize: 12),
                        decoration: InputDecoration(
                          labelText: _paymentMethod == 'credit'
                              ? _t('العميل *', 'Customer *')
                              : _t('العميل', 'Customer'),
                          labelStyle: TextStyle(
                            color: _paymentMethod == 'credit' &&
                                    validPartnerId == null
                                ? Colors.orangeAccent
                                : Colors.white54,
                            fontSize: 11,
                          ),
                          filled: true,
                          fillColor: const Color(0xFF101820),
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 8,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: BorderSide.none,
                          ),
                        ),
                        items: [
                          DropdownMenuItem<String?>(
                            value: null,
                            child: Text(
                              _t('عميل نقدي', 'Walk-in'),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          ..._customers.map(
                            (c) => DropdownMenuItem<String?>(
                              value: c['id']?.toString(),
                              child: Text(
                                _lc.pick(
                                  c['name_ar'] as String?,
                                  c['name_en'] as String?,
                                ),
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

          // بنود السلة
          Expanded(
            child: _cart.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Text(
                        _t(
                          'السلة فارغة — اضغط على أي صنف أو امسح الباركود',
                          'Cart is empty — tap an item or scan barcode',
                        ),
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white38,
                          fontSize: 12.5,
                        ),
                      ),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(8),
                    itemCount: _cart.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 6),
                    itemBuilder: (_, idx) {
                      final line = _cart[idx];
                      final overStock =
                          line.stockQty > 0 && line.qty > line.stockQty;

                      return Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFF18222C),
                          borderRadius: BorderRadius.circular(10),
                          border: overStock
                              ? Border.all(
                                  color: Colors.orangeAccent
                                      .withValues(alpha: 0.6),
                                )
                              : null,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: InkWell(
                                onTap: () => _editCartLineDialog(line),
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
                                    const SizedBox(height: 2),
                                    Text(
                                      '${_fmtQty(line.qty)} × ${_fmtMoney(line.unitPrice)}'
                                      '${overStock ? "  (${_t("تجاوز المتاح", "Over stock")})" : ""}',
                                      style: TextStyle(
                                        color: overStock
                                            ? Colors.orangeAccent
                                            : Colors.white54,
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
                                    _cart.removeAt(idx);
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
                            const SizedBox(width: 4),
                            Text(
                              line.lineTotal.toStringAsFixed(2),
                              style: const TextStyle(
                                color: Colors.amberAccent,
                                fontWeight: FontWeight.bold,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),

          // قسم الدفع والإجماليات وأزرار الحفظ والطباعة
          Container(
            padding: const EdgeInsets.all(10),
            decoration: const BoxDecoration(
              color: Color(0xFF18222C),
              border: Border(top: BorderSide(color: Colors.white12)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // طرق الدفع (كاش / آجل / فيزا / ماستركارد)
                Row(
                  children: [
                    _paymentChip(
                      method: 'cash',
                      label: _t('كاش', 'Cash'),
                      icon: Icons.payments_rounded,
                      accent: Colors.tealAccent,
                    ),
                    const SizedBox(width: 5),
                    _paymentChip(
                      method: 'credit',
                      label: _t('آجل', 'Credit'),
                      icon: Icons.schedule_rounded,
                      accent: Colors.orangeAccent,
                    ),
                    const SizedBox(width: 5),
                    _paymentChip(
                      method: 'visa',
                      label: _t('فيزا', 'Visa'),
                      icon: Icons.credit_card_rounded,
                      accent: Colors.lightBlueAccent,
                    ),
                    const SizedBox(width: 5),
                    _paymentChip(
                      method: 'mastercard',
                      label: _t('ماستر', 'Master'),
                      icon: Icons.credit_score_rounded,
                      accent: Colors.amberAccent,
                    ),
                  ],
                ),
                const SizedBox(height: 8),

                // الخصم + المدفوع (للكاش) أو رقم المرجع (للبطاقات)
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _discountCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        textDirection: TextDirection.ltr,
                        onChanged: (v) => setState(
                          () => _discountValue = double.tryParse(v.trim()) ?? 0,
                        ),
                        style: const TextStyle(
                            color: Colors.white, fontSize: 12.5),
                        decoration: InputDecoration(
                          labelText: _t('الخصم', 'Discount'),
                          labelStyle: const TextStyle(
                              color: Colors.white54, fontSize: 11),
                          filled: true,
                          fillColor: const Color(0xFF101820),
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 8,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                    ),
                    if (_paymentMethod == 'cash') ...[
                      const SizedBox(width: 6),
                      Expanded(
                        child: TextField(
                          controller: _paidCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          textDirection: TextDirection.ltr,
                          onChanged: (v) => setState(
                            () => _paidAmountInput =
                                v.trim().isEmpty ? null : double.tryParse(v),
                          ),
                          style: const TextStyle(
                              color: Colors.white, fontSize: 12.5),
                          decoration: InputDecoration(
                            labelText: _t('المدفوع', 'Paid'),
                            hintText: _netTotal.toStringAsFixed(2),
                            hintStyle: const TextStyle(
                                color: Colors.white30, fontSize: 11),
                            labelStyle: const TextStyle(
                                color: Colors.white54, fontSize: 11),
                            filled: true,
                            fillColor: const Color(0xFF101820),
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 8,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8),
                              borderSide: BorderSide.none,
                            ),
                          ),
                        ),
                      ),
                    ] else if (isCardPayment) ...[
                      const SizedBox(width: 6),
                      Expanded(
                        child: TextField(
                          controller: _cardRefCtrl,
                          textDirection: TextDirection.ltr,
                          style: const TextStyle(
                              color: Colors.white, fontSize: 12.5),
                          decoration: InputDecoration(
                            labelText:
                                _t('مرجع / آخر 4 أرقام', 'Ref / Last 4 digits'),
                            labelStyle: const TextStyle(
                                color: Colors.white54, fontSize: 10.5),
                            filled: true,
                            fillColor: const Color(0xFF101820),
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 8,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8),
                              borderSide: BorderSide.none,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 6),

                // ملاحظة مختصرة
                TextField(
                  controller: _notesCtrl,
                  style: const TextStyle(color: Colors.white, fontSize: 12),
                  decoration: InputDecoration(
                    hintText: _t('ملاحظة اختيارية على الفاتورة...',
                        'Optional invoice note...'),
                    hintStyle:
                        const TextStyle(color: Colors.white38, fontSize: 11),
                    filled: true,
                    fillColor: const Color(0xFF101820),
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 7,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
                const SizedBox(height: 8),

                // ملخص الإجماليات والباقي
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      _t('الصافي النهائي', 'Net Total'),
                      style: const TextStyle(
                        color: Colors.white70,
                        fontWeight: FontWeight.bold,
                        fontSize: 13.5,
                      ),
                    ),
                    Text(
                      _fmtMoney(_netTotal),
                      style: const TextStyle(
                        color: Colors.amberAccent,
                        fontWeight: FontWeight.bold,
                        fontSize: 19,
                      ),
                    ),
                  ],
                ),
                if (_paymentMethod == 'cash' && _paidAmountInput != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          _cashChange >= 0
                              ? _t('الباقي للعميل', 'Change')
                              : _t('المتبقي', 'Short'),
                          style: const TextStyle(
                            color: Colors.white54,
                            fontSize: 11.5,
                          ),
                        ),
                        Text(
                          _fmtMoney(_cashChange.abs()),
                          style: TextStyle(
                            color: _cashChange >= 0
                                ? Colors.tealAccent
                                : Colors.redAccent,
                            fontWeight: FontWeight.bold,
                            fontSize: 12.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 9),

                // أزرار إتمام الفاتورة والطباعة
                Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.amber.shade700,
                          foregroundColor: Colors.black,
                          padding: const EdgeInsets.symmetric(vertical: 11),
                        ),
                        onPressed: busy || _cart.isEmpty
                            ? null
                            : () => _saveSaleInvoice(
                                  printMode: PosPrintMode.auto,
                                ),
                        icon: busy
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.black,
                                ),
                              )
                            : const Icon(Icons.check_circle_rounded, size: 18),
                        label: Text(
                          _printerSettings.autoPrintReceipt
                              ? _t('حفظ وطباعة تلقائية', 'Save & Auto-Print')
                              : _t('حفظ الفاتورة', 'Save Invoice'),
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 12.5,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      flex: 2,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.teal.shade500,
                          foregroundColor: Colors.black,
                          padding: const EdgeInsets.symmetric(vertical: 11),
                        ),
                        onPressed: busy || _cart.isEmpty
                            ? null
                            : () => _saveSaleInvoice(
                                  printMode: PosPrintMode.print,
                                ),
                        icon: const Icon(Icons.print_rounded, size: 17),
                        label: Text(
                          _t('حفظ وطباعة', 'Save & Print'),
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 11.5,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    IconButton(
                      tooltip: _t('حفظ ومعاينة PDF', 'Save & Preview PDF'),
                      style: IconButton.styleFrom(
                        backgroundColor: const Color(0xFF101820),
                        foregroundColor: Colors.cyanAccent,
                      ),
                      onPressed: busy || _cart.isEmpty
                          ? null
                          : () => _saveSaleInvoice(
                                printMode: PosPrintMode.preview,
                              ),
                      icon: const Icon(Icons.visibility_rounded, size: 19),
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
                _t('نقطة البيع', 'Fast POS'),
                style: const TextStyle(fontSize: 15.5),
              ),
              actions: [
                // الفواتير المعلّقة
                Stack(
                  alignment: Alignment.center,
                  children: [
                    IconButton(
                      tooltip: _t('الفواتير المعلّقة', 'Parked Invoices'),
                      constraints: const BoxConstraints(),
                      padding: const EdgeInsets.all(8),
                      onPressed: _showParkedCartsDialog,
                      icon: const Icon(
                        Icons.pause_presentation_rounded,
                        color: Colors.cyanAccent,
                        size: 20,
                      ),
                    ),
                    if (_parkedCarts.isNotEmpty)
                      Positioned(
                        top: 4,
                        right: 4,
                        child: Container(
                          padding: const EdgeInsets.all(3),
                          decoration: const BoxDecoration(
                            color: Colors.orangeAccent,
                            shape: BoxShape.circle,
                          ),
                          child: Text(
                            '${_parkedCarts.length}',
                            style: const TextStyle(
                              color: Colors.black,
                              fontSize: 9,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                // تفعيل / إيقاف الطباعة التلقائية
                IconButton(
                  tooltip: _printerSettings.autoPrintReceipt
                      ? _t(
                          'الطباعة التلقائية مفعّلة (${_printerSettings.receiptPaperMm}mm)',
                          'Auto-print ON (${_printerSettings.receiptPaperMm}mm)',
                        )
                      : _t(
                          'الطباعة التلقائية متوقفة (اضغط للتفعيل)',
                          'Auto-print OFF (tap to enable)',
                        ),
                  constraints: const BoxConstraints(),
                  padding: const EdgeInsets.all(8),
                  onPressed: _toggleAutoPrint,
                  icon: Icon(
                    _printerSettings.autoPrintReceipt
                        ? Icons.print_rounded
                        : Icons.print_disabled_rounded,
                    color: _printerSettings.autoPrintReceipt
                        ? Colors.tealAccent
                        : Colors.white54,
                    size: 20,
                  ),
                ),
                // إعادة طباعة آخر فاتورة
                IconButton(
                  tooltip: _t('طباعة آخر فاتورة', 'Reprint Last Invoice'),
                  constraints: const BoxConstraints(),
                  padding: const EdgeInsets.all(8),
                  onPressed: _isPrinting ? null : () => _reprintLastInvoice(),
                  icon: _isPrinting
                      ? const SizedBox(
                          width: 17,
                          height: 17,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.amberAccent,
                          ),
                        )
                      : const Icon(
                          Icons.receipt_long_rounded,
                          color: Colors.amberAccent,
                          size: 20,
                        ),
                ),
                // إعدادات الطابعة الحرارية
                IconButton(
                  tooltip: _t('إعدادات الطابعة الحرارية', 'Printer Settings'),
                  constraints: const BoxConstraints(),
                  padding: const EdgeInsets.all(8),
                  onPressed: _openPrinterSettings,
                  icon: const Icon(
                    Icons.settings_rounded,
                    color: Colors.white70,
                    size: 20,
                  ),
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
                          Expanded(child: _buildCatalogPanel()),
                          Container(width: 1, color: Colors.white12),
                          SizedBox(width: 400, child: _buildCartPanel()),
                        ],
                      )
                    : Column(
                        children: [
                          // تبويبات Android / الشاشات الصغيرة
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
                                        vertical: 10,
                                      ),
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
                                        vertical: 10,
                                      ),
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
                                        '${_t("السلة", "Cart")} (${_fmtQty(_cartItemsCount)})',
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
                                ? _buildCatalogPanel()
                                : _buildCartPanel(),
                          ),
                        ],
                      ),
            bottomNavigationBar: !isWide && _mobileTab == 0 && _cart.isNotEmpty
                ? Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    color: const Color(0xFF18222C),
                    child: SafeArea(
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.amber.shade700,
                          foregroundColor: Colors.black,
                          padding: const EdgeInsets.symmetric(vertical: 11),
                        ),
                        onPressed: () => setState(() => _mobileTab = 1),
                        icon: const Icon(Icons.shopping_cart_checkout_rounded),
                        label: Text(
                          '${_t("متابعة للسلة", "View Cart")} (${_fmtQty(_cartItemsCount)}) — ${_fmtMoney(_netTotal)}',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                    ),
                  )
                : null,
          ),
        );
      },
    );
  }
}
