import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:sqflite/sqflite.dart';
import '../../core/i18n/app_localizations.dart';
import '../../core/local_db/local_database.dart';
import '../../core/sync_engine/sync_engine.dart';
import '../permissions/staff_permissions_screen.dart';
import '../pos_sales/pos_print_bridge.dart';
import '../reports/reports_print_service.dart';
import '../settings/printer_config_service.dart';
import '../settings/printer_settings_screen.dart';

class _CsvParsedRow {
  final String nameAr;
  final String nameEn;
  final String barcode;
  final String groupName;
  final String subDepartment;
  final double costPrice;
  final double salePrice;
  final double currentQty;
  final double reorderLevel;
  final String expiryDate;
  final bool isUpdate;

  const _CsvParsedRow({
    required this.nameAr,
    required this.nameEn,
    required this.barcode,
    required this.groupName,
    required this.subDepartment,
    required this.costPrice,
    required this.salePrice,
    required this.currentQty,
    required this.reorderLevel,
    required this.expiryDate,
    required this.isUpdate,
  });
}

class ItemsScreen extends StatefulWidget {
  final Map<String, dynamic> activationRecord;
  final StaffSession staffSession;
  final SyncEngine syncEngine;
  final bool startOnGroupsTab;
  final bool inquiryOnly;

  const ItemsScreen({
    super.key,
    required this.activationRecord,
    required this.staffSession,
    required this.syncEngine,
    this.startOnGroupsTab = false,
    this.inquiryOnly = false,
  });

  @override
  State<ItemsScreen> createState() => _ItemsScreenState();
}

class _ItemsScreenState extends State<ItemsScreen>
    with TickerProviderStateMixin {
  final _localDb = LocalDatabase.instance;
  final _lc = LocaleController.instance;
  final _rng = Random.secure();
  final _searchCtrl = TextEditingController();

  late TabController _tabCtrl;

  bool _loading = true;
  bool _busy = false;
  bool _onlyLowStock = false;
  bool _onlyExpiring = false;
  bool _onlyNoBarcode = false;

  String _searchText = '';
  String? _filterGroupId;
  String? _filterSubDept;

  PrinterSettings _printerSettings = const PrinterSettings();
  List> _items = [];
  List> _groups = [];
  List> _branches = [];
  List> _branchStocks = [];
  Set<String> _itemCols = {};
  Set<String> _groupCols = {};

  /// قائمة انتظار طباعة ملصقات الباركود المجمّعة (itemId -> BarcodeLabelItem)
  final Map<String, BarcodeLabelItem> _printQueue = {};

  String get _tenantId => widget.activationRecord['id']?.toString() ?? '';
  String get _currency => _printerSettings.receiptCurrency.trim();
  bool get _canManageAll =>
      !widget.inquiryOnly && widget.staffSession.isManager;
  bool get _canEditPrice =>
      !widget.inquiryOnly &&
      (widget.staffSession.isManager || widget.staffSession.canEditPrice);
  bool get _canSeeCost =>
      widget.staffSession.isManager || widget.staffSession.canViewReports;
  bool get _showGroupsTab => !widget.inquiryOnly;

  String _t(String ar, String en) => _lc.isArabic ? ar : en;

  @override
  void initState() {
    super.initState();
    _initTabController();
    _loadAll();
  }

  void _onTabChanged() {
    if (mounted) setState(() {});
  }

  void _initTabController() {
    final len = _showGroupsTab ? 3 : 2;
    final initial = (_showGroupsTab && widget.startOnGroupsTab) ? 1 : 0;
    _tabCtrl = TabController(
      length: len,
      initialIndex: initial,
      vsync: this,
    );
    _tabCtrl.addListener(_onTabChanged);
  }

  @override
  void didUpdateWidget(covariant ItemsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.inquiryOnly != widget.inquiryOnly) {
      _tabCtrl.removeListener(_onTabChanged);
      _tabCtrl.dispose();
      _initTabController();
    } else if (oldWidget.startOnGroupsTab != widget.startOnGroupsTab &&
        _showGroupsTab &&
        widget.startOnGroupsTab) {
      _tabCtrl.animateTo(1);
    }
  }

  @override
  void dispose() {
    _tabCtrl.removeListener(_onTabChanged);
    _tabCtrl.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  // ===================== أدوات مساعدة =====================

  double _d(Object? v) =>
      (v as num?)?.toDouble() ?? _parseNumber(v?.toString() ?? '') ?? 0.0;

  double? _parseNumber(String raw) {
    var s = raw.trim();
    if (s.isEmpty) return null;
    const ar = '٠١٢٣٤٥٦٧٨٩';
    const fa = '۰۱۲۳۴۵۶۷۸۹';
    final buf = StringBuffer();
    for (final ch in s.split('')) {
      final iAr = ar.indexOf(ch);
      final iFa = fa.indexOf(ch);
      if (iAr >= 0) {
        buf.write(iAr);
      } else if (iFa >= 0) {
        buf.write(iFa);
      } else if (ch == '٫') {
        buf.write('.');
      } else if (ch == '٬') {
        continue;
      } else {
        buf.write(ch);
      }
    }
    s = buf.toString();
    if (s.contains(',') && !s.contains('.')) {
      final parts = s.split(',');
      if (parts.length == 2 && parts[1].length <= 3) {
        s = s.replaceAll(',', '.');
      } else {
        s = s.replaceAll(',', '');
      }
    } else {
      s = s.replaceAll(',', '');
    }
    return double.tryParse(s);
  }

  String _fmtMoney(double v) {
    final s = v.toStringAsFixed(2);
    return _currency.isEmpty ? s : '$s $_currency';
  }

  String _fmtQty(double v) {
    if ((v - v.roundToDouble()).abs() < 0.001) {
      return v.round().toString();
    }
    return v.toStringAsFixed(2);
  }

  String _genUuidV4() {
    final b = List<int>.generate(16, (_) => _rng.nextInt(256));
    b[6] = (b[6] & 0x0f) | 0x40;
    b[8] = (b[8] & 0x3f) | 0x80;
    String h(int i) => b[i].toRadixString(16).padLeft(2, '0');
    return '${h(0)}${h(1)}${h(2)}${h(3)}-'
        '${h(4)}${h(5)}-'
        '${h(6)}${h(7)}-'
        '${h(8)}${h(9)}-'
        '${h(10)}${h(11)}${h(12)}${h(13)}${h(14)}${h(15)}';
  }

  Future<Set<String>> _getCols(DatabaseExecutor executor, String table) async {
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

  Future<void> _notifySyncCount() async {
    try {
      await widget.syncEngine.refreshPendingCount();
    } catch (_) {}
  }

  Map<String, dynamic>? _findGroupById(String? id) {
    if (id == null || id.isEmpty) return null;
    for (final g in _groups) {
      if (g['id']?.toString() == id) return g;
    }
    return null;
  }

  String _groupName(String? id) {
    final g = _findGroupById(id);
    if (g == null) return _t('بدون مجموعة', 'Ungrouped');
    return _lc.pick(g['name_ar'] as String?, g['name_en'] as String?);
  }

  String _itemName(Map<String, dynamic> it) =>
      _lc.pick(it['name_ar'] as String?, it['name_en'] as String?);

  bool _isLowStock(Map<String, dynamic> it) {
    final qty = _d(it['current_qty']);
    final reorder = _d(it['reorder_level']);
    return reorder > 0 ? qty <= reorder : qty <= 0;
  }

  int? _daysToExpiry(Map<String, dynamic> it) {
    final raw = (it['expiry_date']?.toString() ?? '').trim();
    if (raw.length < 10) return null;
    final dt = DateTime.tryParse(raw.substring(0, 10));
    if (dt == null) return null;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    return dt.difference(today).inDays;
  }

  bool _isExpiringSoon(Map<String, dynamic> it) {
    final days = _daysToExpiry(it);
    return days != null && days <= 30;
  }

  bool _hasBarcode(Map<String, dynamic> it) =>
      (it['barcode']?.toString() ?? '').trim().isNotEmpty;

  // ===================== التحميل من SQLite =====================

  Future<void> _loadAll() async {
    if (!mounted) return;
    setState(() => _loading = true);
    try {
      final settings = await PrinterConfigService.loadSettings();
      final db = await _localDb.database;

      final iCols = await _getCols(db, 'items');
      final gCols = await _getCols(db, 'item_groups');
      final bCols = await _getCols(db, 'branches');
      final bsCols = await _getCols(db, 'branch_stock');

      List> groups = [];
      if (gCols.isNotEmpty) {
        final hasT = gCols.contains('tenant_id');
        groups = List>.from(
          await db.query(
            'item_groups',
            where: hasT ? 'tenant_id = ?' : null,
            whereArgs: hasT ? [_tenantId] : null,
            orderBy: gCols.contains('name_ar') ? 'name_ar ASC' : null,
          ),
        );
      }

      List> items = [];
      if (iCols.isNotEmpty) {
        final hasT = iCols.contains('tenant_id');
        items = List>.from(
          await db.query(
            'items',
            where: hasT ? 'tenant_id = ?' : null,
            whereArgs: hasT ? [_tenantId] : null,
            orderBy: iCols.contains('name_ar') ? 'name_ar ASC' : null,
          ),
        );
      }

      List> branches = [];
      if (bCols.isNotEmpty) {
        final hasT = bCols.contains('tenant_id');
        branches = List>.from(
          await db.query(
            'branches',
            where: hasT ? 'tenant_id = ?' : null,
            whereArgs: hasT ? [_tenantId] : null,
          ),
        );
      }

      List> branchStocks = [];
      if (bsCols.isNotEmpty) {
        branchStocks = List>.from(
          await db.query('branch_stock'),
        );
      }

      // مزامنة بيانات قائمة الباركود إن تغير سعر أو اسم الصنف
      final byId = {for (final it in items) it['id']?.toString() ?? '': it};
      final staleKeys = <String>[];
      for (final entry in _printQueue.entries.toList()) {
        final fresh = byId[entry.key];
        if (fresh == null || !_hasBarcode(fresh)) {
          staleKeys.add(entry.key);
        } else {
          final exp = (fresh['expiry_date']?.toString() ?? '').trim();
          _printQueue[entry.key] = BarcodeLabelItem(
            id: entry.key,
            name: _itemName(fresh),
            barcode: fresh['barcode']?.toString().trim() ?? '',
            price: _d(fresh['sale_price']),
            expiryDate: exp.isEmpty ? null : exp,
            copies: entry.value.copies,
          );
        }
      }
      for (final k in staleKeys) {
        _printQueue.remove(k);
      }

      if (!mounted) return;
      setState(() {
        _printerSettings = settings;
        _itemCols = iCols;
        _groupCols = gCols;
        _groups = groups;
        _items = items;
        _branches = branches;
        _branchStocks = branchStocks;
        if (_filterGroupId != null && _findGroupById(_filterGroupId) == null) {
          _filterGroupId = null;
        }
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      _showMsg(_t('خطأ في تحميل الأصناف: $e', 'Load error: $e'), isError: true);
    }
  }

  List<String> get _subDepartments {
    final set = <String>{};
    for (final it in _items) {
      final s = (it['sub_department']?.toString() ?? '').trim();
      if (s.isNotEmpty) set.add(s);
    }
    final list = set.toList()..sort();
    return list;
  }

  List> get _filteredItems {
    final q = _searchText.trim().toLowerCase();
    return _items.where((it) {
      if (_filterGroupId != null &&
          it['group_id']?.toString() != _filterGroupId) {
        return false;
      }
      if (_filterSubDept != null &&
          (it['sub_department']?.toString() ?? '').trim() != _filterSubDept) {
        return false;
      }
      if (_onlyLowStock && !_isLowStock(it)) return false;
      if (_onlyExpiring && !_isExpiringSoon(it)) return false;
      if (_onlyNoBarcode && _hasBarcode(it)) return false;
      if (q.isEmpty) return true;
      final nAr = (it['name_ar']?.toString() ?? '').toLowerCase();
      final nEn = (it['name_en']?.toString() ?? '').toLowerCase();
      final bc = (it['barcode']?.toString() ?? '').toLowerCase();
      final grp = _groupName(it['group_id']?.toString()).toLowerCase();
      final sub = (it['sub_department']?.toString() ?? '').toLowerCase();
      return nAr.contains(q) ||
          nEn.contains(q) ||
          bc.contains(q) ||
          grp.contains(q) ||
          sub.contains(q);
    }).toList();
  }

  // ===================== إضافة / تعديل / حذف الصنف =====================

  Future<void> _openItemDialog({Map<String, dynamic>? existing}) async {
    final existingItem = existing;
    final isEdit = existingItem != null;
    final priceOnlyMode = isEdit && !_canManageAll && _canEditPrice;

    if (!isEdit && !_canManageAll) {
      _showMsg(_t('إضافة الأصناف متاحة للمدير فقط', 'Manager only'),
          isError: true);
      return;
    }
    if (isEdit && !_canManageAll && !_canEditPrice) {
      _showMsg(_t('لا تملك صلاحية تعديل الصنف', 'Permission denied'),
          isError: true);
      return;
    }

    var nameAr = existingItem?['name_ar']?.toString() ?? '';
    var nameEn = existingItem?['name_en']?.toString() ?? '';
    var groupId = existingItem?['group_id']?.toString() ?? '';
    var subDept = existingItem?['sub_department']?.toString() ?? '';
    var barcode = existingItem?['barcode']?.toString() ?? '';
    var costStr = existingItem != null
        ? _d(existingItem['cost_price']).toStringAsFixed(2)
        : '0';
    var saleStr = existingItem != null
        ? _d(existingItem['sale_price']).toStringAsFixed(2)
        : '0';
    var qtyStr = existingItem != null
        ? _fmtQty(_d(existingItem['current_qty']))
        : '0';
    var reorderStr = existingItem != null
        ? _fmtQty(_d(existingItem['reorder_level']))
        : '5';
    var expiryDate = (existingItem?['expiry_date']?.toString() ?? '').trim();
    if (expiryDate.length > 10) expiryDate = expiryDate.substring(0, 10);

    final barcodeCtrl = TextEditingController(text: barcode);
    final itemIdForBranch = existingItem?['id']?.toString() ?? '';
    final itemBranchRows = existingItem != null
        ? _branchStocks
            .where((bs) => bs['item_id']?.toString() == itemIdForBranch)
            .toList()
        : >[];

    final save = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: _lc.direction,
        child: StatefulBuilder(
          builder: (ctx, setDlg) {
            final cost = _parseNumber(costStr) ?? 0.0;
            final sale = _parseNumber(saleStr) ?? 0.0;
            final profit = sale - cost;
            final margin = sale > 0 ? (profit / sale) * 100 : 0.0;
            final validEan = barcode.trim().isNotEmpty &&
                PrinterConfigService.isValidEan13(barcode.trim());

            return AlertDialog(
              backgroundColor: const Color(0xFF18222C),
              title: Text(
                priceOnlyMode
                    ? _t('تعديل سعر البيع', 'Edit Sale Price')
                    : (isEdit
                        ? _t('تعديل بطاقة الصنف', 'Edit Item Card')
                        : _t('إضافة صنف جديد', 'Add New Item')),
                style: const TextStyle(color: Colors.amberAccent, fontSize: 15),
              ),
              content: SizedBox(
                width: 440,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextFormField(
                        initialValue: nameAr,
                        enabled: !priceOnlyMode,
                        style: const TextStyle(color: Colors.white),
                        decoration:
                            _inputDeco(_t('اسم الصنف (عربي) *', 'Name AR *')),
                        onChanged: (v) => nameAr = v,
                      ),
                      if (_itemCols.contains('name_en')) ...[
                        const SizedBox(height: 10),
                        TextFormField(
                          initialValue: nameEn,
                          enabled: !priceOnlyMode,
                          textDirection: TextDirection.ltr,
                          style: const TextStyle(color: Colors.white),
                          decoration:
                              _inputDeco(_t('اسم الصنف (إنجليزي)', 'Name EN')),
                          onChanged: (v) => nameEn = v,
                        ),
                      ],
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              value: _groups.any((g) =>
                                      g['id']?.toString() == groupId)
                                  ? groupId
                                  : '',
                              isExpanded: true,
                              dropdownColor: const Color(0xFF18222C),
                              style: const TextStyle(
                                  color: Colors.white, fontSize: 13),
                              decoration:
                                  _inputDeco(_t('المجموعة', 'Item Group')),
                              items: [
                                DropdownMenuItem(
                                  value: '',
                                  child: Text(_t('بدون مجموعة', 'None')),
                                ),
                                ..._groups.map(
                                  (g) => DropdownMenuItem(
                                    value: g['id']?.toString() ?? '',
                                    child: Text(
                                      _lc.pick(g['name_ar'] as String?,
                                          g['name_en'] as String?),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ),
                              ],
                              onChanged: priceOnlyMode
                                  ? null
                                  : (v) => setDlg(() => groupId = v ?? ''),
                            ),
                          ),
                          if (!priceOnlyMode)
                            IconButton(
                              tooltip: _t('مجموعة جديدة', 'New Group'),
                              onPressed: () async {
                                final newId = await _openGroupDialog();
                                if (newId != null) {
                                  setDlg(() => groupId = newId);
                                }
                              },
                              icon: const Icon(
                                Icons.create_new_folder_outlined,
                                color: Colors.amberAccent,
                              ),
                            ),
                        ],
                      ),
                      if (_itemCols.contains('sub_department')) ...[
                        const SizedBox(height: 10),
                        TextFormField(
                          initialValue: subDept,
                          enabled: !priceOnlyMode,
                          style: const TextStyle(color: Colors.white),
                          decoration: _inputDeco(_t(
                              'القسم الفرعي (هواتف / صيانة / إكسسوارات...)',
                              'Sub-department')),
                          onChanged: (v) => subDept = v,
                        ),
                      ],
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: barcodeCtrl,
                              enabled: !priceOnlyMode,
                              textDirection: TextDirection.ltr,
                              style: const TextStyle(color: Colors.cyanAccent),
                              decoration: _inputDeco(
                                _t('الباركود (EAN-13 / Code128)', 'Barcode'),
                              ).copyWith(
                                suffixIcon: barcode.trim().isEmpty
                                    ? null
                                    : Icon(
                                        validEan
                                            ? Icons.verified_rounded
                                            : Icons.qr_code_2_rounded,
                                        size: 18,
                                        color: validEan
                                            ? Colors.tealAccent
                                            : Colors.white54,
                                      ),
                              ),
                              onChanged: (v) => setDlg(() => barcode = v),
                            ),
                          ),
                          if (!priceOnlyMode) ...[
                            const SizedBox(width: 6),
                            Tooltip(
                              message: _t(
                                  'توليد باركود EAN-13 تلقائي',
                                  'Generate EAN-13'),
                              child: ElevatedButton.icon(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: Colors.cyan.shade700,
                                  foregroundColor: Colors.black,
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 10, vertical: 12),
                                ),
                                onPressed: () {
                                  final gen = _generateUniqueEan13();
                                  barcodeCtrl.text = gen;
                                  setDlg(() => barcode = gen);
                                },
                                icon: const Icon(Icons.auto_fix_high, size: 16),
                                label: Text(_t('توليد', 'Gen'),
                                    style: const TextStyle(fontSize: 11.5)),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          if (_canSeeCost)
                            Expanded(
                              child: TextFormField(
                                initialValue: costStr,
                                enabled: !priceOnlyMode,
                                textDirection: TextDirection.ltr,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                  decimal: true,
                                ),
                                style: const TextStyle(color: Colors.white),
                                decoration:
                                    _inputDeco(_t('سعر التكلفة', 'Cost Price')),
                                onChanged: (v) => setDlg(() => costStr = v),
                              ),
                            ),
                          if (_canSeeCost) const SizedBox(width: 8),
                          Expanded(
                            child: TextFormField(
                              initialValue: saleStr,
                              textDirection: TextDirection.ltr,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                decimal: true,
                              ),
                              style: const TextStyle(
                                color: Colors.amberAccent,
                                fontWeight: FontWeight.bold,
                              ),
                              decoration:
                                  _inputDeco(_t('سعر البيع *', 'Sale Price *')),
                              onChanged: (v) => setDlg(() => saleStr = v),
                            ),
                          ),
                        ],
                      ),
                      if (_canSeeCost && sale > 0) ...[
                        const SizedBox(height: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(
                            color: const Color(0xFF101820),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                _t('الربح للوحدة / الهامش:', 'Profit / Margin:'),
                                style: const TextStyle(
                                    color: Colors.white54, fontSize: 11.5),
                              ),
                              Text(
                                '${_fmtMoney(profit)} (${margin.toStringAsFixed(1)}%)',
                                style: TextStyle(
                                  color: profit >= 0
                                      ? Colors.tealAccent
                                      : Colors.redAccent,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              initialValue: qtyStr,
                              enabled: !priceOnlyMode,
                              textDirection: TextDirection.ltr,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                decimal: true,
                                signed: true,
                              ),
                              style: const TextStyle(color: Colors.white),
                              decoration: _inputDeco(
                                  _t('الكمية الحالية', 'Current Qty')),
                              onChanged: (v) => qtyStr = v,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextFormField(
                              initialValue: reorderStr,
                              enabled: !priceOnlyMode,
                              textDirection: TextDirection.ltr,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                decimal: true,
                              ),
                              style: const TextStyle(color: Colors.white),
                              decoration:
                                  _inputDeco(_t('حد إعادة الطلب', 'Reorder')),
                              onChanged: (v) => reorderStr = v,
                            ),
                          ),
                        ],
                      ),
                      if (_itemCols.contains('expiry_date')) ...[
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: Colors.cyanAccent,
                                  side: const BorderSide(
                                      color: Colors.white24),
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 10, vertical: 12),
                                ),
                                onPressed: priceOnlyMode
                                    ? null
                                    : () async {
                                        final init = DateTime.tryParse(
                                              expiryDate,
                                            ) ??
                                            DateTime.now().add(
                                              const Duration(days: 180),
                                            );
                                        final picked = await showDatePicker(
                                          context: ctx,
                                          initialDate: init,
                                          firstDate: DateTime(2020),
                                          lastDate: DateTime(2040),
                                        );
                                        if (picked != null) {
                                          setDlg(() {
                                            expiryDate = picked
                                                .toIso8601String()
                                                .substring(0, 10);
                                          });
                                        }
                                      },
                                icon: const Icon(Icons.event_rounded, size: 17),
                                label: Text(
                                  expiryDate.isEmpty
                                      ? _t('تاريخ الانتهاء (اختياري)',
                                          'Expiry Date (Optional)')
                                      : '${_t("الصلاحية:", "Expiry:")} $expiryDate',
                                  style: const TextStyle(fontSize: 12),
                                ),
                              ),
                            ),
                            if (!priceOnlyMode && expiryDate.isNotEmpty)
                              IconButton(
                                tooltip: _t('مسح التاريخ', 'Clear Date'),
                                onPressed: () =>
                                    setDlg(() => expiryDate = ''),
                                icon: const Icon(Icons.close,
                                    color: Colors.white54, size: 18),
                              ),
                          ],
                        ),
                      ],
                      if (itemBranchRows.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: const Color(0xFF101820),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _t('رصيد الفروع:', 'Branch Stock:'),
                                style: const TextStyle(
                                    color: Colors.amberAccent,
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.bold),
                              ),
                              const SizedBox(height: 4),
                              ...itemBranchRows.map((bs) {
                                final bId = bs['branch_id']?.toString() ?? '';
                                final br = _branches
                                    .cast?>()
                                    .firstWhere(
                                      (b) => b?['id']?.toString() == bId,
                                      orElse: () => null,
                                    );
                                final bName = br != null
                                    ? _lc.pick(br['name_ar'] as String?,
                                        br['name_en'] as String?)
                                    : bId;
                                return Padding(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 1.5),
                                  child: Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      Text(bName,
                                          style: const TextStyle(
                                              color: Colors.white70,
                                              fontSize: 11.5)),
                                      Text(
                                          _fmtQty(
                                              _d(bs['qty'] ?? bs['current_qty'])),
                                          style: const TextStyle(
                                              color: Colors.tealAccent,
                                              fontWeight: FontWeight.bold,
                                              fontSize: 11.5)),
                                    ],
                                  ),
                                );
                              }),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: Text(_t('إلغاء', 'Cancel'),
                      style: const TextStyle(color: Colors.white60)),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.amber.shade700,
                    foregroundColor: Colors.black,
                  ),
                  onPressed: () => Navigator.pop(ctx, true),
                  child: Text(_t('حفظ', 'Save')),
                ),
              ],
            );
          },
        ),
      ),
    );

    barcodeCtrl.dispose();
    if (save != true || !mounted) return;

    final salePrice = _parseNumber(saleStr) ?? -1;
    if (salePrice < 0) {
      _showMsg(_t('سعر البيع غير صحيح', 'Invalid sale price'), isError: true);
      return;
    }

    if (!priceOnlyMode && nameAr.trim().isEmpty && nameEn.trim().isEmpty) {
      _showMsg(_t('يرجى إدخال اسم الصنف', 'Item name is required'),
          isError: true);
      return;
    }

    final cleanBarcode = barcode.trim();
    if (!priceOnlyMode && cleanBarcode.isNotEmpty) {
      final dup = _items.any((it) =>
          it['id']?.toString() != existingItem?['id']?.toString() &&
          (it['barcode']?.toString().trim() ?? '') == cleanBarcode);
      if (dup) {
        _showMsg(
          _t('الباركود "$cleanBarcode" مستخدم لصنف آخر بالفعل',
              'Barcode "$cleanBarcode" already exists'),
          isError: true,
        );
        return;
      }
    }

    try {
      final db = await _localDb.database;
      final cols = await _getCols(db, 'items');
      final nowIso = DateTime.now().toIso8601String();
      final id =
          existingItem != null ? existingItem['id'].toString() : _genUuidV4();

      final row = priceOnlyMode
          ? <String, Object?>{
              if (cols.contains('sale_price')) 'sale_price': salePrice,
              if (cols.contains('updated_at')) 'updated_at': nowIso,
              if (cols.contains('sync_status')) 'sync_status': 'pending',
              if (cols.contains('is_synced')) 'is_synced': 0,
            }
          : <String, Object?>{
              if (existingItem == null) 'id': id,
              if (cols.contains('tenant_id')) 'tenant_id': _tenantId,
              if (cols.contains('group_id'))
                'group_id': groupId.isEmpty ? null : groupId,
              if (cols.contains('sub_department'))
                'sub_department': subDept.trim(),
              if (cols.contains('barcode')) 'barcode': cleanBarcode,
              if (cols.contains('name_ar'))
                'name_ar':
                    nameAr.trim().isNotEmpty ? nameAr.trim() : nameEn.trim(),
              if (cols.contains('name_en'))
                'name_en':
                    nameEn.trim().isNotEmpty ? nameEn.trim() : nameAr.trim(),
              if (cols.contains('cost_price') && _canSeeCost)
                'cost_price': (_parseNumber(costStr) ?? 0.0).clamp(0.0, 1e12),
              if (cols.contains('sale_price')) 'sale_price': salePrice,
              if (cols.contains('current_qty'))
                'current_qty': _parseNumber(qtyStr) ?? 0.0,
              if (cols.contains('reorder_level'))
                'reorder_level':
                    (_parseNumber(reorderStr) ?? 0.0).clamp(0.0, 1e9),
              if (cols.contains('expiry_date'))
                'expiry_date': expiryDate.isEmpty ? null : expiryDate,
              if (existingItem == null && cols.contains('created_at'))
                'created_at': nowIso,
              if (cols.contains('updated_at')) 'updated_at': nowIso,
              if (cols.contains('sync_status')) 'sync_status': 'pending',
              if (cols.contains('is_synced')) 'is_synced': 0,
            };

      if (existingItem != null) {
        final whereParts = <String>['id = ?'];
        final whereArgs = <Object?>[id];
        if (cols.contains('tenant_id')) {
          whereParts.add('tenant_id = ?');
          whereArgs.add(_tenantId);
        }
        await db.update(
          'items',
          row,
          where: whereParts.join(' AND '),
          whereArgs: whereArgs,
        );
      } else {
        await db.insert(
          'items',
          row,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }

      await _notifySyncCount();
      await _loadAll();
      _showMsg(existingItem != null
          ? _t('تم تحديث الصنف بنجاح', 'Item updated')
          : _t('تمت إضافة الصنف بنجاح', 'Item added'));
    } catch (e) {
      _showMsg(_t('تعذر حفظ الصنف: $e', 'Save failed: $e'), isError: true);
    }
  }
  String _generateUniqueEan13() {
    final existingCodes = _items
        .map((e) => (e['barcode']?.toString() ?? '').trim())
        .where((s) => s.isNotEmpty)
        .toSet();
    for (var i = 0; i < 30; i++) {
      final candidate = PrinterConfigService.generateEan13Barcode();
      if (!existingCodes.contains(candidate)) return candidate;
    }
    return PrinterConfigService.generateEan13Barcode();
  }

  Future<void> _deleteItem(Map<String, dynamic> it) async {
    if (!_canManageAll) return;
    final id = it['id']?.toString() ?? '';
    try {
      final db = await _localDb.database;
      final invItemsCols = await _getCols(db, 'invoice_items');
      if (invItemsCols.contains('item_id')) {
        final ref = await db.query(
          'invoice_items',
          columns: ['item_id'],
          where: 'item_id = ?',
          whereArgs: [id],
          limit: 1,
        );
        if (ref.isNotEmpty) {
          _showMsg(
            _t(
              'لا يمكن حذف صنف مرتبط بفواتير سابقة للحفاظ على دقة التقارير',
              'Cannot delete item referenced in invoices',
            ),
            isError: true,
          );
          return;
        }
      }

      if (!mounted) return;
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => Directionality(
          textDirection: _lc.direction,
          child: AlertDialog(
            backgroundColor: const Color(0xFF18222C),
            title: Text(
              _t('تأكيد حذف الصنف', 'Confirm Delete'),
              style: const TextStyle(color: Colors.redAccent),
            ),
            content: Text(
              _t(
                'هل تريد حذف "${_itemName(it)}" نهائياً؟',
                'Delete "${_itemName(it)}" permanently?',
              ),
              style: const TextStyle(color: Colors.white70),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(_t('إلغاء', 'Cancel'),
                    style: const TextStyle(color: Colors.white60)),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.red.shade700,
                ),
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(_t('حذف', 'Delete')),
              ),
            ],
          ),
        ),
      );
      if (ok != true || !mounted) return;

      final whereParts = <String>['id = ?'];
      final whereArgs = <Object?>[id];
      if (_itemCols.contains('tenant_id')) {
        whereParts.add('tenant_id = ?');
        whereArgs.add(_tenantId);
      }
      await db.transaction((txn) async {
        final bsCols = await _getCols(txn, 'branch_stock');
        if (bsCols.contains('item_id')) {
          await txn.delete('branch_stock',
              where: 'item_id = ?', whereArgs: [id]);
        }
        await txn.delete(
          'items',
          where: whereParts.join(' AND '),
          whereArgs: whereArgs,
        );
      });

      _printQueue.remove(id);
      await _notifySyncCount();
      await _loadAll();
      _showMsg(_t('تم حذف الصنف', 'Item deleted'));
    } catch (e) {
      _showMsg(_t('تعذر الحذف: $e', 'Delete failed: $e'), isError: true);
    }
  }

  // ===================== إضافة / تعديل / حذف المجموعات =====================

  Future<String?> _openGroupDialog({Map<String, dynamic>? existing}) async {
    if (!_canManageAll) return null;
    final existingGroup = existing;
    var nameAr = existingGroup?['name_ar']?.toString() ?? '';
    var nameEn = existingGroup?['name_en']?.toString() ?? '';

    final save = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: _lc.direction,
        child: AlertDialog(
          backgroundColor: const Color(0xFF18222C),
          title: Text(
            existingGroup != null
                ? _t('تعديل المجموعة', 'Edit Group')
                : _t('إضافة مجموعة جديدة', 'Add Group'),
            style: const TextStyle(color: Colors.amberAccent, fontSize: 15),
          ),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  initialValue: nameAr,
                  style: const TextStyle(color: Colors.white),
                  decoration:
                      _inputDeco(_t('اسم المجموعة (عربي) *', 'Name AR *')),
                  onChanged: (v) => nameAr = v,
                ),
                if (_groupCols.contains('name_en')) ...[
                  const SizedBox(height: 10),
                  TextFormField(
                    initialValue: nameEn,
                    textDirection: TextDirection.ltr,
                    style: const TextStyle(color: Colors.white),
                    decoration:
                        _inputDeco(_t('اسم المجموعة (إنجليزي)', 'Name EN')),
                    onChanged: (v) => nameEn = v,
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(_t('إلغاء', 'Cancel'),
                  style: const TextStyle(color: Colors.white60)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.amber.shade700,
                foregroundColor: Colors.black,
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(_t('حفظ', 'Save')),
            ),
          ],
        ),
      ),
    );

    if (save != true || !mounted) return null;
    if (nameAr.trim().isEmpty && nameEn.trim().isEmpty) {
      _showMsg(_t('يرجى إدخال اسم المجموعة', 'Group name required'),
          isError: true);
      return null;
    }

    try {
      final db = await _localDb.database;
      final cols = await _getCols(db, 'item_groups');
      final nowIso = DateTime.now().toIso8601String();
      final id =
          existingGroup != null ? existingGroup['id'].toString() : _genUuidV4();

      final row = <String, Object?>{
        if (existingGroup == null) 'id': id,
        if (cols.contains('tenant_id')) 'tenant_id': _tenantId,
        if (cols.contains('name_ar'))
          'name_ar': nameAr.trim().isNotEmpty ? nameAr.trim() : nameEn.trim(),
        if (cols.contains('name_en'))
          'name_en': nameEn.trim().isNotEmpty ? nameEn.trim() : nameAr.trim(),
        if (existingGroup == null && cols.contains('created_at'))
          'created_at': nowIso,
        if (cols.contains('updated_at')) 'updated_at': nowIso,
        if (cols.contains('sync_status')) 'sync_status': 'pending',
        if (cols.contains('is_synced')) 'is_synced': 0,
      };

      if (existingGroup != null) {
        final whereParts = <String>['id = ?'];
        final whereArgs = <Object?>[id];
        if (cols.contains('tenant_id')) {
          whereParts.add('tenant_id = ?');
          whereArgs.add(_tenantId);
        }
        await db.update(
          'item_groups',
          row,
          where: whereParts.join(' AND '),
          whereArgs: whereArgs,
        );
      } else {
        await db.insert(
          'item_groups',
          row,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }

      await _notifySyncCount();
      await _loadAll();
      _showMsg(existingGroup != null
          ? _t('تم تعديل المجموعة', 'Group updated')
          : _t('تمت إضافة المجموعة', 'Group added'));
      return id;
    } catch (e) {
      _showMsg(_t('تعذر حفظ المجموعة: $e', 'Save failed: $e'), isError: true);
      return null;
    }
  }

  Future<void> _deleteGroup(Map<String, dynamic> grp) async {
    if (!_canManageAll) return;
    final gid = grp['id']?.toString() ?? '';
    final usedCount =
        _items.where((it) => it['group_id']?.toString() == gid).length;
    if (usedCount > 0) {
      _showMsg(
        _t(
          'لا يمكن حذف مجموعة مرتبطة بـ ($usedCount) صنف. انقل الأصناف أولاً.',
          'Cannot delete group with $usedCount items.',
        ),
        isError: true,
      );
      return;
    }

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: _lc.direction,
        child: AlertDialog(
          backgroundColor: const Color(0xFF18222C),
          title: Text(_t('حذف المجموعة', 'Delete Group'),
              style: const TextStyle(color: Colors.redAccent)),
          content: Text(
            _t(
              'هل تريد حذف "${_groupName(gid)}"؟',
              'Delete "${_groupName(gid)}"?',
            ),
            style: const TextStyle(color: Colors.white70),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(_t('إلغاء', 'Cancel'),
                  style: const TextStyle(color: Colors.white60)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.red.shade700),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(_t('حذف', 'Delete')),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;

    try {
      final db = await _localDb.database;
      final whereParts = <String>['id = ?'];
      final whereArgs = <Object?>[gid];
      if (_groupCols.contains('tenant_id')) {
        whereParts.add('tenant_id = ?');
        whereArgs.add(_tenantId);
      }
      await db.delete(
        'item_groups',
        where: whereParts.join(' AND '),
        whereArgs: whereArgs,
      );
      await _notifySyncCount();
      await _loadAll();
      _showMsg(_t('تم حذف المجموعة', 'Group deleted'));
    } catch (e) {
      _showMsg(_t('تعذر الحذف: $e', 'Delete failed: $e'), isError: true);
    }
  }

  // ===================== مركز طباعة الباركود المجمّع =====================

  void _addItemToQueue(Map<String, dynamic> it, {int copies = 1}) {
    final id = it['id']?.toString() ?? '';
    final bc = (it['barcode']?.toString() ?? '').trim();
    if (id.isEmpty) return;
    if (bc.isEmpty) {
      _showMsg(
        _t(
          'هذا الصنف بدون باركود — عدّله لتوليد باركود أو استخدم زر توليد للكل',
          'Item has no barcode yet',
        ),
        isError: true,
      );
      return;
    }

    final safeCopies = copies.clamp(1, 500);
    final exp = (it['expiry_date']?.toString() ?? '').trim();
    setState(() {
      final existing = _printQueue[id];
      final newCopies = ((existing?.copies ?? 0) + safeCopies).clamp(1, 500);
      _printQueue[id] = BarcodeLabelItem(
        id: id,
        name: _itemName(it),
        barcode: bc,
        price: _d(it['sale_price']),
        expiryDate: exp.isEmpty ? null : exp,
        copies: newCopies,
      );
    });
    _showMsg(
      _t('أُضيف "${_itemName(it)}" إلى قائمة الباركود',
          'Added to barcode queue'),
    );
  }

  void _updateQueueCopies(String id, int newCopies) {
    final cur = _printQueue[id];
    if (cur == null) return;
    setState(() {
      if (newCopies <= 0) {
        _printQueue.remove(id);
      } else {
        _printQueue[id] = BarcodeLabelItem(
          id: cur.id,
          name: cur.name,
          barcode: cur.barcode,
          price: cur.price,
          expiryDate: cur.expiryDate,
          copies: newCopies.clamp(1, 500),
        );
      }
    });
  }

  Future<void> _printSingleLabelNow(Map<String, dynamic> it) async {
    final bc = (it['barcode']?.toString() ?? '').trim();
    if (bc.isEmpty) {
      _showMsg(_t('الصنف بدون باركود', 'Item has no barcode'), isError: true);
      return;
    }
    final exp = (it['expiry_date']?.toString() ?? '').trim();
    final single = BarcodeLabelItem(
      id: it['id']?.toString() ?? '',
      name: _itemName(it),
      barcode: bc,
      price: _d(it['sale_price']),
      expiryDate: exp.isEmpty ? null : exp,
      copies: 1,
    );
    await _runBarcodeAction([single], 'print');
  }

  void _fillQueueFromFiltered({required bool byStockQty}) {
    final src = _filteredItems.where(_hasBarcode).toList();
    if (src.isEmpty) {
      _showMsg(
        _t('لا توجد أصناف مفلترة تحتوي على باركود',
            'No filtered items with barcodes'),
        isError: true,
      );
      return;
    }
    var added = 0;
    setState(() {
      for (final it in src) {
        final id = it['id']?.toString() ?? '';
        final bc = it['barcode']?.toString().trim() ?? '';
        final rawQty = byStockQty ? _d(it['current_qty']).round() : 1;
        final copies = rawQty <= 0 ? 1 : rawQty.clamp(1, 200);
        final exp = (it['expiry_date']?.toString() ?? '').trim();
        _printQueue[id] = BarcodeLabelItem(
          id: id,
          name: _itemName(it),
          barcode: bc,
          price: _d(it['sale_price']),
          expiryDate: exp.isEmpty ? null : exp,
          copies: copies,
        );
        added++;
      }
    });
    _showMsg(
      _t('تمت تعبئة ($added) صنف في قائمة طباعة الباركود',
          'Queued $added items for barcode printing'),
    );
  }

  Future<void> _generateMissingBarcodes() async {
    if (!_canManageAll) return;
    final targets = _items.where((it) => !_hasBarcode(it)).toList();
    if (targets.isEmpty) {
      _showMsg(_t('جميع الأصناف لديها باركود بالفعل', 'All items have barcodes'));
      return;
    }

    setState(() => _busy = true);
    try {
      final db = await _localDb.database;
      final cols = await _getCols(db, 'items');
      final used = _items
          .map((e) => (e['barcode']?.toString() ?? '').trim())
          .where((s) => s.isNotEmpty)
          .toSet();
      final nowIso = DateTime.now().toIso8601String();

      await db.transaction((txn) async {
        for (final it in targets) {
          var code = PrinterConfigService.generateEan13Barcode();
          var guard = 0;
          while (used.contains(code) && guard < 40) {
            code = PrinterConfigService.generateEan13Barcode();
            guard++;
          }
          used.add(code);
          final whereParts = <String>['id = ?'];
          final whereArgs = <Object?>[it['id'].toString()];
          if (cols.contains('tenant_id')) {
            whereParts.add('tenant_id = ?');
            whereArgs.add(_tenantId);
          }
          await txn.update(
            'items',
            {
              'barcode': code,
              if (cols.contains('updated_at')) 'updated_at': nowIso,
              if (cols.contains('sync_status')) 'sync_status': 'pending',
              if (cols.contains('is_synced')) 'is_synced': 0,
            },
            where: whereParts.join(' AND '),
            whereArgs: whereArgs,
          );
        }
      });

      await _notifySyncCount();
      await _loadAll();
      _showMsg(
        _t('تم توليد باركود EAN-13 لـ (${targets.length}) صنف بنجاح',
            'Generated EAN-13 for ${targets.length} items'),
      );
    } catch (e) {
      _showMsg(_t('تعذر التوليد المجمّع: $e', 'Bulk generate failed: $e'),
          isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _runBarcodeAction(
    List<BarcodeLabelItem> list,
    String action,
  ) async {
    if (list.isEmpty) {
      _showMsg(_t('قائمة طباعة الباركود فارغة', 'Print queue is empty'),
          isError: true);
      return;
    }
    setState(() => _busy = true);
    try {
      final company = PosPrintBridge.resolveCompanyName(
        widget.activationRecord,
        isArabic: _lc.isArabic,
      );
      if (action == 'print') {
        await PrinterConfigService.printBarcodeLabels(
          items: list,
          settings: _printerSettings,
          companyName: company,
          isArabic: _lc.isArabic,
          forcePreview: false,
        );
      } else if (action == 'preview') {
        await PrinterConfigService.printBarcodeLabels(
          items: list,
          settings: _printerSettings,
          companyName: company,
          isArabic: _lc.isArabic,
          forcePreview: true,
        );
      } else if (action == 'pdf') {
        final path = await PrinterConfigService.saveAndShareBarcodePdf(
          items: list,
          settings: _printerSettings,
          companyName: company,
          isArabic: _lc.isArabic,
        );
        _showMsg(_t('تم حفظ PDF الملصقات:\n$path', 'Saved labels PDF:\n$path'));
      }
    } catch (e) {
      _showMsg(_t('خطأ في طباعة الباركود: $e', 'Barcode print error: $e'),
          isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ===================== استيراد وتصدير CSV / PDF =====================

  List<List<String>> _parseCsvMatrix(String input) {
    var text = input;
    if (text.startsWith('\uFEFF')) text = text.substring(1);
    final rows = <List<String>>[];
    var row = <String>[];
    final field = StringBuffer();
    var inQuotes = false;

    for (var i = 0; i < text.length; i++) {
      final ch = text[i];
      if (inQuotes) {
        if (ch == '"') {
          if (i + 1 < text.length && text[i + 1] == '"') {
            field.write('"');
            i++;
          } else {
            inQuotes = false;
          }
        } else {
          field.write(ch);
        }
      } else {
        if (ch == '"') {
          inQuotes = true;
        } else if (ch == ',') {
          row.add(field.toString().trim());
          field.clear();
        } else if (ch == '\n' || ch == '\r') {
          if (ch == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
          row.add(field.toString().trim());
          field.clear();
          if (row.any((c) => c.isNotEmpty)) rows.add(row);
          row = <String>[];
        } else {
          field.write(ch);
        }
      }
    }
    row.add(field.toString().trim());
    if (row.any((c) => c.isNotEmpty)) rows.add(row);
    return rows;
  }

  int _findCol(List<String> headers, List<String> candidates) {
    for (var i = 0; i < headers.length; i++) {
      final h = headers[i].trim().toLowerCase();
      for (final c in candidates) {
        if (h == c.toLowerCase()) return i;
      }
    }
    for (var i = 0; i < headers.length; i++) {
      final h = headers[i].trim().toLowerCase();
      for (final c in candidates) {
        if (h.contains(c.toLowerCase())) return i;
      }
    }
    return -1;
  }

  List<_CsvParsedRow> _parseItemsFromCsv(String raw) {
    final matrix = _parseCsvMatrix(raw);
    if (matrix.isEmpty) return [];

    final firstRow = matrix.first;
    final looksHeader = firstRow.any((c) {
      final l = c.toLowerCase();
      return l.contains('name') ||
          l.contains('اسم') ||
          l.contains('barcode') ||
          l.contains('باركود') ||
          l.contains('price') ||
          l.contains('سعر');
    });

    final headers = looksHeader ? firstRow : <String>[];
    final startIdx = looksHeader ? 1 : 0;

    final iNameAr = looksHeader
        ? _findCol(headers, ['name_ar', 'الاسم', 'اسم الصنف', 'الصنف', 'name'])
        : 0;
    final iNameEn = looksHeader
        ? _findCol(headers, ['name_en', 'english', 'إنجليزي'])
        : -1;
    final iBarcode = looksHeader
        ? _findCol(headers, ['barcode', 'الباركود', 'باركود', 'code'])
        : 1;
    final iGroup = looksHeader
        ? _findCol(headers, ['group', 'group_name', 'المجموعة', 'الفئة'])
        : 2;
    final iSub = looksHeader
        ? _findCol(headers, ['sub_department', 'department', 'القسم'])
        : -1;
    final iCost = looksHeader
        ? _findCol(headers, ['cost_price', 'cost', 'التكلفة', 'سعر التكلفة'])
        : 3;
    final iSale = looksHeader
        ? _findCol(
            headers, ['sale_price', 'price', 'البيع', 'سعر البيع', 'السعر'])
        : 4;
    final iQty = looksHeader
        ? _findCol(headers, ['current_qty', 'qty', 'quantity', 'الكمية'])
        : 5;
    final iReorder = looksHeader
        ? _findCol(headers, ['reorder_level', 'reorder', 'حد الطلب'])
        : -1;
    final iExp = looksHeader
        ? _findCol(headers, ['expiry_date', 'expiry', 'الصلاحية', 'الانتهاء'])
        : -1;

    final existingBarcodes = _items
        .map((e) => (e['barcode']?.toString() ?? '').trim())
        .where((s) => s.isNotEmpty)
        .toSet();

    String cell(List<String> r, int idx) =>
        (idx >= 0 && idx < r.length) ? r[idx].trim() : '';

    final parsed = <_CsvParsedRow>[];
    for (var i = startIdx; i < matrix.length; i++) {
      final r = matrix[i];
      final nAr = cell(r, iNameAr);
      final nEn = cell(r, iNameEn);
      if (nAr.isEmpty && nEn.isEmpty) continue;
      final bc = cell(r, iBarcode);
      parsed.add(
        _CsvParsedRow(
          nameAr: nAr.isNotEmpty ? nAr : nEn,
          nameEn: nEn.isNotEmpty ? nEn : nAr,
          barcode: bc,
          groupName: cell(r, iGroup),
          subDepartment: cell(r, iSub),
          costPrice: (_parseNumber(cell(r, iCost)) ?? 0.0).clamp(0.0, 1e12),
          salePrice: (_parseNumber(cell(r, iSale)) ?? 0.0).clamp(0.0, 1e12),
          currentQty: _parseNumber(cell(r, iQty)) ?? 0.0,
          reorderLevel:
              (_parseNumber(cell(r, iReorder)) ?? 5.0).clamp(0.0, 1e9),
          expiryDate: cell(r, iExp),
          isUpdate: bc.isNotEmpty && existingBarcodes.contains(bc),
        ),
      );
    }
    return parsed;
  }

  Future<void> _openCsvImportDialog() async {
    if (!_canManageAll) return;
    const sampleCsv =
        'name_ar,name_en,barcode,group,sub_department,cost_price,sale_price,current_qty,reorder_level,expiry_date\n'
        'شاحن سامسونج 25W,Samsung 25W Charger,6901234567892,إكسسوارات,موبايل,4.50,8.00,20,5,\n'
        'كيبل تايب سي أصلي,Type-C Cable,,كابلات,موبايل,1.50,3.50,50,10,';

    final pathCtrl = TextEditingController();
    final rawCtrl = TextEditingController();
    List<_CsvParsedRow> preview = [];
    String statusNote = '';

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: _lc.direction,
        child: StatefulBuilder(
          builder: (ctx, setDlg) {
            final newCount = preview.where((e) => !e.isUpdate).length;
            final updCount = preview.where((e) => e.isUpdate).length;

            return AlertDialog(
              backgroundColor: const Color(0xFF18222C),
              title: Text(
                _t('استيراد الأصناف من ملف CSV', 'Import Items from CSV'),
                style: const TextStyle(color: Colors.amberAccent, fontSize: 15),
              ),
              content: SizedBox(
                width: 560,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.cyanAccent,
                              side: const BorderSide(color: Colors.cyanAccent),
                            ),
                            onPressed: () async {
                              await Clipboard.setData(
                                const ClipboardData(text: sampleCsv),
                              );
                              setDlg(() {
                                statusNote = _t(
                                  'تم نسخ نموذج CSV للحافظة — يمكنك فتحه في Excel أو لصقه أدناه.',
                                  'Sample CSV copied to clipboard.',
                                );
                              });
                            },
                            icon: const Icon(Icons.copy_rounded, size: 16),
                            label: Text(_t('نسخ نموذج CSV', 'Copy Template')),
                          ),
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.lightGreenAccent,
                              side: const BorderSide(
                                  color: Colors.lightGreenAccent),
                            ),
                            onPressed: () {
                              rawCtrl.text = sampleCsv;
                              setDlg(() {
                                preview = _parseItemsFromCsv(rawCtrl.text);
                                statusNote = _t(
                                    'تم تحميل بيانات النموذج للمعاينة',
                                    'Sample loaded for preview');
                              });
                            },
                            icon: const Icon(Icons.description_outlined,
                                size: 16),
                            label: Text(_t('تعبئة مثال تجريبي', 'Load Sample')),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: pathCtrl,
                              textDirection: TextDirection.ltr,
                              style: const TextStyle(
                                  color: Colors.white, fontSize: 12),
                              decoration: _inputDeco(
                                _t(
                                  'مسار ملف CSV (مثال: C:\\items.csv)',
                                  'CSV file path (optional)',
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.cyan.shade700,
                              foregroundColor: Colors.black,
                            ),
                            onPressed: () async {
                              final p =
                                  pathCtrl.text.trim().replaceAll('"', '');
                              if (p.isEmpty) return;
                              try {
                                final f = File(p);
                                if (!await f.exists()) {
                                  setDlg(() => statusNote = _t(
                                      'الملف غير موجود بهذا المسار',
                                      'File not found'));
                                  return;
                                }
                                final bytes = await f.readAsBytes();
                                final content = utf8.decode(bytes,
                                    allowMalformed: true);
                                rawCtrl.text = content;
                                setDlg(() {
                                  preview = _parseItemsFromCsv(content);
                                  statusNote = _t(
                                    'تمت قراءة الملف بنجاح (${preview.length} صنف)',
                                    'Loaded ${preview.length} rows',
                                  );
                                });
                              } catch (e) {
                                setDlg(() => statusNote = '$e');
                              }
                            },
                            child: Text(_t('قراءة', 'Read')),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: rawCtrl,
                        minLines: 5,
                        maxLines: 8,
                        textDirection: TextDirection.ltr,
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11.5,
                            fontFamily: 'monospace'),
                        decoration: _inputDeco(
                          _t('أو الصق محتوى CSV هنا مباشرةً',
                              'Or paste CSV content here'),
                        ),
                        onChanged: (v) =>
                            setDlg(() => preview = _parseItemsFromCsv(v)),
                      ),
                      const SizedBox(height: 8),
                      if (statusNote.isNotEmpty)
                        Text(
                          statusNote,
                          style: const TextStyle(
                              color: Colors.cyanAccent, fontSize: 11.5),
                        ),
                      if (preview.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: const Color(0xFF101820),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: Colors.tealAccent.withValues(alpha: 0.3),
                            ),
                          ),
                          child: Text(
                            _t(
                              'المعاينة: إجمالي (${preview.length}) صف  •  إضافة جديدة: ($newCount)  •  تحديث بالباركود: ($updCount)\n'
                              'أول صنف: ${preview.first.nameAr} — السعر: ${_fmtMoney(preview.first.salePrice)}',
                              'Preview: ${preview.length} rows • New: $newCount • Update: $updCount',
                            ),
                            style: const TextStyle(
                                color: Colors.tealAccent, fontSize: 12),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: Text(_t('إلغاء', 'Cancel'),
                      style: const TextStyle(color: Colors.white60)),
                ),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.amber.shade700,
                    foregroundColor: Colors.black,
                  ),
                  onPressed:
                      preview.isEmpty ? null : () => Navigator.pop(ctx, true),
                  icon: const Icon(Icons.upload_rounded, size: 17),
                  label: Text(
                    _t('استيراد (${preview.length})',
                        'Import (${preview.length})'),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );

    pathCtrl.dispose();
    rawCtrl.dispose();
    if (confirmed != true || preview.isEmpty || !mounted) return;

    setState(() => _busy = true);
    try {
      final db = await _localDb.database;
      final iCols = await _getCols(db, 'items');
      final gCols = await _getCols(db, 'item_groups');
      final nowIso = DateTime.now().toIso8601String();

      final groupIdByName = <String, String>{};
      for (final g in _groups) {
        final gid = g['id']?.toString() ?? '';
        final nAr = (g['name_ar']?.toString() ?? '').trim().toLowerCase();
        final nEn = (g['name_en']?.toString() ?? '').trim().toLowerCase();
        if (nAr.isNotEmpty) groupIdByName[nAr] = gid;
        if (nEn.isNotEmpty) groupIdByName[nEn] = gid;
      }

      final itemIdByBarcode = <String, String>{};
      for (final it in _items) {
        final bc = (it['barcode']?.toString() ?? '').trim();
        if (bc.isNotEmpty) itemIdByBarcode[bc] = it['id']?.toString() ?? '';
      }

      var inserted = 0;
      var updated = 0;

      await db.transaction((txn) async {
        for (final r in preview) {
          String? groupId;
          final gClean = r.groupName.trim();
          if (gClean.isNotEmpty && gCols.isNotEmpty) {
            final key = gClean.toLowerCase();
            groupId = groupIdByName[key];
            if (groupId == null) {
              final newGid = _genUuidV4();
              await txn.insert('item_groups', {
                'id': newGid,
                if (gCols.contains('tenant_id')) 'tenant_id': _tenantId,
                if (gCols.contains('name_ar')) 'name_ar': gClean,
                if (gCols.contains('name_en')) 'name_en': gClean,
                if (gCols.contains('created_at')) 'created_at': nowIso,
                if (gCols.contains('updated_at')) 'updated_at': nowIso,
                if (gCols.contains('sync_status')) 'sync_status': 'pending',
                if (gCols.contains('is_synced')) 'is_synced': 0,
              });
              groupIdByName[key] = newGid;
              groupId = newGid;
            }
          }

          final existId =
              r.barcode.isNotEmpty ? itemIdByBarcode[r.barcode] : null;
          final data = <String, Object?>{
            if (iCols.contains('group_id') && groupId != null)
              'group_id': groupId,
            if (iCols.contains('sub_department') && r.subDepartment.isNotEmpty)
              'sub_department': r.subDepartment,
            if (iCols.contains('barcode')) 'barcode': r.barcode,
            if (iCols.contains('name_ar')) 'name_ar': r.nameAr,
            if (iCols.contains('name_en')) 'name_en': r.nameEn,
            if (iCols.contains('cost_price')) 'cost_price': r.costPrice,
            if (iCols.contains('sale_price')) 'sale_price': r.salePrice,
            if (iCols.contains('current_qty')) 'current_qty': r.currentQty,
            if (iCols.contains('reorder_level'))
              'reorder_level': r.reorderLevel,
            if (iCols.contains('expiry_date') && r.expiryDate.isNotEmpty)
              'expiry_date': r.expiryDate,
            if (iCols.contains('updated_at')) 'updated_at': nowIso,
            if (iCols.contains('sync_status')) 'sync_status': 'pending',
            if (iCols.contains('is_synced')) 'is_synced': 0,
          };

          if (existId != null && existId.isNotEmpty) {
            final whereParts = <String>['id = ?'];
            final whereArgs = <Object?>[existId];
            if (iCols.contains('tenant_id')) {
              whereParts.add('tenant_id = ?');
              whereArgs.add(_tenantId);
            }
            await txn.update(
              'items',
              data,
              where: whereParts.join(' AND '),
              whereArgs: whereArgs,
            );
            updated++;
          } else {
            final newId = _genUuidV4();
            data['id'] = newId;
            if (iCols.contains('tenant_id')) data['tenant_id'] = _tenantId;
            if (iCols.contains('created_at')) data['created_at'] = nowIso;
            await txn.insert(
              'items',
              data,
              conflictAlgorithm: ConflictAlgorithm.replace,
            );
            if (r.barcode.isNotEmpty) itemIdByBarcode[r.barcode] = newId;
            inserted++;
          }
        }
      });

      await _notifySyncCount();
      await _loadAll();
      _showMsg(
        _t(
          'تم الاستيراد بنجاح: ($inserted) صنف جديد، ($updated) تم تحديثه',
          'Imported: $inserted added, $updated updated',
        ),
      );
    } catch (e) {
      _showMsg(_t('فشل الاستيراد: $e', 'Import failed: $e'), isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _exportItems(String action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final list = _filteredItems;
      final totalQty =
          list.fold<double>(0.0, (s, i) => s + _d(i['current_qty']));
      final totalSaleVal = list.fold<double>(
        0.0,
        (s, i) => s + (_d(i['current_qty']) * _d(i['sale_price'])),
      );
      final totalCostVal = list.fold<double>(
        0.0,
        (s, i) => s + (_d(i['current_qty']) * _d(i['cost_price'])),
      );
      final company = PosPrintBridge.resolveCompanyName(
        widget.activationRecord,
        isArabic: _lc.isArabic,
      );

      final filters = <String>[
        if (_filterGroupId != null)
          '${_t("المجموعة", "Group")}: ${_groupName(_filterGroupId)}',
        if (_filterSubDept != null)
          '${_t("القسم", "Dept")}: $_filterSubDept',
        if (_onlyLowStock) _t('نواقص المخزون', 'Low Stock'),
        if (_onlyExpiring) _t('قريب الانتهاء', 'Expiring Soon'),
        if (_onlyNoBarcode) _t('بدون باركود', 'No Barcode'),
      ];

      final payload = ReportExportPayload(
        title: _t('قائمة الأصناف والمخزون', 'Items & Inventory Catalog'),
        companyName: company,
        filterSummary: filters.isEmpty
            ? _t('جميع الأصناف', 'All Items')
            : filters.join(' | '),
        columns: [
          _t('الباركود', 'Barcode'),
          _t('الصنف', 'Item'),
          _t('المجموعة', 'Group'),
          if (_canSeeCost) _t('التكلفة', 'Cost'),
          _t('سعر البيع', 'Sale Price'),
          _t('الكمية', 'Qty'),
          _t('حد الطلب', 'Reorder'),
          _t('الصلاحية', 'Expiry'),
        ],
        rows: list
            .map((it) => [
                  (it['barcode']?.toString() ?? ''),
                  _itemName(it),
                  _groupName(it['group_id']?.toString()),
                  if (_canSeeCost) _fmtMoney(_d(it['cost_price'])),
                  _fmtMoney(_d(it['sale_price'])),
                  _fmtQty(_d(it['current_qty'])),
                  _fmtQty(_d(it['reorder_level'])),
                  (it['expiry_date']?.toString() ?? ''),
                ])
            .toList(),
        metrics: [
          ReportSummaryMetric(
            label: _t('عدد الأصناف', 'Items Count'),
            value: '${list.length}',
          ),
          ReportSummaryMetric(
            label: _t('إجمالي الكمية', 'Total Qty'),
            value: _fmtQty(totalQty),
          ),
          if (_canSeeCost)
            ReportSummaryMetric(
              label: _t('قيمة التكلفة', 'Cost Value'),
              value: _fmtMoney(totalCostVal),
            ),
          ReportSummaryMetric(
            label: _t('القيمة البيعية', 'Retail Value'),
            value: _fmtMoney(totalSaleVal),
          ),
        ],
        isArabic: _lc.isArabic,
      );

      if (action == 'print_a4') {
        await ReportsPrintService.printReportA4(payload);
      } else if (action == 'save_pdf') {
        final path = await ReportsPrintService.saveReportPdf(payload);
        _showMsg(_t('تم حفظ PDF:\n$path', 'Saved PDF:\n$path'));
      } else if (action == 'csv') {
        final path = await ReportsPrintService.saveReportCsv(payload);
        _showMsg(_t('تم تصدير CSV:\n$path', 'Saved CSV:\n$path'));
      }
    } catch (e) {
      _showMsg(_t('تعذر التصدير: $e', 'Export failed: $e'), isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
  // ===================== عناصر الواجهة =====================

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

  Widget _kpiBox(String label, String value, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: const Color(0xFF18222C),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: color.withValues(alpha: 0.3)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label,
                style: const TextStyle(color: Colors.white54, fontSize: 10.5)),
            Text(value,
                style: TextStyle(
                    color: color, fontWeight: FontWeight.bold, fontSize: 12.5)),
          ],
        ),
      );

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

  Widget _buildItemsTab() {
    final list = _filteredItems;
    final subDepts = _subDepartments;
    final lowCount = _items.where(_isLowStock).length;
    final totalQty =
        _items.fold<double>(0.0, (s, i) => s + _d(i['current_qty']));
    final totalCost = _items.fold<double>(
        0.0, (s, i) => s + (_d(i['current_qty']) * _d(i['cost_price'])));
    final totalSale = _items.fold<double>(
        0.0, (s, i) => s + (_d(i['current_qty']) * _d(i['sale_price'])));

    return Column(
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          color: const Color(0xFF141D26),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  _kpiBox(_t('الأصناف', 'Items'), '${_items.length}',
                      Colors.cyanAccent),
                  _kpiBox(_t('إجمالي الكمية', 'Total Qty'), _fmtQty(totalQty),
                      Colors.tealAccent),
                  if (_canSeeCost)
                    _kpiBox(_t('قيمة التكلفة', 'Cost Value'),
                        _fmtMoney(totalCost), Colors.orangeAccent),
                  _kpiBox(_t('القيمة البيعية', 'Retail Value'),
                      _fmtMoney(totalSale), Colors.amberAccent),
                  _kpiBox(_t('نواقص المخزون', 'Low Stock'), '$lowCount',
                      lowCount > 0 ? Colors.redAccent : Colors.white54),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: TextField(
                      controller: _searchCtrl,
                      onChanged: (v) => setState(() => _searchText = v),
                      style: const TextStyle(color: Colors.white, fontSize: 13),
                      decoration: InputDecoration(
                        hintText: _t('بحث بالاسم أو الباركود أو المجموعة...',
                            'Search name, barcode, group...'),
                        hintStyle: const TextStyle(
                            color: Colors.white54, fontSize: 12),
                        prefixIcon: const Icon(Icons.search,
                            color: Colors.amber, size: 19),
                        suffixIcon: _searchText.isEmpty
                            ? null
                            : IconButton(
                                icon: const Icon(Icons.close,
                                    color: Colors.white54, size: 17),
                                onPressed: () {
                                  _searchCtrl.clear();
                                  setState(() => _searchText = '');
                                },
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
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 2,
                    child: DropdownButtonFormField<String>(
                      value: _filterGroupId ?? '',
                      isExpanded: true,
                      dropdownColor: const Color(0xFF18222C),
                      style: const TextStyle(color: Colors.white, fontSize: 12),
                      decoration: _inputDeco(_t('المجموعة', 'Group')),
                      items: [
                        DropdownMenuItem(
                          value: '',
                          child: Text(_t('كل المجموعات', 'All Groups')),
                        ),
                        ..._groups.map(
                          (g) => DropdownMenuItem(
                            value: g['id']?.toString() ?? '',
                            child: Text(
                              _lc.pick(g['name_ar'] as String?,
                                  g['name_en'] as String?),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ],
                      onChanged: (v) => setState(() =>
                          _filterGroupId = (v == null || v.isEmpty) ? null : v),
                    ),
                  ),
                  if (subDepts.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    Expanded(
                      flex: 2,
                      child: DropdownButtonFormField<String>(
                        value: _filterSubDept ?? '',
                        isExpanded: true,
                        dropdownColor: const Color(0xFF18222C),
                        style:
                            const TextStyle(color: Colors.white, fontSize: 12),
                        decoration: _inputDeco(_t('القسم', 'Dept')),
                        items: [
                          DropdownMenuItem(
                            value: '',
                            child: Text(_t('كل الأقسام', 'All Depts')),
                          ),
                          ...subDepts.map(
                            (sd) => DropdownMenuItem(
                              value: sd,
                              child: Text(sd, overflow: TextOverflow.ellipsis),
                            ),
                          ),
                        ],
                        onChanged: (v) => setState(() => _filterSubDept =
                            (v == null || v.isEmpty) ? null : v),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    FilterChip(
                      label: Text(_t('نواقص المخزون', 'Low Stock'),
                          style: const TextStyle(fontSize: 11.5)),
                      selected: _onlyLowStock,
                      selectedColor: Colors.redAccent.withValues(alpha: 0.25),
                      onSelected: (v) => setState(() => _onlyLowStock = v),
                    ),
                    const SizedBox(width: 6),
                    FilterChip(
                      label: Text(_t('قريب الانتهاء / منتهي', 'Expiring ≤ 30d'),
                          style: const TextStyle(fontSize: 11.5)),
                      selected: _onlyExpiring,
                      selectedColor:
                          Colors.orangeAccent.withValues(alpha: 0.25),
                      onSelected: (v) => setState(() => _onlyExpiring = v),
                    ),
                    const SizedBox(width: 6),
                    FilterChip(
                      label: Text(_t('بدون باركود', 'No Barcode'),
                          style: const TextStyle(fontSize: 11.5)),
                      selected: _onlyNoBarcode,
                      selectedColor: Colors.cyanAccent.withValues(alpha: 0.25),
                      onSelected: (v) => setState(() => _onlyNoBarcode = v),
                    ),
                    const SizedBox(width: 10),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.amberAccent,
                        side: const BorderSide(color: Colors.amberAccent),
                      ),
                      onPressed: _busy ? null : () => _exportItems('print_a4'),
                      icon: const Icon(Icons.print_rounded, size: 15),
                      label: Text(_t('PDF A4', 'PDF A4'),
                          style: const TextStyle(fontSize: 11.5)),
                    ),
                    const SizedBox(width: 6),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.lightGreenAccent,
                        side: const BorderSide(color: Colors.lightGreenAccent),
                      ),
                      onPressed: _busy ? null : () => _exportItems('csv'),
                      icon: const Icon(Icons.table_view_rounded, size: 15),
                      label: Text(_t('تصدير CSV', 'Export CSV'),
                          style: const TextStyle(fontSize: 11.5)),
                    ),
                    if (_canManageAll) ...[
                      const SizedBox(width: 6),
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.cyanAccent,
                          side: const BorderSide(color: Colors.cyanAccent),
                        ),
                        onPressed: _busy ? null : _openCsvImportDialog,
                        icon: const Icon(Icons.upload_file_rounded, size: 15),
                        label: Text(_t('استيراد CSV', 'Import CSV'),
                            style: const TextStyle(fontSize: 11.5)),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
        const Divider(color: Colors.white12, height: 1),
        Expanded(
          child: list.isEmpty
              ? Center(
                  child: Text(
                    _t('لا توجد أصناف مطابقة للفلتر', 'No matching items'),
                    style: const TextStyle(color: Colors.white54),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(10),
                  itemCount: list.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 6),
                  itemBuilder: (_, idx) {
                    final it = list[idx];
                    final id = it['id']?.toString() ?? '';
                    final bc = (it['barcode']?.toString() ?? '').trim();
                    final qty = _d(it['current_qty']);
                    final low = _isLowStock(it);
                    final daysExp = _daysToExpiry(it);
                    final inQueue = _printQueue[id];

                    return Card(
                      color: const Color(0xFF18222C),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                        side: BorderSide(
                          color: low
                              ? Colors.redAccent.withValues(alpha: 0.45)
                              : (inQueue != null
                                  ? Colors.cyanAccent.withValues(alpha: 0.45)
                                  : Colors.transparent),
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 8),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Flexible(
                                        child: Text(
                                          _itemName(it),
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontWeight: FontWeight.bold,
                                            fontSize: 13.5,
                                          ),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 6, vertical: 1.5),
                                        decoration: BoxDecoration(
                                          color: Colors.amber
                                              .withValues(alpha: 0.14),
                                          borderRadius:
                                              BorderRadius.circular(5),
                                        ),
                                        child: Text(
                                          _groupName(
                                              it['group_id']?.toString()),
                                          style: const TextStyle(
                                              color: Colors.amberAccent,
                                              fontSize: 10),
                                        ),
                                      ),
                                      if (inQueue != null) ...[
                                        const SizedBox(width: 6),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 6, vertical: 1.5),
                                          decoration: BoxDecoration(
                                            color: Colors.cyanAccent
                                                .withValues(alpha: 0.18),
                                            borderRadius:
                                                BorderRadius.circular(5),
                                          ),
                                          child: Text(
                                            '${_t("بالقائمة", "Queued")}: ${inQueue.copies}',
                                            style: const TextStyle(
                                                color: Colors.cyanAccent,
                                                fontSize: 10),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Wrap(
                                    spacing: 10,
                                    runSpacing: 2,
                                    children: [
                                      Text(
                                        bc.isEmpty
                                            ? _t('بدون باركود', 'No barcode')
                                            : 'BC: $bc',
                                        style: TextStyle(
                                          color: bc.isEmpty
                                              ? Colors.white38
                                              : Colors.cyanAccent,
                                          fontSize: 11.5,
                                        ),
                                      ),
                                      Text(
                                        '${_t("الكمية", "Qty")}: ${_fmtQty(qty)}',
                                        style: TextStyle(
                                          color: low
                                              ? Colors.redAccent
                                              : Colors.tealAccent,
                                          fontWeight: FontWeight.bold,
                                          fontSize: 11.5,
                                        ),
                                      ),
                                      Text(
                                        '${_t("البيع", "Sale")}: ${_fmtMoney(_d(it['sale_price']))}',
                                        style: const TextStyle(
                                          color: Colors.amberAccent,
                                          fontWeight: FontWeight.bold,
                                          fontSize: 11.5,
                                        ),
                                      ),
                                      if (_canSeeCost)
                                        Text(
                                          '${_t("التكلفة", "Cost")}: ${_fmtMoney(_d(it['cost_price']))}',
                                          style: const TextStyle(
                                            color: Colors.white54,
                                            fontSize: 11.5,
                                          ),
                                        ),
                                      if (daysExp != null)
                                        Text(
                                          daysExp < 0
                                              ? _t('منتهي الصلاحية!', 'EXPIRED!')
                                              : '${_t("الصلاحية", "Exp")}: ${it['expiry_date']?.toString().substring(0, 10)} ($daysExp${_t("ي", "d")})',
                                          style: TextStyle(
                                            color: daysExp < 0
                                                ? Colors.redAccent
                                                : (daysExp <= 30
                                                    ? Colors.orangeAccent
                                                    : Colors.white54),
                                            fontSize: 11,
                                            fontWeight: daysExp <= 30
                                                ? FontWeight.bold
                                                : FontWeight.normal,
                                          ),
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  tooltip: _t('إضافة لقائمة الباركود',
                                      'Add to Barcode Queue'),
                                  onPressed: () => _addItemToQueue(it),
                                  icon: const Icon(Icons.playlist_add_rounded,
                                      color: Colors.cyanAccent, size: 20),
                                ),
                                IconButton(
                                  tooltip: _t('طباعة ملصق فوري',
                                      'Print Label Now'),
                                  onPressed: () => _printSingleLabelNow(it),
                                  icon: const Icon(Icons.qr_code_2_rounded,
                                      color: Colors.tealAccent, size: 19),
                                ),
                                if (_canManageAll || _canEditPrice)
                                  IconButton(
                                    tooltip: _t('تعديل', 'Edit'),
                                    onPressed: () =>
                                        _openItemDialog(existing: it),
                                    icon: const Icon(Icons.edit_rounded,
                                        color: Colors.amberAccent, size: 19),
                                  ),
                                if (_canManageAll)
                                  IconButton(
                                    tooltip: _t('حذف', 'Delete'),
                                    onPressed: () => _deleteItem(it),
                                    icon: const Icon(
                                        Icons.delete_outline_rounded,
                                        color: Colors.redAccent,
                                        size: 19),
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

  Widget _buildGroupsTab() {
    return Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          color: const Color(0xFF141D26),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '${_t("إجمالي المجموعات", "Total Groups")}: ${_groups.length}',
                style: const TextStyle(color: Colors.white70, fontSize: 12.5),
              ),
              if (_canManageAll)
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.amber.shade700,
                    foregroundColor: Colors.black,
                  ),
                  onPressed: () => _openGroupDialog(),
                  icon: const Icon(Icons.create_new_folder_rounded, size: 17),
                  label: Text(_t('إضافة مجموعة', 'Add Group')),
                ),
            ],
          ),
        ),
        const Divider(color: Colors.white12, height: 1),
        Expanded(
          child: _groups.isEmpty
              ? Center(
                  child: Text(
                    _t('لا توجد مجموعات مسجلة بعد', 'No groups yet'),
                    style: const TextStyle(color: Colors.white54),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(10),
                  itemCount: _groups.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 6),
                  itemBuilder: (_, idx) {
                    final g = _groups[idx];
                    final gid = g['id']?.toString() ?? '';
                    final members = _items
                        .where((it) => it['group_id']?.toString() == gid)
                        .toList();
                    final totalQty = members.fold<double>(
                        0.0, (s, it) => s + _d(it['current_qty']));
                    final totalVal = members.fold<double>(
                      0.0,
                      (s, it) =>
                          s + (_d(it['current_qty']) * _d(it['sale_price'])),
                    );

                    return Card(
                      color: const Color(0xFF18222C),
                      child: ListTile(
                        leading: CircleAvatar(
                          backgroundColor:
                              Colors.amber.withValues(alpha: 0.16),
                          child: const Icon(Icons.folder_rounded,
                              color: Colors.amberAccent, size: 20),
                        ),
                        title: Text(
                          _lc.pick(g['name_ar'] as String?,
                              g['name_en'] as String?),
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: 13.5,
                          ),
                        ),
                        subtitle: Text(
                          '${_t("الأصناف", "Items")}: ${members.length}  •  '
                          '${_t("الكمية", "Qty")}: ${_fmtQty(totalQty)}  •  '
                          '${_t("القيمة البيعية", "Value")}: ${_fmtMoney(totalVal)}',
                          style: const TextStyle(
                              color: Colors.white54, fontSize: 11.5),
                        ),
                        onTap: () {
                          setState(() => _filterGroupId = gid);
                          _tabCtrl.animateTo(0);
                        },
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: _t('عرض أصناف المجموعة', 'View Items'),
                              onPressed: () {
                                setState(() => _filterGroupId = gid);
                                _tabCtrl.animateTo(0);
                              },
                              icon: const Icon(Icons.visibility_rounded,
                                  color: Colors.cyanAccent, size: 19),
                            ),
                            if (_canManageAll) ...[
                              IconButton(
                                tooltip: _t('تعديل', 'Edit'),
                                onPressed: () =>
                                    _openGroupDialog(existing: g),
                                icon: const Icon(Icons.edit_rounded,
                                    color: Colors.amberAccent, size: 19),
                              ),
                              IconButton(
                                tooltip: _t('حذف', 'Delete'),
                                onPressed: () => _deleteGroup(g),
                                icon: const Icon(Icons.delete_outline_rounded,
                                    color: Colors.redAccent, size: 19),
                              ),
                            ],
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

  Widget _buildBarcodeCenterTab() {
    final queued = _printQueue.values.toList();
    final totalLabels = queued.fold<int>(0, (s, q) => s + q.copies);
    final noBarcodeCount = _items.where((it) => !_hasBarcode(it)).length;

    return Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          color: const Color(0xFF141D26),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  _kpiBox(
                    _t('مقاس الملصق', 'Label Size'),
                    '${_printerSettings.labelWidthMm.toStringAsFixed(0)}x${_printerSettings.labelHeightMm.toStringAsFixed(0)} mm (${_printerSettings.barcodeColumns}x)',
                    Colors.cyanAccent,
                  ),
                  _kpiBox(
                    _t('الأصناف بالقائمة', 'Queued Items'),
                    '${queued.length}',
                    Colors.amberAccent,
                  ),
                  _kpiBox(
                    _t('إجمالي الملصقات', 'Total Labels'),
                    '$totalLabels',
                    Colors.tealAccent,
                  ),
                  _kpiBox(
                    _t('طابعة الباركود', 'Barcode Printer'),
                    _printerSettings.barcodePrinterName.isEmpty
                        ? _t('افتراضي / معاينة', 'Default / Preview')
                        : _printerSettings.barcodePrinterName,
                    Colors.white70,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.cyanAccent,
                      side: const BorderSide(color: Colors.cyanAccent),
                    ),
                    onPressed: () => _fillQueueFromFiltered(byStockQty: false),
                    icon: const Icon(Icons.playlist_add_check, size: 17),
                    label: Text(_t('تعبئة كل المفلتر (نسخة لكل صنف)',
                        'Queue Filtered (1x)')),
                  ),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.tealAccent,
                      side: const BorderSide(color: Colors.tealAccent),
                    ),
                    onPressed: () => _fillQueueFromFiltered(byStockQty: true),
                    icon: const Icon(Icons.inventory_2_outlined, size: 16),
                    label: Text(_t('تعبئة حسب الكمية المتوفرة',
                        'Queue by Stock Qty')),
                  ),
                  if (_canManageAll && noBarcodeCount > 0)
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.orangeAccent,
                        side: const BorderSide(color: Colors.orangeAccent),
                      ),
                      onPressed: _busy ? null : _generateMissingBarcodes,
                      icon: const Icon(Icons.auto_fix_high, size: 16),
                      label: Text(_t(
                        'توليد باركود للناقص ($noBarcodeCount)',
                        'Generate Missing ($noBarcodeCount)',
                      )),
                    ),
                  if (queued.isNotEmpty)
                    TextButton.icon(
                      onPressed: () => setState(() => _printQueue.clear()),
                      icon: const Icon(Icons.clear_all,
                          color: Colors.redAccent, size: 18),
                      label: Text(_t('تفريغ القائمة', 'Clear Queue'),
                          style: const TextStyle(color: Colors.redAccent)),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.amber.shade700,
                      foregroundColor: Colors.black,
                    ),
                    onPressed: _busy || queued.isEmpty
                        ? null
                        : () => _runBarcodeAction(queued, 'print'),
                    icon: const Icon(Icons.print_rounded, size: 17),
                    label: Text(_t('طباعة مجمّعة الآن ($totalLabels)',
                        'Print All ($totalLabels)')),
                  ),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.teal.shade500,
                      foregroundColor: Colors.black,
                    ),
                    onPressed: _busy || queued.isEmpty
                        ? null
                        : () => _runBarcodeAction(queued, 'preview'),
                    icon: const Icon(Icons.visibility_rounded, size: 17),
                    label: Text(_t('معاينة قبل الطباعة', 'Preview')),
                  ),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.lightGreenAccent,
                      side: const BorderSide(color: Colors.lightGreenAccent),
                    ),
                    onPressed: _busy || queued.isEmpty
                        ? null
                        : () => _runBarcodeAction(queued, 'pdf'),
                    icon: const Icon(Icons.picture_as_pdf_rounded, size: 17),
                    label: Text(_t('حفظ / مشاركة PDF', 'Save PDF')),
                  ),
                ],
              ),
            ],
          ),
        ),
        const Divider(color: Colors.white12, height: 1),
        Expanded(
          child: queued.isEmpty
              ? Center(
                  child: Text(
                    _t(
                      'قائمة طباعة الباركود فارغة.\nأضف أصنافاً من التبويب الأول أو استخدم أزرار التعبئة السريعة بالأعلى.',
                      'Barcode queue is empty. Add items from the first tab.',
                    ),
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white54),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(10),
                  itemCount: queued.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 6),
                  itemBuilder: (_, idx) {
                    final q = queued[idx];
                    return Card(
                      color: const Color(0xFF18222C),
                      child: ListTile(
                        leading: const CircleAvatar(
                          backgroundColor: Color(0xFF101820),
                          child: Icon(Icons.qr_code_2_rounded,
                              color: Colors.cyanAccent, size: 22),
                        ),
                        title: Text(
                          q.name,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: 13.5,
                          ),
                        ),
                        subtitle: Text(
                          '${q.barcode}  •  ${_fmtMoney(q.price)}'
                          '${q.expiryDate != null ? "  •  ${_t("الصلاحية", "Exp")}: ${q.expiryDate}" : ""}',
                          style: const TextStyle(
                              color: Colors.white54, fontSize: 11.5),
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              onPressed: () =>
                                  _updateQueueCopies(q.id, q.copies - 1),
                              icon: const Icon(Icons.remove_circle_outline,
                                  color: Colors.orangeAccent, size: 20),
                            ),
                            SizedBox(
                              width: 34,
                              child: Text(
                                '${q.copies}',
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: Colors.amberAccent,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 14,
                                ),
                              ),
                            ),
                            IconButton(
                              onPressed: () =>
                                  _updateQueueCopies(q.id, q.copies + 1),
                              icon: const Icon(Icons.add_circle_outline,
                                  color: Colors.tealAccent, size: 20),
                            ),
                            IconButton(
                              onPressed: () => _updateQueueCopies(q.id, 0),
                              icon: const Icon(Icons.close,
                                  color: Colors.redAccent, size: 19),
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

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Locale>(
      valueListenable: _lc.locale,
      builder: (context, _, __) {
        final queuedCount = _printQueue.length;
        return Directionality(
          textDirection: _lc.direction,
          child: Scaffold(
            backgroundColor: const Color(0xFF101820),
            appBar: AppBar(
              backgroundColor: const Color(0xFF18222C),
              title: Text(
                widget.inquiryOnly
                    ? _t('الاستعلام عن الأصناف والأسعار', 'Items & Price Inquiry')
                    : _t('الأصناف والمجموعات ومركز الباركود',
                        'Items, Groups & Barcode Center'),
                style: const TextStyle(fontSize: 15),
              ),
              actions: [
                if (_canManageAll)
                  IconButton(
                    tooltip: _t('إضافة صنف جديد', 'Add Item'),
                    onPressed: () => _openItemDialog(),
                    icon: const Icon(Icons.add_box_rounded,
                        color: Colors.amberAccent),
                  ),
                IconButton(
                  tooltip: _t('إعدادات طابعة الباركود', 'Printer Settings'),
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
                    await _loadAll();
                  },
                  icon: const Icon(Icons.settings_rounded,
                      color: Colors.white70),
                ),
                IconButton(
                  tooltip: _t('تحديث ومزامنة', 'Refresh'),
                  onPressed: _loadAll,
                  icon: const Icon(Icons.refresh, color: Colors.white70),
                ),
              ],
              bottom: TabBar(
                controller: _tabCtrl,
                indicatorColor: Colors.amberAccent,
                labelColor: Colors.amberAccent,
                unselectedLabelColor: Colors.white60,
                tabs: [
                  Tab(
                    icon: const Icon(Icons.inventory_2_rounded, size: 18),
                    text: widget.inquiryOnly
                        ? _t('الاستعلام', 'Inquiry')
                        : _t('الأصناف (${_items.length})',
                            'Items (${_items.length})'),
                  ),
                  if (_showGroupsTab)
                    Tab(
                      icon: const Icon(Icons.folder_copy_rounded, size: 18),
                      text: _t('المجموعات (${_groups.length})',
                          'Groups (${_groups.length})'),
                    ),
                  Tab(
                    icon: const Icon(Icons.qr_code_2_rounded, size: 18),
                    text: queuedCount > 0
                        ? _t('الباركود ($queuedCount)',
                            'Barcode ($queuedCount)')
                        : _t('مركز الباركود', 'Barcode Center'),
                  ),
                ],
              ),
            ),
            body: _loading
                ? const Center(
                    child: CircularProgressIndicator(color: Colors.amber),
                  )
                : Stack(
                    children: [
                      TabBarView(
                        controller: _tabCtrl,
                        children: [
                          _buildItemsTab(),
                          if (_showGroupsTab) _buildGroupsTab(),
                          _buildBarcodeCenterTab(),
                        ],
                      ),
                      if (_busy)
                        Container(
                          color: Colors.black54,
                          child: const Center(
                            child: CircularProgressIndicator(
                                color: Colors.amberAccent),
                          ),
                        ),
                    ],
                  ),
            floatingActionButton: _canManageAll &&
                    _showGroupsTab &&
                    _tabCtrl.index < 2
                ? FloatingActionButton.extended(
                    backgroundColor: Colors.amber.shade700,
                    foregroundColor: Colors.black,
                    onPressed: () {
                      if (_tabCtrl.index == 1) {
                        _openGroupDialog();
                      } else {
                        _openItemDialog();
                      }
                    },
                    icon: const Icon(Icons.add),
                    label: Text(
                      _tabCtrl.index == 1
                          ? _t('مجموعة جديدة', 'New Group')
                          : _t('صنف جديد', 'New Item'),
                    ),
                  )
                : null,
          ),
        );
      },
    );
  }
}
