import 'package:flutter/material.dart';
import '../../core/i18n/app_localizations.dart';
import '../../core/local_db/local_database.dart';
import '../../core/sync_engine/sync_engine.dart';
import '../permissions/staff_permissions_screen.dart';
import '../pos_sales/pos_print_bridge.dart';
import '../settings/printer_config_service.dart';
import 'reports_print_service.dart';

class _ReportViewData {
  final String title;
  final List<String> columns;
  final List<List<String>> rows;
  final List<String?> rowInvoiceIds;
  final List<ReportSummaryMetric> metrics;

  const _ReportViewData({
    required this.title,
    required this.columns,
    required this.rows,
    this.rowInvoiceIds = const [],
    this.metrics = const [],
  });
}

class ReportsScreen extends StatefulWidget {
  final Map<String, dynamic> activationRecord;
  final StaffSession staffSession;
  final SyncEngine syncEngine;
  final String initialMode;

  const ReportsScreen({
    super.key,
    required this.activationRecord,
    required this.staffSession,
    required this.syncEngine,
    this.initialMode = 'by_invoices',
  });

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  static const String _all = '__all__';

  final _localDb = LocalDatabase.instance;
  final _lc = LocaleController.instance;
  final _searchCtrl = TextEditingController();

  late String _mode;
  bool _loading = true;
  bool _exporting = false;
  String _currency = '';

  DateTime? _fromDate;
  DateTime? _toDate;
  String _selectedGroupId = _all;
  String _selectedItemId = _all;
  String _selectedPartnerId = _all;
  String _selectedInvoiceType = _all; // all | sale | purchase | stock_in | stock_out
  String _selectedPayment = _all; // all | cash | credit | visa | mastercard
  String _expiryFilter = '90'; // expired | 30 | 60 | 90 | all
  String _searchText = '';

  List> _groups = [];
  List> _items = [];
  List> _partners = [];
  List> _invoices = [];
  List> _invoiceLines = [];

  String get _tenantId => widget.activationRecord['id']?.toString() ?? '';
  String _t(String ar, String en) => _lc.isArabic ? ar : en;

  @override
  void initState() {
    super.initState();
    _mode = widget.initialMode;
    final now = DateTime.now();
    _fromDate = DateTime(now.year, now.month, 1);
    _toDate = now;
    _loadAll();
  }

  @override
  void didUpdateWidget(covariant ReportsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialMode != widget.initialMode) {
      setState(() => _mode = widget.initialMode);
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  double _d(Object? v) => (v as num?)?.toDouble() ?? double.tryParse('$v') ?? 0;

  String _fmtMoney(double v) {
    final s = v.toStringAsFixed(2);
    return _currency.isEmpty ? s : '$s $_currency';
  }

  String _fmtQty(double q) => q.toStringAsFixed(q % 1 == 0 ? 0 : 2);

  Future<Set<String>> _cols(dynamic db, String table) async {
    try {
      final rows = await db.rawQuery('PRAGMA table_info("$table")') as List;
      return rows
          .map((r) => (r as Map)['name']?.toString() ?? '')
          .where((s) => s.isNotEmpty)
          .toSet();
    } catch (_) {
      return {};
    }
  }

  Future<void> _loadAll() async {
    if (!mounted) return;
    setState(() => _loading = true);
    try {
      final settings = await PrinterConfigService.loadSettings();
      final db = await _localDb.database;

      Future<List>> fetchTable(
        String table, {
        String? orderCol,
      }) async {
        final c = await _cols(db, table);
        if (c.isEmpty) return [];
        final hasTenant = c.contains('tenant_id');
        final orderBy =
            (orderCol != null && c.contains(orderCol)) ? '$orderCol ASC' : null;
        return List>.from(
          await db.query(
            table,
            where: hasTenant ? 'tenant_id = ?' : null,
            whereArgs: hasTenant ? [_tenantId] : null,
            orderBy: orderBy,
          ),
        );
      }

      final groups = await fetchTable('item_groups', orderCol: 'name_ar');
      final items = await fetchTable('items', orderCol: 'name_ar');
      final partners = await fetchTable('partners', orderCol: 'name_ar');
      final invoices = await fetchTable('invoices');
      final lines = await fetchTable('invoice_items');

      invoices.sort((a, b) => (b['invoice_date']?.toString() ?? '')
          .compareTo(a['invoice_date']?.toString() ?? ''));

      if (!mounted) return;
      setState(() {
        _currency = settings.receiptCurrency.trim();
        _groups = groups;
        _items = items;
        _partners = partners;
        _invoices = invoices;
        _invoiceLines = lines;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      _showMsg(_t('خطأ في قراءة التقارير: $e', 'Report load error: $e'),
          isError: true);
    }
  }

  String _typeLabel(String t) {
    switch (t) {
      case 'sale':
        return _t('مبيعات', 'Sale');
      case 'purchase':
        return _t('مشتريات', 'Purchase');
      case 'stock_in':
        return _t('توريد', 'Stock In');
      case 'stock_out':
        return _t('صرف', 'Stock Out');
      default:
        return t;
    }
  }

  String _payLabel(String p) {
    switch (p.toLowerCase()) {
      case 'cash':
        return _t('كاش', 'Cash');
      case 'credit':
        return _t('آجل', 'Credit');
      case 'visa':
        return _t('فيزا', 'Visa');
      case 'mastercard':
        return _t('ماستركارد', 'Mastercard');
      default:
        return p;
    }
  }

  String _partnerName(String? id) {
    if (id == null || id.isEmpty) return '';
    for (final p in _partners) {
      if (p['id']?.toString() == id) {
        return _lc.pick(p['name_ar'] as String?, p['name_en'] as String?);
      }
    }
    return '';
  }

  String _groupName(String? id) {
    if (id == null || id.isEmpty) return _t('بدون مجموعة', 'Unassigned');
    for (final g in _groups) {
      if (g['id']?.toString() == id) {
        return _lc.pick(g['name_ar'] as String?, g['name_en'] as String?);
      }
    }
    return _t('بدون مجموعة', 'Unassigned');
  }

  String _itemName(Map<String, dynamic> it) =>
      _lc.pick(it['name_ar'] as String?, it['name_en'] as String?);

  bool _inDateRange(String? iso) {
    if (_fromDate == null && _toDate == null) return true;
    if (iso == null || iso.length < 10) return false;
    final dt = DateTime.tryParse(iso.substring(0, 10));
    if (dt == null) return false;
    if (_fromDate != null) {
      final f = DateTime(_fromDate!.year, _fromDate!.month, _fromDate!.day);
      if (dt.isBefore(f)) return false;
    }
    if (_toDate != null) {
      final t = DateTime(_toDate!.year, _toDate!.month, _toDate!.day);
      if (dt.isAfter(t)) return false;
    }
    return true;
  }

  String get _filterSummary {
    final parts = <String>[];
    if (_fromDate != null || _toDate != null) {
      final f = _fromDate?.toString().substring(0, 10) ?? '…';
      final t = _toDate?.toString().substring(0, 10) ?? '…';
      parts.add('${_t("الفترة", "Period")}: $f → $t');
    }
    if (_selectedInvoiceType != _all) {
      parts.add('${_t("النوع", "Type")}: ${_typeLabel(_selectedInvoiceType)}');
    }
    if (_selectedPayment != _all) {
      parts.add('${_t("الدفع", "Pay")}: ${_payLabel(_selectedPayment)}');
    }
    if (_selectedGroupId != _all) {
      parts.add('${_t("المجموعة", "Group")}: ${_groupName(_selectedGroupId)}');
    }
    if (_selectedItemId != _all) {
      final it =
          _items.where((x) => x['id']?.toString() == _selectedItemId).firstOrNull;
      if (it != null) {
        parts.add('${_t("الصنف", "Item")}: ${_itemName(it)}');
      }
    }
    if (_selectedPartnerId != _all) {
      parts.add('${_t("الطرف", "Partner")}: ${_partnerName(_selectedPartnerId)}');
    }
    return parts.join('  |  ');
  }

  /// بناء التقرير النشط ديناميكياً من البيانات المحملة مع الفلاتر المتقاطعة
  _ReportViewData _buildReportData() {
    final q = _searchText.trim().toLowerCase();
    final itemById = <String, Map<String, dynamic>>{
      for (final it in _items) it['id'].toString(): it,
    };
    final invById = <String, Map<String, dynamic>>{
      for (final inv in _invoices) inv['id'].toString(): inv,
    };

    // فواتير مفلترة حسب التاريخ والنوع والدفع والطرف والبحث والصنف والمجموعة
    List> filteredInvoices({
      String? forceType,
      String? forcePartnerType,
    }) {
      // مجموعة معرفات الفواتير التي تحتوي الصنف/المجموعة المحددة
      Set<String>? allowedInvoiceIds;
      if (_selectedItemId != _all || _selectedGroupId != _all) {
        allowedInvoiceIds = {};
        for (final ln in _invoiceLines) {
          final itemId = ln['item_id']?.toString() ?? '';
          final invId = ln['invoice_id']?.toString() ?? '';
          if (_selectedItemId != _all && itemId != _selectedItemId) continue;
          if (_selectedGroupId != _all) {
            final it = itemById[itemId];
            if (it?['group_id']?.toString() != _selectedGroupId) continue;
          }
          allowedInvoiceIds.add(invId);
        }
      }

      return _invoices.where((inv) {
        final id = inv['id']?.toString() ?? '';
        if (!_inDateRange(inv['invoice_date']?.toString())) return false;
        final type = inv['invoice_type']?.toString() ?? '';
        if (forceType != null && type != forceType) return false;
        if (_selectedInvoiceType != _all && type != _selectedInvoiceType) {
          return false;
        }
        final pay = (inv['payment_method']?.toString() ?? '').toLowerCase();
        if (_selectedPayment != _all && pay != _selectedPayment) return false;
        final pid = inv['partner_id']?.toString() ?? '';
        if (_selectedPartnerId != _all && pid != _selectedPartnerId) {
          return false;
        }
        if (forcePartnerType != null && pid.isNotEmpty) {
          final pRow = _partners
              .where((x) => x['id']?.toString() == pid)
              .firstOrNull;
          final pt = (pRow?['partner_type'] ?? pRow?['type'] ?? '')
              .toString()
              .toLowerCase();
          if (pt.isNotEmpty && pt != forcePartnerType && pt != 'both') {
            return false;
          }
        }
        if (allowedInvoiceIds != null && !allowedInvoiceIds.contains(id)) {
          return false;
        }
        if (q.isNotEmpty) {
          final pName = _partnerName(pid).toLowerCase();
          final note = (inv['notes'] ?? inv['note'] ?? '').toString().toLowerCase();
          if (!id.toLowerCase().contains(q) &&
              !pName.contains(q) &&
              !note.contains(q)) {
            return false;
          }
        }
        return true;
      }).toList();
    }

    switch (_mode) {
      case 'by_item':
        final qtySold = <String, double>{};
        final valSold = <String, double>{};
        final qtyBought = <String, double>{};
        final valBought = <String, double>{};

        for (final ln in _invoiceLines) {
          final inv = invById[ln['invoice_id']?.toString() ?? ''];
          if (inv == null) continue;
          if (!_inDateRange(inv['invoice_date']?.toString())) continue;
          if (_selectedPartnerId != _all &&
              inv['partner_id']?.toString() != _selectedPartnerId) {
            continue;
          }
          final itemId = ln['item_id']?.toString() ?? '';
          final qty = _d(ln['qty']);
          final total = _d(ln['line_total']);
          final type = inv['invoice_type']?.toString() ?? '';
          if (type == 'sale') {
            qtySold[itemId] = (qtySold[itemId] ?? 0) + qty;
            valSold[itemId] = (valSold[itemId] ?? 0) + total;
          } else if (type == 'purchase' || type == 'stock_in') {
            qtyBought[itemId] = (qtyBought[itemId] ?? 0) + qty;
            valBought[itemId] = (valBought[itemId] ?? 0) + total;
          }
        }

        final rows = <List<String>>[];
        var totalSales = 0.0;
        var totalPurch = 0.0;
        for (final it in _items) {
          final id = it['id']?.toString() ?? '';
          if (_selectedItemId != _all && id != _selectedItemId) continue;
          if (_selectedGroupId != _all &&
              it['group_id']?.toString() != _selectedGroupId) {
            continue;
          }
          final name = _itemName(it);
          final bc = it['barcode']?.toString() ?? '';
          if (q.isNotEmpty &&
              !name.toLowerCase().contains(q) &&
              !bc.toLowerCase().contains(q)) {
            continue;
          }
          final sV = valSold[id] ?? 0;
          final pV = valBought[id] ?? 0;
          totalSales += sV;
          totalPurch += pV;
          rows.add([
            name,
            _groupName(it['group_id']?.toString()),
            _fmtQty(_d(it['current_qty'])),
            _fmtQty(qtySold[id] ?? 0),
            _fmtMoney(sV),
            _fmtQty(qtyBought[id] ?? 0),
            _fmtMoney(pV),
          ]);
        }

        return _ReportViewData(
          title: _t('تقرير حركة ومبيعات الأصناف', 'Report by Item'),
          columns: [
            _t('الصنف', 'Item'),
            _t('المجموعة', 'Group'),
            _t('المتاح', 'Stock'),
            _t('كمية مباعة', 'Sold Qty'),
            _t('قيمة المبيعات', 'Sales Val'),
            _t('كمية مشتراة', 'Buy Qty'),
            _t('قيمة المشتريات', 'Buy Val'),
          ],
          rows: rows,
          metrics: [
            ReportSummaryMetric(
              label: _t('عدد الأصناف', 'Items'),
              value: '${rows.length}',
            ),
            ReportSummaryMetric(
              label: _t('إجمالي المبيعات', 'Total Sales'),
              value: _fmtMoney(totalSales),
            ),
            ReportSummaryMetric(
              label: _t('إجمالي المشتريات', 'Total Purchases'),
              value: _fmtMoney(totalPurch),
            ),
          ],
        );

      case 'by_group':
        final grpItemsCnt = <String, int>{};
        final grpStockVal = <String, double>{};
        final grpSales = <String, double>{};
        final grpPurch = <String, double>{};

        for (final it in _items) {
          final gid = it['group_id']?.toString() ?? '';
          grpItemsCnt[gid] = (grpItemsCnt[gid] ?? 0) + 1;
          final cost = _d(it['cost_price']) > 0
              ? _d(it['cost_price'])
              : _d(it['sale_price']);
          grpStockVal[gid] =
              (grpStockVal[gid] ?? 0) + (_d(it['current_qty']) * cost);
        }

        for (final ln in _invoiceLines) {
          final inv = invById[ln['invoice_id']?.toString() ?? ''];
          if (inv == null || !_inDateRange(inv['invoice_date']?.toString())) {
            continue;
          }
          final it = itemById[ln['item_id']?.toString() ?? ''];
          final gid = it?['group_id']?.toString() ?? '';
          final tot = _d(ln['line_total']);
          if (inv['invoice_type'] == 'sale') {
            grpSales[gid] = (grpSales[gid] ?? 0) + tot;
          } else if (inv['invoice_type'] == 'purchase') {
            grpPurch[gid] = (grpPurch[gid] ?? 0) + tot;
          }
        }

        final gids = {...grpItemsCnt.keys, ...grpSales.keys, ...grpPurch.keys};
        final rows = <List<String>>[];
        var sumS = 0.0;
        var sumStock = 0.0;
        for (final gid in gids) {
          if (_selectedGroupId != _all && gid != _selectedGroupId) continue;
          final gName = _groupName(gid);
          if (q.isNotEmpty && !gName.toLowerCase().contains(q)) continue;
          final s = grpSales[gid] ?? 0;
          final sv = grpStockVal[gid] ?? 0;
          sumS += s;
          sumStock += sv;
          rows.add([
            gName,
            '${grpItemsCnt[gid] ?? 0}',
            _fmtMoney(sv),
            _fmtMoney(s),
            _fmtMoney(grpPurch[gid] ?? 0),
          ]);
        }

        return _ReportViewData(
          title: _t('تقرير حسب المجموعات', 'Report by Group'),
          columns: [
            _t('المجموعة', 'Group'),
            _t('الأصناف', 'Items'),
            _t('قيمة المخزون', 'Stock Value'),
            _t('المبيعات', 'Sales'),
            _t('المشتريات', 'Purchases'),
          ],
          rows: rows,
          metrics: [
            ReportSummaryMetric(
              label: _t('المجموعات', 'Groups'),
              value: '${rows.length}',
            ),
            ReportSummaryMetric(
              label: _t('قيمة المخزون', 'Stock Value'),
              value: _fmtMoney(sumStock),
            ),
            ReportSummaryMetric(
              label: _t('المبيعات', 'Sales'),
              value: _fmtMoney(sumS),
            ),
          ],
        );

      case 'by_supplier':
      case 'by_customer':
        final isSupplier = _mode == 'by_supplier';
        final targetType = isSupplier ? 'supplier' : 'customer';
        final invs = filteredInvoices(
          forceType: isSupplier ? 'purchase' : 'sale',
        );
        final countByP = <String, int>{};
        final totalByP = <String, double>{};
        final creditByP = <String, double>{};

        for (final inv in invs) {
          final pid = inv['partner_id']?.toString() ?? '__none__';
          countByP[pid] = (countByP[pid] ?? 0) + 1;
          final tot = _d(inv['total_amount']);
          totalByP[pid] = (totalByP[pid] ?? 0) + tot;
          if (inv['payment_method'] == 'credit') {
            creditByP[pid] = (creditByP[pid] ?? 0) + tot;
          }
        }

        final rows = <List<String>>[];
        var grandTotal = 0.0;
        var grandCredit = 0.0;
        for (final p in _partners) {
          final pt = (p['partner_type'] ?? p['type'] ?? '')
              .toString()
              .toLowerCase();
          if (pt.isNotEmpty && pt != targetType && pt != 'both') continue;
          final pid = p['id']?.toString() ?? '';
          if (_selectedPartnerId != _all && pid != _selectedPartnerId) continue;
          final name = _lc.pick(p['name_ar'] as String?, p['name_en'] as String?);
          if (q.isNotEmpty && !name.toLowerCase().contains(q)) continue;
          final tot = totalByP[pid] ?? 0;
          final cred = creditByP[pid] ?? 0;
          grandTotal += tot;
          grandCredit += cred;
          final bal = _d(p['balance'] ?? p['current_balance']);
          rows.add([
            name,
            p['phone']?.toString() ?? '',
            '${countByP[pid] ?? 0}',
            _fmtMoney(tot),
            _fmtMoney(cred),
            _fmtMoney(bal),
          ]);
        }

        return _ReportViewData(
          title: isSupplier
              ? _t('تقرير الموردين والمشتريات', 'Report by Supplier')
              : _t('تقرير العملاء والمبيعات', 'Report by Customer'),
          columns: [
            isSupplier ? _t('المورد', 'Supplier') : _t('العميل', 'Customer'),
            _t('الهاتف', 'Phone'),
            _t('الفواتير', 'Invoices'),
            _t('الإجمالي', 'Total'),
            _t('الآجل بالفترة', 'Credit'),
            _t('الرصيد الحالي', 'Balance'),
          ],
          rows: rows,
          metrics: [
            ReportSummaryMetric(
              label: isSupplier ? _t('الموردون', 'Suppliers') : _t('العملاء', 'Customers'),
              value: '${rows.length}',
            ),
            ReportSummaryMetric(
              label: _t('إجمالي الفترة', 'Period Total'),
              value: _fmtMoney(grandTotal),
            ),
            ReportSummaryMetric(
              label: _t('مجموع الآجل', 'Credit Total'),
              value: _fmtMoney(grandCredit),
            ),
          ],
        );

      case 'by_stock_move':
        final rows = <List<String>>[];
        final invIds = <String?>[];
        var totalIn = 0.0;
        var totalOut = 0.0;

        for (final ln in _invoiceLines) {
          final inv = invById[ln['invoice_id']?.toString() ?? ''];
          if (inv == null || !_inDateRange(inv['invoice_date']?.toString())) {
            continue;
          }
          final type = inv['invoice_type']?.toString() ?? '';
          if (_selectedInvoiceType != _all && type != _selectedInvoiceType) {
            continue;
          }
          if (_selectedPartnerId != _all &&
              inv['partner_id']?.toString() != _selectedPartnerId) {
            continue;
          }
          final itemId = ln['item_id']?.toString() ?? '';
          if (_selectedItemId != _all && itemId != _selectedItemId) continue;
          final it = itemById[itemId];
          if (_selectedGroupId != _all &&
              it?['group_id']?.toString() != _selectedGroupId) {
            continue;
          }
          final name = it != null ? _itemName(it) : itemId;
          final partner = _partnerName(inv['partner_id']?.toString());
          if (q.isNotEmpty &&
              !name.toLowerCase().contains(q) &&
              !partner.toLowerCase().contains(q)) {
            continue;
          }

          final qty = _d(ln['qty']);
          if (type == 'purchase' || type == 'stock_in') {
            totalIn += qty;
          } else {
            totalOut += qty;
          }
          final rawDate = inv['invoice_date']?.toString() ?? '';
          final d = rawDate.length >= 16
              ? rawDate.substring(0, 16).replaceFirst('T', ' ')
              : rawDate;
          final invId = inv['id']?.toString() ?? '';
          rows.add([
            d,
            _typeLabel(type),
            name,
            partner.isEmpty ? '-' : partner,
            (type == 'purchase' || type == 'stock_in' ? '+' : '-') + _fmtQty(qty),
            _fmtMoney(_d(ln['line_total'])),
          ]);
          invIds.add(invId);
        }

        return _ReportViewData(
          title: _t('تقرير حركة المخزون التفصيلي', 'Stock Movement Report'),
          columns: [
            _t('التاريخ', 'Date'),
            _t('الحركة', 'Type'),
            _t('الصنف', 'Item'),
            _t('الطرف', 'Partner'),
            _t('الكمية', 'Qty'),
            _t('القيمة', 'Total'),
          ],
          rows: rows,
          rowInvoiceIds: invIds,
          metrics: [
            ReportSummaryMetric(
              label: _t('الوارد (+)', 'In (+)'),
              value: _fmtQty(totalIn),
            ),
            ReportSummaryMetric(
              label: _t('المنصرف (-)', 'Out (-)'),
              value: _fmtQty(totalOut),
            ),
            ReportSummaryMetric(
              label: _t('عدد الحركات', 'Moves'),
              value: '${rows.length}',
            ),
          ],
        );

      case 'by_expiry':
        final today = DateTime.now();
        final rows = <List<String>>[];
        var expiredCnt = 0;

        for (final it in _items) {
          if (_selectedGroupId != _all &&
              it['group_id']?.toString() != _selectedGroupId) {
            continue;
          }
          final expStr = (it['expiry_date']?.toString() ?? '').trim();
          if (expStr.length < 10) continue;
          final expDt = DateTime.tryParse(expStr.substring(0, 10));
          if (expDt == null) continue;
          final daysLeft = expDt
              .difference(DateTime(today.year, today.month, today.day))
              .inDays;

          if (_expiryFilter == 'expired' && daysLeft >= 0) continue;
          if (_expiryFilter == '30' && daysLeft > 30) continue;
          if (_expiryFilter == '60' && daysLeft > 60) continue;
          if (_expiryFilter == '90' && daysLeft > 90) continue;

          final name = _itemName(it);
          if (q.isNotEmpty && !name.toLowerCase().contains(q)) continue;
          if (daysLeft < 0) expiredCnt++;
          rows.add([
            name,
            _groupName(it['group_id']?.toString()),
            expStr.substring(0, 10),
            daysLeft < 0
                ? _t('منتهي (${daysLeft.abs()} ي)', 'Expired (${daysLeft.abs()}d)')
                : '$daysLeft ${_t("يوم", "days")}',
            _fmtQty(_d(it['current_qty'])),
          ]);
        }

        return _ReportViewData(
          title: _t('تقرير تواريخ الصلاحية', 'Expiry Report'),
          columns: [
            _t('الصنف', 'Item'),
            _t('المجموعة', 'Group'),
            _t('تاريخ الانتهاء', 'Expiry'),
            _t('المتبقي', 'Days Left'),
            _t('المتاح', 'Stock'),
          ],
          rows: rows,
          metrics: [
            ReportSummaryMetric(
              label: _t('إجمالي الأصناف', 'Matched'),
              value: '${rows.length}',
            ),
            ReportSummaryMetric(
              label: _t('منتهية الصلاحية', 'Expired'),
              value: '$expiredCnt',
            ),
          ],
        );

      case 'by_reorder':
        final rows = <List<String>>[];
        for (final it in _items) {
          if (_selectedGroupId != _all &&
              it['group_id']?.toString() != _selectedGroupId) {
            continue;
          }
          final qty = _d(it['current_qty']);
          final minQty = _d(it['reorder_level'] ?? it['min_qty'] ?? 5);
          if (qty > minQty) continue;
          final name = _itemName(it);
          if (q.isNotEmpty && !name.toLowerCase().contains(q)) continue;
          final shortage = (minQty - qty).clamp(0.0, double.infinity).toDouble();
          rows.add([
            name,
            _groupName(it['group_id']?.toString()),
            _fmtQty(qty),
            _fmtQty(minQty),
            _fmtQty(shortage),
          ]);
        }

        return _ReportViewData(
          title: _t('تقرير حد الطلب والنواقص', 'Reorder Alerts'),
          columns: [
            _t('الصنف', 'Item'),
            _t('المجموعة', 'Group'),
            _t('الكمية الحالية', 'Current'),
            _t('حد الطلب', 'Min Level'),
            _t('العجز المقترح', 'Shortage'),
          ],
          rows: rows,
          metrics: [
            ReportSummaryMetric(
              label: _t('أصناف تحتاج طلب', 'Low Stock Items'),
              value: '${rows.length}',
            ),
          ],
        );

      case 'financial':
        final invs = filteredInvoices();
        var salesTotal = 0.0;
        var purchTotal = 0.0;
        var cashSales = 0.0;
        var creditSales = 0.0;
        var visaSales = 0.0;
        var masterSales = 0.0;
        var discounts = 0.0;

        for (final inv in invs) {
          final tot = _d(inv['total_amount']);
          final type = inv['invoice_type']?.toString() ?? '';
          final pay = (inv['payment_method']?.toString() ?? 'cash').toLowerCase();
          discounts += _d(inv['discount'] ?? inv['discount_amount']);
          if (type == 'sale') {
            salesTotal += tot;
            if (pay == 'cash') cashSales += tot;
            if (pay == 'credit') creditSales += tot;
            if (pay == 'visa') visaSales += tot;
            if (pay == 'mastercard') masterSales += tot;
          } else if (type == 'purchase') {
            purchTotal += tot;
          }
        }
        final netCashFlow = salesTotal - purchTotal;

        final metrics = [
          ReportSummaryMetric(
            label: _t('إجمالي المبيعات', 'Total Sales'),
            value: _fmtMoney(salesTotal),
          ),
          ReportSummaryMetric(
            label: _t('مبيعات كاش', 'Cash Sales'),
            value: _fmtMoney(cashSales),
          ),
          ReportSummaryMetric(
            label: _t('مبيعات آجل', 'Credit Sales'),
            value: _fmtMoney(creditSales),
          ),
          ReportSummaryMetric(
            label: _t('مبيعات فيزا', 'Visa Sales'),
            value: _fmtMoney(visaSales),
          ),
          ReportSummaryMetric(
            label: _t('مبيعات ماستركارد', 'Mastercard Sales'),
            value: _fmtMoney(masterSales),
          ),
          ReportSummaryMetric(
            label: _t('إجمالي المشتريات', 'Total Purchases'),
            value: _fmtMoney(purchTotal),
          ),
          ReportSummaryMetric(
            label: _t('الخصومات الممنوحة', 'Total Discounts'),
            value: _fmtMoney(discounts),
          ),
          ReportSummaryMetric(
            label: _t('الصافي (مبيعات - مشتريات)', 'Net Cash Flow'),
            value: _fmtMoney(netCashFlow),
          ),
        ];

        return _ReportViewData(
          title: _t('التقرير المالي الشامل (Z-Report)', 'Financial Summary'),
          columns: [
            _t('البند المالي', 'Metric'),
            _t('القيمة', 'Amount'),
          ],
          rows: metrics.map((m) => [m.label, m.value]).toList(),
          metrics: [
            ReportSummaryMetric(
              label: _t('المبيعات', 'Sales'),
              value: _fmtMoney(salesTotal),
            ),
            ReportSummaryMetric(
              label: _t('المشتريات', 'Purchases'),
              value: _fmtMoney(purchTotal),
            ),
            ReportSummaryMetric(
              label: _t('الصافي', 'Net'),
              value: _fmtMoney(netCashFlow),
            ),
          ],
        );

      case 'by_invoices':
      case 'cross_filter':
      default:
        final invs = filteredInvoices();
        final rows = <List<String>>[];
        final invIds = <String?>[];
        var sumTotal = 0.0;
        var sumQty = 0.0;

        for (final inv in invs) {
          final id = inv['id']?.toString() ?? '';
          final tot = _d(inv['total_amount']);
          sumTotal += tot;
          final rawDate = inv['invoice_date']?.toString() ?? '';
          final d = rawDate.length >= 16
              ? rawDate.substring(0, 16).replaceFirst('T', ' ')
              : rawDate;
          final pName = _partnerName(inv['partner_id']?.toString());
          var matchedQty = 0.0;
          if (_selectedItemId != _all) {
            for (final ln in _invoiceLines) {
              if (ln['invoice_id']?.toString() == id &&
                  ln['item_id']?.toString() == _selectedItemId) {
                matchedQty += _d(ln['qty']);
              }
            }
            sumQty += matchedQty;
          }

          rows.add([
            id.length > 8 ? id.substring(0, 8) : id,
            d,
            _typeLabel(inv['invoice_type']?.toString() ?? ''),
            pName.isEmpty ? '-' : pName,
            _payLabel(inv['payment_method']?.toString() ?? 'cash'),
            if (_selectedItemId != _all) _fmtQty(matchedQty),
            _fmtMoney(tot),
          ]);
          invIds.add(id);
        }

        return _ReportViewData(
          title: _mode == 'cross_filter'
              ? _t('تقرير التصفية المتقاطعة', 'Cross-Filter Report')
              : _t('تقرير الفواتير', 'Invoices Report'),
          columns: [
            _t('رقم الفاتورة', 'Inv #'),
            _t('التاريخ', 'Date'),
            _t('النوع', 'Type'),
            _t('العميل / المورد', 'Partner'),
            _t('الدفع', 'Payment'),
            if (_selectedItemId != _all) _t('كمية الصنف', 'Item Qty'),
            _t('الإجمالي', 'Total'),
          ],
          rows: rows,
          rowInvoiceIds: invIds,
          metrics: [
            ReportSummaryMetric(
              label: _t('عدد الفواتير', 'Invoices'),
              value: '${rows.length}',
            ),
            if (_selectedItemId != _all)
              ReportSummaryMetric(
                label: _t('مجموع كمية الصنف', 'Item Qty Sum'),
                value: _fmtQty(sumQty),
              ),
            ReportSummaryMetric(
              label: _t('إجمالي الفواتير', 'Total Amount'),
              value: _fmtMoney(sumTotal),
            ),
          ],
        );
    }
  }

  Future<void> _showInvoiceDetailsDialog(String invoiceId) async {
    final inv =
        _invoices.where((i) => i['id']?.toString() == invoiceId).firstOrNull;
    if (inv == null) return;
    final lines = _invoiceLines
        .where((l) => l['invoice_id']?.toString() == invoiceId)
        .toList();
    final company = PosPrintBridge.resolveCompanyName(
      widget.activationRecord,
      isArabic: _lc.isArabic,
    );

    await showDialog<void>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: _lc.direction,
        child: AlertDialog(
          backgroundColor: const Color(0xFF18222C),
          title: Text(
            '${_typeLabel(inv['invoice_type']?.toString() ?? '')} #'
            '${invoiceId.length > 10 ? invoiceId.substring(0, 10) : invoiceId}',
            style: const TextStyle(color: Colors.amberAccent, fontSize: 15),
          ),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${_t("الطرف", "Partner")}: ${_partnerName(inv['partner_id']?.toString()).isEmpty ? "-" : _partnerName(inv['partner_id']?.toString())}'
                  '  •  ${_payLabel(inv['payment_method']?.toString() ?? 'cash')}',
                  style: const TextStyle(color: Colors.white70, fontSize: 12.5),
                ),
                const Divider(color: Colors.white12, height: 18),
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: lines.length,
                    separatorBuilder: (_, __) =>
                        const Divider(color: Colors.white12, height: 8),
                    itemBuilder: (_, idx) {
                      final l = lines[idx];
                      final it = _items
                          .where((x) => x['id']?.toString() == l['item_id']?.toString())
                          .firstOrNull;
                      return Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Text(
                              it != null ? _itemName(it) : '${l['item_id']}',
                              style: const TextStyle(
                                  color: Colors.white, fontSize: 12.5),
                            ),
                          ),
                          Text(
                            '${_fmtQty(_d(l['qty']))} × ${_fmtMoney(_d(l['unit_price']))} = ${_fmtMoney(_d(l['line_total']))}',
                            style: const TextStyle(
                                color: Colors.tealAccent, fontSize: 11.5),
                          ),
                        ],
                      );
                    },
                  ),
                ),
                const Divider(color: Colors.white12, height: 18),
                Text(
                  '${_t("الصافي النهائي", "Total")}: ${_fmtMoney(_d(inv['total_amount']))}',
                  style: const TextStyle(
                    color: Colors.amberAccent,
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                  ),
                ),
              ],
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
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.teal.shade500,
                foregroundColor: Colors.black,
              ),
              onPressed: () async {
                await PrinterConfigService.printInvoiceFromDb(
                  invoiceId: invoiceId,
                  companyName: company,
                  isArabic: _lc.isArabic,
                );
              },
              icon: const Icon(Icons.print_rounded, size: 17),
              label: Text(_t('طباعة حرارية', 'Print Thermal')),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _export(_ReportViewData report, String action) async {
    if (_exporting) return;
    setState(() => _exporting = true);
    try {
      final company = PosPrintBridge.resolveCompanyName(
        widget.activationRecord,
        isArabic: _lc.isArabic,
      );
      final payload = ReportExportPayload(
        title: report.title,
        companyName: company,
        filterSummary: _filterSummary,
        columns: report.columns,
        rows: report.rows,
        metrics: report.metrics,
        isArabic: _lc.isArabic,
      );

      if (action == 'print_a4') {
        await ReportsPrintService.printReportA4(payload);
      } else if (action == 'save_pdf') {
        final path = await ReportsPrintService.saveReportPdf(payload);
        _showMsg(_t('تم حفظ PDF:\n$path', 'Saved PDF:\n$path'));
      } else if (action == 'csv') {
        final path = await ReportsPrintService.saveReportCsv(payload);
        _showMsg(_t('تم تصدير Excel CSV:\n$path', 'Saved CSV:\n$path'));
      } else if (action == 'thermal_z') {
        final zMetrics = report.rows
            .map((r) => ReportSummaryMetric(
                  label: r.isNotEmpty ? r[0] : '',
                  value: r.length > 1 ? r[1] : '',
                ))
            .toList();
        await ReportsPrintService.printFinancialThermalSummary(
          companyName: company,
          title: report.title,
          filterSummary: _filterSummary,
          metrics: zMetrics,
          isArabic: _lc.isArabic,
        );
      }
    } catch (e) {
      _showMsg(_t('تعذر التصدير/الطباعة: $e', 'Export failed: $e'),
          isError: true);
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _pickDateRange() async {
    final now = DateTime.now();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(now.year + 2),
      initialDateRange: _fromDate != null && _toDate != null
          ? DateTimeRange(start: _fromDate!, end: _toDate!)
          : null,
    );
    if (picked == null) return;
    setState(() {
      _fromDate = picked.start;
      _toDate = picked.end;
    });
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

  Widget _dropFilter({
    required String label,
    required String value,
    required List<DropdownMenuItem<String>> items,
    required ValueChanged<String> onChanged,
  }) {
    final valid = items.any((i) => i.value == value) ? value : _all;
    return SizedBox(
      width: 170,
      child: DropdownButtonFormField<String>(
        value: valid,
        isExpanded: true,
        dropdownColor: const Color(0xFF18222C),
        style: const TextStyle(color: Colors.white, fontSize: 12),
        decoration: InputDecoration(
          labelText: label,
          labelStyle: const TextStyle(color: Colors.white54, fontSize: 11),
          filled: true,
          fillColor: const Color(0xFF101820),
          isDense: true,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide.none,
          ),
        ),
        items: items,
        onChanged: (v) => onChanged(v ?? _all),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final modes = <(String, String)>[
      ('by_item', _t('بالصنف', 'By Item')),
      ('by_group', _t('بالمجموعة', 'By Group')),
      ('by_supplier', _t('بالمورد', 'By Supplier')),
      ('by_customer', _t('بالعميل', 'By Customer')),
      ('by_invoices', _t('الفواتير', 'Invoices')),
      ('by_stock_move', _t('حركة المخزن', 'Stock Move')),
      ('by_expiry', _t('الصلاحية', 'Expiry')),
      ('by_reorder', _t('حد الطلب', 'Reorder')),
      ('cross_filter', _t('متقاطع', 'Cross-Filter')),
      ('financial', _t('مالي (Z)', 'Financial')),
    ];

    return ValueListenableBuilder<Locale>(
      valueListenable: _lc.locale,
      builder: (context, _, __) {
        final report = _buildReportData();
        return Directionality(
          textDirection: _lc.direction,
          child: Scaffold(
            backgroundColor: const Color(0xFF101820),
            appBar: AppBar(
              backgroundColor: const Color(0xFF18222C),
              title: Text(report.title, style: const TextStyle(fontSize: 15)),
              actions: [
                if (_mode == 'financial')
                  IconButton(
                    tooltip: _t('طباعة Z-Report حراري', 'Print Thermal Z-Report'),
                    onPressed:
                        _exporting ? null : () => _export(report, 'thermal_z'),
                    icon: const Icon(
                      Icons.receipt_long_rounded,
                      color: Colors.tealAccent,
                    ),
                  ),
                IconButton(
                  tooltip: _t('طباعة A4 PDF', 'Print A4 PDF'),
                  onPressed:
                      _exporting ? null : () => _export(report, 'print_a4'),
                  icon: const Icon(Icons.print_rounded, color: Colors.amberAccent),
                ),
                IconButton(
                  tooltip: _t('حفظ PDF', 'Save PDF'),
                  onPressed:
                      _exporting ? null : () => _export(report, 'save_pdf'),
                  icon: const Icon(
                    Icons.picture_as_pdf_rounded,
                    color: Colors.cyanAccent,
                  ),
                ),
                IconButton(
                  tooltip: _t('تصدير Excel CSV', 'Export CSV'),
                  onPressed: _exporting ? null : () => _export(report, 'csv'),
                  icon: const Icon(
                    Icons.table_view_rounded,
                    color: Colors.lightGreenAccent,
                  ),
                ),
                IconButton(
                  tooltip: _t('تحديث', 'Refresh'),
                  onPressed: _loadAll,
                  icon: const Icon(Icons.refresh, color: Colors.white70),
                ),
              ],
            ),
            body: _loading
                ? const Center(
                    child: CircularProgressIndicator(color: Colors.amber),
                  )
                : Column(
                    children: [
                      // مبدّل نوع التقرير
                      Container(
                        height: 44,
                        color: const Color(0xFF141D26),
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          children: modes
                              .map(
                                (m) => Padding(
                                  padding:
                                      const EdgeInsetsDirectional.only(end: 6),
                                  child: ChoiceChip(
                                    label: Text(
                                      m.$2,
                                      style: const TextStyle(fontSize: 12),
                                    ),
                                    selected: _mode == m.$1,
                                    selectedColor: Colors.amber.shade700,
                                    onSelected: (_) =>
                                        setState(() => _mode = m.$1),
                                  ),
                                ),
                              )
                              .toList(),
                        ),
                      ),

                      // شريط الفلاتر المتقاطعة
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        color: const Color(0xFF18222C),
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            SizedBox(
                              width: 190,
                              child: TextField(
                                controller: _searchCtrl,
                                onChanged: (v) =>
                                    setState(() => _searchText = v),
                                style: const TextStyle(
                                    color: Colors.white, fontSize: 12.5),
                                decoration: InputDecoration(
                                  hintText: _t('بحث سريع...', 'Search...'),
                                  hintStyle: const TextStyle(
                                      color: Colors.white38, fontSize: 12),
                                  prefixIcon: const Icon(Icons.search,
                                      color: Colors.amber, size: 17),
                                  filled: true,
                                  fillColor: const Color(0xFF101820),
                                  isDense: true,
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(8),
                                    borderSide: BorderSide.none,
                                  ),
                                ),
                              ),
                            ),
                            if (_mode != 'by_expiry' && _mode != 'by_reorder')
                              OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: Colors.cyanAccent,
                                  side: const BorderSide(
                                    color: Colors.cyanAccent,
                                  ),
                                ),
                                onPressed: _pickDateRange,
                                icon: const Icon(Icons.date_range_rounded,
                                    size: 16),
                                label: Text(
                                  _fromDate == null
                                      ? _t('كل التواريخ', 'All Dates')
                                      : '${_fromDate!.toString().substring(0, 10)} → ${_toDate?.toString().substring(0, 10) ?? ""}',
                                  style: const TextStyle(fontSize: 11.5),
                                ),
                              ),
                            if (_mode == 'by_expiry')
                              _dropFilter(
                                label: _t('مدة الصلاحية', 'Window'),
                                value: _expiryFilter,
                                items: [
                                  DropdownMenuItem(
                                      value: 'expired',
                                      child: Text(_t('منتهية فقط', 'Expired'))),
                                  DropdownMenuItem(
                                      value: '30',
                                      child: Text(_t('خلال 30 يوم', '30 Days'))),
                                  DropdownMenuItem(
                                      value: '60',
                                      child: Text(_t('خلال 60 يوم', '60 Days'))),
                                  DropdownMenuItem(
                                      value: '90',
                                      child: Text(_t('خلال 90 يوم', '90 Days'))),
                                  DropdownMenuItem(
                                      value: 'all',
                                      child: Text(_t('الكل', 'All'))),
                                ],
                                onChanged: (v) =>
                                    setState(() => _expiryFilter = v),
                              ),
                            if (_groups.isNotEmpty)
                              _dropFilter(
                                label: _t('المجموعة', 'Group'),
                                value: _selectedGroupId,
                                items: [
                                  DropdownMenuItem(
                                      value: _all,
                                      child: Text(_t('الكل', 'All'))),
                                  ..._groups.map((g) => DropdownMenuItem(
                                        value: g['id'].toString(),
                                        child: Text(
                                          _lc.pick(g['name_ar'] as String?,
                                              g['name_en'] as String?),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      )),
                                ],
                                onChanged: (v) =>
                                    setState(() => _selectedGroupId = v),
                              ),
                            if (_items.isNotEmpty &&
                                _mode != 'by_group' &&
                                _mode != 'by_expiry' &&
                                _mode != 'by_reorder')
                              _dropFilter(
                                label: _t('الصنف (فلترة فواتيره)', 'Item'),
                                value: _selectedItemId,
                                items: [
                                  DropdownMenuItem(
                                      value: _all,
                                      child: Text(_t('كل الأصناف', 'All Items'))),
                                  ..._items.map((it) => DropdownMenuItem(
                                        value: it['id'].toString(),
                                        child: Text(
                                          _itemName(it),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      )),
                                ],
                                onChanged: (v) =>
                                    setState(() => _selectedItemId = v),
                              ),
                            if (_partners.isNotEmpty &&
                                _mode != 'by_group' &&
                                _mode != 'by_expiry' &&
                                _mode != 'by_reorder')
                              _dropFilter(
                                label: _t('المورد / العميل', 'Partner'),
                                value: _selectedPartnerId,
                                items: [
                                  DropdownMenuItem(
                                      value: _all,
                                      child: Text(_t('الكل', 'All'))),
                                  ..._partners.map((p) => DropdownMenuItem(
                                        value: p['id'].toString(),
                                        child: Text(
                                          _lc.pick(p['name_ar'] as String?,
                                              p['name_en'] as String?),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      )),
                                ],
                                onChanged: (v) =>
                                    setState(() => _selectedPartnerId = v),
                              ),
                            if (_mode == 'by_invoices' ||
                                _mode == 'cross_filter' ||
                                _mode == 'by_stock_move')
                              _dropFilter(
                                label: _t('نوع الفاتورة', 'Doc Type'),
                                value: _selectedInvoiceType,
                                items: [
                                  DropdownMenuItem(
                                      value: _all,
                                      child: Text(_t('الكل', 'All'))),
                                  DropdownMenuItem(
                                      value: 'sale',
                                      child: Text(_t('مبيعات', 'Sale'))),
                                  DropdownMenuItem(
                                      value: 'purchase',
                                      child: Text(_t('مشتريات', 'Purchase'))),
                                  DropdownMenuItem(
                                      value: 'stock_in',
                                      child: Text(_t('توريد', 'Stock In'))),
                                  DropdownMenuItem(
                                      value: 'stock_out',
                                      child: Text(_t('صرف', 'Stock Out'))),
                                ],
                                onChanged: (v) =>
                                    setState(() => _selectedInvoiceType = v),
                              ),
                            if (_mode == 'by_invoices' ||
                                _mode == 'cross_filter' ||
                                _mode == 'financial')
                              _dropFilter(
                                label: _t('طريقة الدفع', 'Payment'),
                                value: _selectedPayment,
                                items: [
                                  DropdownMenuItem(
                                      value: _all,
                                      child: Text(_t('الكل', 'All'))),
                                  DropdownMenuItem(
                                      value: 'cash',
                                      child: Text(_t('كاش', 'Cash'))),
                                  DropdownMenuItem(
                                      value: 'credit',
                                      child: Text(_t('آجل', 'Credit'))),
                                  DropdownMenuItem(
                                      value: 'visa',
                                      child: Text(_t('فيزا', 'Visa'))),
                                  DropdownMenuItem(
                                      value: 'mastercard',
                                      child:
                                          Text(_t('ماستركارد', 'Mastercard'))),
                                ],
                                onChanged: (v) =>
                                    setState(() => _selectedPayment = v),
                              ),
                          ],
                        ),
                      ),

                      // بطاقات الملخص
                      if (report.metrics.isNotEmpty)
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: report.metrics
                                .map(
                                  (m) => Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 7,
                                    ),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF18222C),
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(
                                        color:
                                            Colors.amber.withValues(alpha: 0.25),
                                      ),
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          m.label,
                                          style: const TextStyle(
                                            color: Colors.white54,
                                            fontSize: 11,
                                          ),
                                        ),
                                        Text(
                                          m.value,
                                          style: const TextStyle(
                                            color: Colors.amberAccent,
                                            fontWeight: FontWeight.bold,
                                            fontSize: 14,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                )
                                .toList(),
                          ),
                        ),

                      // جدول النتائج مع التمرير الأفقي والعمودي
                      Expanded(
                        child: report.rows.isEmpty
                            ? Center(
                                child: Text(
                                  _t('لا توجد بيانات مطابقة للفلاتر المختارة',
                                      'No records match current filters'),
                                  style: const TextStyle(color: Colors.white54),
                                ),
                              )
                            : SingleChildScrollView(
                                padding: const EdgeInsets.all(10),
                                child: SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  child: Card(
                                    color: const Color(0xFF18222C),
                                    child: DataTable(
                                      headingRowColor: WidgetStateProperty.all(
                                        const Color(0xFF141D26),
                                      ),
                                      columnSpacing: 18,
                                      columns: [
                                        ...report.columns.map(
                                          (c) => DataColumn(
                                            label: Text(
                                              c,
                                              style: const TextStyle(
                                                color: Colors.amberAccent,
                                                fontWeight: FontWeight.bold,
                                                fontSize: 12.5,
                                              ),
                                            ),
                                          ),
                                        ),
                                        if (report.rowInvoiceIds.isNotEmpty)
                                          DataColumn(
                                            label: Text(
                                              _t('طباعة', 'Print'),
                                              style: const TextStyle(
                                                color: Colors.tealAccent,
                                                fontWeight: FontWeight.bold,
                                                fontSize: 12.5,
                                              ),
                                            ),
                                          ),
                                      ],
                                      rows: List.generate(
                                        report.rows.length,
                                        (rIdx) {
                                          final r = report.rows[rIdx];
                                          final invId =
                                              rIdx < report.rowInvoiceIds.length
                                                  ? report.rowInvoiceIds[rIdx]
                                                  : null;
                                          return DataRow(
                                            onSelectChanged: invId != null
                                                ? (_) =>
                                                    _showInvoiceDetailsDialog(
                                                        invId)
                                                : null,
                                            cells: [
                                              ...r.map(
                                                (cell) => DataCell(
                                                  Text(
                                                    cell,
                                                    style: const TextStyle(
                                                      color: Colors.white,
                                                      fontSize: 12,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                              if (report
                                                  .rowInvoiceIds.isNotEmpty)
                                                DataCell(
                                                  invId == null
                                                      ? const SizedBox.shrink()
                                                      : IconButton(
                                                          tooltip: _t(
                                                            'تفاصيل وطباعة حرارية',
                                                            'Details & Print',
                                                          ),
                                                          onPressed: () =>
                                                              _showInvoiceDetailsDialog(
                                                                  invId),
                                                          icon: const Icon(
                                                            Icons.print_rounded,
                                                            color: Colors
                                                                .tealAccent,
                                                            size: 18,
                                                          ),
                                                        ),
                                                ),
                                            ],
                                          );
                                        },
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                      ),
                    ],
                  ),
          ),
        );
      },
    );
  }
}
