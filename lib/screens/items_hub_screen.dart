import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:sqflite/sqflite.dart';

import '../database/db_helper.dart';
import '../theme/app_theme.dart';

typedef _DbRow = Map<String, Object?>;
typedef _DbRowList = List<_DbRow>;
typedef _StrList = List<String>;
typedef _StrSet = Set<String>;

/// المركز الرئيسي لقسم الأصناف والمخزون — أونكس نبراس
/// متوافق مع Android وWindows وقاعدة SQLite والمزامنة السحابية.
class ItemsHubScreen extends StatefulWidget {
  final VoidCallback? onOpenBarcodePrinter;
  final Future<String?> Function(BuildContext context)? onScanBarcode;

  const ItemsHubScreen({
    super.key,
    this.onOpenBarcodePrinter,
    this.onScanBarcode,
  });

  @override
  State<ItemsHubScreen> createState() => _ItemsHubScreenState();
}

class _ItemsHubScreenState extends State<ItemsHubScreen> {
  bool _loading = true;
  int _totalItems = 0;
  double _totalQty = 0;
  double _inventoryValue = 0;
  int _lowStockCount = 0;
  int _expiringSoonCount = 0;
  int _expiredCount = 0;
  int _warehousesCount = 0;
  int _availableSerialsCount = 0;
  int _adjustmentsCount = 0;
  int _transfersCount = 0;
  int _categoriesCount = 0;

  @override
  void initState() {
    super.initState();
    _loadStats();
  }

  Future<void> _loadStats() async {
    if (mounted) {
      setState(() => _loading = true);
    }

    try {
      final db = await DbHelper.instance.database;
      final itemRows = await db.query('items');

      int low = 0;
      int expSoon = 0;
      int expDone = 0;
      double qtySum = 0;
      double valSum = 0;
      final _StrSet cats = {};
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);

      for (final row in itemRows) {
        final q = _toDouble(row['qty']);
        final minQ = _toDouble(row['min_qty'], fallback: 15);
        final cost = _toDouble(row['cost_price']);
        final price = _toDouble(row['price']);
        final unitVal = cost > 0 ? cost : price;

        qtySum += q;
        valSum += (q > 0 ? q * unitVal : 0.0);
        if (q <= minQ) low++;

        final cat = '${row['category'] ?? 'عام'}'.trim();
        if (cat.isNotEmpty) cats.add(cat);

        final expDate = _parseDate('${row['expiry_date'] ?? ''}'.trim());
        if (expDate != null) {
          final diffDays = expDate.difference(today).inDays;
          if (diffDays < 0) {
            expDone++;
          } else if (diffDays <= 30) {
            expSoon++;
          }
        }
      }

      final whCount = await _safeCount(db, 'warehouses');
      final serialAvail = await _safeCount(
        db,
        'item_serials',
        where: "status = 'متاح'",
      );
      final adjCount = await _safeCount(db, 'stock_adjustments');
      final trfCount = await _safeCount(db, 'stock_transfers');

      if (mounted) {
        setState(() {
          _totalItems = itemRows.length;
          _totalQty = qtySum;
          _inventoryValue = valSum;
          _lowStockCount = low;
          _expiringSoonCount = expSoon;
          _expiredCount = expDone;
          _warehousesCount = whCount;
          _availableSerialsCount = serialAvail;
          _adjustmentsCount = adjCount;
          _transfersCount = trfCount;
          _categoriesCount = cats.length;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  Future<int> _safeCount(Database db, String table, {String? where}) async {
    try {
      final sql = where == null
          ? 'SELECT COUNT(*) AS c FROM $table'
          : 'SELECT COUNT(*) AS c FROM $table WHERE $where';
      final rows = await db.rawQuery(sql);
      if (rows.isEmpty) return 0;
      return _toInt(rows.first['c']);
    } catch (_) {
      return 0;
    }
  }

  Future<void> _openPage(Widget page) async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => page),
    );
    if (mounted) {
      await _loadStats();
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final cardBg = isDark ? const Color(0xFF16202A) : Colors.white;
    final textPrimary = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final textSub = isDark ? Colors.white60 : Colors.black54;
    final border = isDark ? Colors.white12 : const Color(0xFFE2E8F0);
    final alertTotal = _lowStockCount + _expiredCount + _expiringSoonCount;

    final sections = <_HubSection>[
      _HubSection(
        title: 'إضافة منتجات',
        subtitle: 'إضافة صنف جديد مع باركود تلقائي، سعر، تكلفة، حد طلب، ومستودع',
        icon: Icons.add_box_rounded,
        color: AppTheme.primaryTeal,
        badge: 'المدخل الرئيسي',
        onTap: () => _openPage(
          _AddOrEditItemScreen(onScanBarcode: widget.onScanBarcode),
        ),
      ),
      _HubSection(
        title: 'قائمة الأصناف والبحث',
        subtitle: 'بحث سريع بالاسم أو الباركود أو السيريال مع تعديل وحذف فوري',
        icon: Icons.inventory_2_rounded,
        color: const Color(0xFF0284C7),
        badge: '$_totalItems صنف',
        onTap: () => _openPage(
          _ItemsCatalogScreen(
            initialFilter: _ItemFilter.all,
            onScanBarcode: widget.onScanBarcode,
          ),
        ),
      ),
      _HubSection(
        title: 'النواقص وتنبيهات الانتهاء',
        subtitle: 'الأصناف تحت حد الطلب والقريبة أو المنتهية الصلاحية',
        icon: Icons.warning_amber_rounded,
        color: alertTotal > 0 ? AppTheme.dangerRed : const Color(0xFFD97706),
        badge: '$alertTotal تنبيه',
        onTap: () => _openPage(
          _ItemsCatalogScreen(
            initialFilter: _ItemFilter.alerts,
            onScanBarcode: widget.onScanBarcode,
          ),
        ),
      ),
      _HubSection(
        title: 'التصنيفات والوحدات',
        subtitle: 'عرض الأصناف مجمعة حسب الفئة مع عددها وإجمالي الكمية',
        icon: Icons.category_rounded,
        color: const Color(0xFF7C3AED),
        badge: '$_categoriesCount تصنيف',
        onTap: () => _openPage(
          _CategoriesScreen(onScanBarcode: widget.onScanBarcode),
        ),
      ),
      _HubSection(
        title: 'المستودعات وأرصدتها',
        subtitle: 'إدارة المخازن والفروع وعرض الرصيد الفعلي لكل صنف',
        icon: Icons.warehouse_rounded,
        color: const Color(0xFF0D9488),
        badge: '$_warehousesCount مستودع',
        onTap: () => _openPage(const _WarehousesScreen()),
      ),
      _HubSection(
        title: 'التسويات المخزنية',
        subtitle: 'زيادة أو عجز أو ضبط جرد فعلي مع تحديث الرصيد تلقائياً',
        icon: Icons.tune_rounded,
        color: const Color(0xFFEA580C),
        badge: '$_adjustmentsCount عملية',
        onTap: () => _openPage(const _StockAdjustmentsScreen()),
      ),
      _HubSection(
        title: 'التحويلات بين المستودعات',
        subtitle: 'نقل كميات بين مخزنين وتحديث رصيد المصدر والوجهة',
        icon: Icons.swap_horiz_rounded,
        color: const Color(0xFF2563EB),
        badge: '$_transfersCount تحويل',
        onTap: () => _openPage(const _StockTransfersScreen()),
      ),
      _HubSection(
        title: 'الأرقام التسلسلية (IMEI / SN)',
        subtitle: 'تسجيل وتتبع حالة السيريال (متاح / مباع / محجوز / تالف)',
        icon: Icons.qr_code_2_rounded,
        color: const Color(0xFF0F766E),
        badge: '$_availableSerialsCount متاح',
        onTap: () => _openPage(
          _ItemSerialsScreen(onScanBarcode: widget.onScanBarcode),
        ),
      ),
      _HubSection(
        title: 'ملصقات الباركود',
        subtitle: 'تجهيز ونسخ باركود الأصناف وحفظ مقاس الملصق المحلي للطباعة',
        icon: Icons.print_rounded,
        color: const Color(0xFF475569),
        badge: 'طباعة ونسخ',
        onTap: () => _openPage(
          _BarcodeLabelsScreen(
            onOpenBarcodePrinter: widget.onOpenBarcodePrinter,
          ),
        ),
      ),
    ];

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: bg,
        appBar: AppBar(
          title: const Text(
            'المركز الرئيسي للأصناف والمخزون',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
          ),
          backgroundColor: isDark ? const Color(0xFF101922) : AppTheme.primaryTeal,
          foregroundColor: Colors.white,
          elevation: 0,
          actions: [
            IconButton(
              tooltip: 'تحديث الإحصائيات',
              onPressed: _loadStats,
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
        floatingActionButton: FloatingActionButton.extended(
          backgroundColor: AppTheme.primaryTeal,
          foregroundColor: Colors.white,
          onPressed: () => _openPage(
            _AddOrEditItemScreen(onScanBarcode: widget.onScanBarcode),
          ),
          icon: const Icon(Icons.add_rounded),
          label: const Text(
            'إضافة منتج',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
        ),
        body: RefreshIndicator(
          color: AppTheme.primaryTeal,
          onRefresh: _loadStats,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              final int cols = width >= 1150 ? 3 : (width >= 680 ? 2 : 1);
              final int kpiCols = width >= 900 ? 4 : 2;

              return SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 92),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildHeroBanner(cardBg, border, textPrimary, textSub),
                    const SizedBox(height: 14),
                    _buildKpiGrid(kpiCols, cardBg, border, textPrimary, textSub),
                    const SizedBox(height: 18),
                    Row(
                      children: [
                        const Icon(Icons.dashboard_rounded,
                            size: 18, color: AppTheme.primaryTeal),
                        const SizedBox(width: 8),
                        Text(
                          'أقسام المركز الرئيسي',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                            color: textPrimary,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    GridView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: sections.length,
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: cols,
                        mainAxisSpacing: 12,
                        crossAxisSpacing: 12,
                        mainAxisExtent: cols == 1 ? 104 : 132,
                      ),
                      itemBuilder: (_, idx) => _buildHubCard(
                        sections[idx],
                        cardBg: cardBg,
                        border: border,
                        textPrimary: textPrimary,
                        textSub: textSub,
                        isDark: isDark,
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildHeroBanner(
    Color cardBg,
    Color border,
    Color textPrimary,
    Color textSub,
  ) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: border),
      ),
      child: Wrap(
        spacing: 14,
        runSpacing: 12,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: AppTheme.primaryTeal.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Icon(
                  Icons.storefront_rounded,
                  color: AppTheme.primaryTeal,
                  size: 26,
                ),
              ),
              const SizedBox(width: 12),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'إدارة الأصناف من مكان واحد',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                        color: textPrimary,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'إضافة منتجات، جرد، مستودعات، تحويلات، سيريالات، وباركود مع حفظ ومزامنة فورية.',
                      style: TextStyle(fontSize: 12, color: textSub),
                    ),
                  ],
                ),
              ),
            ],
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryTeal,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            onPressed: () => _openPage(
              _AddOrEditItemScreen(onScanBarcode: widget.onScanBarcode),
            ),
            icon: const Icon(Icons.add_box_rounded, size: 19),
            label: const Text(
              'إضافة منتج جديد',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildKpiGrid(
    int kpiCols,
    Color cardBg,
    Color border,
    Color textPrimary,
    Color textSub,
  ) {
    final cards = [
      _KpiItem(
        label: 'إجمالي الأصناف',
        value: _loading ? '...' : '$_totalItems',
        sub: 'الكمية الكلية: ${_fmtNum(_totalQty)}',
        color: AppTheme.primaryTeal,
        icon: Icons.inventory_rounded,
      ),
      _KpiItem(
        label: 'قيمة المخزون',
        value: _loading ? '...' : _fmtMoney(_inventoryValue),
        sub: 'حسب التكلفة أو البيع',
        color: const Color(0xFF0284C7),
        icon: Icons.payments_rounded,
      ),
      _KpiItem(
        label: 'نواقص المخزون',
        value: _loading ? '...' : '$_lowStockCount',
        sub: 'تحت حد إعادة الطلب',
        color: _lowStockCount > 0 ? AppTheme.dangerRed : const Color(0xFF16A34A),
        icon: Icons.trending_down_rounded,
      ),
      _KpiItem(
        label: 'تنبيهات الصلاحية',
        value: _loading ? '...' : '${_expiredCount + _expiringSoonCount}',
        sub: 'منتهي: $_expiredCount • قريب: $_expiringSoonCount',
        color: (_expiredCount + _expiringSoonCount) > 0
            ? const Color(0xFFD97706)
            : const Color(0xFF16A34A),
        icon: Icons.event_busy_rounded,
      ),
    ];

    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: cards.length,
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: kpiCols,
        crossAxisSpacing: 10,
        mainAxisSpacing: 10,
        mainAxisExtent: 86,
      ),
      itemBuilder: (_, i) {
        final k = cards[i];
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: border),
          ),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: k.color.withValues(alpha: 0.13),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(k.icon, color: k.color, size: 20),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(k.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11.5, color: textSub)),
                    Text(k.value,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color: textPrimary)),
                    Text(k.sub,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 10.5, color: textSub)),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildHubCard(
    _HubSection item, {
    required Color cardBg,
    required Color border,
    required Color textPrimary,
    required Color textSub,
    required bool isDark,
  }) {
    return Material(
      color: cardBg,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: item.onTap,
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: item.color.withValues(alpha: isDark ? 0.2 : 0.12),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(item.icon, color: item.color, size: 22),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.bold,
                        color: textPrimary,
                      ),
                    ),
                  ),
                  _tag(item.badge, item.color),
                ],
              ),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      item.subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.8, color: textSub),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Icon(Icons.arrow_back_ios_new_rounded,
                      size: 14, color: textSub),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HubSection {
  final String title;
  final String subtitle;
  final IconData icon;
  final Color color;
  final String badge;
  final VoidCallback onTap;

  const _HubSection({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.color,
    required this.badge,
    required this.onTap,
  });
}

class _KpiItem {
  final String label;
  final String value;
  final String sub;
  final Color color;
  final IconData icon;

  const _KpiItem({
    required this.label,
    required this.value,
    required this.sub,
    required this.color,
    required this.icon,
  });
}

// ============================================================
// 1) إضافة / تعديل منتج
// ============================================================

class _AddOrEditItemScreen extends StatefulWidget {
  final _DbRow? existingItem;
  final String? initialCategory;
  final Future<String?> Function(BuildContext context)? onScanBarcode;

  const _AddOrEditItemScreen({
    this.existingItem,
    this.initialCategory,
    this.onScanBarcode,
  });

  @override
  State<_AddOrEditItemScreen> createState() => _AddOrEditItemScreenState();
}

class _AddOrEditItemScreenState extends State<_AddOrEditItemScreen> {
  final _formKey = GlobalKey<FormState>();
  final _barcodeCtrl = TextEditingController();
  final _nameCtrl = TextEditingController();
  final _categoryCtrl = TextEditingController(text: 'عام');
  final _unitCtrl = TextEditingController(text: 'حبة');
  final _qtyCtrl = TextEditingController(text: '0');
  final _costCtrl = TextEditingController(text: '0');
  final _priceCtrl = TextEditingController(text: '0');
  final _minQtyCtrl = TextEditingController(text: '15');
  final _serialCtrl = TextEditingController();
  final _expiryCtrl = TextEditingController();

  bool _saving = false;
  String _selectedWarehouse = 'المستودع الرئيسي';
  _StrList _warehouses = ['المستودع الرئيسي'];
  _StrList _suggestedCategories = [
    'عام',
    'إلكترونيات',
    'ملحقات جوال',
    'مواد غذائية',
    'منظفات',
    'أدوية ومستلزمات',
    'قطع غيار',
    'ملابس',
    'مستحضرات تجميل',
  ];

  bool get _isEdit => widget.existingItem != null;
  String get _originalBarcode => '${widget.existingItem?['barcode'] ?? ''}'.trim();

  @override
  void initState() {
    super.initState();
    final e = widget.existingItem;
    if (e != null) {
      _barcodeCtrl.text = '${e['barcode'] ?? ''}';
      _nameCtrl.text = '${e['name'] ?? ''}';
      final cat = '${e['category'] ?? 'عام'}'.trim();
      _categoryCtrl.text = cat.isEmpty ? 'عام' : cat;
      final unit = '${e['unit'] ?? 'حبة'}'.trim();
      _unitCtrl.text = unit.isEmpty ? 'حبة' : unit;
      _qtyCtrl.text = '${_toInt(e['qty'])}';
      _costCtrl.text = _fmtNum(_toDouble(e['cost_price']));
      _priceCtrl.text = _fmtNum(_toDouble(e['price']));
      _minQtyCtrl.text = _fmtNum(_toDouble(e['min_qty'], fallback: 15));
      _serialCtrl.text = '${e['serial_number'] ?? ''}';
      _expiryCtrl.text = '${e['expiry_date'] ?? ''}';
      final wh = '${e['warehouse'] ?? 'المستودع الرئيسي'}'.trim();
      _selectedWarehouse = wh.isEmpty ? 'المستودع الرئيسي' : wh;
    } else if (widget.initialCategory != null &&
        widget.initialCategory!.trim().isNotEmpty) {
      _categoryCtrl.text = widget.initialCategory!.trim();
    }
    _loadLookups();
  }

  @override
  void dispose() {
    _barcodeCtrl.dispose();
    _nameCtrl.dispose();
    _categoryCtrl.dispose();
    _unitCtrl.dispose();
    _qtyCtrl.dispose();
    _costCtrl.dispose();
    _priceCtrl.dispose();
    _minQtyCtrl.dispose();
    _serialCtrl.dispose();
    _expiryCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadLookups() async {
    try {
      final db = await DbHelper.instance.database;
      final whRows = await db.query('warehouses', columns: ['name'], orderBy: 'name ASC');
      final catRows = await db.rawQuery(
        "SELECT DISTINCT TRIM(category) AS cat FROM items WHERE category IS NOT NULL AND TRIM(category) != ''",
      );

      final _StrSet whSet = {'المستودع الرئيسي', _selectedWarehouse};
      for (final r in whRows) {
        final name = '${r['name'] ?? ''}'.trim();
        if (name.isNotEmpty) whSet.add(name);
      }
      final _StrSet catSet = {..._suggestedCategories};
      for (final r in catRows) {
        final cat = '${r['cat'] ?? ''}'.trim();
        if (cat.isNotEmpty) catSet.add(cat);
      }

      if (mounted) {
        setState(() {
          _warehouses = whSet.toList();
          _suggestedCategories = catSet.toList();
        });
      }
    } catch (_) {}
  }

  void _generateBarcode() {
    final rnd = Random();
    final numPart = (100000 + rnd.nextInt(899999)).toString();
    final tsPart = (DateTime.now().millisecondsSinceEpoch % 1000)
        .toString()
        .padLeft(3, '0');
    setState(() {
      _barcodeCtrl.text = 'ONX-$numPart$tsPart';
    });
  }

  Future<void> _pickExpiryDate() async {
    final initial = _parseDate(_expiryCtrl.text.trim()) ??
        DateTime.now().add(const Duration(days: 90));
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2020),
      lastDate: DateTime(2045),
    );
    if (picked != null && mounted) {
      setState(() => _expiryCtrl.text = _fmtDate(picked));
    }
  }

  Future<void> _scanIntoBarcode() async {
    final scanner = widget.onScanBarcode;
    if (scanner == null) return;
    final code = await scanner(context);
    if (code != null && code.trim().isNotEmpty && mounted) {
      setState(() => _barcodeCtrl.text = code.trim());
    }
  }

  Future<void> _save({required bool addAnother}) async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);

    try {
      final db = await DbHelper.instance.database;
      final barcode = _barcodeCtrl.text.trim();
      final name = _nameCtrl.text.trim();
      final category = _categoryCtrl.text.trim().isEmpty
          ? 'عام'
          : _categoryCtrl.text.trim();
      final unit = _unitCtrl.text.trim().isEmpty ? 'حبة' : _unitCtrl.text.trim();
      final qty = _toInt(_qtyCtrl.text.trim());
      final cost = _toDouble(_costCtrl.text.trim());
      final price = _toDouble(_priceCtrl.text.trim());
      final minQty = _toDouble(_minQtyCtrl.text.trim(), fallback: 15);
      final serial = _serialCtrl.text.trim();
      final expiry = _expiryCtrl.text.trim();
      final warehouse = _selectedWarehouse.trim().isEmpty
          ? 'المستودع الرئيسي'
          : _selectedWarehouse.trim();
      final nowIso = DateTime.now().toIso8601String();

      final dupCheck = await db.query(
        'items',
        columns: ['barcode'],
        where: 'barcode = ?',
        whereArgs: [barcode],
        limit: 1,
      );
      if (dupCheck.isNotEmpty && (!_isEdit || barcode != _originalBarcode)) {
        _showMsg('هذا الباركود مسجل مسبقاً لصنف آخر.');
        setState(() => _saving = false);
        return;
      }

      final _DbRow payload = {
        'barcode': barcode,
        'name': name,
        'qty': qty,
        'price': price,
        'expiry_date': expiry.isEmpty ? null : expiry,
        'serial_number': serial,
        'category': category,
        'unit': unit,
        'cost_price': cost,
        'min_qty': minQty,
        'warehouse': warehouse,
      };

      await db.transaction((txn) async {
        if (_isEdit && _originalBarcode.isNotEmpty && _originalBarcode != barcode) {
          await txn.delete('items', where: 'barcode = ?', whereArgs: [_originalBarcode]);
          await txn.update(
            'warehouse_stock',
            {'item_barcode': barcode, 'item_name': name, 'updated_at': nowIso},
            where: 'TRIM(item_barcode) = ?',
            whereArgs: [_originalBarcode],
          );
          await txn.update(
            'item_serials',
            {'item_barcode': barcode, 'item_name': name},
            where: 'TRIM(item_barcode) = ?',
            whereArgs: [_originalBarcode],
          );
        }

        if (_isEdit && barcode == _originalBarcode) {
          await txn.update('items', payload, where: 'barcode = ?', whereArgs: [_originalBarcode]);
        } else {
          await txn.insert('items', payload, conflictAlgorithm: ConflictAlgorithm.replace);
        }

        final stockAll = await txn.query(
          'warehouse_stock',
          where: 'TRIM(item_barcode) = ?',
          whereArgs: [barcode],
        );
        final currentWhRows = stockAll
            .where((r) => '${r['warehouse_name'] ?? ''}'.trim() == warehouse)
            .toList();

        if (!_isEdit || stockAll.length <= 1) {
          if (currentWhRows.isNotEmpty) {
            await txn.update(
              'warehouse_stock',
              {'item_name': name, 'qty': qty.toDouble(), 'updated_at': nowIso},
              where: 'id = ?',
              whereArgs: [currentWhRows.first['id']],
            );
          } else {
            await txn.insert('warehouse_stock', {
              'item_barcode': barcode,
              'item_name': name,
              'warehouse_name': warehouse,
              'qty': qty.toDouble(),
              'updated_at': nowIso,
            });
          }
        } else {
          final otherSum = stockAll
              .where((r) => '${r['warehouse_name'] ?? ''}'.trim() != warehouse)
              .fold<double>(0.0, (acc, r) => acc + _toDouble(r['qty']));
          final whQty = max(0.0, qty.toDouble() - otherSum);
          if (currentWhRows.isNotEmpty) {
            await txn.update(
              'warehouse_stock',
              {'item_name': name, 'qty': whQty, 'updated_at': nowIso},
              where: 'id = ?',
              whereArgs: [currentWhRows.first['id']],
            );
          } else {
            await txn.insert('warehouse_stock', {
              'item_barcode': barcode,
              'item_name': name,
              'warehouse_name': warehouse,
              'qty': whQty,
              'updated_at': nowIso,
            });
          }
        }

        if (serial.isNotEmpty) {
          await txn.insert(
            'item_serials',
            {
              'item_barcode': barcode,
              'item_name': name,
              'serial_no': serial.toUpperCase(),
              'warehouse_name': warehouse,
              'status': 'متاح',
              'note': 'مسجل من شاشة إضافة المنتجات',
              'created_at': nowIso,
            },
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
        }
      });

      if (!mounted) return;
      if (addAnother && !_isEdit) {
        _barcodeCtrl.clear();
        _nameCtrl.clear();
        _qtyCtrl.text = '0';
        _costCtrl.text = '0';
        _priceCtrl.text = '0';
        _serialCtrl.clear();
        _expiryCtrl.clear();
        _showMsg('تم حفظ المنتج بنجاح — يمكنك إضافة منتج آخر.');
      } else {
        _showMsg(_isEdit ? 'تم تحديث بيانات المنتج بنجاح.' : 'تمت إضافة المنتج بنجاح.');
        Navigator.of(context).pop(true);
      }
    } catch (e) {
      _showMsg('تعذر الحفظ: $e');
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  void _showMsg(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Widget _pairFields(Widget first, Widget second) {
    return LayoutBuilder(
      builder: (_, c) {
        if (c.maxWidth >= 540) {
          return Row(
            children: [
              Expanded(child: first),
              const SizedBox(width: 12),
              Expanded(child: second),
            ],
          );
        }
        return Column(children: [first, const SizedBox(height: 12), second]);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final cardBg = isDark ? const Color(0xFF16202A) : Colors.white;
    final textPrimary = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final border = isDark ? Colors.white12 : const Color(0xFFE2E8F0);

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: bg,
        appBar: AppBar(
          title: Text(
            _isEdit ? 'تعديل المنتج' : 'إضافة منتج جديد',
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
          ),
          backgroundColor: isDark ? const Color(0xFF101922) : AppTheme.primaryTeal,
          foregroundColor: Colors.white,
        ),
        body: Form(
          key: _formKey,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 820),
                child: Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: cardBg,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text('البيانات الأساسية للمنتج',
                          style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.bold, color: textPrimary)),
                      const SizedBox(height: 12),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: _barcodeCtrl,
                              decoration: _inputDec('الباركود / كود الصنف *', Icons.qr_code_rounded),
                              validator: (v) => (v == null || v.trim().isEmpty)
                                  ? 'أدخل الباركود أو اضغط توليد تلقائي'
                                  : null,
                            ),
                          ),
                          const SizedBox(width: 8),
                          IconButton.filledTonal(
                            tooltip: 'توليد باركود تلقائي',
                            onPressed: _generateBarcode,
                            icon: const Icon(Icons.auto_fix_high_rounded),
                          ),
                          if (widget.onScanBarcode != null) ...[
                            const SizedBox(width: 6),
                            IconButton.filledTonal(
                              tooltip: 'مسح بالكاميرا',
                              onPressed: _scanIntoBarcode,
                              icon: const Icon(Icons.qr_code_scanner_rounded),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _nameCtrl,
                        decoration: _inputDec('اسم المنتج *', Icons.inventory_2_rounded),
                        validator: (v) => (v == null || v.trim().isEmpty)
                            ? 'اسم المنتج مطلوب'
                            : null,
                      ),
                      const SizedBox(height: 12),
                      _pairFields(
                        TextFormField(
                          controller: _categoryCtrl,
                          decoration: _inputDec('التصنيف', Icons.category_rounded),
                        ),
                        TextFormField(
                          controller: _unitCtrl,
                          decoration: _inputDec('الوحدة (حبة / كرتون)', Icons.straighten_rounded),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: _suggestedCategories.take(10).map((cat) {
                          return ChoiceChip(
                            label: Text(cat, style: const TextStyle(fontSize: 11.5)),
                            selected: _categoryCtrl.text.trim() == cat,
                            onSelected: (_) => setState(() => _categoryCtrl.text = cat),
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 16),
                      Text('الأسعار والمخزون',
                          style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.bold, color: textPrimary)),
                      const SizedBox(height: 12),
                      _pairFields(
                        TextFormField(
                          controller: _costCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: _inputDec('سعر التكلفة', Icons.shopping_cart_rounded),
                        ),
                        TextFormField(
                          controller: _priceCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: _inputDec('سعر البيع *', Icons.sell_rounded),
                          validator: (v) => _toDouble(v ?? '') < 0 ? 'أدخل سعراً صحيحاً' : null,
                        ),
                      ),
                      const SizedBox(height: 12),
                      _pairFields(
                        TextFormField(
                          controller: _qtyCtrl,
                          keyboardType: TextInputType.number,
                          decoration: _inputDec('الكمية الحالية', Icons.numbers_rounded),
                        ),
                        TextFormField(
                          controller: _minQtyCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: _inputDec('حد التنبيه بالنقص', Icons.notification_important_rounded),
                        ),
                      ),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<String>(
                        key: ValueKey('wh_$_selectedWarehouse'),
                        initialValue: _warehouses.contains(_selectedWarehouse)
                            ? _selectedWarehouse
                            : _warehouses.first,
                        decoration: _inputDec('المستودع', Icons.warehouse_rounded),
                        items: _warehouses
                            .map((w) => DropdownMenuItem(value: w, child: Text(w)))
                            .toList(),
                        onChanged: (v) {
                          if (v != null) setState(() => _selectedWarehouse = v);
                        },
                      ),
                      const SizedBox(height: 12),
                      _pairFields(
                        TextFormField(
                          controller: _expiryCtrl,
                          readOnly: true,
                          onTap: _pickExpiryDate,
                          decoration: _inputDec('تاريخ الانتهاء (اختياري)', Icons.event_rounded).copyWith(
                            suffixIcon: _expiryCtrl.text.isEmpty
                                ? null
                                : IconButton(
                                    onPressed: () => setState(() => _expiryCtrl.clear()),
                                    icon: const Icon(Icons.clear_rounded),
                                  ),
                          ),
                        ),
                        TextFormField(
                          controller: _serialCtrl,
                          decoration: _inputDec('سيريال / IMEI (اختياري)', Icons.confirmation_number_rounded),
                        ),
                      ),
                      const SizedBox(height: 20),
                      Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        alignment: WrapAlignment.end,
                        children: [
                          if (!_isEdit)
                            OutlinedButton.icon(
                              onPressed: _saving ? null : () => _save(addAnother: true),
                              icon: const Icon(Icons.playlist_add_rounded),
                              label: const Text('حفظ وإضافة منتج آخر'),
                            ),
                          ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppTheme.primaryTeal,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                            ),
                            onPressed: _saving ? null : () => _save(addAnother: false),
                            icon: _saving
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                  )
                                : const Icon(Icons.save_rounded),
                            label: Text(
                              _isEdit ? 'حفظ التعديلات' : 'حفظ المنتج',
                              style: const TextStyle(fontWeight: FontWeight.bold),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ============================================================
// 2) قائمة الأصناف والبحث والتنبيهات
// ============================================================

enum _ItemFilter { all, lowStock, expiring, alerts }

class _ItemsCatalogScreen extends StatefulWidget {
  final _ItemFilter initialFilter;
  final String? categoryFilter;
  final Future<String?> Function(BuildContext context)? onScanBarcode;

  const _ItemsCatalogScreen({
    this.initialFilter = _ItemFilter.all,
    this.categoryFilter,
    this.onScanBarcode,
  });

  @override
  State<_ItemsCatalogScreen> createState() => _ItemsCatalogScreenState();
}

class _ItemsCatalogScreenState extends State<_ItemsCatalogScreen> {
  final _searchCtrl = TextEditingController();
  bool _loading = true;
  _DbRowList _allItems = [];
  late _ItemFilter _filter;

  @override
  void initState() {
    super.initState();
    _filter = widget.initialFilter;
    _loadItems();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadItems() async {
    if (mounted) setState(() => _loading = true);
    try {
      final db = await DbHelper.instance.database;
      final rows = await db.query('items', orderBy: 'name ASC');
      if (mounted) {
        setState(() {
          _allItems = rows;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  bool _isLowStock(_DbRow r) => _toDouble(r['qty']) <= _toDouble(r['min_qty'], fallback: 15);

  int? _daysToExpiry(_DbRow r) {
    final dt = _parseDate('${r['expiry_date'] ?? ''}'.trim());
    if (dt == null) return null;
    final now = DateTime.now();
    return dt.difference(DateTime(now.year, now.month, now.day)).inDays;
  }

  _DbRowList get _filteredItems {
    final q = _searchCtrl.text.trim().toLowerCase();
    final catOnly = widget.categoryFilter?.trim();
    return _allItems.where((r) {
      final cat = '${r['category'] ?? 'عام'}'.trim();
      if (catOnly != null && catOnly.isNotEmpty && cat != catOnly) return false;
      if (_filter == _ItemFilter.lowStock && !_isLowStock(r)) return false;
      if (_filter == _ItemFilter.expiring) {
        final d = _daysToExpiry(r);
        if (d == null || d > 30) return false;
      }
      if (_filter == _ItemFilter.alerts) {
        final d = _daysToExpiry(r);
        if (!_isLowStock(r) && !(d != null && d <= 30)) return false;
      }
      if (q.isEmpty) return true;
      final hay = '${r['name'] ?? ''} ${r['barcode'] ?? ''} $cat ${r['serial_number'] ?? ''} ${r['warehouse'] ?? ''}'
          .toLowerCase();
      return hay.contains(q);
    }).toList();
  }

  Future<void> _deleteItem(_DbRow item) async {
    final barcode = '${item['barcode'] ?? ''}'.trim();
    final name = '${item['name'] ?? ''}'.trim();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('تأكيد حذف الصنف'),
          content: Text('هل تريد حذف "$name" ($barcode) نهائياً؟'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: AppTheme.dangerRed, foregroundColor: Colors.white),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('حذف'),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    final db = await DbHelper.instance.database;
    await db.transaction((txn) async {
      await txn.delete('items', where: 'barcode = ?', whereArgs: [barcode]);
      await txn.delete('warehouse_stock', where: 'TRIM(item_barcode) = ?', whereArgs: [barcode]);
    });
    await _loadItems();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final cardBg = isDark ? const Color(0xFF16202A) : Colors.white;
    final textPrimary = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final textSub = isDark ? Colors.white60 : Colors.black54;
    final border = isDark ? Colors.white12 : const Color(0xFFE2E8F0);
    final items = _filteredItems;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: bg,
        appBar: AppBar(
          title: Text(
            widget.categoryFilter != null ? 'أصناف: ${widget.categoryFilter}' : 'قائمة الأصناف والبحث',
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
          ),
          backgroundColor: isDark ? const Color(0xFF101922) : AppTheme.primaryTeal,
          foregroundColor: Colors.white,
          actions: [
            IconButton(
              tooltip: 'إضافة منتج جديد',
              onPressed: () async {
                await Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => _AddOrEditItemScreen(
                      initialCategory: widget.categoryFilter,
                      onScanBarcode: widget.onScanBarcode,
                    ),
                  ),
                );
                await _loadItems();
              },
              icon: const Icon(Icons.add_box_rounded),
            ),
          ],
        ),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _searchCtrl,
                      onChanged: (_) => setState(() {}),
                      decoration: _inputDec('ابحث بالاسم، الباركود، التصنيف، أو السيريال...', Icons.search_rounded)
                          .copyWith(
                        suffixIcon: _searchCtrl.text.isEmpty
                            ? null
                            : IconButton(
                                onPressed: () {
                                  _searchCtrl.clear();
                                  setState(() {});
                                },
                                icon: const Icon(Icons.clear_rounded),
                              ),
                      ),
                    ),
                  ),
                  if (widget.onScanBarcode != null) ...[
                    const SizedBox(width: 8),
                    IconButton.filledTonal(
                      tooltip: 'مسح باركود للبحث',
                      onPressed: () async {
                        final code = await widget.onScanBarcode!(context);
                        if (code != null && code.trim().isNotEmpty && mounted) {
                          setState(() => _searchCtrl.text = code.trim());
                        }
                      },
                      icon: const Icon(Icons.qr_code_scanner_rounded),
                    ),
                  ],
                ],
              ),
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  _chip('الكل', _ItemFilter.all),
                  const SizedBox(width: 8),
                  _chip('كل التنبيهات', _ItemFilter.alerts),
                  const SizedBox(width: 8),
                  _chip('نواقص المخزون', _ItemFilter.lowStock),
                  const SizedBox(width: 8),
                  _chip('صلاحية قريبة/منتهية', _ItemFilter.expiring),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator(color: AppTheme.primaryTeal))
                  : items.isEmpty
                      ? Center(child: Text('لا توجد أصناف مطابقة للبحث الحالي.', style: TextStyle(color: textSub)))
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                          itemCount: items.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 8),
                          itemBuilder: (_, idx) {
                            final r = items[idx];
                            final low = _isLowStock(r);
                            final days = _daysToExpiry(r);
                            final expired = days != null && days < 0;
                            final soon = days != null && days >= 0 && days <= 30;
                            final qty = _toInt(r['qty']);

                            return Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: cardBg,
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: expired || low
                                      ? AppTheme.dangerRed.withValues(alpha: 0.45)
                                      : border,
                                ),
                              ),
                              child: Row(
                                children: [
                                  CircleAvatar(
                                    backgroundColor:
                                        (low ? AppTheme.dangerRed : AppTheme.primaryTeal)
                                            .withValues(alpha: 0.14),
                                    child: Icon(
                                      low ? Icons.warning_rounded : Icons.inventory_2_rounded,
                                      color: low ? AppTheme.dangerRed : AppTheme.primaryTeal,
                                      size: 20,
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text('${r['name'] ?? ''}',
                                            style: TextStyle(
                                                fontWeight: FontWeight.bold,
                                                fontSize: 14,
                                                color: textPrimary)),
                                        const SizedBox(height: 3),
                                        Text(
                                          'باركود: ${r['barcode'] ?? ''} • ${r['category'] ?? 'عام'} • ${r['warehouse'] ?? 'المستودع الرئيسي'}',
                                          style: TextStyle(fontSize: 11.5, color: textSub),
                                        ),
                                        const SizedBox(height: 4),
                                        Wrap(
                                          spacing: 6,
                                          runSpacing: 4,
                                          children: [
                                            _tag('الكمية: $qty ${r['unit'] ?? 'حبة'}',
                                                low ? AppTheme.dangerRed : AppTheme.primaryTeal),
                                            _tag('البيع: ${_fmtMoney(_toDouble(r['price']))}',
                                                const Color(0xFF0284C7)),
                                            if (expired)
                                              _tag('منتهي الصلاحية', AppTheme.dangerRed)
                                            else if (soon)
                                              _tag('ينتهي خلال $days يوم', const Color(0xFFD97706)),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                  Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      IconButton(
                                        tooltip: 'تعديل الصنف',
                                        onPressed: () async {
                                          await Navigator.of(context).push(
                                            MaterialPageRoute(
                                              builder: (_) => _AddOrEditItemScreen(
                                                existingItem: r,
                                                onScanBarcode: widget.onScanBarcode,
                                              ),
                                            ),
                                          );
                                          await _loadItems();
                                        },
                                        icon: const Icon(Icons.edit_rounded, size: 20),
                                      ),
                                      IconButton(
                                        tooltip: 'حذف الصنف',
                                        onPressed: () => _deleteItem(r),
                                        icon: const Icon(Icons.delete_outline_rounded,
                                            color: AppTheme.dangerRed, size: 20),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _chip(String label, _ItemFilter f) => ChoiceChip(
        label: Text(label, style: const TextStyle(fontSize: 12)),
        selected: _filter == f,
        onSelected: (_) => setState(() => _filter = f),
      );
}

// ============================================================
// 3) التصنيفات والوحدات
// ============================================================

class _CategoriesScreen extends StatefulWidget {
  final Future<String?> Function(BuildContext context)? onScanBarcode;
  const _CategoriesScreen({this.onScanBarcode});

  @override
  State<_CategoriesScreen> createState() => _CategoriesScreenState();
}

class _CategoriesScreenState extends State<_CategoriesScreen> {
  bool _loading = true;
  _DbRowList _stats = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final db = await DbHelper.instance.database;
    final rows = await db.rawQuery('''
      SELECT
        COALESCE(NULLIF(TRIM(category), ''), 'عام') AS cat,
        COUNT(*) AS item_count,
        COALESCE(SUM(qty), 0) AS qty_sum
      FROM items
      GROUP BY COALESCE(NULLIF(TRIM(category), ''), 'عام')
      ORDER BY item_count DESC, cat ASC
    ''');
    if (mounted) {
      setState(() {
        _stats = rows;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final cardBg = isDark ? const Color(0xFF16202A) : Colors.white;
    final textPrimary = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final textSub = isDark ? Colors.white60 : Colors.black54;
    final border = isDark ? Colors.white12 : const Color(0xFFE2E8F0);

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: bg,
        appBar: AppBar(
          title: const Text('التصنيفات والوحدات',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
          backgroundColor: isDark ? const Color(0xFF101922) : AppTheme.primaryTeal,
          foregroundColor: Colors.white,
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator(color: AppTheme.primaryTeal))
            : _stats.isEmpty
                ? Center(child: Text('لا توجد تصنيفات بعد — أضف أول منتج.', style: TextStyle(color: textSub)))
                : ListView.separated(
                    padding: const EdgeInsets.all(16),
                    itemCount: _stats.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (_, idx) {
                      final row = _stats[idx];
                      final cat = '${row['cat'] ?? 'عام'}';
                      return ListTile(
                        tileColor: cardBg,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                          side: BorderSide(color: border),
                        ),
                        leading: CircleAvatar(
                          backgroundColor: const Color(0xFF7C3AED).withValues(alpha: 0.14),
                          child: const Icon(Icons.category_rounded, color: Color(0xFF7C3AED)),
                        ),
                        title: Text(cat, style: TextStyle(fontWeight: FontWeight.bold, color: textPrimary)),
                        subtitle: Text(
                          'عدد الأصناف: ${_toInt(row['item_count'])} • إجمالي الكمية: ${_fmtNum(_toDouble(row['qty_sum']))}',
                          style: TextStyle(fontSize: 12, color: textSub),
                        ),
                        trailing: const Icon(Icons.arrow_back_ios_new_rounded, size: 15),
                        onTap: () async {
                          await Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => _ItemsCatalogScreen(
                                categoryFilter: cat,
                                onScanBarcode: widget.onScanBarcode,
                              ),
                            ),
                          );
                          await _load();
                        },
                      );
                    },
                  ),
      ),
    );
  }
}

// ============================================================
// 4) المستودعات وأرصدتها
// ============================================================

class _WarehousesScreen extends StatefulWidget {
  const _WarehousesScreen();

  @override
  State<_WarehousesScreen> createState() => _WarehousesScreenState();
}

class _WarehousesScreenState extends State<_WarehousesScreen> {
  bool _loading = true;
  _DbRowList _warehouses = [];
  _DbRowList _stockRows = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final db = await DbHelper.instance.database;
    final whs = await db.query('warehouses', orderBy: 'name ASC');
    final stk = await db.query('warehouse_stock', orderBy: 'warehouse_name ASC, item_name ASC');
    if (mounted) {
      setState(() {
        _warehouses = whs;
        _stockRows = stk;
        _loading = false;
      });
    }
  }

  Future<void> _addOrEditWarehouse({_DbRow? existing}) async {
    final nameCtrl = TextEditingController(text: '${existing?['name'] ?? ''}');
    final locCtrl = TextEditingController(text: '${existing?['location'] ?? ''}');
    final mgrCtrl = TextEditingController(text: '${existing?['manager'] ?? ''}');
    final phoneCtrl = TextEditingController(text: '${existing?['phone'] ?? ''}');
    final notesCtrl = TextEditingController(text: '${existing?['notes'] ?? ''}');

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text(existing == null ? 'إضافة مستودع' : 'تعديل المستودع'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: nameCtrl, decoration: _inputDec('اسم المستودع *', Icons.warehouse_rounded)),
                const SizedBox(height: 10),
                TextField(controller: locCtrl, decoration: _inputDec('الموقع / الفرع', Icons.location_on_rounded)),
                const SizedBox(height: 10),
                TextField(controller: mgrCtrl, decoration: _inputDec('أمين المستودع', Icons.person_rounded)),
                const SizedBox(height: 10),
                TextField(controller: phoneCtrl, decoration: _inputDec('رقم الهاتف', Icons.phone_rounded)),
                const SizedBox(height: 10),
                TextField(controller: notesCtrl, decoration: _inputDec('ملاحظات', Icons.notes_rounded)),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.white),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('حفظ'),
            ),
          ],
        ),
      ),
    );

    final newName = nameCtrl.text.trim();
    if (saved == true && newName.isNotEmpty) {
      final db = await DbHelper.instance.database;
      final oldName = '${existing?['name'] ?? ''}'.trim();
      final _DbRow data = {
        'name': newName,
        'location': locCtrl.text.trim(),
        'manager': mgrCtrl.text.trim(),
        'phone': phoneCtrl.text.trim(),
        'notes': notesCtrl.text.trim(),
        'created_at': '${existing?['created_at'] ?? DateTime.now().toIso8601String()}',
      };

      await db.transaction((txn) async {
        if (existing == null) {
          await txn.insert('warehouses', data, conflictAlgorithm: ConflictAlgorithm.ignore);
        } else {
          await txn.update('warehouses', data, where: 'id = ?', whereArgs: [existing['id']]);
          if (oldName.isNotEmpty && oldName != newName) {
            await txn.update('items', {'warehouse': newName}, where: 'TRIM(warehouse) = ?', whereArgs: [oldName]);
            await txn.update('warehouse_stock', {'warehouse_name': newName}, where: 'TRIM(warehouse_name) = ?', whereArgs: [oldName]);
            await txn.update('item_serials', {'warehouse_name': newName}, where: 'TRIM(warehouse_name) = ?', whereArgs: [oldName]);
            await txn.update('stock_adjustments', {'warehouse_name': newName}, where: 'TRIM(warehouse_name) = ?', whereArgs: [oldName]);
            await txn.update('stock_transfers', {'from_warehouse': newName}, where: 'TRIM(from_warehouse) = ?', whereArgs: [oldName]);
            await txn.update('stock_transfers', {'to_warehouse': newName}, where: 'TRIM(to_warehouse) = ?', whereArgs: [oldName]);
          }
        }
      });
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final cardBg = isDark ? const Color(0xFF16202A) : Colors.white;
    final textPrimary = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final textSub = isDark ? Colors.white60 : Colors.black54;
    final border = isDark ? Colors.white12 : const Color(0xFFE2E8F0);

    return DefaultTabController(
      length: 2,
      child: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          backgroundColor: bg,
          appBar: AppBar(
            title: const Text('المستودعات وأرصدتها',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            backgroundColor: isDark ? const Color(0xFF101922) : AppTheme.primaryTeal,
            foregroundColor: Colors.white,
            bottom: const TabBar(
              indicatorColor: Colors.white,
              labelColor: Colors.white,
              unselectedLabelColor: Colors.white70,
              tabs: [
                Tab(text: 'قائمة المستودعات'),
                Tab(text: 'أرصدة الأصناف'),
              ],
            ),
          ),
          floatingActionButton: FloatingActionButton.extended(
            backgroundColor: AppTheme.primaryTeal,
            foregroundColor: Colors.white,
            onPressed: () => _addOrEditWarehouse(),
            icon: const Icon(Icons.add_rounded),
            label: const Text('إضافة مستودع'),
          ),
          body: _loading
              ? const Center(child: CircularProgressIndicator(color: AppTheme.primaryTeal))
              : TabBarView(
                  children: [
                    _warehouses.isEmpty
                        ? Center(child: Text('لا توجد مستودعات مسجلة بعد.', style: TextStyle(color: textSub)))
                        : ListView.separated(
                            padding: const EdgeInsets.fromLTRB(16, 16, 16, 86),
                            itemCount: _warehouses.length,
                            separatorBuilder: (_, __) => const SizedBox(height: 8),
                            itemBuilder: (_, idx) {
                              final w = _warehouses[idx];
                              final name = '${w['name'] ?? ''}';
                              final sum = _stockRows
                                  .where((s) => '${s['warehouse_name']}' == name)
                                  .fold<double>(0.0, (acc, s) => acc + _toDouble(s['qty']));
                              return ListTile(
                                tileColor: cardBg,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                  side: BorderSide(color: border),
                                ),
                                leading: const Icon(Icons.warehouse_rounded, color: AppTheme.primaryTeal),
                                title: Text(name, style: TextStyle(fontWeight: FontWeight.bold, color: textPrimary)),
                                subtitle: Text(
                                  'الموقع: ${w['location'] ?? '-'} • الأمين: ${w['manager'] ?? '-'} • الإجمالي: ${_fmtNum(sum)}',
                                  style: TextStyle(fontSize: 12, color: textSub),
                                ),
                                trailing: IconButton(
                                  onPressed: () => _addOrEditWarehouse(existing: w),
                                  icon: const Icon(Icons.edit_rounded),
                                ),
                              );
                            },
                          ),
                    _stockRows.isEmpty
                        ? Center(child: Text('لا توجد أرصدة مستودعات بعد.', style: TextStyle(color: textSub)))
                        : ListView.separated(
                            padding: const EdgeInsets.fromLTRB(16, 16, 16, 86),
                            itemCount: _stockRows.length,
                            separatorBuilder: (_, __) => const SizedBox(height: 8),
                            itemBuilder: (_, idx) {
                              final s = _stockRows[idx];
                              return ListTile(
                                tileColor: cardBg,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                  side: BorderSide(color: border),
                                ),
                                title: Text('${s['item_name'] ?? ''}',
                                    style: TextStyle(fontWeight: FontWeight.bold, color: textPrimary)),
                                subtitle: Text(
                                  'المستودع: ${s['warehouse_name'] ?? ''} • باركود: ${s['item_barcode'] ?? '-'}',
                                  style: TextStyle(fontSize: 12, color: textSub),
                                ),
                                trailing: _tag(_fmtNum(_toDouble(s['qty'])), AppTheme.primaryTeal),
                              );
                            },
                          ),
                  ],
                ),
        ),
      ),
    );
  }
}

// ============================================================
// 5) التسويات المخزنية
// ============================================================

class _StockAdjustmentsScreen extends StatefulWidget {
  const _StockAdjustmentsScreen();

  @override
  State<_StockAdjustmentsScreen> createState() => _StockAdjustmentsScreenState();
}

class _StockAdjustmentsScreenState extends State<_StockAdjustmentsScreen> {
  bool _loading = true;
  _DbRowList _items = [];
  _StrList _warehouses = ['المستودع الرئيسي'];
  _DbRowList _logs = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final db = await DbHelper.instance.database;
    final items = await db.query('items', orderBy: 'name ASC');
    final whRows = await db.query('warehouses', columns: ['name'], orderBy: 'name ASC');
    final logs = await db.query('stock_adjustments', orderBy: 'id DESC', limit: 100);
    final _StrSet whSet = {'المستودع الرئيسي'};
    for (final r in whRows) {
      final n = '${r['name'] ?? ''}'.trim();
      if (n.isNotEmpty) whSet.add(n);
    }
    if (mounted) {
      setState(() {
        _items = items;
        _warehouses = whSet.toList();
        _logs = logs;
        _loading = false;
      });
    }
  }

  Future<void> _createAdjustment() async {
    if (_items.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('أضف صنفاً أولاً قبل عمل تسوية مخزنية.')),
      );
      return;
    }

    _DbRow selectedItem = _items.first;
    String selectedWh = _warehouses.first;
    String adjType = 'زيادة';
    final qtyCtrl = TextEditingController(text: '1');
    final reasonCtrl = TextEditingController();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text('تسوية مخزنية جديدة'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<String>(
                    initialValue: '${selectedItem['barcode']}',
                    isExpanded: true,
                    decoration: _inputDec('الصنف', Icons.inventory_2_rounded),
                    items: _items
                        .map((it) => DropdownMenuItem(
                              value: '${it['barcode']}',
                              child: Text('${it['name']} (الحالي: ${_toInt(it['qty'])})',
                                  overflow: TextOverflow.ellipsis),
                            ))
                        .toList(),
                    onChanged: (bc) {
                      if (bc != null) {
                        setDlg(() => selectedItem = _items.firstWhere((e) => '${e['barcode']}' == bc));
                      }
                    },
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: selectedWh,
                    decoration: _inputDec('المستودع', Icons.warehouse_rounded),
                    items: _warehouses.map((w) => DropdownMenuItem(value: w, child: Text(w))).toList(),
                    onChanged: (v) {
                      if (v != null) setDlg(() => selectedWh = v);
                    },
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: adjType,
                    decoration: _inputDec('نوع التسوية', Icons.tune_rounded),
                    items: const [
                      DropdownMenuItem(value: 'زيادة', child: Text('زيادة (+)')),
                      DropdownMenuItem(value: 'عجز', child: Text('عجز (-)')),
                      DropdownMenuItem(value: 'جرد فعلي', child: Text('ضبط رصيد فعلي (=)')),
                    ],
                    onChanged: (v) {
                      if (v != null) setDlg(() => adjType = v);
                    },
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: qtyCtrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: _inputDec('الكمية', Icons.numbers_rounded),
                  ),
                  const SizedBox(height: 10),
                  TextField(controller: reasonCtrl, decoration: _inputDec('السبب / البيان', Icons.notes_rounded)),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.white),
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('اعتماد التسوية'),
              ),
            ],
          ),
        ),
      ),
    );

    if (ok != true) return;
    final db = await DbHelper.instance.database;
    final bc = '${selectedItem['barcode'] ?? ''}'.trim();
    final name = '${selectedItem['name'] ?? ''}'.trim();
    final inputVal = _toDouble(qtyCtrl.text.trim());
    final nowIso = DateTime.now().toIso8601String();
    final refNo = 'ADJ-${DateTime.now().millisecondsSinceEpoch % 1000000}';

    await db.transaction((txn) async {
      final stkRows = await txn.query(
        'warehouse_stock',
        where: 'TRIM(item_barcode) = ? AND TRIM(warehouse_name) = ?',
        whereArgs: [bc, selectedWh],
        limit: 1,
      );
      final oldWhQty = stkRows.isNotEmpty
          ? _toDouble(stkRows.first['qty'])
          : _toDouble(selectedItem['qty']);

      double newQty;
      double changeQty;
      if (adjType == 'زيادة') {
        changeQty = inputVal.abs();
        newQty = oldWhQty + changeQty;
      } else if (adjType == 'عجز') {
        changeQty = -inputVal.abs();
        newQty = max(0.0, oldWhQty + changeQty);
      } else {
        newQty = max(0.0, inputVal);
        changeQty = newQty - oldWhQty;
      }

      if (stkRows.isNotEmpty) {
        await txn.update('warehouse_stock', {'qty': newQty, 'updated_at': nowIso},
            where: 'id = ?', whereArgs: [stkRows.first['id']]);
      } else {
        await txn.insert('warehouse_stock', {
          'item_barcode': bc,
          'item_name': name,
          'warehouse_name': selectedWh,
          'qty': newQty,
          'updated_at': nowIso,
        });
      }

      final sumRows = await txn.rawQuery(
        'SELECT COALESCE(SUM(qty), 0) AS total FROM warehouse_stock WHERE TRIM(item_barcode) = ?',
        [bc],
      );
      final totalItemQty = _toInt(sumRows.isEmpty ? newQty : sumRows.first['total']);
      await txn.update('items', {'qty': totalItemQty}, where: 'barcode = ?', whereArgs: [bc]);

      await txn.insert('stock_adjustments', {
        'ref_no': refNo,
        'item_name': name,
        'warehouse_name': selectedWh,
        'adj_type': adjType,
        'old_qty': oldWhQty,
        'change_qty': changeQty,
        'new_qty': newQty,
        'reason': reasonCtrl.text.trim(),
        'date': nowIso,
      });
    });

    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final cardBg = isDark ? const Color(0xFF16202A) : Colors.white;
    final textPrimary = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final textSub = isDark ? Colors.white60 : Colors.black54;
    final border = isDark ? Colors.white12 : const Color(0xFFE2E8F0);

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: bg,
        appBar: AppBar(
          title: const Text('التسويات المخزنية',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
          backgroundColor: isDark ? const Color(0xFF101922) : AppTheme.primaryTeal,
          foregroundColor: Colors.white,
        ),
        floatingActionButton: FloatingActionButton.extended(
          backgroundColor: AppTheme.primaryTeal,
          foregroundColor: Colors.white,
          onPressed: _createAdjustment,
          icon: const Icon(Icons.add_rounded),
          label: const Text('تسوية جديدة'),
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator(color: AppTheme.primaryTeal))
            : _logs.isEmpty
                ? Center(child: Text('لا توجد تسويات مخزنية مسجلة بعد.', style: TextStyle(color: textSub)))
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 86),
                    itemCount: _logs.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (_, idx) {
                      final r = _logs[idx];
                      final chg = _toDouble(r['change_qty']);
                      final color = chg >= 0 ? const Color(0xFF16A34A) : AppTheme.dangerRed;
                      return ListTile(
                        tileColor: cardBg,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                          side: BorderSide(color: border),
                        ),
                        leading: Icon(
                          chg >= 0 ? Icons.trending_up_rounded : Icons.trending_down_rounded,
                          color: color,
                        ),
                        title: Text('${r['item_name'] ?? ''} (${r['adj_type'] ?? ''})',
                            style: TextStyle(fontWeight: FontWeight.bold, color: textPrimary)),
                        subtitle: Text(
                          'مرجع: ${r['ref_no'] ?? ''} • ${r['warehouse_name'] ?? ''} • من ${_fmtNum(_toDouble(r['old_qty']))} إلى ${_fmtNum(_toDouble(r['new_qty']))}',
                          style: TextStyle(fontSize: 12, color: textSub),
                        ),
                        trailing: _tag(chg >= 0 ? '+${_fmtNum(chg)}' : _fmtNum(chg), color),
                      );
                    },
                  ),
      ),
    );
  }
}

// ============================================================
// 6) التحويلات بين المستودعات
// ============================================================

class _StockTransfersScreen extends StatefulWidget {
  const _StockTransfersScreen();

  @override
  State<_StockTransfersScreen> createState() => _StockTransfersScreenState();
}

class _StockTransfersScreenState extends State<_StockTransfersScreen> {
  bool _loading = true;
  _DbRowList _items = [];
  _StrList _warehouses = ['المستودع الرئيسي'];
  _DbRowList _logs = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final db = await DbHelper.instance.database;
    final items = await db.query('items', orderBy: 'name ASC');
    final whRows = await db.query('warehouses', columns: ['name'], orderBy: 'name ASC');
    final logs = await db.query('stock_transfers', orderBy: 'id DESC', limit: 100);
    final _StrSet whSet = {'المستودع الرئيسي'};
    for (final r in whRows) {
      final n = '${r['name'] ?? ''}'.trim();
      if (n.isNotEmpty) whSet.add(n);
    }
    if (mounted) {
      setState(() {
        _items = items;
        _warehouses = whSet.toList();
        _logs = logs;
        _loading = false;
      });
    }
  }

  Future<void> _createTransfer() async {
    if (_items.isEmpty || _warehouses.length < 2) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('يلزم وجود صنف واحد ومستودعين على الأقل لتنفيذ التحويل.')),
      );
      return;
    }

    _DbRow selectedItem = _items.first;
    String fromWh = _warehouses.first;
    String toWh = _warehouses[1];
    final qtyCtrl = TextEditingController(text: '1');
    final noteCtrl = TextEditingController();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text('تحويل مخزني جديد'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<String>(
                    initialValue: '${selectedItem['barcode']}',
                    isExpanded: true,
                    decoration: _inputDec('الصنف', Icons.inventory_2_rounded),
                    items: _items
                        .map((it) => DropdownMenuItem(
                              value: '${it['barcode']}',
                              child: Text('${it['name']}', overflow: TextOverflow.ellipsis),
                            ))
                        .toList(),
                    onChanged: (bc) {
                      if (bc != null) {
                        setDlg(() => selectedItem = _items.firstWhere((e) => '${e['barcode']}' == bc));
                      }
                    },
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: fromWh,
                    decoration: _inputDec('من مستودع', Icons.outbox_rounded),
                    items: _warehouses.map((w) => DropdownMenuItem(value: w, child: Text(w))).toList(),
                    onChanged: (v) {
                      if (v != null) setDlg(() => fromWh = v);
                    },
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: toWh,
                    decoration: _inputDec('إلى مستودع', Icons.move_to_inbox_rounded),
                    items: _warehouses.map((w) => DropdownMenuItem(value: w, child: Text(w))).toList(),
                    onChanged: (v) {
                      if (v != null) setDlg(() => toWh = v);
                    },
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: qtyCtrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: _inputDec('الكمية المحولة', Icons.numbers_rounded),
                  ),
                  const SizedBox(height: 10),
                  TextField(controller: noteCtrl, decoration: _inputDec('ملاحظات', Icons.notes_rounded)),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.white),
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('تنفيذ التحويل'),
              ),
            ],
          ),
        ),
      ),
    );

    if (ok != true) return;
    if (fromWh == toWh) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('اختر مستودعين مختلفين لإتمام التحويل.')),
      );
      return;
    }

    final qty = _toDouble(qtyCtrl.text.trim());
    if (qty <= 0) return;

    final db = await DbHelper.instance.database;
    final bc = '${selectedItem['barcode'] ?? ''}'.trim();
    final name = '${selectedItem['name'] ?? ''}'.trim();
    final nowIso = DateTime.now().toIso8601String();
    final refNo = 'TRF-${DateTime.now().millisecondsSinceEpoch % 1000000}';

    await db.transaction((txn) async {
      final srcRows = await txn.query('warehouse_stock',
          where: 'TRIM(item_barcode) = ? AND TRIM(warehouse_name) = ?',
          whereArgs: [bc, fromWh],
          limit: 1);
      final dstRows = await txn.query('warehouse_stock',
          where: 'TRIM(item_barcode) = ? AND TRIM(warehouse_name) = ?',
          whereArgs: [bc, toWh],
          limit: 1);

      final srcQty = srcRows.isNotEmpty ? _toDouble(srcRows.first['qty']) : _toDouble(selectedItem['qty']);
      final newSrcQty = max(0.0, srcQty - qty);
      final dstQty = dstRows.isNotEmpty ? _toDouble(dstRows.first['qty']) : 0.0;
      final newDstQty = dstQty + qty;

      if (srcRows.isNotEmpty) {
        await txn.update('warehouse_stock', {'qty': newSrcQty, 'updated_at': nowIso},
            where: 'id = ?', whereArgs: [srcRows.first['id']]);
      } else {
        await txn.insert('warehouse_stock', {
          'item_barcode': bc,
          'item_name': name,
          'warehouse_name': fromWh,
          'qty': newSrcQty,
          'updated_at': nowIso,
        });
      }

      if (dstRows.isNotEmpty) {
        await txn.update('warehouse_stock', {'qty': newDstQty, 'updated_at': nowIso},
            where: 'id = ?', whereArgs: [dstRows.first['id']]);
      } else {
        await txn.insert('warehouse_stock', {
          'item_barcode': bc,
          'item_name': name,
          'warehouse_name': toWh,
          'qty': newDstQty,
          'updated_at': nowIso,
        });
      }

      await txn.insert('stock_transfers', {
        'ref_no': refNo,
        'item_name': name,
        'from_warehouse': fromWh,
        'to_warehouse': toWh,
        'qty': qty,
        'note': noteCtrl.text.trim(),
        'date': nowIso,
      });
    });

    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final cardBg = isDark ? const Color(0xFF16202A) : Colors.white;
    final textPrimary = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final textSub = isDark ? Colors.white60 : Colors.black54;
    final border = isDark ? Colors.white12 : const Color(0xFFE2E8F0);

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: bg,
        appBar: AppBar(
          title: const Text('التحويلات بين المستودعات',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
          backgroundColor: isDark ? const Color(0xFF101922) : AppTheme.primaryTeal,
          foregroundColor: Colors.white,
        ),
        floatingActionButton: FloatingActionButton.extended(
          backgroundColor: AppTheme.primaryTeal,
          foregroundColor: Colors.white,
          onPressed: _createTransfer,
          icon: const Icon(Icons.swap_horiz_rounded),
          label: const Text('تحويل جديد'),
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator(color: AppTheme.primaryTeal))
            : _logs.isEmpty
                ? Center(child: Text('لا توجد تحويلات مسجلة بعد.', style: TextStyle(color: textSub)))
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 86),
                    itemCount: _logs.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (_, idx) {
                      final r = _logs[idx];
                      return ListTile(
                        tileColor: cardBg,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                          side: BorderSide(color: border),
                        ),
                        leading: const Icon(Icons.swap_horiz_rounded, color: Color(0xFF2563EB)),
                        title: Text('${r['item_name'] ?? ''}',
                            style: TextStyle(fontWeight: FontWeight.bold, color: textPrimary)),
                        subtitle: Text(
                          'من ${r['from_warehouse'] ?? ''} ← إلى ${r['to_warehouse'] ?? ''} • مرجع: ${r['ref_no'] ?? ''}',
                          style: TextStyle(fontSize: 12, color: textSub),
                        ),
                        trailing: _tag(_fmtNum(_toDouble(r['qty'])), const Color(0xFF2563EB)),
                      );
                    },
                  ),
      ),
    );
  }
}

// ============================================================
// 7) الأرقام التسلسلية (IMEI / Serial)
// ============================================================

class _ItemSerialsScreen extends StatefulWidget {
  final Future<String?> Function(BuildContext context)? onScanBarcode;
  const _ItemSerialsScreen({this.onScanBarcode});

  @override
  State<_ItemSerialsScreen> createState() => _ItemSerialsScreenState();
}

class _ItemSerialsScreenState extends State<_ItemSerialsScreen> {
  final _searchCtrl = TextEditingController();
  bool _loading = true;
  _DbRowList _serials = [];
  _DbRowList _items = [];
  _StrList _warehouses = ['المستودع الرئيسي'];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final db = await DbHelper.instance.database;
    final serials = await db.query('item_serials', orderBy: 'id DESC', limit: 300);
    final items = await db.query('items', orderBy: 'name ASC');
    final whRows = await db.query('warehouses', columns: ['name'], orderBy: 'name ASC');
    final _StrSet whSet = {'المستودع الرئيسي'};
    for (final r in whRows) {
      final n = '${r['name'] ?? ''}'.trim();
      if (n.isNotEmpty) whSet.add(n);
    }
    if (mounted) {
      setState(() {
        _serials = serials;
        _items = items;
        _warehouses = whSet.toList();
        _loading = false;
      });
    }
  }

  Future<void> _addSerial() async {
    if (_items.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('أضف صنفاً أولاً قبل تسجيل السيريال.')),
      );
      return;
    }

    _DbRow selectedItem = _items.first;
    String wh = _warehouses.first;
    final snCtrl = TextEditingController();
    final noteCtrl = TextEditingController();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text('تسجيل سيريال / IMEI جديد'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<String>(
                    initialValue: '${selectedItem['barcode']}',
                    isExpanded: true,
                    decoration: _inputDec('الصنف', Icons.inventory_2_rounded),
                    items: _items
                        .map((it) => DropdownMenuItem(
                              value: '${it['barcode']}',
                              child: Text('${it['name']}', overflow: TextOverflow.ellipsis),
                            ))
                        .toList(),
                    onChanged: (bc) {
                      if (bc != null) {
                        setDlg(() => selectedItem = _items.firstWhere((e) => '${e['barcode']}' == bc));
                      }
                    },
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: snCtrl,
                    decoration: _inputDec('الرقم التسلسلي / IMEI *', Icons.qr_code_2_rounded),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: wh,
                    decoration: _inputDec('المستودع', Icons.warehouse_rounded),
                    items: _warehouses.map((w) => DropdownMenuItem(value: w, child: Text(w))).toList(),
                    onChanged: (v) {
                      if (v != null) setDlg(() => wh = v);
                    },
                  ),
                  const SizedBox(height: 10),
                  TextField(controller: noteCtrl, decoration: _inputDec('ملاحظة', Icons.notes_rounded)),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.white),
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('حفظ'),
              ),
            ],
          ),
        ),
      ),
    );

    if (ok == true && snCtrl.text.trim().isNotEmpty) {
      final db = await DbHelper.instance.database;
      await db.insert(
        'item_serials',
        {
          'item_barcode': '${selectedItem['barcode'] ?? ''}'.trim(),
          'item_name': '${selectedItem['name'] ?? ''}'.trim(),
          'serial_no': snCtrl.text.trim().toUpperCase(),
          'warehouse_name': wh,
          'status': 'متاح',
          'note': noteCtrl.text.trim(),
          'created_at': DateTime.now().toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
      await _load();
    }
  }

  Future<void> _updateStatus(_DbRow row, String status) async {
    final db = await DbHelper.instance.database;
    await db.update('item_serials', {'status': status}, where: 'id = ?', whereArgs: [row['id']]);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final cardBg = isDark ? const Color(0xFF16202A) : Colors.white;
    final textPrimary = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final textSub = isDark ? Colors.white60 : Colors.black54;
    final border = isDark ? Colors.white12 : const Color(0xFFE2E8F0);
    final q = _searchCtrl.text.trim().toLowerCase();
    final list = q.isEmpty
        ? _serials
        : _serials
            .where((s) => '${s['serial_no']} ${s['item_name']} ${s['item_barcode']} ${s['status']}'
                .toLowerCase()
                .contains(q))
            .toList();

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: bg,
        appBar: AppBar(
          title: const Text('الأرقام التسلسلية (IMEI / SN)',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
          backgroundColor: isDark ? const Color(0xFF101922) : AppTheme.primaryTeal,
          foregroundColor: Colors.white,
        ),
        floatingActionButton: FloatingActionButton.extended(
          backgroundColor: AppTheme.primaryTeal,
          foregroundColor: Colors.white,
          onPressed: _addSerial,
          icon: const Icon(Icons.add_rounded),
          label: const Text('تسجيل سيريال'),
        ),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _searchCtrl,
                      onChanged: (_) => setState(() {}),
                      decoration: _inputDec('ابحث برقم السيريال / IMEI أو الصنف...', Icons.search_rounded),
                    ),
                  ),
                  if (widget.onScanBarcode != null) ...[
                    const SizedBox(width: 8),
                    IconButton.filledTonal(
                      onPressed: () async {
                        final code = await widget.onScanBarcode!(context);
                        if (code != null && code.trim().isNotEmpty && mounted) {
                          setState(() => _searchCtrl.text = code.trim());
                        }
                      },
                      icon: const Icon(Icons.qr_code_scanner_rounded),
                    ),
                  ],
                ],
              ),
            ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator(color: AppTheme.primaryTeal))
                  : list.isEmpty
                      ? Center(child: Text('لا توجد أرقام تسلسلية مطابقة.', style: TextStyle(color: textSub)))
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 86),
                          itemCount: list.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 8),
                          itemBuilder: (_, idx) {
                            final r = list[idx];
                            final st = '${r['status'] ?? 'متاح'}';
                            final color = st == 'متاح'
                                ? const Color(0xFF16A34A)
                                : st == 'مباع'
                                    ? const Color(0xFF0284C7)
                                    : AppTheme.dangerRed;
                            return ListTile(
                              tileColor: cardBg,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                                side: BorderSide(color: border),
                              ),
                              leading: Icon(Icons.qr_code_2_rounded, color: color),
                              title: Text('${r['serial_no'] ?? ''}',
                                  style: TextStyle(fontWeight: FontWeight.bold, color: textPrimary)),
                              subtitle: Text('${r['item_name'] ?? ''} • ${r['warehouse_name'] ?? ''}',
                                  style: TextStyle(fontSize: 12, color: textSub)),
                              trailing: PopupMenuButton<String>(
                                onSelected: (v) => _updateStatus(r, v),
                                itemBuilder: (_) => const [
                                  PopupMenuItem(value: 'متاح', child: Text('متاح')),
                                  PopupMenuItem(value: 'مباع', child: Text('مباع')),
                                  PopupMenuItem(value: 'محجوز', child: Text('محجوز')),
                                  PopupMenuItem(value: 'تالف', child: Text('تالف')),
                                ],
                                child: _tag(st, color),
                              ),
                            );
                          },
                        ),
            ),
          ],
        ),
      ),
    );
  }
}

// ============================================================
// 8) ملصقات الباركود ومقاس الملصق المحلي
// ============================================================

class _BarcodeLabelsScreen extends StatefulWidget {
  final VoidCallback? onOpenBarcodePrinter;
  const _BarcodeLabelsScreen({this.onOpenBarcodePrinter});

  @override
  State<_BarcodeLabelsScreen> createState() => _BarcodeLabelsScreenState();
}

class _BarcodeLabelsScreenState extends State<_BarcodeLabelsScreen> {
  static const _presets = ['50x20', '50x30', '40x25', '40x20', '38x25', '80x50'];
  String _selectedPreset = '50x20';
  _DbRowList _items = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final db = await DbHelper.instance.database;
    try {
      final prefs = await db.query('label_print_prefs', where: 'id = 1', limit: 1);
      if (prefs.isNotEmpty) {
        final saved = '${prefs.first['preset_id'] ?? '50x20'}'.trim();
        if (_presets.contains(saved)) _selectedPreset = saved;
      }
    } catch (_) {}
    final items = await db.query('items', orderBy: 'name ASC');
    if (mounted) {
      setState(() {
        _items = items;
        _loading = false;
      });
    }
  }

  Future<void> _savePreset(String preset) async {
    setState(() => _selectedPreset = preset);
    try {
      final db = await DbHelper.instance.database;
      await db.insert(
        'label_print_prefs',
        {'id': 1, 'preset_id': preset},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final cardBg = isDark ? const Color(0xFF16202A) : Colors.white;
    final textPrimary = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final textSub = isDark ? Colors.white60 : Colors.black54;
    final border = isDark ? Colors.white12 : const Color(0xFFE2E8F0);

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: bg,
        appBar: AppBar(
          title: const Text('ملصقات الباركود',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
          backgroundColor: isDark ? const Color(0xFF101922) : AppTheme.primaryTeal,
          foregroundColor: Colors.white,
        ),
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: cardBg,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('مقاس الملصق المحلي لهذا الجهاز (مم):',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: textPrimary)),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: _presets
                          .map((p) => ChoiceChip(
                                label: Text(p),
                                selected: _selectedPreset == p,
                                onSelected: (_) => _savePreset(p),
                              ))
                          .toList(),
                    ),
                    if (widget.onOpenBarcodePrinter != null) ...[
                      const SizedBox(height: 12),
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.primaryTeal,
                          foregroundColor: Colors.white,
                        ),
                        onPressed: widget.onOpenBarcodePrinter,
                        icon: const Icon(Icons.print_rounded),
                        label: const Text('فتح شاشة الطباعة الحرارية'),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator(color: AppTheme.primaryTeal))
                    : ListView.separated(
                        itemCount: _items.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 8),
                        itemBuilder: (_, idx) {
                          final it = _items[idx];
                          final bc = '${it['barcode'] ?? ''}';
                          return ListTile(
                            tileColor: cardBg,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                              side: BorderSide(color: border),
                            ),
                            title: Text('${it['name'] ?? ''}',
                                style: TextStyle(fontWeight: FontWeight.bold, color: textPrimary)),
                            subtitle: Text(
                              'باركود: $bc • السعر: ${_fmtMoney(_toDouble(it['price']))} • المقاس: $_selectedPreset مم',
                              style: TextStyle(fontSize: 12, color: textSub),
                            ),
                            trailing: IconButton(
                              tooltip: 'نسخ الباركود',
                              onPressed: () {
                                Clipboard.setData(ClipboardData(text: bc));
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text('تم نسخ الباركود: $bc')),
                                );
                              },
                              icon: const Icon(Icons.copy_rounded),
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ============================================================
// أدوات مساعدة
// ============================================================

InputDecoration _inputDec(String label, IconData icon) => InputDecoration(
      labelText: label,
      prefixIcon: Icon(icon, size: 20),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      isDense: true,
    );

Widget _tag(String text, Color color) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        text,
        style: TextStyle(fontSize: 10.8, fontWeight: FontWeight.bold, color: color),
      ),
    );

double _toDouble(dynamic v, {double fallback = 0}) {
  if (v is num) return v.toDouble();
  return double.tryParse('${v ?? ''}'.replaceAll(',', '').trim()) ?? fallback;
}

int _toInt(dynamic v, {int fallback = 0}) {
  if (v is num) return v.toInt();
  final d = double.tryParse('${v ?? ''}'.replaceAll(',', '').trim());
  return d == null ? fallback : d.round();
}

String _fmtNum(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(2);

String _fmtMoney(double v) {
  final parts = _fmtNum(v).split('.');
  final whole = parts[0];
  final buf = StringBuffer();
  for (int i = 0; i < whole.length; i++) {
    final posFromEnd = whole.length - i;
    buf.write(whole[i]);
    if (posFromEnd > 1 && posFromEnd % 3 == 1) buf.write(',');
  }
  return parts.length > 1 ? '${buf.toString()}.${parts[1]}' : buf.toString();
}

DateTime? _parseDate(String raw) {
  if (raw.isEmpty) return null;
  final d = DateTime.tryParse(raw);
  return d == null ? null : DateTime(d.year, d.month, d.day);
}

String _fmtDate(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
