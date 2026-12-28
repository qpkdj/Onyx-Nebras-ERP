import 'package:flutter/material.dart';
import 'package:flutter/services.dart'
    show rootBundle, Clipboard, ClipboardData;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:sqflite/sqflite.dart' show ConflictAlgorithm, DatabaseExecutor;
import '../theme/app_theme.dart';
import '../database/db_helper.dart';
import '../widgets/barcode_scanner_dialog.dart';

typedef _JsonMap = Map<String, dynamic>;
typedef _SqlRow = Map<String, Object?>;
typedef _ColumnSet = Set<String>;

final RegExp _asciiBarcodeRegex = RegExp(r'^[\x21-\x7E]+$');
final RegExp _code128TextRegex = RegExp(r'^[\x20-\x7E]+$');
final RegExp _digits13Regex = RegExp(r'^\d{13}$');

Color _tint(Color color, double opacity) {
  final alpha = (opacity * 255).round().clamp(0, 255).toInt();
  return color.withAlpha(alpha);
}

Object _numOrInt(double value) {
  if (value.isFinite && value == value.roundToDouble()) {
    return value.toInt();
  }
  return value;
}

String _formatQtyValue(double qty) {
  if (qty == qty.roundToDouble()) return '${qty.toInt()}';
  return qty.toStringAsFixed(2);
}

String _pickColumn(_ColumnSet cols, List<String> candidates) {
  for (final c in candidates) {
    if (cols.contains(c)) return c;
  }
  return '';
}

String _formatDateCompact(DateTime dt) {
  final m = dt.month.toString().padLeft(2, '0');
  final d = dt.day.toString().padLeft(2, '0');
  return '${dt.year}$m$d';
}

String _formatDateTimeNow() {
  final now = DateTime.now();
  final m = now.month.toString().padLeft(2, '0');
  final d = now.day.toString().padLeft(2, '0');
  final h = now.hour.toString().padLeft(2, '0');
  final min = now.minute.toString().padLeft(2, '0');
  return '${now.year}-$m-$d $h:$min';
}

int _ean13CheckDigit(String first12) {
  int sum = 0;
  for (int i = 0; i < 12; i++) {
    final digit = int.parse(first12[i]);
    sum += (i % 2 == 0) ? digit : digit * 3;
  }
  return (10 - (sum % 10)) % 10;
}

bool _isValidEan13(String code) {
  if (!_digits13Regex.hasMatch(code)) return false;
  return int.parse(code[12]) == _ean13CheckDigit(code.substring(0, 12));
}

String _sanitizeAsciiPrefix(String raw, {String fallback = 'SN'}) {
  final cleaned = raw
      .trim()
      .toUpperCase()
      .replaceAll(RegExp(r'[^A-Z0-9-]'), '')
      .replaceAll(RegExp(r'-+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  if (cleaned.isEmpty) return fallback;
  return cleaned.length > 10 ? cleaned.substring(0, 10) : cleaned;
}

bool _itemMatchesWarehouseStock(_JsonMap wsRow, _JsonMap item) {
  final itemId = item['id'];
  final rItemId = wsRow['item_id'];
  if (itemId != null && rItemId != null) {
    return itemId == rItemId;
  }
  final itemCode = '${item['barcode'] ?? item['code'] ?? item['sku'] ?? ''}'
      .trim()
      .toLowerCase();
  final rCode = '${wsRow['item_barcode'] ?? ''}'.trim().toLowerCase();
  if (itemCode.isNotEmpty && rCode.isNotEmpty) {
    return itemCode == rCode;
  }
  final rawItemName = '${item['name'] ?? item['item_name'] ?? 'صنف'}'.trim();
  final itemName = (rawItemName.isEmpty ? 'صنف' : rawItemName).toLowerCase();
  final rName = '${wsRow['item_name'] ?? ''}'.trim().toLowerCase();
  return rName == itemName;
}

double? _lookupWarehouseQty(
  List<_JsonMap> stocks,
  _JsonMap item,
  String warehouseName,
) {
  for (final ws in stocks) {
    if ('${ws['warehouse_name'] ?? ''}'.trim() == warehouseName &&
        _itemMatchesWarehouseStock(ws, item)) {
      final raw = ws['qty'];
      if (raw is num) return raw.toDouble();
      return double.tryParse('$raw'.trim()) ?? 0.0;
    }
  }
  return null;
}

double _availableInWarehouse(
  List<_JsonMap> stocks,
  _JsonMap item,
  String warehouseName,
) {
  final explicit = _lookupWarehouseQty(stocks, item, warehouseName);
  if (explicit != null) return explicit;
  final hasAny = stocks.any((ws) => _itemMatchesWarehouseStock(ws, item));
  if (hasAny) return 0.0;
  final defaultWh =
      '${item['warehouse'] ?? item['warehouse_name'] ?? 'المستودع الرئيسي'}'
          .trim();
  final effectiveWh = defaultWh.isEmpty ? 'المستودع الرئيسي' : defaultWh;
  if (effectiveWh == warehouseName) {
    final raw = item['qty'] ?? item['quantity'] ?? item['stock'];
    if (raw is num) return raw.toDouble();
    return double.tryParse('$raw'.trim()) ?? 0.0;
  }
  return 0.0;
}

Future<_ColumnSet> _readTableColumns(
  DatabaseExecutor db,
  String tableName,
) async {
  final _ColumnSet cols = {};
  try {
    final rows = await db.rawQuery('PRAGMA table_info($tableName)');
    for (final r in rows) {
      final colName = '${r['name'] ?? ''}'.trim();
      if (colName.isNotEmpty) cols.add(colName);
    }
  } catch (_) {
    return cols;
  }
  return cols;
}

Future<String> _generateUniqueBarcodeDb(
  DatabaseExecutor db, {
  bool ean13 = false,
}) async {
  if (ean13) {
    return DbHelper.instance.generateNextEan13Barcode(executor: db);
  }
  return DbHelper.instance.generateNextSequentialCode(
    prefix: 'ONX',
    executor: db,
  );
}

Future<List<String>> _generateUniqueSerialsBatchDb(
  DatabaseExecutor db, {
  required int count,
  required String prefix,
}) async {
  return DbHelper.instance.generateNextSerialNumbers(
    count: count,
    prefix: prefix,
    executor: db,
  );
}

Future<int> _insertSerialBatchDb(
  DatabaseExecutor db, {
  required List<String> serials,
  required Object? itemId,
  required String itemBarcode,
  required String itemName,
  required String warehouseName,
  String status = 'متاح',
  String note = '',
}) async {
  int inserted = 0;
  final nowStr = _formatDateTimeNow();
  for (final sn in serials) {
    final _SqlRow row = {
      'item_id': itemId,
      'item_barcode': itemBarcode,
      'item_name': itemName,
      'serial_no': sn,
      'warehouse_name': warehouseName,
      'status': status,
      'note': note,
      'created_at': nowStr,
    };
    final res = await db.insert(
      'item_serials',
      row,
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
    if (res > 0) inserted++;
  }
  return inserted;
}

Future<bool> _hasAnyWarehouseStockForItemDb(
  DatabaseExecutor db, {
  required Object? itemId,
  required String itemBarcode,
  required String itemName,
}) async {
  final List<_SqlRow> rows;
  if (itemId != null) {
    rows = await db.query(
      'warehouse_stock',
      columns: ['id'],
      where: 'item_id = ?',
      whereArgs: [itemId],
      limit: 1,
    );
  } else if (itemBarcode.isNotEmpty) {
    rows = await db.query(
      'warehouse_stock',
      columns: ['id'],
      where: 'LOWER(item_barcode) = LOWER(?)',
      whereArgs: [itemBarcode],
      limit: 1,
    );
  } else {
    rows = await db.query(
      'warehouse_stock',
      columns: ['id'],
      where: 'LOWER(item_name) = LOWER(?)',
      whereArgs: [itemName],
      limit: 1,
    );
  }
  return rows.isNotEmpty;
}

Future<double?> _readWarehouseStockQtyDb(
  DatabaseExecutor db, {
  required Object? itemId,
  required String itemBarcode,
  required String itemName,
  required String warehouseName,
}) async {
  final List<_SqlRow> rows;
  if (itemId != null) {
    rows = await db.query(
      'warehouse_stock',
      columns: ['qty'],
      where: 'item_id = ? AND warehouse_name = ?',
      whereArgs: [itemId, warehouseName],
      limit: 1,
    );
  } else if (itemBarcode.isNotEmpty) {
    rows = await db.query(
      'warehouse_stock',
      columns: ['qty'],
      where: 'LOWER(item_barcode) = LOWER(?) AND warehouse_name = ?',
      whereArgs: [itemBarcode, warehouseName],
      limit: 1,
    );
  } else {
    rows = await db.query(
      'warehouse_stock',
      columns: ['qty'],
      where: 'LOWER(item_name) = LOWER(?) AND warehouse_name = ?',
      whereArgs: [itemName, warehouseName],
      limit: 1,
    );
  }
  if (rows.isEmpty) return null;
  final raw = rows.first['qty'];
  if (raw is num) return raw.toDouble();
  return double.tryParse('$raw'.trim()) ?? 0.0;
}

Future<void> _upsertWarehouseStockQtyDb(
  DatabaseExecutor db, {
  required Object? itemId,
  required String itemBarcode,
  required String itemName,
  required String warehouseName,
  required double qty,
}) async {
  final safeQty = qty < 0 ? 0.0 : qty;
  final nowStr = _formatDateTimeNow();

  final List<_SqlRow> existing;
  if (itemId != null) {
    existing = await db.query(
      'warehouse_stock',
      columns: ['id'],
      where: 'item_id = ? AND warehouse_name = ?',
      whereArgs: [itemId, warehouseName],
      limit: 1,
    );
  } else if (itemBarcode.isNotEmpty) {
    existing = await db.query(
      'warehouse_stock',
      columns: ['id'],
      where: 'LOWER(item_barcode) = LOWER(?) AND warehouse_name = ?',
      whereArgs: [itemBarcode, warehouseName],
      limit: 1,
    );
  } else {
    existing = await db.query(
      'warehouse_stock',
      columns: ['id'],
      where: 'LOWER(item_name) = LOWER(?) AND warehouse_name = ?',
      whereArgs: [itemName, warehouseName],
      limit: 1,
    );
  }

  if (existing.isNotEmpty) {
    await db.update(
      'warehouse_stock',
      {
        'item_barcode': itemBarcode,
        'item_name': itemName,
        'qty': safeQty,
        'updated_at': nowStr,
      },
      where: 'id = ?',
      whereArgs: [existing.first['id']],
    );
  } else {
    final _SqlRow row = {
      'item_id': itemId,
      'item_barcode': itemBarcode,
      'item_name': itemName,
      'warehouse_name': warehouseName,
      'qty': safeQty,
      'updated_at': nowStr,
    };
    await db.insert('warehouse_stock', row);
  }
}

Future<double> _sumWarehouseStockForItemDb(
  DatabaseExecutor db, {
  required Object? itemId,
  required String itemBarcode,
  required String itemName,
}) async {
  final List<_SqlRow> rows;
  if (itemId != null) {
    rows = await db.query(
      'warehouse_stock',
      columns: ['qty'],
      where: 'item_id = ?',
      whereArgs: [itemId],
    );
  } else if (itemBarcode.isNotEmpty) {
    rows = await db.query(
      'warehouse_stock',
      columns: ['qty'],
      where: 'LOWER(item_barcode) = LOWER(?)',
      whereArgs: [itemBarcode],
    );
  } else {
    rows = await db.query(
      'warehouse_stock',
      columns: ['qty'],
      where: 'LOWER(item_name) = LOWER(?)',
      whereArgs: [itemName],
    );
  }
  double total = 0.0;
  for (final r in rows) {
    final raw = r['qty'];
    total +=
        raw is num ? raw.toDouble() : (double.tryParse('$raw'.trim()) ?? 0.0);
  }
  return total;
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

class _BarcodePrintRequest {
  final bool printSerials;
  final int count;
  final bool includeItemSerial;
  final List<String> serials;

  const _BarcodePrintRequest({
    required this.printSerials,
    required this.count,
    required this.includeItemSerial,
    required this.serials,
  });
}

class InventoryScreen extends StatefulWidget {
  const InventoryScreen({super.key});

  @override
  State<InventoryScreen> createState() => _InventoryScreenState();
}

class _InventoryScreenState extends State<InventoryScreen> {
  final _searchCtrl = TextEditingController();
  final _serialSearchCtrl = TextEditingController();

  static pw.Font? _pdfRegularFont;
  static pw.Font? _pdfBoldFont;
  static bool _pdfFontsChecked = false;
  static final RegExp _arabicRegex = RegExp(r'[\u0600-\u06FF]');

  // 0: الأصناف، 1: المستودعات، 2: التسويات، 3: التحويلات، 4: الأرقام التسلسلية
  int _activeTab = 0;
  bool _loading = true;
  String _itemQuery = '';
  String _stockFilter = 'الكل';
  String _serialQuery = '';
  String _serialStatusFilter = 'الكل';

  List<_JsonMap> _items = [];
  List<_JsonMap> _warehouses = [];
  List<_JsonMap> _adjustments = [];
  List<_JsonMap> _transfers = [];
  List<_JsonMap> _serials = [];
  List<_JsonMap> _warehouseStocks = [];

  static const List<String> _stockFilters = [
    'الكل',
    'متوفر',
    'قريب النفاد',
    'نفد',
  ];

  static const List<String> _serialStatusFilters = [
    'الكل',
    'متاح',
    'مباع',
    'تالف',
    'مرتجع',
  ];

  @override
  void initState() {
    super.initState();
    _loadAll();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _serialSearchCtrl.dispose();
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

  static pw.Barcode _selectPdfBarcode(String data) {
    if (_isValidEan13(data)) return pw.Barcode.ean13();
    return pw.Barcode.code128();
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

  String _formatQty(double qty) => _formatQtyValue(qty);

  String _itemName(_JsonMap item) {
    final name = '${item['name'] ?? item['item_name'] ?? 'صنف'}'.trim();
    return name.isEmpty ? 'صنف' : name;
  }

  String _itemCode(_JsonMap item) {
    return '${item['barcode'] ?? item['code'] ?? item['sku'] ?? ''}'.trim();
  }

  String _itemSerial(_JsonMap item) {
    return '${item['serial_number'] ?? item['serial'] ?? item['imei'] ?? ''}'
        .trim();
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
    if (raw.isNotEmpty && _code128TextRegex.hasMatch(raw)) return raw;
    final id = item['id'];
    if (id != null) return 'ITEM-$id';
    final hash = _itemName(item).hashCode.abs().toString();
    return 'ITEM-${hash.length > 6 ? hash.substring(0, 6) : hash}';
  }

  String _pdfSafeText(String raw, String fallback) {
    final cleaned = raw.replaceAll(RegExp(r'[^\x20-\x7E]'), '').trim();
    return cleaned.isEmpty ? fallback : cleaned;
  }

  bool _serialBelongsToItem(_JsonMap serialRow, _JsonMap item) {
    final itemId = item['id'];
    final sItemId = serialRow['item_id'];
    if (itemId != null && sItemId != null && itemId == sItemId) {
      return true;
    }
    final itemCode = _itemCode(item).toLowerCase();
    final sCode = '${serialRow['item_barcode'] ?? ''}'.trim().toLowerCase();
    if (itemCode.isNotEmpty && sCode.isNotEmpty && itemCode == sCode) {
      return true;
    }
    if (itemId == null && itemCode.isEmpty) {
      return '${serialRow['item_name'] ?? ''}'.trim().toLowerCase() ==
          _itemName(item).toLowerCase();
    }
    return false;
  }

  List<_JsonMap> _serialsForItem(_JsonMap item) {
    return _serials.where((s) => _serialBelongsToItem(s, item)).toList();
  }

  String _itemWarehouseSummary(_JsonMap item) {
    final parts = <String>[];
    for (final ws in _warehouseStocks) {
      if (_itemMatchesWarehouseStock(ws, item)) {
        final q = _toDouble(ws['qty']);
        final wh = '${ws['warehouse_name'] ?? ''}'.trim();
        if (wh.isNotEmpty && q > 0) {
          parts.add('$wh: ${_formatQty(q)}');
        }
      }
    }
    if (parts.isNotEmpty) return parts.join(' | ');
    return _itemWarehouse(item);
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
        serial_number TEXT DEFAULT '',
        category TEXT DEFAULT 'عام',
        unit TEXT DEFAULT 'حبة',
        cost_price REAL NOT NULL DEFAULT 0,
        sale_price REAL NOT NULL DEFAULT 0,
        qty REAL NOT NULL DEFAULT 0,
        min_qty REAL NOT NULL DEFAULT 15,
        warehouse TEXT DEFAULT 'المستودع الرئيسي'
      )
    ''');

    final itemCols = await _readTableColumns(db, 'items');
    if (itemCols.isNotEmpty) {
      await _addColumnIfMissing(
        db,
        itemCols,
        'items',
        'barcode',
        "TEXT DEFAULT ''",
      );
      await _addColumnIfMissing(
        db,
        itemCols,
        'items',
        'serial_number',
        "TEXT DEFAULT ''",
      );
      await _addColumnIfMissing(
        db,
        itemCols,
        'items',
        'category',
        "TEXT DEFAULT 'عام'",
      );
      await _addColumnIfMissing(
        db,
        itemCols,
        'items',
        'unit',
        "TEXT DEFAULT 'حبة'",
      );
      await _addColumnIfMissing(
        db,
        itemCols,
        'items',
        'cost_price',
        'REAL NOT NULL DEFAULT 0',
      );
      await _addColumnIfMissing(
        db,
        itemCols,
        'items',
        'min_qty',
        'REAL NOT NULL DEFAULT 15',
      );
      await _addColumnIfMissing(
        db,
        itemCols,
        'items',
        'warehouse',
        "TEXT DEFAULT 'المستودع الرئيسي'",
      );
    }

    await db.execute('''
      CREATE TABLE IF NOT EXISTS item_serials (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        item_id INTEGER,
        item_barcode TEXT DEFAULT '',
        item_name TEXT NOT NULL,
        serial_no TEXT UNIQUE NOT NULL,
        warehouse_name TEXT DEFAULT 'المستودع الرئيسي',
        status TEXT DEFAULT 'متاح',
        note TEXT DEFAULT '',
        created_at TEXT NOT NULL
      )
    ''');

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
      CREATE TABLE IF NOT EXISTS warehouse_stock (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        item_id INTEGER,
        item_barcode TEXT DEFAULT '',
        item_name TEXT NOT NULL,
        warehouse_name TEXT NOT NULL,
        qty REAL NOT NULL DEFAULT 0,
        updated_at TEXT NOT NULL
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
        'created_at': _formatDateTimeNow(),
      };
      await db.insert(
        'warehouses',
        mainWh,
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    }

    final wsCountRes = await db.rawQuery(
      'SELECT COUNT(*) as c FROM warehouse_stock',
    );
    final wsCount = wsCountRes.isEmpty
        ? 0
        : ((_toMap(wsCountRes.first)['c'] as num?)?.toInt() ?? 0);

    if (wsCount == 0 && itemCols.isNotEmpty) {
      final nameCol = _pickColumn(itemCols, ['name', 'item_name']);
      final codeCol = _pickColumn(itemCols, ['barcode', 'code', 'sku']);
      final qtyCol = _pickColumn(itemCols, ['qty', 'quantity', 'stock']);
      final whCol = _pickColumn(itemCols, ['warehouse', 'warehouse_name']);
      if (nameCol.isNotEmpty && qtyCol.isNotEmpty) {
        final existingItems = await db.query('items');
        for (final raw in existingItems) {
          final it = _toMap(raw);
          final name = '${it[nameCol] ?? 'صنف'}'.trim();
          final bc = codeCol.isNotEmpty ? '${it[codeCol] ?? ''}'.trim() : '';
          final wh = whCol.isNotEmpty ? '${it[whCol] ?? ''}'.trim() : '';
          final qty = _toDouble(it[qtyCol]);
          await _upsertWarehouseStockQtyDb(
            db,
            itemId: itemCols.contains('id') ? it['id'] : null,
            itemBarcode: bc,
            itemName: name.isEmpty ? 'صنف' : name,
            warehouseName: wh.isEmpty ? 'المستودع الرئيسي' : wh,
            qty: qty,
          );
        }
      }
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
      final rawSerials = await db.query('item_serials', orderBy: 'id DESC');
      final rawWhStocks = await db.query('warehouse_stock');

      final List<_JsonMap> items = rawItems.map(_toMap).toList();
      final List<_JsonMap> warehouses = rawWarehouses.map(_toMap).toList();
      final List<_JsonMap> adjustments = rawAdj.map(_toMap).toList();
      final List<_JsonMap> transfers = rawTransfers.map(_toMap).toList();
      final List<_JsonMap> serials = rawSerials.map(_toMap).toList();
      final List<_JsonMap> warehouseStocks = rawWhStocks.map(_toMap).toList();

      if (!mounted) return;
      setState(() {
        _items = items;
        _warehouses = warehouses;
        _adjustments = adjustments;
        _transfers = transfers;
        _serials = serials;
        _warehouseStocks = warehouseStocks;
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
      if (_itemQty(it) <= _itemMinQty(it)) count++;
    }
    return count;
  }

  int get _missingBarcodeCount {
    int count = 0;
    for (final it in _items) {
      if (_itemCode(it).isEmpty) count++;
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
          '${_itemName(it)} ${_itemCode(it)} ${_itemSerial(it)} ${_itemCategory(it)} ${_itemWarehouse(it)} ${_itemWarehouseSummary(it)}'
              .toLowerCase();
      if (hay.contains(q)) return true;

      for (final s in _serials) {
        if (_serialBelongsToItem(s, it) &&
            '${s['serial_no'] ?? ''}'.toLowerCase().contains(q)) {
          return true;
        }
      }
      return false;
    }).toList();
  }

  List<_JsonMap> get _filteredSerials {
    final q = _serialQuery.trim().toLowerCase();
    return _serials.where((s) {
      final status = '${s['status'] ?? 'متاح'}'.trim();
      if (_serialStatusFilter != 'الكل' && status != _serialStatusFilter) {
        return false;
      }
      if (q.isEmpty) return true;
      final hay =
          '${s['serial_no'] ?? ''} ${s['item_name'] ?? ''} ${s['item_barcode'] ?? ''} ${s['warehouse_name'] ?? ''} ${s['note'] ?? ''}'
              .toLowerCase();
      return hay.contains(q);
    }).toList();
  }

  Future<void> _generateMissingBarcodesForAllItems() async {
    final missing = _items.where((it) => _itemCode(it).isEmpty).toList();
    if (missing.isEmpty) {
      _showSnack('جميع الأصناف الحالية تحتوي على باركود بالفعل.');
      return;
    }

    final useEan13 = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('توليد باركود للأصناف الناقصة'),
          content: Text(
            'تم العثور على (${missing.length}) صنف بدون باركود.\nاختر نوع الباركود المطلوب توليده تلقائياً وحفظه:',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('إلغاء'),
            ),
            OutlinedButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('EAN-13 (13 رقماً)'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primaryTeal,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Code128 (ONX-00001)'),
            ),
          ],
        ),
      ),
    );

    if (useEan13 == null) return;

    try {
      final db = await DbHelper.instance.database;
      int updated = 0;

      await db.transaction((txn) async {
        final cols = await _readTableColumns(txn, 'items');
        final codeCol = _pickColumn(cols, ['barcode', 'code', 'sku']);
        final nameCol = _pickColumn(cols, ['name', 'item_name']);
        if (codeCol.isEmpty) {
          throw StateError('عمود الباركود غير موجود في جدول الأصناف.');
        }

        for (final it in missing) {
          final whereEntry = _resolveItemWhereKey(
            cols,
            it,
            nameCol: nameCol,
            codeCol: codeCol,
          );
          if (whereEntry == null) continue;

          final newCode = await _generateUniqueBarcodeDb(
            txn,
            ean13: useEan13,
          );
          final affected = await txn.update(
            'items',
            {codeCol: newCode},
            where: '${whereEntry.key} = ?',
            whereArgs: [whereEntry.value],
          );
          if (affected > 0) {
            if (cols.contains('id') && it['id'] != null) {
              await txn.update(
                'warehouse_stock',
                {'item_barcode': newCode},
                where: 'item_id = ?',
                whereArgs: [it['id']],
              );
            } else {
              await txn.update(
                'warehouse_stock',
                {'item_barcode': newCode},
                where: 'LOWER(item_name) = LOWER(?)',
                whereArgs: [_itemName(it)],
              );
            }
            updated++;
          }
        }
      });

      await _loadAll();
      _showSnack('تم توليد وحفظ ($updated) باركود جديد بنجاح.');
    } catch (e) {
      _showSnack('تعذر توليد الباركودات: $e', isError: true);
    }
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
            ? 'تمت إضافة الصنف وتوليد الباركود بنجاح'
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
      final cols = await _readTableColumns(db, 'items');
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

      final itemId = item['id'];
      final itemCode = _itemCode(item);
      if (cols.contains('id') && itemId != null) {
        await db.delete(
          'warehouse_stock',
          where: 'item_id = ?',
          whereArgs: [itemId],
        );
      } else if (itemCode.isNotEmpty) {
        await db.delete(
          'warehouse_stock',
          where: 'LOWER(item_barcode) = LOWER(?)',
          whereArgs: [itemCode],
        );
      } else {
        await db.delete(
          'warehouse_stock',
          where: 'LOWER(item_name) = LOWER(?)',
          whereArgs: [name],
        );
      }

      await _loadAll();
      _showSnack('تم حذف الصنف بنجاح');
    } catch (e) {
      _showSnack('تعذر حذف الصنف: $e', isError: true);
    }
  }

  Future<void> _openBatchSerialDialog({_JsonMap? initialItem}) async {
    if (_items.isEmpty) {
      _showSnack(
        'أضف صنفاً واحداً على الأقل قبل توليد الأرقام التسلسلية',
        isError: true,
      );
      return;
    }
    final createdCount = await showDialog<int>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _BatchSerialGeneratorDialog(
        items: _items,
        warehouses: _warehouseNames,
        initialItem: initialItem,
        existingSerialsCountOf: (it) => _serialsForItem(it).length,
      ),
    );
    if (createdCount != null && createdCount > 0) {
      await _loadAll();
      _showSnack('تم توليد وحفظ ($createdCount) رقم تسلسلي بنجاح.');
    }
  }

  Future<void> _openSingleSerialDialog({_JsonMap? initialItem}) async {
    if (_items.isEmpty) {
      _showSnack('أضف صنفاً واحداً على الأقل أولاً', isError: true);
      return;
    }
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _AddSingleSerialDialog(
        items: _items,
        warehouses: _warehouseNames,
        initialItem: initialItem,
      ),
    );
    if (saved == true) {
      await _loadAll();
      _showSnack('تم حفظ الرقم التسلسلي / IMEI بنجاح.');
    }
  }

  Future<void> _updateSerialStatus(_JsonMap serialRow, String newStatus) async {
    try {
      final db = await DbHelper.instance.database;
      await db.update(
        'item_serials',
        {'status': newStatus},
        where: 'id = ?',
        whereArgs: [serialRow['id']],
      );
      await _loadAll();
      _showSnack('تم تحديث حالة الرقم التسلسلي إلى ($newStatus)');
    } catch (e) {
      _showSnack('تعذر تحديث الحالة: $e', isError: true);
    }
  }

  Future<void> _deleteSerial(_JsonMap serialRow) async {
    final sn = '${serialRow['serial_no'] ?? ''}';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('حذف الرقم التسلسلي'),
          content: Text('هل تريد حذف الرقم التسلسلي "$sn"؟'),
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
        'item_serials',
        where: 'id = ?',
        whereArgs: [serialRow['id']],
      );
      await _loadAll();
      _showSnack('تم حذف الرقم التسلسلي');
    } catch (e) {
      _showSnack('تعذر حذف الرقم التسلسلي: $e', isError: true);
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
    final name = '${wh['name'] ?? ''}'.trim();
    double qtyInWh = 0.0;
    for (final ws in _warehouseStocks) {
      if ('${ws['warehouse_name'] ?? ''}'.trim() == name) {
        qtyInWh += _toDouble(ws['qty']);
      }
    }
    for (final it in _items) {
      final hasWsRow = _warehouseStocks.any(
        (ws) => _itemMatchesWarehouseStock(ws, it),
      );
      if (!hasWsRow && _itemWarehouse(it) == name) {
        qtyInWh += _itemQty(it);
      }
    }
    if (qtyInWh > 0) {
      _showSnack(
        'لا يمكن حذف المستودع "$name" لوجود رصيد (${_formatQty(qtyInWh)}) بداخله — حوّل الأصناف أولاً',
        isError: true,
      );
      return;
    }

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
      await db.transaction((txn) async {
        await txn.delete('warehouses', where: 'id = ?', whereArgs: [id]);
        await txn.delete(
          'warehouse_stock',
          where: 'warehouse_name = ? AND qty <= 0',
          whereArgs: [name],
        );
      });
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
        warehouseStocks: _warehouseStocks,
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
        warehouseStocks: _warehouseStocks,
      ),
    );
    if (saved == true) {
      await _loadAll();
      _showSnack('تم تسجيل سند التحويل المخزني وتحديث أرصدة المستودعات بنجاح');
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
    final itemSerials = _serialsForItem(item)
        .map((s) => '${s['serial_no'] ?? ''}'.trim())
        .where((sn) => sn.isNotEmpty && _code128TextRegex.hasMatch(sn))
        .toList();

    final req = await showDialog<_BarcodePrintRequest>(
      context: context,
      builder: (ctx) => _BarcodePrintDialog(
        itemName: _itemName(item),
        barcodeValue: _safeAsciiBarcode(item),
        itemSerial: _itemSerial(item),
        availableSerials: itemSerials,
      ),
    );
    if (req == null) return;

    if (req.printSerials && req.serials.isNotEmpty) {
      await _printSerialLabelsPdf(
        req.serials.map((sn) {
          return <String, dynamic>{
            'serial_no': sn,
            'item_name': _itemName(item),
            'item_barcode': _safeAsciiBarcode(item),
            'price': _itemSalePrice(item),
          };
        }).toList(),
        fileTag: _safeAsciiBarcode(item),
      );
      return;
    }

    await _printBarcodeLabelsPdf(
      item,
      req.count,
      includeItemSerial: req.includeItemSerial,
    );
  }

  Future<void> _printBarcodeLabelsPdf(
    _JsonMap item,
    int count, {
    bool includeItemSerial = false,
  }) async {
    try {
      await _loadPdfFontsIfAvailable();
      final baseFont = _pdfRegularFont ?? _pdfBoldFont;
      final boldFont = _pdfBoldFont ?? _pdfRegularFont;
      final hasArabicFont = baseFont != null;
      final theme = baseFont != null
          ? pw.ThemeData.withFont(base: baseFont, bold: boldFont ?? baseFont)
          : null;

      final safeCount = count.clamp(1, 100).toInt();
      final code = _safeAsciiBarcode(item);
      final rawName = _itemName(item);
      final labelName = hasArabicFont
          ? rawName
          : _pdfSafeText(rawName, 'Item #${item['id'] ?? code}');
      final price = _itemSalePrice(item);
      final sn = _itemSerial(item);
      final showSn =
          includeItemSerial && sn.isNotEmpty && _code128TextRegex.hasMatch(sn);

      final doc = pw.Document();
      const labelFormat = PdfPageFormat(
        58 * PdfPageFormat.mm,
        34 * PdfPageFormat.mm,
        marginAll: 2.2 * PdfPageFormat.mm,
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
                      fontSize: 6.2,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                  pw.SizedBox(height: 1),
                  pw.Text(
                    labelName,
                    maxLines: 1,
                    textDirection: _textDir(
                      labelName,
                      hasArabicFont: hasArabicFont,
                    ),
                    style: pw.TextStyle(
                      fontSize: 7.8,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                  pw.SizedBox(height: 2),
                  pw.BarcodeWidget(
                    barcode: _selectPdfBarcode(code),
                    data: code,
                    width: 45 * PdfPageFormat.mm,
                    height: showSn
                        ? 9.5 * PdfPageFormat.mm
                        : 11.5 * PdfPageFormat.mm,
                    drawText: false,
                  ),
                  pw.SizedBox(height: 1),
                  pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    children: [
                      pw.Text(code, style: const pw.TextStyle(fontSize: 6.6)),
                      pw.Text(
                        '\$${price.toStringAsFixed(2)}',
                        style: pw.TextStyle(
                          fontSize: 8.2,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                  if (showSn) ...[
                    pw.SizedBox(height: 1),
                    pw.Text(
                      'S/N: $sn',
                      maxLines: 1,
                      style: const pw.TextStyle(fontSize: 5.8),
                    ),
                  ],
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

  Future<void> _printSerialLabelsPdf(
    List<_JsonMap> serialEntries, {
    String fileTag = 'serials',
  }) async {
    final validEntries = serialEntries.where((e) {
      final sn = '${e['serial_no'] ?? ''}'.trim();
      return sn.isNotEmpty && _code128TextRegex.hasMatch(sn);
    }).take(200).toList();

    if (validEntries.isEmpty) {
      _showSnack('لا توجد أرقام تسلسلية صالحة للطباعة (ASCII).', isError: true);
      return;
    }

    try {
      await _loadPdfFontsIfAvailable();
      final baseFont = _pdfRegularFont ?? _pdfBoldFont;
      final boldFont = _pdfBoldFont ?? _pdfRegularFont;
      final hasArabicFont = baseFont != null;
      final theme = baseFont != null
          ? pw.ThemeData.withFont(base: baseFont, bold: boldFont ?? baseFont)
          : null;

      final doc = pw.Document();
      const labelFormat = PdfPageFormat(
        58 * PdfPageFormat.mm,
        34 * PdfPageFormat.mm,
        marginAll: 2.2 * PdfPageFormat.mm,
      );

      for (final entry in validEntries) {
        final sn = '${entry['serial_no'] ?? ''}'.trim();
        final rawName = '${entry['item_name'] ?? 'Item'}'.trim();
        final labelName =
            hasArabicFont ? rawName : _pdfSafeText(rawName, 'Item');
        final itemCode = '${entry['item_barcode'] ?? ''}'.trim();
        final price = _toDouble(entry['price']);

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
                    'ONYX NEBRAS ERP  •  SERIAL',
                    style: pw.TextStyle(
                      fontSize: 5.8,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                  pw.SizedBox(height: 1),
                  pw.Text(
                    labelName,
                    maxLines: 1,
                    textDirection: _textDir(
                      labelName,
                      hasArabicFont: hasArabicFont,
                    ),
                    style: pw.TextStyle(
                      fontSize: 7.5,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                  pw.SizedBox(height: 2),
                  pw.BarcodeWidget(
                    barcode: pw.Barcode.code128(),
                    data: sn,
                    width: 46 * PdfPageFormat.mm,
                    height: 11 * PdfPageFormat.mm,
                    drawText: false,
                  ),
                  pw.SizedBox(height: 1),
                  pw.Text(
                    'S/N: $sn',
                    maxLines: 1,
                    style: pw.TextStyle(
                      fontSize: 6.8,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                  if (itemCode.isNotEmpty || price > 0) ...[
                    pw.SizedBox(height: 1),
                    pw.Row(
                      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                      children: [
                        pw.Text(
                          itemCode.isNotEmpty ? 'SKU: $itemCode' : '',
                          style: const pw.TextStyle(fontSize: 5.8),
                        ),
                        pw.Text(
                          price > 0 ? '\$${price.toStringAsFixed(2)}' : '',
                          style: pw.TextStyle(
                            fontSize: 6.6,
                            fontWeight: pw.FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              );
            },
          ),
        );
      }

      final safeTag = _sanitizeAsciiPrefix(fileTag, fallback: 'SERIALS');
      await Printing.layoutPdf(
        onLayout: (PdfPageFormat format) async => doc.save(),
        name: 'serial_labels_$safeTag.pdf',
      );
    } catch (e) {
      _showSnack('تعذر طباعة ملصقات الأرقام التسلسلية: $e', isError: true);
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
              _pdfCell(
                '\$${cost.toStringAsFixed(2)}',
                hasArabicFont: hasArabicFont,
              ),
              _pdfCell(
                '\$${sale.toStringAsFixed(2)}',
                hasArabicFont: hasArabicFont,
              ),
              _pdfCell(
                '\$${val.toStringAsFixed(2)}',
                hasArabicFont: hasArabicFont,
              ),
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
                'Date: ${_formatDateTimeNow()}   |   Items: ${_filteredItems.length}   |   Total Qty: ${_formatQty(_totalUnitsQty)}   |   Value: \$${_inventoryValue.toStringAsFixed(2)}',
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
      final safeRef = _code128TextRegex.hasMatch(refNo.trim())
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
                  'الأرقام التسلسلية',
                  '${_serials.length}',
                  Icons.confirmation_number_rounded,
                  AppTheme.successGreen,
                  isDark,
                ),
              ],
            ),
            const SizedBox(height: 12),
            _buildTabSwitch(isDark, borderColor, mutedColor),
            const SizedBox(height: 12),
            if (_activeTab == 0)
              _buildItemsTab(isDark, isWide, titleColor, mutedColor, borderColor)
            else if (_activeTab == 4)
              _buildSerialsTab(
                isDark,
                isWide,
                titleColor,
                mutedColor,
                borderColor,
              )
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
    final primaryBtnLabel = _activeTab == 1
        ? 'إضافة مستودع'
        : (_activeTab == 2
            ? 'تسوية جردية'
            : (_activeTab == 3
                ? 'تحويل مخزني'
                : (_activeTab == 4 ? 'توليد أرقام تسلسلية' : 'إضافة صنف')));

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
                'الأصناف • الباركود والأرقام التسلسلية • المستودعات • التسويات والتحويلات',
                style: TextStyle(fontSize: 11.5, color: mutedColor),
              ),
            ],
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (_activeTab == 0 && _missingBarcodeCount > 0)
                OutlinedButton.icon(
                  onPressed: _generateMissingBarcodesForAllItems,
                  icon: const Icon(Icons.auto_fix_high_rounded, size: 17),
                  label: Text('توليد باركود للناقص ($_missingBarcodeCount)'),
                ),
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
                  } else if (_activeTab == 4) {
                    _openBatchSerialDialog();
                  } else {
                    _openItemDialog();
                  }
                },
                icon: const Icon(Icons.add_rounded, size: 19),
                label: Text(
                  primaryBtnLabel,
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
            4,
            'الأرقام التسلسلية (${_serials.length})',
            Icons.confirmation_number_outlined,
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
                    hintText:
                        'ابحث بالاسم أو الباركود أو الرقم التسلسلي أو المستودع...',
                    prefixIcon: const Icon(Icons.search_rounded),
                    isDense: true,
                    suffixIcon: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: 'تصوير / مسح الباركود',
                          onPressed: () async {
                            final code = await BarcodeScannerSheet.scan(context);
                            if (code != null && code.trim().isNotEmpty) {
                              _searchCtrl.text = code.trim();
                              setState(() => _itemQuery = code.trim());
                            }
                          },
                          icon: const Icon(Icons.qr_code_scanner_rounded),
                        ),
                        if (_itemQuery.isNotEmpty)
                          IconButton(
                            onPressed: () {
                              _searchCtrl.clear();
                              setState(() => _itemQuery = '');
                            },
                            icon: const Icon(Icons.clear_rounded),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              Wrap(
                spacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ..._stockFilters.map((st) {
                    return ChoiceChip(
                      label: Text(st, style: const TextStyle(fontSize: 11.5)),
                      selected: _stockFilter == st,
                      selectedColor: _tint(AppTheme.primaryTeal, 0.24),
                      onSelected: (_) => setState(() => _stockFilter = st),
                    );
                  }),
                  if (_lowOrOutCount > 0)
                    _badge(
                      'تنبيه نقص: $_lowOrOutCount',
                      AppTheme.dangerRed,
                      isDark,
                    ),
                ],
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
                final serial = _itemSerial(it);
                final linkedSerialsCount = _serialsForItem(it).length;
                final cat = _itemCategory(it);
                final unit = _itemUnit(it);
                final whSummary = _itemWarehouseSummary(it);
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
                                    if (linkedSerialsCount > 0)
                                      _badge(
                                        '$linkedSerialsCount S/N',
                                        AppTheme.brightTeal,
                                        isDark,
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  '${code.isEmpty ? "بدون باركود" : "باركود: $code"}${serial.isEmpty ? "" : "  •  S/N: $serial"}  •  $whSummary  •  الوحدة: $unit',
                                  maxLines: 2,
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
                                tooltip: 'توليد أرقام تسلسلية للصنف',
                                onPressed: () =>
                                    _openBatchSerialDialog(initialItem: it),
                                icon: Icon(
                                  Icons.confirmation_number_outlined,
                                  size: 20,
                                  color: isDark
                                      ? AppTheme.lightGold
                                      : AppTheme.primaryTeal,
                                ),
                              ),
                              IconButton(
                                tooltip: 'طباعة ملصقات باركود / سيريال',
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

  Widget _buildSerialsTab(
    bool isDark,
    bool isWide,
    Color titleColor,
    Color mutedColor,
    Color borderColor,
  ) {
    final list = _filteredSerials;
    final rowBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;

    Color statusColor(String st) {
      switch (st) {
        case 'مباع':
          return AppTheme.accentGold;
        case 'تالف':
          return AppTheme.dangerRed;
        case 'مرتجع':
          return AppTheme.brightTeal;
        default:
          return AppTheme.successGreen;
      }
    }

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(isWide ? 18 : 12),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                'سجل الأرقام التسلسلية / IMEI (${_serials.length})',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                  color: titleColor,
                ),
              ),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  OutlinedButton.icon(
                    onPressed: () => _openSingleSerialDialog(),
                    icon: const Icon(Icons.add_box_outlined, size: 17),
                    label: const Text('إضافة يدوي / IMEI'),
                  ),
                  OutlinedButton.icon(
                    onPressed: list.isEmpty
                        ? null
                        : () => _printSerialLabelsPdf(
                              list.map((s) {
                                final itemMatch = _items.firstWhere(
                                  (it) => _serialBelongsToItem(s, it),
                                  orElse: () => {},
                                );
                                return <String, dynamic>{
                                  'serial_no': s['serial_no'],
                                  'item_name': s['item_name'],
                                  'item_barcode': s['item_barcode'],
                                  'price': itemMatch.isEmpty
                                      ? 0.0
                                      : _itemSalePrice(itemMatch),
                                };
                              }).toList(),
                            ),
                    icon: const Icon(Icons.print_rounded, size: 17),
                    label: const Text('طباعة الملصقات'),
                  ),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.primaryTeal,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: () => _openBatchSerialDialog(),
                    icon: const Icon(Icons.auto_fix_high_rounded, size: 17),
                    label: const Text('توليد دفعة تلقائية'),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: isWide ? 360 : double.infinity,
                child: TextField(
                  controller: _serialSearchCtrl,
                  onChanged: (v) => setState(() => _serialQuery = v),
                  decoration: InputDecoration(
                    hintText: 'ابحث بالرقم التسلسلي أو الصنف أو الباركود...',
                    prefixIcon: const Icon(Icons.search_rounded),
                    isDense: true,
                    suffixIcon: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: 'تصوير / مسح S/N أو IMEI',
                          onPressed: () async {
                            final code = await BarcodeScannerSheet.scan(context);
                            if (code != null && code.trim().isNotEmpty) {
                              _serialSearchCtrl.text = code.trim();
                              setState(() => _serialQuery = code.trim());
                            }
                          },
                          icon: const Icon(Icons.qr_code_scanner_rounded),
                        ),
                        if (_serialQuery.isNotEmpty)
                          IconButton(
                            onPressed: () {
                              _serialSearchCtrl.clear();
                              setState(() => _serialQuery = '');
                            },
                            icon: const Icon(Icons.clear_rounded),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              Wrap(
                spacing: 6,
                children: _serialStatusFilters.map((st) {
                  return ChoiceChip(
                    label: Text(st, style: const TextStyle(fontSize: 11.5)),
                    selected: _serialStatusFilter == st,
                    selectedColor: _tint(AppTheme.primaryTeal, 0.24),
                    onSelected: (_) =>
                        setState(() => _serialStatusFilter = st),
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
                  _serials.isEmpty
                      ? 'لا توجد أرقام تسلسلية مسجلة — اضغط "توليد دفعة تلقائية" للبدء'
                      : 'لا توجد أرقام تسلسلية مطابقة للبحث أو الحالة',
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
                final s = list[idx];
                final sn = '${s['serial_no'] ?? ''}';
                final itemName = '${s['item_name'] ?? ''}';
                final itemCode = '${s['item_barcode'] ?? ''}'.trim();
                final wh = '${s['warehouse_name'] ?? 'المستودع الرئيسي'}';
                final st = '${s['status'] ?? 'متاح'}'.trim();
                final note = '${s['note'] ?? ''}'.trim();
                final date = '${s['created_at'] ?? ''}';
                final col = statusColor(st);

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
                        radius: 17,
                        backgroundColor: _tint(col, 0.15),
                        child: Icon(
                          Icons.confirmation_number_rounded,
                          color: col,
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
                                Directionality(
                                  textDirection: TextDirection.ltr,
                                  child: Text(
                                    sn,
                                    style: TextStyle(
                                      fontWeight: FontWeight.w900,
                                      fontSize: 13,
                                      color: titleColor,
                                    ),
                                  ),
                                ),
                                _badge(st, col, isDark),
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '$itemName${itemCode.isEmpty ? "" : "  •  باركود: $itemCode"}  •  $wh  •  $date',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 10.8,
                                color: mutedColor,
                              ),
                            ),
                            if (note.isNotEmpty)
                              Text(
                                note,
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
                      IconButton(
                        tooltip: 'نسخ الرقم التسلسلي',
                        onPressed: () {
                          Clipboard.setData(ClipboardData(text: sn));
                          _showSnack('تم نسخ: $sn');
                        },
                        icon: Icon(
                          Icons.copy_rounded,
                          size: 18,
                          color: isDark
                              ? AppTheme.lightGold
                              : AppTheme.primaryTeal,
                        ),
                      ),
                      IconButton(
                        tooltip: 'طباعة ملصق هذا الرقم',
                        onPressed: () {
                          final itemMatch = _items.firstWhere(
                            (it) => _serialBelongsToItem(s, it),
                            orElse: () => {},
                          );
                          _printSerialLabelsPdf(
                            [
                              {
                                'serial_no': sn,
                                'item_name': itemName,
                                'item_barcode': itemCode,
                                'price': itemMatch.isEmpty
                                    ? 0.0
                                    : _itemSalePrice(itemMatch),
                              },
                            ],
                            fileTag: sn,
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
                      PopupMenuButton<String>(
                        tooltip: 'تغيير الحالة',
                        icon: Icon(
                          Icons.more_vert_rounded,
                          size: 19,
                          color: mutedColor,
                        ),
                        onSelected: (val) {
                          if (val == '__delete__') {
                            _deleteSerial(s);
                          } else {
                            _updateSerialStatus(s, val);
                          }
                        },
                        itemBuilder: (_) => const [
                          PopupMenuItem(value: 'متاح', child: Text('متاح')),
                          PopupMenuItem(value: 'مباع', child: Text('مباع')),
                          PopupMenuItem(value: 'مرتجع', child: Text('مرتجع')),
                          PopupMenuItem(value: 'تالف', child: Text('تالف')),
                          PopupMenuDivider(),
                          PopupMenuItem(
                            value: '__delete__',
                            child: Text(
                              'حذف',
                              style: TextStyle(color: AppTheme.dangerRed),
                            ),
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
              final name = '${wh['name'] ?? ''}'.trim();
              final location = '${wh['location'] ?? ''}'.trim();
              final manager = '${wh['manager'] ?? ''}'.trim();
              final phone = '${wh['phone'] ?? ''}'.trim();

              int itemCount = 0;
              double qtySum = 0.0;
              for (final ws in _warehouseStocks) {
                if ('${ws['warehouse_name'] ?? ''}'.trim() == name) {
                  final wsQty = _toDouble(ws['qty']);
                  if (wsQty > 0) {
                    itemCount++;
                    qtySum += wsQty;
                  }
                }
              }
              for (final it in _items) {
                final hasWsRow = _warehouseStocks.any(
                  (ws) => _itemMatchesWarehouseStock(ws, it),
                );
                if (!hasWsRow && _itemWarehouse(it) == name) {
                  final q = _itemQty(it);
                  if (q > 0) {
                    itemCount++;
                    qtySum += q;
                  }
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
  late final TextEditingController _serialCtrl;
  late final TextEditingController _serialPrefixCtrl;
  late final TextEditingController _catCtrl;
  late final TextEditingController _unitCtrl;
  late final TextEditingController _costCtrl;
  late final TextEditingController _saleCtrl;
  late final TextEditingController _qtyCtrl;
  late final TextEditingController _minCtrl;

  late final List<String> _whOptions;
  late String _selectedWarehouse;
  bool _useEan13 = false;
  bool _autoGenBarcodeIfEmpty = true;
  bool _autoGenSerialsForQty = false;
  bool _generatingCode = false;
  bool _generatingSerial = false;
  bool _saving = false;
  String? _errorText;

  bool get _isEditing => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final e = widget.existing ?? const <String, dynamic>{};
    _nameCtrl = TextEditingController(
      text: '${e['name'] ?? e['item_name'] ?? ''}',
    );
    _codeCtrl = TextEditingController(
      text: '${e['barcode'] ?? e['code'] ?? e['sku'] ?? ''}',
    );
    _serialCtrl = TextEditingController(
      text: '${e['serial_number'] ?? e['serial'] ?? e['imei'] ?? ''}',
    );
    _serialPrefixCtrl = TextEditingController(text: 'SN');
    _catCtrl = TextEditingController(
      text: '${e['category'] ?? e['group_name'] ?? 'عام'}',
    );
    _unitCtrl = TextEditingController(
      text: '${e['unit'] ?? 'حبة'}',
    );
    final rawCost = e['cost_price'] ??
        e['buy_price'] ??
        e['purchase_price'] ??
        e['cost'] ??
        0;
    final rawSale = e['sale_price'] ?? e['price'] ?? e['unit_price'] ?? 0;
    final rawQty = e['qty'] ?? e['quantity'] ?? e['stock'] ?? 0;
    final rawMin = e['min_qty'] ?? e['reorder_level'] ?? 15;

    _costCtrl = TextEditingController(text: '$rawCost');
    _saleCtrl = TextEditingController(text: '$rawSale');
    _qtyCtrl = TextEditingController(text: '$rawQty');
    _minCtrl = TextEditingController(text: '$rawMin');

    final existingWh = '${e['warehouse'] ?? e['warehouse_name'] ?? ''}'.trim();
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
    _serialCtrl.dispose();
    _serialPrefixCtrl.dispose();
    _catCtrl.dispose();
    _unitCtrl.dispose();
    _costCtrl.dispose();
    _saleCtrl.dispose();
    _qtyCtrl.dispose();
    _minCtrl.dispose();
    super.dispose();
  }

  Future<void> _generateBarcode() async {
    if (_generatingCode) return;
    setState(() {
      _generatingCode = true;
      _errorText = null;
    });
    try {
      final db = await DbHelper.instance.database;
      final generated = await _generateUniqueBarcodeDb(db, ean13: _useEan13);
      if (!mounted) return;
      setState(() {
        _codeCtrl.text = generated;
        _generatingCode = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _generatingCode = false;
        _errorText = 'تعذر توليد الباركود: $e';
      });
    }
  }

  Future<void> _generateSerial() async {
    if (_generatingSerial) return;
    setState(() {
      _generatingSerial = true;
      _errorText = null;
    });
    try {
      final db = await DbHelper.instance.database;
      final batch = await _generateUniqueSerialsBatchDb(
        db,
        count: 1,
        prefix: _serialPrefixCtrl.text,
      );
      if (!mounted) return;
      setState(() {
        if (batch.isNotEmpty) _serialCtrl.text = batch.first;
        _generatingSerial = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _generatingSerial = false;
        _errorText = 'تعذر توليد الرقم التسلسلي: $e';
      });
    }
  }

  Future<void> _save() async {
    final existing = widget.existing;
    final name = _nameCtrl.text.trim();
    final code = _codeCtrl.text.trim();
    final serial = _serialCtrl.text.trim();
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
    if (code.isNotEmpty && !_code128TextRegex.hasMatch(code)) {
      setState(
        () => _errorText =
            'الباركود يقبل أرقاماً وحروفاً إنجليزية فقط (بدون أحرف عربية).',
      );
      return;
    }
    if (serial.isNotEmpty && !_code128TextRegex.hasMatch(serial)) {
      setState(
        () => _errorText =
            'الرقم التسلسلي يقبل أرقاماً وحروفاً إنجليزية فقط (بدون أحرف عربية).',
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

      final nameCol = _pickColumn(cols, ['name', 'item_name']);
      final codeCol = _pickColumn(cols, ['barcode', 'code', 'sku']);
      final serialCol =
          _pickColumn(cols, ['serial_number', 'serial', 'imei']);
      final catCol = _pickColumn(cols, ['category', 'group_name', 'cat']);
      final unitCol = _pickColumn(cols, ['unit']);
      final costCol = _pickColumn(
        cols,
        ['cost_price', 'buy_price', 'purchase_price', 'cost'],
      );
      final saleCol = _pickColumn(cols, ['sale_price', 'price', 'unit_price']);
      final qtyCol = _pickColumn(cols, ['qty', 'quantity', 'stock']);
      final minCol = _pickColumn(cols, ['min_qty', 'reorder_level']);
      final whCol = _pickColumn(cols, ['warehouse', 'warehouse_name']);
      final createdCol = _pickColumn(cols, ['created_at']);
      final updatedCol = _pickColumn(cols, ['updated_at']);

      String effectiveCode = code;
      if (effectiveCode.isEmpty &&
          ((existing == null && (_autoGenBarcodeIfEmpty || barcodeIsPk)) ||
              (existing != null && _autoGenBarcodeIfEmpty && !barcodeIsPk))) {
        effectiveCode = await _generateUniqueBarcodeDb(
          db,
          ean13: _useEan13,
        );
      }

      if (effectiveCode.isNotEmpty && codeCol.isNotEmpty) {
        final dup = await db.query(
          'items',
          where: 'LOWER($codeCol) = LOWER(?)',
          whereArgs: [effectiveCode],
        );
        if (dup.isNotEmpty) {
          bool isSameRow = false;
          if (existing != null) {
            if (cols.contains('id') && existing['id'] != null) {
              isSameRow = dup.first['id'] == existing['id'];
            } else {
              final oldCode =
                  '${existing[codeCol] ?? ''}'.trim().toLowerCase();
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
      if (codeCol.isNotEmpty) values[codeCol] = effectiveCode;
      if (serialCol.isNotEmpty) values[serialCol] = serial;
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

      if (existing != null) {
        final Object? itemIdValue = cols.contains('id') ? existing['id'] : null;
        final oldCode =
            '${existing['barcode'] ?? existing['code'] ?? existing['sku'] ?? ''}'
                .trim();
        final oldName =
            '${existing['name'] ?? existing['item_name'] ?? 'صنف'}'.trim();
        final targetBarcode = effectiveCode.isEmpty ? oldCode : effectiveCode;
        final oldQty = double.tryParse(
              '${existing['qty'] ?? existing['quantity'] ?? existing['stock'] ?? 0}'
                  .trim(),
            ) ??
            0.0;

        if (cols.contains('barcode') && !cols.contains('id')) {
          await DbHelper.instance.updateItemWithCascade(
            oldBarcode: oldCode,
            data: values,
            executor: db,
          );
        } else {
          final whereEntry = _resolveItemWhereKey(
            cols,
            existing,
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
        }

        if (itemIdValue != null) {
          await db.update(
            'warehouse_stock',
            {'item_barcode': targetBarcode, 'item_name': name},
            where: 'item_id = ?',
            whereArgs: [itemIdValue],
          );
        } else if (oldCode.isNotEmpty) {
          await db.update(
            'warehouse_stock',
            {'item_barcode': targetBarcode, 'item_name': name},
            where: 'LOWER(item_barcode) = LOWER(?)',
            whereArgs: [oldCode],
          );
        } else {
          await db.update(
            'warehouse_stock',
            {'item_barcode': targetBarcode, 'item_name': name},
            where: 'LOWER(item_name) = LOWER(?)',
            whereArgs: [oldName],
          );
        }

        final hasRows = await _hasAnyWarehouseStockForItemDb(
          db,
          itemId: itemIdValue,
          itemBarcode: targetBarcode,
          itemName: name,
        );
        if (!hasRows) {
          await _upsertWarehouseStockQtyDb(
            db,
            itemId: itemIdValue,
            itemBarcode: targetBarcode,
            itemName: name,
            warehouseName: _selectedWarehouse,
            qty: qty,
          );
        } else if ((qty - oldQty).abs() > 0.0001) {
          final currentWhQty = (await _readWarehouseStockQtyDb(
                db,
                itemId: itemIdValue,
                itemBarcode: targetBarcode,
                itemName: name,
                warehouseName: _selectedWarehouse,
              )) ??
              0.0;
          await _upsertWarehouseStockQtyDb(
            db,
            itemId: itemIdValue,
            itemBarcode: targetBarcode,
            itemName: name,
            warehouseName: _selectedWarehouse,
            qty: currentWhQty + (qty - oldQty),
          );
          final syncedTotal = await _sumWarehouseStockForItemDb(
            db,
            itemId: itemIdValue,
            itemBarcode: targetBarcode,
            itemName: name,
          );
          if (qtyCol.isNotEmpty && (syncedTotal - qty).abs() > 0.0001) {
            if (cols.contains('id') && itemIdValue != null) {
              await db.update(
                'items',
                {qtyCol: _numOrInt(syncedTotal)},
                where: 'id = ?',
                whereArgs: [itemIdValue],
              );
            } else if (codeCol.isNotEmpty && targetBarcode.isNotEmpty) {
              await db.update(
                'items',
                {qtyCol: _numOrInt(syncedTotal)},
                where: '$codeCol = ?',
                whereArgs: [targetBarcode],
              );
            } else if (nameCol.isNotEmpty) {
              await db.update(
                'items',
                {qtyCol: _numOrInt(syncedTotal)},
                where: '$nameCol = ?',
                whereArgs: [name],
              );
            }
          }
        }

        if (serial.isNotEmpty) {
          await _insertSerialBatchDb(
            db,
            serials: [serial],
            itemId: itemIdValue,
            itemBarcode: targetBarcode,
            itemName: name,
            warehouseName: _selectedWarehouse,
            note: 'الرقم التسلسلي الأساسي للصنف',
          );
        }
      } else {
        if (createdCol.isNotEmpty) {
          values[createdCol] = DateTime.now().toIso8601String();
        }
        final insertedRowId = await db.insert('items', values);
        final Object? itemIdValue =
            cols.contains('id') ? insertedRowId : null;

        await _upsertWarehouseStockQtyDb(
          db,
          itemId: itemIdValue,
          itemBarcode: effectiveCode,
          itemName: name,
          warehouseName: _selectedWarehouse,
          qty: qty,
        );

        if (_autoGenSerialsForQty && qty >= 1) {
          final targetCount = qty.floor().clamp(1, 500).toInt();
          final batch = await _generateUniqueSerialsBatchDb(
            db,
            count: targetCount,
            prefix: _serialPrefixCtrl.text,
          );
          await _insertSerialBatchDb(
            db,
            serials: batch,
            itemId: itemIdValue,
            itemBarcode: effectiveCode,
            itemName: name,
            warehouseName: _selectedWarehouse,
            note: 'توليد تلقائي عند إضافة الصنف',
          );
          if (serialCol.isNotEmpty && serial.isEmpty && batch.isNotEmpty) {
            final whereAfter = itemIdValue != null
                ? MapEntry<String, Object>('id', itemIdValue)
                : _resolveItemWhereKey(
                    cols,
                    <String, dynamic>{
                      if (nameCol.isNotEmpty) nameCol: name,
                      if (codeCol.isNotEmpty) codeCol: effectiveCode,
                    },
                    nameCol: nameCol,
                    codeCol: codeCol,
                  );
            if (whereAfter != null) {
              await db.update(
                'items',
                {serialCol: batch.first},
                where: '${whereAfter.key} = ?',
                whereArgs: [whereAfter.value],
              );
            }
          }
        } else if (serial.isNotEmpty) {
          await _insertSerialBatchDb(
            db,
            serials: [serial],
            itemId: itemIdValue,
            itemBarcode: effectiveCode,
            itemName: name,
            warehouseName: _selectedWarehouse,
            note: 'الرقم التسلسلي الأساسي للصنف',
          );
        }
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
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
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
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _codeCtrl,
                        textDirection: TextDirection.ltr,
                        decoration: const InputDecoration(
                          labelText: 'الباركود / SKU',
                          hintText: 'يُولَّد تلقائياً إن تُرك فارغاً',
                          prefixIcon: Icon(Icons.qr_code_rounded),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    SizedBox(
                      height: 50,
                      child: IconButton.filledTonal(
                        tooltip: 'تصوير / مسح الباركود',
                        onPressed: () async {
                          final code = await BarcodeScannerSheet.scan(context);
                          if (code != null && code.trim().isNotEmpty) {
                            setState(() => _codeCtrl.text = code.trim());
                          }
                        },
                        icon: const Icon(Icons.qr_code_scanner_rounded),
                      ),
                    ),
                    const SizedBox(width: 6),
                    SizedBox(
                      height: 50,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.primaryTeal,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                        ),
                        onPressed: _generatingCode ? null : _generateBarcode,
                        icon: const Icon(Icons.auto_fix_high_rounded, size: 17),
                        label: Text(_generatingCode ? '...' : 'توليد'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    ChoiceChip(
                      label: const Text(
                        'Code128 (ONX-00001)',
                        style: TextStyle(fontSize: 11),
                      ),
                      selected: !_useEan13,
                      onSelected: (_) => setState(() => _useEan13 = false),
                    ),
                    ChoiceChip(
                      label: const Text(
                        'EAN-13 (13 رقماً)',
                        style: TextStyle(fontSize: 11),
                      ),
                      selected: _useEan13,
                      onSelected: (_) => setState(() => _useEan13 = true),
                    ),
                  ],
                ),
                CheckboxListTile(
                  value: _autoGenBarcodeIfEmpty,
                  onChanged: (v) =>
                      setState(() => _autoGenBarcodeIfEmpty = v ?? true),
                  controlAffinity: ListTileControlAffinity.leading,
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: const Text(
                    'توليد باركود تلقائي عند الحفظ إذا كان الحقل فارغاً',
                    style: TextStyle(fontSize: 11.8),
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _serialCtrl,
                        textDirection: TextDirection.ltr,
                        decoration: InputDecoration(
                          labelText: 'الرقم التسلسلي / S/N أو IMEI (اختياري)',
                          prefixIcon:
                              const Icon(Icons.confirmation_number_outlined),
                          suffixIcon: IconButton(
                            tooltip: 'تصوير / مسح IMEI بالكاميرا',
                            onPressed: () async {
                              final code =
                                  await BarcodeScannerSheet.scan(context);
                              if (code != null && code.trim().isNotEmpty) {
                                setState(() => _serialCtrl.text = code.trim());
                              }
                            },
                            icon: const Icon(Icons.camera_alt_rounded),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      height: 50,
                      child: OutlinedButton.icon(
                        onPressed: _generatingSerial ? null : _generateSerial,
                        icon: const Icon(Icons.autorenew_rounded, size: 17),
                        label: Text(_generatingSerial ? '...' : 'توليد'),
                      ),
                    ),
                  ],
                ),
                if (!_isEditing) ...[
                  CheckboxListTile(
                    value: _autoGenSerialsForQty,
                    onChanged: (v) =>
                        setState(() => _autoGenSerialsForQty = v ?? false),
                    controlAffinity: ListTileControlAffinity.leading,
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: const Text(
                      'توليد أرقام تسلسلية مستقلة لكل وحدة في الرصيد (حتى 500)',
                      style: TextStyle(fontSize: 11.8),
                    ),
                  ),
                  if (_autoGenSerialsForQty) ...[
                    const SizedBox(height: 4),
                    TextField(
                      controller: _serialPrefixCtrl,
                      textDirection: TextDirection.ltr,
                      decoration: const InputDecoration(
                        labelText: 'بادئة الرقم التسلسلي (إنجليزي مثل SN أو PH)',
                        isDense: true,
                      ),
                    ),
                  ],
                ],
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

class _BatchSerialGeneratorDialog extends StatefulWidget {
  final List<_JsonMap> items;
  final List<String> warehouses;
  final _JsonMap? initialItem;
  final int Function(_JsonMap item) existingSerialsCountOf;

  const _BatchSerialGeneratorDialog({
    required this.items,
    required this.warehouses,
    required this.existingSerialsCountOf,
    this.initialItem,
  });

  @override
  State<_BatchSerialGeneratorDialog> createState() =>
      _BatchSerialGeneratorDialogState();
}

class _BatchSerialGeneratorDialogState
    extends State<_BatchSerialGeneratorDialog> {
  final _prefixCtrl = TextEditingController(text: 'SN');
  final _countCtrl = TextEditingController(text: '5');
  final _noteCtrl = TextEditingController();

  late int _selectedItemIndex;
  late String _selectedWarehouse;
  bool _saving = false;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    int idx = 0;
    final initialItem = widget.initialItem;
    if (initialItem != null) {
      final targetId = initialItem['id'];
      final targetBarcode =
          '${initialItem['barcode'] ?? ''}'.trim().toLowerCase();
      final targetName =
          '${initialItem['name'] ?? initialItem['item_name'] ?? ''}'
              .trim()
              .toLowerCase();
      for (int i = 0; i < widget.items.length; i++) {
        final it = widget.items[i];
        if ((targetId != null && it['id'] == targetId) ||
            (targetBarcode.isNotEmpty &&
                '${it['barcode'] ?? ''}'.trim().toLowerCase() ==
                    targetBarcode) ||
            (targetId == null &&
                targetBarcode.isEmpty &&
                '${it['name'] ?? it['item_name'] ?? ''}'.trim().toLowerCase() ==
                    targetName)) {
          idx = i;
          break;
        }
      }
    }
    _selectedItemIndex = idx;
    final itWh =
        '${widget.items[_selectedItemIndex]['warehouse'] ?? widget.items[_selectedItemIndex]['warehouse_name'] ?? ''}'
            .trim();
    _selectedWarehouse = (itWh.isNotEmpty && widget.warehouses.contains(itWh))
        ? itWh
        : widget.warehouses.first;
  }

  @override
  void dispose() {
    _prefixCtrl.dispose();
    _countCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  double _toDouble(dynamic value) {
    if (value == null) return 0.0;
    if (value is num) return value.toDouble();
    return double.tryParse('$value'.trim()) ?? 0.0;
  }

  void _matchItemStockQty() {
    final item = widget.items[_selectedItemIndex];
    final qty = _toDouble(item['qty'] ?? item['quantity'] ?? item['stock'])
        .floor();
    final existing = widget.existingSerialsCountOf(item);
    final remaining = qty - existing;
    final suggest = remaining > 0 ? remaining : (qty > 0 ? qty : 1);
    setState(() => _countCtrl.text = '${suggest.clamp(1, 500)}');
  }

  Future<void> _save() async {
    final count = int.tryParse(_countCtrl.text.trim()) ?? 0;
    if (count < 1 || count > 500) {
      setState(() => _errorText = 'أدخل عدداً صحيحاً بين 1 و 500');
      return;
    }

    final item = widget.items[_selectedItemIndex];
    final itemId = item['id'];
    final itemBarcode = '${item['barcode'] ?? item['code'] ?? item['sku'] ?? ''}'
        .trim();
    final itemName = '${item['name'] ?? item['item_name'] ?? 'صنف'}'.trim();

    setState(() {
      _saving = true;
      _errorText = null;
    });

    try {
      final db = await DbHelper.instance.database;
      int insertedCount = 0;

      await db.transaction((txn) async {
        final serials = await _generateUniqueSerialsBatchDb(
          txn,
          count: count,
          prefix: _prefixCtrl.text,
        );
        insertedCount = await _insertSerialBatchDb(
          txn,
          serials: serials,
          itemId: itemId,
          itemBarcode: itemBarcode,
          itemName: itemName,
          warehouseName: _selectedWarehouse,
          note: _noteCtrl.text.trim(),
        );

        final cols = await _readTableColumns(txn, 'items');
        final serialCol = _pickColumn(cols, ['serial_number', 'serial', 'imei']);
        final currentMainSerial =
            '${item['serial_number'] ?? item['serial'] ?? item['imei'] ?? ''}'
                .trim();
        if (serialCol.isNotEmpty &&
            currentMainSerial.isEmpty &&
            serials.isNotEmpty) {
          final whereEntry = _resolveItemWhereKey(cols, item);
          if (whereEntry != null) {
            await txn.update(
              'items',
              {serialCol: serials.first},
              where: '${whereEntry.key} = ?',
              whereArgs: [whereEntry.value],
            );
          }
        }
      });

      if (!mounted) return;
      Navigator.of(context).pop(insertedCount);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _errorText = 'تعذر توليد الأرقام التسلسلية: $e';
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
          '$nm (الرصيد: ${_formatQtyValue(qt)})',
          overflow: TextOverflow.ellipsis,
        ),
      );
    }).toList();

    final whEntries = widget.warehouses.map((w) {
      return DropdownMenuItem<String>(value: w, child: Text(w));
    }).toList();

    final previewPrefix = _sanitizeAsciiPrefix(_prefixCtrl.text, fallback: 'SN');
    final previewDate = _formatDateCompact(DateTime.now());

    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: const Text('توليد دفعة أرقام تسلسلية'),
        content: SingleChildScrollView(
          child: SizedBox(
            width: 400,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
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
                        if (v != null) {
                          setState(() => _selectedItemIndex = v);
                        }
                      },
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _prefixCtrl,
                        textDirection: TextDirection.ltr,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(
                          labelText: 'البادئة (إنجليزي)',
                          hintText: 'SN',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _countCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'العدد (1 - 500)',
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    TextButton.icon(
                      onPressed: _matchItemStockQty,
                      icon: const Icon(Icons.sync_rounded, size: 16),
                      label: const Text(
                        'مطابقة الرصيد المتبقي',
                        style: TextStyle(fontSize: 11.5),
                      ),
                    ),
                    Directionality(
                      textDirection: TextDirection.ltr,
                      child: Text(
                        'مثال: $previewPrefix-$previewDate-0001',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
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
                  controller: _noteCtrl,
                  decoration: const InputDecoration(
                    labelText: 'ملاحظة / ضمان (اختياري)',
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.of(context).pop(0),
            child: const Text('إلغاء'),
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryTeal,
              foregroundColor: Colors.white,
            ),
            onPressed: _saving ? null : _save,
            icon: const Icon(Icons.auto_fix_high_rounded, size: 17),
            label: Text(_saving ? 'جارٍ التوليد...' : 'توليد وحفظ'),
          ),
        ],
      ),
    );
  }
}

class _AddSingleSerialDialog extends StatefulWidget {
  final List<_JsonMap> items;
  final List<String> warehouses;
  final _JsonMap? initialItem;

  const _AddSingleSerialDialog({
    required this.items,
    required this.warehouses,
    this.initialItem,
  });

  @override
  State<_AddSingleSerialDialog> createState() => _AddSingleSerialDialogState();
}

class _AddSingleSerialDialogState extends State<_AddSingleSerialDialog> {
  final _serialCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();

  int _selectedItemIndex = 0;
  late String _selectedWarehouse;
  bool _saving = false;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    final initialItem = widget.initialItem;
    if (initialItem != null) {
      final targetBarcode =
          '${initialItem['barcode'] ?? ''}'.trim().toLowerCase();
      final targetName =
          '${initialItem['name'] ?? initialItem['item_name'] ?? ''}'
              .trim()
              .toLowerCase();
      final idx = widget.items.indexWhere((it) {
        final bc = '${it['barcode'] ?? ''}'.trim().toLowerCase();
        if (targetBarcode.isNotEmpty && bc.isNotEmpty) {
          return bc == targetBarcode;
        }
        final nm =
            '${it['name'] ?? it['item_name'] ?? ''}'.trim().toLowerCase();
        return targetName.isNotEmpty && nm == targetName;
      });
      if (idx >= 0) _selectedItemIndex = idx;
    }
    final itWh =
        '${widget.items[_selectedItemIndex]['warehouse'] ?? widget.items[_selectedItemIndex]['warehouse_name'] ?? ''}'
            .trim();
    _selectedWarehouse = (itWh.isNotEmpty && widget.warehouses.contains(itWh))
        ? itWh
        : widget.warehouses.first;
  }

  @override
  void dispose() {
    _serialCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final sn = _serialCtrl.text.trim();
    if (sn.isEmpty) {
      setState(() => _errorText = 'أدخل الرقم التسلسلي أو امسح IMEI');
      return;
    }
    if (!_asciiBarcodeRegex.hasMatch(sn)) {
      setState(
        () => _errorText =
            'الرقم التسلسلي يقبل أرقاماً وحروفاً إنجليزية فقط بدون مسافات أو أحرف عربية.',
      );
      return;
    }

    final item = widget.items[_selectedItemIndex];
    final itemId = item['id'];
    final itemBarcode = '${item['barcode'] ?? item['code'] ?? item['sku'] ?? ''}'
        .trim();
    final itemName = '${item['name'] ?? item['item_name'] ?? 'صنف'}'.trim();

    setState(() {
      _saving = true;
      _errorText = null;
    });

    try {
      final db = await DbHelper.instance.database;
      final dup = await db.query(
        'item_serials',
        columns: ['id'],
        where: 'LOWER(serial_no) = LOWER(?)',
        whereArgs: [sn],
        limit: 1,
      );
      if (dup.isNotEmpty) {
        if (!mounted) return;
        setState(() {
          _saving = false;
          _errorText = 'هذا الرقم التسلسلي مسجّل مسبقاً';
        });
        return;
      }

      await _insertSerialBatchDb(
        db,
        serials: [sn],
        itemId: itemId,
        itemBarcode: itemBarcode,
        itemName: itemName,
        warehouseName: _selectedWarehouse,
        note: _noteCtrl.text.trim(),
      );

      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _errorText = 'تعذر الحفظ: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final itemEntries = widget.items.asMap().entries.map((entry) {
      final idx = entry.key;
      final nm = '${entry.value['name'] ?? entry.value['item_name'] ?? 'صنف'}';
      return DropdownMenuItem<int>(
        value: idx,
        child: Text(nm, overflow: TextOverflow.ellipsis),
      );
    }).toList();

    final whEntries = widget.warehouses.map((w) {
      return DropdownMenuItem<String>(value: w, child: Text(w));
    }).toList();

    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: const Text('إضافة رقم تسلسلي / IMEI'),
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
                TextField(
                  controller: _serialCtrl,
                  autofocus: true,
                  textDirection: TextDirection.ltr,
                  decoration: InputDecoration(
                    labelText: 'الرقم التسلسلي أو IMEI',
                    prefixIcon: const Icon(Icons.qr_code_scanner_rounded),
                    suffixIcon: IconButton(
                      tooltip: 'تصوير / مسح IMEI بالكاميرا',
                      onPressed: () async {
                        final code = await BarcodeScannerSheet.scan(context);
                        if (code != null && code.trim().isNotEmpty) {
                          setState(() => _serialCtrl.text = code.trim());
                        }
                      },
                      icon: const Icon(Icons.camera_alt_rounded),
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
                  controller: _noteCtrl,
                  decoration: const InputDecoration(labelText: 'ملاحظات / ضمان'),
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
    final e = widget.existing ?? const <String, dynamic>{};
    _nameCtrl = TextEditingController(text: '${e['name'] ?? ''}');
    _locCtrl = TextEditingController(text: '${e['location'] ?? ''}');
    _mgrCtrl = TextEditingController(text: '${e['manager'] ?? ''}');
    _phoneCtrl = TextEditingController(text: '${e['phone'] ?? ''}');
    _notesCtrl = TextEditingController(text: '${e['notes'] ?? ''}');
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
    final existing = widget.existing;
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
        if (existing == null || dup.first['id'] != existing['id']) {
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

      if (existing != null) {
        final existingId = existing['id'];
        final oldName = '${existing['name'] ?? ''}'.trim();
        await db.transaction((txn) async {
          await txn.update(
            'warehouses',
            values,
            where: 'id = ?',
            whereArgs: [existingId],
          );
          if (oldName.isNotEmpty && oldName != name) {
            final cols = await _readTableColumns(txn, 'items');
            final whCol = _pickColumn(cols, ['warehouse', 'warehouse_name']);
            if (whCol.isNotEmpty) {
              await txn.update(
                'items',
                {whCol: name},
                where: '$whCol = ?',
                whereArgs: [oldName],
              );
            }
            await txn.update(
              'warehouse_stock',
              {'warehouse_name': name},
              where: 'warehouse_name = ?',
              whereArgs: [oldName],
            );
            await txn.update(
              'item_serials',
              {'warehouse_name': name},
              where: 'warehouse_name = ?',
              whereArgs: [oldName],
            );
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
  final List<_JsonMap> warehouseStocks;

  const _AdjustmentFormDialog({
    required this.items,
    required this.warehouses,
    this.warehouseStocks = const [],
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
    final itemName = '${item['name'] ?? item['item_name'] ?? 'صنف'}';
    final totalOldQty =
        _toDouble(item['qty'] ?? item['quantity'] ?? item['stock']);

    final now = DateTime.now();
    final datePart = _formatDateCompact(now);
    final suffix =
        (now.millisecondsSinceEpoch % 100000).toString().padLeft(5, '0');
    final refNo = 'ADJ-$datePart-$suffix';
    final dateStr = _formatDateTimeNow();

    setState(() {
      _saving = true;
      _errorText = null;
    });

    try {
      final db = await DbHelper.instance.database;
      await db.transaction((txn) async {
        final cols = await _readTableColumns(txn, 'items');
        final stockCol = _pickColumn(cols, ['qty', 'quantity', 'stock']);
        final whereEntry = _resolveItemWhereKey(cols, item);
        if (stockCol.isEmpty || whereEntry == null) {
          throw StateError('تعذر تحديد مفتاح الصنف أو عمود الكمية');
        }

        final Object? itemId = cols.contains('id') ? item['id'] : null;
        final itemBarcode =
            '${item['barcode'] ?? item['code'] ?? item['sku'] ?? ''}'.trim();
        final defaultWh =
            '${item['warehouse'] ?? item['warehouse_name'] ?? 'المستودع الرئيسي'}'
                .trim();

        final hasRows = await _hasAnyWarehouseStockForItemDb(
          txn,
          itemId: itemId,
          itemBarcode: itemBarcode,
          itemName: itemName,
        );
        if (!hasRows) {
          await _upsertWarehouseStockQtyDb(
            txn,
            itemId: itemId,
            itemBarcode: itemBarcode,
            itemName: itemName,
            warehouseName: defaultWh.isEmpty ? _selectedWarehouse : defaultWh,
            qty: totalOldQty,
          );
        }

        final whCurrent = (await _readWarehouseStockQtyDb(
              txn,
              itemId: itemId,
              itemBarcode: itemBarcode,
              itemName: itemName,
              warehouseName: _selectedWarehouse,
            )) ??
            0.0;

        double newWhQty = whCurrent;
        if (_adjType == 'إضافة / زيادة') {
          newWhQty = whCurrent + entered;
        } else if (_adjType == 'خصم / عجز') {
          newWhQty = whCurrent - entered;
          if (newWhQty < 0) newWhQty = 0;
        } else {
          newWhQty = entered;
        }
        final whChangeQty = newWhQty - whCurrent;

        await _upsertWarehouseStockQtyDb(
          txn,
          itemId: itemId,
          itemBarcode: itemBarcode,
          itemName: itemName,
          warehouseName: _selectedWarehouse,
          qty: newWhQty,
        );

        final syncedTotal = await _sumWarehouseStockForItemDb(
          txn,
          itemId: itemId,
          itemBarcode: itemBarcode,
          itemName: itemName,
        );

        await txn.update(
          'items',
          {stockCol: _numOrInt(syncedTotal)},
          where: '${whereEntry.key} = ?',
          whereArgs: [whereEntry.value],
        );

        await txn.insert('stock_adjustments', {
          'ref_no': refNo,
          'item_id': itemId,
          'item_name': itemName,
          'warehouse_name': _selectedWarehouse,
          'adj_type': _adjType,
          'old_qty': whCurrent,
          'change_qty': whChangeQty,
          'new_qty': newWhQty,
          'reason': _reasonCtrl.text.trim(),
          'date': dateStr,
        });
      });

      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on StateError catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _errorText = e.message;
      });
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
    final selectedItem = widget.items[_selectedItemIndex];
    final whAvailable = _availableInWarehouse(
      widget.warehouseStocks,
      selectedItem,
      _selectedWarehouse,
    );

    final itemEntries = widget.items.asMap().entries.map((entry) {
      final idx = entry.key;
      final it = entry.value;
      final nm = '${it['name'] ?? it['item_name'] ?? 'صنف'}';
      final qt = _toDouble(it['qty'] ?? it['quantity'] ?? it['stock']);
      return DropdownMenuItem<int>(
        value: idx,
        child: Text(
          '$nm (الإجمالي: ${_formatQtyValue(qt)})',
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
              crossAxisAlignment: CrossAxisAlignment.stretch,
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
                const SizedBox(height: 4),
                Text(
                  'الرصيد الحالي في ($_selectedWarehouse): ${_formatQtyValue(whAvailable)}',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.bold,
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
                        ? 'الرصيد الفعلي بعد الجرد في هذا المستودع'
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
  final List<_JsonMap> warehouseStocks;

  const _TransferFormDialog({
    required this.items,
    required this.warehouses,
    this.warehouseStocks = const [],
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

  String _pickStockedWarehouseFor(_JsonMap item) {
    for (final w in widget.warehouses) {
      if (_availableInWarehouse(widget.warehouseStocks, item, w) > 0) {
        return w;
      }
    }
    final defaultWh =
        '${item['warehouse'] ?? item['warehouse_name'] ?? ''}'.trim();
    if (defaultWh.isNotEmpty && widget.warehouses.contains(defaultWh)) {
      return defaultWh;
    }
    return widget.warehouses.first;
  }

  @override
  void initState() {
    super.initState();
    _fromWh = widget.items.isNotEmpty
        ? _pickStockedWarehouseFor(widget.items.first)
        : widget.warehouses.first;
    _toWh = widget.warehouses.firstWhere(
      (w) => w != _fromWh,
      orElse: () => widget.warehouses.first,
    );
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
    final itemName = '${item['name'] ?? item['item_name'] ?? 'صنف'}';

    final now = DateTime.now();
    final datePart = _formatDateCompact(now);
    final suffix =
        (now.millisecondsSinceEpoch % 100000).toString().padLeft(5, '0');
    final refNo = 'TRF-$datePart-$suffix';
    final dateStr = _formatDateTimeNow();

    setState(() {
      _saving = true;
      _errorText = null;
    });

    try {
      final db = await DbHelper.instance.database;
      await db.transaction((txn) async {
        final cols = await _readTableColumns(txn, 'items');
        final Object? itemId = cols.contains('id') ? item['id'] : null;
        final itemBarcode =
            '${item['barcode'] ?? item['code'] ?? item['sku'] ?? ''}'.trim();
        final defaultWh =
            '${item['warehouse'] ?? item['warehouse_name'] ?? 'المستودع الرئيسي'}'
                .trim();

        final hasRows = await _hasAnyWarehouseStockForItemDb(
          txn,
          itemId: itemId,
          itemBarcode: itemBarcode,
          itemName: itemName,
        );
        if (!hasRows) {
          await _upsertWarehouseStockQtyDb(
            txn,
            itemId: itemId,
            itemBarcode: itemBarcode,
            itemName: itemName,
            warehouseName: defaultWh.isEmpty ? _fromWh : defaultWh,
            qty: currentQty,
          );
        }

        final fromAvailable = (await _readWarehouseStockQtyDb(
              txn,
              itemId: itemId,
              itemBarcode: itemBarcode,
              itemName: itemName,
              warehouseName: _fromWh,
            )) ??
            0.0;

        if (qty > fromAvailable) {
          throw StateError(
            'الرصيد المتاح في ($_fromWh) هو (${_formatQtyValue(fromAvailable)}) فقط',
          );
        }

        final toAvailable = (await _readWarehouseStockQtyDb(
              txn,
              itemId: itemId,
              itemBarcode: itemBarcode,
              itemName: itemName,
              warehouseName: _toWh,
            )) ??
            0.0;

        await _upsertWarehouseStockQtyDb(
          txn,
          itemId: itemId,
          itemBarcode: itemBarcode,
          itemName: itemName,
          warehouseName: _fromWh,
          qty: fromAvailable - qty,
        );

        await _upsertWarehouseStockQtyDb(
          txn,
          itemId: itemId,
          itemBarcode: itemBarcode,
          itemName: itemName,
          warehouseName: _toWh,
          qty: toAvailable + qty,
        );

        await txn.insert('stock_transfers', {
          'ref_no': refNo,
          'item_id': itemId,
          'item_name': itemName,
          'from_warehouse': _fromWh,
          'to_warehouse': _toWh,
          'qty': qty,
          'note': _noteCtrl.text.trim(),
          'date': dateStr,
        });

        if ((fromAvailable - qty) <= 0.0001 &&
            (defaultWh.isEmpty || defaultWh == _fromWh)) {
          final whCol = _pickColumn(cols, ['warehouse', 'warehouse_name']);
          final whereEntry = _resolveItemWhereKey(cols, item);
          if (whCol.isNotEmpty && whereEntry != null) {
            await txn.update(
              'items',
              {whCol: _toWh},
              where: '${whereEntry.key} = ?',
              whereArgs: [whereEntry.value],
            );
          }
        }
      });

      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on StateError catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _errorText = e.message;
      });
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
    final selectedItem = widget.items[_selectedItemIndex];
    final fromAvailable = _availableInWarehouse(
      widget.warehouseStocks,
      selectedItem,
      _fromWh,
    );

    final itemEntries = widget.items.asMap().entries.map((entry) {
      final idx = entry.key;
      final it = entry.value;
      final nm = '${it['name'] ?? it['item_name'] ?? 'صنف'}';
      final qt = _toDouble(it['qty'] ?? it['quantity'] ?? it['stock']);
      return DropdownMenuItem<int>(
        value: idx,
        child: Text(
          '$nm (الإجمالي: ${_formatQtyValue(qt)})',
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
              crossAxisAlignment: CrossAxisAlignment.stretch,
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
                        if (v != null) {
                          setState(() {
                            _selectedItemIndex = v;
                            _fromWh =
                                _pickStockedWarehouseFor(widget.items[v]);
                            if (_toWh == _fromWh) {
                              _toWh = widget.warehouses.firstWhere(
                                (w) => w != _fromWh,
                                orElse: () => widget.warehouses.first,
                              );
                            }
                          });
                        }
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
                const SizedBox(height: 4),
                Text(
                  'المتاح في ($_fromWh): ${_formatQtyValue(fromAvailable)}',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.bold,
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
  final String itemSerial;
  final List<String> availableSerials;

  const _BarcodePrintDialog({
    required this.itemName,
    required this.barcodeValue,
    required this.itemSerial,
    required this.availableSerials,
  });

  @override
  State<_BarcodePrintDialog> createState() => _BarcodePrintDialogState();
}

class _BarcodePrintDialogState extends State<_BarcodePrintDialog> {
  final _countCtrl = TextEditingController(text: '4');
  bool _printSerialMode = false;
  bool _includeItemSerial = true;

  @override
  void dispose() {
    _countCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hasSerials = widget.availableSerials.isNotEmpty;
    final hasSingleSerial = widget.itemSerial.isNotEmpty &&
        _code128TextRegex.hasMatch(widget.itemSerial);

    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: const Text('طباعة ملصقات الباركود والسيريال'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'الصنف: ${widget.itemName}',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            Directionality(
              textDirection: TextDirection.ltr,
              child: Text(
                'Barcode: ${widget.barcodeValue}',
                style: const TextStyle(fontSize: 12),
              ),
            ),
            if (hasSerials) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  ChoiceChip(
                    label: const Text('باركود الصنف'),
                    selected: !_printSerialMode,
                    onSelected: (_) =>
                        setState(() => _printSerialMode = false),
                  ),
                  ChoiceChip(
                    label: Text(
                      'ملصقات S/N (${widget.availableSerials.length})',
                    ),
                    selected: _printSerialMode,
                    onSelected: (_) => setState(() => _printSerialMode = true),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 12),
            if (_printSerialMode && hasSerials)
              Text(
                'سيتم تجهيز (${widget.availableSerials.length}) ملصقاً حرارياً بحيث يحمل كل ملصق باركود رقم تسلسلي فريد (58×34 مم).',
                style: const TextStyle(fontSize: 12),
              )
            else ...[
              TextField(
                controller: _countCtrl,
                autofocus: true,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'عدد الملصقات (1 - 100)',
                  hintText: 'مثال: 10',
                ),
              ),
              if (hasSingleSerial)
                CheckboxListTile(
                  value: _includeItemSerial,
                  onChanged: (v) =>
                      setState(() => _includeItemSerial = v ?? true),
                  controlAffinity: ListTileControlAffinity.leading,
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: const Text(
                    'إظهار الرقم التسلسلي على الملصق',
                    style: TextStyle(fontSize: 11.8),
                  ),
                ),
            ],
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
              Navigator.of(context).pop(
                _BarcodePrintRequest(
                  printSerials: _printSerialMode && hasSerials,
                  count: rawCount.clamp(1, 100).toInt(),
                  includeItemSerial: _includeItemSerial,
                  serials: widget.availableSerials,
                ),
              );
            },
            icon: const Icon(Icons.print_rounded, size: 17),
            label: const Text('طباعة'),
          ),
        ],
      ),
    );
  }
}
