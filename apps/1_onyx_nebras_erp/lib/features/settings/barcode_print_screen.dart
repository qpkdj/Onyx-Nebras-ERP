import 'package:flutter/material.dart';
import '../../core/i18n/app_localizations.dart';
import '../../core/local_db/local_database.dart';
import '../../core/sync_engine/sync_engine.dart';
import '../permissions/staff_permissions_screen.dart';
import 'printer_config_service.dart';
import 'printer_settings_screen.dart';

class BarcodePrintScreen extends StatefulWidget {
  final Map<String, dynamic> activationRecord;
  final StaffSession staffSession;
  final SyncEngine syncEngine;

  const BarcodePrintScreen({
    super.key,
    required this.activationRecord,
    required this.staffSession,
    required this.syncEngine,
  });

  @override
  State<BarcodePrintScreen> createState() => _BarcodePrintScreenState();
}

class _BarcodePrintScreenState extends State<BarcodePrintScreen> {
  static const String _all = '__all__';

  final _localDb = LocalDatabase.instance;
  final _lc = LocaleController.instance;
  final _searchCtrl = TextEditingController();

  PrinterSettings _settings = const PrinterSettings();
  List> _groups = [];
  List> _items = [];
  final Map<String, int> _queue = {}; // itemId -> copies
  String _selectedGroupId = _all;
  String _searchText = '';
  bool _loading = true;
  bool _printing = false;

  String get _tenantId => widget.activationRecord['id']?.toString() ?? '';
  String _t(String ar, String en) => _lc.isArabic ? ar : en;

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

  Future<void> _loadData() async {
    setState(() => _loading = true);
    final db = await _localDb.database;
    final settings = await PrinterConfigService.loadSettings();
    final groups = await db.query(
      'item_groups',
      where: 'tenant_id = ?',
      whereArgs: [_tenantId],
      orderBy: 'name_ar ASC',
    );
    final items = await db.query(
      'items',
      where: 'tenant_id = ?',
      whereArgs: [_tenantId],
      orderBy: 'name_ar ASC',
    );

    if (!mounted) return;
    setState(() {
      _settings = settings;
      _groups = List>.from(groups);
      _items = List>.from(items);
      _loading = false;
    });
  }

  List> get _filteredItems {
    final q = _searchText.trim().toLowerCase();
    return _items.where((it) {
      if (_selectedGroupId != _all && it['group_id'] != _selectedGroupId) {
        return false;
      }
      if (q.isEmpty) return true;
      final nAr = (it['name_ar'] as String? ?? '').toLowerCase();
      final nEn = (it['name_en'] as String? ?? '').toLowerCase();
      final bc = (it['barcode'] as String? ?? '').toLowerCase();
      return nAr.contains(q) || nEn.contains(q) || bc.contains(q);
    }).toList();
  }

  int get _totalLabelsCount =>
      _queue.values.fold<int>(0, (sum, count) => sum + count);

  Future<void> _generateAndSaveBarcode(Map<String, dynamic> item) async {
    final db = await _localDb.database;
    final newCode = PrinterConfigService.generateEan13Barcode();
    final id = item['id'].toString();
    await db.update(
      'items',
      {'barcode': newCode},
      where: 'id = ? AND tenant_id = ?',
      whereArgs: [id, _tenantId],
    );
    await _loadData();
    setState(() {
      _queue[id] = (_queue[id] ?? 0) + 1;
    });
    _showMsg(_t('تم توليد باركود: $newCode', 'Generated barcode: $newCode'));
  }

  List<BarcodeLabelItem> _buildLabelQueueItems() {
    final byId = <String, Map<String, dynamic>>{
      for (final it in _items) it['id'].toString(): it,
    };
    final result = <BarcodeLabelItem>[];
    for (final entry in _queue.entries) {
      if (entry.value <= 0) continue;
      final it = byId[entry.key];
      if (it == null) continue;
      final bc = (it['barcode']?.toString() ?? '').trim();
      if (bc.isEmpty) continue;
      result.add(
        BarcodeLabelItem(
          id: entry.key,
          name: _lc.pick(it['name_ar'] as String?, it['name_en'] as String?),
          barcode: bc,
          price: (it['sale_price'] as num?)?.toDouble() ?? 0.0,
          expiryDate: it['expiry_date']?.toString(),
          copies: entry.value,
        ),
      );
    }
    return result;
  }

  Future<void> _runPrint({required bool forcePreview, required bool savePdf}) async {
    final labels = _buildLabelQueueItems();
    if (labels.isEmpty) {
      _showMsg(
        _t('أضف صنفاً واحداً على الأقل يحمل باركود إلى القائمة',
            'Add at least one item with a barcode to the queue'),
        isError: true,
      );
      return;
    }

    setState(() => _printing = true);
    try {
      if (savePdf) {
        final path = await PrinterConfigService.saveAndShareBarcodePdf(
          items: labels,
          settings: _settings,
          companyName: _companyName,
          isArabic: _lc.isArabic,
        );
        _showMsg(_t('تم حفظ ملف الملصقات:\n$path', 'Saved PDF:\n$path'));
      } else {
        final ok = await PrinterConfigService.printBarcodeLabels(
          items: labels,
          settings: _settings,
          companyName: _companyName,
          isArabic: _lc.isArabic,
          forcePreview: forcePreview,
        );
        if (!ok && _lc.isArabic) {
          _showMsg(
            _t(
              'لم يُعثر على خط عربي — أضف Cairo-Regular.ttf في assets/fonts',
              'No Arabic font found; add Cairo-Regular.ttf in assets/fonts',
            ),
            isError: true,
          );
        }
      }
    } catch (e) {
      _showMsg(_t('تعذر التوليد/الطباعة: $e', 'Print failed: $e'),
          isError: true);
    } finally {
      if (mounted) setState(() => _printing = false);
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

  Widget _buildMiniPreview() {
    final labels = _buildLabelQueueItems();
    if (labels.isEmpty) return const SizedBox.shrink();
    final sample = labels.first;
    final curr = _settings.receiptCurrency.trim().isEmpty
        ? ''
        : ' ${_settings.receiptCurrency.trim()}';

    return Container(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFF18222C),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.tealAccent.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          Container(
            width: 170,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_settings.barcodeShowCompany)
                  Text(
                    _companyName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.black54, fontSize: 9),
                  ),
                if (_settings.barcodeShowName)
                  Text(
                    sample.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.black,
                      fontWeight: FontWeight.bold,
                      fontSize: 10.5,
                    ),
                  ),
                const SizedBox(height: 4),
                if (_settings.barcodeSymbology == 'qr')
                  const Icon(Icons.qr_code_2, color: Colors.black, size: 36)
                else
                  Container(
                    height: 28,
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        stops: [
                          0.0, 0.08, 0.14, 0.22, 0.30, 0.38, 0.48, 0.56, 0.65,
                          0.73, 0.81, 0.89, 1.0,
                        ],
                        colors: [
                          Colors.black, Colors.white, Colors.black, Colors.black,
                          Colors.white, Colors.black, Colors.white, Colors.black,
                          Colors.black, Colors.white, Colors.black, Colors.white,
                          Colors.black,
                        ],
                      ),
                    ),
                  ),
                if (_settings.barcodeShowCodeText &&
                    _settings.barcodeSymbology != 'qr')
                  Text(
                    sample.barcode,
                    style: const TextStyle(
                      color: Colors.black87,
                      fontSize: 9,
                      letterSpacing: 1.1,
                    ),
                  ),
                if (_settings.barcodeShowPrice)
                  Text(
                    '${sample.price.toStringAsFixed(2)}$curr',
                    style: const TextStyle(
                      color: Colors.black,
                      fontWeight: FontWeight.bold,
                      fontSize: 11,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _t('معاينة شكل الملصق (${_settings.labelWidthMm.toStringAsFixed(0)}×${_settings.labelHeightMm.toStringAsFixed(0)} مم)',
                      'Label Preview (${_settings.labelWidthMm.toStringAsFixed(0)}×${_settings.labelHeightMm.toStringAsFixed(0)} mm)'),
                  style: const TextStyle(
                    color: Colors.tealAccent,
                    fontWeight: FontWeight.bold,
                    fontSize: 12.5,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '${_t("الأعمدة", "Columns")}: ${_settings.barcodeColumns}  |  '
                  '${_t("الرمز", "Type")}: ${_settings.barcodeSymbology.toUpperCase()}',
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
                Text(
                  '${_t("إجمالي الملصقات في الدفعة", "Total Labels")}: $_totalLabelsCount',
                  style: const TextStyle(
                    color: Colors.amberAccent,
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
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
    final filtered = _filteredItems;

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
                _t('طباعة ملصقات الباركود', 'Barcode Label Printing'),
                style: const TextStyle(fontSize: 16),
              ),
              actions: [
                if (_queue.isNotEmpty)
                  IconButton(
                    tooltip: _t('مسح القائمة', 'Clear Queue'),
                    onPressed: () => setState(_queue.clear),
                    icon: const Icon(Icons.delete_sweep_rounded,
                        color: Colors.redAccent),
                  ),
                IconButton(
                  tooltip: _t('إعدادات الطابعة والمقاس', 'Printer Settings'),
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
                    await _loadData();
                  },
                  icon: const Icon(Icons.settings_rounded,
                      color: Colors.white70),
                ),
                IconButton(
                  tooltip: _t('تحديث', 'Refresh'),
                  onPressed: _loadData,
                  icon: const Icon(Icons.refresh, color: Colors.cyanAccent),
                ),
              ],
            ),
            body: _loading
                ? const Center(
                    child: CircularProgressIndicator(color: Colors.amber),
                  )
                : Column(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(10),
                        color: const Color(0xFF18222C),
                        child: Row(
                          children: [
                            Expanded(
                              flex: 3,
                              child: TextField(
                                controller: _searchCtrl,
                                onChanged: (v) =>
                                    setState(() => _searchText = v),
                                style: const TextStyle(
                                    color: Colors.white, fontSize: 13),
                                decoration: InputDecoration(
                                  hintText: _t('بحث بالاسم أو الباركود...',
                                      'Search name or barcode...'),
                                  hintStyle: const TextStyle(
                                      color: Colors.white54, fontSize: 12),
                                  prefixIcon: const Icon(Icons.search,
                                      color: Colors.amber, size: 18),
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
                                value: _groups.any(
                                        (g) => g['id'] == _selectedGroupId)
                                    ? _selectedGroupId
                                    : _all,
                                isExpanded: true,
                                dropdownColor: const Color(0xFF18222C),
                                style: const TextStyle(
                                    color: Colors.white, fontSize: 12.5),
                                decoration: InputDecoration(
                                  filled: true,
                                  fillColor: const Color(0xFF101820),
                                  isDense: true,
                                  contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 10, vertical: 10),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(10),
                                    borderSide: BorderSide.none,
                                  ),
                                ),
                                items: [
                                  DropdownMenuItem(
                                    value: _all,
                                    child: Text(
                                        _t('كل المجموعات', 'All Groups')),
                                  ),
                                  ..._groups.map(
                                    (g) => DropdownMenuItem(
                                      value: g['id'].toString(),
                                      child: Text(
                                        _lc.pick(
                                          g['name_ar'] as String?,
                                          g['name_en'] as String?,
                                        ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ),
                                ],
                                onChanged: (v) => setState(
                                    () => _selectedGroupId = v ?? _all),
                              ),
                            ),
                          ],
                        ),
                      ),
                      _buildMiniPreview(),
                      Expanded(
                        child: filtered.isEmpty
                            ? Center(
                                child: Text(
                                  _t('لا توجد أصناف مطابقة', 'No matching items'),
                                  style: const TextStyle(color: Colors.white54),
                                ),
                              )
                            : ListView.builder(
                                padding: const EdgeInsets.all(10),
                                itemCount: filtered.length,
                                itemBuilder: (_, idx) {
                                  final it = filtered[idx];
                                  final id = it['id'].toString();
                                  final bc =
                                      (it['barcode']?.toString() ?? '').trim();
                                  final stock =
                                      (it['current_qty'] as num?)?.toInt() ?? 0;
                                  final copies = _queue[id] ?? 0;
                                  final price =
                                      (it['sale_price'] as num?)?.toDouble() ??
                                          0.0;

                                  return Card(
                                    color: copies > 0
                                        ? const Color(0xFF1E2D36)
                                        : const Color(0xFF18222C),
                                    margin: const EdgeInsets.only(bottom: 7),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(10),
                                      side: BorderSide(
                                        color: copies > 0
                                            ? Colors.tealAccent
                                                .withValues(alpha: 0.45)
                                            : Colors.transparent,
                                      ),
                                    ),
                                    child: ListTile(
                                      title: Text(
                                        _lc.pick(
                                          it['name_ar'] as String?,
                                          it['name_en'] as String?,
                                        ),
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontWeight: FontWeight.bold,
                                          fontSize: 13.5,
                                        ),
                                      ),
                                      subtitle: Text(
                                        bc.isEmpty
                                            ? _t('بدون باركود', 'No barcode')
                                            : '$bc  |  ${_t("سعر", "Price")}: ${price.toStringAsFixed(2)}  |  ${_t("المتاح", "Stock")}: $stock',
                                        style: TextStyle(
                                          color: bc.isEmpty
                                              ? Colors.orangeAccent
                                              : Colors.white60,
                                          fontSize: 11.5,
                                        ),
                                      ),
                                      trailing: bc.isEmpty
                                          ? TextButton.icon(
                                              onPressed: () =>
                                                  _generateAndSaveBarcode(it),
                                              icon: const Icon(
                                                Icons.auto_fix_high_rounded,
                                                color: Colors.amberAccent,
                                                size: 16,
                                              ),
                                              label: Text(
                                                _t('توليد', 'Generate'),
                                                style: const TextStyle(
                                                    color: Colors.amberAccent,
                                                    fontSize: 12),
                                              ),
                                            )
                                          : Wrap(
                                              spacing: 2,
                                              crossAxisAlignment:
                                                  WrapCrossAlignment.center,
                                              children: [
                                                if (stock > 0)
                                                  TextButton(
                                                    style: TextButton.styleFrom(
                                                      padding: const EdgeInsets
                                                          .symmetric(
                                                          horizontal: 6),
                                                      minimumSize:
                                                          const Size(36, 30),
                                                    ),
                                                    onPressed: () => setState(
                                                        () => _queue[id] =
                                                            stock),
                                                    child: Text(
                                                      '×$stock',
                                                      style: const TextStyle(
                                                          color:
                                                              Colors.cyanAccent,
                                                          fontSize: 11.5),
                                                    ),
                                                  ),
                                                IconButton(
                                                  constraints:
                                                      const BoxConstraints(),
                                                  padding:
                                                      const EdgeInsets.all(6),
                                                  onPressed: copies > 0
                                                      ? () => setState(() {
                                                            if (copies <= 1) {
                                                              _queue.remove(id);
                                                            } else {
                                                              _queue[id] =
                                                                  copies - 1;
                                                            }
                                                          })
                                                      : null,
                                                  icon: const Icon(
                                                    Icons.remove_circle_outline,
                                                    color: Colors.white70,
                                                    size: 20,
                                                  ),
                                                ),
                                                SizedBox(
                                                  width: 28,
                                                  child: Text(
                                                    '$copies',
                                                    textAlign: TextAlign.center,
                                                    style: TextStyle(
                                                      color: copies > 0
                                                          ? Colors.tealAccent
                                                          : Colors.white38,
                                                      fontWeight:
                                                          FontWeight.bold,
                                                    ),
                                                  ),
                                                ),
                                                IconButton(
                                                  constraints:
                                                      const BoxConstraints(),
                                                  padding:
                                                      const EdgeInsets.all(6),
                                                  onPressed: () => setState(
                                                      () => _queue[id] =
                                                          copies + 1),
                                                  icon: const Icon(
                                                    Icons.add_circle_outline,
                                                    color: Colors.amberAccent,
                                                    size: 20,
                                                  ),
                                                ),
                                              ],
                                            ),
                                    ),
                                  );
                                },
                              ),
                      ),
                    ],
                  ),
            bottomNavigationBar: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: const BoxDecoration(
                color: Color(0xFF18222C),
                border: Border(top: BorderSide(color: Colors.white12)),
              ),
              child: SafeArea(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      '${_t("الملصقات المحددة", "Selected Labels")}: $_totalLabelsCount',
                      style: const TextStyle(
                        color: Colors.amberAccent,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Wrap(
                      spacing: 8,
                      children: [
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.cyanAccent,
                            side: const BorderSide(color: Colors.cyanAccent),
                          ),
                          onPressed: _printing || _totalLabelsCount == 0
                              ? null
                              : () => _runPrint(
                                    forcePreview: false,
                                    savePdf: true,
                                  ),
                          icon: const Icon(Icons.picture_as_pdf_rounded,
                              size: 17),
                          label: Text(_t('حفظ PDF', 'Save PDF')),
                        ),
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.white,
                            side: const BorderSide(color: Colors.white30),
                          ),
                          onPressed: _printing || _totalLabelsCount == 0
                              ? null
                              : () => _runPrint(
                                    forcePreview: true,
                                    savePdf: false,
                                  ),
                          icon: const Icon(Icons.visibility_rounded, size: 17),
                          label: Text(_t('معاينة', 'Preview')),
                        ),
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.teal.shade500,
                            foregroundColor: Colors.black,
                          ),
                          onPressed: _printing || _totalLabelsCount == 0
                              ? null
                              : () => _runPrint(
                                    forcePreview: false,
                                    savePdf: false,
                                  ),
                          icon: const Icon(Icons.print_rounded, size: 18),
                          label: Text(_t('طباعة', 'Print')),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
