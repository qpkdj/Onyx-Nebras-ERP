import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:sqflite/sqflite.dart' show ConflictAlgorithm, DatabaseExecutor;
import '../theme/app_theme.dart';
import '../database/db_helper.dart';

typedef _JsonMap = Map<String, dynamic>;
typedef _SqlRow = Map<String, Object?>;
typedef _ColumnSet = Set<String>;

Color _tint(Color color, double opacity) {
  final alpha = (opacity * 255).round().clamp(0, 255);
  return color.withAlpha(alpha);
}

Object _numOrInt(double value) {
  if (value.isFinite && value == value.roundToDouble()) {
    return value.toInt();
  }
  return value;
}

MapEntry<String, Object>? _resolveItemWhereKey(
  _ColumnSet cols,
  _JsonMap item, {
  String nameCol = 'name',
  String codeCol = 'barcode',
}) {
  if (cols.contains('id') && item['id'] != null) {
    return MapEntry('id', item['id'] as Object);
  }
  if (codeCol.isNotEmpty && cols.contains(codeCol)) {
    final code = '${item[codeCol] ?? ''}'.trim();
    if (code.isNotEmpty) return MapEntry(codeCol, code);
  }
  if (cols.contains('barcode')) {
    final bc = '${item['barcode'] ?? ''}'.trim();
    if (bc.isNotEmpty) return MapEntry('barcode', bc);
  }
  if (nameCol.isNotEmpty && cols.contains(nameCol)) {
    final nm = '${item[nameCol] ?? ''}'.trim();
    if (nm.isNotEmpty) return MapEntry(nameCol, nm);
  }
  if (cols.contains('name')) {
    final nm = '${item['name'] ?? item['item_name'] ?? ''}'.trim();
    if (nm.isNotEmpty) return MapEntry('name', nm);
  }
  return null;
}

class InventoryScreen extends StatefulWidget {
  const InventoryScreen({super.key});

  @override
  State<InventoryScreen> createState() => _InventoryScreenState();
}

class _InventoryScreenState extends State<InventoryScreen> {
  final _searchCtrl = TextEditingController();

  static pw.Font? _pdfRegularFont;
  static pw.Font? _pdfBoldFont;
  static bool _pdfFontsChecked = false;
  static final RegExp _arabicRegex = RegExp(r'[\u0600-\u06FF]');
  static final RegExp _code128Regex = RegExp(r'^[\x20-\x7E]+$');

  int _activeTab = 0; // 0: الأصناف، 1: المستودعات، 2: التسويات، 3: التحويلات
  bool _loading = true;
  String _itemQuery = '';
  String _stockFilter = 'الكل';

  List<_JsonMap> _items = [];
  List<_JsonMap> _warehouses = [];
  List<_JsonMap> _adjustments = [];
  List<_JsonMap> _transfers = [];

  static const List<String> _stockFilters = [
    'الكل',
    'متوفر',
    'قريب النفاد',
    'نفد',
  ];

  @override
  void initState() {
    super.initState();
    _loadAll();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  static Future<void> _loadPdfFontsIfAvailable() async {
    if (_pdfFontsChecked) return;
    _pdfFontsChecked = true;

    try {
      final regData = await rootBundle.load('assets/fonts/Cairo-Regular.ttf');
      _pdfRegularFont = pw.Font.ttf(regData);
    } catch (_) {
      _pdfRegularFont = null;
    }

    try {
      final boldData = await rootBundle.load('assets/fonts/Cairo-Bold.ttf');
      _pdfBoldFont = pw.Font.ttf(boldData);
    } catch (_) {
      _pdfBoldFont = _pdfRegularFont;
    }
  }

  static pw.TextDirection _textDir(
    String text, {
    required bool hasArabicFont,
  }) {
    if (hasArabicFont && _arabicRegex.hasMatch(text)) {
      return pw.TextDirection.rtl;
    }
    return pw.TextDirection.ltr;
  }

  _JsonMap _toMap(dynamic raw) {
    if (raw is Map) {
      return _JsonMap.from(raw);
    }
    return {};
  }

  double _toDouble(dynamic value) {
    if (value == null) return 0.0;
    if (value is num) return value.toDouble();
    return double.tryParse('$value'.trim()) ?? 0.0;
  }

  String _formatQty(double qty) {
    if (qty == qty.roundToDouble()) return '${qty.toInt()}';
    return qty.toStringAsFixed(2);
  }

  String _formatNow() {
    final now = DateTime.now();
    final m = now.month.toString().padLeft(2, '0');
    final d = now.day.toString().padLeft(2, '0');
    final h = now.hour.toString().padLeft(2, '0');
    final min = now.minute.toString().padLeft(2, '0');
    return '${now.year}-$m-$d $h:$min';
  }

  String _itemName(_JsonMap item) {
    final name = '${item['name'] ?? item['item_name'] ?? 'صنف'}'.trim();
    return name.isEmpty ? 'صنف' : name;
  }

  String _itemCode(_JsonMap item) {
    return '${item['barcode'] ?? item['code'] ?? item['sku'] ?? ''}'.trim();
  }

  String _itemCategory(_JsonMap item) {
    final cat =
        '${item['category'] ?? item['group_name'] ?? item['cat'] ?? ''}'.trim();
    return cat.isEmpty ? 'عام' : cat;
  }

  String _itemUnit(_JsonMap item) {
    final unit = '${item['unit'] ?? ''}'.trim();
    return unit.isEmpty ? 'حبة' : unit;
  }

  String _itemWarehouse(_JsonMap item) {
    final wh = '${item['warehouse'] ?? item['warehouse_name'] ?? ''}'.trim();
    return wh.isEmpty ? 'المستودع الرئيسي' : wh;
  }

  double _itemCost(_JsonMap item) {
    final raw = item['cost_price'] ??
        item['buy_price'] ??
        item['purchase_price'] ??
        item['cost'];
    return _toDouble(raw);
  }

  double _itemSalePrice(_JsonMap item) {
    final raw = item['sale_price'] ?? item['price'] ?? item['unit_price'];
    return _toDouble(raw);
  }

  double _itemQty(_JsonMap item) {
    final raw = item['qty'] ?? item['quantity'] ?? item['stock'];
    return _toDouble(raw);
  }

  double _itemMinQty(_JsonMap item) {
    final raw = item['min_qty'] ?? item['reorder_level'];
    if (raw == null) return 15.0;
    final val = _toDouble(raw);
    return val <= 0 ? 15.0 : val;
  }

  String _safeAsciiBarcode(_JsonMap item) {
    final raw = _itemCode(item);
    if (raw.isNotEmpty && _code128Regex.hasMatch(raw)) return raw;
    final id = item['id'];
    if (id != null) return 'ITEM-$id';
    final hash = _itemName(item).hashCode.abs().toString();
    return 'ITEM-${hash.length > 6 ? hash.substring(0, 6) : hash}';
  }

  String _pdfSafeText(String raw, String fallback) {
    final cleaned = raw.replaceAll(RegExp(r'[^\x20-\x7E]'), '').trim();
    return cleaned.isEmpty ? fallback : cleaned;
  }

  Future<_ColumnSet> _getTableColumns(
    DatabaseExecutor db,
    String tableName,
  ) async {
    final _ColumnSet cols = {};
    try {
      final rows = await db.rawQuery('PRAGMA table_info($tableName)');
      for (final r in rows) {
        final m = _toMap(r);
        final colName = '${m['name'] ?? ''}'.trim();
        if (colName.isNotEmpty) {
          cols.add(colName);
        }
      }
    } catch (_) {
      return cols;
    }
    return cols;
  }

  Future<void> _addColumnIfMissing(
    DatabaseExecutor db,
    _ColumnSet cols,
    String table,
    String colName,
    String definition,
  ) async {
    if (cols.contains(colName)) return;
    try {
      await db.execute('ALTER TABLE $table ADD COLUMN $colName $definition');
      cols.add(colName);
    } catch (_) {
      // تجاهل إن أُضيف العمود بالفعل
    }
  }

  Future<void> _ensureInventoryTables(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS items (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        barcode TEXT DEFAULT '',
        category TEXT DEFAULT 'عام',
        unit TEXT DEFAULT 'حبة',
        cost_price REAL NOT NULL DEFAULT 0,
        sale_price REAL NOT NULL DEFAULT 0,
        qty REAL NOT NULL DEFAULT 0,
        min_qty REAL NOT NULL DEFAULT 15,
        warehouse TEXT DEFAULT 'المستودع الرئيسي'
      )
    ''');

    // ترقية آمنة لجدول items المنشأ عبر db_helper.dart لحفظ الحقول الإضافية دون كسر price أو barcode
    final itemCols = await _getTableColumns(db, 'items');
    if (itemCols.isNotEmpty) {
      await _addColumnIfMissing(db, itemCols, 'items', 'category', "TEXT DEFAULT 'عام'");
      await _addColumnIfMissing(db, itemCols, 'items', 'unit', "TEXT DEFAULT 'حبة'");
      await _addColumnIfMissing(db, itemCols, 'items', 'cost_price', 'REAL NOT NULL DEFAULT 0');
      await _addColumnIfMissing(db, itemCols, 'items', 'min_qty', 'REAL NOT NULL DEFAULT 15');
      await _addColumnIfMissing(
        db,
        itemCols,
        'items',
        'warehouse',
        "TEXT DEFAULT 'المستودع الرئيسي'",
      );
    }

    await db.execute('''
      CREATE TABLE IF NOT EXISTS warehouses (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT UNIQUE NOT NULL,
        location TEXT DEFAULT '',
        manager TEXT DEFAULT '',
        phone TEXT DEFAULT '',
        notes TEXT DEFAULT '',
        created_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS stock_adjustments (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        ref_no TEXT NOT NULL,
        item_id INTEGER,
        item_name TEXT NOT NULL,
        warehouse_name TEXT DEFAULT 'المستودع الرئيسي',
        adj_type TEXT NOT NULL,
        old_qty REAL NOT NULL DEFAULT 0,
        change_qty REAL NOT NULL DEFAULT 0,
        new_qty REAL NOT NULL DEFAULT 0,
        reason TEXT DEFAULT '',
        date TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS stock_transfers (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        ref_no TEXT NOT NULL,
        item_id INTEGER,
        item_name TEXT NOT NULL,
        from_warehouse TEXT NOT NULL,
        to_warehouse TEXT NOT NULL,
        qty REAL NOT NULL DEFAULT 0,
        note TEXT DEFAULT '',
        date TEXT NOT NULL
      )
    ''');

    final countRes = await db.rawQuery('SELECT COUNT(*) as c FROM warehouses');
    final count = countRes.isEmpty
        ? 0
        : ((_toMap(countRes.first)['c'] as num?)?.toInt() ?? 0);

    if (count == 0) {
      final _SqlRow mainWh = {
        'name': 'المستودع الرئيسي',
        'location': 'الفرع الرئيسي',
        'manager': 'أمين المخزن',
        'phone': '',
        'notes': 'المستودع الافتراضي للنظام',
        'created_at': _formatNow(),
      };
      await db.insert(
        'warehouses',
        mainWh,
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    }
  }

  Future<void> _loadAll() async {
    try {
      final db = await DbHelper.instance.database;
      await _ensureInventoryTables(db);

      final rawItems = await DbHelper.instance.getItems();
      final rawWarehouses = await db.query('warehouses', orderBy: 'id ASC');
      final rawAdj = await db.query('stock_adjustments', orderBy: 'id DESC');
      final rawTransfers = await db.query('stock_transfers', orderBy: 'id DESC');

      final List<_JsonMap> items = [];
      for (final r in rawItems) {
        items.add(_toMap(r));
      }

      final List<_JsonMap> warehouses = [];
      for (final r in rawWarehouses) {
        warehouses.add(_toMap(r));
      }

      final List<_JsonMap> adjustments = [];
      for (final r in rawAdj) {
        adjustments.add(_toMap(r));
      }

      final List<_JsonMap> transfers = [];
      for (final r in rawTransfers) {
        transfers.add(_toMap(r));
      }

      if (!mounted) return;
      setState(() {
        _items = items;
        _warehouses = warehouses;
        _adjustments = adjustments;
        _transfers = transfers;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      _showSnack('تعذر تحميل بيانات المخازن: $e', isError: true);
    }
  }

  List<String> get _warehouseNames {
    final List<String> names = [];
    for (final w in _warehouses) {
      final n = '${w['name'] ?? ''}'.trim();
      if (n.isNotEmpty && !names.contains(n)) {
        names.add(n);
      }
    }
    if (names.isEmpty) {
      names.add('المستودع الرئيسي');
    }
    return names;
  }

  double get _totalUnitsQty {
    double sum = 0.0;
    for (final it in _items) {
      sum += _itemQty(it);
    }
    return sum;
  }

  double get _inventoryValue {
    double sum = 0.0;
    for (final it in _items) {
      final cost = _itemCost(it);
      final price = cost > 0 ? cost : _itemSalePrice(it);
      sum += _itemQty(it) * price;
    }
    return sum;
  }

  int get _lowOrOutCount {
    int count = 0;
    for (final it in _items) {
      final qty = _itemQty(it);
      final minQty = _itemMinQty(it);
      if (qty <= minQty) count++;
    }
    return count;
  }

  List<_JsonMap> get _filteredItems {
    final q = _itemQuery.trim().toLowerCase();
    return _items.where((it) {
      final qty = _itemQty(it);
      final minQty = _itemMinQty(it);
      bool filterOk = true;
      if (_stockFilter == 'متوفر') {
        filterOk = qty > minQty;
      } else if (_stockFilter == 'قريب النفاد') {
        filterOk = qty > 0 && qty <= minQty;
      } else if (_stockFilter == 'نفد') {
        filterOk = qty <= 0;
      }
      if (!filterOk) return false;
      if (q.isEmpty) return true;
      final hay =
          '${_itemName(it)} ${_itemCode(it)} ${_itemCategory(it)} ${_itemWarehouse(it)}'
              .toLowerCase();
      return hay.contains(q);
    }).toList();
  }

  Future<void> _openItemDialog({_JsonMap? existing}) async {
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _ItemFormDialog(
        existing: existing,
        warehouses: _warehouseNames,
      ),
    );
    if (saved == true) {
      await _loadAll();
      _showSnack(
        existing == null
            ? 'تمت إضافة الصنف بنجاح'
            : 'تم تحديث بيانات الصنف بنجاح',
      );
    }
  }

  Future<void> _deleteItem(_JsonMap item) async {
    final name = _itemName(item);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('تأكيد حذف الصنف'),
          content: Text('هل تريد حذف الصنف "$name" من المخزن؟'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('إلغاء'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.dangerRed,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('حذف'),
            ),
          ],
        ),
      ),
    );

    if (confirmed != true) return;

    try {
      final db = await DbHelper.instance.database;
      final cols = await _getTableColumns(db, 'items');
      final whereEntry = _resolveItemWhereKey(cols, item);
      if (whereEntry == null) {
        _showSnack('تعذر تحديد مفتاح الصنف لحذفه', isError: true);
        return;
      }
      await db.delete(
        'items',
        where: '${whereEntry.key} = ?',
        whereArgs: [whereEntry.value],
      );
      await _loadAll();
      _showSnack('تم حذف الصنف بنجاح');
    } catch (e) {
      _showSnack('تعذر حذف الصنف: $e', isError: true);
    }
  }

  Future<void> _openWarehouseDialog({_JsonMap? existing}) async {
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _WarehouseFormDialog(existing: existing),
    );
    if (saved == true) {
      await _loadAll();
      _showSnack(
        existing == null
            ? 'تمت إضافة المستودع بنجاح'
            : 'تم تحديث بيانات المستودع بنجاح',
      );
    }
  }

  Future<void> _deleteWarehouse(_JsonMap wh) async {
    if (_warehouses.length <= 1) {
      _showSnack(
        'يجب الإبقاء على مستودع واحد على الأقل في النظام',
        isError: true,
      );
      return;
    }
    final name = '${wh['name'] ?? ''}';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('تأكيد حذف المستودع'),
          content: Text('هل تريد حذف المستودع "$name"؟'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('إلغاء'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.dangerRed,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('حذف'),
            ),
          ],
        ),
      ),
    );

    if (confirmed != true) return;
    final id = wh['id'];
    if (id == null) return;

    try {
      final db = await DbHelper.instance.database;
      await db.delete('warehouses', where: 'id = ?', whereArgs: [id]);
      await _loadAll();
      _showSnack('تم حذف المستودع بنجاح');
    } catch (e) {
      _showSnack('تعذر حذف المستودع: $e', isError: true);
    }
  }

  Future<void> _openAdjustmentDialog() async {
    if (_items.isEmpty) {
      _showSnack(
        'أضف صنفاً واحداً على الأقل قبل تنفيذ تسوية جردية',
        isError: true,
      );
      return;
    }
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _AdjustmentFormDialog(
        items: _items,
        warehouses: _warehouseNames,
      ),
    );
    if (saved == true) {
      await _loadAll();
      _showSnack('تم حفظ التسوية الجردية وتحديث رصيد الصنف بنجاح');
    }
  }

  Future<void> _deleteAdjustmentLog(_JsonMap adj) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('حذف سجل التسوية'),
          content: Text(
            'سيتم حذف سجل التسوية (${adj['ref_no'] ?? ''}) فقط دون تغيير رصيد الصنف الحالي. متابعة؟',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('إلغاء'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.dangerRed,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('حذف السجل'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true) return;
    try {
      final db = await DbHelper.instance.database;
      await db.delete(
        'stock_adjustments',
        where: 'id = ?',
        whereArgs: [adj['id']],
      );
      await _loadAll();
      _showSnack('تم حذف سجل التسوية');
    } catch (e) {
      _showSnack('تعذر حذف السجل: $e', isError: true);
    }
  }

  Future<void> _openTransferDialog() async {
    if (_items.isEmpty) {
      _showSnack('أضف أصنافاً أولاً قبل تنفيذ تحويل مخزني', isError: true);
      return;
    }
    if (_warehouseNames.length < 2) {
      _showSnack(
        'أضف مستودعاً ثانياً على الأقل لإتمام التحويل بين المستودعات',
        isError: true,
      );
      return;
    }
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _TransferFormDialog(
        items: _items,
        warehouses: _warehouseNames,
      ),
    );
    if (saved == true) {
      await _loadAll();
      _showSnack('تم تسجيل سند التحويل المخزني بنجاح');
    }
  }

  Future<void> _deleteTransferLog(_JsonMap tr) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('حذف سجل التحويل'),
          content: Text('هل تريد حذف سجل التحويل (${tr['ref_no'] ?? ''})؟'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('إلغاء'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.dangerRed,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('حذف'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true) return;
    try {
      final db = await DbHelper.instance.database;
      await db.delete(
        'stock_transfers',
        where: 'id = ?',
        whereArgs: [tr['id']],
      );
      await _loadAll();
      _showSnack('تم حذف سجل التحويل');
    } catch (e) {
      _showSnack('تعذر حذف السجل: $e', isError: true);
    }
  }

  Future<void> _promptAndPrintBarcode(_JsonMap item) async {
    final count = await showDialog<int>(
      context: context,
      builder: (ctx) => _BarcodePrintDialog(
        itemName: _itemName(item),
        barcodeValue: _safeAsciiBarcode(item),
      ),
    );
    if (count == null || count <= 0) return;
    await _printBarcodeLabelsPdf(item, count);
  }

  Future<void> _printBarcodeLabelsPdf(_JsonMap item, int count) async {
    try {
      await _loadPdfFontsIfAvailable();
      final baseFont = _pdfRegularFont ?? _pdfBoldFont;
      final boldFont = _pdfBoldFont ?? _pdfRegularFont;
      final hasArabicFont = baseFont != null;
      final theme = baseFont != null
          ? pw.ThemeData.withFont(base: baseFont, bold: boldFont ?? baseFont)
          : null;

      final safeCount = count.clamp(1, 100);
      final code = _safeAsciiBarcode(item);
      final rawName = _itemName(item);
      final labelName = hasArabicFont
          ? rawName
          : _pdfSafeText(rawName, 'Item #${item['id'] ?? code}');
      final price = _itemSalePrice(item);

      final doc = pw.Document();
      const labelFormat = PdfPageFormat(
        58 * PdfPageFormat.mm,
        34 * PdfPageFormat.mm,
        marginAll: 2.5 * PdfPageFormat.mm,
      );

      for (int i = 0; i < safeCount; i++) {
        doc.addPage(
          pw.Page(
            pageFormat: labelFormat,
            theme: theme,
            build: (pw.Context ctx) {
              return pw.Column(
                mainAxisAlignment: pw.MainAxisAlignment.center,
                crossAxisAlignment: pw.CrossAxisAlignment.center,
                children: [
                  pw.Text(
                    'ONYX NEBRAS ERP',
                    style: pw.TextStyle(
                      fontSize: 6.5,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                  pw.SizedBox(height: 1.5),
                  pw.Text(
                    labelName,
                    maxLines: 1,
                    textDirection: _textDir(
                      labelName,
                      hasArabicFont: hasArabicFont,
                    ),
                    style: pw.TextStyle(
                      fontSize: 8,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                  pw.SizedBox(height: 2.5),
                  pw.BarcodeWidget(
                    barcode: pw.Barcode.code128(),
                    data: code,
                    width: 44 * PdfPageFormat.mm,
                    height: 11 * PdfPageFormat.mm,
                    drawText: false,
                  ),
                  pw.SizedBox(height: 1.5),
                  pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    children: [
                      pw.Text(
                        code,
                        style: const pw.TextStyle(fontSize: 6.8),
                      ),
                      pw.Text(
                        '\$${price.toStringAsFixed(2)}',
                        style: pw.TextStyle(
                          fontSize: 8.5,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ],
              );
            },
          ),
        );
      }

      await Printing.layoutPdf(
        onLayout: (PdfPageFormat format) async => doc.save(),
        name: 'barcode_$code.pdf',
      );
    } catch (e) {
      _showSnack('تعذر طباعة ملصقات الباركود: $e', isError: true);
    }
  }

  Future<void> _printInventoryReportPdf() async {
    try {
      await _loadPdfFontsIfAvailable();
      final baseFont = _pdfRegularFont ?? _pdfBoldFont;
      final boldFont = _pdfBoldFont ?? _pdfRegularFont;
      final hasArabicFont = baseFont != null;
      final theme = baseFont != null
          ? pw.ThemeData.withFont(base: baseFont, bold: boldFont ?? baseFont)
          : null;

      final doc = pw.Document();
      final List<pw.TableRow> rows = [];

      rows.add(
        pw.TableRow(
          decoration: const pw.BoxDecoration(color: PdfColors.grey300),
          children: [
            _pdfCell('Barcode', bold: true, hasArabicFont: hasArabicFont),
            _pdfCell('Item', bold: true, hasArabicFont: hasArabicFont),
            _pdfCell('Qty', bold: true, hasArabicFont: hasArabicFont),
            _pdfCell('Cost', bold: true, hasArabicFont: hasArabicFont),
            _pdfCell('Sale', bold: true, hasArabicFont: hasArabicFont),
            _pdfCell('Total Value', bold: true, hasArabicFont: hasArabicFont),
          ],
        ),
      );

      for (final it in _filteredItems) {
        final code = _safeAsciiBarcode(it);
        final rawName = _itemName(it);
        final name = hasArabicFont
            ? rawName
            : _pdfSafeText(rawName, 'Item #${it['id'] ?? code}');
        final qty = _itemQty(it);
        final cost = _itemCost(it);
        final sale = _itemSalePrice(it);
        final val = qty * (cost > 0 ? cost : sale);

        rows.add(
          pw.TableRow(
            children: [
              _pdfCell(code, hasArabicFont: hasArabicFont),
              _pdfCell(name, hasArabicFont: hasArabicFont),
              _pdfCell(_formatQty(qty), hasArabicFont: hasArabicFont),
              _pdfCell('\$${cost.toStringAsFixed(2)}', hasArabicFont: hasArabicFont),
              _pdfCell('\$${sale.toStringAsFixed(2)}', hasArabicFont: hasArabicFont),
              _pdfCell('\$${val.toStringAsFixed(2)}', hasArabicFont: hasArabicFont),
            ],
          ),
        );
      }

      doc.addPage(
        pw.MultiPage(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.all(24),
          theme: theme,
          build: (pw.Context ctx) {
            return [
              pw.Text(
                'ONYX NEBRAS ERP - Inventory Valuation Report',
                style: pw.TextStyle(
                  fontSize: 15,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
              pw.SizedBox(height: 4),
              pw.Text(
                'Date: ${_formatNow()}   |   Items: ${_filteredItems.length}   |   Total Qty: ${_formatQty(_totalUnitsQty)}   |   Value: \$${_inventoryValue.toStringAsFixed(2)}',
                style: const pw.TextStyle(fontSize: 9.5),
              ),
              pw.Divider(height: 18),
              pw.Table(
                border: pw.TableBorder.all(width: 0.5, color: PdfColors.grey600),
                columnWidths: {
                  0: const pw.FlexColumnWidth(1.5),
                  1: const pw.FlexColumnWidth(2.6),
                  2: const pw.FlexColumnWidth(0.9),
                  3: const pw.FlexColumnWidth(1.0),
                  4: const pw.FlexColumnWidth(1.0),
                  5: const pw.FlexColumnWidth(1.2),
                },
                children: rows,
              ),
            ];
          },
        ),
      );

      await Printing.layoutPdf(
        onLayout: (PdfPageFormat format) async => doc.save(),
        name: 'inventory_report.pdf',
      );
    } catch (e) {
      _showSnack('تعذر تصدير تقرير الجرد PDF: $e', isError: true);
    }
  }

  Future<void> _printMovementPdf({
    required String title,
    required String refNo,
    required String date,
    required String itemName,
    required String details,
    required String note,
  }) async {
    try {
      await _loadPdfFontsIfAvailable();
      final baseFont = _pdfRegularFont ?? _pdfBoldFont;
      final boldFont = _pdfBoldFont ?? _pdfRegularFont;
      final hasArabicFont = baseFont != null;
      final theme = baseFont != null
          ? pw.ThemeData.withFont(base: baseFont, bold: boldFont ?? baseFont)
          : null;

      final safeItemName =
          hasArabicFont ? itemName : _pdfSafeText(itemName, 'Item');
      final safeNote = hasArabicFont ? note : _pdfSafeText(note, '-');
      final safeRef = _code128Regex.hasMatch(refNo.trim())
          ? refNo.trim()
          : 'REF-001';

      final doc = pw.Document();
      doc.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a5,
          margin: const pw.EdgeInsets.all(24),
          theme: theme,
          build: (pw.Context ctx) {
            return pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(
                  'ONYX NEBRAS ERP',
                  style: pw.TextStyle(
                    fontSize: 15,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
                pw.SizedBox(height: 2),
                pw.Text(
                  title,
                  style: pw.TextStyle(
                    fontSize: 12,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
                pw.Divider(height: 18),
                pw.Text(
                  'Ref No: $refNo',
                  style: const pw.TextStyle(fontSize: 10),
                ),
                pw.SizedBox(height: 4),
                pw.Text(
                  'Date: $date',
                  style: const pw.TextStyle(fontSize: 10),
                ),
                pw.SizedBox(height: 4),
                pw.Text(
                  'Item: $safeItemName',
                  textDirection: _textDir(
                    safeItemName,
                    hasArabicFont: hasArabicFont,
                  ),
                  style: const pw.TextStyle(fontSize: 10),
                ),
                pw.SizedBox(height: 8),
                pw.Text(
                  details,
                  textDirection: _textDir(
                    details,
                    hasArabicFont: hasArabicFont,
                  ),
                  style: const pw.TextStyle(fontSize: 10.5),
                ),
                if (note.trim().isNotEmpty) ...[
                  pw.SizedBox(height: 8),
                  pw.Text(
                    'Note: $safeNote',
                    textDirection: _textDir(
                      safeNote,
                      hasArabicFont: hasArabicFont,
                    ),
                    style: const pw.TextStyle(fontSize: 9.5),
                  ),
                ],
                pw.SizedBox(height: 24),
                pw.BarcodeWidget(
                  barcode: pw.Barcode.code128(),
                  data: safeRef,
                  width: 150,
                  height: 36,
                  drawText: false,
                ),
              ],
            );
          },
        ),
      );

      await Printing.layoutPdf(
        onLayout: (PdfPageFormat format) async => doc.save(),
        name: '$safeRef.pdf',
      );
    } catch (e) {
      _showSnack('تعذر طباعة السند: $e', isError: true);
    }
  }

  pw.Widget _pdfCell(
    String text, {
    bool bold = false,
    required bool hasArabicFont,
  }) {
    return pw.Padding(
      padding: const pw.EdgeInsets.all(5),
      child: pw.Text(
        text,
        textDirection: _textDir(text, hasArabicFont: hasArabicFont),
        style: pw.TextStyle(
          fontSize: 8.5,
          fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
        ),
      ),
    );
  }

  void _showSnack(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: isError ? AppTheme.dangerRed : AppTheme.primaryTeal,
        content: Text(message),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDark;
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;

    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= 820;

        if (_loading) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 60),
            child: Center(child: CircularProgressIndicator()),
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildHeader(isDark, isWide, titleColor, mutedColor),
            const SizedBox(height: 12),
            GridView.count(
              crossAxisCount: isWide ? 4 : 2,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              childAspectRatio: isWide ? 2.3 : 1.75,
              children: [
                _statCard(
                  'إجمالي الأصناف',
                  '${_items.length}',
                  Icons.inventory_2_rounded,
                  AppTheme.primaryTeal,
                  isDark,
                ),
                _statCard(
                  'مجموع الكميات',
                  _formatQty(_totalUnitsQty),
                  Icons.layers_rounded,
                  AppTheme.brightTeal,
                  isDark,
                ),
                _statCard(
                  'قيمة المخزون',
                  '\$${_inventoryValue.toStringAsFixed(2)}',
                  Icons.account_balance_wallet_rounded,
                  AppTheme.accentGold,
                  isDark,
                ),
                _statCard(
                  'قريب النفاد / نفد',
                  '$_lowOrOutCount',
                  Icons.warning_amber_rounded,
                  _lowOrOutCount > 0
                      ? AppTheme.dangerRed
                      : AppTheme.successGreen,
                  isDark,
                ),
              ],
            ),
            const SizedBox(height: 12),
            _buildTabSwitch(isDark, borderColor, mutedColor),
            const SizedBox(height: 12),
            if (_activeTab == 0)
              _buildItemsTab(isDark, isWide, titleColor, mutedColor, borderColor)
            else if (_activeTab == 1)
              _buildWarehousesTab(
                isDark,
                isWide,
                titleColor,
                mutedColor,
                borderColor,
              )
            else if (_activeTab == 2)
              _buildAdjustmentsTab(
                isDark,
                isWide,
                titleColor,
                mutedColor,
                borderColor,
              )
            else
              _buildTransfersTab(
                isDark,
                isWide,
                titleColor,
                mutedColor,
                borderColor,
              ),
          ],
        );
      },
    );
  }

  Widget _buildHeader(
    bool isDark,
    bool isWide,
    Color titleColor,
    Color mutedColor,
  ) {
    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(isWide ? 18 : 14),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Wrap(
        spacing: 10,
        runSpacing: 10,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'المخازن والمستودعات والجرد',
                style: TextStyle(
                  fontSize: isWide ? 18 : 15.5,
                  fontWeight: FontWeight.w800,
                  color: titleColor,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                'إدارة الأصناف • طباعة الباركود • المستودعات • التسويات والتحويلات',
                style: TextStyle(fontSize: 11.5, color: mutedColor),
              ),
            ],
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: _printInventoryReportPdf,
                icon: const Icon(Icons.picture_as_pdf_rounded, size: 17),
                label: const Text('تقرير PDF'),
              ),
              OutlinedButton.icon(
                onPressed: _loadAll,
                icon: const Icon(Icons.refresh_rounded, size: 17),
                label: const Text('تحديث'),
              ),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryTeal,
                  foregroundColor: Colors.white,
                ),
                onPressed: () {
                  if (_activeTab == 1) {
                    _openWarehouseDialog();
                  } else if (_activeTab == 2) {
                    _openAdjustmentDialog();
                  } else if (_activeTab == 3) {
                    _openTransferDialog();
                  } else {
                    _openItemDialog();
                  }
                },
                icon: const Icon(Icons.add_rounded, size: 19),
                label: Text(
                  _activeTab == 1
                      ? 'إضافة مستودع'
                      : (_activeTab == 2
                          ? 'تسوية جردية'
                          : (_activeTab == 3 ? 'تحويل مخزني' : 'إضافة صنف')),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildTabSwitch(bool isDark, Color borderColor, Color mutedColor) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: isDark ? AppTheme.darkSurface : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: borderColor),
      ),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          _tabChip(
            0,
            'الأصناف (${_items.length})',
            Icons.inventory_2_outlined,
            mutedColor,
          ),
          _tabChip(
            1,
            'المستودعات (${_warehouses.length})',
            Icons.warehouse_outlined,
            mutedColor,
          ),
          _tabChip(
            2,
            'التسويات (${_adjustments.length})',
            Icons.tune_rounded,
            mutedColor,
          ),
          _tabChip(
            3,
            'التحويلات (${_transfers.length})',
            Icons.swap_horiz_rounded,
            mutedColor,
          ),
        ],
      ),
    );
  }

  Widget _tabChip(int index, String label, IconData icon, Color mutedColor) {
    final active = _activeTab == index;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () => setState(() => _activeTab = index),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 12),
        decoration: BoxDecoration(
          gradient: active ? AppTheme.tealGradient : null,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 16,
              color: active ? AppTheme.lightGold : mutedColor,
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: active ? Colors.white : mutedColor,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildItemsTab(
    bool isDark,
    bool isWide,
    Color titleColor,
    Color mutedColor,
    Color borderColor,
  ) {
    final list = _filteredItems;
    final rowBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(isWide ? 18 : 12),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: isWide ? 360 : double.infinity,
                child: TextField(
                  controller: _searchCtrl,
                  onChanged: (v) => setState(() => _itemQuery = v),
                  decoration: InputDecoration(
                    hintText: 'ابحث بالاسم أو الباركود أو التصنيف أو المستودع...',
                    prefixIcon: const Icon(Icons.search_rounded),
                    isDense: true,
                    suffixIcon: _itemQuery.isNotEmpty
                        ? IconButton(
                            onPressed: () {
                              _searchCtrl.clear();
                              setState(() => _itemQuery = '');
                            },
                            icon: const Icon(Icons.clear_rounded),
                          )
                        : null,
                  ),
                ),
              ),
              Wrap(
                spacing: 6,
                children: _stockFilters.map((st) {
                  return ChoiceChip(
                    label: Text(st, style: const TextStyle(fontSize: 11.5)),
                    selected: _stockFilter == st,
                    selectedColor: _tint(AppTheme.primaryTeal, 0.24),
                    onSelected: (_) => setState(() => _stockFilter = st),
                  );
                }).toList(),
              ),
            ],
          ),
          const Divider(height: 20),
          if (list.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 34),
              child: Center(
                child: Text(
                  _items.isEmpty
                      ? 'لا توجد أصناف مسجلة بعد — اضغط "إضافة صنف" للبدء'
                      : 'لا توجد أصناف مطابقة للبحث أو التصفية',
                  style: TextStyle(color: mutedColor, fontSize: 13),
                ),
              ),
            )
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: list.length,
              separatorBuilder: (ctx, idx) => const SizedBox(height: 8),
              itemBuilder: (ctx, idx) {
                final it = list[idx];
                final name = _itemName(it);
                final code = _itemCode(it);
                final cat = _itemCategory(it);
                final unit = _itemUnit(it);
                final wh = _itemWarehouse(it);
                final cost = _itemCost(it);
                final sale = _itemSalePrice(it);
                final qty = _itemQty(it);
                final minQty = _itemMinQty(it);

                final stColor = qty <= 0
                    ? AppTheme.dangerRed
                    : (qty <= minQty
                        ? AppTheme.accentGold
                        : AppTheme.successGreen);
                final stLabel = qty <= 0
                    ? 'نفد'
                    : (qty <= minQty ? 'قريب النفاد' : 'متوفر');

                return Container(
                  padding: EdgeInsets.symmetric(
                    horizontal: isWide ? 14 : 10,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: rowBg,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: borderColor),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          CircleAvatar(
                            radius: 18,
                            backgroundColor: _tint(stColor, 0.15),
                            child: Icon(
                              Icons.inventory_2_rounded,
                              color: stColor,
                              size: 18,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Text(
                                      name,
                                      style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 13.5,
                                        color: titleColor,
                                      ),
                                    ),
                                    _badge(stLabel, stColor, isDark),
                                    _badge(cat, AppTheme.primaryTeal, isDark),
                                  ],
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  '${code.isEmpty ? "بدون باركود" : "باركود: $code"}  •  $wh  •  الوحدة: $unit',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: mutedColor,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(
                                '${_formatQty(qty)} $unit',
                                style: TextStyle(
                                  fontWeight: FontWeight.w900,
                                  fontSize: 13.5,
                                  color: stColor,
                                ),
                              ),
                              Text(
                                'بيع: \$${sale.toStringAsFixed(2)}',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                  color: isDark
                                      ? AppTheme.lightGold
                                      : AppTheme.primaryTeal,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            'التكلفة: \$${cost.toStringAsFixed(2)}  •  حد التنبيه: ${_formatQty(minQty)}',
                            style: TextStyle(fontSize: 11, color: mutedColor),
                          ),
                          Wrap(
                            spacing: 2,
                            children: [
                              IconButton(
                                tooltip: 'طباعة ملصقات باركود',
                                onPressed: () => _promptAndPrintBarcode(it),
                                icon: Icon(
                                  Icons.qr_code_2_rounded,
                                  size: 20,
                                  color: isDark
                                      ? AppTheme.lightGold
                                      : AppTheme.primaryTeal,
                                ),
                              ),
                              IconButton(
                                tooltip: 'تعديل الصنف',
                                onPressed: () => _openItemDialog(existing: it),
                                icon: Icon(
                                  Icons.edit_outlined,
                                  size: 20,
                                  color: isDark
                                      ? AppTheme.lightGold
                                      : AppTheme.primaryTeal,
                                ),
                              ),
                              IconButton(
                                tooltip: 'حذف الصنف',
                                onPressed: () => _deleteItem(it),
                                icon: const Icon(
                                  Icons.delete_outline_rounded,
                                  size: 20,
                                  color: AppTheme.dangerRed,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _buildWarehousesTab(
    bool isDark,
    bool isWide,
    Color titleColor,
    Color mutedColor,
    Color borderColor,
  ) {
    final rowBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(isWide ? 18 : 12),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'قائمة المستودعات والفروع (${_warehouses.length})',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                  color: titleColor,
                ),
              ),
              TextButton.icon(
                onPressed: () => _openWarehouseDialog(),
                icon: const Icon(Icons.add_business_rounded, size: 17),
                label: const Text('مستودع جديد'),
              ),
            ],
          ),
          const Divider(height: 16),
          ListView.separated(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: _warehouses.length,
            separatorBuilder: (ctx, idx) => const SizedBox(height: 8),
            itemBuilder: (ctx, idx) {
              final wh = _warehouses[idx];
              final name = '${wh['name'] ?? ''}';
              final location = '${wh['location'] ?? ''}'.trim();
              final manager = '${wh['manager'] ?? ''}'.trim();
              final phone = '${wh['phone'] ?? ''}'.trim();

              int itemCount = 0;
              double qtySum = 0.0;
              for (final it in _items) {
                if (_itemWarehouse(it) == name) {
                  itemCount++;
                  qtySum += _itemQty(it);
                }
              }

              return Container(
                padding: EdgeInsets.symmetric(
                  horizontal: isWide ? 14 : 10,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: rowBg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: borderColor),
                ),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 19,
                      backgroundColor: _tint(AppTheme.primaryTeal, 0.15),
                      child: const Icon(
                        Icons.warehouse_rounded,
                        color: AppTheme.primaryTeal,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            name,
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 13.5,
                              color: titleColor,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${location.isEmpty ? "بدون موقع" : location}  •  الأمين: ${manager.isEmpty ? "-" : manager}${phone.isEmpty ? "" : "  •  $phone"}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11, color: mutedColor),
                          ),
                          const SizedBox(height: 4),
                          Wrap(
                            spacing: 6,
                            children: [
                              _badge(
                                '$itemCount صنف',
                                AppTheme.brightTeal,
                                isDark,
                              ),
                              _badge(
                                'الكمية: ${_formatQty(qtySum)}',
                                AppTheme.accentGold,
                                isDark,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'تعديل المستودع',
                      onPressed: () => _openWarehouseDialog(existing: wh),
                      icon: Icon(
                        Icons.edit_outlined,
                        size: 20,
                        color: isDark
                            ? AppTheme.lightGold
                            : AppTheme.primaryTeal,
                      ),
                    ),
                    IconButton(
                      tooltip: 'حذف المستودع',
                      onPressed: () => _deleteWarehouse(wh),
                      icon: const Icon(
                        Icons.delete_outline_rounded,
                        size: 20,
                        color: AppTheme.dangerRed,
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildAdjustmentsTab(
    bool isDark,
    bool isWide,
    Color titleColor,
    Color mutedColor,
    Color borderColor,
  ) {
    final rowBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(isWide ? 18 : 12),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'سجل الجرد والتسويات المخزنية (${_adjustments.length})',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                  color: titleColor,
                ),
              ),
              TextButton.icon(
                onPressed: _openAdjustmentDialog,
                icon: const Icon(Icons.add_task_rounded, size: 17),
                label: const Text('تسوية جديدة'),
              ),
            ],
          ),
          const Divider(height: 16),
          if (_adjustments.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 30),
              child: Center(
                child: Text(
                  'لا توجد تسويات جردية مسجلة حتى الآن',
                  style: TextStyle(color: mutedColor, fontSize: 13),
                ),
              ),
            )
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: _adjustments.length,
              separatorBuilder: (ctx, idx) => const SizedBox(height: 8),
              itemBuilder: (ctx, idx) {
                final adj = _adjustments[idx];
                final refNo = '${adj['ref_no'] ?? '-'}';
                final itemName = '${adj['item_name'] ?? ''}';
                final adjType = '${adj['adj_type'] ?? ''}';
                final oldQty = _toDouble(adj['old_qty']);
                final newQty = _toDouble(adj['new_qty']);
                final changeQty = _toDouble(adj['change_qty']);
                final reason = '${adj['reason'] ?? ''}'.trim();
                final date = '${adj['date'] ?? ''}';
                final positive = changeQty >= 0;
                final col =
                    positive ? AppTheme.successGreen : AppTheme.dangerRed;

                return Container(
                  padding: EdgeInsets.symmetric(
                    horizontal: isWide ? 14 : 10,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: rowBg,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: borderColor),
                  ),
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 18,
                        backgroundColor: _tint(col, 0.15),
                        child: Icon(
                          positive
                              ? Icons.trending_up_rounded
                              : Icons.trending_down_rounded,
                          color: col,
                          size: 19,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 6,
                              children: [
                                Text(
                                  itemName,
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 13,
                                    color: titleColor,
                                  ),
                                ),
                                _badge(adjType, col, isDark),
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '$refNo  •  $date  •  ${adj['warehouse_name'] ?? 'المستودع الرئيسي'}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 10.5,
                                color: mutedColor,
                              ),
                            ),
                            if (reason.isNotEmpty)
                              Text(
                                'السبب: $reason',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: mutedColor,
                                ),
                              ),
                          ],
                        ),
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            '${positive ? "+" : ""}${_formatQty(changeQty)}',
                            style: TextStyle(
                              fontWeight: FontWeight.w900,
                              fontSize: 13.5,
                              color: col,
                            ),
                          ),
                          Text(
                            '${_formatQty(oldQty)} -> ${_formatQty(newQty)}',
                            style: TextStyle(fontSize: 10.5, color: mutedColor),
                          ),
                        ],
                      ),
                      IconButton(
                        tooltip: 'طباعة سند تسوية',
                        onPressed: () => _printMovementPdf(
                          title: 'Stock Adjustment Voucher',
                          refNo: refNo,
                          date: date,
                          itemName: itemName,
                          details:
                              'Old Qty: ${_formatQty(oldQty)}   |   Change: ${positive ? "+" : ""}${_formatQty(changeQty)}   |   New Qty: ${_formatQty(newQty)}',
                          note: reason,
                        ),
                        icon: Icon(
                          Icons.print_rounded,
                          size: 19,
                          color: isDark
                              ? AppTheme.lightGold
                              : AppTheme.primaryTeal,
                        ),
                      ),
                      IconButton(
                        tooltip: 'حذف السجل',
                        onPressed: () => _deleteAdjustmentLog(adj),
                        icon: const Icon(
                          Icons.delete_outline_rounded,
                          size: 19,
                          color: AppTheme.dangerRed,
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _buildTransfersTab(
    bool isDark,
    bool isWide,
    Color titleColor,
    Color mutedColor,
    Color borderColor,
  ) {
    final rowBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(isWide ? 18 : 12),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'سجل التحويلات بين المستودعات (${_transfers.length})',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                  color: titleColor,
                ),
              ),
              TextButton.icon(
                onPressed: _openTransferDialog,
                icon: const Icon(Icons.swap_horiz_rounded, size: 18),
                label: const Text('تحويل جديد'),
              ),
            ],
          ),
          const Divider(height: 16),
          if (_transfers.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 30),
              child: Center(
                child: Text(
                  'لا توجد تحويلات مخزنية مسجلة حتى الآن',
                  style: TextStyle(color: mutedColor, fontSize: 13),
                ),
              ),
            )
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: _transfers.length,
              separatorBuilder: (ctx, idx) => const SizedBox(height: 8),
              itemBuilder: (ctx, idx) {
                final tr = _transfers[idx];
                final refNo = '${tr['ref_no'] ?? '-'}';
                final itemName = '${tr['item_name'] ?? ''}';
                final fromWh = '${tr['from_warehouse'] ?? ''}';
                final toWh = '${tr['to_warehouse'] ?? ''}';
                final qty = _toDouble(tr['qty']);
                final note = '${tr['note'] ?? ''}'.trim();
                final date = '${tr['date'] ?? ''}';

                return Container(
                  padding: EdgeInsets.symmetric(
                    horizontal: isWide ? 14 : 10,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: rowBg,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: borderColor),
                  ),
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 18,
                        backgroundColor: _tint(AppTheme.brightTeal, 0.16),
                        child: const Icon(
                          Icons.swap_horiz_rounded,
                          color: AppTheme.brightTeal,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              itemName,
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 13,
                                color: titleColor,
                              ),
                            ),
                            Text(
                              'من: $fromWh  ←  إلى: $toWh',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.bold,
                                color: isDark
                                    ? AppTheme.lightGold
                                    : AppTheme.primaryTeal,
                              ),
                            ),
                            Text(
                              '$refNo  •  $date${note.isEmpty ? "" : "  •  $note"}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 10.5,
                                color: mutedColor,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Text(
                        _formatQty(qty),
                        style: TextStyle(
                          fontWeight: FontWeight.w900,
                          fontSize: 14,
                          color: titleColor,
                        ),
                      ),
                      IconButton(
                        tooltip: 'طباعة سند تحويل',
                        onPressed: () {
                          final hasFont = _pdfRegularFont != null ||
                              _pdfBoldFont != null;
                          final safeFrom = hasFont
                              ? fromWh
                              : _pdfSafeText(fromWh, 'Warehouse A');
                          final safeTo = hasFont
                              ? toWh
                              : _pdfSafeText(toWh, 'Warehouse B');
                          _printMovementPdf(
                            title: 'Warehouse Transfer Voucher',
                            refNo: refNo,
                            date: date,
                            itemName: itemName,
                            details:
                                'From: $safeFrom   ->   To: $safeTo   |   Qty: ${_formatQty(qty)}',
                            note: note,
                          );
                        },
                        icon: Icon(
                          Icons.print_rounded,
                          size: 19,
                          color: isDark
                              ? AppTheme.lightGold
                              : AppTheme.primaryTeal,
                        ),
                      ),
                      IconButton(
                        tooltip: 'حذف السجل',
                        onPressed: () => _deleteTransferLog(tr),
                        icon: const Icon(
                          Icons.delete_outline_rounded,
                          size: 19,
                          color: AppTheme.dangerRed,
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _badge(String text, Color color, bool isDark) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: _tint(color, isDark ? 0.22 : 0.12),
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: _tint(color, 0.4)),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.bold,
          color: color,
        ),
      ),
    );
  }

  Widget _statCard(
    String title,
    String value,
    IconData icon,
    Color color,
    bool isDark,
  ) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: _tint(color, isDark ? 0.2 : 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: color, size: 19),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10.5,
                    color: mutedColor,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text(
                    value,
                    style: TextStyle(
                      fontSize: 16.5,
                      fontWeight: FontWeight.w800,
                      color: titleColor,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ItemFormDialog extends StatefulWidget {
  final _JsonMap? existing;
  final List<String> warehouses;

  const _ItemFormDialog({
    required this.existing,
    required this.warehouses,
  });

  @override
  State<_ItemFormDialog> createState() => _ItemFormDialogState();
}

class _ItemFormDialogState extends State<_ItemFormDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _codeCtrl;
  late final TextEditingController _catCtrl;
  late final TextEditingController _unitCtrl;
  late final TextEditingController _costCtrl;
  late final TextEditingController _saleCtrl;
  late final TextEditingController _qtyCtrl;
  late final TextEditingController _minCtrl;

  late final List<String> _whOptions;
  late String _selectedWarehouse;
  bool _saving = false;
  String? _errorText;

  bool get _isEditing => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _nameCtrl = TextEditingController(
      text: '${e?['name'] ?? e?['item_name'] ?? ''}',
    );
    _codeCtrl = TextEditingController(
      text: '${e?['barcode'] ?? e?['code'] ?? e?['sku'] ?? ''}',
    );
    _catCtrl = TextEditingController(
      text: '${e?['category'] ?? e?['group_name'] ?? 'عام'}',
    );
    _unitCtrl = TextEditingController(
      text: '${e?['unit'] ?? 'حبة'}',
    );
    final rawCost = e?['cost_price'] ??
        e?['buy_price'] ??
        e?['purchase_price'] ??
        e?['cost'] ??
        0;
    final rawSale = e?['sale_price'] ?? e?['price'] ?? e?['unit_price'] ?? 0;
    final rawQty = e?['qty'] ?? e?['quantity'] ?? e?['stock'] ?? 0;
    final rawMin = e?['min_qty'] ?? e?['reorder_level'] ?? 15;

    _costCtrl = TextEditingController(text: '$rawCost');
    _saleCtrl = TextEditingController(text: '$rawSale');
    _qtyCtrl = TextEditingController(text: '$rawQty');
    _minCtrl = TextEditingController(text: '$rawMin');

    final existingWh =
        '${e?['warehouse'] ?? e?['warehouse_name'] ?? ''}'.trim();
    final List<String> opts = [];
    for (final w in widget.warehouses) {
      if (!opts.contains(w)) opts.add(w);
    }
    if (existingWh.isNotEmpty && !opts.contains(existingWh)) {
      opts.add(existingWh);
    }
    if (opts.isEmpty) opts.add('المستودع الرئيسي');
    _whOptions = opts;
    _selectedWarehouse = existingWh.isNotEmpty && opts.contains(existingWh)
        ? existingWh
        : opts.first;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _codeCtrl.dispose();
    _catCtrl.dispose();
    _unitCtrl.dispose();
    _costCtrl.dispose();
    _saleCtrl.dispose();
    _qtyCtrl.dispose();
    _minCtrl.dispose();
    super.dispose();
  }

  String _pickCol(_ColumnSet cols, List<String> candidates) {
    for (final c in candidates) {
      if (cols.contains(c)) return c;
    }
    return '';
  }

  void _generateBarcode() {
    final ts = DateTime.now().microsecondsSinceEpoch.toString();
    final tail = ts.length > 8 ? ts.substring(ts.length - 8) : ts;
    _codeCtrl.text = 'ONX$tail';
    setState(() {});
  }

  Future<void> _save() async {
    final name = _nameCtrl.text.trim();
    final code = _codeCtrl.text.trim();
    final cat = _catCtrl.text.trim().isEmpty ? 'عام' : _catCtrl.text.trim();
    final unit = _unitCtrl.text.trim().isEmpty ? 'حبة' : _unitCtrl.text.trim();
    final cost = double.tryParse(_costCtrl.text.trim()) ?? -1;
    final sale = double.tryParse(_saleCtrl.text.trim()) ?? -1;
    final qty = double.tryParse(_qtyCtrl.text.trim()) ?? -1;
    final minQty = double.tryParse(_minCtrl.text.trim()) ?? 15;

    if (name.isEmpty) {
      setState(() => _errorText = 'أدخل اسم الصنف');
      return;
    }
    if (cost < 0 || sale < 0 || qty < 0) {
      setState(
        () => _errorText = 'تحقق من صحة الأرقام المدخلة (لا تقبل قيماً سالبة)',
      );
      return;
    }

    setState(() {
      _saving = true;
      _errorText = null;
    });

    try {
      final db = await DbHelper.instance.database;
      final rawCols = await db.rawQuery('PRAGMA table_info(items)');
      final _ColumnSet cols = {};
      bool barcodeIsPk = false;

      for (final r in rawCols) {
        final colName = '${r['name'] ?? ''}'.trim();
        if (colName.isNotEmpty) cols.add(colName);
        if (colName == 'barcode' && ((r['pk'] as num?)?.toInt() ?? 0) > 0) {
          barcodeIsPk = true;
        }
      }

      final nameCol = _pickCol(cols, ['name', 'item_name']);
      final codeCol = _pickCol(cols, ['barcode', 'code', 'sku']);
      final catCol = _pickCol(cols, ['category', 'group_name', 'cat']);
      final unitCol = _pickCol(cols, ['unit']);
      final costCol =
          _pickCol(cols, ['cost_price', 'buy_price', 'purchase_price', 'cost']);
      final saleCol = _pickCol(cols, ['sale_price', 'price', 'unit_price']);
      final qtyCol = _pickCol(cols, ['qty', 'quantity', 'stock']);
      final minCol = _pickCol(cols, ['min_qty', 'reorder_level']);
      final whCol = _pickCol(cols, ['warehouse', 'warehouse_name']);
      final createdCol = _pickCol(cols, ['created_at']);
      final updatedCol = _pickCol(cols, ['updated_at']);

      // إذا كان barcode مفتاحاً أساسياً (db_helper.dart) وتُرك فارغاً نولّد كوداً فريداً
      String effectiveCode = code;
      if (!_isEditing && barcodeIsPk && effectiveCode.isEmpty) {
        final seq =
            (DateTime.now().microsecondsSinceEpoch % 100000000).toString();
        effectiveCode = 'ONX${seq.padLeft(8, '0')}';
      }

      if (effectiveCode.isNotEmpty && codeCol.isNotEmpty) {
        final dup = await db.query(
          'items',
          where: 'LOWER($codeCol) = LOWER(?)',
          whereArgs: [effectiveCode],
        );
        if (dup.isNotEmpty) {
          bool isSameRow = false;
          if (_isEditing) {
            if (cols.contains('id') && widget.existing?['id'] != null) {
              isSameRow = dup.first['id'] == widget.existing?['id'];
            } else {
              final oldCode =
                  '${widget.existing?[codeCol] ?? ''}'.trim().toLowerCase();
              isSameRow = oldCode.isNotEmpty &&
                  oldCode == effectiveCode.toLowerCase();
            }
          }
          if (!isSameRow) {
            if (!mounted) return;
            setState(() {
              _saving = false;
              _errorText = 'الباركود مستخدم مسبقاً لصنف آخر';
            });
            return;
          }
        }
      }

      final _SqlRow values = {};
      if (nameCol.isNotEmpty) values[nameCol] = name;
      if (codeCol.isNotEmpty && (_isEditing || effectiveCode.isNotEmpty)) {
        values[codeCol] = effectiveCode;
      } else if (codeCol.isNotEmpty && !barcodeIsPk) {
        values[codeCol] = effectiveCode;
      }
      if (catCol.isNotEmpty) values[catCol] = cat;
      if (unitCol.isNotEmpty) values[unitCol] = unit;
      if (costCol.isNotEmpty) values[costCol] = cost;
      if (saleCol.isNotEmpty) values[saleCol] = sale;
      if (qtyCol.isNotEmpty) values[qtyCol] = _numOrInt(qty);
      if (minCol.isNotEmpty) values[minCol] = _numOrInt(minQty < 0 ? 15 : minQty);
      if (whCol.isNotEmpty) values[whCol] = _selectedWarehouse;
      if (updatedCol.isNotEmpty) {
        values[updatedCol] = DateTime.now().toIso8601String();
      }

      if (_isEditing) {
        final whereEntry = _resolveItemWhereKey(
          cols,
          widget.existing!,
          nameCol: nameCol,
          codeCol: codeCol,
        );
        if (whereEntry == null) {
          if (!mounted) return;
          setState(() {
            _saving = false;
            _errorText = 'تعذر تحديد مفتاح الصنف للتحديث';
          });
          return;
        }
        await db.update(
          'items',
          values,
          where: '${whereEntry.key} = ?',
          whereArgs: [whereEntry.value],
        );
      } else {
        if (createdCol.isNotEmpty) {
          values[createdCol] = DateTime.now().toIso8601String();
        }
        await db.insert('items', values);
      }

      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _errorText = 'تعذر حفظ الصنف: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final whEntries = _whOptions.map((w) {
      return DropdownMenuItem<String>(value: w, child: Text(w));
    }).toList();

    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: Text(_isEditing ? 'تعديل بيانات الصنف' : 'إضافة صنف جديد'),
        content: SingleChildScrollView(
          child: SizedBox(
            width: 400,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_errorText != null) ...[
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: _tint(AppTheme.dangerRed, 0.12),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: _tint(AppTheme.dangerRed, 0.4),
                      ),
                    ),
                    child: Text(
                      _errorText!,
                      style: const TextStyle(
                        color: AppTheme.dangerRed,
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                TextField(
                  controller: _nameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'اسم الصنف',
                    prefixIcon: Icon(Icons.inventory_2_outlined),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _codeCtrl,
                  decoration: InputDecoration(
                    labelText: 'الباركود / الكود',
                    prefixIcon: const Icon(Icons.qr_code_rounded),
                    suffixIcon: IconButton(
                      tooltip: 'توليد باركود تلقائي',
                      onPressed: _generateBarcode,
                      icon: const Icon(Icons.auto_fix_high_rounded),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _catCtrl,
                        decoration: const InputDecoration(labelText: 'التصنيف'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _unitCtrl,
                        decoration: const InputDecoration(labelText: 'الوحدة'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _costCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'سعر التكلفة (\$)',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _saleCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'سعر البيع (\$)',
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _qtyCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'الرصيد الحالي',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _minCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'حد التنبيه',
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                InputDecorator(
                  decoration: const InputDecoration(
                    labelText: 'المستودع',
                    prefixIcon: Icon(Icons.warehouse_outlined),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      isExpanded: true,
                      isDense: true,
                      value: _selectedWarehouse,
                      items: whEntries,
                      onChanged: (val) {
                        if (val != null) {
                          setState(() => _selectedWarehouse = val);
                        }
                      },
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.of(context).pop(false),
            child: const Text('إلغاء'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryTeal,
              foregroundColor: Colors.white,
            ),
            onPressed: _saving ? null : _save,
            child: Text(_saving ? 'جارٍ الحفظ...' : 'حفظ'),
          ),
        ],
      ),
    );
  }
}

class _WarehouseFormDialog extends StatefulWidget {
  final _JsonMap? existing;

  const _WarehouseFormDialog({required this.existing});

  @override
  State<_WarehouseFormDialog> createState() => _WarehouseFormDialogState();
}

class _WarehouseFormDialogState extends State<_WarehouseFormDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _locCtrl;
  late final TextEditingController _mgrCtrl;
  late final TextEditingController _phoneCtrl;
  late final TextEditingController _notesCtrl;

  bool _saving = false;
  String? _errorText;

  bool get _isEditing => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _nameCtrl = TextEditingController(text: '${e?['name'] ?? ''}');
    _locCtrl = TextEditingController(text: '${e?['location'] ?? ''}');
    _mgrCtrl = TextEditingController(text: '${e?['manager'] ?? ''}');
    _phoneCtrl = TextEditingController(text: '${e?['phone'] ?? ''}');
    _notesCtrl = TextEditingController(text: '${e?['notes'] ?? ''}');
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _locCtrl.dispose();
    _mgrCtrl.dispose();
    _phoneCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      setState(() => _errorText = 'أدخل اسم المستودع');
      return;
    }

    setState(() {
      _saving = true;
      _errorText = null;
    });

    try {
      final db = await DbHelper.instance.database;
      final dup = await db.query(
        'warehouses',
        where: 'LOWER(name) = LOWER(?)',
        whereArgs: [name],
      );
      if (dup.isNotEmpty) {
        if (!_isEditing || dup.first['id'] != widget.existing?['id']) {
          if (!mounted) return;
          setState(() {
            _saving = false;
            _errorText = 'يوجد مستودع مسجل بهذا الاسم مسبقاً';
          });
          return;
        }
      }

      final now = DateTime.now();
      final dateStr =
          '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';

      final _SqlRow values = {
        'name': name,
        'location': _locCtrl.text.trim(),
        'manager': _mgrCtrl.text.trim(),
        'phone': _phoneCtrl.text.trim(),
        'notes': _notesCtrl.text.trim(),
      };

      if (_isEditing) {
        final oldName = '${widget.existing?['name'] ?? ''}'.trim();
        await db.transaction((txn) async {
          await txn.update(
            'warehouses',
            values,
            where: 'id = ?',
            whereArgs: [widget.existing?['id']],
          );
          if (oldName.isNotEmpty && oldName != name) {
            final rawCols = await txn.rawQuery('PRAGMA table_info(items)');
            String whCol = '';
            for (final r in rawCols) {
              final cn = '${r['name'] ?? ''}'.trim();
              if (cn == 'warehouse' || cn == 'warehouse_name') {
                whCol = cn;
                break;
              }
            }
            if (whCol.isNotEmpty) {
              await txn.update(
                'items',
                {whCol: name},
                where: '$whCol = ?',
                whereArgs: [oldName],
              );
            }
          }
        });
      } else {
        values['created_at'] = dateStr;
        await db.insert('warehouses', values);
      }

      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _errorText = 'تعذر حفظ المستودع: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: Text(_isEditing ? 'تعديل المستودع' : 'إضافة مستودع جديد'),
        content: SingleChildScrollView(
          child: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_errorText != null) ...[
                  Text(
                    _errorText!,
                    style: const TextStyle(
                      color: AppTheme.dangerRed,
                      fontWeight: FontWeight.bold,
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                TextField(
                  controller: _nameCtrl,
                  decoration: const InputDecoration(labelText: 'اسم المستودع'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _locCtrl,
                  decoration: const InputDecoration(labelText: 'الموقع / الفرع'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _mgrCtrl,
                  decoration: const InputDecoration(labelText: 'أمين المخزن'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _phoneCtrl,
                  keyboardType: TextInputType.phone,
                  decoration: const InputDecoration(labelText: 'رقم الهاتف'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _notesCtrl,
                  decoration: const InputDecoration(labelText: 'ملاحظات'),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.of(context).pop(false),
            child: const Text('إلغاء'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryTeal,
              foregroundColor: Colors.white,
            ),
            onPressed: _saving ? null : _save,
            child: Text(_saving ? 'جارٍ الحفظ...' : 'حفظ'),
          ),
        ],
      ),
    );
  }
}

class _AdjustmentFormDialog extends StatefulWidget {
  final List<_JsonMap> items;
  final List<String> warehouses;

  const _AdjustmentFormDialog({
    required this.items,
    required this.warehouses,
  });

  @override
  State<_AdjustmentFormDialog> createState() => _AdjustmentFormDialogState();
}

class _AdjustmentFormDialogState extends State<_AdjustmentFormDialog> {
  final _qtyCtrl = TextEditingController(text: '1');
  final _reasonCtrl = TextEditingController();

  int _selectedItemIndex = 0;
  String _adjType = 'إضافة / زيادة';
  late String _selectedWarehouse;
  bool _saving = false;
  String? _errorText;

  static const List<String> _types = [
    'إضافة / زيادة',
    'خصم / عجز',
    'تعيين رصيد فعلي',
  ];

  @override
  void initState() {
    super.initState();
    final firstWh = widget.items.isNotEmpty
        ? '${widget.items.first['warehouse'] ?? widget.items.first['warehouse_name'] ?? ''}'
            .trim()
        : '';
    if (firstWh.isNotEmpty && widget.warehouses.contains(firstWh)) {
      _selectedWarehouse = firstWh;
    } else {
      _selectedWarehouse = widget.warehouses.isNotEmpty
          ? widget.warehouses.first
          : 'المستودع الرئيسي';
    }
  }

  @override
  void dispose() {
    _qtyCtrl.dispose();
    _reasonCtrl.dispose();
    super.dispose();
  }

  double _toDouble(dynamic value) {
    if (value == null) return 0.0;
    if (value is num) return value.toDouble();
    return double.tryParse('$value'.trim()) ?? 0.0;
  }

  Future<void> _save() async {
    final entered = double.tryParse(_qtyCtrl.text.trim()) ?? -1;
    if (entered < 0) {
      setState(() => _errorText = 'أدخل كمية صحيحة غير سالبة');
      return;
    }
    if (_adjType != 'تعيين رصيد فعلي' && entered <= 0) {
      setState(() => _errorText = 'أدخل كمية أكبر من الصفر');
      return;
    }

    final item = widget.items[_selectedItemIndex];
    final itemId = item['id'];
    final itemName = '${item['name'] ?? item['item_name'] ?? 'صنف'}';
    final oldQty = _toDouble(item['qty'] ?? item['quantity'] ?? item['stock']);

    double newQty = oldQty;
    if (_adjType == 'إضافة / زيادة') {
      newQty = oldQty + entered;
    } else if (_adjType == 'خصم / عجز') {
      newQty = oldQty - entered;
      if (newQty < 0) newQty = 0;
    } else {
      newQty = entered;
    }
    final changeQty = newQty - oldQty;

    final now = DateTime.now();
    final m = now.month.toString().padLeft(2, '0');
    final d = now.day.toString().padLeft(2, '0');
    final h = now.hour.toString().padLeft(2, '0');
    final min = now.minute.toString().padLeft(2, '0');
    final suffix =
        (now.millisecondsSinceEpoch % 100000).toString().padLeft(5, '0');
    final refNo = 'ADJ-${now.year}$m$d-$suffix';
    final dateStr = '${now.year}-$m-$d $h:$min';

    setState(() {
      _saving = true;
      _errorText = null;
    });

    try {
      final db = await DbHelper.instance.database;
      await db.transaction((txn) async {
        final rawCols = await txn.rawQuery('PRAGMA table_info(items)');
        final _ColumnSet cols = {};
        for (final r in rawCols) {
          final cn = '${r['name'] ?? ''}'.trim();
          if (cn.isNotEmpty) cols.add(cn);
        }

        String stockCol = '';
        if (cols.contains('qty')) {
          stockCol = 'qty';
        } else if (cols.contains('quantity')) {
          stockCol = 'quantity';
        } else if (cols.contains('stock')) {
          stockCol = 'stock';
        }

        final whereEntry = _resolveItemWhereKey(cols, item);
        if (stockCol.isEmpty || whereEntry == null) {
          throw StateError('تعذر تحديد مفتاح الصنف أو عمود الكمية');
        }

        final _SqlRow upd = {stockCol: _numOrInt(newQty)};
        await txn.update(
          'items',
          upd,
          where: '${whereEntry.key} = ?',
          whereArgs: [whereEntry.value],
        );

        final _SqlRow logRow = {
          'ref_no': refNo,
          'item_id': itemId,
          'item_name': itemName,
          'warehouse_name': _selectedWarehouse,
          'adj_type': _adjType,
          'old_qty': oldQty,
          'change_qty': changeQty,
          'new_qty': newQty,
          'reason': _reasonCtrl.text.trim(),
          'date': dateStr,
        };
        await txn.insert('stock_adjustments', logRow);
      });

      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _errorText = 'تعذر حفظ التسوية: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final itemEntries = widget.items.asMap().entries.map((entry) {
      final idx = entry.key;
      final it = entry.value;
      final nm = '${it['name'] ?? it['item_name'] ?? 'صنف'}';
      final qt = _toDouble(it['qty'] ?? it['quantity'] ?? it['stock']);
      return DropdownMenuItem<int>(
        value: idx,
        child: Text(
          '$nm (المتاح: ${qt == qt.roundToDouble() ? qt.toInt() : qt.toStringAsFixed(2)})',
          overflow: TextOverflow.ellipsis,
        ),
      );
    }).toList();

    final typeEntries = _types.map((t) {
      return DropdownMenuItem<String>(value: t, child: Text(t));
    }).toList();

    final whEntries = widget.warehouses.map((w) {
      return DropdownMenuItem<String>(value: w, child: Text(w));
    }).toList();

    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: const Text('تسوية جردية جديدة'),
        content: SingleChildScrollView(
          child: SizedBox(
            width: 390,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_errorText != null) ...[
                  Text(
                    _errorText!,
                    style: const TextStyle(
                      color: AppTheme.dangerRed,
                      fontWeight: FontWeight.bold,
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                InputDecorator(
                  decoration: const InputDecoration(labelText: 'الصنف'),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<int>(
                      isExpanded: true,
                      isDense: true,
                      value: _selectedItemIndex,
                      items: itemEntries,
                      onChanged: (v) {
                        if (v != null) setState(() => _selectedItemIndex = v);
                      },
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                InputDecorator(
                  decoration: const InputDecoration(labelText: 'نوع التسوية'),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      isExpanded: true,
                      isDense: true,
                      value: _adjType,
                      items: typeEntries,
                      onChanged: (v) {
                        if (v != null) setState(() => _adjType = v);
                      },
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                InputDecorator(
                  decoration: const InputDecoration(labelText: 'المستودع'),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      isExpanded: true,
                      isDense: true,
                      value: _selectedWarehouse,
                      items: whEntries,
                      onChanged: (v) {
                        if (v != null) setState(() => _selectedWarehouse = v);
                      },
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _qtyCtrl,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(
                    labelText: _adjType == 'تعيين رصيد فعلي'
                        ? 'الرصيد الفعلي بعد الجرد'
                        : 'الكمية',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _reasonCtrl,
                  decoration: const InputDecoration(
                    labelText: 'السبب / الملاحظة',
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.of(context).pop(false),
            child: const Text('إلغاء'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryTeal,
              foregroundColor: Colors.white,
            ),
            onPressed: _saving ? null : _save,
            child: Text(_saving ? 'جارٍ التنفيذ...' : 'اعتماد التسوية'),
          ),
        ],
      ),
    );
  }
}

class _TransferFormDialog extends StatefulWidget {
  final List<_JsonMap> items;
  final List<String> warehouses;

  const _TransferFormDialog({
    required this.items,
    required this.warehouses,
  });

  @override
  State<_TransferFormDialog> createState() => _TransferFormDialogState();
}

class _TransferFormDialogState extends State<_TransferFormDialog> {
  final _qtyCtrl = TextEditingController(text: '1');
  final _noteCtrl = TextEditingController();

  int _selectedItemIndex = 0;
  late String _fromWh;
  late String _toWh;
  bool _saving = false;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _fromWh = widget.warehouses.first;
    _toWh = widget.warehouses.length > 1
        ? widget.warehouses[1]
        : widget.warehouses.first;
  }

  @override
  void dispose() {
    _qtyCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  double _toDouble(dynamic value) {
    if (value == null) return 0.0;
    if (value is num) return value.toDouble();
    return double.tryParse('$value'.trim()) ?? 0.0;
  }

  Future<void> _save() async {
    if (_fromWh == _toWh) {
      setState(() => _errorText = 'اختر مستودعاً مستقبلاً مختلفاً عن المصدر');
      return;
    }

    final qty = double.tryParse(_qtyCtrl.text.trim()) ?? -1;
    if (qty <= 0) {
      setState(() => _errorText = 'أدخل كمية تحويل أكبر من الصفر');
      return;
    }

    final item = widget.items[_selectedItemIndex];
    final currentQty =
        _toDouble(item['qty'] ?? item['quantity'] ?? item['stock']);
    if (qty > currentQty) {
      setState(() => _errorText = 'الكمية تتجاوز الرصيد المتاح ($currentQty)');
      return;
    }

    final itemId = item['id'];
    final itemName = '${item['name'] ?? item['item_name'] ?? 'صنف'}';

    final now = DateTime.now();
    final m = now.month.toString().padLeft(2, '0');
    final d = now.day.toString().padLeft(2, '0');
    final h = now.hour.toString().padLeft(2, '0');
    final min = now.minute.toString().padLeft(2, '0');
    final suffix =
        (now.millisecondsSinceEpoch % 100000).toString().padLeft(5, '0');
    final refNo = 'TRF-${now.year}$m$d-$suffix';
    final dateStr = '${now.year}-$m-$d $h:$min';

    setState(() {
      _saving = true;
      _errorText = null;
    });

    try {
      final db = await DbHelper.instance.database;
      await db.transaction((txn) async {
        final _SqlRow logRow = {
          'ref_no': refNo,
          'item_id': itemId,
          'item_name': itemName,
          'from_warehouse': _fromWh,
          'to_warehouse': _toWh,
          'qty': qty,
          'note': _noteCtrl.text.trim(),
          'date': dateStr,
        };
        await txn.insert('stock_transfers', logRow);

        // عند تحويل كامل الرصيد نحدّث موقع المستودع في جدول الأصناف إن وُجد العمود
        if (qty >= currentQty) {
          final rawCols = await txn.rawQuery('PRAGMA table_info(items)');
          final _ColumnSet cols = {};
          String whCol = '';
          for (final r in rawCols) {
            final cn = '${r['name'] ?? ''}'.trim();
            if (cn.isNotEmpty) cols.add(cn);
            if (cn == 'warehouse' || cn == 'warehouse_name') {
              whCol = cn;
            }
          }
          final whereEntry = _resolveItemWhereKey(cols, item);
          if (whCol.isNotEmpty && whereEntry != null) {
            final _SqlRow upd = {whCol: _toWh};
            await txn.update(
              'items',
              upd,
              where: '${whereEntry.key} = ?',
              whereArgs: [whereEntry.value],
            );
          }
        }
      });

      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _errorText = 'تعذر حفظ سند التحويل: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final itemEntries = widget.items.asMap().entries.map((entry) {
      final idx = entry.key;
      final it = entry.value;
      final nm = '${it['name'] ?? it['item_name'] ?? 'صنف'}';
      final qt = _toDouble(it['qty'] ?? it['quantity'] ?? it['stock']);
      return DropdownMenuItem<int>(
        value: idx,
        child: Text(
          '$nm (المتاح: ${qt == qt.roundToDouble() ? qt.toInt() : qt.toStringAsFixed(2)})',
          overflow: TextOverflow.ellipsis,
        ),
      );
    }).toList();

    final whEntries = widget.warehouses.map((w) {
      return DropdownMenuItem<String>(value: w, child: Text(w));
    }).toList();

    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: const Text('سند تحويل بين مستودعات'),
        content: SingleChildScrollView(
          child: SizedBox(
            width: 390,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_errorText != null) ...[
                  Text(
                    _errorText!,
                    style: const TextStyle(
                      color: AppTheme.dangerRed,
                      fontWeight: FontWeight.bold,
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                InputDecorator(
                  decoration: const InputDecoration(labelText: 'الصنف'),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<int>(
                      isExpanded: true,
                      isDense: true,
                      value: _selectedItemIndex,
                      items: itemEntries,
                      onChanged: (v) {
                        if (v != null) setState(() => _selectedItemIndex = v);
                      },
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                InputDecorator(
                  decoration: const InputDecoration(labelText: 'من مستودع'),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      isExpanded: true,
                      isDense: true,
                      value: _fromWh,
                      items: whEntries,
                      onChanged: (v) {
                        if (v != null) setState(() => _fromWh = v);
                      },
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                InputDecorator(
                  decoration: const InputDecoration(labelText: 'إلى مستودع'),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      isExpanded: true,
                      isDense: true,
                      value: _toWh,
                      items: whEntries,
                      onChanged: (v) {
                        if (v != null) setState(() => _toWh = v);
                      },
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _qtyCtrl,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(labelText: 'الكمية المحولة'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _noteCtrl,
                  decoration: const InputDecoration(labelText: 'ملاحظات السند'),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.of(context).pop(false),
            child: const Text('إلغاء'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryTeal,
              foregroundColor: Colors.white,
            ),
            onPressed: _saving ? null : _save,
            child: Text(_saving ? 'جارٍ التنفيذ...' : 'تسجيل التحويل'),
          ),
        ],
      ),
    );
  }
}

class _BarcodePrintDialog extends StatefulWidget {
  final String itemName;
  final String barcodeValue;

  const _BarcodePrintDialog({
    required this.itemName,
    required this.barcodeValue,
  });

  @override
  State<_BarcodePrintDialog> createState() => _BarcodePrintDialogState();
}

class _BarcodePrintDialogState extends State<_BarcodePrintDialog> {
  final _countCtrl = TextEditingController(text: '4');

  @override
  void dispose() {
    _countCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: const Text('طباعة ملصقات الباركود'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'الصنف: ${widget.itemName}',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            Text(
              'رمز الباركود: ${widget.barcodeValue}',
              style: const TextStyle(fontSize: 12),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _countCtrl,
              autofocus: true,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'عدد الملصقات (1 - 100)',
                hintText: 'مثال: 10',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('إلغاء'),
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryTeal,
              foregroundColor: Colors.white,
            ),
            onPressed: () {
              final rawCount = int.tryParse(_countCtrl.text.trim()) ?? 1;
              Navigator.of(context).pop(rawCount.clamp(1, 100));
            },
            icon: const Icon(Icons.print_rounded, size: 17),
            label: const Text('طباعة'),
          ),
        ],
      ),
    );
  }
}
