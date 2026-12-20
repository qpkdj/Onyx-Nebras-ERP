import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/i18n/app_localizations.dart';
import '../../core/local_db/local_database.dart';
import '../../core/sync_engine/sync_engine.dart';
import '../permissions/staff_permissions_screen.dart';
import 'report_exporter.dart';

class ReportsScreen extends StatefulWidget {
  final Map<String, dynamic> activationRecord;
  final StaffSession staffSession;
  final SyncEngine syncEngine;

  /// 'by_item' | 'by_group' | 'by_supplier' | 'by_customer' | 'by_invoices' |
  /// 'by_stock_move' | 'by_expiry' | 'by_reorder' | 'cross_filter' | 'financial'
  final String initialMode;

  const ReportsScreen({
    super.key,
    required this.activationRecord,
    required this.staffSession,
    required this.syncEngine,
    this.initialMode = 'cross_filter',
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
  bool _isLoading = true;
  bool _isExporting = false;
  bool _showFilters = true;
  String? _loadError;

  // خيارات الفلاتر المحملة من SQLite
  List> _branches = [];
  List> _groups = [];
  List> _items = [];
  List> _partners = [];

  // قيم الفلاتر الحالية
  DateTime? _dateFrom;
  DateTime? _dateTo;
  String _branchId = _all;
  String _groupId = _all;
  String _itemId = _all;
  String _partnerId = _all;
  String _invoiceType = _all; // all | sale | purchase | stock_in | stock_out
  String _paymentMethod = _all; // all | cash | credit | visa | mastercard
  String _searchText = '';
  int _expiryDaysWindow = 60; // -1 الكل، 0 منتهي، 30، 60، 90

  // نتائج التقارير
  List> _rows = [];
  Map<String, dynamic> _crossSummary = const {
    'inv_count': 0,
    'line_count': 0,
    'total_qty': 0.0,
    'total_amount': 0.0,
  };
  Map<String, dynamic> _financial = const {};

  String get _tenantId => widget.activationRecord['id']?.toString() ?? '';
  bool get _canView =>
      widget.staffSession.isManager || widget.staffSession.canViewReports;

  String get _companyName {
    final candidates = [
      widget.activationRecord['shop_name'],
      widget.activationRecord['business_name'],
      widget.activationRecord['company_name'],
      widget.activationRecord['customer_name'],
    ];
    for (final c in candidates) {
      final s = c?.toString().trim() ?? '';
      if (s.isNotEmpty) return s;
    }
    return _t('أونكس نبراس ERP', 'Onyx Nebras ERP');
  }

  String _t(String ar, String en) => _lc.isArabic ? ar : en;

  @override
  void initState() {
    super.initState();
    _mode = widget.initialMode;
    final now = DateTime.now();
    _dateFrom = DateTime(now.year, now.month, now.day).subtract(
      const Duration(days: 30),
    );
    _dateTo = DateTime(now.year, now.month, now.day);
    if (_canView) {
      _initAndRun();
    } else {
      _isLoading = false;
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _initAndRun() async {
    await _loadFilterOptions();
    await _runReport();
  }

  Future<void> _loadFilterOptions() async {
    final db = await _localDb.database;
    final branches = await _localDb.getBranches(_tenantId);
    final groups = await db.query(
      'item_groups',
      where: 'tenant_id = ?',
      whereArgs: [_tenantId],
      orderBy: 'name_ar ASC',
    );
    final items = await db.query(
      'items',
      columns: ['id', 'name_ar', 'name_en', 'group_id', 'barcode'],
      where: 'tenant_id = ?',
      whereArgs: [_tenantId],
      orderBy: 'name_ar ASC',
    );
    final partners = await db.query(
      'partners',
      columns: ['id', 'partner_type', 'name_ar', 'name_en', 'balance'],
      where: 'tenant_id = ?',
      whereArgs: [_tenantId],
      orderBy: 'name_ar ASC',
    );

    if (!mounted) return;
    setState(() {
      _branches = branches;
      _groups = List>.from(groups);
      _items = List>.from(items);
      _partners = List>.from(partners);
    });
  }

  String _fmtDate(DateTime d) {
    final y = d.year.toString().padLeft(4, '0');
    final m = d.month.toString().padLeft(2, '0');
    final day = d.day.toString().padLeft(2, '0');
    return '$y-$m-$day';
  }

  String _fmtDateTime(String? raw) {
    if (raw == null || raw.isEmpty) return '';
    return raw.length >= 16 ? raw.substring(0, 16).replaceFirst('T', ' ') : raw;
  }

  String _fmtNum(num? v, {int decimals = 2}) {
    final val = (v ?? 0).toDouble();
    return val.toStringAsFixed(decimals);
  }

  String _fmtQty(num? v) {
    final val = (v ?? 0).toDouble();
    return val.toStringAsFixed(val % 1 == 0 ? 0 : 2);
  }

  DateTime? _parseIsoDate(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final clean = raw.trim();
    final datePart = clean.length >= 10 ? clean.substring(0, 10) : clean;
    return DateTime.tryParse(datePart);
  }

  String get _currentBranchLabel {
    if (_branchId == _all) return _t('كل الفروع', 'All Branches');
    for (final b in _branches) {
      if (b['id'] == _branchId) {
        return _lc.pick(b['name_ar'] as String?, b['name_en'] as String?);
      }
    }
    return _t('كل الفروع', 'All Branches');
  }

  String get _currentDateRangeLabel {
    if (!_usesDates) return _t('الوضع الحالي', 'Current Snapshot');
    if (_dateFrom == null && _dateTo == null) {
      return _t('كل التواريخ', 'All Dates');
    }
    final fromStr = _dateFrom != null ? _fmtDate(_dateFrom!) : '...';
    final toStr = _dateTo != null ? _fmtDate(_dateTo!) : '...';
    return '$fromStr - $toStr';
  }

  (List<String>, List<Object?>) _invoiceConditions({
    bool includeType = true,
    bool includePayment = true,
  }) {
    final clauses = <String>['inv.tenant_id = ?'];
    final args = <Object?>[_tenantId];

    if (_dateFrom != null) {
      clauses.add('substr(inv.invoice_date, 1, 10) >= ?');
      args.add(_fmtDate(_dateFrom!));
    }
    if (_dateTo != null) {
      clauses.add('substr(inv.invoice_date, 1, 10) <= ?');
      args.add(_fmtDate(_dateTo!));
    }
    if (_branchId != _all) {
      clauses.add('inv.branch_id = ?');
      args.add(_branchId);
    }
    if (includeType && _invoiceType != _all) {
      clauses.add('inv.invoice_type = ?');
      args.add(_invoiceType);
    }
    if (includePayment && _paymentMethod != _all) {
      clauses.add('inv.payment_method = ?');
      args.add(_paymentMethod);
    }

    return (clauses, args);
  }

  Future<void> _runReport() async {
    if (!_canView) return;
    setState(() {
      _isLoading = true;
      _loadError = null;
    });

    try {
      final db = await _localDb.database;
      final q = _searchText.trim().toLowerCase();

      switch (_mode) {
        case 'by_item':
          final (invClauses, invArgs) = _invoiceConditions();
          if (_groupId != _all) {
            invClauses.add('i.group_id = ?');
            invArgs.add(_groupId);
          }
          if (q.isNotEmpty) {
            invClauses.add(
              '(LOWER(i.name_ar) LIKE ? OR LOWER(COALESCE(i.name_en, \'\')) LIKE ? OR LOWER(COALESCE(i.barcode, \'\')) LIKE ?)',
            );
            invArgs.addAll(['%$q%', '%$q%', '%$q%']);
          }
          final rows = await db.rawQuery(
            '''
            SELECT i.id AS item_id, i.name_ar, i.name_en, i.barcode,
                   g.name_ar AS group_name_ar, g.name_en AS group_name_en,
                   COALESCE(SUM(CASE WHEN inv.invoice_type = 'sale' THEN ii.qty ELSE 0 END), 0) AS sale_qty,
                   COALESCE(SUM(CASE WHEN inv.invoice_type = 'sale' THEN ii.line_total ELSE 0 END), 0) AS sale_total,
                   COALESCE(SUM(CASE WHEN inv.invoice_type = 'purchase' THEN ii.qty ELSE 0 END), 0) AS purchase_qty,
                   COALESCE(SUM(CASE WHEN inv.invoice_type = 'purchase' THEN ii.line_total ELSE 0 END), 0) AS purchase_total,
                   COALESCE(SUM(CASE WHEN inv.invoice_type = 'stock_in' THEN ii.qty ELSE 0 END), 0) AS in_qty,
                   COALESCE(SUM(CASE WHEN inv.invoice_type = 'stock_out' THEN ii.qty ELSE 0 END), 0) AS out_qty,
                   COUNT(DISTINCT inv.id) AS inv_count
            FROM invoice_items ii
            INNER JOIN invoices inv ON inv.id = ii.invoice_id
            INNER JOIN items i ON i.id = ii.item_id
            LEFT JOIN item_groups g ON g.id = i.group_id
            WHERE ${invClauses.join(' AND ')}
            GROUP BY i.id, i.name_ar, i.name_en, i.barcode, g.name_ar, g.name_en
            ORDER BY sale_total DESC, purchase_total DESC, i.name_ar ASC
            ''',
            invArgs,
          );
          _rows = List>.from(rows);
          break;

        case 'by_group':
          final (invClauses, invArgs) = _invoiceConditions();
          final rows = await db.rawQuery(
            '''
            SELECT COALESCE(i.group_id, '') AS group_id,
                   g.name_ar AS group_name_ar, g.name_en AS group_name_en,
                   COUNT(DISTINCT i.id) AS items_count,
                   COALESCE(SUM(CASE WHEN inv.invoice_type = 'sale' THEN ii.qty ELSE 0 END), 0) AS sale_qty,
                   COALESCE(SUM(CASE WHEN inv.invoice_type = 'sale' THEN ii.line_total ELSE 0 END), 0) AS sale_total,
                   COALESCE(SUM(CASE WHEN inv.invoice_type = 'sale' THEN ii.qty * i.cost_price ELSE 0 END), 0) AS est_cogs,
                   COALESCE(SUM(CASE WHEN inv.invoice_type = 'purchase' THEN ii.qty ELSE 0 END), 0) AS purchase_qty,
                   COALESCE(SUM(CASE WHEN inv.invoice_type = 'purchase' THEN ii.line_total ELSE 0 END), 0) AS purchase_total
            FROM invoice_items ii
            INNER JOIN invoices inv ON inv.id = ii.invoice_id
            INNER JOIN items i ON i.id = ii.item_id
            LEFT JOIN item_groups g ON g.id = i.group_id
            WHERE ${invClauses.join(' AND ')}
            GROUP BY COALESCE(i.group_id, ''), g.name_ar, g.name_en
            ORDER BY sale_total DESC, purchase_total DESC
            ''',
            invArgs,
          );
          _rows = List>.from(rows).where((r) {
            if (q.isEmpty) return true;
            final nAr = (r['group_name_ar'] as String? ?? '').toLowerCase();
            final nEn = (r['group_name_en'] as String? ?? '').toLowerCase();
            return nAr.contains(q) || nEn.contains(q);
          }).toList();
          break;

        case 'by_supplier':
        case 'by_customer':
          final isSupplier = _mode == 'by_supplier';
          final invType = isSupplier ? 'purchase' : 'sale';
          final pType = isSupplier ? 'supplier' : 'customer';

          final joinClauses = <String>[
            'inv.partner_id = p.id',
            'inv.tenant_id = ?',
            'inv.invoice_type = ?',
          ];
          final joinArgs = <Object?>[_tenantId, invType];
          if (_dateFrom != null) {
            joinClauses.add('substr(inv.invoice_date, 1, 10) >= ?');
            joinArgs.add(_fmtDate(_dateFrom!));
          }
          if (_dateTo != null) {
            joinClauses.add('substr(inv.invoice_date, 1, 10) <= ?');
            joinArgs.add(_fmtDate(_dateTo!));
          }
          if (_branchId != _all) {
            joinClauses.add('inv.branch_id = ?');
            joinArgs.add(_branchId);
          }
          if (_paymentMethod != _all) {
            joinClauses.add('inv.payment_method = ?');
            joinArgs.add(_paymentMethod);
          }

          final whereClauses = <String>[
            'p.tenant_id = ?',
            'p.partner_type = ?',
          ];
          final whereArgs = <Object?>[_tenantId, pType];
          if (q.isNotEmpty) {
            whereClauses.add(
              '(LOWER(p.name_ar) LIKE ? OR LOWER(COALESCE(p.name_en, \'\')) LIKE ? OR LOWER(COALESCE(p.phone, \'\')) LIKE ?)',
            );
            whereArgs.addAll(['%$q%', '%$q%', '%$q%']);
          }

          final rows = await db.rawQuery(
            '''
            SELECT p.id, p.name_ar, p.name_en, p.phone,
                   p.balance AS current_balance,
                   COUNT(inv.id) AS inv_count,
                   COALESCE(SUM(inv.total_amount), 0) AS period_total,
                   MAX(inv.invoice_date) AS last_date
            FROM partners p
            LEFT JOIN invoices inv ON ${joinClauses.join(' AND ')}
            WHERE ${whereClauses.join(' AND ')}
            GROUP BY p.id, p.name_ar, p.name_en, p.phone, p.balance
            ORDER BY period_total DESC, p.balance DESC, p.name_ar ASC
            ''',
            [...joinArgs, ...whereArgs],
          );
          _rows = List>.from(rows);
          break;

        case 'by_invoices':
          final (clauses, args) = _invoiceConditions();
          if (_partnerId != _all) {
            clauses.add('inv.partner_id = ?');
            args.add(_partnerId);
          }
          if (q.isNotEmpty) {
            clauses.add(
              '(LOWER(COALESCE(p.name_ar, \'\')) LIKE ? OR LOWER(COALESCE(p.name_en, \'\')) LIKE ? OR LOWER(inv.id) LIKE ?)',
            );
            args.addAll(['%$q%', '%$q%', '%$q%']);
          }
          final rows = await db.rawQuery(
            '''
            SELECT inv.*,
                   p.name_ar AS partner_name_ar,
                   p.name_en AS partner_name_en,
                   b.name_ar AS branch_name_ar,
                   b.name_en AS branch_name_en
            FROM invoices inv
            LEFT JOIN partners p ON p.id = inv.partner_id
            LEFT JOIN branches b ON b.id = inv.branch_id
            WHERE ${clauses.join(' AND ')}
            ORDER BY inv.invoice_date DESC
            LIMIT 250
            ''',
            args,
          );
          _rows = List>.from(rows);
          break;

        case 'by_stock_move':
        case 'cross_filter':
          final (clauses, args) = _invoiceConditions();
          if (_groupId != _all) {
            clauses.add('i.group_id = ?');
            args.add(_groupId);
          }
          if (_itemId != _all) {
            clauses.add('ii.item_id = ?');
            args.add(_itemId);
          }
          if (_partnerId != _all) {
            clauses.add('inv.partner_id = ?');
            args.add(_partnerId);
          }
          if (q.isNotEmpty) {
            clauses.add(
              '(LOWER(i.name_ar) LIKE ? OR LOWER(COALESCE(i.name_en, \'\')) LIKE ? OR LOWER(COALESCE(i.barcode, \'\')) LIKE ? OR LOWER(COALESCE(p.name_ar, \'\')) LIKE ? OR LOWER(COALESCE(p.name_en, \'\')) LIKE ?)',
            );
            final pat = '%$q%';
            args.addAll([pat, pat, pat, pat, pat]);
          }

          final whereSql = clauses.join(' AND ');

          final summaryRows = await db.rawQuery(
            '''
            SELECT COUNT(DISTINCT inv.id) AS inv_count,
                   COUNT(ii.id) AS line_count,
                   COALESCE(SUM(ii.qty), 0) AS total_qty,
                   COALESCE(SUM(ii.line_total), 0) AS total_amount
            FROM invoice_items ii
            INNER JOIN invoices inv ON inv.id = ii.invoice_id
            INNER JOIN items i ON i.id = ii.item_id
            LEFT JOIN partners p ON p.id = inv.partner_id
            WHERE $whereSql
            ''',
            args,
          );
          _crossSummary = summaryRows.isNotEmpty
              ? Map<String, dynamic>.from(summaryRows.first)
              : const {
                  'inv_count': 0,
                  'line_count': 0,
                  'total_qty': 0.0,
                  'total_amount': 0.0,
                };

          final rows = await db.rawQuery(
            '''
            SELECT ii.id AS line_id, ii.qty, ii.unit_price, ii.line_total,
                   inv.id AS invoice_id, inv.invoice_type,
                   inv.payment_method, inv.invoice_date,
                   i.name_ar AS item_name_ar, i.name_en AS item_name_en,
                   i.barcode,
                   g.name_ar AS group_name_ar, g.name_en AS group_name_en,
                   p.name_ar AS partner_name_ar, p.name_en AS partner_name_en,
                   p.partner_type,
                   b.name_ar AS branch_name_ar, b.name_en AS branch_name_en
            FROM invoice_items ii
            INNER JOIN invoices inv ON inv.id = ii.invoice_id
            INNER JOIN items i ON i.id = ii.item_id
            LEFT JOIN item_groups g ON g.id = i.group_id
            LEFT JOIN partners p ON p.id = inv.partner_id
            LEFT JOIN branches b ON b.id = inv.branch_id
            WHERE $whereSql
            ORDER BY inv.invoice_date DESC
            LIMIT 300
            ''',
            args,
          );
          _rows = List>.from(rows);
          break;

        case 'by_expiry':
          final hasBranch = _branchId != _all;
          final args = <Object?>[];
          if (hasBranch) args.add(_branchId);
          final clauses = <String>[
            'i.tenant_id = ?',
            'i.expiry_date IS NOT NULL',
            'trim(i.expiry_date) != \'\'',
          ];
          args.add(_tenantId);
          if (_groupId != _all) {
            clauses.add('i.group_id = ?');
            args.add(_groupId);
          }
          if (q.isNotEmpty) {
            clauses.add(
              '(LOWER(i.name_ar) LIKE ? OR LOWER(COALESCE(i.name_en, \'\')) LIKE ? OR LOWER(COALESCE(i.barcode, \'\')) LIKE ?)',
            );
            args.addAll(['%$q%', '%$q%', '%$q%']);
          }

          final rows = await db.rawQuery(
            '''
            SELECT i.id, i.name_ar, i.name_en, i.barcode, i.expiry_date,
                   i.cost_price, i.sale_price,
                   g.name_ar AS group_name_ar, g.name_en AS group_name_en,
                   ${hasBranch ? 'COALESCE(bs.qty, 0)' : 'i.current_qty'} AS stock_qty
            FROM items i
            ${hasBranch ? 'LEFT JOIN branch_stock bs ON bs.item_id = i.id AND bs.branch_id = ?' : ''}
            LEFT JOIN item_groups g ON g.id = i.group_id
            WHERE ${clauses.join(' AND ')}
            ORDER BY substr(i.expiry_date, 1, 10) ASC
            ''',
            args,
          );

          final now = DateTime.now();
          final today = DateTime(now.year, now.month, now.day);
          final filtered = >[];
          for (final raw in rows) {
            final expDate = _parseIsoDate(raw['expiry_date'] as String?);
            if (expDate == null) continue;
            final daysLeft = expDate.difference(today).inDays;
            if (_expiryDaysWindow == 0 && daysLeft > 0) continue;
            if (_expiryDaysWindow > 0 && daysLeft > _expiryDaysWindow) continue;
            filtered.add({...raw, 'days_left': daysLeft});
          }
          _rows = filtered;
          break;

        case 'by_reorder':
          final hasBranch = _branchId != _all;
          final args = <Object?>[];
          if (hasBranch) args.add(_branchId);
          final qtyExpr = hasBranch ? 'COALESCE(bs.qty, 0)' : 'i.current_qty';
          final clauses = <String>[
            'i.tenant_id = ?',
            '$qtyExpr <= i.reorder_level',
          ];
          args.add(_tenantId);
          if (_groupId != _all) {
            clauses.add('i.group_id = ?');
            args.add(_groupId);
          }
          if (q.isNotEmpty) {
            clauses.add(
              '(LOWER(i.name_ar) LIKE ? OR LOWER(COALESCE(i.name_en, \'\')) LIKE ? OR LOWER(COALESCE(i.barcode, \'\')) LIKE ?)',
            );
            args.addAll(['%$q%', '%$q%', '%$q%']);
          }

          final rows = await db.rawQuery(
            '''
            SELECT i.id, i.name_ar, i.name_en, i.barcode, i.reorder_level,
                   i.cost_price, i.sale_price,
                   g.name_ar AS group_name_ar, g.name_en AS group_name_en,
                   $qtyExpr AS stock_qty,
                   (i.reorder_level - $qtyExpr) AS deficit_qty
            FROM items i
            ${hasBranch ? 'LEFT JOIN branch_stock bs ON bs.item_id = i.id AND bs.branch_id = ?' : ''}
            LEFT JOIN item_groups g ON g.id = i.group_id
            WHERE ${clauses.join(' AND ')}
            ORDER BY deficit_qty DESC, i.name_ar ASC
            ''',
            args,
          );
          _rows = List>.from(rows);
          break;

        case 'financial':
          final (clauses, args) = _invoiceConditions(
            includeType: false,
            includePayment: false,
          );
          final whereSql = clauses.join(' AND ');

          final breakdown = await db.rawQuery(
            '''
            SELECT inv.invoice_type, inv.payment_method,
                   COUNT(*) AS cnt,
                   COALESCE(SUM(inv.total_amount), 0) AS total
            FROM invoices inv
            WHERE $whereSql
            GROUP BY inv.invoice_type, inv.payment_method
            ''',
            args,
          );

          final saleByPay = <String, double>{
            'cash': 0,
            'credit': 0,
            'visa': 0,
            'mastercard': 0,
          };
          final purchaseByPay = <String, double>{
            'cash': 0,
            'credit': 0,
            'visa': 0,
            'mastercard': 0,
          };
          double salesTotal = 0;
          double purchasesTotal = 0;
          double stockInTotal = 0;
          double stockOutTotal = 0;
          int salesCount = 0;
          int purchasesCount = 0;

          for (final r in breakdown) {
            final type = r['invoice_type'] as String? ?? '';
            final pay = r['payment_method'] as String? ?? 'cash';
            final amt = (r['total'] as num?)?.toDouble() ?? 0.0;
            final cnt = (r['cnt'] as num?)?.toInt() ?? 0;

            if (type == 'sale') {
              salesTotal += amt;
              salesCount += cnt;
              saleByPay[pay] = (saleByPay[pay] ?? 0) + amt;
            } else if (type == 'purchase') {
              purchasesTotal += amt;
              purchasesCount += cnt;
              purchaseByPay[pay] = (purchaseByPay[pay] ?? 0) + amt;
            } else if (type == 'stock_in') {
              stockInTotal += amt;
            } else if (type == 'stock_out') {
              stockOutTotal += amt;
            }
          }

          final cogsRows = await db.rawQuery(
            '''
            SELECT COALESCE(SUM(ii.qty * i.cost_price), 0) AS est_cogs
            FROM invoice_items ii
            INNER JOIN invoices inv ON inv.id = ii.invoice_id
            INNER JOIN items i ON i.id = ii.item_id
            WHERE $whereSql AND inv.invoice_type = 'sale'
            ''',
            args,
          );
          final estCogs =
              (cogsRows.first['est_cogs'] as num?)?.toDouble() ?? 0.0;

          final partnerBalRows = await db.rawQuery(
            '''
            SELECT partner_type, COALESCE(SUM(balance), 0) AS total_bal
            FROM partners
            WHERE tenant_id = ?
            GROUP BY partner_type
            ''',
            [_tenantId],
          );
          double receivables = 0;
          double payables = 0;
          for (final r in partnerBalRows) {
            final pt = r['partner_type'] as String? ?? '';
            final b = (r['total_bal'] as num?)?.toDouble() ?? 0.0;
            if (pt == 'customer') receivables = b;
            if (pt == 'supplier') payables = b;
          }

          final hasBranch = _branchId != _all;
          final valRows = await db.rawQuery(
            hasBranch
                ? '''
                  SELECT COALESCE(SUM(COALESCE(bs.qty, 0) * i.cost_price), 0) AS cost_val,
                         COALESCE(SUM(COALESCE(bs.qty, 0) * i.sale_price), 0) AS sale_val
                  FROM items i
                  LEFT JOIN branch_stock bs ON bs.item_id = i.id AND bs.branch_id = ?
                  WHERE i.tenant_id = ?
                  '''
                : '''
                  SELECT COALESCE(SUM(i.current_qty * i.cost_price), 0) AS cost_val,
                         COALESCE(SUM(i.current_qty * i.sale_price), 0) AS sale_val
                  FROM items i
                  WHERE i.tenant_id = ?
                  ''',
            hasBranch ? [_branchId, _tenantId] : [_tenantId],
          );

          _financial = {
            'sales_total': salesTotal,
            'sales_count': salesCount,
            'sale_by_pay': saleByPay,
            'purchases_total': purchasesTotal,
            'purchases_count': purchasesCount,
            'purchase_by_pay': purchaseByPay,
            'stock_in_total': stockInTotal,
            'stock_out_total': stockOutTotal,
            'est_cogs': estCogs,
            'est_gross_profit': salesTotal - estCogs,
            'receivables': receivables,
            'payables': payables,
            'inv_cost_val':
                (valRows.first['cost_val'] as num?)?.toDouble() ?? 0.0,
            'inv_sale_val':
                (valRows.first['sale_val'] as num?)?.toDouble() ?? 0.0,
          };
          _rows = const [];
          break;
      }

      if (!mounted) return;
      setState(() => _isLoading = false);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _loadError = e.toString();
      });
    }
  }

  /// تجهيز أعمدة وصفوف التقرير الحالي بصيغة عربية/إنجليزية مرتبة لكل من CSV وPDF
  ReportExportPayload _buildExportPayload() {
    List<String> headers = [];
    List<List<String>> dataRows = [];
    List<double>? flex;
    List<MapEntry<String, String>> summary = [];
    bool landscape = true;

    switch (_mode) {
      case 'by_item':
        headers = [
          _t('الصنف', 'Item'),
          _t('المجموعة', 'Group'),
          _t('كمية البيع', 'Sale Qty'),
          _t('قيمة البيع', 'Sale Total'),
          _t('كمية الشراء', 'Purch Qty'),
          _t('قيمة الشراء', 'Purch Total'),
          _t('توريد', 'In'),
          _t('صرف', 'Out'),
          _t('الفواتير', 'Inv'),
        ];
        flex = [2.4, 1.5, 0.9, 1.2, 0.9, 1.2, 0.7, 0.7, 0.7];
        dataRows = _rows
            .map(
              (r) => [
                _lc.pick(r['name_ar'] as String?, r['name_en'] as String?),
                _lc.pick(
                  r['group_name_ar'] as String?,
                  r['group_name_en'] as String?,
                ),
                _fmtQty(r['sale_qty'] as num?),
                _fmtNum(r['sale_total'] as num?),
                _fmtQty(r['purchase_qty'] as num?),
                _fmtNum(r['purchase_total'] as num?),
                _fmtQty(r['in_qty'] as num?),
                _fmtQty(r['out_qty'] as num?),
                '${r['inv_count'] ?? 0}',
              ],
            )
            .toList();
        break;

      case 'by_group':
        headers = [
          _t('المجموعة', 'Group'),
          _t('الأصناف', 'Items'),
          _t('كمية البيع', 'Sale Qty'),
          _t('قيمة البيع', 'Sale Total'),
          _t('قيمة الشراء', 'Purch Total'),
          _t('الربح التقديري', 'Est. Profit'),
        ];
        flex = [2.3, 0.8, 1.0, 1.3, 1.3, 1.3];
        dataRows = _rows.map((r) {
          final gName = _lc.pick(
            r['group_name_ar'] as String?,
            r['group_name_en'] as String?,
          );
          final saleTot = (r['sale_total'] as num?)?.toDouble() ?? 0;
          final cogs = (r['est_cogs'] as num?)?.toDouble() ?? 0;
          return [
            gName.isNotEmpty ? gName : _t('بدون مجموعة', 'Ungrouped'),
            '${r['items_count'] ?? 0}',
            _fmtQty(r['sale_qty'] as num?),
            _fmtNum(saleTot),
            _fmtNum(r['purchase_total'] as num?),
            _fmtNum(saleTot - cogs),
          ];
        }).toList();
        break;

      case 'by_supplier':
      case 'by_customer':
        final isSup = _mode == 'by_supplier';
        headers = [
          isSup ? _t('المورد', 'Supplier') : _t('العميل', 'Customer'),
          _t('الهاتف', 'Phone'),
          _t('الفواتير', 'Invoices'),
          _t('إجمالي الفترة', 'Period Total'),
          _t('الرصيد الحالي', 'Balance'),
          _t('آخر حركة', 'Last Date'),
        ];
        flex = [2.2, 1.2, 0.8, 1.3, 1.3, 1.4];
        dataRows = _rows
            .map(
              (r) => [
                _lc.pick(r['name_ar'] as String?, r['name_en'] as String?),
                (r['phone'] as String?) ?? '',
                '${r['inv_count'] ?? 0}',
                _fmtNum(r['period_total'] as num?),
                _fmtNum(r['current_balance'] as num?),
                _fmtDateTime(r['last_date'] as String?),
              ],
            )
            .toList();
        break;

      case 'by_invoices':
        headers = [
          _t('التاريخ', 'Date'),
          _t('النوع', 'Type'),
          _t('الدفع', 'Payment'),
          _t('الطرف', 'Partner'),
          _t('الفرع', 'Branch'),
          _t('الإجمالي', 'Total'),
        ];
        flex = [1.5, 1.0, 0.9, 2.0, 1.4, 1.1];
        dataRows = _rows
            .map(
              (r) => [
                _fmtDateTime(r['invoice_date'] as String?),
                _typeLabel(r['invoice_type'] as String? ?? ''),
                _payLabel(r['payment_method'] as String? ?? 'cash'),
                _lc.pick(
                  r['partner_name_ar'] as String?,
                  r['partner_name_en'] as String?,
                ),
                _lc.pick(
                  r['branch_name_ar'] as String?,
                  r['branch_name_en'] as String?,
                ),
                _fmtNum(r['total_amount'] as num?),
              ],
            )
            .toList();
        break;

      case 'by_stock_move':
      case 'cross_filter':
        final invCount = (_crossSummary['inv_count'] as num?)?.toInt() ?? 0;
        final totalQty =
            (_crossSummary['total_qty'] as num?)?.toDouble() ?? 0.0;
        final totalAmt =
            (_crossSummary['total_amount'] as num?)?.toDouble() ?? 0.0;
        final avgPrice = totalQty > 0 ? totalAmt / totalQty : 0.0;

        summary = [
          MapEntry(_t('عدد الفواتير', 'Invoices'), '$invCount'),
          MapEntry(_t('إجمالي الكميات', 'Total Qty'), _fmtQty(totalQty)),
          MapEntry(_t('إجمالي القيمة', 'Total Amount'), _fmtNum(totalAmt)),
          MapEntry(_t('متوسط السعر', 'Avg Price'), _fmtNum(avgPrice)),
        ];

        headers = [
          _t('التاريخ', 'Date'),
          _t('النوع', 'Type'),
          _t('الدفع', 'Payment'),
          _t('الصنف', 'Item'),
          _t('المورد / العميل', 'Partner'),
          _t('الفرع', 'Branch'),
          _t('الكمية', 'Qty'),
          _t('السعر', 'Unit'),
          _t('الإجمالي', 'Total'),
        ];
        flex = [1.35, 0.85, 0.8, 1.9, 1.5, 1.15, 0.7, 0.85, 1.0];
        dataRows = _rows
            .map(
              (r) => [
                _fmtDateTime(r['invoice_date'] as String?),
                _typeLabel(r['invoice_type'] as String? ?? ''),
                _payLabel(r['payment_method'] as String? ?? 'cash'),
                _lc.pick(
                  r['item_name_ar'] as String?,
                  r['item_name_en'] as String?,
                ),
                _lc.pick(
                  r['partner_name_ar'] as String?,
                  r['partner_name_en'] as String?,
                ),
                _lc.pick(
                  r['branch_name_ar'] as String?,
                  r['branch_name_en'] as String?,
                ),
                _fmtQty(r['qty'] as num?),
                _fmtNum(r['unit_price'] as num?),
                _fmtNum(r['line_total'] as num?),
              ],
            )
            .toList();
        break;

      case 'by_expiry':
        landscape = false;
        headers = [
          _t('الصنف', 'Item'),
          _t('الباركود', 'Barcode'),
          _t('تاريخ الانتهاء', 'Expiry'),
          _t('المتبقي (يوم)', 'Days Left'),
          _t('الكمية', 'Stock'),
        ];
        flex = [2.4, 1.2, 1.2, 1.0, 0.9];
        dataRows = _rows
            .map(
              (r) => [
                _lc.pick(r['name_ar'] as String?, r['name_en'] as String?),
                (r['barcode'] as String?) ?? '',
                (r['expiry_date'] as String?) ?? '',
                '${r['days_left'] ?? 0}',
                _fmtQty(r['stock_qty'] as num?),
              ],
            )
            .toList();
        break;

      case 'by_reorder':
        landscape = false;
        headers = [
          _t('الصنف', 'Item'),
          _t('الباركود', 'Barcode'),
          _t('المتاح', 'Stock'),
          _t('حد الطلب', 'Reorder'),
          _t('النقص', 'Shortage'),
        ];
        flex = [2.5, 1.3, 0.9, 0.9, 0.9];
        dataRows = _rows.map((r) {
          final deficit = (r['deficit_qty'] as num?)?.toDouble() ?? 0;
          return [
            _lc.pick(r['name_ar'] as String?, r['name_en'] as String?),
            (r['barcode'] as String?) ?? '',
            _fmtQty(r['stock_qty'] as num?),
            _fmtQty(r['reorder_level'] as num?),
            _fmtQty(deficit > 0 ? deficit : 0),
          ];
        }).toList();
        break;

      case 'financial':
        landscape = false;
        final saleByPay =
            (_financial['sale_by_pay'] as Map<String, double>?) ?? const {};
        final purchaseByPay =
            (_financial['purchase_by_pay'] as Map<String, double>?) ?? const {};

        summary = [
          MapEntry(
            _t('إجمالي المبيعات', 'Total Sales'),
            _fmtNum(_financial['sales_total'] as num?),
          ),
          MapEntry(
            _t('إجمالي المشتريات', 'Total Purchases'),
            _fmtNum(_financial['purchases_total'] as num?),
          ),
          MapEntry(
            _t('مجمل الربح التقديري', 'Est. Gross Profit'),
            _fmtNum(_financial['est_gross_profit'] as num?),
          ),
        ];

        headers = [
          _t('البند المالي', 'Metric'),
          _t('القيمة', 'Value'),
        ];
        flex = [2.8, 1.4];
        dataRows = [
          [
            '${_t("إجمالي المبيعات", "Total Sales")} (${_financial['sales_count'] ?? 0})',
            _fmtNum(_financial['sales_total'] as num?),
          ],
          [
            _t('  - مبيعات كاش', '  - Sales Cash'),
            _fmtNum(saleByPay['cash'] ?? 0),
          ],
          [
            _t('  - مبيعات آجل', '  - Sales Credit'),
            _fmtNum(saleByPay['credit'] ?? 0),
          ],
          [
            _t('  - مبيعات فيزا', '  - Sales Visa'),
            _fmtNum(saleByPay['visa'] ?? 0),
          ],
          [
            _t('  - مبيعات ماستركارد', '  - Sales Mastercard'),
            _fmtNum(saleByPay['mastercard'] ?? 0),
          ],
          [
            '${_t("إجمالي المشتريات", "Total Purchases")} (${_financial['purchases_count'] ?? 0})',
            _fmtNum(_financial['purchases_total'] as num?),
          ],
          [
            _t('  - مشتريات كاش', '  - Purchases Cash'),
            _fmtNum(purchaseByPay['cash'] ?? 0),
          ],
          [
            _t('  - مشتريات آجل', '  - Purchases Credit'),
            _fmtNum(purchaseByPay['credit'] ?? 0),
          ],
          [
            _t('  - مشتريات فيزا', '  - Purchases Visa'),
            _fmtNum(purchaseByPay['visa'] ?? 0),
          ],
          [
            _t('  - مشتريات ماستركارد', '  - Purchases Mastercard'),
            _fmtNum(purchaseByPay['mastercard'] ?? 0),
          ],
          [
            _t('تكلفة المبيعات (تقديري)', 'Est. COGS'),
            _fmtNum(_financial['est_cogs'] as num?),
          ],
          [
            _t('مجمل الربح (تقديري)', 'Est. Gross Profit'),
            _fmtNum(_financial['est_gross_profit'] as num?),
          ],
          [
            _t('مديونية العملاء (لنا)', 'Receivables'),
            _fmtNum(_financial['receivables'] as num?),
          ],
          [
            _t('مستحقات الموردين (علينا)', 'Payables'),
            _fmtNum(_financial['payables'] as num?),
          ],
          [
            _t('قيمة المخزون بالتكلفة', 'Inventory Value (Cost)'),
            _fmtNum(_financial['inv_cost_val'] as num?),
          ],
          [
            _t('قيمة المخزون بالبيع', 'Inventory Value (Sale)'),
            _fmtNum(_financial['inv_sale_val'] as num?),
          ],
        ];
        break;
    }

    return ReportExportPayload(
      modeKey: _mode,
      reportTitle: '${_t("تقرير", "Report")}: ${_modeTitle(_mode)}',
      companyName: _companyName,
      dateRangeLabel: _currentDateRangeLabel,
      branchLabel: _currentBranchLabel,
      isArabic: _lc.isArabic,
      landscape: landscape,
      summaryItems: summary,
      headers: headers,
      rows: dataRows,
      columnFlex: flex,
    );
  }

  Future<void> _handleExportAction(String action) async {
    if (!_canView || _isExporting) return;
    if (_mode != 'financial' && _rows.isEmpty) {
      _showMsg(_t('لا توجد بيانات للتصدير', 'No rows to export'), isError: true);
      return;
    }

    setState(() => _isExporting = true);
    try {
      final payload = _buildExportPayload();

      if (action == 'csv_copy') {
        final csvText = '\uFEFF${ReportExporter.buildCsvString(payload)}';
        await Clipboard.setData(ClipboardData(text: csvText));
        _showMsg(_t(
          'تم نسخ التقرير بصيغة CSV للحافظة',
          'Report CSV copied to clipboard',
        ));
      } else if (action == 'csv_save') {
        final res = await ReportExporter.saveCsvFile(payload);
        final path = res.filePath ?? '';
        _showSavedDialog(
          title: _t('تم حفظ ملف CSV بنجاح', 'CSV File Saved'),
          path: path,
          copyCsvText: '\uFEFF${ReportExporter.buildCsvString(payload)}',
        );
      } else if (action == 'pdf_preview') {
        final res = await ReportExporter.previewAndPrintPdf(payload);
        if (!res.usedArabicFont && _lc.isArabic) {
          _showMsg(
            _t(
              'لم يُعثر على خط عربي في الجهاز — أضف Cairo-Regular.ttf في assets/fonts لضمان ظهور الحروف العربية داخل PDF',
              'No Arabic system font found; add Cairo-Regular.ttf to assets/fonts for Arabic PDF rendering',
            ),
            isError: true,
          );
        }
      } else if (action == 'pdf_save') {
        final res = await ReportExporter.saveAndSharePdf(payload);
        if (!res.usedArabicFont && _lc.isArabic) {
          _showMsg(
            _t(
              'تم حفظ PDF لكن لم يُعثر على خط عربي — أضف Cairo-Regular.ttf في assets/fonts',
              'PDF saved without Arabic font; add Cairo-Regular.ttf to assets/fonts',
            ),
            isError: true,
          );
        } else if (res.filePath != null) {
          _showSavedDialog(
            title: _t('تم حفظ ملف PDF بنجاح', 'PDF File Saved'),
            path: res.filePath!,
          );
        }
      }
    } catch (e) {
      _showMsg(
        _t('تعذر التصدير: $e', 'Export failed: $e'),
        isError: true,
      );
    } finally {
      if (mounted) setState(() => _isExporting = false);
    }
  }

  Future<void> _showSavedDialog({
    required String title,
    required String path,
    String? copyCsvText,
  }) async {
    if (!mounted) return;
    await showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: _lc.direction,
        child: AlertDialog(
          backgroundColor: const Color(0xFF18222C),
          title: Text(
            title,
            style: const TextStyle(color: Colors.tealAccent, fontSize: 16),
          ),
          content: SelectableText(
            path,
            textDirection: TextDirection.ltr,
            style: const TextStyle(color: Colors.white70, fontSize: 12.5),
          ),
          actions: [
            if (copyCsvText != null)
              TextButton(
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: copyCsvText));
                  if (ctx.mounted) Navigator.pop(ctx);
                  _showMsg(_t('تم نسخ المحتوى', 'Content copied'));
                },
                child: Text(
                  _t('نسخ المحتوى', 'Copy CSV'),
                  style: const TextStyle(color: Colors.amberAccent),
                ),
              ),
            TextButton(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: path));
                if (ctx.mounted) Navigator.pop(ctx);
                _showMsg(_t('تم نسخ مسار الملف', 'Path copied'));
              },
              child: Text(
                _t('نسخ المسار', 'Copy Path'),
                style: const TextStyle(color: Colors.cyanAccent),
              ),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.amber.shade700,
                foregroundColor: Colors.black,
              ),
              onPressed: () => Navigator.pop(ctx),
              child: Text(_t('حسناً', 'OK')),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickDateRange() async {
    final now = DateTime.now();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(now.year + 2),
      initialDateRange: (_dateFrom != null && _dateTo != null)
          ? DateTimeRange(start: _dateFrom!, end: _dateTo!)
          : null,
      builder: (context, child) => Theme(
        data: ThemeData.dark().copyWith(
          colorScheme: const ColorScheme.dark(
            primary: Colors.amber,
            onPrimary: Colors.black,
            surface: Color(0xFF18222C),
            onSurface: Colors.white,
          ),
        ),
        child: Directionality(
          textDirection: _lc.direction,
          child: child ?? const SizedBox.shrink(),
        ),
      ),
    );
    if (picked != null) {
      setState(() {
        _dateFrom = picked.start;
        _dateTo = picked.end;
      });
      await _runReport();
    }
  }

  void _resetFilters() {
    final now = DateTime.now();
    setState(() {
      _dateFrom = DateTime(now.year, now.month, now.day)
          .subtract(const Duration(days: 30));
      _dateTo = DateTime(now.year, now.month, now.day);
      _branchId = _all;
      _groupId = _all;
      _itemId = _all;
      _partnerId = _all;
      _invoiceType = _all;
      _paymentMethod = _all;
      _searchText = '';
      _searchCtrl.clear();
      _expiryDaysWindow = 60;
    });
    _runReport();
  }

  Future<void> _showInvoiceDetailsDialog(String invoiceId) async {
    final db = await _localDb.database;
    final lines = await db.rawQuery(
      '''
      SELECT ii.*, i.name_ar AS item_name_ar, i.name_en AS item_name_en
      FROM invoice_items ii
      LEFT JOIN items i ON i.id = ii.item_id
      WHERE ii.invoice_id = ?
      ''',
      [invoiceId],
    );
    if (!mounted) return;
    await showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: _lc.direction,
        child: AlertDialog(
          backgroundColor: const Color(0xFF18222C),
          title: Text(
            _t('بنود الفاتورة', 'Invoice Items'),
            style: const TextStyle(color: Colors.amberAccent, fontSize: 16),
          ),
          content: SizedBox(
            width: 440,
            child: lines.isEmpty
                ? Text(_t('لا توجد بنود', 'No items'),
                    style: const TextStyle(color: Colors.white54))
                : ListView.separated(
                    shrinkWrap: true,
                    itemCount: lines.length,
                    separatorBuilder: (_, __) =>
                        const Divider(color: Colors.white12),
                    itemBuilder: (_, idx) {
                      final l = lines[idx];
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
                                  '${unit.toStringAsFixed(2)} × ${_fmtQty(qty)}',
                                  style: const TextStyle(
                                    color: Colors.white60,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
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

  String _modeTitle(String mode) {
    switch (mode) {
      case 'by_item':
        return _t('حسب الصنف', 'By Item');
      case 'by_group':
        return _t('حسب المجموعة', 'By Group');
      case 'by_supplier':
        return _t('حسب المورد', 'By Supplier');
      case 'by_customer':
        return _t('حسب العميل', 'By Customer');
      case 'by_invoices':
        return _t('الفواتير', 'Invoices');
      case 'by_stock_move':
        return _t('حركة المخزون', 'Stock Moves');
      case 'by_expiry':
        return _t('الصلاحية', 'Expiry');
      case 'by_reorder':
        return _t('حد الطلب', 'Low Stock');
      case 'cross_filter':
        return _t('تقرير متقاطع', 'Cross Filter');
      case 'financial':
        return _t('الملخص المالي', 'Financial');
      default:
        return mode;
    }
  }

  String _typeLabel(String type) {
    switch (type) {
      case 'sale':
        return _t('مبيعات', 'Sale');
      case 'purchase':
        return _t('مشتريات', 'Purchase');
      case 'stock_in':
        return _t('توريد', 'Stock In');
      case 'stock_out':
        return _t('صرف', 'Stock Out');
      default:
        return _t('الكل', 'All');
    }
  }

  String _payLabel(String pay) {
    switch (pay) {
      case 'cash':
        return _t('كاش', 'Cash');
      case 'credit':
        return _t('آجل', 'Credit');
      case 'visa':
        return _t('فيزا', 'Visa');
      case 'mastercard':
        return _t('ماستركارد', 'Mastercard');
      default:
        return _t('الكل', 'All');
    }
  }

  bool get _usesDates => _mode != 'by_expiry' && _mode != 'by_reorder';
  bool get _usesBranch => true;
  bool get _usesGroup =>
      _mode == 'by_item' ||
      _mode == 'by_stock_move' ||
      _mode == 'cross_filter' ||
      _mode == 'by_expiry' ||
      _mode == 'by_reorder';
  bool get _usesItem => _mode == 'by_stock_move' || _mode == 'cross_filter';
  bool get _usesPartner =>
      _mode == 'by_invoices' ||
      _mode == 'by_stock_move' ||
      _mode == 'cross_filter';
  bool get _usesInvoiceType =>
      _mode == 'by_item' ||
      _mode == 'by_group' ||
      _mode == 'by_invoices' ||
      _mode == 'by_stock_move' ||
      _mode == 'cross_filter';
  bool get _usesPayment =>
      _usesInvoiceType || _mode == 'by_supplier' || _mode == 'by_customer';

  Widget _buildModeSelector() {
    const modes = [
      'cross_filter',
      'by_item',
      'by_group',
      'by_supplier',
      'by_customer',
      'by_invoices',
      'by_stock_move',
      'by_expiry',
      'by_reorder',
      'financial',
    ];
    return Container(
      height: 46,
      color: const Color(0xFF141D26),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        itemCount: modes.length,
        separatorBuilder: (_, __) => const SizedBox(width: 6),
        itemBuilder: (_, idx) {
          final m = modes[idx];
          final selected = _mode == m;
          return ChoiceChip(
            selected: selected,
            selectedColor: Colors.amber.shade700,
            backgroundColor: const Color(0xFF1E2B37),
            labelStyle: TextStyle(
              color: selected ? Colors.black : Colors.white,
              fontWeight: selected ? FontWeight.bold : FontWeight.normal,
              fontSize: 12,
            ),
            label: Text(_modeTitle(m)),
            onSelected: (_) {
              if (_mode == m) return;
              setState(() => _mode = m);
              _runReport();
            },
          );
        },
      ),
    );
  }

  Widget _dropdownBox({
    required String label,
    required String value,
    required List<DropdownMenuItem<String>> items,
    required ValueChanged<String> onChanged,
    double width = 185,
  }) {
    final safeValue =
        items.any((e) => e.value == value) ? value : items.first.value!;
    return SizedBox(
      width: width,
      child: DropdownButtonFormField<String>(
        value: safeValue,
        isExpanded: true,
        dropdownColor: const Color(0xFF18222C),
        style: const TextStyle(color: Colors.white, fontSize: 12.5),
        decoration: InputDecoration(
          labelText: label,
          labelStyle: const TextStyle(color: Colors.white60, fontSize: 12),
          filled: true,
          fillColor: const Color(0xFF101820),
          isDense: true,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: BorderSide.none,
          ),
        ),
        items: items,
        onChanged: (v) {
          if (v != null) onChanged(v);
        },
      ),
    );
  }

  Widget _buildFiltersBar() {
    if (!_showFilters) return const SizedBox.shrink();

    final dateLabel = (_dateFrom == null && _dateTo == null)
        ? _t('كل التواريخ', 'All Dates')
        : '${_dateFrom != null ? _fmtDate(_dateFrom!) : '...'}  ←  ${_dateTo != null ? _fmtDate(_dateTo!) : '...'}';

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: const BoxDecoration(
        color: Color(0xFF18222C),
        border: Border(bottom: BorderSide(color: Colors.white12)),
      ),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (_usesDates) ...[
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.amberAccent,
                side: const BorderSide(color: Colors.white24),
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
              ),
              onPressed: _pickDateRange,
              icon: const Icon(Icons.date_range_rounded, size: 17),
              label: Text(dateLabel, style: const TextStyle(fontSize: 12)),
            ),
            if (_dateFrom != null || _dateTo != null)
              IconButton(
                tooltip: _t('كل الفترات', 'All Time'),
                icon: const Icon(Icons.all_inclusive_rounded,
                    color: Colors.cyanAccent, size: 20),
                onPressed: () {
                  setState(() {
                    _dateFrom = null;
                    _dateTo = null;
                  });
                  _runReport();
                },
              ),
          ],
          if (_usesBranch)
            _dropdownBox(
              label: _t('الفرع', 'Branch'),
              value: _branchId,
              items: [
                DropdownMenuItem(
                  value: _all,
                  child: Text(_t('كل الفروع', 'All Branches')),
                ),
                ..._branches.map(
                  (b) => DropdownMenuItem(
                    value: b['id'] as String,
                    child: Text(
                      _lc.pick(b['name_ar'] as String?, b['name_en'] as String?),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ],
              onChanged: (v) {
                setState(() => _branchId = v);
                _runReport();
              },
            ),
          if (_usesInvoiceType)
            _dropdownBox(
              label: _t('نوع الحركة', 'Type'),
              value: _invoiceType,
              width: 150,
              items: [
                DropdownMenuItem(value: _all, child: Text(_t('الكل', 'All'))),
                DropdownMenuItem(
                    value: 'sale', child: Text(_typeLabel('sale'))),
                DropdownMenuItem(
                    value: 'purchase', child: Text(_typeLabel('purchase'))),
                DropdownMenuItem(
                    value: 'stock_in', child: Text(_typeLabel('stock_in'))),
                DropdownMenuItem(
                    value: 'stock_out', child: Text(_typeLabel('stock_out'))),
              ],
              onChanged: (v) {
                setState(() => _invoiceType = v);
                _runReport();
              },
            ),
          if (_usesPayment)
            _dropdownBox(
              label: _t('الدفع', 'Payment'),
              value: _paymentMethod,
              width: 145,
              items: [
                DropdownMenuItem(value: _all, child: Text(_t('الكل', 'All'))),
                DropdownMenuItem(value: 'cash', child: Text(_payLabel('cash'))),
                DropdownMenuItem(
                    value: 'credit', child: Text(_payLabel('credit'))),
                DropdownMenuItem(value: 'visa', child: Text(_payLabel('visa'))),
                DropdownMenuItem(
                  value: 'mastercard',
                  child: Text(_payLabel('mastercard')),
                ),
              ],
              onChanged: (v) {
                setState(() => _paymentMethod = v);
                _runReport();
              },
            ),
          if (_usesGroup)
            _dropdownBox(
              label: _t('المجموعة', 'Group'),
              value: _groupId,
              items: [
                DropdownMenuItem(
                    value: _all, child: Text(_t('كل المجموعات', 'All Groups'))),
                ..._groups.map(
                  (g) => DropdownMenuItem(
                    value: g['id'] as String,
                    child: Text(
                      _lc.pick(g['name_ar'] as String?, g['name_en'] as String?),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ],
              onChanged: (v) {
                setState(() => _groupId = v);
                _runReport();
              },
            ),
          if (_usesItem)
            _dropdownBox(
              label: _t('الصنف المحدد', 'Item'),
              value: _itemId,
              width: 210,
              items: [
                DropdownMenuItem(
                    value: _all, child: Text(_t('كل الأصناف', 'All Items'))),
                ..._items.map(
                  (it) => DropdownMenuItem(
                    value: it['id'] as String,
                    child: Text(
                      _lc.pick(
                        it['name_ar'] as String?,
                        it['name_en'] as String?,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ],
              onChanged: (v) {
                setState(() => _itemId = v);
                _runReport();
              },
            ),
          if (_usesPartner)
            _dropdownBox(
              label: _t('المورد / العميل', 'Partner'),
              value: _partnerId,
              width: 210,
              items: [
                DropdownMenuItem(
                    value: _all, child: Text(_t('الكل', 'All Partners'))),
                ..._partners.map(
                  (p) => DropdownMenuItem(
                    value: p['id'] as String,
                    child: Text(
                      '${_lc.pick(p['name_ar'] as String?, p['name_en'] as String?)} (${p['partner_type'] == 'supplier' ? _t('مورد', 'Sup') : _t('عميل', 'Cus')})',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ],
              onChanged: (v) {
                setState(() => _partnerId = v);
                _runReport();
              },
            ),
          if (_mode == 'by_expiry')
            _dropdownBox(
              label: _t('نافذة الصلاحية', 'Expiry Window'),
              value: _expiryDaysWindow.toString(),
              width: 170,
              items: [
                DropdownMenuItem(
                    value: '0', child: Text(_t('منتهية فقط', 'Expired Only'))),
                DropdownMenuItem(
                    value: '30', child: Text(_t('خلال 30 يوم', 'Within 30d'))),
                DropdownMenuItem(
                    value: '60', child: Text(_t('خلال 60 يوم', 'Within 60d'))),
                DropdownMenuItem(
                    value: '90', child: Text(_t('خلال 90 يوم', 'Within 90d'))),
                DropdownMenuItem(
                    value: '-1', child: Text(_t('الكل', 'All With Expiry'))),
              ],
              onChanged: (v) {
                setState(() => _expiryDaysWindow = int.tryParse(v) ?? 60);
                _runReport();
              },
            ),
          if (_mode != 'financial')
            SizedBox(
              width: 210,
              child: TextField(
                controller: _searchCtrl,
                style: const TextStyle(color: Colors.white, fontSize: 13),
                onSubmitted: (_) => _runReport(),
                onChanged: (v) => _searchText = v,
                decoration: InputDecoration(
                  hintText: _t('بحث نصي...', 'Search...'),
                  hintStyle:
                      const TextStyle(color: Colors.white54, fontSize: 12),
                  prefixIcon:
                      const Icon(Icons.search, color: Colors.amber, size: 18),
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.check,
                        color: Colors.tealAccent, size: 18),
                    onPressed: _runReport,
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
          TextButton.icon(
            onPressed: _resetFilters,
            icon: const Icon(Icons.filter_alt_off_rounded,
                color: Colors.white60, size: 18),
            label: Text(_t('إعادة ضبط', 'Reset'),
                style: const TextStyle(color: Colors.white60, fontSize: 12)),
          ),
        ],
      ),
    );
  }

  Widget _kpiCard(String label, String value, Color color) {
    return Container(
      constraints: const BoxConstraints(minWidth: 145),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFF18222C),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label,
              style: const TextStyle(color: Colors.white60, fontSize: 11.5)),
          const SizedBox(height: 4),
          Text(
            value,
            style: TextStyle(
              color: color,
              fontSize: 16,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBody() {
    if (!_canView) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            _t(
              'لا تملك صلاحية عرض التقارير. تواصل مع مدير النظام.',
              'You do not have permission to view reports.',
            ),
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.orangeAccent, fontSize: 15),
          ),
        ),
      );
    }
    if (_isLoading) {
      return const Center(
        child: CircularProgressIndicator(color: Colors.amber),
      );
    }
    if (_loadError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Text(_loadError!,
              style: const TextStyle(color: Colors.redAccent)),
        ),
      );
    }

    if (_mode == 'financial') {
      return _buildFinancialView();
    }

    final showCrossKpi = _mode == 'cross_filter' || _mode == 'by_stock_move';
    final invCount = (_crossSummary['inv_count'] as num?)?.toInt() ?? 0;
    final totalQty = (_crossSummary['total_qty'] as num?)?.toDouble() ?? 0.0;
    final totalAmt =
        (_crossSummary['total_amount'] as num?)?.toDouble() ?? 0.0;
    final avgPrice = totalQty > 0 ? totalAmt / totalQty : 0.0;

    return Column(
      children: [
        if (showCrossKpi)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _kpiCard(_t('عدد الفواتير', 'Invoices'), '$invCount',
                    Colors.cyanAccent),
                _kpiCard(_t('إجمالي الكميات', 'Total Qty'), _fmtQty(totalQty),
                    Colors.tealAccent),
                _kpiCard(_t('إجمالي القيمة', 'Total Amount'), _fmtNum(totalAmt),
                    Colors.amberAccent),
                _kpiCard(_t('متوسط السعر', 'Avg Price'), _fmtNum(avgPrice),
                    Colors.white),
              ],
            ),
          ),
        Expanded(
          child: _rows.isEmpty
              ? Center(
                  child: Text(
                    _t('لا توجد نتائج مطابقة للفلاتر الحالية',
                        'No results match current filters'),
                    style: const TextStyle(color: Colors.white54),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(12),
                  itemCount: _rows.length,
                  itemBuilder: (_, idx) => _buildRowCard(_rows[idx]),
                ),
        ),
      ],
    );
  }

  Widget _buildRowCard(Map<String, dynamic> r) {
    switch (_mode) {
      case 'by_item':
        return Card(
          color: const Color(0xFF18222C),
          margin: const EdgeInsets.only(bottom: 8),
          child: ListTile(
            title: Text(
              _lc.pick(r['name_ar'] as String?, r['name_en'] as String?),
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
              ),
            ),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                '${_t("مبيعات", "Sales")}: ${_fmtQty(r['sale_qty'] as num?)} (${_fmtNum(r['sale_total'] as num?)})  |  '
                '${_t("مشتريات", "Purch")}: ${_fmtQty(r['purchase_qty'] as num?)} (${_fmtNum(r['purchase_total'] as num?)})  |  '
                '${_t("توريد", "In")}: ${_fmtQty(r['in_qty'] as num?)}  |  '
                '${_t("صرف", "Out")}: ${_fmtQty(r['out_qty'] as num?)}',
                style: const TextStyle(color: Colors.white70, fontSize: 12),
              ),
            ),
            trailing: Text(
              '${r['inv_count']} ${_t("فاتورة", "inv")}',
              style: const TextStyle(color: Colors.cyanAccent, fontSize: 12),
            ),
          ),
        );

      case 'by_group':
        final saleTot = (r['sale_total'] as num?)?.toDouble() ?? 0;
        final estCogs = (r['est_cogs'] as num?)?.toDouble() ?? 0;
        final estProfit = saleTot - estCogs;
        final groupTitle = _lc.pick(
          r['group_name_ar'] as String?,
          r['group_name_en'] as String?,
        );
        return Card(
          color: const Color(0xFF18222C),
          margin: const EdgeInsets.only(bottom: 8),
          child: ListTile(
            title: Text(
              groupTitle.isNotEmpty ? groupTitle : _t('بدون مجموعة', 'Ungrouped'),
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
              ),
            ),
            subtitle: Text(
              '${_t("أصناف", "Items")}: ${r['items_count']}  |  '
              '${_t("مبيعات", "Sales")}: ${_fmtNum(saleTot)}  |  '
              '${_t("مشتريات", "Purch")}: ${_fmtNum(r['purchase_total'] as num?)}',
              style: const TextStyle(color: Colors.white70, fontSize: 12),
            ),
            trailing: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(_t('ربح تقديري', 'Est. Profit'),
                    style: const TextStyle(color: Colors.white54, fontSize: 10)),
                Text(
                  _fmtNum(estProfit),
                  style: TextStyle(
                    color: estProfit >= 0
                        ? Colors.tealAccent
                        : Colors.redAccent,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
        );

      case 'by_supplier':
      case 'by_customer':
        final isSup = _mode == 'by_supplier';
        final bal = (r['current_balance'] as num?)?.toDouble() ?? 0;
        final total = (r['period_total'] as num?)?.toDouble() ?? 0;
        return Card(
          color: const Color(0xFF18222C),
          margin: const EdgeInsets.only(bottom: 8),
          child: ListTile(
            leading: CircleAvatar(
              backgroundColor: (isSup ? Colors.amber : Colors.teal)
                  .withValues(alpha: 0.18),
              child: Icon(
                isSup ? Icons.local_shipping_rounded : Icons.person_rounded,
                color: isSup ? Colors.amber : Colors.tealAccent,
              ),
            ),
            title: Text(
              _lc.pick(r['name_ar'] as String?, r['name_en'] as String?),
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
              ),
            ),
            subtitle: Text(
              '${_t("فواتير الفترة", "Invoices")}: ${r['inv_count']}  |  '
              '${_t("إجمالي الفترة", "Period Total")}: ${_fmtNum(total)}'
              '${r['last_date'] != null ? '  |  ${_fmtDateTime(r['last_date'] as String?)}' : ''}',
              style: const TextStyle(color: Colors.white70, fontSize: 12),
            ),
            trailing: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(_t('الرصيد الحالي', 'Balance'),
                    style: const TextStyle(color: Colors.white54, fontSize: 10)),
                Text(
                  _fmtNum(bal),
                  style: TextStyle(
                    color: bal == 0
                        ? Colors.white54
                        : (isSup ? Colors.orangeAccent : Colors.tealAccent),
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
        );

      case 'by_invoices':
        final invType = r['invoice_type'] as String? ?? '';
        final partnerName = _lc.pick(
          r['partner_name_ar'] as String?,
          r['partner_name_en'] as String?,
        );
        final branchName = _lc.pick(
          r['branch_name_ar'] as String?,
          r['branch_name_en'] as String?,
        );
        return Card(
          color: const Color(0xFF18222C),
          margin: const EdgeInsets.only(bottom: 8),
          child: ListTile(
            onTap: () => _showInvoiceDetailsDialog(r['id'] as String),
            leading: const Icon(Icons.receipt_long_rounded,
                color: Colors.cyanAccent),
            title: Row(
              children: [
                Expanded(
                  child: Text(
                    '${_typeLabel(invType)} • ${_payLabel(r['payment_method'] as String? ?? 'cash')}'
                    '${partnerName.isNotEmpty ? ' — $partnerName' : ''}',
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 13.5,
                    ),
                  ),
                ),
                Text(
                  _fmtNum(r['total_amount'] as num?),
                  style: const TextStyle(
                    color: Colors.amberAccent,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            subtitle: Text(
              [
                _fmtDateTime(r['invoice_date'] as String?),
                if (branchName.isNotEmpty) branchName,
              ].join(' | '),
              style: const TextStyle(color: Colors.white54, fontSize: 12),
            ),
          ),
        );

      case 'by_stock_move':
      case 'cross_filter':
        final type = r['invoice_type'] as String? ?? '';
        final isIn = type == 'purchase' || type == 'stock_in';
        final qty = (r['qty'] as num?)?.toDouble() ?? 0;
        final partnerName = _lc.pick(
          r['partner_name_ar'] as String?,
          r['partner_name_en'] as String?,
        );
        final branchName = _lc.pick(
          r['branch_name_ar'] as String?,
          r['branch_name_en'] as String?,
        );
        return Card(
          color: const Color(0xFF18222C),
          margin: const EdgeInsets.only(bottom: 8),
          child: ListTile(
            onTap: () => _showInvoiceDetailsDialog(r['invoice_id'] as String),
            leading: CircleAvatar(
              backgroundColor: (isIn ? Colors.teal : Colors.orange)
                  .withValues(alpha: 0.2),
              child: Icon(
                isIn ? Icons.south_west_rounded : Icons.north_east_rounded,
                color: isIn ? Colors.tealAccent : Colors.orangeAccent,
                size: 18,
              ),
            ),
            title: Row(
              children: [
                Expanded(
                  child: Text(
                    _lc.pick(
                      r['item_name_ar'] as String?,
                      r['item_name_en'] as String?,
                    ),
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 13.5,
                    ),
                  ),
                ),
                Text(
                  '${isIn ? '+' : '-'}${_fmtQty(qty)}',
                  style: TextStyle(
                    color: isIn ? Colors.tealAccent : Colors.orangeAccent,
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                  ),
                ),
              ],
            ),
            subtitle: Text(
              [
                '${_typeLabel(type)} • ${_payLabel(r['payment_method'] as String? ?? 'cash')}',
                if (partnerName.isNotEmpty) partnerName,
                if (branchName.isNotEmpty) branchName,
                _fmtDateTime(r['invoice_date'] as String?),
                '${_t("سعر", "Unit")}: ${_fmtNum(r['unit_price'] as num?)} | ${_t("إجمالي", "Total")}: ${_fmtNum(r['line_total'] as num?)}',
              ].join(' | '),
              style: const TextStyle(color: Colors.white70, fontSize: 11.5),
            ),
          ),
        );

      case 'by_expiry':
        final daysLeft = (r['days_left'] as num?)?.toInt() ?? 0;
        final isExpired = daysLeft <= 0;
        final color = isExpired
            ? Colors.redAccent
            : (daysLeft <= 30 ? Colors.orangeAccent : Colors.amberAccent);
        return Card(
          color: const Color(0xFF18222C),
          margin: const EdgeInsets.only(bottom: 8),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: color.withValues(alpha: 0.4)),
          ),
          child: ListTile(
            leading: Icon(Icons.event_busy_rounded, color: color),
            title: Text(
              _lc.pick(r['name_ar'] as String?, r['name_en'] as String?),
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
              ),
            ),
            subtitle: Text(
              '${_t("تاريخ الانتهاء", "Expiry")}: ${r['expiry_date']}  |  '
              '${_t("الكمية", "Stock")}: ${_fmtQty(r['stock_qty'] as num?)}',
              style: const TextStyle(color: Colors.white70, fontSize: 12),
            ),
            trailing: Text(
              isExpired
                  ? _t('منتهي (${daysLeft.abs()} ي)', 'Expired (${daysLeft.abs()}d)')
                  : _t('باقي $daysLeft يوم', '${daysLeft}d left'),
              style: TextStyle(color: color, fontWeight: FontWeight.bold),
            ),
          ),
        );

      case 'by_reorder':
        final stock = (r['stock_qty'] as num?)?.toDouble() ?? 0;
        final reorder = (r['reorder_level'] as num?)?.toDouble() ?? 0;
        final deficit = (r['deficit_qty'] as num?)?.toDouble() ?? 0;
        return Card(
          color: const Color(0xFF18222C),
          margin: const EdgeInsets.only(bottom: 8),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: Colors.orangeAccent.withValues(alpha: 0.35)),
          ),
          child: ListTile(
            leading: const Icon(Icons.warning_amber_rounded,
                color: Colors.orangeAccent),
            title: Text(
              _lc.pick(r['name_ar'] as String?, r['name_en'] as String?),
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
              ),
            ),
            subtitle: Text(
              '${_t("المتاح", "Stock")}: ${_fmtQty(stock)}  |  '
              '${_t("حد الطلب", "Reorder")}: ${_fmtQty(reorder)}',
              style: const TextStyle(color: Colors.white70, fontSize: 12),
            ),
            trailing: Text(
              '${_t("نقص", "Short")}: ${_fmtQty(deficit > 0 ? deficit : 0)}',
              style: const TextStyle(
                color: Colors.redAccent,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        );

      default:
        return const SizedBox.shrink();
    }
  }

  Widget _buildFinancialView() {
    final saleByPay =
        (_financial['sale_by_pay'] as Map<String, double>?) ?? const {};
    final purchaseByPay =
        (_financial['purchase_by_pay'] as Map<String, double>?) ?? const {};
    final gross = (_financial['est_gross_profit'] as num?)?.toDouble() ?? 0;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              _kpiCard(
                '${_t("المبيعات", "Sales")} (${_financial['sales_count'] ?? 0})',
                _fmtNum(_financial['sales_total'] as num?),
                Colors.tealAccent,
              ),
              _kpiCard(
                '${_t("المشتريات", "Purchases")} (${_financial['purchases_count'] ?? 0})',
                _fmtNum(_financial['purchases_total'] as num?),
                Colors.amberAccent,
              ),
              _kpiCard(
                _t('تكلفة المبيعات (تقديري)', 'Est. COGS'),
                _fmtNum(_financial['est_cogs'] as num?),
                Colors.white70,
              ),
              _kpiCard(
                _t('مجمل الربح (تقديري)', 'Est. Gross Profit'),
                _fmtNum(gross),
                gross >= 0 ? Colors.greenAccent : Colors.redAccent,
              ),
              _kpiCard(
                _t('مديونية العملاء (لنا)', 'Receivables'),
                _fmtNum(_financial['receivables'] as num?),
                Colors.cyanAccent,
              ),
              _kpiCard(
                _t('مستحقات الموردين (علينا)', 'Payables'),
                _fmtNum(_financial['payables'] as num?),
                Colors.orangeAccent,
              ),
              _kpiCard(
                _t('قيمة المخزون بالتكلفة', 'Inventory (Cost)'),
                _fmtNum(_financial['inv_cost_val'] as num?),
                Colors.amber,
              ),
              _kpiCard(
                _t('قيمة المخزون بالبيع', 'Inventory (Sale)'),
                _fmtNum(_financial['inv_sale_val'] as num?),
                Colors.tealAccent,
              ),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            _t('توزيع المبيعات حسب طريقة الدفع', 'Sales by Payment Method'),
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.bold,
              fontSize: 14,
            ),
          ),
          const SizedBox(height: 8),
          Card(
            color: const Color(0xFF18222C),
            child: Column(
              children: ['cash', 'credit', 'visa', 'mastercard']
                  .map(
                    (k) => ListTile(
                      dense: true,
                      title: Text(_payLabel(k),
                          style: const TextStyle(color: Colors.white70)),
                      trailing: Text(
                        _fmtNum(saleByPay[k] ?? 0),
                        style: const TextStyle(
                          color: Colors.tealAccent,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  )
                  .toList(),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            _t('توزيع المشتريات حسب طريقة الدفع',
                'Purchases by Payment Method'),
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.bold,
              fontSize: 14,
            ),
          ),
          const SizedBox(height: 8),
          Card(
            color: const Color(0xFF18222C),
            child: Column(
              children: ['cash', 'credit', 'visa', 'mastercard']
                  .map(
                    (k) => ListTile(
                      dense: true,
                      title: Text(_payLabel(k),
                          style: const TextStyle(color: Colors.white70)),
                      trailing: Text(
                        _fmtNum(purchaseByPay[k] ?? 0),
                        style: const TextStyle(
                          color: Colors.amberAccent,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  )
                  .toList(),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            _t(
              'ملاحظة محاسبية: مجمل الربح وتكلفة المبيعات تقديرية وفق آخر سعر تكلفة مسجل في بطاقة الصنف، وأرصدة العملاء والموردين تعكس الرصيد التراكمي الحالي لكل حساب.',
              'Note: Gross profit and COGS are estimated using each item\'s latest saved cost price. Receivables and payables reflect cumulative account balances.',
            ),
            style: const TextStyle(color: Colors.white54, fontSize: 11.5),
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
        return Directionality(
          textDirection: _lc.direction,
          child: Scaffold(
            backgroundColor: const Color(0xFF101820),
            appBar: AppBar(
              backgroundColor: const Color(0xFF18222C),
              title: Text(
                '${_t("التقارير", "Reports")} — ${_modeTitle(_mode)}',
                style: const TextStyle(fontSize: 16),
              ),
              actions: [
                IconButton(
                  tooltip: _t('إظهار/إخفاء الفلاتر', 'Toggle Filters'),
                  onPressed: () =>
                      setState(() => _showFilters = !_showFilters),
                  icon: Icon(
                    _showFilters
                        ? Icons.filter_list_off_rounded
                        : Icons.filter_list_rounded,
                    color: Colors.white70,
                  ),
                ),
                if (_canView)
                  PopupMenuButton<String>(
                    enabled: !_isExporting && !_isLoading,
                    tooltip: _t('تصدير CSV / PDF', 'Export CSV / PDF'),
                    color: const Color(0xFF1E2B37),
                    icon: _isExporting
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.amberAccent,
                            ),
                          )
                        : const Icon(
                            Icons.download_rounded,
                            color: Colors.amberAccent,
                          ),
                    onSelected: _handleExportAction,
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: 'pdf_preview',
                        child: Row(
                          children: [
                            const Icon(Icons.picture_as_pdf_rounded,
                                color: Colors.redAccent, size: 18),
                            const SizedBox(width: 8),
                            Text(
                              _t('معاينة وطباعة / حفظ PDF',
                                  'Preview / Print PDF'),
                              style: const TextStyle(color: Colors.white),
                            ),
                          ],
                        ),
                      ),
                      PopupMenuItem(
                        value: 'pdf_save',
                        child: Row(
                          children: [
                            const Icon(Icons.ios_share_rounded,
                                color: Colors.orangeAccent, size: 18),
                            const SizedBox(width: 8),
                            Text(
                              _t('حفظ ومشاركة ملف PDF', 'Save & Share PDF'),
                              style: const TextStyle(color: Colors.white),
                            ),
                          ],
                        ),
                      ),
                      const PopupMenuDivider(),
                      PopupMenuItem(
                        value: 'csv_save',
                        child: Row(
                          children: [
                            const Icon(Icons.table_chart_rounded,
                                color: Colors.tealAccent, size: 18),
                            const SizedBox(width: 8),
                            Text(
                              _t('تصدير ملف CSV (Excel)', 'Export CSV File'),
                              style: const TextStyle(color: Colors.white),
                            ),
                          ],
                        ),
                      ),
                      PopupMenuItem(
                        value: 'csv_copy',
                        child: Row(
                          children: [
                            const Icon(Icons.copy_all_rounded,
                                color: Colors.cyanAccent, size: 18),
                            const SizedBox(width: 8),
                            Text(
                              _t('نسخ CSV للحافظة', 'Copy CSV to Clipboard'),
                              style: const TextStyle(color: Colors.white),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                IconButton(
                  tooltip: _t('تحديث', 'Refresh'),
                  onPressed: _canView ? _initAndRun : null,
                  icon: const Icon(Icons.refresh, color: Colors.cyanAccent),
                ),
              ],
            ),
            body: Column(
              children: [
                if (_canView) _buildModeSelector(),
                if (_canView) _buildFiltersBar(),
                Expanded(child: _buildBody()),
              ],
            ),
          ),
        );
      },
    );
  }
}
