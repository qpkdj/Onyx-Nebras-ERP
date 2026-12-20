import 'package:flutter/material.dart';
import 'package:sqflite/sqflite.dart';
import '../../core/i18n/app_localizations.dart';
import '../../core/local_db/local_database.dart';
import '../../core/sync_engine/sync_engine.dart';
import '../permissions/staff_permissions_screen.dart';
import '../pos_sales/pos_print_bridge.dart';
import '../settings/printer_config_service.dart';
import 'reports_print_service.dart';

enum _ReportKind {
  salesSummary,
  purchasesSummary,
  itemMovement,
  partnersBalances,
  inventoryValuation,
}

class ReportsCenterScreen extends StatefulWidget {
  final Map<String, dynamic> activationRecord;
  final StaffSession staffSession;
  final SyncEngine syncEngine;

  const ReportsCenterScreen({
    super.key,
    required this.activationRecord,
    required this.staffSession,
    required this.syncEngine,
  });

  @override
  State<ReportsCenterScreen> createState() => _ReportsCenterScreenState();
}

class _ReportsCenterScreenState extends State<ReportsCenterScreen> {
  final _localDb = LocalDatabase.instance;
  final _lc = LocaleController.instance;
  final _searchCtrl = TextEditingController();

  bool _loading = true;
  bool _busy = false;
  int _rangeDays = 30; // 0 = الكل
  _ReportKind _kind = _ReportKind.salesSummary;

  String _currency = '';
  String _search = '';
  String? _selectedItemId;
  String? _selectedPartnerId;

  List> _items = [];
  List> _partners = [];
  List> _invoices = [];
  List> _invoiceItems = [];
  List> _vouchers = [];

  String get _tenantId => widget.activationRecord['id']?.toString() ?? '';
  bool get _canSeeProfit =>
      widget.staffSession.isManager || widget.staffSession.canViewReports;

  String _t(String ar, String en) => _lc.isArabic ? ar : en;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  double _d(Object? v) => (v as num?)?.toDouble() ?? double.tryParse('$v') ?? 0.0;

  String _fmtMoney(double v) {
    final s = v.toStringAsFixed(2);
    return _currency.isEmpty ? s : '$s $_currency';
  }

  String _fmtQty(double v) =>
      (v - v.roundToDouble()).abs() < 0.001 ? '${v.round()}' : v.toStringAsFixed(2);

  Future<Set<String>> _cols(Database db, String table) async {
    try {
      final rows = await db.rawQuery('PRAGMA table_info("$table")');
      return rows.map((r) => r['name']?.toString() ?? '').where((s) => s.isNotEmpty).toSet();
    } catch (_) {
      return {};
    }
  }

  Future<List>> _safeQuery(Database db, String table) async {
    final c = await _cols(db, table);
    if (c.isEmpty) return [];
    final hasTenant = c.contains('tenant_id') && _tenantId.isNotEmpty;
    return List>.from(
      await db.query(
        table,
        where: hasTenant ? 'tenant_id = ?' : null,
        whereArgs: hasTenant ? [_tenantId] : null,
      ),
    );
  }

  Future<void> _loadData() async {
    if (!mounted) return;
    setState(() => _loading = true);
    try {
      final settings = await PrinterConfigService.loadSettings();
      final db = await _localDb.database;

      final items = await _safeQuery(db, 'items');
      final partners = await _safeQuery(db, 'partners');
      final invoices = await _safeQuery(db, 'invoices');
      final vouchers = await _safeQuery(db, 'vouchers');

      List> invItems = [];
      if ((await _cols(db, 'invoice_items')).isNotEmpty) {
        invItems = List>.from(await db.query('invoice_items'));
      }

      if (!mounted) return;
      setState(() {
        _currency = settings.receiptCurrency.trim();
        _items = items;
        _partners = partners;
        _invoices = invoices;
        _invoiceItems = invItems;
        _vouchers = vouchers;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      _snack(_t('تعذر تحميل بيانات التقارير: $e', 'Reports load error: $e'), error: true);
    }
  }

  bool _inRange(Object? rawDate) {
    if (_rangeDays <= 0) return true;
    final s = (rawDate?.toString() ?? '').trim();
    if (s.length < 10) return true;
    final dt = DateTime.tryParse(s.substring(0, 10));
    if (dt == null) return true;
    final cutoff = DateTime.now().subtract(Duration(days: _rangeDays));
    return !dt.isBefore(DateTime(cutoff.year, cutoff.month, cutoff.day));
  }

  String _itemLabel(String? id) {
    for (final it in _items) {
      if (it['id']?.toString() == id) {
        return _lc.pick(it['name_ar'] as String?, it['name_en'] as String?);
      }
    }
    return id ?? '-';
  }

  String _partnerLabel(String? id) {
    for (final p in _partners) {
      if (p['id']?.toString() == id) {
        return _lc.pick(p['name_ar'] as String?, p['name_en'] as String?);
      }
    }
    return _t('نقدي / عام', 'Walk-in');
  }

  ReportExportPayload _buildPayload() {
    final company = PosPrintBridge.resolveCompanyName(
      widget.activationRecord,
      isArabic: _lc.isArabic,
    );
    final rangeLabel = _rangeDays == 0
        ? _t('كل الفترات', 'All Time')
        : _t('آخر $_rangeDays يوم', 'Last $_rangeDays days');
    final q = _search.trim().toLowerCase();

    switch (_kind) {
      case _ReportKind.salesSummary:
      case _ReportKind.purchasesSummary:
        final isSales = _kind == _ReportKind.salesSummary;
        final typeKey = isSales ? 'sale' : 'purchase';
        final rows = _invoices.where((inv) {
          final type = (inv['type'] ?? inv['invoice_type'] ?? '').toString().toLowerCase();
          final matchesType = isSales
              ? (type.contains('sale') || type.contains('pos') || type.isEmpty)
              : type.contains('purch');
          if (!matchesType && typeKey == 'purchase') return false;
          if (!_inRange(inv['created_at'] ?? inv['date'])) return false;
          final pid = inv['partner_id']?.toString();
          if (_selectedPartnerId != null && pid != _selectedPartnerId) return false;
          if (q.isEmpty) return true;
          final no = (inv['invoice_number'] ?? inv['id'] ?? '').toString().toLowerCase();
          final pn = _partnerLabel(pid).toLowerCase();
          return no.contains(q) || pn.contains(q);
        }).toList();

        final total = rows.fold<double>(0, (s, r) => s + _d(r['total'] ?? r['grand_total']));
        final paid = rows.fold<double>(0, (s, r) => s + _d(r['paid_amount'] ?? r['paid']));
        final profit = rows.fold<double>(0, (s, r) => s + _d(r['profit']));

        return ReportExportPayload(
          title: isSales
              ? _t('تقرير المبيعات', 'Sales Report')
              : _t('تقرير المشتريات', 'Purchases Report'),
          companyName: company,
          filterSummary: rangeLabel,
          columns: [
            _t('الرقم', 'No.'),
            _t('التاريخ', 'Date'),
            _t('الشريك', 'Partner'),
            _t('الإجمالي', 'Total'),
            _t('المدفوع', 'Paid'),
            if (isSales && _canSeeProfit) _t('الربح', 'Profit'),
          ],
          rows: rows
              .map((r) => [
                    (r['invoice_number'] ?? r['id'] ?? '').toString(),
                    (r['created_at'] ?? r['date'] ?? '').toString().take10(),
                    _partnerLabel(r['partner_id']?.toString()),
                    _fmtMoney(_d(r['total'] ?? r['grand_total'])),
                    _fmtMoney(_d(r['paid_amount'] ?? r['paid'])),
                    if (isSales && _canSeeProfit) _fmtMoney(_d(r['profit'])),
                  ])
              .toList(),
          metrics: [
            ReportSummaryMetric(label: _t('الفواتير', 'Invoices'), value: '${rows.length}'),
            ReportSummaryMetric(label: _t('الإجمالي', 'Total'), value: _fmtMoney(total)),
            ReportSummaryMetric(label: _t('المدفوع', 'Paid'), value: _fmtMoney(paid)),
            if (isSales && _canSeeProfit)
              ReportSummaryMetric(label: _t('الربح', 'Profit'), value: _fmtMoney(profit)),
          ],
          isArabic: _lc.isArabic,
        );

      case _ReportKind.itemMovement:
        final invMap = {for (final i in _invoices) i['id']?.toString() ?? '': i};
        final rows = _invoiceItems.where((line) {
          final iid = line['item_id']?.toString();
          if (_selectedItemId != null && iid != _selectedItemId) return false;
          final inv = invMap[line['invoice_id']?.toString() ?? ''];
          if (inv != null && !_inRange(inv['created_at'] ?? inv['date'])) return false;
          if (q.isEmpty) return true;
          return _itemLabel(iid).toLowerCase().contains(q) ||
              (line['invoice_id']?.toString() ?? '').toLowerCase().contains(q);
        }).toList();

        final qtySum = rows.fold<double>(0, (s, r) => s + _d(r['qty'] ?? r['quantity']));
        final amtSum = rows.fold<double>(0, (s, r) => s + _d(r['total'] ?? r['line_total']));

        return ReportExportPayload(
          title: _t('تقرير حركة الأصناف', 'Item Movement Report'),
          companyName: company,
          filterSummary: _selectedItemId == null ? rangeLabel : '$rangeLabel | ${_itemLabel(_selectedItemId)}',
          columns: [
            _t('الصنف', 'Item'),
            _t('النوع', 'Type'),
            _t('الكمية', 'Qty'),
            _t('السعر', 'Price'),
            _t('الإجمالي', 'Total'),
          ],
          rows: rows
              .map((r) => [
                    _itemLabel(r['item_id']?.toString()),
                    (r['movement_type'] ?? r['type'] ?? _t('حركة', 'Move')).toString(),
                    _fmtQty(_d(r['qty'] ?? r['quantity'])),
                    _fmtMoney(_d(r['unit_price'] ?? r['price'])),
                    _fmtMoney(_d(r['total'] ?? r['line_total'])),
                  ])
              .toList(),
          metrics: [
            ReportSummaryMetric(label: _t('الحركات', 'Moves'), value: '${rows.length}'),
            ReportSummaryMetric(label: _t('الكمية', 'Qty'), value: _fmtQty(qtySum)),
            ReportSummaryMetric(label: _t('القيمة', 'Value'), value: _fmtMoney(amtSum)),
          ],
          isArabic: _lc.isArabic,
        );

      case _ReportKind.partnersBalances:
        final rows = _partners.where((p) {
          if (_selectedPartnerId != null && p['id']?.toString() != _selectedPartnerId) {
            return false;
          }
          if (q.isEmpty) return true;
          final n = _lc.pick(p['name_ar'] as String?, p['name_en'] as String?).toLowerCase();
          final ph = (p['phone'] ?? '').toString().toLowerCase();
          return n.contains(q) || ph.contains(q);
        }).toList();

        final balSum = rows.fold<double>(0, (s, r) => s + _d(r['balance']));
        return ReportExportPayload(
          title: _t('كشف أرصدة العملاء والموردين', 'Partners Balances'),
          companyName: company,
          filterSummary: _t('الأرصدة الحالية', 'Current Balances'),
          columns: [
            _t('الاسم', 'Name'),
            _t('النوع', 'Type'),
            _t('الهاتف', 'Phone'),
            _t('الرصيد', 'Balance'),
          ],
          rows: rows
              .map((r) => [
                    _lc.pick(r['name_ar'] as String?, r['name_en'] as String?),
                    (r['type'] ?? 'customer').toString(),
                    (r['phone'] ?? '').toString(),
                    _fmtMoney(_d(r['balance'])),
                  ])
              .toList(),
          metrics: [
            ReportSummaryMetric(label: _t('الشركاء', 'Partners'), value: '${rows.length}'),
            ReportSummaryMetric(label: _t('إجمالي الأرصدة', 'Net Balance'), value: _fmtMoney(balSum)),
            ReportSummaryMetric(label: _t('السندات', 'Vouchers'), value: '${_vouchers.length}'),
          ],
          isArabic: _lc.isArabic,
        );

      case _ReportKind.inventoryValuation:
        final rows = _items.where((it) {
          if (_selectedItemId != null && it['id']?.toString() != _selectedItemId) return false;
          if (q.isEmpty) return true;
          return _itemLabel(it['id']?.toString()).toLowerCase().contains(q) ||
              (it['barcode'] ?? '').toString().toLowerCase().contains(q);
        }).toList();

        final saleVal = rows.fold<double>(0, (s, r) => s + _d(r['current_qty']) * _d(r['sale_price']));
        final costVal = rows.fold<double>(0, (s, r) => s + _d(r['current_qty']) * _d(r['cost_price']));

        return ReportExportPayload(
          title: _t('تقييم المخزون', 'Inventory Valuation'),
          companyName: company,
          filterSummary: _t('الجرد الفوري', 'Live Stock'),
          columns: [
            _t('الباركود', 'Barcode'),
            _t('الصنف', 'Item'),
            _t('الكمية', 'Qty'),
            if (_canSeeProfit) _t('التكلفة', 'Cost'),
            _t('البيع', 'Sale'),
          ],
          rows: rows
              .map((r) => [
                    (r['barcode'] ?? '').toString(),
                    _itemLabel(r['id']?.toString()),
                    _fmtQty(_d(r['current_qty'])),
                    if (_canSeeProfit) _fmtMoney(_d(r['cost_price'])),
                    _fmtMoney(_d(r['sale_price'])),
                  ])
              .toList(),
          metrics: [
            ReportSummaryMetric(label: _t('الأصناف', 'Items'), value: '${rows.length}'),
            if (_canSeeProfit)
              ReportSummaryMetric(label: _t('قيمة التكلفة', 'Cost'), value: _fmtMoney(costVal)),
            ReportSummaryMetric(label: _t('قيمة البيع', 'Retail'), value: _fmtMoney(saleVal)),
          ],
          isArabic: _lc.isArabic,
        );
    }
  }

  Future<void> _export(String mode) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final payload = _buildPayload();
      if (mode == 'pdf') {
        await ReportsPrintService.printReportA4(payload);
      } else if (mode == 'save_pdf') {
        final path = await ReportsPrintService.saveReportPdf(payload);
        _snack(_t('تم حفظ PDF: $path', 'Saved PDF: $path'));
      } else if (mode == 'csv') {
        final path = await ReportsPrintService.saveReportCsv(payload);
        _snack(_t('تم تصدير CSV: $path', 'Saved CSV: $path'));
      } else if (mode == 'thermal') {
        await ReportsPrintService.printFinancialThermalSummary(payload);
      }
    } catch (e) {
      _snack(_t('فشل التصدير: $e', 'Export failed: $e'), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _snack(String msg, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(msg, textDirection: _lc.direction),
          backgroundColor: error ? Colors.red.shade700 : Colors.teal.shade700,
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final payload = _loading ? null : _buildPayload();

    return ValueListenableBuilder<Locale>(
      valueListenable: _lc.locale,
      builder: (context, _, __) => Directionality(
        textDirection: _lc.direction,
        child: Scaffold(
          backgroundColor: const Color(0xFF101820),
          appBar: AppBar(
            backgroundColor: const Color(0xFF18222C),
            title: Text(_t('مركز التقارير المتقدم', 'Reports Center'), style: const TextStyle(fontSize: 15)),
            actions: [
              IconButton(
                onPressed: _loadData,
                icon: const Icon(Icons.refresh, color: Colors.amberAccent),
              ),
            ],
          ),
          body: _loading
              ? const Center(child: CircularProgressIndicator(color: Colors.amber))
              : Column(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(12),
                      color: const Color(0xFF141D26),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: [
                                _kindChip(_ReportKind.salesSummary, _t('المبيعات', 'Sales')),
                                const SizedBox(width: 6),
                                _kindChip(_ReportKind.purchasesSummary, _t('المشتريات', 'Purchases')),
                                const SizedBox(width: 6),
                                _kindChip(_ReportKind.itemMovement, _t('حركة صنف', 'Item Moves')),
                                const SizedBox(width: 6),
                                _kindChip(_ReportKind.partnersBalances, _t('أرصدة الشركاء', 'Balances')),
                                const SizedBox(width: 6),
                                _kindChip(_ReportKind.inventoryValuation, _t('تقييم المخزون', 'Valuation')),
                              ],
                            ),
                          ),
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              SizedBox(
                                width: 220,
                                child: TextField(
                                  controller: _searchCtrl,
                                  onChanged: (v) => setState(() => _search = v),
                                  style: const TextStyle(color: Colors.white, fontSize: 12.5),
                                  decoration: InputDecoration(
                                    hintText: _t('بحث...', 'Search...'),
                                    hintStyle: const TextStyle(color: Colors.white54),
                                    isDense: true,
                                    filled: true,
                                    fillColor: const Color(0xFF101820),
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(8),
                                      borderSide: BorderSide.none,
                                    ),
                                  ),
                                ),
                              ),
                              DropdownButton<int>(
                                value: _rangeDays,
                                dropdownColor: const Color(0xFF18222C),
                                style: const TextStyle(color: Colors.amberAccent, fontSize: 12),
                                items: [
                                  DropdownMenuItem(value: 1, child: Text(_t('اليوم', 'Today'))),
                                  DropdownMenuItem(value: 7, child: Text(_t('7 أيام', '7 Days'))),
                                  DropdownMenuItem(value: 30, child: Text(_t('30 يوماً', '30 Days'))),
                                  DropdownMenuItem(value: 0, child: Text(_t('الكل', 'All'))),
                                ],
                                onChanged: (v) => setState(() => _rangeDays = v ?? 30),
                              ),
                              if (_kind == _ReportKind.itemMovement ||
                                  _kind == _ReportKind.inventoryValuation)
                                DropdownButton<String?>(
                                  value: _selectedItemId,
                                  hint: Text(_t('كل الأصناف', 'All Items'),
                                      style: const TextStyle(color: Colors.white54, fontSize: 12)),
                                  dropdownColor: const Color(0xFF18222C),
                                  style: const TextStyle(color: Colors.cyanAccent, fontSize: 12),
                                  items: [
                                    DropdownMenuItem<String?>(value: null, child: Text(_t('كل الأصناف', 'All Items'))),
                                    ..._items.map((it) => DropdownMenuItem<String?>(
                                          value: it['id']?.toString(),
                                          child: Text(_itemLabel(it['id']?.toString())),
                                        )),
                                  ],
                                  onChanged: (v) => setState(() => _selectedItemId = v),
                                ),
                              if (_kind == _ReportKind.salesSummary ||
                                  _kind == _ReportKind.purchasesSummary ||
                                  _kind == _ReportKind.partnersBalances)
                                DropdownButton<String?>(
                                  value: _selectedPartnerId,
                                  hint: Text(_t('كل الشركاء', 'All Partners'),
                                      style: const TextStyle(color: Colors.white54, fontSize: 12)),
                                  dropdownColor: const Color(0xFF18222C),
                                  style: const TextStyle(color: Colors.tealAccent, fontSize: 12),
                                  items: [
                                    DropdownMenuItem<String?>(value: null, child: Text(_t('كل الشركاء', 'All Partners'))),
                                    ..._partners.map((p) => DropdownMenuItem<String?>(
                                          value: p['id']?.toString(),
                                          child: Text(_partnerLabel(p['id']?.toString())),
                                        )),
                                  ],
                                  onChanged: (v) => setState(() => _selectedPartnerId = v),
                                ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              ElevatedButton.icon(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: Colors.amber.shade700,
                                  foregroundColor: Colors.black,
                                ),
                                onPressed: _busy ? null : () => _export('pdf'),
                                icon: const Icon(Icons.print_rounded, size: 16),
                                label: Text(_t('طباعة A4', 'Print A4')),
                              ),
                              OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(foregroundColor: Colors.cyanAccent),
                                onPressed: _busy ? null : () => _export('save_pdf'),
                                icon: const Icon(Icons.picture_as_pdf_rounded, size: 16),
                                label: Text(_t('حفظ PDF', 'Save PDF')),
                              ),
                              OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(foregroundColor: Colors.lightGreenAccent),
                                onPressed: _busy ? null : () => _export('csv'),
                                icon: const Icon(Icons.table_view_rounded, size: 16),
                                label: Text(_t('تصدير CSV', 'Export CSV')),
                              ),
                              OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(foregroundColor: Colors.orangeAccent),
                                onPressed: _busy ? null : () => _export('thermal'),
                                icon: const Icon(Icons.receipt_long_rounded, size: 16),
                                label: Text(_t('ملخص حراري', 'Thermal')),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    if (payload != null) ...[
                      Padding(
                        padding: const EdgeInsets.all(10),
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: payload.metrics
                              .map((m) => Chip(
                                    backgroundColor: const Color(0xFF18222C),
                                    label: Text(
                                      '${m.label}: ${m.value}',
                                      style: const TextStyle(color: Colors.amberAccent, fontSize: 12),
                                    ),
                                  ))
                              .toList(),
                        ),
                      ),
                      Expanded(
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: SingleChildScrollView(
                            child: DataTable(
                              headingRowColor: WidgetStateProperty.all(const Color(0xFF18222C)),
                              dataRowColor: WidgetStateProperty.all(const Color(0xFF121B24)),
                              columns: payload.columns
                                  .map((c) => DataColumn(
                                        label: Text(c, style: const TextStyle(color: Colors.cyanAccent)),
                                      ))
                                  .toList(),
                              rows: payload.rows
                                  .map((r) => DataRow(
                                        cells: r
                                            .map((cell) => DataCell(
                                                  Text(cell, style: const TextStyle(color: Colors.white70, fontSize: 12)),
                                                ))
                                            .toList(),
                                      ))
                                  .toList(),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
        ),
      ),
    );
  }

  Widget _kindChip(_ReportKind kind, String label) => ChoiceChip(
        label: Text(label, style: const TextStyle(fontSize: 12)),
        selected: _kind == kind,
        selectedColor: Colors.amber.shade700,
        onSelected: (_) => setState(() {
          _kind = kind;
          _selectedItemId = null;
          _selectedPartnerId = null;
        }),
      );
}

extension _Take10 on String {
  String take10() => length >= 10 ? substring(0, 10) : this;
}
