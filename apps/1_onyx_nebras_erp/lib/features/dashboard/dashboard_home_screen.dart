import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../../core/i18n/app_localizations.dart';
import '../../core/local_db/local_database.dart';
import '../../core/sync_engine/sync_engine.dart';
import '../permissions/staff_permissions_screen.dart';
import '../pos_sales/pos_print_bridge.dart';
import '../settings/printer_config_service.dart';

class DashboardHomeScreen extends StatefulWidget {
  final Map<String, dynamic> activationRecord;
  final StaffSession staffSession;
  final SyncEngine syncEngine;
  final void Function(String routeId) openRouteById;
  final PrintReceiptCallback? onPrintReceipt;
  final ValueListenable<int>? refreshSignal;
  final Future<void> Function()? onRunSync;

  const DashboardHomeScreen({
    super.key,
    required this.activationRecord,
    required this.staffSession,
    required this.syncEngine,
    required this.openRouteById,
    this.onPrintReceipt,
    this.refreshSignal,
    this.onRunSync,
  });

  @override
  State<DashboardHomeScreen> createState() => _DashboardHomeScreenState();
}

typedef PrintReceiptCallback = Future<void> Function(
  String invoiceId,
  Map<String, dynamic> summary,
);

class _DashboardHomeScreenState extends State<DashboardHomeScreen> {
  final _lc = LocaleController.instance;
  final _localDb = LocalDatabase.instance;

  bool _loading = true;
  bool _syncing = false;
  String? _printingInvoiceId;

  String _currency = '';
  double _todaySales = 0;
  int _todaySalesCount = 0;
  double _todayPurchases = 0;
  int _itemsCount = 0;
  int _lowStockCount = 0;
  int _partnersCount = 0;
  int _customersCount = 0;
  int _suppliersCount = 0;
  String? _lastBackupAt;
  bool _autoPrintOn = false;
  int _paperMm = 80;

  Map<String, double> _paymentTotals = {
    'cash': 0,
    'credit': 0,
    'visa': 0,
    'mastercard': 0,
  };
  List> _recentInvoices = [];

  String get _tenantId => widget.activationRecord['id']?.toString() ?? '';
  String _t(String ar, String en) => _lc.isArabic ? ar : en;

  @override
  void initState() {
    super.initState();
    widget.refreshSignal?.addListener(_onExternalRefresh);
    _loadStats();
  }

  @override
  void didUpdateWidget(covariant DashboardHomeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshSignal != widget.refreshSignal) {
      oldWidget.refreshSignal?.removeListener(_onExternalRefresh);
      widget.refreshSignal?.addListener(_onExternalRefresh);
    }
  }

  @override
  void dispose() {
    widget.refreshSignal?.removeListener(_onExternalRefresh);
    super.dispose();
  }

  void _onExternalRefresh() {
    if (mounted) _loadStats();
  }

  Future<Set<String>> _tableColumns(dynamic db, String table) async {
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

  Future<void> _loadStats() async {
    if (!mounted) return;
    setState(() => _loading = true);

    final settings = await PrinterConfigService.loadSettings();
    final lastBackup =
        await PrinterConfigService.readLocalSetting('last_backup_at');
    final today = DateTime.now().toIso8601String().substring(0, 10);

    var salesTotal = 0.0;
    var salesCnt = 0;
    var purchasesTotal = 0.0;
    var itemsCnt = 0;
    var lowStockCnt = 0;
    var partnersCnt = 0;
    var customersCnt = 0;
    var suppliersCnt = 0;
    final payTotals = <String, double>{
      'cash': 0,
      'credit': 0,
      'visa': 0,
      'mastercard': 0,
    };
    var recent = >[];

    try {
      final db = await _localDb.database;

      // 1) مبيعات ومشتريات اليوم
      final invCols = await _tableColumns(db, 'invoices');
      if (invCols.isNotEmpty) {
        final sRows = await db.rawQuery(
          '''
          SELECT COUNT(*) AS cnt, COALESCE(SUM(total_amount), 0) AS total
          FROM invoices
          WHERE tenant_id = ?
            AND invoice_type = 'sale'
            AND substr(invoice_date, 1, 10) = ?
          ''',
          [_tenantId, today],
        );
        if (sRows.isNotEmpty) {
          salesCnt = (sRows.first['cnt'] as num?)?.toInt() ?? 0;
          salesTotal = (sRows.first['total'] as num?)?.toDouble() ?? 0.0;
        }

        final pRows = await db.rawQuery(
          '''
          SELECT COALESCE(SUM(total_amount), 0) AS total
          FROM invoices
          WHERE tenant_id = ?
            AND invoice_type = 'purchase'
            AND substr(invoice_date, 1, 10) = ?
          ''',
          [_tenantId, today],
        );
        if (pRows.isNotEmpty) {
          purchasesTotal = (pRows.first['total'] as num?)?.toDouble() ?? 0.0;
        }

        final payRows = await db.rawQuery(
          '''
          SELECT COALESCE(payment_method, 'cash') AS method,
                 COALESCE(SUM(total_amount), 0) AS total
          FROM invoices
          WHERE tenant_id = ?
            AND invoice_type = 'sale'
            AND substr(invoice_date, 1, 10) = ?
          GROUP BY method
          ''',
          [_tenantId, today],
        );
        for (final r in payRows) {
          final method = r['method']?.toString().toLowerCase() ?? 'cash';
          final val = (r['total'] as num?)?.toDouble() ?? 0.0;
          payTotals[method] = (payTotals[method] ?? 0) + val;
        }

        final partCols = await _tableColumns(db, 'partners');
        if (partCols.isNotEmpty) {
          recent = List>.from(
            await db.rawQuery(
              '''
              SELECT inv.id, inv.invoice_type, inv.payment_method,
                     inv.total_amount, inv.invoice_date,
                     p.name_ar AS partner_name_ar,
                     p.name_en AS partner_name_en
              FROM invoices inv
              LEFT JOIN partners p ON p.id = inv.partner_id
              WHERE inv.tenant_id = ?
              ORDER BY inv.invoice_date DESC
              LIMIT 6
              ''',
              [_tenantId],
            ),
          );
        } else {
          recent = List>.from(
            await db.rawQuery(
              '''
              SELECT id, invoice_type, payment_method, total_amount, invoice_date
              FROM invoices
              WHERE tenant_id = ?
              ORDER BY invoice_date DESC
              LIMIT 6
              ''',
              [_tenantId],
            ),
          );
        }
      }

      // 2) الأصناف والنواقص
      final itemCols = await _tableColumns(db, 'items');
      if (itemCols.isNotEmpty) {
        final cRows = await db.rawQuery(
          'SELECT COUNT(*) AS cnt FROM items WHERE tenant_id = ?',
          [_tenantId],
        );
        itemsCnt = (cRows.first['cnt'] as num?)?.toInt() ?? 0;

        if (itemCols.contains('current_qty')) {
          final lowExpr = itemCols.contains('reorder_level')
              ? 'COALESCE(current_qty, 0) <= COALESCE(reorder_level, 5)'
              : itemCols.contains('min_qty')
                  ? 'COALESCE(current_qty, 0) <= COALESCE(min_qty, 5)'
                  : 'COALESCE(current_qty, 0) <= 5';
          final lRows = await db.rawQuery(
            'SELECT COUNT(*) AS cnt FROM items WHERE tenant_id = ? AND $lowExpr',
            [_tenantId],
          );
          lowStockCnt = (lRows.first['cnt'] as num?)?.toInt() ?? 0;
        }
      }

      // 3) العملاء والموردون
      final partnerCols = await _tableColumns(db, 'partners');
      if (partnerCols.isNotEmpty) {
        final allRows = await db.rawQuery(
          'SELECT COUNT(*) AS cnt FROM partners WHERE tenant_id = ?',
          [_tenantId],
        );
        partnersCnt = (allRows.first['cnt'] as num?)?.toInt() ?? 0;

        final typeCol = partnerCols.contains('partner_type')
            ? 'partner_type'
            : (partnerCols.contains('type') ? 'type' : null);
        if (typeCol != null) {
          final tRows = await db.rawQuery(
            'SELECT $typeCol AS ptype, COUNT(*) AS cnt FROM partners WHERE tenant_id = ? GROUP BY $typeCol',
            [_tenantId],
          );
          for (final r in tRows) {
            final pt = r['ptype']?.toString().toLowerCase() ?? '';
            final cnt = (r['cnt'] as num?)?.toInt() ?? 0;
            if (pt == 'customer') customersCnt = cnt;
            if (pt == 'supplier') suppliersCnt = cnt;
          }
        }
      }
    } catch (_) {
      // يظل العرض آمناً بالقيم الافتراضية إذا لم تُنشأ الجداول بعد
    }

    if (!mounted) return;
    setState(() {
      _currency = settings.receiptCurrency.trim();
      _autoPrintOn = settings.autoPrintReceipt;
      _paperMm = settings.receiptPaperMm;
      _lastBackupAt = lastBackup;
      _todaySales = salesTotal;
      _todaySalesCount = salesCnt;
      _todayPurchases = purchasesTotal;
      _itemsCount = itemsCnt;
      _lowStockCount = lowStockCnt;
      _partnersCount = partnersCnt;
      _customersCount = customersCnt;
      _suppliersCount = suppliersCnt;
      _paymentTotals = payTotals;
      _recentInvoices = recent;
      _loading = false;
    });
  }

  String _fmtMoney(double v) {
    final s = v.toStringAsFixed(2);
    return _currency.isEmpty ? s : '$s $_currency';
  }

  Future<void> _reprint(Map<String, dynamic> inv) async {
    final id = inv['id']?.toString() ?? '';
    if (id.isEmpty || _printingInvoiceId != null) return;

    setState(() => _printingInvoiceId = id);
    final summary = {
      'total_amount': (inv['total_amount'] as num?)?.toDouble() ?? 0.0,
      'payment_method': inv['payment_method']?.toString() ?? 'cash',
    };
    final outcome = await PosPrintBridge.dispatchFromPos(
      invoiceId: id,
      summary: summary,
      activationRecord: widget.activationRecord,
      mode: PosPrintMode.print,
      onPrintReceipt: widget.onPrintReceipt,
      isArabicOverride: _lc.isArabic,
    );
    if (!mounted) return;
    setState(() => _printingInvoiceId = null);

    PosPrintBridge.showOutcomeSnackBar(
      context: context,
      outcome: outcome,
      invoiceId: id,
      summary: summary,
      activationRecord: widget.activationRecord,
      onPrintReceipt: widget.onPrintReceipt,
      isArabicOverride: _lc.isArabic,
    );
  }

  Future<void> _triggerSync() async {
    if (widget.onRunSync == null || _syncing) return;
    setState(() => _syncing = true);
    try {
      await widget.onRunSync!();
      await _loadStats();
    } finally {
      if (mounted) setState(() => _syncing = false);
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

  String _payLabel(String m) {
    switch (m.toLowerCase()) {
      case 'cash':
        return _t('كاش', 'Cash');
      case 'credit':
        return _t('آجل', 'Credit');
      case 'visa':
        return _t('فيزا', 'Visa');
      case 'mastercard':
        return _t('ماستركارد', 'Mastercard');
      default:
        return m;
    }
  }

  Color _payColor(String m) {
    switch (m.toLowerCase()) {
      case 'cash':
        return Colors.tealAccent;
      case 'credit':
        return Colors.orangeAccent;
      case 'visa':
        return Colors.lightBlueAccent;
      case 'mastercard':
        return Colors.amberAccent;
      default:
        return Colors.white70;
    }
  }

  Widget _kpiCard({
    required String title,
    required String value,
    required String subtitle,
    required IconData icon,
    required Color accent,
    VoidCallback? onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: const Color(0xFF18222C),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: accent.withValues(alpha: 0.25)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.all(7),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(icon, color: accent, size: 19),
                ),
              ],
            ),
            const SizedBox(height: 10),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment:
                  _lc.isArabic ? Alignment.centerRight : Alignment.centerLeft,
              child: Text(
                value,
                style: TextStyle(
                  color: accent,
                  fontWeight: FontWeight.bold,
                  fontSize: 20,
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white54, fontSize: 11),
            ),
          ],
        ),
      ),
    );
  }

  Widget _quickAction({
    required String label,
    required IconData icon,
    required Color color,
    required String routeId,
  }) {
    return ActionChip(
      avatar: Icon(icon, color: color, size: 18),
      backgroundColor: const Color(0xFF18222C),
      side: BorderSide(color: color.withValues(alpha: 0.35)),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      label: Text(
        label,
        style: const TextStyle(color: Colors.white, fontSize: 12.5),
      ),
      onPressed: () => widget.openRouteById(routeId),
    );
  }

  @override
  Widget build(BuildContext context) {
    final company = PosPrintBridge.resolveCompanyName(
      widget.activationRecord,
      isArabic: _lc.isArabic,
    );
    final canReports =
        widget.staffSession.isManager || widget.staffSession.canViewReports;
    final backupText = _lastBackupAt == null || _lastBackupAt!.length < 16
        ? _t('لم تُؤخذ نسخة بعد', 'No backup yet')
        : _lastBackupAt!.substring(0, 16).replaceFirst('T', ' ');

    return Scaffold(
      backgroundColor: const Color(0xFF101820),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: Colors.amber))
          : RefreshIndicator(
              color: Colors.amber,
              backgroundColor: const Color(0xFF18222C),
              onRefresh: _loadStats,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  // ترويسة ترحيبية سريعة
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFF1B2A38), Color(0xFF14202B)],
                      ),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: Colors.amber.withValues(alpha: 0.25),
                      ),
                    ),
                    child: Wrap(
                      spacing: 12,
                      runSpacing: 10,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              company,
                              style: const TextStyle(
                                color: Colors.amberAccent,
                                fontWeight: FontWeight.bold,
                                fontSize: 19,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '${_t("الطابعة الحرارية", "Thermal Printer")}: '
                              '${_autoPrintOn ? _t("تلقائية", "Auto") : _t("يدوية", "Manual")} ($_paperMm mm)  •  '
                              '${_t("آخر نسخة احتياطية", "Last Backup")}: $backupText',
                              style: const TextStyle(
                                color: Colors.white60,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                        Wrap(
                          spacing: 8,
                          children: [
                            OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: Colors.cyanAccent,
                                side:
                                    const BorderSide(color: Colors.cyanAccent),
                              ),
                              onPressed: _loadStats,
                              icon: const Icon(Icons.refresh, size: 17),
                              label: Text(_t('تحديث', 'Refresh')),
                            ),
                            if (widget.onRunSync != null)
                              ElevatedButton.icon(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: Colors.teal.shade600,
                                  foregroundColor: Colors.white,
                                ),
                                onPressed: _syncing ? null : _triggerSync,
                                icon: _syncing
                                    ? const SizedBox(
                                        width: 15,
                                        height: 15,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: Colors.white,
                                        ),
                                      )
                                    : const Icon(Icons.sync_rounded, size: 18),
                                label: Text(_t('مزامنة', 'Sync')),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),

                  // بطاقات المؤشرات الرئيسية (متجاوبة حسب عرض الشاشة)
                  LayoutBuilder(
                    builder: (_, c) {
                      final cols = c.maxWidth >= 1000
                          ? 4
                          : (c.maxWidth >= 580 ? 2 : 1);
                      final spacing = 12.0;
                      final cardWidth =
                          (c.maxWidth - (cols - 1) * spacing) / cols;

                      return Wrap(
                        spacing: spacing,
                        runSpacing: spacing,
                        children: [
                          SizedBox(
                            width: cardWidth,
                            child: _kpiCard(
                              title: _t('مبيعات اليوم', "Today's Sales"),
                              value: _fmtMoney(_todaySales),
                              subtitle:
                                  '${_t("عدد الفواتير", "Invoices")}: $_todaySalesCount',
                              icon: Icons.point_of_sale_rounded,
                              accent: Colors.amberAccent,
                              onTap: () => widget.openRouteById('pos_fast'),
                            ),
                          ),
                          SizedBox(
                            width: cardWidth,
                            child: _kpiCard(
                              title: _t('مشتريات اليوم', "Today's Purchases"),
                              value: _fmtMoney(_todayPurchases),
                              subtitle: _t('عرض فواتير المشتريات',
                                  'Open purchase invoices'),
                              icon: Icons.shopping_cart_checkout_rounded,
                              accent: Colors.cyanAccent,
                              onTap: () =>
                                  widget.openRouteById('purchase_invoices'),
                            ),
                          ),
                          SizedBox(
                            width: cardWidth,
                            child: _kpiCard(
                              title: _t('الأصناف والنواقص', 'Items & Alerts'),
                              value: '$_itemsCount',
                              subtitle:
                                  '${_t("تحت حد الطلب", "Low stock")}: $_lowStockCount',
                              icon: Icons.inventory_2_rounded,
                              accent: _lowStockCount > 0
                                  ? Colors.orangeAccent
                                  : Colors.tealAccent,
                              onTap: () => widget.openRouteById(
                                _lowStockCount > 0 && canReports
                                    ? 'report_by_reorder'
                                    : 'items_card',
                              ),
                            ),
                          ),
                          SizedBox(
                            width: cardWidth,
                            child: _kpiCard(
                              title: _t('العملاء والموردون', 'Partners'),
                              value: '$_partnersCount',
                              subtitle: _customersCount > 0 ||
                                      _suppliersCount > 0
                                  ? '${_t("عملاء", "Cust")}: $_customersCount • ${_t("موردون", "Supp")}: $_suppliersCount'
                                  : _t('إدارة الحسابات', 'Manage accounts'),
                              icon: Icons.groups_rounded,
                              accent: Colors.lightBlueAccent,
                              onTap: () => widget.openRouteById('customers'),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 16),

                  // توزيع طرق الدفع لمبيعات اليوم
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFF18222C),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _t('توزيع مبيعات اليوم حسب طريقة الدفع',
                              "Today's Sales by Payment Method"),
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 10,
                          runSpacing: 10,
                          children: ['cash', 'credit', 'visa', 'mastercard']
                              .map(
                                (m) => Container(
                                  constraints:
                                      const BoxConstraints(minWidth: 140),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 9,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF101820),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                      color:
                                          _payColor(m).withValues(alpha: 0.35),
                                    ),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        _payLabel(m),
                                        style: TextStyle(
                                          color: _payColor(m),
                                          fontSize: 12,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        _fmtMoney(_paymentTotals[m] ?? 0),
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              )
                              .toList(),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  // اختصارات سريعة
                  Text(
                    _t('وصول سريع', 'Quick Actions'),
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 14.5,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _quickAction(
                        label: _t('نقطة البيع (POS)', 'POS Sales'),
                        icon: Icons.point_of_sale_rounded,
                        color: Colors.amberAccent,
                        routeId: 'pos_fast',
                      ),
                      _quickAction(
                        label: _t('فاتورة مشتريات', 'New Purchase'),
                        icon: Icons.add_shopping_cart_rounded,
                        color: Colors.cyanAccent,
                        routeId: 'purchase_invoices',
                      ),
                      _quickAction(
                        label: _t('إدارة الأصناف', 'Items Card'),
                        icon: Icons.category_rounded,
                        color: Colors.tealAccent,
                        routeId: 'items_card',
                      ),
                      _quickAction(
                        label: _t('ملصقات الباركود', 'Barcode Labels'),
                        icon: Icons.qr_code_2_rounded,
                        color: Colors.lightGreenAccent,
                        routeId: 'barcode_print',
                      ),
                      _quickAction(
                        label: _t('إعدادات الطابعات', 'Printers'),
                        icon: Icons.print_rounded,
                        color: Colors.orangeAccent,
                        routeId: 'settings_printers',
                      ),
                      if (canReports)
                        _quickAction(
                          label: _t('تقرير الفواتير', 'Invoices Report'),
                          icon: Icons.assessment_rounded,
                          color: Colors.lightBlueAccent,
                          routeId: 'report_by_invoices',
                        ),
                      if (widget.staffSession.isManager)
                        _quickAction(
                          label: _t('النسخ الاحتياطي', 'Backup & Sync'),
                          icon: Icons.backup_rounded,
                          color: Colors.purpleAccent,
                          routeId: 'settings_backup_sync',
                        ),
                    ],
                  ),
                  const SizedBox(height: 18),

                  // آخر العمليات والفواتير
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        _t('آخر الفواتير المسجّلة', 'Recent Invoices'),
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 14.5,
                        ),
                      ),
                      if (canReports)
                        TextButton(
                          onPressed: () =>
                              widget.openRouteById('report_by_invoices'),
                          child: Text(
                            _t('عرض الكل', 'View All'),
                            style: const TextStyle(color: Colors.amberAccent),
                          ),
                        ),
                    ],
                  ),
                  if (_recentInvoices.isEmpty)
                    Card(
                      color: const Color(0xFF18222C),
                      child: Padding(
                        padding: const EdgeInsets.all(18),
                        child: Text(
                          _t('لا توجد فواتير مسجلة حتى الآن — ابدأ من نقطة البيع.',
                              'No invoices yet — open POS to create one.'),
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.white54),
                        ),
                      ),
                    )
                  else
                    ..._recentInvoices.map((inv) {
                      final id = inv['id']?.toString() ?? '';
                      final shortId = id.length > 8 ? id.substring(0, 8) : id;
                      final type = inv['invoice_type']?.toString() ?? 'sale';
                      final pay = inv['payment_method']?.toString() ?? 'cash';
                      final total =
                          (inv['total_amount'] as num?)?.toDouble() ?? 0.0;
                      final rawDate = inv['invoice_date']?.toString() ?? '';
                      final cleanDate = rawDate.length >= 16
                          ? rawDate.substring(0, 16).replaceFirst('T', ' ')
                          : rawDate;
                      final partner = _lc.pick(
                        inv['partner_name_ar'] as String?,
                        inv['partner_name_en'] as String?,
                      );

                      return Card(
                        color: const Color(0xFF18222C),
                        margin: const EdgeInsets.only(bottom: 7),
                        child: ListTile(
                          leading: CircleAvatar(
                            backgroundColor:
                                _payColor(pay).withValues(alpha: 0.14),
                            child: Icon(
                              type == 'sale'
                                  ? Icons.receipt_long_rounded
                                  : Icons.inventory_rounded,
                              color: _payColor(pay),
                              size: 20,
                            ),
                          ),
                          title: Text(
                            '${_typeLabel(type)} #$shortId'
                            '${partner.trim().isNotEmpty ? " — $partner" : ""}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w600,
                              fontSize: 13.5,
                            ),
                          ),
                          subtitle: Text(
                            '${_payLabel(pay)}  •  $cleanDate',
                            style: const TextStyle(
                              color: Colors.white54,
                              fontSize: 11.5,
                            ),
                          ),
                          trailing: Wrap(
                            spacing: 6,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                _fmtMoney(total),
                                style: const TextStyle(
                                  color: Colors.amberAccent,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13,
                                ),
                              ),
                              IconButton(
                                tooltip: _t('طباعة الفاتورة', 'Print Receipt'),
                                onPressed: _printingInvoiceId != null
                                    ? null
                                    : () => _reprint(inv),
                                icon: _printingInvoiceId == id
                                    ? const SizedBox(
                                        width: 16,
                                        height: 16,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: Colors.amberAccent,
                                        ),
                                      )
                                    : const Icon(
                                        Icons.print_rounded,
                                        color: Colors.tealAccent,
                                        size: 20,
                                      ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }),
                ],
              ),
            ),
    );
  }
}
