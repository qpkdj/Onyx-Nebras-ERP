import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/i18n/app_localizations.dart';
import '../../core/local_db/local_database.dart';
import '../../core/sync_engine/sync_engine.dart';
import '../permissions/staff_permissions_screen.dart';

class PurchasesStockScreen extends StatefulWidget {
  final Map<String, dynamic> activationRecord;
  final StaffSession staffSession;
  final SyncEngine syncEngine;

  /// 'purchase' | 'stock_in' | 'stock_out'
  final String initialMode;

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

class _PurchasesStockScreenState extends State<PurchasesStockScreen>
    with SingleTickerProviderStateMixin {
  final _localDb = LocalDatabase.instance;
  final _lc = LocaleController.instance;
  final _searchCtrl = TextEditingController();
  late final TabController _mainTabs;

  List> _branches = [];
  List> _items = [];
  List> _suppliers = [];
  List> _history = [];
  Map<String, double> _branchStockMap = {};
  final List<_StockLine> _lines = [];

  String? _selectedBranchId;
  String? _selectedSupplierId;
  String _paymentMethod = 'cash'; // cash | credit | visa | mastercard
  String _searchText = '';
  bool _updateCostOnPurchase = true;
  bool _mobileShowDocument = false;
  bool _isLoading = true;
  bool _isSaving = false;

  String get _tenantId => widget.activationRecord['id']?.toString() ?? '';
  bool get _isPurchase => widget.initialMode == 'purchase';
  bool get _isStockOut => widget.initialMode == 'stock_out';
  bool get _canSeeCost =>
      widget.staffSession.isManager || widget.staffSession.canViewReports;

  String _t(String ar, String en) => _lc.isArabic ? ar : en;

  String get _modeTitle {
    switch (widget.initialMode) {
      case 'stock_in':
        return _t('أذونات التوريد المخزني', 'Stock In');
      case 'stock_out':
        return _t('أذونات الصرف المخزني', 'Stock Out');
      default:
        return _t('فواتير المشتريات', 'Purchase Invoices');
    }
  }

  @override
  void initState() {
    super.initState();
    _mainTabs = TabController(length: 2, vsync: this);
    _loadData();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _mainTabs.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    setState(() => _isLoading = true);
    try {
      final db = await _localDb.database;
      final branches =
          await _localDb.getBranches(_tenantId, onlyActive: true);

      String? branchId = _selectedBranchId;
      if (branchId == null || !branches.any((b) => b['id'] == branchId)) {
        final savedActive = _lc.activeBranchId.value;
        if (savedActive != null &&
            branches.any((b) => b['id'] == savedActive)) {
          branchId = savedActive;
        } else if (branches.isNotEmpty) {
          branchId = branches.first['id'] as String;
        } else {
          branchId = null;
        }
      }

      final items = await db.query(
        'items',
        where: 'tenant_id = ?',
        whereArgs: [_tenantId],
        orderBy: 'name_ar ASC',
      );

      final Map<String, double> branchStock = {};
      if (branchId != null) {
        final stockRows = await db.query(
          'branch_stock',
          columns: ['item_id', 'qty'],
          where: 'branch_id = ?',
          whereArgs: [branchId],
        );
        for (final row in stockRows) {
          branchStock[row['item_id'] as String] =
              (row['qty'] as num?)?.toDouble() ?? 0.0;
        }
      }

      final suppliers = await db.query(
        'partners',
        where: 'tenant_id = ? AND partner_type = ?',
        whereArgs: [_tenantId, 'supplier'],
        orderBy: 'name_ar ASC',
      );

      final history = await db.rawQuery(
        '''
        SELECT inv.*,
               p.name_ar AS partner_name_ar,
               p.name_en AS partner_name_en,
               b.name_ar AS branch_name_ar,
               b.name_en AS branch_name_en
        FROM invoices inv
        LEFT JOIN partners p ON p.id = inv.partner_id
        LEFT JOIN branches b ON b.id = inv.branch_id
        WHERE inv.tenant_id = ? AND inv.invoice_type = ?
        ORDER BY inv.invoice_date DESC
        LIMIT 50
        ''',
        [_tenantId, widget.initialMode],
      );

      if (!mounted) return;
      setState(() {
        _branches = branches;
        _selectedBranchId = branchId;
        _items = List>.from(items);
        _branchStockMap = branchStock;
        _suppliers = List>.from(suppliers);
        if (_selectedSupplierId != null &&
            !_suppliers.any((s) => s['id'] == _selectedSupplierId)) {
          _selectedSupplierId = null;
        }
        _history = List>.from(history);
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      _showMsg(_t('خطأ في تحميل البيانات: $e', 'Error loading data: $e'),
          isError: true);
    }
  }

  Future<void> _onBranchChanged(String? newBranchId) async {
    if (newBranchId == _selectedBranchId) return;
    setState(() => _selectedBranchId = newBranchId);
    await _loadData();
  }

  List> get _filteredItems {
    final q = _searchText.trim().toLowerCase();
    if (q.isEmpty) return _items;
    return _items.where((item) {
      final nameAr = (item['name_ar'] as String? ?? '').toLowerCase();
      final nameEn = (item['name_en'] as String? ?? '').toLowerCase();
      final barcode = (item['barcode'] as String? ?? '').toLowerCase();
      return nameAr.contains(q) || nameEn.contains(q) || barcode.contains(q);
    }).toList();
  }

  double _displayedQty(Map<String, dynamic> item) {
    final id = item['id'] as String;
    if (_selectedBranchId != null) {
      return _branchStockMap[id] ?? 0.0;
    }
    return (item['current_qty'] as num?)?.toDouble() ?? 0.0;
  }

  void _onSearchSubmitted(String raw) {
    final q = raw.trim();
    if (q.isEmpty) return;

    final exact = _items.where(
      (i) => (i['barcode'] as String? ?? '').trim() == q,
    );
    if (exact.isNotEmpty) {
      _addItem(exact.first);
      _searchCtrl.clear();
      setState(() => _searchText = '');
      return;
    }

    final matches = _filteredItems;
    if (matches.length == 1) {
      _addItem(matches.first);
      _searchCtrl.clear();
      setState(() => _searchText = '');
    }
  }

  void _addItem(Map<String, dynamic> item) {
    final itemId = item['id'] as String;
    final existingIdx = _lines.indexWhere((l) => l.itemId == itemId);

    setState(() {
      if (existingIdx != -1) {
        _lines[existingIdx].qty += 1;
      } else {
        _lines.add(
          _StockLine(
            itemId: itemId,
            nameAr: item['name_ar'] as String? ?? '',
            nameEn: item['name_en'] as String?,
            availableQty: _displayedQty(item),
            unitPrice: (item['cost_price'] as num?)?.toDouble() ?? 0.0,
            qty: 1,
          ),
        );
      }
    });
  }

  double get _totalAmount {
    double sum = 0;
    for (final line in _lines) {
      sum += line.lineTotal;
    }
    return double.parse(sum.toStringAsFixed(2));
  }

  Future<void> _editLine(_StockLine line) async {
    final applied = await showDialog<bool>(
      context: context,
      builder: (_) => _StockLineEditorDialog(
        line: line,
        canEditPrice: _canSeeCost,
      ),
    );
    if (applied == true && mounted) {
      setState(() {});
    }
  }

  Future<void> _quickAddSupplier() async {
    final createdId = await showDialog<String>(
      context: context,
      builder: (_) => _QuickSupplierDialog(
        tenantId: _tenantId,
        onCreate: (row) async {
          await _localDb.upsertLocalAndQueue(tableName: 'partners', row: row);
          await widget.syncEngine.refreshPendingCount();
          widget.syncEngine.syncNow();
        },
      ),
    );
    if (createdId != null) {
      await _loadData();
      if (!mounted) return;
      setState(() => _selectedSupplierId = createdId);
    }
  }

  Future<void> _saveDocument() async {
    if (_isSaving) return;
    if (_lines.isEmpty) {
      _showMsg(
        _t('أضف صنفاً واحداً على الأقل أولاً', 'Add at least one item first'),
        isError: true,
      );
      return;
    }
    if (_isPurchase &&
        _paymentMethod == 'credit' &&
        _selectedSupplierId == null) {
      _showMsg(
        _t('يجب اختيار المورد عند الشراء الآجل',
            'Select a supplier for credit purchase'),
        isError: true,
      );
      return;
    }

    setState(() => _isSaving = true);
    try {
      final payloadLines = _lines
          .map((l) => {
                'item_id': l.itemId,
                'qty': l.qty,
                'unit_price': l.unitPrice,
              })
          .toList();

      await _localDb.saveInvoiceTransaction(
        tenantId: _tenantId,
        partnerId: _isPurchase ? _selectedSupplierId : null,
        branchId: _selectedBranchId,
        invoiceType: widget.initialMode,
        paymentMethod: _isPurchase ? _paymentMethod : 'cash',
        lines: payloadLines,
      );

      // تحديث سعر التكلفة بآخر سعر شراء عند تفعيل الخيار (دون المساس بالرصيد المحسوب)
      if (_isPurchase && _updateCostOnPurchase && _canSeeCost) {
        final db = await _localDb.database;
        final nowIso = DateTime.now().toUtc().toIso8601String();
        await db.transaction((txn) async {
          for (final line in _lines) {
            final rows = await txn.query(
              'items',
              where: 'id = ?',
              whereArgs: [line.itemId],
              limit: 1,
            );
            if (rows.isEmpty) continue;
            final updatedItem = Map<String, dynamic>.from(rows.first)
              ..['cost_price'] = line.unitPrice
              ..['updated_at'] = nowIso;
            await txn.update(
              'items',
              {'cost_price': line.unitPrice, 'updated_at': nowIso},
              where: 'id = ?',
              whereArgs: [line.itemId],
            );
            await _localDb.enqueueSync(
              executor: txn,
              tableName: 'items',
              recordId: line.itemId,
              operation: 'upsert',
              payload: updatedItem,
            );
          }
        });
      }

      await widget.syncEngine.refreshPendingCount();
      widget.syncEngine.syncNow();
      await _loadData();

      if (!mounted) return;
      setState(() {
        _lines.clear();
        _selectedSupplierId = null;
        _paymentMethod = 'cash';
        _mobileShowDocument = false;
      });
      _showMsg(_t('تم حفظ المستند وتحديث المخزون بنجاح',
          'Document saved and stock updated'));
    } catch (e) {
      _showMsg(_t('تعذر حفظ المستند: $e', 'Failed to save document: $e'),
          isError: true);
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _showInvoiceDetails(Map<String, dynamic> inv) async {
    final db = await _localDb.database;
    final rows = await db.rawQuery(
      '''
      SELECT ii.*, i.name_ar AS item_name_ar, i.name_en AS item_name_en
      FROM invoice_items ii
      LEFT JOIN items i ON i.id = ii.item_id
      WHERE ii.invoice_id = ?
      ''',
      [inv['id']],
    );
    if (!mounted) return;
    await showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: _lc.direction,
        child: AlertDialog(
          backgroundColor: const Color(0xFF18222C),
          title: Text(
            _t('تفاصيل المستند', 'Document Details'),
            style: const TextStyle(color: Colors.amberAccent, fontSize: 16),
          ),
          content: SizedBox(
            width: 420,
            child: rows.isEmpty
                ? Text(_t('لا توجد بنود', 'No items'),
                    style: const TextStyle(color: Colors.white54))
                : ListView.separated(
                    shrinkWrap: true,
                    itemCount: rows.length,
                    separatorBuilder: (_, __) =>
                        const Divider(color: Colors.white12),
                    itemBuilder: (_, idx) {
                      final l = rows[idx];
                      final qty = (l['qty'] as num?)?.toDouble() ?? 0;
                      final unit = (l['unit_price'] as num?)?.toDouble() ?? 0;
                      final total = (l['line_total'] as num?)?.toDouble() ?? 0;
                      return Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _lc.pick(
                                    l['item_name_ar'] as String?,
                                    l['item_name_en'] as String?,
                                  ),
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                Text(
                                  _canSeeCost
                                      ? '${unit.toStringAsFixed(2)} × ${qty.toStringAsFixed(qty % 1 == 0 ? 0 : 2)}'
                                      : '${_t("الكمية", "Qty")}: ${qty.toStringAsFixed(qty % 1 == 0 ? 0 : 2)}',
                                  style: const TextStyle(
                                    color: Colors.white60,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (_canSeeCost)
                            Text(
                              total.toStringAsFixed(2),
                              style: const TextStyle(
                                color: Colors.amberAccent,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                        ],
                      );
                    },
                  ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(_t('إغلاق', 'Close'),
                  style: const TextStyle(color: Colors.cyanAccent)),
            ),
          ],
        ),
      ),
    );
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

  Widget _buildCatalogPanel() {
    final list = _filteredItems;
    final hasBranch = _selectedBranchId != null;

    return Column(
      children: [
        Container(
          padding: const EdgeInsets.all(10),
          color: const Color(0xFF18222C),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _searchCtrl,
                  style: const TextStyle(color: Colors.white),
                  onChanged: (v) => setState(() => _searchText = v),
                  onSubmitted: _onSearchSubmitted,
                  decoration: InputDecoration(
                    hintText: _t(
                      'ابحث بالاسم أو امسح الباركود (Enter للإضافة)',
                      'Search item or scan barcode (Enter to add)',
                    ),
                    hintStyle:
                        const TextStyle(color: Colors.white54, fontSize: 13),
                    prefixIcon: const Icon(Icons.qr_code_scanner,
                        color: Colors.amber),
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
        ),
        Expanded(
          child: _isLoading
              ? const Center(
                  child: CircularProgressIndicator(color: Colors.amber),
                )
              : list.isEmpty
                  ? Center(
                      child: Text(
                        _t('لا توجد أصناف مسجلة بعد', 'No items available yet'),
                        style: const TextStyle(color: Colors.white54),
                      ),
                    )
                  : LayoutBuilder(
                      builder: (_, constraints) {
                        final cols = constraints.maxWidth >= 600
                            ? 3
                            : (constraints.maxWidth >= 380 ? 2 : 1);
                        return GridView.builder(
                          padding: const EdgeInsets.all(10),
                          gridDelegate:
                              SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: cols,
                            crossAxisSpacing: 8,
                            mainAxisSpacing: 8,
                            childAspectRatio: cols == 1 ? 4.0 : 1.5,
                          ),
                          itemCount: list.length,
                          itemBuilder: (_, idx) {
                            final item = list[idx];
                            final name = _lc.pick(
                              item['name_ar'] as String?,
                              item['name_en'] as String?,
                            );
                            final cost =
                                (item['cost_price'] as num?)?.toDouble() ?? 0;
                            final totalQty =
                                (item['current_qty'] as num?)?.toDouble() ?? 0;
                            final branchQty = _displayedQty(item);

                            return InkWell(
                              borderRadius: BorderRadius.circular(12),
                              onTap: () => _addItem(item),
                              child: Container(
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF18222C),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: Colors.white12),
                                ),
                                child: Column(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      name,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontWeight: FontWeight.bold,
                                        fontSize: 13,
                                      ),
                                    ),
                                    Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceBetween,
                                      children: [
                                        Text(
                                          _canSeeCost
                                              ? cost.toStringAsFixed(2)
                                              : '—',
                                          style: const TextStyle(
                                            color: Colors.amberAccent,
                                            fontWeight: FontWeight.bold,
                                            fontSize: 13.5,
                                          ),
                                        ),
                                        Text(
                                          hasBranch
                                              ? '${_t("الفرع", "Br")}: ${branchQty.toStringAsFixed(branchQty % 1 == 0 ? 0 : 1)} / ${totalQty.toStringAsFixed(totalQty % 1 == 0 ? 0 : 1)}'
                                              : '${_t("الرصيد", "Qty")}: ${totalQty.toStringAsFixed(totalQty % 1 == 0 ? 0 : 1)}',
                                          style: TextStyle(
                                            color: branchQty <= 0 && _isStockOut
                                                ? Colors.orangeAccent
                                                : Colors.tealAccent,
                                            fontSize: 11,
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

  Widget _buildDocumentPanel() {
    final validBranchValue =
        _branches.any((b) => b['id'] == _selectedBranchId)
            ? _selectedBranchId
            : null;
    final validSupplierValue =
        _suppliers.any((s) => s['id'] == _selectedSupplierId)
            ? _selectedSupplierId
            : null;

    return Container(
      decoration: const BoxDecoration(
        color: Color(0xFF141D26),
        border: BorderDirectional(start: BorderSide(color: Colors.white12)),
      ),
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            color: const Color(0xFF18222C),
            child: Column(
              children: [
                if (_branches.isNotEmpty) ...[
                  DropdownButtonFormField<String?>(
                    value: validBranchValue,
                    dropdownColor: const Color(0xFF18222C),
                    isExpanded: true,
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                    decoration: InputDecoration(
                      labelText: _t('الفرع المستهدف', 'Target Branch'),
                      labelStyle: const TextStyle(color: Colors.white70),
                      prefixIcon: const Icon(Icons.store_mall_directory_rounded,
                          color: Colors.cyanAccent, size: 19),
                      isDense: true,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    items: _branches
                        .map(
                          (b) => DropdownMenuItem<String?>(
                            value: b['id'] as String,
                            child: Text(
                              _lc.pick(
                                b['name_ar'] as String?,
                                b['name_en'] as String?,
                              ),
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: _onBranchChanged,
                  ),
                  const SizedBox(height: 8),
                ],
                if (_isPurchase) ...[
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String?>(
                          value: validSupplierValue,
                          dropdownColor: const Color(0xFF18222C),
                          isExpanded: true,
                          style: const TextStyle(
                              color: Colors.white, fontSize: 13),
                          decoration: InputDecoration(
                            labelText: _t('المورد', 'Supplier'),
                            labelStyle: const TextStyle(color: Colors.white70),
                            isDense: true,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          items: [
                            DropdownMenuItem<String?>(
                              value: null,
                              child: Text(_t('مورد نقدي عام', 'General Supplier')),
                            ),
                            ..._suppliers.map(
                              (s) => DropdownMenuItem<String?>(
                                value: s['id'] as String,
                                child: Text(
                                  _lc.pick(
                                    s['name_ar'] as String?,
                                    s['name_en'] as String?,
                                  ),
                                ),
                              ),
                            ),
                          ],
                          onChanged: (v) =>
                              setState(() => _selectedSupplierId = v),
                        ),
                      ),
                      const SizedBox(width: 6),
                      IconButton(
                        tooltip: _t('إضافة مورد جديد', 'Quick Add Supplier'),
                        onPressed: _quickAddSupplier,
                        icon: const Icon(Icons.person_add_alt_1,
                            color: Colors.amber),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: SegmentedButton<String>(
                      segments: [
                        ButtonSegment(
                            value: 'cash', label: Text(_t('كاش', 'Cash'))),
                        ButtonSegment(
                            value: 'credit', label: Text(_t('آجل', 'Credit'))),
                        ButtonSegment(
                            value: 'visa', label: Text(_t('فيزا', 'Visa'))),
                        ButtonSegment(
                          value: 'mastercard',
                          label: Text(_t('ماستركارد', 'Mastercard')),
                        ),
                      ],
                      selected: {_paymentMethod},
                      onSelectionChanged: (s) =>
                          setState(() => _paymentMethod = s.first),
                    ),
                  ),
                ],
              ],
            ),
          ),

          // قائمة البنود
          Expanded(
            child: _lines.isEmpty
                ? Center(
                    child: Text(
                      _t('اختر الأصناف لإضافتها إلى المستند',
                          'Tap items to add them to this document'),
                      style: const TextStyle(color: Colors.white54),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(8),
                    itemCount: _lines.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 6),
                    itemBuilder: (_, idx) {
                      final line = _lines[idx];
                      final exceedsOut =
                          _isStockOut && line.qty > line.availableQty;

                      return InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: () => _editLine(line),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFF18222C),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: exceedsOut
                                  ? Colors.orangeAccent.withValues(alpha: 0.6)
                                  : Colors.white10,
                            ),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      _lc.pick(line.nameAr, line.nameEn),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontWeight: FontWeight.bold,
                                        fontSize: 13,
                                      ),
                                    ),
                                    Text(
                                      _canSeeCost
                                          ? '${line.unitPrice.toStringAsFixed(2)} × ${line.qty.toStringAsFixed(line.qty % 1 == 0 ? 0 : 2)}${exceedsOut ? _t(" (تجاوز المتاح)", " (exceeds stock)") : ""}'
                                          : '${_t("الكمية", "Qty")}: ${line.qty.toStringAsFixed(line.qty % 1 == 0 ? 0 : 2)}',
                                      style: TextStyle(
                                        color: exceedsOut
                                            ? Colors.orangeAccent
                                            : Colors.white60,
                                        fontSize: 11.5,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                icon: const Icon(Icons.remove_circle_outline,
                                    color: Colors.white70, size: 20),
                                onPressed: () {
                                  setState(() {
                                    if (line.qty <= 1) {
                                      _lines.removeAt(idx);
                                    } else {
                                      line.qty -= 1;
                                    }
                                  });
                                },
                              ),
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                icon: const Icon(Icons.add_circle_outline,
                                    color: Colors.tealAccent, size: 20),
                                onPressed: () =>
                                    setState(() => line.qty += 1),
                              ),
                              if (_canSeeCost)
                                SizedBox(
                                  width: 66,
                                  child: Text(
                                    line.lineTotal.toStringAsFixed(2),
                                    textAlign: TextAlign.end,
                                    style: const TextStyle(
                                      color: Colors.amberAccent,
                                      fontWeight: FontWeight.bold,
                                      fontSize: 13,
                                    ),
                                  ),
                                ),
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                icon: const Icon(Icons.delete_outline,
                                    color: Colors.redAccent, size: 19),
                                onPressed: () =>
                                    setState(() => _lines.removeAt(idx)),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),

          // الملخص وأزرار الحفظ
          Container(
            padding: const EdgeInsets.all(12),
            decoration: const BoxDecoration(
              color: Color(0xFF18222C),
              border: Border(top: BorderSide(color: Colors.white12)),
            ),
            child: Column(
              children: [
                if (_isPurchase && _canSeeCost)
                  CheckboxListTile(
                    value: _updateCostOnPurchase,
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    activeColor: Colors.amber.shade700,
                    title: Text(
                      _t(
                        'تحديث سعر تكلفة الصنف بآخر سعر شراء',
                        'Update item cost price with last purchase price',
                      ),
                      style:
                          const TextStyle(color: Colors.white70, fontSize: 12),
                    ),
                    onChanged: (v) =>
                        setState(() => _updateCostOnPurchase = v ?? true),
                  ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      _t('عدد الأصناف: ${_lines.length}',
                          'Items: ${_lines.length}'),
                      style:
                          const TextStyle(color: Colors.white70, fontSize: 13),
                    ),
                    if (_canSeeCost)
                      Text(
                        '${_t("الإجمالي", "Total")}: ${_totalAmount.toStringAsFixed(2)}',
                        style: const TextStyle(
                          color: Colors.amberAccent,
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: _isStockOut
                              ? Colors.orange.shade800
                              : Colors.teal.shade700,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 13),
                        ),
                        onPressed: _isSaving ? null : _saveDocument,
                        icon: _isSaving
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.save_rounded, size: 18),
                        label: Text(
                          _t('اعتماد وحفظ (F9)', 'Confirm & Save (F9)'),
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.redAccent,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 13,
                        ),
                      ),
                      onPressed: () => setState(() => _lines.clear()),
                      child: Text(_t('مسح', 'Clear')),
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

  Widget _buildOperationTab() {
    return LayoutBuilder(
      builder: (_, constraints) {
        if (constraints.maxWidth >= 860) {
          return Row(
            children: [
              Expanded(flex: 6, child: _buildCatalogPanel()),
              SizedBox(width: 420, child: _buildDocumentPanel()),
            ],
          );
        }

        // عرض متجاوب للأندرويد مع زر تبديل بين الأصناف والمستند الحالي
        return Column(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              color: const Color(0xFF141D26),
              child: SegmentedButton<bool>(
                segments: [
                  ButtonSegment(
                    value: false,
                    icon: const Icon(Icons.grid_view_rounded, size: 17),
                    label: Text(_t('الأصناف', 'Items')),
                  ),
                  ButtonSegment(
                    value: true,
                    icon: const Icon(Icons.assignment_rounded, size: 17),
                    label: Text(
                      '${_t("المستند", "Document")} (${_lines.length})',
                    ),
                  ),
                ],
                selected: {_mobileShowDocument},
                onSelectionChanged: (s) =>
                    setState(() => _mobileShowDocument = s.first),
              ),
            ),
            Expanded(
              child: _mobileShowDocument
                  ? _buildDocumentPanel()
                  : _buildCatalogPanel(),
            ),
          ],
        );
      },
    );
  }

  Widget _buildHistoryTab() {
    if (_isLoading) {
      return const Center(
        child: CircularProgressIndicator(color: Colors.amber),
      );
    }
    if (_history.isEmpty) {
      return Center(
        child: Text(
          _t('لا توجد مستندات محفوظة لهذا النوع بعد',
              'No saved documents for this type yet'),
          style: const TextStyle(color: Colors.white54),
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.all(12),
      itemCount: _history.length,
      itemBuilder: (_, idx) {
        final inv = _history[idx];
        final dateRaw = inv['invoice_date'] as String? ?? '';
        final dateLabel = dateRaw.length >= 16
            ? dateRaw.substring(0, 16).replaceFirst('T', ' ')
            : dateRaw;
        final total = (inv['total_amount'] as num?)?.toDouble() ?? 0;
        final partnerName = _lc.pick(
          inv['partner_name_ar'] as String?,
          inv['partner_name_en'] as String?,
        );
        final branchName = _lc.pick(
          inv['branch_name_ar'] as String?,
          inv['branch_name_en'] as String?,
        );

        return Card(
          color: const Color(0xFF18222C),
          margin: const EdgeInsets.only(bottom: 10),
          child: ListTile(
            onTap: () => _showInvoiceDetails(inv),
            leading: CircleAvatar(
              backgroundColor: (_isStockOut ? Colors.orange : Colors.teal)
                  .withValues(alpha: 0.2),
              child: Icon(
                _isStockOut
                    ? Icons.outbox_rounded
                    : (_isPurchase
                        ? Icons.shopping_cart_checkout_rounded
                        : Icons.move_to_inbox_rounded),
                color: _isStockOut ? Colors.orangeAccent : Colors.tealAccent,
              ),
            ),
            title: Row(
              children: [
                Expanded(
                  child: Text(
                    partnerName.isNotEmpty ? partnerName : _modeTitle,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                if (_canSeeCost)
                  Text(
                    total.toStringAsFixed(2),
                    style: const TextStyle(
                      color: Colors.amberAccent,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
              ],
            ),
            subtitle: Text(
              [
                dateLabel,
                if (_isPurchase) (inv['payment_method'] as String? ?? 'cash'),
                if (branchName.isNotEmpty) branchName,
              ].join(' | '),
              style: const TextStyle(color: Colors.white60, fontSize: 12),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Locale>(
      valueListenable: _lc.locale,
      builder: (context, _, __) {
        return Directionality(
          textDirection: _lc.direction,
          child: CallbackShortcuts(
            bindings: <ShortcutActivator, VoidCallback>{
              const SingleActivator(LogicalKeyboardKey.f9): _saveDocument,
            },
            child: Focus(
              child: Scaffold(
                backgroundColor: const Color(0xFF101820),
                appBar: AppBar(
                  backgroundColor: const Color(0xFF18222C),
                  title: Text(_modeTitle, style: const TextStyle(fontSize: 16)),
                  bottom: TabBar(
                    controller: _mainTabs,
                    indicatorColor: Colors.amber,
                    labelColor: Colors.amberAccent,
                    unselectedLabelColor: Colors.white60,
                    tabs: [
                      Tab(
                        icon: const Icon(Icons.edit_document, size: 18),
                        text: _t('مستند جديد', 'New Document'),
                      ),
                      Tab(
                        icon: const Icon(Icons.history_rounded, size: 18),
                        text: _t('السجل (${_history.length})',
                            'History (${_history.length})'),
                      ),
                    ],
                  ),
                ),
                body: TabBarView(
                  controller: _mainTabs,
                  children: [_buildOperationTab(), _buildHistoryTab()],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _StockLine {
  final String itemId;
  final String nameAr;
  final String? nameEn;
  final double availableQty;
  double unitPrice;
  double qty;

  _StockLine({
    required this.itemId,
    required this.nameAr,
    this.nameEn,
    required this.availableQty,
    required this.unitPrice,
    required this.qty,
  });

  double get lineTotal =>
      double.parse((unitPrice * qty).toStringAsFixed(2));
}

class _StockLineEditorDialog extends StatefulWidget {
  final _StockLine line;
  final bool canEditPrice;

  const _StockLineEditorDialog({
    required this.line,
    required this.canEditPrice,
  });

  @override
  State<_StockLineEditorDialog> createState() => _StockLineEditorDialogState();
}

class _StockLineEditorDialogState extends State<_StockLineEditorDialog> {
  final _lc = LocaleController.instance;
  late final TextEditingController _qtyCtrl;
  late final TextEditingController _priceCtrl;
  String? _error;

  String _t(String ar, String en) => _lc.isArabic ? ar : en;

  @override
  void initState() {
    super.initState();
    _qtyCtrl = TextEditingController(
      text: widget.line.qty
          .toStringAsFixed(widget.line.qty % 1 == 0 ? 0 : 2),
    );
    _priceCtrl = TextEditingController(
      text: widget.line.unitPrice.toStringAsFixed(2),
    );
  }

  @override
  void dispose() {
    _qtyCtrl.dispose();
    _priceCtrl.dispose();
    super.dispose();
  }

  void _apply() {
    final qty =
        double.tryParse(_qtyCtrl.text.trim().replaceAll(',', '.')) ?? 0.0;
    if (qty <= 0) {
      setState(() => _error = _t(
            'الكمية يجب أن تكون أكبر من صفر',
            'Quantity must be greater than zero',
          ));
      return;
    }

    widget.line.qty = qty;
    if (widget.canEditPrice) {
      final parsedPrice =
          double.tryParse(_priceCtrl.text.trim().replaceAll(',', '.')) ??
              widget.line.unitPrice;
      widget.line.unitPrice =
          (parsedPrice.clamp(0.0, double.infinity)).toDouble();
    }
    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: _lc.direction,
      child: AlertDialog(
        backgroundColor: const Color(0xFF18222C),
        title: Text(
          _lc.pick(widget.line.nameAr, widget.line.nameEn),
          style: const TextStyle(color: Colors.white, fontSize: 16),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _qtyCtrl,
              autofocus: true,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              style: const TextStyle(color: Colors.white),
              decoration: InputDecoration(
                labelText: _t('الكمية', 'Quantity'),
                labelStyle: const TextStyle(color: Colors.white70),
                errorText: _error,
              ),
            ),
            if (widget.canEditPrice) ...[
              const SizedBox(height: 10),
              TextField(
                controller: _priceCtrl,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                style: const TextStyle(color: Colors.amberAccent),
                decoration: InputDecoration(
                  labelText: _t('سعر الوحدة (التكلفة)', 'Unit Cost Price'),
                  labelStyle: const TextStyle(color: Colors.white70),
                ),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(_t('إلغاء', 'Cancel'),
                style: const TextStyle(color: Colors.white54)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.amber.shade700,
              foregroundColor: Colors.black,
            ),
            onPressed: _apply,
            child: Text(_t('تطبيق', 'Apply')),
          ),
        ],
      ),
    );
  }
}

class _QuickSupplierDialog extends StatefulWidget {
  final String tenantId;
  final Future<void> Function(Map<String, dynamic> row) onCreate;

  const _QuickSupplierDialog({
    required this.tenantId,
    required this.onCreate,
  });

  @override
  State<_QuickSupplierDialog> createState() => _QuickSupplierDialogState();
}

class _QuickSupplierDialogState extends State<_QuickSupplierDialog> {
  final _lc = LocaleController.instance;
  final _nameArCtrl = TextEditingController();
  final _nameEnCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  bool _saving = false;
  String? _error;

  String _t(String ar, String en) => _lc.isArabic ? ar : en;

  @override
  void dispose() {
    _nameArCtrl.dispose();
    _nameEnCtrl.dispose();
    _phoneCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final nameAr = _nameArCtrl.text.trim();
    if (nameAr.isEmpty) {
      setState(() => _error = _t('أدخل اسم المورد', 'Enter supplier name'));
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    final id = LocalDatabase.instance.generateUuidV4();
    try {
      await widget.onCreate({
        'id': id,
        'tenant_id': widget.tenantId,
        'partner_type': 'supplier',
        'name_ar': nameAr,
        'name_en': _nameEnCtrl.text.trim().isEmpty
            ? null
            : _nameEnCtrl.text.trim(),
        'phone':
            _phoneCtrl.text.trim().isEmpty ? null : _phoneCtrl.text.trim(),
        'balance': 0.0,
      });
      if (!mounted) return;
      Navigator.pop(context, id);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: _lc.direction,
      child: AlertDialog(
        backgroundColor: const Color(0xFF18222C),
        title: Text(
          _t('إضافة مورد سريع', 'Quick Add Supplier'),
          style: const TextStyle(color: Colors.white),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _nameArCtrl,
              autofocus: true,
              style: const TextStyle(color: Colors.white),
              decoration: InputDecoration(
                labelText: _t('اسم المورد (عربي) *', 'Supplier Name (AR) *'),
                labelStyle: const TextStyle(color: Colors.white70),
                errorText: _error,
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _nameEnCtrl,
              textDirection: TextDirection.ltr,
              style: const TextStyle(color: Colors.white),
              decoration: InputDecoration(
                labelText: _t('الاسم (إنجليزي)', 'Name (EN)'),
                labelStyle: const TextStyle(color: Colors.white70),
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _phoneCtrl,
              keyboardType: TextInputType.phone,
              textDirection: TextDirection.ltr,
              style: const TextStyle(color: Colors.white),
              decoration: InputDecoration(
                labelText: _t('رقم الهاتف', 'Phone'),
                labelStyle: const TextStyle(color: Colors.white70),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.pop(context),
            child: Text(_t('إلغاء', 'Cancel'),
                style: const TextStyle(color: Colors.white54)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.amber.shade700,
              foregroundColor: Colors.black,
            ),
            onPressed: _saving ? null : _submit,
            child: Text(_t('حفظ', 'Save')),
          ),
        ],
      ),
    );
  }
}
