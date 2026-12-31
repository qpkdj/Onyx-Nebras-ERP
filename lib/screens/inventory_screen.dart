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
final RegExp _arabicCharRegex = RegExp(r'[\u0600-\u06FF]');

class _ActiveCurrency {
  final String code;
  final String name;
  final String symbol;
  final int decimals;

  const _ActiveCurrency({
    required this.code,
    required this.name,
    required this.symbol,
    required this.decimals,
  });

  static const _ActiveCurrency defaultYer = _ActiveCurrency(
    code: DbHelper.defaultCurrencyCode,
    name: DbHelper.defaultCurrencyName,
    symbol: DbHelper.defaultCurrencySymbol,
    decimals: DbHelper.defaultCurrencyDecimals,
  );

  factory _ActiveCurrency.fromMap(_JsonMap row) {
    final rawCode = '${row['code'] ?? DbHelper.defaultCurrencyCode}'
        .trim()
        .toUpperCase();
    final code = rawCode.isEmpty ? DbHelper.defaultCurrencyCode : rawCode;
    final rawName = '${row['name'] ?? DbHelper.defaultCurrencyName}'.trim();
    final rawSymbol =
        '${row['symbol'] ?? DbHelper.defaultCurrencySymbol}'.trim();
    final rawDec = row['decimals'];
    final parsedDec = rawDec is num
        ? rawDec.toInt()
        : (int.tryParse('${rawDec ?? ''}'.trim()) ??
            DbHelper.defaultCurrencyDecimals);
    return _ActiveCurrency(
      code: code,
      name: rawName.isEmpty ? DbHelper.defaultCurrencyName : rawName,
      symbol: rawSymbol.isEmpty ? code : rawSymbol,
      decimals: parsedDec.clamp(0, 3).toInt(),
    );
  }

  String get displaySymbol => symbol.isNotEmpty ? symbol : code;

  double get samplePreviewPrice => decimals == 0 ? 1000.0 : 10.0;

  String format(
    double amount, {
    bool forPdf = false,
    bool hasArabicFont = true,
    bool asciiOnly = false,
  }) {
    final safeAmount = amount.isFinite ? amount : 0.0;
    final numText = safeAmount.toStringAsFixed(decimals);
    if (symbol == '\$') {
      return '\$$numText';
    }
    final needsAscii = asciiOnly ||
        (forPdf && !hasArabicFont && _arabicCharRegex.hasMatch(symbol));
    final effectiveSymbol = needsAscii ? code : symbol;
    return '$numText $effectiveSymbol';
  }
}

Future<_ActiveCurrency> _loadActiveCurrencyDb() async {
  try {
    final map = await DbHelper.instance.getBaseCurrencyInfo();
    return _ActiveCurrency.fromMap(map);
  } catch (_) {
    return _ActiveCurrency.defaultYer;
  }
}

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

String _formatMm(double mm) {
  if (mm == mm.roundToDouble()) return '${mm.toInt()}';
  return mm.toStringAsFixed(1);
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

double _parseDoubleSafe(String raw, {double fallback = 0.0}) {
  final cleaned = raw.trim().replaceAll(',', '.');
  if (cleaned.isEmpty) return fallback;
  return double.tryParse(cleaned) ?? fallback;
}

int _parseIntSafe(String raw, {int fallback = 0}) {
  final cleaned = raw.trim();
  if (cleaned.isEmpty) return fallback;
  return int.tryParse(cleaned) ?? fallback;
}

double _parseAnyDouble(dynamic value) {
  if (value == null) return 0.0;
  if (value is num) return value.toDouble();
  return double.tryParse('$value'.trim()) ?? 0.0;
}

String _dlgItemName(_JsonMap item) {
  final name = '${item['name'] ?? item['item_name'] ?? 'صنف'}'.trim();
  return name.isEmpty ? 'صنف' : name;
}

String _dlgItemCode(_JsonMap item) {
  return '${item['barcode'] ?? item['code'] ?? item['sku'] ?? ''}'.trim();
}

String _dlgItemSerial(_JsonMap item) {
  return '${item['serial_number'] ?? item['serial'] ?? item['imei'] ?? ''}'
      .trim();
}

String _dlgItemCategory(_JsonMap item) {
  final cat =
      '${item['category'] ?? item['group_name'] ?? item['cat'] ?? ''}'.trim();
  return cat.isEmpty ? 'عام' : cat;
}

String _dlgItemUnit(_JsonMap item) {
  final unit = '${item['unit'] ?? ''}'.trim();
  return unit.isEmpty ? 'حبة' : unit;
}

String _dlgItemWarehouse(_JsonMap item) {
  final wh = '${item['warehouse'] ?? item['warehouse_name'] ?? ''}'.trim();
  return wh.isEmpty ? 'المستودع الرئيسي' : wh;
}

double _dlgItemCost(_JsonMap item) {
  final raw = item['cost_price'] ??
      item['buy_price'] ??
      item['purchase_price'] ??
      item['cost'];
  if (raw is num) return raw.toDouble();
  return double.tryParse('${raw ?? ''}'.trim()) ?? 0.0;
}

double _dlgItemSale(_JsonMap item) {
  final raw = item['sale_price'] ?? item['price'] ?? item['unit_price'];
  if (raw is num) return raw.toDouble();
  return double.tryParse('${raw ?? ''}'.trim()) ?? 0.0;
}

double _dlgItemQty(_JsonMap item) {
  final raw = item['qty'] ?? item['quantity'] ?? item['stock'];
  if (raw is num) return raw.toDouble();
  return double.tryParse('${raw ?? ''}'.trim()) ?? 0.0;
}

double _dlgItemMinQty(_JsonMap item) {
  final raw = item['min_qty'] ?? item['reorder_level'];
  if (raw == null) return 15.0;
  final val = raw is num
      ? raw.toDouble()
      : (double.tryParse('$raw'.trim()) ?? 15.0);
  return val <= 0 ? 15.0 : val;
}

int _findItemIndex(List<_JsonMap> items, _JsonMap target) {
  final targetId = target['id'];
  final targetCode = _dlgItemCode(target).toLowerCase();
  final targetName = _dlgItemName(target).toLowerCase();
  return items.indexWhere((it) {
    if (targetId != null && it['id'] != null) {
      return it['id'] == targetId;
    }
    if (targetCode.isNotEmpty &&
        _dlgItemCode(it).toLowerCase() == targetCode) {
      return true;
    }
    return _dlgItemName(it).toLowerCase() == targetName;
  });
}

String _safeAsciiBarcodeOf(_JsonMap item) {
  final raw = _dlgItemCode(item);
  if (raw.isNotEmpty && _code128TextRegex.hasMatch(raw)) return raw;
  final id = item['id'];
  if (id != null) return 'ITEM-$id';
  final hash = _dlgItemName(item).hashCode.abs().toString();
  return 'ITEM-${hash.length > 6 ? hash.substring(0, 6) : hash}';
}

bool _serialBelongsToItemOf(_JsonMap serialRow, _JsonMap item) {
  final itemId = item['id'];
  final sItemId = serialRow['item_id'];
  if (itemId != null && sItemId != null && itemId == sItemId) {
    return true;
  }
  final itemCode = _dlgItemCode(item).toLowerCase();
  final sCode = '${serialRow['item_barcode'] ?? ''}'.trim().toLowerCase();
  if (itemCode.isNotEmpty && sCode.isNotEmpty && itemCode == sCode) {
    return true;
  }
  if (itemId == null && itemCode.isEmpty) {
    return '${serialRow['item_name'] ?? ''}'.trim().toLowerCase() ==
        _dlgItemName(item).toLowerCase();
  }
  return false;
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

Future<void> _addColumnIfMissingDb(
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

Future<void> _ensureInventoryTablesDb(DatabaseExecutor db) async {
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
    await _addColumnIfMissingDb(
      db,
      itemCols,
      'items',
      'barcode',
      "TEXT DEFAULT ''",
    );
    await _addColumnIfMissingDb(
      db,
      itemCols,
      'items',
      'serial_number',
      "TEXT DEFAULT ''",
    );
    await _addColumnIfMissingDb(
      db,
      itemCols,
      'items',
      'category',
      "TEXT DEFAULT 'عام'",
    );
    await _addColumnIfMissingDb(
      db,
      itemCols,
      'items',
      'unit',
      "TEXT DEFAULT 'حبة'",
    );
    await _addColumnIfMissingDb(
      db,
      itemCols,
      'items',
      'cost_price',
      'REAL NOT NULL DEFAULT 0',
    );
    await _addColumnIfMissingDb(
      db,
      itemCols,
      'items',
      'min_qty',
      'REAL NOT NULL DEFAULT 15',
    );
    await _addColumnIfMissingDb(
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

  await _ensureLabelPrefsTable(db);

  final countRes = await db.rawQuery('SELECT COUNT(*) as c FROM warehouses');
  final count = countRes.isEmpty
      ? 0
      : ((_JsonMap.from(countRes.first)['c'] as num?)?.toInt() ?? 0);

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
      : ((_JsonMap.from(wsCountRes.first)['c'] as num?)?.toInt() ?? 0);

  if (wsCount == 0 && itemCols.isNotEmpty) {
    final nameCol = _pickColumn(itemCols, ['name', 'item_name']);
    final codeCol = _pickColumn(itemCols, ['barcode', 'code', 'sku']);
    final qtyCol = _pickColumn(itemCols, ['qty', 'quantity', 'stock']);
    final whCol = _pickColumn(itemCols, ['warehouse', 'warehouse_name']);
    if (nameCol.isNotEmpty && qtyCol.isNotEmpty) {
      final existingItems = await db.query('items');
      for (final raw in existingItems) {
        final it = _JsonMap.from(raw);
        final name = '${it[nameCol] ?? 'صنف'}'.trim();
        final bc = codeCol.isNotEmpty ? '${it[codeCol] ?? ''}'.trim() : '';
        final wh = whCol.isNotEmpty ? '${it[whCol] ?? ''}'.trim() : '';
        final qty = _parseAnyDouble(it[qtyCol]);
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

Future<List<String>> _loadWarehouseNamesDb(DatabaseExecutor db) async {
  final rows = await db.query('warehouses', orderBy: 'id ASC');
  final List<String> names = [];
  for (final r in rows) {
    final n = '${r['name'] ?? ''}'.trim();
    if (n.isNotEmpty && !names.contains(n)) {
      names.add(n);
    }
  }
  if (names.isEmpty) {
    names.add('المستودع الرئيسي');
  }
  return names;
}

Future<String?> _generateBarcodeForSingleItemDb(
  _JsonMap item, {
  bool ean13 = false,
}) async {
  final db = await DbHelper.instance.database;
  String? generatedCode;
  await db.transaction((txn) async {
    final cols = await _readTableColumns(txn, 'items');
    final codeCol = _pickColumn(cols, ['barcode', 'code', 'sku']);
    final nameCol = _pickColumn(cols, ['name', 'item_name']);
    if (codeCol.isEmpty) {
      throw StateError('عمود الباركود غير موجود في جدول الأصناف.');
    }
    final whereEntry = _resolveItemWhereKey(
      cols,
      item,
      nameCol: nameCol,
      codeCol: codeCol,
    );
    if (whereEntry == null) {
      throw StateError('تعذر تحديد مفتاح الصنف لتوليد الباركود.');
    }
    final newCode = await _generateUniqueBarcodeDb(txn, ean13: ean13);
    final affected = await txn.update(
      'items',
      {codeCol: newCode},
      where: '${whereEntry.key} = ?',
      whereArgs: [whereEntry.value],
    );
    if (affected > 0) {
      generatedCode = newCode;
      if (cols.contains('id') && item['id'] != null) {
        await txn.update(
          'warehouse_stock',
          {'item_barcode': newCode},
          where: 'item_id = ?',
          whereArgs: [item['id']],
        );
        await txn.update(
          'item_serials',
          {'item_barcode': newCode},
          where: 'item_id = ?',
          whereArgs: [item['id']],
        );
      } else {
        await txn.update(
          'warehouse_stock',
          {'item_barcode': newCode},
          where: 'LOWER(item_name) = LOWER(?)',
          whereArgs: [_dlgItemName(item)],
        );
        await txn.update(
          'item_serials',
          {'item_barcode': newCode},
          where: 'LOWER(item_name) = LOWER(?)',
          whereArgs: [_dlgItemName(item)],
        );
      }
    }
  });
  return generatedCode;
}

class _LabelPreset {
  final String id;
  final String label;
  final double widthMm;
  final double heightMm;
  final bool isA4Grid;
  final int a4Columns;
  final int a4Rows;

  const _LabelPreset({
    required this.id,
    required this.label,
    required this.widthMm,
    required this.heightMm,
    this.isA4Grid = false,
    this.a4Columns = 3,
    this.a4Rows = 8,
  });
}

const List<_LabelPreset> _kLabelPresets = [
  _LabelPreset(id: '50x20', label: 'رول 50×20 مم', widthMm: 50, heightMm: 20),
  _LabelPreset(id: '60x20', label: 'رول 60×20 مم', widthMm: 60, heightMm: 20),
  _LabelPreset(id: '58x34', label: 'رول 58×34 مم', widthMm: 58, heightMm: 34),
  _LabelPreset(id: '40x30', label: 'رول 40×30 مم', widthMm: 40, heightMm: 30),
  _LabelPreset(
    id: 'a4_grid',
    label: 'ورق A4 (شبكة 3×8)',
    widthMm: 210,
    heightMm: 297,
    isA4Grid: true,
    a4Columns: 3,
    a4Rows: 8,
  ),
  _LabelPreset(id: 'custom', label: 'مقاس مخصص (مم)', widthMm: 50, heightMm: 20),
];

class _LabelPrintConfig {
  final String presetId;
  final double widthMm;
  final double heightMm;
  final bool isA4Grid;
  final int a4Columns;
  final int a4Rows;
  final bool includeHeader;
  final bool includeSku;
  final bool includePrice;

  const _LabelPrintConfig({
    required this.presetId,
    required this.widthMm,
    required this.heightMm,
    required this.isA4Grid,
    required this.a4Columns,
    required this.a4Rows,
    required this.includeHeader,
    required this.includeSku,
    required this.includePrice,
  });

  static const _LabelPrintConfig defaultConfig = _LabelPrintConfig(
    presetId: '50x20',
    widthMm: 50,
    heightMm: 20,
    isA4Grid: false,
    a4Columns: 3,
    a4Rows: 8,
    includeHeader: false,
    includeSku: false,
    includePrice: false,
  );

  bool get isCompact => !isA4Grid && heightMm <= 24.0;

  String get displaySummary => isA4Grid
      ? 'A4 شبكة ($a4Columns×$a4Rows)'
      : '${_formatMm(widthMm)}×${_formatMm(heightMm)} مم';

  PdfPageFormat get pageFormat {
    if (isA4Grid) return PdfPageFormat.a4;
    return PdfPageFormat(
      widthMm * PdfPageFormat.mm,
      heightMm * PdfPageFormat.mm,
      marginLeft: 0,
      marginRight: 0,
      marginTop: 0,
      marginBottom: 0,
    );
  }

  _LabelPrintConfig copyWith({
    String? presetId,
    double? widthMm,
    double? heightMm,
    bool? isA4Grid,
    int? a4Columns,
    int? a4Rows,
    bool? includeHeader,
    bool? includeSku,
    bool? includePrice,
  }) {
    return _LabelPrintConfig(
      presetId: presetId ?? this.presetId,
      widthMm: widthMm ?? this.widthMm,
      heightMm: heightMm ?? this.heightMm,
      isA4Grid: isA4Grid ?? this.isA4Grid,
      a4Columns: a4Columns ?? this.a4Columns,
      a4Rows: a4Rows ?? this.a4Rows,
      includeHeader: includeHeader ?? this.includeHeader,
      includeSku: includeSku ?? this.includeSku,
      includePrice: includePrice ?? this.includePrice,
    );
  }

  factory _LabelPrintConfig.fromMap(_JsonMap row) {
    final presetId = '${row['preset_id'] ?? '50x20'}'.trim();
    final rawW = (row['width_mm'] as num?)?.toDouble() ?? 50.0;
    final rawH = (row['height_mm'] as num?)?.toDouble() ?? 20.0;
    final isA4 = ((row['is_a4_grid'] as num?)?.toInt() ?? 0) == 1;
    final cols = ((row['a4_cols'] as num?)?.toInt() ?? 3).clamp(2, 5).toInt();
    final rows = ((row['a4_rows'] as num?)?.toInt() ?? 8).clamp(4, 12).toInt();
    final incHeader = ((row['include_header'] as num?)?.toInt() ?? 0) == 1;
    final incSku = ((row['include_sku'] as num?)?.toInt() ?? 0) == 1;
    final incPrice = ((row['include_price'] as num?)?.toInt() ?? 0) == 1;

    return _LabelPrintConfig(
      presetId: presetId.isEmpty ? '50x20' : presetId,
      widthMm: isA4 ? 210.0 : rawW.clamp(25.0, 210.0).toDouble(),
      heightMm: isA4 ? 297.0 : rawH.clamp(12.0, 297.0).toDouble(),
      isA4Grid: isA4,
      a4Columns: cols,
      a4Rows: rows,
      includeHeader: incHeader,
      includeSku: incSku,
      includePrice: incPrice,
    );
  }

  _SqlRow toRow() {
    return {
      'id': 1,
      'preset_id': presetId,
      'width_mm': widthMm,
      'height_mm': heightMm,
      'is_a4_grid': isA4Grid ? 1 : 0,
      'a4_cols': a4Columns,
      'a4_rows': a4Rows,
      'include_header': includeHeader ? 1 : 0,
      'include_sku': includeSku ? 1 : 0,
      'include_price': includePrice ? 1 : 0,
    };
  }
}

Future<void> _ensureLabelPrefsTable(DatabaseExecutor db) async {
  await db.execute('''
    CREATE TABLE IF NOT EXISTS label_print_prefs (
      id INTEGER PRIMARY KEY CHECK (id = 1),
      preset_id TEXT NOT NULL DEFAULT '50x20',
      width_mm REAL NOT NULL DEFAULT 50,
      height_mm REAL NOT NULL DEFAULT 20,
      is_a4_grid INTEGER NOT NULL DEFAULT 0,
      a4_cols INTEGER NOT NULL DEFAULT 3,
      a4_rows INTEGER NOT NULL DEFAULT 8,
      include_header INTEGER NOT NULL DEFAULT 0,
      include_sku INTEGER NOT NULL DEFAULT 0,
      include_price INTEGER NOT NULL DEFAULT 0
    )
  ''');
}

Future<_LabelPrintConfig> _loadLabelPrintConfigDb(DatabaseExecutor db) async {
  try {
    await _ensureLabelPrefsTable(db);
    final rows = await db.query(
      'label_print_prefs',
      where: 'id = 1',
      limit: 1,
    );
    if (rows.isEmpty) return _LabelPrintConfig.defaultConfig;
    return _LabelPrintConfig.fromMap(_JsonMap.from(rows.first));
  } catch (_) {
    return _LabelPrintConfig.defaultConfig;
  }
}

Future<void> _saveLabelPrintConfigDb(
  DatabaseExecutor db,
  _LabelPrintConfig config,
) async {
  try {
    await _ensureLabelPrefsTable(db);
    await db.insert(
      'label_print_prefs',
      config.toRow(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  } catch (_) {
    // تجاهل الخطأ غير الحرج عند حفظ تفضيل المقاس
  }
}

class _LabelPrintItem {
  final String itemName;
  final String barcodeData;
  final String sku;
  final double price;
  final String serialLine;
  final bool isSerialLabel;

  const _LabelPrintItem({
    required this.itemName,
    required this.barcodeData,
    this.sku = '',
    this.price = 0.0,
    this.serialLine = '',
    this.isSerialLabel = false,
  });
}

class _BarcodePrintRequest {
  final bool printSerials;
  final int count;
  final bool includeItemSerial;
  final List<String> serials;
  final _LabelPrintConfig config;
  final bool saveAsDefault;

  const _BarcodePrintRequest({
    required this.printSerials,
    required this.count,
    required this.includeItemSerial,
    required this.serials,
    required this.config,
    required this.saveAsDefault,
  });
}

class _SerialPrintRequest {
  final _LabelPrintConfig config;
  final bool saveAsDefault;

  const _SerialPrintRequest({
    required this.config,
    required this.saveAsDefault,
  });
}

class InventoryScanMatch {
  final Map<String, dynamic> item;
  final String? matchedSerial;
  final String scannedCode;

  const InventoryScanMatch({
    required this.item,
    required this.scannedCode,
    this.matchedSerial,
  });
}

enum InventoryInitialAction {
  none,
  addItem,
  scanBarcode,
  printBarcode,
  labelSettings,
  generateMissingBarcodes,
  batchSerials,
  singleSerial,
  addWarehouse,
  adjustment,
  transfer,
  printReport,
}
// ===== نهاية المرحلة 1 من 6 =====
class InventoryScreen extends StatefulWidget {
  final int initialTab;
  final String initialStockFilter;
  final String initialSerialStatusFilter;
  final String initialQuery;
  final String? initialBarcodeForNewItem;
  final InventoryInitialAction initialAction;
  final ValueChanged<String>? onLabelConfigChanged;

  const InventoryScreen({
    super.key,
    this.initialTab = 0,
    this.initialStockFilter = 'الكل',
    this.initialSerialStatusFilter = 'الكل',
    this.initialQuery = '',
    this.initialBarcodeForNewItem,
    this.initialAction = InventoryInitialAction.none,
    this.onLabelConfigChanged,
  });

  static Future<String?> scanBarcode(BuildContext context) {
    return BarcodeScannerSheet.scan(context);
  }

  static Future<String> getSavedLabelSummary() async {
    final db = await DbHelper.instance.database;
    await _ensureInventoryTablesDb(db);
    final cfg = await _loadLabelPrintConfigDb(db);
    return cfg.displaySummary;
  }

  static Future<InventoryScanMatch?> findItemByCodeOrSerial(
    String rawCode,
  ) async {
    final code = rawCode.trim();
    if (code.isEmpty) return null;
    final db = await DbHelper.instance.database;
    await _ensureInventoryTablesDb(db);
    final cols = await _readTableColumns(db, 'items');
    final lowerCode = code.toLowerCase();

    final candidateCols = <String>[
      'barcode',
      'code',
      'sku',
      'serial_number',
      'serial',
      'imei',
    ].where(cols.contains).toList();

    for (final col in candidateCols) {
      final rows = await db.query(
        'items',
        where: 'LOWER(TRIM($col)) = ?',
        whereArgs: [lowerCode],
        limit: 1,
      );
      if (rows.isNotEmpty) {
        final item = _JsonMap.from(rows.first);
        final isSerialCol =
            col == 'serial_number' || col == 'serial' || col == 'imei';
        return InventoryScanMatch(
          item: item,
          scannedCode: code,
          matchedSerial: isSerialCol ? code : null,
        );
      }
    }

    final sRows = await db.query(
      'item_serials',
      where: 'LOWER(TRIM(serial_no)) = ?',
      whereArgs: [lowerCode],
      limit: 1,
    );
    if (sRows.isNotEmpty) {
      final sr = _JsonMap.from(sRows.first);
      final sn = '${sr['serial_no'] ?? code}'.trim();
      final sItemId = sr['item_id'];
      if (cols.contains('id') && sItemId != null) {
        final rows = await db.query(
          'items',
          where: 'id = ?',
          whereArgs: [sItemId],
          limit: 1,
        );
        if (rows.isNotEmpty) {
          return InventoryScanMatch(
            item: _JsonMap.from(rows.first),
            scannedCode: code,
            matchedSerial: sn,
          );
        }
      }
      final sBarcode = '${sr['item_barcode'] ?? ''}'.trim().toLowerCase();
      if (sBarcode.isNotEmpty && cols.contains('barcode')) {
        final rows = await db.query(
          'items',
          where: 'LOWER(TRIM(barcode)) = ?',
          whereArgs: [sBarcode],
          limit: 1,
        );
        if (rows.isNotEmpty) {
          return InventoryScanMatch(
            item: _JsonMap.from(rows.first),
            scannedCode: code,
            matchedSerial: sn,
          );
        }
      }
      final sName = '${sr['item_name'] ?? ''}'.trim().toLowerCase();
      final nameCol = _pickColumn(cols, ['name', 'item_name']);
      if (sName.isNotEmpty && nameCol.isNotEmpty) {
        final rows = await db.query(
          'items',
          where: 'LOWER(TRIM($nameCol)) = ?',
          whereArgs: [sName],
          limit: 1,
        );
        if (rows.isNotEmpty) {
          return InventoryScanMatch(
            item: _JsonMap.from(rows.first),
            scannedCode: code,
            matchedSerial: sn,
          );
        }
      }
    }
    return null;
  }

  static Future<String?> openLabelSettings(BuildContext context) async {
    final db = await DbHelper.instance.database;
    await _ensureInventoryTablesDb(db);
    final current = await _loadLabelPrintConfigDb(db);
    final currency = await _loadActiveCurrencyDb();
    if (!context.mounted) return null;

    final req = await showDialog<_SerialPrintRequest>(
      context: context,
      builder: (ctx) => _SerialLabelPrintDialog(
        title: 'إعداد مقاس ملصق الباركود',
        confirmLabel: 'حفظ المقاس',
        labelCount: 0,
        initialConfig: current,
        defaultSaveAsDefault: true,
        currency: currency,
      ),
    );
    if (req == null) return null;
    await _saveLabelPrintConfigDb(db, req.config);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.primaryTeal,
          content: Text(
            'تم حفظ مقاس الملصق الافتراضي: ${req.config.displaySummary}',
          ),
        ),
      );
    }
    return req.config.displaySummary;
  }

  static Future<void> printItemBarcode(
    BuildContext context,
    Map<String, dynamic> item, {
    ValueChanged<String>? onLabelConfigChanged,
  }) async {
    final db = await DbHelper.instance.database;
    await _ensureInventoryTablesDb(db);
    final savedConfig = await _loadLabelPrintConfigDb(db);
    final currency = await _loadActiveCurrencyDb();
    final rawSerials = await db.query('item_serials', orderBy: 'id DESC');
    final itemSerials = rawSerials
        .map((r) => _JsonMap.from(r))
        .where((s) => _serialBelongsToItemOf(s, item))
        .map((s) => '${s['serial_no'] ?? ''}'.trim())
        .where((sn) => sn.isNotEmpty && _code128TextRegex.hasMatch(sn))
        .toList();
    if (!context.mounted) return;

    final req = await showDialog<_BarcodePrintRequest>(
      context: context,
      builder: (ctx) => _BarcodePrintDialog(
        itemName: _dlgItemName(item),
        barcodeValue: _safeAsciiBarcodeOf(item),
        itemSerial: _dlgItemSerial(item),
        availableSerials: itemSerials,
        initialConfig: savedConfig,
        currency: currency,
      ),
    );
    if (req == null) return;

    if (req.saveAsDefault) {
      await _saveLabelPrintConfigDb(db, req.config);
      onLabelConfigChanged?.call(req.config.displaySummary);
    }

    try {
      if (req.printSerials && req.serials.isNotEmpty) {
        await InventoryScreenState._printSerialLabelsPdfCore(
          req.serials
              .map((sn) => <String, dynamic>{
                    'serial_no': sn,
                    'item_name': _dlgItemName(item),
                    'item_barcode': _safeAsciiBarcodeOf(item),
                    'price': _dlgItemSale(item),
                  })
              .toList(),
          fileTag: _safeAsciiBarcodeOf(item),
          config: req.config,
          currency: currency,
        );
      } else {
        await InventoryScreenState._printBarcodeLabelsPdfCore(
          item,
          req.count,
          includeItemSerial: req.includeItemSerial,
          config: req.config,
          currency: currency,
        );
      }
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.dangerRed,
          content: Text('تعذر طباعة ملصقات الباركود: $e'),
        ),
      );
    }
  }

  static Future<void> printSerialLabels(
    BuildContext context,
    List<_JsonMap> serialEntries, {
    String fileTag = 'serials',
    ValueChanged<String>? onLabelConfigChanged,
  }) async {
    final validEntries = serialEntries.where((e) {
      final sn = '${e['serial_no'] ?? ''}'.trim();
      return sn.isNotEmpty && _code128TextRegex.hasMatch(sn);
    }).take(200).toList();

    if (validEntries.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: AppTheme.dangerRed,
          content: Text('لا توجد أرقام تسلسلية صالحة للطباعة (ASCII).'),
        ),
      );
      return;
    }

    final db = await DbHelper.instance.database;
    await _ensureInventoryTablesDb(db);
    final savedConfig = await _loadLabelPrintConfigDb(db);
    final currency = await _loadActiveCurrencyDb();
    if (!context.mounted) return;

    final req = await showDialog<_SerialPrintRequest>(
      context: context,
      builder: (ctx) => _SerialLabelPrintDialog(
        title: 'طباعة ملصقات الأرقام التسلسلية',
        confirmLabel: 'طباعة',
        labelCount: validEntries.length,
        initialConfig: savedConfig,
        currency: currency,
      ),
    );
    if (req == null) return;

    if (req.saveAsDefault) {
      await _saveLabelPrintConfigDb(db, req.config);
      onLabelConfigChanged?.call(req.config.displaySummary);
    }

    try {
      await InventoryScreenState._printSerialLabelsPdfCore(
        validEntries,
        fileTag: fileTag,
        config: req.config,
        currency: currency,
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.dangerRed,
          content: Text('تعذر طباعة ملصقات الأرقام التسلسلية: $e'),
        ),
      );
    }
  }

  static Future<void> openBarcodePrintPicker(
    BuildContext context, {
    ValueChanged<String>? onLabelConfigChanged,
  }) async {
    final db = await DbHelper.instance.database;
    await _ensureInventoryTablesDb(db);
    final rawItems = await DbHelper.instance.getItems();
    final items = rawItems.map((e) => _JsonMap.from(e)).toList();
    if (!context.mounted) return;
    if (items.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: AppTheme.dangerRed,
          content: Text('لا توجد أصناف مسجلة لطباعة باركودها.'),
        ),
      );
      return;
    }

    final initialSummary = (await _loadLabelPrintConfigDb(db)).displaySummary;
    final currency = await _loadActiveCurrencyDb();
    if (!context.mounted) return;

    final picked = await showModalBottomSheet<_JsonMap>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _InventoryItemPickerSheet(
        title: 'اختر صنفاً لطباعة الباركود',
        items: items,
        initialLabelSummary: initialSummary,
        getLabelSummary: getSavedLabelSummary,
        currency: currency,
        onOpenLabelSettings: () async {
          if (!ctx.mounted) return;
          final updated = await openLabelSettings(ctx);
          if (updated != null) onLabelConfigChanged?.call(updated);
        },
      ),
    );

    if (picked == null || !context.mounted) return;
    await printItemBarcode(
      context,
      picked,
      onLabelConfigChanged: onLabelConfigChanged,
    );
  }

  static Future<bool> openItemForm(
    BuildContext context, {
    Map<String, dynamic>? existing,
    String? initialBarcode,
  }) async {
    final db = await DbHelper.instance.database;
    await _ensureInventoryTablesDb(db);
    final warehouses = await _loadWarehouseNamesDb(db);
    final currency = await _loadActiveCurrencyDb();
    if (!context.mounted) return false;
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _ItemFormDialog(
        existing: existing,
        warehouses: warehouses,
        initialBarcode: initialBarcode,
        currency: currency,
      ),
    );
    return saved == true;
  }

  static Future<bool> openQuickAdjustment(
    BuildContext context, {
    Map<String, dynamic>? initialItem,
  }) async {
    final db = await DbHelper.instance.database;
    await _ensureInventoryTablesDb(db);
    final items = (await DbHelper.instance.getItems())
        .map((e) => _JsonMap.from(e))
        .toList();
    if (!context.mounted) return false;
    if (items.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: AppTheme.dangerRed,
          content: Text('أضف صنفاً واحداً على الأقل قبل تنفيذ تسوية جردية.'),
        ),
      );
      return false;
    }
    final warehouses = await _loadWarehouseNamesDb(db);
    final ws = (await db.query('warehouse_stock'))
        .map((e) => _JsonMap.from(e))
        .toList();
    if (!context.mounted) return false;
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _AdjustmentFormDialog(
        items: items,
        warehouses: warehouses,
        warehouseStocks: ws,
        initialItem: initialItem,
      ),
    );
    return saved == true;
  }

  static Future<bool> openQuickTransfer(
    BuildContext context, {
    Map<String, dynamic>? initialItem,
  }) async {
    final db = await DbHelper.instance.database;
    await _ensureInventoryTablesDb(db);
    final items = (await DbHelper.instance.getItems())
        .map((e) => _JsonMap.from(e))
        .toList();
    final warehouses = await _loadWarehouseNamesDb(db);
    if (!context.mounted) return false;
    if (items.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: AppTheme.dangerRed,
          content: Text('أضف أصنافاً أولاً قبل تنفيذ تحويل مخزني.'),
        ),
      );
      return false;
    }
    if (warehouses.length < 2) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: AppTheme.dangerRed,
          content: Text(
            'أضف مستودعاً ثانياً على الأقل لإتمام التحويل بين المستودعات.',
          ),
        ),
      );
      return false;
    }
    final ws = (await db.query('warehouse_stock'))
        .map((e) => _JsonMap.from(e))
        .toList();
    if (!context.mounted) return false;
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _TransferFormDialog(
        items: items,
        warehouses: warehouses,
        warehouseStocks: ws,
        initialItem: initialItem,
      ),
    );
    return saved == true;
  }

  static Future<int?> openQuickBatchSerials(
    BuildContext context, {
    Map<String, dynamic>? initialItem,
  }) async {
    final db = await DbHelper.instance.database;
    await _ensureInventoryTablesDb(db);
    final items = (await DbHelper.instance.getItems())
        .map((e) => _JsonMap.from(e))
        .toList();
    if (!context.mounted) return null;
    if (items.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: AppTheme.dangerRed,
          content: Text(
            'أضف صنفاً واحداً على الأقل قبل توليد الأرقام التسلسلية.',
          ),
        ),
      );
      return null;
    }
    final warehouses = await _loadWarehouseNamesDb(db);
    final serials = (await db.query('item_serials'))
        .map((e) => _JsonMap.from(e))
        .toList();
    if (!context.mounted) return null;
    return showDialog<int>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _BatchSerialGeneratorDialog(
        items: items,
        warehouses: warehouses,
        initialItem: initialItem,
        existingSerialsCountOf: (it) =>
            serials.where((s) => _serialBelongsToItemOf(s, it)).length,
      ),
    );
  }

  static Future<bool> openQuickSingleSerial(
    BuildContext context, {
    Map<String, dynamic>? initialItem,
  }) async {
    final db = await DbHelper.instance.database;
    await _ensureInventoryTablesDb(db);
    final items = (await DbHelper.instance.getItems())
        .map((e) => _JsonMap.from(e))
        .toList();
    if (!context.mounted) return false;
    if (items.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: AppTheme.dangerRed,
          content: Text('أضف صنفاً واحداً على الأقل أولاً.'),
        ),
      );
      return false;
    }
    final warehouses = await _loadWarehouseNamesDb(db);
    if (!context.mounted) return false;
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _AddSingleSerialDialog(
        items: items,
        warehouses: warehouses,
        initialItem: initialItem,
      ),
    );
    return saved == true;
  }

  static Future<bool> openQuickWarehouseForm(
    BuildContext context, {
    Map<String, dynamic>? existing,
  }) async {
    final db = await DbHelper.instance.database;
    await _ensureInventoryTablesDb(db);
    if (!context.mounted) return false;
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _WarehouseFormDialog(existing: existing),
    );
    return saved == true;
  }

  static Future<void> scanAndHandleBarcode(
    BuildContext context, {
    ValueChanged<String>? onLabelConfigChanged,
  }) async {
    final code = await scanBarcode(context);
    if (!context.mounted || code == null || code.trim().isEmpty) return;
    final cleanCode = code.trim();
    final match = await findItemByCodeOrSerial(cleanCode);
    final currency = await _loadActiveCurrencyDb();
    if (!context.mounted) return;

    if (match == null) {
      final decision = await _showBarcodeNotFoundDialog(context, cleanCode);
      if (!context.mounted || decision == null) return;
      if (decision == 'copy') {
        await Clipboard.setData(ClipboardData(text: cleanCode));
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppTheme.primaryTeal,
            content: Text('تم نسخ الرمز: $cleanCode'),
          ),
        );
      } else if (decision == 'add') {
        await openItemForm(context, initialBarcode: cleanCode);
      }
      return;
    }

    final action = await _showItemQuickActionsModal(
      context,
      item: match.item,
      matchedSerial: match.matchedSerial,
      canLocateInTable: false,
      currency: currency,
    );
    if (!context.mounted || action == null) return;

    switch (action) {
      case 'print':
        await printItemBarcode(
          context,
          match.item,
          onLabelConfigChanged: onLabelConfigChanged,
        );
        break;
      case 'print_serial':
        if (match.matchedSerial != null) {
          await printSerialLabels(
            context,
            [
              {
                'serial_no': match.matchedSerial,
                'item_name': _dlgItemName(match.item),
                'item_barcode': _safeAsciiBarcodeOf(match.item),
                'price': _dlgItemSale(match.item),
              },
            ],
            fileTag: match.matchedSerial!,
            onLabelConfigChanged: onLabelConfigChanged,
          );
        }
        break;
      case 'edit':
        await openItemForm(context, existing: match.item);
        break;
      case 'batch_sn':
        await openQuickBatchSerials(context, initialItem: match.item);
        break;
      case 'single_sn':
        await openQuickSingleSerial(context, initialItem: match.item);
        break;
      case 'adjust':
        await openQuickAdjustment(context, initialItem: match.item);
        break;
      case 'transfer':
        await openQuickTransfer(context, initialItem: match.item);
        break;
      case 'generate_code':
        try {
          final newCode = await _generateBarcodeForSingleItemDb(match.item);
          if (!context.mounted || newCode == null) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: AppTheme.primaryTeal,
              content: Text('تم توليد وحفظ الباركود: $newCode'),
            ),
          );
        } catch (e) {
          if (!context.mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: AppTheme.dangerRed,
              content: Text('تعذر توليد الباركود: $e'),
            ),
          );
        }
        break;
      case 'copy_code':
        final bc = _dlgItemCode(match.item);
        if (bc.isNotEmpty) {
          await Clipboard.setData(ClipboardData(text: bc));
          if (!context.mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: AppTheme.primaryTeal,
              content: Text('تم نسخ الباركود: $bc'),
            ),
          );
        }
        break;
    }
  }

  @override
  State<InventoryScreen> createState() => InventoryScreenState();
}

class InventoryScreenState extends State<InventoryScreen> {
  final _searchCtrl = TextEditingController();
  final _serialSearchCtrl = TextEditingController();

  static pw.Font? _pdfRegularFont;
  static pw.Font? _pdfBoldFont;
  static bool _pdfFontsChecked = false;

  // 0: الأصناف، 1: المستودعات، 2: التسويات، 3: التحويلات، 4: الأرقام التسلسلية
  int _activeTab = 0;
  bool _loading = true;
  bool _initialActionHandled = false;
  String _itemQuery = '';
  String _stockFilter = 'الكل';
  String _serialQuery = '';
  String _serialStatusFilter = 'الكل';
  _LabelPrintConfig _labelConfig = _LabelPrintConfig.defaultConfig;
  _ActiveCurrency _activeCurrency = _ActiveCurrency.defaultYer;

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

  String get labelConfigSummary => _labelConfig.displaySummary;

  @override
  void initState() {
    super.initState();
    _activeTab = widget.initialTab.clamp(0, 4).toInt();
    if (_stockFilters.contains(widget.initialStockFilter)) {
      _stockFilter = widget.initialStockFilter;
    }
    if (_serialStatusFilters.contains(widget.initialSerialStatusFilter)) {
      _serialStatusFilter = widget.initialSerialStatusFilter;
    }
    final q = widget.initialQuery.trim();
    if (q.isNotEmpty) {
      if (_activeTab == 4) {
        _serialQuery = q;
        _serialSearchCtrl.text = q;
      } else {
        _itemQuery = q;
        _searchCtrl.text = q;
      }
    }
    _loadAll();
  }

  @override
  void didUpdateWidget(covariant InventoryScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialTab != widget.initialTab ||
        oldWidget.initialStockFilter != widget.initialStockFilter ||
        oldWidget.initialSerialStatusFilter !=
            widget.initialSerialStatusFilter ||
        oldWidget.initialQuery != widget.initialQuery) {
      setState(() {
        _activeTab = widget.initialTab.clamp(0, 4).toInt();
        if (_stockFilters.contains(widget.initialStockFilter)) {
          _stockFilter = widget.initialStockFilter;
        }
        if (_serialStatusFilters.contains(widget.initialSerialStatusFilter)) {
          _serialStatusFilter = widget.initialSerialStatusFilter;
        }
        if (oldWidget.initialQuery != widget.initialQuery) {
          final q = widget.initialQuery.trim();
          if (_activeTab == 4) {
            _serialQuery = q;
            _serialSearchCtrl.text = q;
          } else {
            _itemQuery = q;
            _searchCtrl.text = q;
          }
        }
      });
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _serialSearchCtrl.dispose();
    super.dispose();
  }

  // ---- واجهات التحكم المباشرة لربط ItemsHubScreen ----
  void selectTab(int tab, {String? stockFilter, String? query}) {
    final safeTab = tab.clamp(0, 4).toInt();
    setState(() {
      _activeTab = safeTab;
      if (stockFilter != null && _stockFilters.contains(stockFilter)) {
        _stockFilter = stockFilter;
      }
      if (query != null) {
        final trimmed = query.trim();
        if (safeTab == 4) {
          _serialQuery = trimmed;
          _serialSearchCtrl.text = trimmed;
        } else {
          _itemQuery = trimmed;
          _searchCtrl.text = trimmed;
        }
      }
    });
  }

  Future<void> reload() => _loadAll();
  Future<void> openAddItem({String? initialBarcode}) =>
      _openItemDialog(initialBarcode: initialBarcode);
  Future<void> openEditItem(_JsonMap item) => _openItemDialog(existing: item);
  Future<void> openBarcodePrintForItem(_JsonMap item) =>
      _promptAndPrintBarcode(item);
  Future<void> openLabelSettings() => _openLabelSettingsDialog();
  Future<void> openBatchSerials({_JsonMap? initialItem}) =>
      _openBatchSerialDialog(initialItem: initialItem);
  Future<void> openSingleSerial({_JsonMap? initialItem}) =>
      _openSingleSerialDialog(initialItem: initialItem);
  Future<void> openWarehouseForm({_JsonMap? existing}) =>
      _openWarehouseDialog(existing: existing);
  Future<void> openAdjustment({_JsonMap? initialItem}) =>
      _openAdjustmentDialog(initialItem: initialItem);
  Future<void> openTransfer({_JsonMap? initialItem}) =>
      _openTransferDialog(initialItem: initialItem);
  Future<void> generateMissingBarcodes() =>
      _generateMissingBarcodesForAllItems();
  Future<void> printInventoryReport() => _printInventoryReportPdf();

  Future<void> openBarcodePrintPicker() async {
    if (_items.isEmpty) {
      _showSnack('لا توجد أصناف مسجلة لطباعة باركودها.', isError: true);
      return;
    }
    final picked = await showModalBottomSheet<_JsonMap>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _InventoryItemPickerSheet(
        title: 'اختر صنفاً لطباعة الباركود',
        items: _items,
        initialLabelSummary: _labelConfig.displaySummary,
        getLabelSummary: () async => _labelConfig.displaySummary,
        currency: _activeCurrency,
        onOpenLabelSettings: _openLabelSettingsDialog,
      ),
    );
    if (picked == null || !mounted) return;
    await _promptAndPrintBarcode(picked);
  }

  Future<void> scanAndHandleBarcode() async {
    final code = await BarcodeScannerSheet.scan(context);
    if (!mounted || code == null || code.trim().isEmpty) return;
    final cleanCode = code.trim();
    final match = await InventoryScreen.findItemByCodeOrSerial(cleanCode);
    if (!mounted) return;

    if (match == null) {
      final decision = await _showBarcodeNotFoundDialog(context, cleanCode);
      if (!mounted || decision == null) return;
      if (decision == 'copy') {
        await Clipboard.setData(ClipboardData(text: cleanCode));
        _showSnack('تم نسخ الرمز: $cleanCode');
      } else if (decision == 'add') {
        await _openItemDialog(initialBarcode: cleanCode);
      }
      return;
    }

    final action = await _showItemQuickActionsModal(
      context,
      item: match.item,
      matchedSerial: match.matchedSerial,
      canLocateInTable: true,
      currency: _activeCurrency,
    );
    if (!mounted || action == null) return;

    switch (action) {
      case 'print':
        await _promptAndPrintBarcode(match.item);
        break;
      case 'print_serial':
        if (match.matchedSerial != null) {
          await _promptAndPrintSerials(
            [
              {
                'serial_no': match.matchedSerial,
                'item_name': _itemName(match.item),
                'item_barcode': _safeAsciiBarcode(match.item),
                'price': _itemSalePrice(match.item),
              },
            ],
            fileTag: match.matchedSerial!,
          );
        }
        break;
      case 'edit':
        await _openItemDialog(existing: match.item);
        break;
      case 'batch_sn':
        await _openBatchSerialDialog(initialItem: match.item);
        break;
      case 'single_sn':
        await _openSingleSerialDialog(initialItem: match.item);
        break;
      case 'adjust':
        await _openAdjustmentDialog(initialItem: match.item);
        break;
      case 'transfer':
        await _openTransferDialog(initialItem: match.item);
        break;
      case 'generate_code':
        await _generateBarcodeForSingleItem(match.item);
        break;
      case 'copy_code':
        final bc = _itemCode(match.item);
        if (bc.isNotEmpty) {
          await Clipboard.setData(ClipboardData(text: bc));
          _showSnack('تم نسخ الباركود: $bc');
        }
        break;
      case 'locate':
        if (match.matchedSerial != null) {
          selectTab(4, query: match.matchedSerial);
        } else {
          selectTab(0, stockFilter: 'الكل', query: cleanCode);
        }
        break;
    }
  }

  void _runInitialActionIfNeeded() {
    if (_initialActionHandled ||
        widget.initialAction == InventoryInitialAction.none) {
      return;
    }
    _initialActionHandled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      switch (widget.initialAction) {
        case InventoryInitialAction.none:
          break;
        case InventoryInitialAction.addItem:
          openAddItem(initialBarcode: widget.initialBarcodeForNewItem);
          break;
        case InventoryInitialAction.scanBarcode:
          scanAndHandleBarcode();
          break;
        case InventoryInitialAction.printBarcode:
          openBarcodePrintPicker();
          break;
        case InventoryInitialAction.labelSettings:
          openLabelSettings();
          break;
        case InventoryInitialAction.generateMissingBarcodes:
          generateMissingBarcodes();
          break;
        case InventoryInitialAction.batchSerials:
          openBatchSerials();
          break;
        case InventoryInitialAction.singleSerial:
          openSingleSerial();
          break;
        case InventoryInitialAction.addWarehouse:
          openWarehouseForm();
          break;
        case InventoryInitialAction.adjustment:
          openAdjustment();
          break;
        case InventoryInitialAction.transfer:
          openTransfer();
          break;
        case InventoryInitialAction.printReport:
          printInventoryReport();
          break;
      }
    });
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
    if (hasArabicFont && _arabicCharRegex.hasMatch(text)) {
      return pw.TextDirection.rtl;
    }
    return pw.TextDirection.ltr;
  }

  static pw.Barcode _selectPdfBarcode(String data) {
    if (_isValidEan13(data)) return pw.Barcode.ean13();
    return pw.Barcode.code128();
  }

  static String _pdfSafeTextStatic(String raw, String fallback) {
    final cleaned = raw.replaceAll(RegExp(r'[^\x20-\x7E]'), '').trim();
    return cleaned.isEmpty ? fallback : cleaned;
  }

  _JsonMap _toMap(dynamic raw) {
    if (raw is Map) {
      return _JsonMap.from(raw);
    }
    return {};
  }

  double _toDouble(dynamic value) => _parseAnyDouble(value);
  String _formatQty(double qty) => _formatQtyValue(qty);

  String _fmtMoney(
    double amount, {
    bool forPdf = false,
    bool hasArabicFont = true,
    bool asciiOnly = false,
  }) {
    return _activeCurrency.format(
      amount,
      forPdf: forPdf,
      hasArabicFont: hasArabicFont,
      asciiOnly: asciiOnly,
    );
  }

  String _itemName(_JsonMap item) => _dlgItemName(item);
  String _itemCode(_JsonMap item) => _dlgItemCode(item);
  String _itemSerial(_JsonMap item) => _dlgItemSerial(item);
  String _itemCategory(_JsonMap item) => _dlgItemCategory(item);
  String _itemUnit(_JsonMap item) => _dlgItemUnit(item);
  String _itemWarehouse(_JsonMap item) => _dlgItemWarehouse(item);
  double _itemCost(_JsonMap item) => _dlgItemCost(item);
  double _itemSalePrice(_JsonMap item) => _dlgItemSale(item);
  double _itemQty(_JsonMap item) => _dlgItemQty(item);
  double _itemMinQty(_JsonMap item) => _dlgItemMinQty(item);
  String _safeAsciiBarcode(_JsonMap item) => _safeAsciiBarcodeOf(item);
  String _pdfSafeText(String raw, String fallback) =>
      _pdfSafeTextStatic(raw, fallback);
  bool _serialBelongsToItem(_JsonMap serialRow, _JsonMap item) =>
      _serialBelongsToItemOf(serialRow, item);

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

  Future<void> _ensureInventoryTables(DatabaseExecutor db) =>
      _ensureInventoryTablesDb(db);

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
      final savedLabelConfig = await _loadLabelPrintConfigDb(db);
      final activeCurrency = await _loadActiveCurrencyDb();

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
        _labelConfig = savedLabelConfig;
        _activeCurrency = activeCurrency;
        _loading = false;
      });
      widget.onLabelConfigChanged?.call(savedLabelConfig.displaySummary);
      _runInitialActionIfNeeded();
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      _showSnack('تعذر تحميل بيانات المخازن: $e', isError: true);
    }
  }

  Future<void> _applyLabelConfig(
    _LabelPrintConfig config, {
    required bool saveAsDefault,
  }) async {
    if (mounted) {
      setState(() => _labelConfig = config);
    } else {
      _labelConfig = config;
    }
    widget.onLabelConfigChanged?.call(config.displaySummary);
    if (!saveAsDefault) return;
    try {
      final db = await DbHelper.instance.database;
      await _saveLabelPrintConfigDb(db, config);
    } catch (_) {
      // تجاهل أي خطأ عابر في الحفظ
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
// ===== نهاية المرحلة 2 من 6 =====
    // ---- التنبيهات والحوارات المساعدة ----
  void _showSnack(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: isError ? AppTheme.dangerRed : AppTheme.primaryTeal,
        content: Text(message),
      ),
    );
  }

  Future<bool> _confirmAction({
    required String title,
    required String message,
    String confirmLabel = 'تأكيد',
    bool isDanger = true,
  }) async {
    if (!mounted) return false;
    final res = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title, textAlign: TextAlign.right),
        content: Text(message, textAlign: TextAlign.right),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('إلغاء'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor:
                  isDanger ? AppTheme.dangerRed : AppTheme.primaryTeal,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(confirmLabel),
          ),
        ],
      ),
    );
    return res == true;
  }

  Future<void> _copyToClipboard(String text, {String label = 'الرمز'}) async {
    final clean = text.trim();
    if (clean.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: clean));
    _showSnack('تم نسخ $label: $clean');
  }

  // ---- عمليات الأصناف والباركود ----
  Future<void> _openItemDialog({
    _JsonMap? existing,
    String? initialBarcode,
  }) async {
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _ItemFormDialog(
        existing: existing,
        warehouses: _warehouseNames,
        initialBarcode: initialBarcode,
        currency: _activeCurrency,
      ),
    );
    if (saved == true && mounted) {
      await _loadAll();
    }
  }

  Future<void> _deleteItem(_JsonMap item) async {
    final name = _itemName(item);
    final ok = await _confirmAction(
      title: 'حذف الصنف',
      message:
          'سيتم حذف الصنف "$name" وأرصدته المخزنية وأرقامه التسلسلية المرتبطة نهائياً. هل تريد المتابعة؟',
      confirmLabel: 'حذف نهائي',
    );
    if (!ok || !mounted) return;

    try {
      final db = await DbHelper.instance.database;
      await db.transaction((txn) async {
        final cols = await _readTableColumns(txn, 'items');
        final nameCol = _pickColumn(cols, ['name', 'item_name']);
        final codeCol = _pickColumn(cols, ['barcode', 'code', 'sku']);
        final whereEntry = _resolveItemWhereKey(
          cols,
          item,
          nameCol: nameCol,
          codeCol: codeCol,
        );
        if (whereEntry == null) {
          throw StateError('تعذر تحديد مفتاح الصنف للحذف.');
        }

        await txn.delete(
          'items',
          where: '${whereEntry.key} = ?',
          whereArgs: [whereEntry.value],
        );

        final itemId = cols.contains('id') ? item['id'] : null;
        final barcode = _itemCode(item);
        if (itemId != null) {
          await txn.delete(
            'warehouse_stock',
            where: 'item_id = ?',
            whereArgs: [itemId],
          );
          await txn.delete(
            'item_serials',
            where: 'item_id = ?',
            whereArgs: [itemId],
          );
        } else if (barcode.isNotEmpty) {
          await txn.delete(
            'warehouse_stock',
            where: 'LOWER(item_barcode) = LOWER(?)',
            whereArgs: [barcode],
          );
          await txn.delete(
            'item_serials',
            where: 'LOWER(item_barcode) = LOWER(?)',
            whereArgs: [barcode],
          );
        } else {
          await txn.delete(
            'warehouse_stock',
            where: 'LOWER(item_name) = LOWER(?)',
            whereArgs: [name],
          );
          await txn.delete(
            'item_serials',
            where: 'LOWER(item_name) = LOWER(?)',
            whereArgs: [name],
          );
        }
      });
      await _loadAll();
      _showSnack('تم حذف الصنف "$name".');
    } catch (e) {
      _showSnack('تعذر حذف الصنف: $e', isError: true);
    }
  }

  Future<void> _generateBarcodeForSingleItem(
    _JsonMap item, {
    bool ean13 = false,
  }) async {
    try {
      final newCode = await _generateBarcodeForSingleItemDb(
        item,
        ean13: ean13,
      );
      if (newCode == null) {
        _showSnack('لم يتم تحديث الباركود لأي صنف.', isError: true);
        return;
      }
      await _loadAll();
      _showSnack('تم توليد وحفظ الباركود: $newCode');
    } catch (e) {
      _showSnack('تعذر توليد الباركود: $e', isError: true);
    }
  }

  Future<void> _generateMissingBarcodesForAllItems() async {
    final missing = _items.where((it) => _itemCode(it).isEmpty).toList();
    if (missing.isEmpty) {
      _showSnack('جميع الأصناف المسجلة لديها باركود بالفعل.');
      return;
    }

    final formatChoice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text(
          'توليد باركود للأصناف الناقصة',
          textAlign: TextAlign.right,
        ),
        content: Text(
          'يوجد ${missing.length} صنف بدون باركود. اختر صيغة التوليد التلقائي:',
          textAlign: TextAlign.right,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(null),
            child: const Text('إلغاء'),
          ),
          OutlinedButton(
            onPressed: () => Navigator.of(ctx).pop('ean13'),
            child: const Text('EAN-13 (أرقام)'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryTeal,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop('onx'),
            child: const Text('تسلسلي (ONX)'),
          ),
        ],
      ),
    );
    if (formatChoice == null || !mounted) return;

    final useEan13 = formatChoice == 'ean13';
    int updatedCount = 0;

    try {
      final db = await DbHelper.instance.database;
      await db.transaction((txn) async {
        final cols = await _readTableColumns(txn, 'items');
        final codeCol = _pickColumn(cols, ['barcode', 'code', 'sku']);
        final nameCol = _pickColumn(cols, ['name', 'item_name']);
        if (codeCol.isEmpty) {
          throw StateError('عمود الباركود غير موجود في جدول الأصناف.');
        }

        for (final item in missing) {
          final whereEntry = _resolveItemWhereKey(
            cols,
            item,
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
            updatedCount++;
            final itemId = cols.contains('id') ? item['id'] : null;
            if (itemId != null) {
              await txn.update(
                'warehouse_stock',
                {'item_barcode': newCode},
                where: 'item_id = ?',
                whereArgs: [itemId],
              );
              await txn.update(
                'item_serials',
                {'item_barcode': newCode},
                where: 'item_id = ?',
                whereArgs: [itemId],
              );
            } else {
              await txn.update(
                'warehouse_stock',
                {'item_barcode': newCode},
                where: 'LOWER(item_name) = LOWER(?)',
                whereArgs: [_itemName(item)],
              );
              await txn.update(
                'item_serials',
                {'item_barcode': newCode},
                where: 'LOWER(item_name) = LOWER(?)',
                whereArgs: [_itemName(item)],
              );
            }
          }
        }
      });

      await _loadAll();
      _showSnack(
        'تم توليد وحفظ باركود لـ $updatedCount من أصل ${missing.length} صنف.',
      );
    } catch (e) {
      _showSnack('تعذر إتمام توليد الباركودات: $e', isError: true);
    }
  }

  // ---- عمليات المستودعات ----
  Map<String, double> _computeWarehouseSummary(String warehouseName) {
    int itemsCount = 0;
    double unitsQty = 0.0;
    double totalValue = 0.0;

    for (final it in _items) {
      final qty = _availableInWarehouse(_warehouseStocks, it, warehouseName);
      if (qty > 0) {
        itemsCount++;
        unitsQty += qty;
        final cost = _itemCost(it);
        final unitPrice = cost > 0 ? cost : _itemSalePrice(it);
        totalValue += qty * unitPrice;
      }
    }

    return {
      'itemsCount': itemsCount.toDouble(),
      'unitsQty': unitsQty,
      'value': totalValue,
    };
  }

  Future<void> _openWarehouseDialog({_JsonMap? existing}) async {
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _WarehouseFormDialog(existing: existing),
    );
    if (saved == true && mounted) {
      await _loadAll();
    }
  }

  Future<void> _deleteWarehouse(_JsonMap wh) async {
    final name = '${wh['name'] ?? ''}'.trim();
    if (name.isEmpty) return;

    if (_warehouses.length <= 1) {
      _showSnack(
        'لا يمكن حذف المستودع الوحيد في النظام.',
        isError: true,
      );
      return;
    }

    if (name == 'المستودع الرئيسي') {
      _showSnack(
        'لا يمكن حذف المستودع الرئيسي الافتراضي.',
        isError: true,
      );
      return;
    }

    final summary = _computeWarehouseSummary(name);
    if ((summary['unitsQty'] ?? 0) > 0) {
      _showSnack(
        'المستودع "$name" يحتوي على أرصدة (${_formatQty(summary['unitsQty']!)} وحدة). انقل الرصيد أو صفّره قبل الحذف.',
        isError: true,
      );
      return;
    }

    final ok = await _confirmAction(
      title: 'حذف المستودع',
      message: 'هل تريد حذف المستودع "$name"؟',
      confirmLabel: 'حذف',
    );
    if (!ok || !mounted) return;

    try {
      final db = await DbHelper.instance.database;
      await db.transaction((txn) async {
        await txn.delete(
          'warehouses',
          where: 'id = ?',
          whereArgs: [wh['id']],
        );
        await txn.delete(
          'warehouse_stock',
          where: 'warehouse_name = ? AND qty <= 0',
          whereArgs: [name],
        );
      });
      await _loadAll();
      _showSnack('تم حذف المستودع "$name".');
    } catch (e) {
      _showSnack('تعذر حذف المستودع: $e', isError: true);
    }
  }

  // ---- عمليات التسويات والتحويلات ----
  Future<void> _openAdjustmentDialog({_JsonMap? initialItem}) async {
    if (_items.isEmpty) {
      _showSnack(
        'أضف صنفاً واحداً على الأقل قبل تنفيذ تسوية جردية.',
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
        initialItem: initialItem,
      ),
    );
    if (saved == true && mounted) {
      await _loadAll();
    }
  }

  Future<void> _openTransferDialog({_JsonMap? initialItem}) async {
    if (_items.isEmpty) {
      _showSnack('أضف أصنافاً أولاً قبل تنفيذ تحويل مخزني.', isError: true);
      return;
    }
    if (_warehouseNames.length < 2) {
      _showSnack(
        'أضف مستودعاً ثانياً على الأقل لإتمام التحويل بين المستودعات.',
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
        initialItem: initialItem,
      ),
    );
    if (saved == true && mounted) {
      await _loadAll();
    }
  }

  // ---- عمليات الأرقام التسلسلية ----
  Future<void> _openBatchSerialDialog({_JsonMap? initialItem}) async {
    if (_items.isEmpty) {
      _showSnack(
        'أضف صنفاً واحداً على الأقل قبل توليد الأرقام التسلسلية.',
        isError: true,
      );
      return;
    }
    final created = await showDialog<int>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _BatchSerialGeneratorDialog(
        items: _items,
        warehouses: _warehouseNames,
        initialItem: initialItem,
        existingSerialsCountOf: (it) => _serialsForItem(it).length,
      ),
    );
    if (created != null && created > 0 && mounted) {
      await _loadAll();
      _showSnack('تم توليد وحفظ $created رقم تسلسلي بنجاح.');
    }
  }

  Future<void> _openSingleSerialDialog({_JsonMap? initialItem}) async {
    if (_items.isEmpty) {
      _showSnack('أضف صنفاً واحداً على الأقل أولاً.', isError: true);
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
    if (saved == true && mounted) {
      await _loadAll();
    }
  }

  Future<void> _updateSerialStatus(
    _JsonMap serialRow,
    String newStatus,
  ) async {
    try {
      final db = await DbHelper.instance.database;
      final id = serialRow['id'];
      if (id != null) {
        await db.update(
          'item_serials',
          {'status': newStatus},
          where: 'id = ?',
          whereArgs: [id],
        );
      } else {
        await db.update(
          'item_serials',
          {'status': newStatus},
          where: 'serial_no = ?',
          whereArgs: ['${serialRow['serial_no'] ?? ''}'],
        );
      }
      await _loadAll();
      _showSnack('تم تحديث حالة السيريال إلى "$newStatus".');
    } catch (e) {
      _showSnack('تعذر تحديث حالة السيريال: $e', isError: true);
    }
  }

  Future<void> _deleteSerial(_JsonMap serialRow) async {
    final sn = '${serialRow['serial_no'] ?? ''}'.trim();
    final ok = await _confirmAction(
      title: 'حذف الرقم التسلسلي',
      message: 'هل تريد حذف السيريال "$sn"؟',
      confirmLabel: 'حذف',
    );
    if (!ok || !mounted) return;

    try {
      final db = await DbHelper.instance.database;
      final id = serialRow['id'];
      if (id != null) {
        await db.delete('item_serials', where: 'id = ?', whereArgs: [id]);
      } else {
        await db.delete(
          'item_serials',
          where: 'serial_no = ?',
          whereArgs: [sn],
        );
      }
      await _loadAll();
      _showSnack('تم حذف السيريال "$sn".');
    } catch (e) {
      _showSnack('تعذر حذف السيريال: $e', isError: true);
    }
  }

  // ---- إعدادات وطباعة ملصقات الباركود والسيريال ----
  Future<void> _openLabelSettingsDialog() async {
    final req = await showDialog<_SerialPrintRequest>(
      context: context,
      builder: (ctx) => _SerialLabelPrintDialog(
        title: 'إعداد مقاس ملصق الباركود',
        confirmLabel: 'حفظ المقاس',
        labelCount: 0,
        initialConfig: _labelConfig,
        defaultSaveAsDefault: true,
        currency: _activeCurrency,
      ),
    );
    if (req == null || !mounted) return;
    await _applyLabelConfig(req.config, saveAsDefault: true);
    _showSnack('تم حفظ مقاس الملصق الافتراضي: ${req.config.displaySummary}');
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
        initialConfig: _labelConfig,
        currency: _activeCurrency,
      ),
    );
    if (req == null || !mounted) return;

    await _applyLabelConfig(req.config, saveAsDefault: req.saveAsDefault);

    try {
      if (req.printSerials && req.serials.isNotEmpty) {
        await _printSerialLabelsPdfCore(
          req.serials
              .map((sn) => <String, dynamic>{
                    'serial_no': sn,
                    'item_name': _itemName(item),
                    'item_barcode': _safeAsciiBarcode(item),
                    'price': _itemSalePrice(item),
                  })
              .toList(),
          fileTag: _safeAsciiBarcode(item),
          config: req.config,
          currency: _activeCurrency,
        );
      } else {
        await _printBarcodeLabelsPdfCore(
          item,
          req.count,
          includeItemSerial: req.includeItemSerial,
          config: req.config,
          currency: _activeCurrency,
        );
      }
    } catch (e) {
      _showSnack('تعذر طباعة ملصقات الباركود: $e', isError: true);
    }
  }

  Future<void> _promptAndPrintSerials(
    List<_JsonMap> serialEntries, {
    String fileTag = 'serials',
  }) async {
    final validEntries = serialEntries.where((e) {
      final sn = '${e['serial_no'] ?? ''}'.trim();
      return sn.isNotEmpty && _code128TextRegex.hasMatch(sn);
    }).take(200).toList();

    if (validEntries.isEmpty) {
      _showSnack(
        'لا توجد أرقام تسلسلية صالحة للطباعة (ASCII).',
        isError: true,
      );
      return;
    }

    final req = await showDialog<_SerialPrintRequest>(
      context: context,
      builder: (ctx) => _SerialLabelPrintDialog(
        title: 'طباعة ملصقات الأرقام التسلسلية',
        confirmLabel: 'طباعة',
        labelCount: validEntries.length,
        initialConfig: _labelConfig,
        currency: _activeCurrency,
      ),
    );
    if (req == null || !mounted) return;

    await _applyLabelConfig(req.config, saveAsDefault: req.saveAsDefault);

    try {
      await _printSerialLabelsPdfCore(
        validEntries,
        fileTag: fileTag,
        config: req.config,
        currency: _activeCurrency,
      );
    } catch (e) {
      _showSnack('تعذر طباعة ملصقات الأرقام التسلسلية: $e', isError: true);
    }
  }

  // ---- محرّك توليد PDF للملصقات وتقرير الجرد ----
  static Future<void> _printBarcodeLabelsPdfCore(
    _JsonMap item,
    int count, {
    required bool includeItemSerial,
    required _LabelPrintConfig config,
    required _ActiveCurrency currency,
  }) async {
    final safeCount = count.clamp(1, 200).toInt();
    final safeBarcode = _safeAsciiBarcodeOf(item);
    final rawSerial = includeItemSerial ? _dlgItemSerial(item) : '';
    final labelItem = _LabelPrintItem(
      itemName: _dlgItemName(item),
      barcodeData: safeBarcode,
      sku: _dlgItemCode(item),
      price: _dlgItemSale(item),
      serialLine: rawSerial,
      isSerialLabel: false,
    );
    final items = List<_LabelPrintItem>.filled(safeCount, labelItem);
    await _printLabelItemsPdfCore(
      items,
      docTitle: 'Barcode Labels - $safeBarcode',
      fileName: 'barcode_${_pdfSafeTextStatic(safeBarcode, 'item')}.pdf',
      config: config,
      currency: currency,
    );
  }

  static Future<void> _printSerialLabelsPdfCore(
    List<_JsonMap> serialEntries, {
    required String fileTag,
    required _LabelPrintConfig config,
    required _ActiveCurrency currency,
  }) async {
    final List<_LabelPrintItem> items = [];
    for (final entry in serialEntries.take(200)) {
      final sn = '${entry['serial_no'] ?? ''}'.trim();
      if (sn.isEmpty || !_code128TextRegex.hasMatch(sn)) continue;
      items.add(
        _LabelPrintItem(
          itemName: '${entry['item_name'] ?? 'صنف'}'.trim(),
          barcodeData: sn,
          sku: '${entry['item_barcode'] ?? ''}'.trim(),
          price: _parseAnyDouble(entry['price']),
          serialLine: sn,
          isSerialLabel: true,
        ),
      );
    }
    if (items.isEmpty) {
      throw StateError('لا توجد ملصقات صالحة للطباعة.');
    }
    final safeTag = _pdfSafeTextStatic(fileTag, 'serials');
    await _printLabelItemsPdfCore(
      items,
      docTitle: 'Serial Labels - $safeTag',
      fileName: 'serials_$safeTag.pdf',
      config: config,
      currency: currency,
    );
  }

  static pw.Widget _buildSinglePdfLabelWidget(
    _LabelPrintItem entry, {
    required _LabelPrintConfig config,
    required _ActiveCurrency currency,
    required bool hasArabicFont,
    required double cellWidthPt,
    required double cellHeightPt,
    bool showBorder = false,
  }) {
    final isCompact = config.isA4Grid
        ? (cellHeightPt <= 30.0 * PdfPageFormat.mm)
        : config.isCompact;
    final safeBarcode = _code128TextRegex.hasMatch(entry.barcodeData)
        ? entry.barcodeData
        : _pdfSafeTextStatic(entry.barcodeData, 'ITEM');
    final barcodeType = _selectPdfBarcode(safeBarcode);

    final displayItemName = hasArabicFont
        ? entry.itemName
        : _pdfSafeTextStatic(entry.itemName, 'ITEM');
    final headerText = hasArabicFont ? 'أونكس نبراس' : 'ONYX NEBRAS';

    final priceText = currency.format(
      entry.price,
      forPdf: true,
      hasArabicFont: hasArabicFont,
    );

    final metaParts = <String>[];
    if (config.includeSku && entry.sku.isNotEmpty) {
      final safeSku = _pdfSafeTextStatic(entry.sku, '');
      if (safeSku.isNotEmpty) {
        metaParts.add('SKU: $safeSku');
      }
    }
    if (entry.serialLine.isNotEmpty && !entry.isSerialLabel) {
      final safeSn = _pdfSafeTextStatic(entry.serialLine, '');
      if (safeSn.isNotEmpty) {
        metaParts.add('SN: $safeSn');
      }
    }

    final padH = isCompact ? 1.8 * PdfPageFormat.mm : 2.4 * PdfPageFormat.mm;
    final padV = isCompact ? 1.0 * PdfPageFormat.mm : 1.6 * PdfPageFormat.mm;
    final headerSize = isCompact ? 5.2 : 6.2;
    final nameSize = isCompact ? 6.2 : 7.6;
    final codeSize = isCompact ? 6.0 : 7.0;
    final metaSize = isCompact ? 4.8 : 5.8;
    final priceSize = isCompact ? 6.4 : 7.8;

    final barcodeHeightFactor = isCompact
        ? (config.includeHeader || config.includePrice ? 0.36 : 0.48)
        : 0.40;
    final barcodeHeightPt =
        (cellHeightPt * barcodeHeightFactor).clamp(16.0, 62.0).toDouble();

    return pw.Container(
      width: cellWidthPt,
      height: cellHeightPt,
      padding: pw.EdgeInsets.symmetric(horizontal: padH, vertical: padV),
      decoration: showBorder
          ? pw.BoxDecoration(
              border: pw.Border.all(color: PdfColors.grey400, width: 0.5),
              borderRadius: pw.BorderRadius.circular(2),
            )
          : null,
      child: pw.Column(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        crossAxisAlignment: pw.CrossAxisAlignment.center,
        children: [
          if (config.includeHeader)
            pw.FittedBox(
              fit: pw.BoxFit.scaleDown,
              child: pw.Text(
                headerText,
                textDirection: _textDir(
                  headerText,
                  hasArabicFont: hasArabicFont,
                ),
                style: pw.TextStyle(
                  fontSize: headerSize,
                  fontWeight: pw.FontWeight.bold,
                  color: PdfColors.grey800,
                ),
              ),
            ),
          pw.SizedBox(
            width: cellWidthPt - (padH * 2),
            child: pw.FittedBox(
              fit: pw.BoxFit.scaleDown,
              child: pw.Text(
                displayItemName,
                maxLines: 1,
                textAlign: pw.TextAlign.center,
                textDirection: _textDir(
                  displayItemName,
                  hasArabicFont: hasArabicFont,
                ),
                style: pw.TextStyle(
                  fontSize: nameSize,
                  fontWeight: pw.FontWeight.bold,
                  color: PdfColors.black,
                ),
              ),
            ),
          ),
          pw.SizedBox(
            height: barcodeHeightPt,
            width: (cellWidthPt - (padH * 2.2)).clamp(40.0, 260.0).toDouble(),
            child: pw.BarcodeWidget(
              barcode: barcodeType,
              data: safeBarcode,
              drawText: false,
              color: PdfColors.black,
            ),
          ),
          pw.FittedBox(
            fit: pw.BoxFit.scaleDown,
            child: pw.Text(
              entry.isSerialLabel ? 'SN: $safeBarcode' : safeBarcode,
              textDirection: pw.TextDirection.ltr,
              style: pw.TextStyle(
                fontSize: codeSize,
                fontWeight: pw.FontWeight.bold,
                color: PdfColors.black,
                letterSpacing: 0.4,
              ),
            ),
          ),
          if (metaParts.isNotEmpty || config.includePrice)
            pw.SizedBox(
              width: cellWidthPt - (padH * 2),
              child: pw.Row(
                mainAxisAlignment: metaParts.isNotEmpty && config.includePrice
                    ? pw.MainAxisAlignment.spaceBetween
                    : pw.MainAxisAlignment.center,
                children: [
                  if (metaParts.isNotEmpty)
                    pw.Flexible(
                      child: pw.FittedBox(
                        fit: pw.BoxFit.scaleDown,
                        alignment: pw.Alignment.centerLeft,
                        child: pw.Text(
                          metaParts.join(' | '),
                          textDirection: pw.TextDirection.ltr,
                          style: pw.TextStyle(
                            fontSize: metaSize,
                            color: PdfColors.grey800,
                          ),
                        ),
                      ),
                    ),
                  if (metaParts.isNotEmpty && config.includePrice)
                    pw.SizedBox(width: 3),
                  if (config.includePrice)
                    pw.FittedBox(
                      fit: pw.BoxFit.scaleDown,
                      child: pw.Text(
                        priceText,
                        textDirection: _textDir(
                          priceText,
                          hasArabicFont: hasArabicFont,
                        ),
                        style: pw.TextStyle(
                          fontSize: priceSize,
                          fontWeight: pw.FontWeight.bold,
                          color: PdfColors.black,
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

  static Future<void> _printLabelItemsPdfCore(
    List<_LabelPrintItem> labelItems, {
    required String docTitle,
    required String fileName,
    required _LabelPrintConfig config,
    required _ActiveCurrency currency,
  }) async {
    await _loadPdfFontsIfAvailable();
    final hasArabicFont = _pdfRegularFont != null;
    final theme = hasArabicFont
        ? pw.ThemeData.withFont(
            base: _pdfRegularFont!,
            bold: _pdfBoldFont ?? _pdfRegularFont!,
          )
        : pw.ThemeData.base();

    final doc = pw.Document(
      title: docTitle,
      theme: theme,
    );

    if (config.isA4Grid) {
      final cols = config.a4Columns.clamp(2, 5).toInt();
      final rows = config.a4Rows.clamp(4, 12).toInt();
      final perPage = cols * rows;
      const pageMarginMm = 6.0;
      const gapMm = 2.0;

      final printableW = (210.0 - pageMarginMm * 2 - gapMm * (cols - 1)) / cols;
      final printableH = (297.0 - pageMarginMm * 2 - gapMm * (rows - 1)) / rows;
      final cellWPt = printableW * PdfPageFormat.mm;
      final cellHPt = printableH * PdfPageFormat.mm;

      for (int start = 0; start < labelItems.length; start += perPage) {
        final end = (start + perPage > labelItems.length)
            ? labelItems.length
            : start + perPage;
        final pageChunk = labelItems.sublist(start, end);

        doc.addPage(
          pw.Page(
            pageFormat: PdfPageFormat.a4,
            margin: const pw.EdgeInsets.all(pageMarginMm * PdfPageFormat.mm),
            build: (ctx) {
              final rowWidgets = <pw.Widget>[];
              for (int r = 0; r < rows; r++) {
                final cellWidgets = <pw.Widget>[];
                for (int c = 0; c < cols; c++) {
                  final idx = r * cols + c;
                  if (idx < pageChunk.length) {
                    cellWidgets.add(
                      _buildSinglePdfLabelWidget(
                        pageChunk[idx],
                        config: config,
                        currency: currency,
                        hasArabicFont: hasArabicFont,
                        cellWidthPt: cellWPt,
                        cellHeightPt: cellHPt,
                        showBorder: true,
                      ),
                    );
                  } else {
                    cellWidgets.add(
                      pw.SizedBox(width: cellWPt, height: cellHPt),
                    );
                  }
                  if (c < cols - 1) {
                    cellWidgets.add(
                      pw.SizedBox(width: gapMm * PdfPageFormat.mm),
                    );
                  }
                }
                rowWidgets.add(pw.Row(children: cellWidgets));
                if (r < rows - 1) {
                  rowWidgets.add(
                    pw.SizedBox(height: gapMm * PdfPageFormat.mm),
                  );
                }
              }
              return pw.Column(children: rowWidgets);
            },
          ),
        );
      }
    } else {
      final pageFmt = config.pageFormat;
      final cellWPt = config.widthMm * PdfPageFormat.mm;
      final cellHPt = config.heightMm * PdfPageFormat.mm;

      for (final entry in labelItems) {
        doc.addPage(
          pw.Page(
            pageFormat: pageFmt,
            margin: pw.EdgeInsets.zero,
            build: (ctx) => _buildSinglePdfLabelWidget(
              entry,
              config: config,
              currency: currency,
              hasArabicFont: hasArabicFont,
              cellWidthPt: cellWPt,
              cellHeightPt: cellHPt,
              showBorder: false,
            ),
          ),
        );
      }
    }

    await Printing.layoutPdf(
      name: fileName,
      format: config.pageFormat,
      onLayout: (PdfPageFormat format) async => doc.save(),
    );
  }

  Future<void> _printInventoryReportPdf() async {
    final rowsToPrint = _filteredItems;
    if (rowsToPrint.isEmpty) {
      _showSnack('لا توجد أصناف مطابقة لطباعة التقرير.', isError: true);
      return;
    }

    try {
      await _loadPdfFontsIfAvailable();
      final hasArabicFont = _pdfRegularFont != null;
      final theme = hasArabicFont
          ? pw.ThemeData.withFont(
              base: _pdfRegularFont!,
              bold: _pdfBoldFont ?? _pdfRegularFont!,
            )
          : pw.ThemeData.base();

      final doc = pw.Document(
        title: 'Inventory Valuation Report',
        theme: theme,
      );

      final reportTitle = hasArabicFont
          ? 'تقرير جرد وتقييم المخزون - أونكس نبراس'
          : 'Inventory Valuation Report - ONYX NEBRAS';
      final currencyLabel = hasArabicFont
          ? 'العملة: ${_activeCurrency.name} (${_activeCurrency.displaySymbol})'
          : 'Currency: ${_activeCurrency.code}';
      final filterInfo = _stockFilter == 'الكل' && _itemQuery.trim().isEmpty
          ? (hasArabicFont ? 'النطاق: جميع الأصناف' : 'Scope: All items')
          : (hasArabicFont
              ? 'تصفية نشطة: $_stockFilter${_itemQuery.trim().isNotEmpty ? ' | بحث: ${_itemQuery.trim()}' : ''}'
              : 'Filter: ${_pdfSafeText(_itemQuery.trim(), 'Active')}');

      final totalUnits = rowsToPrint.fold<double>(
        0.0,
        (acc, it) => acc + _itemQty(it),
      );
      final totalCostVal = rowsToPrint.fold<double>(
        0.0,
        (acc, it) {
          final c = _itemCost(it);
          return acc + _itemQty(it) * (c > 0 ? c : _itemSalePrice(it));
        },
      );
      final lowCount = rowsToPrint.where((it) => _itemQty(it) <= _itemMinQty(it)).length;

      String money(double v) => _fmtMoney(
            v,
            forPdf: true,
            hasArabicFont: hasArabicFont,
          );

      pw.Widget kpiCell(String label, String value, PdfColor accent) {
        return pw.Expanded(
          child: pw.Container(
            padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            decoration: pw.BoxDecoration(
              color: PdfColors.grey100,
              borderRadius: pw.BorderRadius.circular(4),
              border: pw.Border.all(color: accent, width: 0.8),
            ),
            child: pw.Column(
              crossAxisAlignment: hasArabicFont
                  ? pw.CrossAxisAlignment.end
                  : pw.CrossAxisAlignment.start,
              children: [
                pw.Text(
                  label,
                  textDirection: _textDir(label, hasArabicFont: hasArabicFont),
                  style: const pw.TextStyle(
                    fontSize: 7.5,
                    color: PdfColors.grey700,
                  ),
                ),
                pw.SizedBox(height: 2),
                pw.Text(
                  value,
                  textDirection: _textDir(value, hasArabicFont: hasArabicFont),
                  style: pw.TextStyle(
                    fontSize: 10.5,
                    fontWeight: pw.FontWeight.bold,
                    color: accent,
                  ),
                ),
              ],
            ),
          ),
        );
      }

      final headerLabels = hasArabicFont
          ? [
              'قيمة المخزون',
              'سعر البيع',
              'التكلفة',
              'الرصيد',
              'المستودع',
              'الباركود',
              'اسم الصنف',
              '#',
            ]
          : [
              '#',
              'Item',
              'Barcode',
              'Warehouse',
              'Qty',
              'Cost',
              'Sale',
              'Value',
            ];

      pw.Widget cellText(
        String text, {
        bool bold = false,
        pw.TextAlign align = pw.TextAlign.center,
        PdfColor color = PdfColors.black,
        double size = 7.6,
        bool forceLtr = false,
      }) {
        return pw.Padding(
          padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 4),
          child: pw.Text(
            text,
            textAlign: align,
            textDirection: forceLtr
                ? pw.TextDirection.ltr
                : _textDir(text, hasArabicFont: hasArabicFont),
            style: pw.TextStyle(
              fontSize: size,
              fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
              color: color,
            ),
          ),
        );
      }

      final tableRows = <pw.TableRow>[
        pw.TableRow(
          decoration: const pw.BoxDecoration(color: PdfColors.teal700),
          repeat: true,
          children: headerLabels
              .map(
                (lbl) => cellText(
                  lbl,
                  bold: true,
                  color: PdfColors.white,
                  size: 8.0,
                ),
              )
              .toList(),
        ),
      ];

      for (int i = 0; i < rowsToPrint.length; i++) {
        final it = rowsToPrint[i];
        final qty = _itemQty(it);
        final cost = _itemCost(it);
        final sale = _itemSalePrice(it);
        final rowVal = qty * (cost > 0 ? cost : sale);
        final name = hasArabicFont
            ? _itemName(it)
            : _pdfSafeText(_itemName(it), 'ITEM ${i + 1}');
        final bc = _itemCode(it).isNotEmpty ? _itemCode(it) : '-';
        final wh = hasArabicFont
            ? _itemWarehouseSummary(it)
            : _pdfSafeText(_itemWarehouse(it), 'MAIN');
        final isLow = qty <= _itemMinQty(it);
        final bg = i.isEven ? PdfColors.white : PdfColors.grey50;

        final cells = hasArabicFont
            ? [
                cellText(money(rowVal), bold: true),
                cellText(money(sale)),
                cellText(money(cost)),
                cellText(
                  _formatQty(qty),
                  bold: isLow,
                  color: isLow ? PdfColors.red700 : PdfColors.black,
                  forceLtr: true,
                ),
                cellText(wh, align: pw.TextAlign.right, size: 7.0),
                cellText(bc, forceLtr: true, size: 7.0),
                cellText(name, align: pw.TextAlign.right, bold: true),
                cellText('${i + 1}', forceLtr: true),
              ]
            : [
                cellText('${i + 1}', forceLtr: true),
                cellText(name, align: pw.TextAlign.left, bold: true),
                cellText(bc, forceLtr: true, size: 7.0),
                cellText(wh, align: pw.TextAlign.left, size: 7.0),
                cellText(
                  _formatQty(qty),
                  bold: isLow,
                  color: isLow ? PdfColors.red700 : PdfColors.black,
                  forceLtr: true,
                ),
                cellText(money(cost), forceLtr: true),
                cellText(money(sale), forceLtr: true),
                cellText(money(rowVal), bold: true, forceLtr: true),
              ];

        tableRows.add(
          pw.TableRow(
            decoration: pw.BoxDecoration(color: bg),
            children: cells,
          ),
        );
      }

      final colWidths = hasArabicFont
          ? <int, pw.TableColumnWidth>{
              0: const pw.FlexColumnWidth(1.3),
              1: const pw.FlexColumnWidth(1.1),
              2: const pw.FlexColumnWidth(1.1),
              3: const pw.FlexColumnWidth(0.8),
              4: const pw.FlexColumnWidth(1.8),
              5: const pw.FlexColumnWidth(1.4),
              6: const pw.FlexColumnWidth(2.2),
              7: const pw.FlexColumnWidth(0.45),
            }
          : <int, pw.TableColumnWidth>{
              0: const pw.FlexColumnWidth(0.45),
              1: const pw.FlexColumnWidth(2.2),
              2: const pw.FlexColumnWidth(1.4),
              3: const pw.FlexColumnWidth(1.8),
              4: const pw.FlexColumnWidth(0.8),
              5: const pw.FlexColumnWidth(1.1),
              6: const pw.FlexColumnWidth(1.1),
              7: const pw.FlexColumnWidth(1.3),
            };

      doc.addPage(
        pw.MultiPage(
          pageFormat: PdfPageFormat.a4.landscape,
          margin: const pw.EdgeInsets.all(20),
          header: (ctx) => pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            children: [
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Text(
                    _formatDateTimeNow(),
                    textDirection: pw.TextDirection.ltr,
                    style: const pw.TextStyle(
                      fontSize: 8.5,
                      color: PdfColors.grey700,
                    ),
                  ),
                  pw.Text(
                    reportTitle,
                    textDirection: _textDir(
                      reportTitle,
                      hasArabicFont: hasArabicFont,
                    ),
                    style: pw.TextStyle(
                      fontSize: 13.5,
                      fontWeight: pw.FontWeight.bold,
                      color: PdfColors.teal800,
                    ),
                  ),
                ],
              ),
              pw.SizedBox(height: 3),
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Text(
                    filterInfo,
                    textDirection: _textDir(
                      filterInfo,
                      hasArabicFont: hasArabicFont,
                    ),
                    style: const pw.TextStyle(
                      fontSize: 8,
                      color: PdfColors.grey700,
                    ),
                  ),
                  pw.Text(
                    currencyLabel,
                    textDirection: _textDir(
                      currencyLabel,
                      hasArabicFont: hasArabicFont,
                    ),
                    style: const pw.TextStyle(
                      fontSize: 8,
                      color: PdfColors.grey700,
                    ),
                  ),
                ],
              ),
              pw.Divider(color: PdfColors.teal700, thickness: 1),
            ],
          ),
          footer: (ctx) => pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text(
                'ONYX NEBRAS ERP | ${_activeCurrency.code}',
                textDirection: pw.TextDirection.ltr,
                style: const pw.TextStyle(
                  fontSize: 7.5,
                  color: PdfColors.grey600,
                ),
              ),
              pw.Text(
                hasArabicFont
                    ? 'صفحة ${ctx.pageNumber} من ${ctx.pagesCount}'
                    : 'Page ${ctx.pageNumber} / ${ctx.pagesCount}',
                textDirection: hasArabicFont
                    ? pw.TextDirection.rtl
                    : pw.TextDirection.ltr,
                style: const pw.TextStyle(
                  fontSize: 7.5,
                  color: PdfColors.grey600,
                ),
              ),
            ],
          ),
          build: (ctx) => [
            pw.Row(
              children: [
                kpiCell(
                  hasArabicFont ? 'قريبة النفاد / نافدة' : 'Low / Out',
                  '$lowCount',
                  PdfColors.red700,
                ),
                pw.SizedBox(width: 8),
                kpiCell(
                  hasArabicFont ? 'إجمالي القيمة' : 'Total Value',
                  money(totalCostVal),
                  PdfColors.teal800,
                ),
                pw.SizedBox(width: 8),
                kpiCell(
                  hasArabicFont ? 'إجمالي الوحدات' : 'Total Units',
                  _formatQty(totalUnits),
                  PdfColors.blueGrey800,
                ),
                pw.SizedBox(width: 8),
                kpiCell(
                  hasArabicFont ? 'عدد الأصناف' : 'Total Items',
                  '${rowsToPrint.length}',
                  PdfColors.indigo700,
                ),
              ],
            ),
            pw.SizedBox(height: 12),
            pw.Table(
              border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.5),
              columnWidths: colWidths,
              children: tableRows,
            ),
          ],
        ),
      );

      await Printing.layoutPdf(
        name: 'inventory_report_${_formatDateCompact(DateTime.now())}.pdf',
        format: PdfPageFormat.a4.landscape,
        onLayout: (PdfPageFormat format) async => doc.save(),
      );
    } catch (e) {
      _showSnack('تعذر إنشاء تقرير الجرد: $e', isError: true);
    }
  }
// ===== نهاية المرحلة 3 من 6 =====
    // ---- أدوات تنسيق الواجهة ----
  TextDirection get _moneyDirection =>
      _activeCurrency.symbol == '\$' ? TextDirection.ltr : TextDirection.rtl;

  Color _stockStatusColor(double qty, double minQty) {
    if (qty <= 0) return AppTheme.dangerRed;
    if (qty <= minQty) return Colors.orange.shade800;
    return Colors.green.shade700;
  }

  String _stockStatusLabel(double qty, double minQty) {
    if (qty <= 0) return 'نفد';
    if (qty <= minQty) return 'قريب النفاد';
    return 'متوفر';
  }

  Color _serialStatusColor(String status) {
    switch (status) {
      case 'متاح':
        return Colors.green.shade700;
      case 'مباع':
        return Colors.indigo.shade700;
      case 'تالف':
        return AppTheme.dangerRed;
      case 'مرتجع':
        return Colors.orange.shade800;
      default:
        return Colors.blueGrey.shade700;
    }
  }

  Color _adjTypeColor(String adjType) {
    if (adjType.contains('زيادة') ||
        adjType.contains('إضافة') ||
        adjType.contains('توريد')) {
      return Colors.green.shade700;
    }
    if (adjType.contains('عجز') ||
        adjType.contains('خصم') ||
        adjType.contains('تالف') ||
        adjType.contains('إتلاف')) {
      return AppTheme.dangerRed;
    }
    return Colors.indigo.shade700;
  }

  Future<void> _scanSerialIntoSearch() async {
    final code = await BarcodeScannerSheet.scan(context);
    if (!mounted || code == null || code.trim().isEmpty) return;
    final clean = code.trim();
    setState(() {
      _serialQuery = clean;
      _serialSearchCtrl.text = clean;
      _serialStatusFilter = 'الكل';
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: isDark
            ? theme.scaffoldBackgroundColor
            : const Color(0xFFF4F6F8),
        appBar: AppBar(
          title: const Text(
            'إدارة المخازن والأصناف',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          backgroundColor: AppTheme.primaryTeal,
          foregroundColor: Colors.white,
          elevation: 0,
          actions: [
            IconButton(
              tooltip: 'مسح باركود / سيريال',
              icon: const Icon(Icons.qr_code_scanner_rounded),
              onPressed: _loading ? null : scanAndHandleBarcode,
            ),
            IconButton(
              tooltip: 'مقاس الملصق',
              icon: const Icon(Icons.straighten_rounded),
              onPressed: _loading ? null : _openLabelSettingsDialog,
            ),
            IconButton(
              tooltip: 'طباعة تقرير الجرد PDF',
              icon: const Icon(Icons.picture_as_pdf_rounded),
              onPressed: _loading ? null : _printInventoryReportPdf,
            ),
            IconButton(
              tooltip: 'تحديث البيانات',
              icon: const Icon(Icons.refresh_rounded),
              onPressed: _loading ? null : _loadAll,
            ),
          ],
        ),
        floatingActionButton: _loading ? null : _buildFab(),
        body: _loading
            ? const Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircularProgressIndicator(color: AppTheme.primaryTeal),
                    SizedBox(height: 12),
                    Text('جاري تحميل بيانات المخازن...'),
                  ],
                ),
              )
            : Column(
                children: [
                  _buildHeaderSummaryBanner(isDark),
                  _buildTabsStrip(isDark),
                  Expanded(
                    child: IndexedStack(
                      index: _activeTab,
                      children: [
                        _buildItemsTab(isDark),
                        _buildWarehousesTab(isDark),
                        _buildAdjustmentsTab(isDark),
                        _buildTransfersTab(isDark),
                        _buildSerialsTab(isDark),
                      ],
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _buildFab() {
    switch (_activeTab) {
      case 0:
        return FloatingActionButton.extended(
          heroTag: 'inv_fab_item',
          backgroundColor: AppTheme.primaryTeal,
          foregroundColor: Colors.white,
          icon: const Icon(Icons.add_box_rounded),
          label: const Text('إضافة صنف'),
          onPressed: () => _openItemDialog(),
        );
      case 1:
        return FloatingActionButton.extended(
          heroTag: 'inv_fab_wh',
          backgroundColor: AppTheme.primaryTeal,
          foregroundColor: Colors.white,
          icon: const Icon(Icons.add_business_rounded),
          label: const Text('مستودع جديد'),
          onPressed: () => _openWarehouseDialog(),
        );
      case 2:
        return FloatingActionButton.extended(
          heroTag: 'inv_fab_adj',
          backgroundColor: AppTheme.primaryTeal,
          foregroundColor: Colors.white,
          icon: const Icon(Icons.tune_rounded),
          label: const Text('تسوية جردية'),
          onPressed: () => _openAdjustmentDialog(),
        );
      case 3:
        return FloatingActionButton.extended(
          heroTag: 'inv_fab_trf',
          backgroundColor: AppTheme.primaryTeal,
          foregroundColor: Colors.white,
          icon: const Icon(Icons.swap_horiz_rounded),
          label: const Text('تحويل مخزني'),
          onPressed: () => _openTransferDialog(),
        );
      case 4:
      default:
        return FloatingActionButton.extended(
          heroTag: 'inv_fab_sn',
          backgroundColor: AppTheme.primaryTeal,
          foregroundColor: Colors.white,
          icon: const Icon(Icons.qr_code_2_rounded),
          label: const Text('توليد سيريالات'),
          onPressed: () => _openBatchSerialDialog(),
        );
    }
  }

  Widget _buildHeaderSummaryBanner(bool isDark) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: isDark ? Colors.grey.shade900 : Colors.white,
        border: Border(
          bottom: BorderSide(
            color: isDark ? Colors.grey.shade800 : Colors.grey.shade200,
          ),
        ),
      ),
      child: Column(
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _buildKpiTile(
                  icon: Icons.inventory_2_rounded,
                  label: 'الأصناف',
                  value: '${_items.length}',
                  color: Colors.indigo.shade700,
                  isDark: isDark,
                  onTap: () => selectTab(0, stockFilter: 'الكل'),
                ),
                const SizedBox(width: 8),
                _buildKpiTile(
                  icon: Icons.layers_rounded,
                  label: 'إجمالي الوحدات',
                  value: _formatQty(_totalUnitsQty),
                  color: AppTheme.primaryTeal,
                  isDark: isDark,
                  forceLtr: true,
                ),
                const SizedBox(width: 8),
                _buildKpiTile(
                  icon: Icons.account_balance_wallet_rounded,
                  label: 'قيمة المخزون',
                  value: _fmtMoney(_inventoryValue),
                  color: Colors.green.shade700,
                  isDark: isDark,
                  valueDirection: _moneyDirection,
                ),
                const SizedBox(width: 8),
                _buildKpiTile(
                  icon: Icons.warning_amber_rounded,
                  label: 'قريب النفاد / نافد',
                  value: '$_lowOrOutCount',
                  color: _lowOrOutCount > 0
                      ? AppTheme.dangerRed
                      : Colors.blueGrey.shade600,
                  isDark: isDark,
                  onTap: () => selectTab(0, stockFilter: 'قريب النفاد'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: _tint(AppTheme.primaryTeal, 0.1),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: _tint(AppTheme.primaryTeal, 0.3),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.payments_outlined,
                      size: 14,
                      color: AppTheme.primaryTeal,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      'العملة: ${_activeCurrency.name} (${_activeCurrency.displaySymbol})',
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.primaryTeal,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              InkWell(
                onTap: _openLabelSettingsDialog,
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: isDark
                        ? Colors.grey.shade800
                        : Colors.blueGrey.shade50,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: isDark
                          ? Colors.grey.shade700
                          : Colors.blueGrey.shade200,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.print_outlined,
                        size: 14,
                        color: isDark
                            ? Colors.grey.shade300
                            : Colors.blueGrey.shade700,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        'الملصق: ${_labelConfig.displaySummary}',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: isDark
                              ? Colors.grey.shade200
                              : Colors.blueGrey.shade800,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildKpiTile({
    required IconData icon,
    required String label,
    required String value,
    required Color color,
    required bool isDark,
    bool forceLtr = false,
    TextDirection? valueDirection,
    VoidCallback? onTap,
  }) {
    final content = Container(
      constraints: const BoxConstraints(minWidth: 118),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: isDark ? _tint(color, 0.16) : _tint(color, 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _tint(color, 0.28)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: _tint(color, 0.16),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icon, size: 17, color: color),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 10.5,
                  color: isDark ? Colors.grey.shade300 : Colors.grey.shade700,
                ),
              ),
              const SizedBox(height: 1),
              Text(
                value,
                textDirection: valueDirection ??
                    (forceLtr ? TextDirection.ltr : TextDirection.rtl),
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.bold,
                  color: color,
                ),
              ),
            ],
          ),
        ],
      ),
    );

    if (onTap == null) return content;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: content,
    );
  }

  Widget _buildTabsStrip(bool isDark) {
    final tabs = [
      (0, 'الأصناف', Icons.inventory_2_outlined, _items.length),
      (1, 'المستودعات', Icons.warehouse_outlined, _warehouses.length),
      (2, 'التسويات', Icons.tune_rounded, _adjustments.length),
      (3, 'التحويلات', Icons.swap_horiz_rounded, _transfers.length),
      (4, 'السيريالات', Icons.qr_code_2_rounded, _serials.length),
    ];

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      color: isDark ? Colors.grey.shade900 : Colors.white,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: tabs.map((t) {
            final idx = t.$1;
            final label = t.$2;
            final icon = t.$3;
            final count = t.$4;
            final selected = _activeTab == idx;

            return Padding(
              padding: const EdgeInsets.only(left: 6),
              child: InkWell(
                onTap: () => setState(() => _activeTab = idx),
                borderRadius: BorderRadius.circular(20),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: selected
                        ? AppTheme.primaryTeal
                        : (isDark
                            ? Colors.grey.shade800
                            : const Color(0xFFEEF2F4)),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: selected
                          ? AppTheme.primaryTeal
                          : (isDark
                              ? Colors.grey.shade700
                              : Colors.grey.shade300),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        icon,
                        size: 16,
                        color: selected
                            ? Colors.white
                            : (isDark
                                ? Colors.grey.shade300
                                : Colors.grey.shade800),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        label,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight:
                              selected ? FontWeight.bold : FontWeight.w600,
                          color: selected
                              ? Colors.white
                              : (isDark
                                  ? Colors.grey.shade200
                                  : Colors.grey.shade900),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 1.5,
                        ),
                        decoration: BoxDecoration(
                          color: selected
                              ? _tint(Colors.white, 0.25)
                              : (isDark
                                  ? Colors.grey.shade700
                                  : Colors.white),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          '$count',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: selected
                                ? Colors.white
                                : AppTheme.primaryTeal,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }).toList(),
        ),
      ),
    );
  }

  Widget _buildEmptyState({
    required IconData icon,
    required String title,
    required String subtitle,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: _tint(AppTheme.primaryTeal, 0.1),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 44, color: AppTheme.primaryTeal),
            ),
            const SizedBox(height: 14),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                color: Colors.grey.shade600,
              ),
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 16),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryTeal,
                  foregroundColor: Colors.white,
                ),
                onPressed: onAction,
                icon: const Icon(Icons.add_rounded),
                label: Text(actionLabel),
              ),
            ],
          ],
        ),
      ),
    );
  }

  // =========================================================================
  // التبويب 0: الأصناف والباركود
  // =========================================================================
  Widget _buildItemsTab(bool isDark) {
    final list = _filteredItems;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
          child: TextField(
            controller: _searchCtrl,
            onChanged: (v) => setState(() => _itemQuery = v),
            decoration: InputDecoration(
              hintText: 'ابحث باسم الصنف، الباركود، السيريال، الفئة أو المستودع...',
              prefixIcon: const Icon(Icons.search_rounded),
              filled: true,
              fillColor: isDark ? Colors.grey.shade900 : Colors.white,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 10,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(
                  color: isDark ? Colors.grey.shade700 : Colors.grey.shade300,
                ),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(
                  color: isDark ? Colors.grey.shade700 : Colors.grey.shade300,
                ),
              ),
              suffixIcon: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_itemQuery.isNotEmpty)
                    IconButton(
                      tooltip: 'مسح البحث',
                      icon: const Icon(Icons.close_rounded, size: 20),
                      onPressed: () {
                        _searchCtrl.clear();
                        setState(() => _itemQuery = '');
                      },
                    ),
                  IconButton(
                    tooltip: 'مسح باركود بالكاميرا',
                    icon: const Icon(
                      Icons.qr_code_scanner_rounded,
                      color: AppTheme.primaryTeal,
                    ),
                    onPressed: scanAndHandleBarcode,
                  ),
                ],
              ),
            ),
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
          child: Row(
            children: [
              ..._stockFilters.map((f) {
                final selected = _stockFilter == f;
                return Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: FilterChip(
                    selected: selected,
                    label: Text(f),
                    selectedColor: _tint(AppTheme.primaryTeal, 0.2),
                    checkmarkColor: AppTheme.primaryTeal,
                    labelStyle: TextStyle(
                      fontSize: 12,
                      fontWeight:
                          selected ? FontWeight.bold : FontWeight.normal,
                      color: selected ? AppTheme.primaryTeal : null,
                    ),
                    onSelected: (_) => setState(() => _stockFilter = f),
                  ),
                );
              }),
              const SizedBox(width: 6),
              ActionChip(
                avatar: const Icon(
                  Icons.qr_code_rounded,
                  size: 16,
                  color: AppTheme.primaryTeal,
                ),
                label: const Text(
                  'طباعة باركود',
                  style: TextStyle(fontSize: 12),
                ),
                onPressed: openBarcodePrintPicker,
              ),
              const SizedBox(width: 6),
              ActionChip(
                avatar: const Icon(
                  Icons.picture_as_pdf_outlined,
                  size: 16,
                  color: Colors.indigo,
                ),
                label: const Text(
                  'تقرير الجرد',
                  style: TextStyle(fontSize: 12),
                ),
                onPressed: _printInventoryReportPdf,
              ),
            ],
          ),
        ),
        if (_missingBarcodeCount > 0)
          Container(
            margin: const EdgeInsets.fromLTRB(12, 6, 12, 2),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: _tint(Colors.orange.shade800, 0.1),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: _tint(Colors.orange.shade800, 0.35),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.info_outline_rounded,
                  size: 18,
                  color: Colors.orange.shade800,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'يوجد $_missingBarcodeCount صنف بدون باركود.',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: Colors.orange.shade900,
                    ),
                  ),
                ),
                TextButton.icon(
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.orange.shade900,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(0, 32),
                  ),
                  onPressed: _generateMissingBarcodesForAllItems,
                  icon: const Icon(Icons.auto_fix_high_rounded, size: 16),
                  label: const Text(
                    'توليد تلقائي',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
        Expanded(
          child: RefreshIndicator(
            color: AppTheme.primaryTeal,
            onRefresh: _loadAll,
            child: list.isEmpty
                ? ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: [
                      const SizedBox(height: 60),
                      _buildEmptyState(
                        icon: Icons.inventory_2_outlined,
                        title: _items.isEmpty
                            ? 'لا توجد أصناف مسجلة بعد'
                            : 'لا توجد أصناف مطابقة للتصفية',
                        subtitle: _items.isEmpty
                            ? 'ابدأ بإضافة أول صنف لتتبع الأرصدة والباركود والأرقام التسلسلية.'
                            : 'جرّب تغيير عبارة البحث أو اختيار حالة مخزون أخرى.',
                        actionLabel:
                            _items.isEmpty ? 'إضافة صنف جديد' : 'عرض الكل',
                        onAction: () {
                          if (_items.isEmpty) {
                            _openItemDialog();
                          } else {
                            _searchCtrl.clear();
                            setState(() {
                              _itemQuery = '';
                              _stockFilter = 'الكل';
                            });
                          }
                        },
                      ),
                    ],
                  )
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
                    itemCount: list.length,
                    itemBuilder: (ctx, i) => _buildItemCard(list[i], isDark),
                  ),
          ),
        ),
      ],
    );
  }

  Widget _buildItemCard(_JsonMap item, bool isDark) {
    final name = _itemName(item);
    final code = _itemCode(item);
    final serial = _itemSerial(item);
    final category = _itemCategory(item);
    final unit = _itemUnit(item);
    final cost = _itemCost(item);
    final sale = _itemSalePrice(item);
    final qty = _itemQty(item);
    final minQty = _itemMinQty(item);
    final stockColor = _stockStatusColor(qty, minQty);
    final stockLabel = _stockStatusLabel(qty, minQty);
    final whSummary = _itemWarehouseSummary(item);
    final trackedSerialsCount = _serialsForItem(item).length;
    final rowValue = qty * (cost > 0 ? cost : sale);

    return Card(
      elevation: isDark ? 0 : 1,
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: qty <= 0
              ? _tint(AppTheme.dangerRed, 0.35)
              : (isDark ? Colors.grey.shade800 : Colors.grey.shade200),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          _buildMiniTag(
                            label: stockLabel,
                            color: stockColor,
                          ),
                          _buildMiniTag(
                            label: category,
                            color: Colors.blueGrey.shade700,
                          ),
                          _buildMiniTag(
                            label: unit,
                            color: Colors.indigo.shade700,
                          ),
                          if (trackedSerialsCount > 0)
                            InkWell(
                              onTap: () => selectTab(
                                4,
                                query: code.isNotEmpty ? code : name,
                              ),
                              borderRadius: BorderRadius.circular(6),
                              child: _buildMiniTag(
                                label: '$trackedSerialsCount سيريال',
                                color: AppTheme.primaryTeal,
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      _formatQty(qty),
                      textDirection: TextDirection.ltr,
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        color: stockColor,
                      ),
                    ),
                    Text(
                      'الرصيد ($unit)',
                      style: TextStyle(
                        fontSize: 10.5,
                        color: Colors.grey.shade600,
                      ),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (code.isNotEmpty)
                  InkWell(
                    onTap: () => _copyToClipboard(code, label: 'الباركود'),
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: isDark
                            ? Colors.grey.shade800
                            : const Color(0xFFF0F4F7),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.qr_code_rounded,
                            size: 14,
                            color: AppTheme.primaryTeal,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            code,
                            textDirection: TextDirection.ltr,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              fontFamily: 'monospace',
                            ),
                          ),
                          const SizedBox(width: 4),
                          Icon(
                            Icons.copy_rounded,
                            size: 12,
                            color: Colors.grey.shade600,
                          ),
                        ],
                      ),
                    ),
                  )
                else
                  InkWell(
                    onTap: () => _generateBarcodeForSingleItem(item),
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: _tint(Colors.orange.shade800, 0.12),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: _tint(Colors.orange.shade800, 0.35),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.auto_fix_high_rounded,
                            size: 14,
                            color: Colors.orange.shade800,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            'توليد باركود',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.bold,
                              color: Colors.orange.shade900,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (serial.isNotEmpty)
                  InkWell(
                    onTap: () => _copyToClipboard(serial, label: 'السيريال'),
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: _tint(Colors.indigo, 0.08),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        'SN: $serial',
                        textDirection: TextDirection.ltr,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: Colors.indigo.shade700,
                          fontFamily: 'monospace',
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: isDark ? Colors.grey.shade800 : const Color(0xFFF7F9FA),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: _buildPriceColumn(
                      'التكلفة',
                      _fmtMoney(cost),
                      isDark ? Colors.grey.shade200 : Colors.blueGrey.shade800,
                    ),
                  ),
                  Expanded(
                    child: _buildPriceColumn(
                      'سعر البيع',
                      _fmtMoney(sale),
                      AppTheme.primaryTeal,
                    ),
                  ),
                  Expanded(
                    child: _buildPriceColumn(
                      'القيمة',
                      _fmtMoney(rowValue),
                      Colors.green.shade700,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Icon(
                  Icons.warehouse_outlined,
                  size: 14,
                  color: Colors.grey.shade600,
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    whSummary,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: isDark
                          ? Colors.grey.shade300
                          : Colors.grey.shade700,
                    ),
                  ),
                ),
              ],
            ),
            const Divider(height: 16),
            Row(
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 4,
                    runSpacing: 4,
                    children: [
                      _buildCardIconButton(
                        icon: Icons.print_outlined,
                        label: 'طباعة',
                        color: AppTheme.primaryTeal,
                        onTap: () => _promptAndPrintBarcode(item),
                      ),
                      _buildCardIconButton(
                        icon: Icons.edit_outlined,
                        label: 'تعديل',
                        color: Colors.indigo.shade700,
                        onTap: () => _openItemDialog(existing: item),
                      ),
                      _buildCardIconButton(
                        icon: Icons.tune_rounded,
                        label: 'تسوية',
                        color: Colors.orange.shade800,
                        onTap: () => _openAdjustmentDialog(initialItem: item),
                      ),
                      _buildCardIconButton(
                        icon: Icons.swap_horiz_rounded,
                        label: 'تحويل',
                        color: Colors.blueGrey.shade700,
                        onTap: () => _openTransferDialog(initialItem: item),
                      ),
                    ],
                  ),
                ),
                PopupMenuButton<String>(
                  tooltip: 'خيارات إضافية',
                  icon: const Icon(Icons.more_vert_rounded),
                  onSelected: (val) {
                    switch (val) {
                      case 'batch_sn':
                        _openBatchSerialDialog(initialItem: item);
                        break;
                      case 'single_sn':
                        _openSingleSerialDialog(initialItem: item);
                        break;
                      case 'gen_onx':
                        _generateBarcodeForSingleItem(item, ean13: false);
                        break;
                      case 'gen_ean13':
                        _generateBarcodeForSingleItem(item, ean13: true);
                        break;
                      case 'copy':
                        _copyToClipboard(
                          code.isNotEmpty ? code : _safeAsciiBarcode(item),
                          label: 'الباركود',
                        );
                        break;
                      case 'delete':
                        _deleteItem(item);
                        break;
                    }
                  },
                  itemBuilder: (ctx) => [
                    const PopupMenuItem(
                      value: 'batch_sn',
                      child: ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(Icons.qr_code_2_rounded, size: 20),
                        title: Text('توليد دفعة أرقام تسلسلية'),
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'single_sn',
                      child: ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(Icons.add_circle_outline, size: 20),
                        title: Text('إضافة رقم تسلسلي فردي'),
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'gen_onx',
                      child: ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(Icons.auto_fix_high_rounded, size: 20),
                        title: Text('توليد باركود ONX جديد'),
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'gen_ean13',
                      child: ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(Icons.view_week_rounded, size: 20),
                        title: Text('توليد باركود EAN-13 جديد'),
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'copy',
                      child: ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(Icons.copy_rounded, size: 20),
                        title: Text('نسخ الباركود'),
                      ),
                    ),
                    const PopupMenuDivider(),
                    const PopupMenuItem(
                      value: 'delete',
                      child: ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(
                          Icons.delete_outline_rounded,
                          size: 20,
                          color: AppTheme.dangerRed,
                        ),
                        title: Text(
                          'حذف الصنف',
                          style: TextStyle(color: AppTheme.dangerRed),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMiniTag({required String label, required Color color}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: _tint(color, 0.12),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }

  Widget _buildPriceColumn(String label, String value, Color color) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text(
          label,
          style: TextStyle(fontSize: 10.5, color: Colors.grey.shade600),
        ),
        const SizedBox(height: 2),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            value,
            textDirection: _moneyDirection,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.bold,
              color: color,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildCardIconButton({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: BoxDecoration(
          color: _tint(color, 0.08),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: color),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // =========================================================================
  // التبويب 1: المستودعات
  // =========================================================================
  Widget _buildWarehousesTab(bool isDark) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'إجمالي المستودعات: ${_warehouses.length}',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 13.5,
                  ),
                ),
              ),
              OutlinedButton.icon(
                onPressed: _warehouseNames.length >= 2
                    ? () => _openTransferDialog()
                    : null,
                icon: const Icon(Icons.swap_horiz_rounded, size: 18),
                label: const Text('تحويل بين مستودعين'),
              ),
            ],
          ),
        ),
        Expanded(
          child: RefreshIndicator(
            color: AppTheme.primaryTeal,
            onRefresh: _loadAll,
            child: _warehouses.isEmpty
                ? ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: [
                      const SizedBox(height: 60),
                      _buildEmptyState(
                        icon: Icons.warehouse_outlined,
                        title: 'لا توجد مستودعات مسجلة',
                        subtitle: 'أضف المستودع الرئيسي أو الفروع لتوزيع الأرصدة.',
                        actionLabel: 'إضافة مستودع',
                        onAction: () => _openWarehouseDialog(),
                      ),
                    ],
                  )
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
                    itemCount: _warehouses.length,
                    itemBuilder: (ctx, i) =>
                        _buildWarehouseCard(_warehouses[i], isDark),
                  ),
          ),
        ),
      ],
    );
  }

  Widget _buildWarehouseCard(_JsonMap wh, bool isDark) {
    final name = '${wh['name'] ?? ''}'.trim();
    final location = '${wh['location'] ?? ''}'.trim();
    final manager = '${wh['manager'] ?? ''}'.trim();
    final phone = '${wh['phone'] ?? ''}'.trim();
    final notes = '${wh['notes'] ?? ''}'.trim();
    final isMain = name == 'المستودع الرئيسي';
    final summary = _computeWarehouseSummary(name);
    final itemsCount = (summary['itemsCount'] ?? 0).toInt();
    final unitsQty = summary['unitsQty'] ?? 0.0;
    final val = summary['value'] ?? 0.0;

    return Card(
      elevation: isDark ? 0 : 1,
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: isMain
              ? _tint(AppTheme.primaryTeal, 0.45)
              : (isDark ? Colors.grey.shade800 : Colors.grey.shade200),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: _tint(AppTheme.primaryTeal, 0.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(
                    Icons.warehouse_rounded,
                    color: AppTheme.primaryTeal,
                    size: 24,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              name,
                              style: const TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          if (isMain) ...[
                            const SizedBox(width: 6),
                            _buildMiniTag(
                              label: 'افتراضي',
                              color: AppTheme.primaryTeal,
                            ),
                          ],
                        ],
                      ),
                      if (location.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            location,
                            style: TextStyle(
                              fontSize: 12,
                              color: Colors.grey.shade600,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                PopupMenuButton<String>(
                  onSelected: (v) {
                    if (v == 'edit') {
                      _openWarehouseDialog(existing: wh);
                    } else if (v == 'delete') {
                      _deleteWarehouse(wh);
                    }
                  },
                  itemBuilder: (ctx) => [
                    const PopupMenuItem(
                      value: 'edit',
                      child: ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(Icons.edit_outlined, size: 20),
                        title: Text('تعديل البيانات'),
                      ),
                    ),
                    if (!isMain)
                      const PopupMenuItem(
                        value: 'delete',
                        child: ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(
                            Icons.delete_outline_rounded,
                            size: 20,
                            color: AppTheme.dangerRed,
                          ),
                          title: Text(
                            'حذف المستودع',
                            style: TextStyle(color: AppTheme.dangerRed),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
            if (manager.isNotEmpty || phone.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 12,
                runSpacing: 4,
                children: [
                  if (manager.isNotEmpty)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.person_outline,
                          size: 14,
                          color: Colors.grey.shade600,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          'الأمين: $manager',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ],
                    ),
                  if (phone.isNotEmpty)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.phone_outlined,
                          size: 14,
                          color: Colors.grey.shade600,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          phone,
                          textDirection: TextDirection.ltr,
                          style: const TextStyle(fontSize: 12),
                        ),
                      ],
                    ),
                ],
              ),
            ],
            if (notes.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                notes,
                style: TextStyle(fontSize: 11.5, color: Colors.grey.shade600),
              ),
            ],
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: isDark ? Colors.grey.shade800 : const Color(0xFFF7F9FA),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: _buildPriceColumn(
                      'الأصناف المتوفرة',
                      '$itemsCount',
                      Colors.indigo.shade700,
                    ),
                  ),
                  Expanded(
                    child: _buildPriceColumn(
                      'إجمالي الوحدات',
                      _formatQty(unitsQty),
                      AppTheme.primaryTeal,
                    ),
                  ),
                  Expanded(
                    child: _buildPriceColumn(
                      'القيمة التقديرية',
                      _fmtMoney(val),
                      Colors.green.shade700,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // =========================================================================
  // التبويب 2: التسويات الجردية
  // =========================================================================
  Widget _buildAdjustmentsTab(bool isDark) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'سجل التسويات (${_adjustments.length})',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 13.5,
                  ),
                ),
              ),
              OutlinedButton.icon(
                onPressed: () => _openAdjustmentDialog(),
                icon: const Icon(Icons.add_task_rounded, size: 18),
                label: const Text('تسوية جديدة'),
              ),
            ],
          ),
        ),
        Expanded(
          child: RefreshIndicator(
            color: AppTheme.primaryTeal,
            onRefresh: _loadAll,
            child: _adjustments.isEmpty
                ? ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: [
                      const SizedBox(height: 60),
                      _buildEmptyState(
                        icon: Icons.tune_rounded,
                        title: 'لا توجد تسويات جردية بعد',
                        subtitle:
                            'سجّل أي فروقات جردية (زيادة، عجز، تالف) لتحديث الأرصدة آلياً.',
                        actionLabel: 'تنفيذ تسوية جردية',
                        onAction: () => _openAdjustmentDialog(),
                      ),
                    ],
                  )
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
                    itemCount: _adjustments.length,
                    itemBuilder: (ctx, i) =>
                        _buildAdjustmentCard(_adjustments[i], isDark),
                  ),
          ),
        ),
      ],
    );
  }

  Widget _buildAdjustmentCard(_JsonMap row, bool isDark) {
    final refNo = '${row['ref_no'] ?? '-'}'.trim();
    final itemName = '${row['item_name'] ?? 'صنف'}'.trim();
    final wh = '${row['warehouse_name'] ?? 'المستودع الرئيسي'}'.trim();
    final adjType = '${row['adj_type'] ?? 'تسوية'}'.trim();
    final oldQty = _toDouble(row['old_qty']);
    final changeQty = _toDouble(row['change_qty']);
    final newQty = _toDouble(row['new_qty']);
    final reason = '${row['reason'] ?? ''}'.trim();
    final date = '${row['date'] ?? ''}'.trim();
    final typeColor = _adjTypeColor(adjType);
    final signedChange =
        changeQty > 0 ? '+${_formatQty(changeQty)}' : _formatQty(changeQty);

    return Card(
      elevation: isDark ? 0 : 1,
      margin: const EdgeInsets.only(bottom: 8),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: isDark ? Colors.grey.shade800 : Colors.grey.shade200,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _buildMiniTag(label: adjType, color: typeColor),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    refNo,
                    textDirection: TextDirection.ltr,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      fontFamily: 'monospace',
                    ),
                  ),
                ),
                Text(
                  date,
                  textDirection: TextDirection.ltr,
                  style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              itemName,
              style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 2),
            Text(
              'المستودع: $wh',
              style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: isDark ? Colors.grey.shade800 : const Color(0xFFF7F9FA),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: _buildPriceColumn(
                      'السابق',
                      _formatQty(oldQty),
                      Colors.blueGrey.shade700,
                    ),
                  ),
                  Expanded(
                    child: _buildPriceColumn(
                      'الفرق',
                      signedChange,
                      changeQty >= 0
                          ? Colors.green.shade700
                          : AppTheme.dangerRed,
                    ),
                  ),
                  Expanded(
                    child: _buildPriceColumn(
                      'الجديد',
                      _formatQty(newQty),
                      AppTheme.primaryTeal,
                    ),
                  ),
                ],
              ),
            ),
            if (reason.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                'السبب: $reason',
                style: TextStyle(
                  fontSize: 12,
                  color: isDark ? Colors.grey.shade300 : Colors.grey.shade800,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  // =========================================================================
  // التبويب 3: التحويلات المخزنية
  // =========================================================================
  Widget _buildTransfersTab(bool isDark) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'سجل التحويلات (${_transfers.length})',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 13.5,
                  ),
                ),
              ),
              OutlinedButton.icon(
                onPressed: () => _openTransferDialog(),
                icon: const Icon(Icons.swap_horiz_rounded, size: 18),
                label: const Text('تحويل جديد'),
              ),
            ],
          ),
        ),
        Expanded(
          child: RefreshIndicator(
            color: AppTheme.primaryTeal,
            onRefresh: _loadAll,
            child: _transfers.isEmpty
                ? ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: [
                      const SizedBox(height: 60),
                      _buildEmptyState(
                        icon: Icons.swap_horiz_rounded,
                        title: 'لا توجد تحويلات مخزنية بعد',
                        subtitle:
                            'انقل الكميات بسهولة بين المستودعات مع حفظ سجل الحركة.',
                        actionLabel: 'تنفيذ تحويل مخزني',
                        onAction: () => _openTransferDialog(),
                      ),
                    ],
                  )
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
                    itemCount: _transfers.length,
                    itemBuilder: (ctx, i) =>
                        _buildTransferCard(_transfers[i], isDark),
                  ),
          ),
        ),
      ],
    );
  }

  Widget _buildTransferCard(_JsonMap row, bool isDark) {
    final refNo = '${row['ref_no'] ?? '-'}'.trim();
    final itemName = '${row['item_name'] ?? 'صنف'}'.trim();
    final fromWh = '${row['from_warehouse'] ?? ''}'.trim();
    final toWh = '${row['to_warehouse'] ?? ''}'.trim();
    final qty = _toDouble(row['qty']);
    final note = '${row['note'] ?? ''}'.trim();
    final date = '${row['date'] ?? ''}'.trim();

    return Card(
      elevation: isDark ? 0 : 1,
      margin: const EdgeInsets.only(bottom: 8),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: isDark ? Colors.grey.shade800 : Colors.grey.shade200,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _buildMiniTag(
                  label: '${_formatQty(qty)} وحدة',
                  color: AppTheme.primaryTeal,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    refNo,
                    textDirection: TextDirection.ltr,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      fontFamily: 'monospace',
                    ),
                  ),
                ),
                Text(
                  date,
                  textDirection: TextDirection.ltr,
                  style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              itemName,
              style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: isDark ? Colors.grey.shade800 : const Color(0xFFF0F7F7),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      fromWh,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 12.5,
                      ),
                    ),
                  ),
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 8),
                    child: Icon(
                      Icons.arrow_forward_rounded,
                      size: 18,
                      color: AppTheme.primaryTeal,
                    ),
                  ),
                  Expanded(
                    child: Text(
                      toWh,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 12.5,
                        color: AppTheme.primaryTeal,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (note.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                'ملاحظة: $note',
                style: TextStyle(
                  fontSize: 12,
                  color: isDark ? Colors.grey.shade300 : Colors.grey.shade800,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  // =========================================================================
  // التبويب 4: الأرقام التسلسلية (Serial Numbers)
  // =========================================================================
  Widget _buildSerialsTab(bool isDark) {
    final list = _filteredSerials;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
          child: TextField(
            controller: _serialSearchCtrl,
            onChanged: (v) => setState(() => _serialQuery = v),
            decoration: InputDecoration(
              hintText: 'ابحث بالسيريال، اسم الصنف، الباركود أو المستودع...',
              prefixIcon: const Icon(Icons.search_rounded),
              filled: true,
              fillColor: isDark ? Colors.grey.shade900 : Colors.white,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 10,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(
                  color: isDark ? Colors.grey.shade700 : Colors.grey.shade300,
                ),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(
                  color: isDark ? Colors.grey.shade700 : Colors.grey.shade300,
                ),
              ),
              suffixIcon: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_serialQuery.isNotEmpty)
                    IconButton(
                      tooltip: 'مسح البحث',
                      icon: const Icon(Icons.close_rounded, size: 20),
                      onPressed: () {
                        _serialSearchCtrl.clear();
                        setState(() => _serialQuery = '');
                      },
                    ),
                  IconButton(
                    tooltip: 'مسح سيريال بالكاميرا',
                    icon: const Icon(
                      Icons.qr_code_scanner_rounded,
                      color: AppTheme.primaryTeal,
                    ),
                    onPressed: _scanSerialIntoSearch,
                  ),
                ],
              ),
            ),
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
          child: Row(
            children: [
              ..._serialStatusFilters.map((st) {
                final selected = _serialStatusFilter == st;
                return Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: FilterChip(
                    selected: selected,
                    label: Text(st),
                    selectedColor: _tint(AppTheme.primaryTeal, 0.2),
                    checkmarkColor: AppTheme.primaryTeal,
                    labelStyle: TextStyle(
                      fontSize: 12,
                      fontWeight:
                          selected ? FontWeight.bold : FontWeight.normal,
                      color: selected ? AppTheme.primaryTeal : null,
                    ),
                    onSelected: (_) =>
                        setState(() => _serialStatusFilter = st),
                  ),
                );
              }),
              const SizedBox(width: 6),
              ActionChip(
                avatar: const Icon(Icons.add_rounded, size: 16),
                label: const Text(
                  'إضافة فردي',
                  style: TextStyle(fontSize: 12),
                ),
                onPressed: () => _openSingleSerialDialog(),
              ),
              const SizedBox(width: 6),
              ActionChip(
                avatar: const Icon(
                  Icons.print_outlined,
                  size: 16,
                  color: AppTheme.primaryTeal,
                ),
                label: Text(
                  'طباعة (${list.length})',
                  style: const TextStyle(fontSize: 12),
                ),
                onPressed: list.isEmpty
                    ? null
                    : () => _promptAndPrintSerials(
                          list,
                          fileTag: 'filtered_serials',
                        ),
              ),
            ],
          ),
        ),
        Expanded(
          child: RefreshIndicator(
            color: AppTheme.primaryTeal,
            onRefresh: _loadAll,
            child: list.isEmpty
                ? ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: [
                      const SizedBox(height: 60),
                      _buildEmptyState(
                        icon: Icons.qr_code_2_rounded,
                        title: _serials.isEmpty
                            ? 'لا توجد أرقام تسلسلية مسجلة'
                            : 'لا توجد أرقام تسلسلية مطابقة للتصفية',
                        subtitle: _serials.isEmpty
                            ? 'ولّد دفعات سيريال تلقائياً أو أضفها يدوياً لتتبع كل قطعة.'
                            : 'عدّل البحث أو غيّر حالة التصفية.',
                        actionLabel: _serials.isEmpty
                            ? 'توليد دفعة سيريالات'
                            : 'عرض الكل',
                        onAction: () {
                          if (_serials.isEmpty) {
                            _openBatchSerialDialog();
                          } else {
                            _serialSearchCtrl.clear();
                            setState(() {
                              _serialQuery = '';
                              _serialStatusFilter = 'الكل';
                            });
                          }
                        },
                      ),
                    ],
                  )
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
                    itemCount: list.length,
                    itemBuilder: (ctx, i) => _buildSerialCard(list[i], isDark),
                  ),
          ),
        ),
      ],
    );
  }

  Widget _buildSerialCard(_JsonMap row, bool isDark) {
    final sn = '${row['serial_no'] ?? ''}'.trim();
    final itemName = '${row['item_name'] ?? 'صنف'}'.trim();
    final itemBarcode = '${row['item_barcode'] ?? ''}'.trim();
    final wh = '${row['warehouse_name'] ?? 'المستودع الرئيسي'}'.trim();
    final status = '${row['status'] ?? 'متاح'}'.trim();
    final note = '${row['note'] ?? ''}'.trim();
    final createdAt = '${row['created_at'] ?? ''}'.trim();
    final stColor = _serialStatusColor(status);

    double itemPrice = 0.0;
    for (final it in _items) {
      if (_serialBelongsToItem(row, it)) {
        itemPrice = _itemSalePrice(it);
        break;
      }
    }

    return Card(
      elevation: isDark ? 0 : 1,
      margin: const EdgeInsets.only(bottom: 8),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: isDark ? Colors.grey.shade800 : Colors.grey.shade200,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: InkWell(
                    onTap: () => _copyToClipboard(sn, label: 'السيريال'),
                    borderRadius: BorderRadius.circular(6),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.qr_code_2_rounded,
                          size: 18,
                          color: AppTheme.primaryTeal,
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            sn,
                            textDirection: TextDirection.ltr,
                            style: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.bold,
                              fontFamily: 'monospace',
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                _buildMiniTag(label: status, color: stColor),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              itemName,
              style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 10,
              runSpacing: 2,
              children: [
                if (itemBarcode.isNotEmpty)
                  Text(
                    'باركود: $itemBarcode',
                    style: TextStyle(fontSize: 11.5, color: Colors.grey.shade600),
                  ),
                Text(
                  'المستودع: $wh',
                  style: TextStyle(fontSize: 11.5, color: Colors.grey.shade600),
                ),
                if (createdAt.isNotEmpty)
                  Text(
                    createdAt,
                    textDirection: TextDirection.ltr,
                    style: TextStyle(fontSize: 11, color: Colors.grey.shade500),
                  ),
              ],
            ),
            if (note.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                'ملاحظة: $note',
                style: TextStyle(fontSize: 11.5, color: Colors.grey.shade700),
              ),
            ],
            const Divider(height: 14),
            Row(
              children: [
                _buildCardIconButton(
                  icon: Icons.print_outlined,
                  label: 'طباعة ملصق',
                  color: AppTheme.primaryTeal,
                  onTap: () => _promptAndPrintSerials(
                    [
                      {
                        'serial_no': sn,
                        'item_name': itemName,
                        'item_barcode': itemBarcode,
                        'price': itemPrice,
                      },
                    ],
                    fileTag: sn,
                  ),
                ),
                const SizedBox(width: 6),
                _buildCardIconButton(
                  icon: Icons.copy_rounded,
                  label: 'نسخ',
                  color: Colors.blueGrey.shade700,
                  onTap: () => _copyToClipboard(sn, label: 'السيريال'),
                ),
                const Spacer(),
                PopupMenuButton<String>(
                  tooltip: 'تغيير الحالة',
                  onSelected: (v) {
                    if (v == 'delete') {
                      _deleteSerial(row);
                    } else {
                      _updateSerialStatus(row, v);
                    }
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: _tint(stColor, 0.1),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'تغيير الحالة',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.bold,
                            color: stColor,
                          ),
                        ),
                        Icon(
                          Icons.arrow_drop_down_rounded,
                          size: 18,
                          color: stColor,
                        ),
                      ],
                    ),
                  ),
                  itemBuilder: (ctx) => [
                    ...['متاح', 'مباع', 'تالف', 'مرتجع'].map(
                      (st) => PopupMenuItem(
                        value: st,
                        child: Text(
                          st,
                          style: TextStyle(
                            fontWeight: st == status
                                ? FontWeight.bold
                                : FontWeight.normal,
                            color: _serialStatusColor(st),
                          ),
                        ),
                      ),
                    ),
                    const PopupMenuDivider(),
                    const PopupMenuItem(
                      value: 'delete',
                      child: Row(
                        children: [
                          Icon(
                            Icons.delete_outline_rounded,
                            size: 18,
                            color: AppTheme.dangerRed,
                          ),
                          SizedBox(width: 6),
                          Text(
                            'حذف السيريال',
                            style: TextStyle(color: AppTheme.dangerRed),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
// ===== نهاية المرحلة 4 من 6 =====
// =========================================================================
// الحوارات والنوافذ السفلية ومنتقي الأصناف ومحرر مقاس الملصق
// =========================================================================

Future<String?> _showBarcodeNotFoundDialog(
  BuildContext context,
  String scannedCode,
) {
  return showDialog<String>(
    context: context,
    builder: (ctx) => Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.search_off_rounded, color: AppTheme.dangerRed),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'الرمز غير مسجل',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'لم يتم العثور على صنف أو رقم تسلسلي مطابق للرمز الممسوح:',
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: _tint(AppTheme.primaryTeal, 0.08),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: _tint(AppTheme.primaryTeal, 0.25),
                ),
              ),
              child: SelectableText(
                scannedCode,
                textAlign: TextAlign.center,
                textDirection: TextDirection.ltr,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                  fontFamily: 'monospace',
                ),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              'يمكنك إنشاء صنف جديد بهذا الباركود مباشرة أو نسخ الرمز.',
              style: TextStyle(fontSize: 12.5, color: Colors.grey.shade600),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(null),
            child: const Text('إغلاق'),
          ),
          OutlinedButton.icon(
            onPressed: () => Navigator.of(ctx).pop('copy'),
            icon: const Icon(Icons.copy_rounded, size: 17),
            label: const Text('نسخ الرمز'),
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryTeal,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop('add'),
            icon: const Icon(Icons.add_box_rounded, size: 17),
            label: const Text('إضافة صنف'),
          ),
        ],
      ),
    ),
  );
}

Future<String?> _showItemQuickActionsModal(
  BuildContext context, {
  required _JsonMap item,
  String? matchedSerial,
  required bool canLocateInTable,
  required _ActiveCurrency currency,
}) {
  final name = _dlgItemName(item);
  final code = _dlgItemCode(item);
  final qty = _dlgItemQty(item);
  final unit = _dlgItemUnit(item);
  final sale = _dlgItemSale(item);
  final moneyDir = currency.symbol == '\$' ? TextDirection.ltr : TextDirection.rtl;

  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) {
      final isDark = Theme.of(ctx).brightness == Brightness.dark;
      final actions = <_QuickActionEntry>[
        _QuickActionEntry(
          value: 'print',
          icon: Icons.print_outlined,
          label: 'طباعة باركود الصنف',
          color: AppTheme.primaryTeal,
        ),
        if (matchedSerial != null && matchedSerial.isNotEmpty)
          _QuickActionEntry(
            value: 'print_serial',
            icon: Icons.qr_code_2_rounded,
            label: 'طباعة ملصق السيريال',
            color: Colors.teal.shade800,
          ),
        _QuickActionEntry(
          value: 'edit',
          icon: Icons.edit_outlined,
          label: 'تعديل بيانات الصنف',
          color: Colors.indigo.shade700,
        ),
        _QuickActionEntry(
          value: 'adjust',
          icon: Icons.tune_rounded,
          label: 'تسوية جردية',
          color: Colors.orange.shade800,
        ),
        _QuickActionEntry(
          value: 'transfer',
          icon: Icons.swap_horiz_rounded,
          label: 'تحويل مخزني',
          color: Colors.blueGrey.shade700,
        ),
        _QuickActionEntry(
          value: 'batch_sn',
          icon: Icons.library_add_rounded,
          label: 'توليد دفعة سيريالات',
          color: Colors.deepPurple.shade600,
        ),
        _QuickActionEntry(
          value: 'single_sn',
          icon: Icons.add_circle_outline_rounded,
          label: 'إضافة سيريال فردي',
          color: Colors.purple.shade700,
        ),
        if (code.isEmpty)
          _QuickActionEntry(
            value: 'generate_code',
            icon: Icons.auto_fix_high_rounded,
            label: 'توليد باركود للصنف',
            color: Colors.orange.shade900,
          )
        else
          _QuickActionEntry(
            value: 'copy_code',
            icon: Icons.copy_rounded,
            label: 'نسخ الباركود',
            color: Colors.grey.shade700,
          ),
        if (canLocateInTable)
          _QuickActionEntry(
            value: 'locate',
            icon: Icons.my_location_rounded,
            label: matchedSerial != null ? 'عرض السيريال في الجدول' : 'تحديد الصنف في القائمة',
            color: AppTheme.primaryTeal,
          ),
      ];

      return Directionality(
        textDirection: TextDirection.rtl,
        child: Container(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(ctx).size.height * 0.85,
          ),
          decoration: BoxDecoration(
            color: isDark ? Colors.grey.shade900 : Colors.white,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          ),
          child: SafeArea(
            top: false,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 42,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Colors.grey.shade400,
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: isDark
                          ? Colors.grey.shade800
                          : const Color(0xFFF3F8F8),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: _tint(AppTheme.primaryTeal, 0.3),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: _tint(AppTheme.primaryTeal, 0.14),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: const Icon(
                                Icons.check_circle_rounded,
                                color: AppTheme.primaryTeal,
                                size: 22,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    name,
                                    style: const TextStyle(
                                      fontSize: 15.5,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    code.isNotEmpty
                                        ? 'الباركود: $code'
                                        : 'بدون باركود مسجل',
                                    textDirection: code.isNotEmpty
                                        ? TextDirection.ltr
                                        : TextDirection.rtl,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: Colors.grey.shade600,
                                      fontFamily:
                                          code.isNotEmpty ? 'monospace' : null,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: _tint(Colors.indigo, 0.12),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                'الرصيد: ${_formatQtyValue(qty)} $unit',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.indigo.shade700,
                                ),
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: _tint(Colors.green.shade700, 0.12),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                currency.format(sale),
                                textDirection: moneyDir,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.green.shade700,
                                ),
                              ),
                            ),
                            if (matchedSerial != null &&
                                matchedSerial.isNotEmpty)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: _tint(AppTheme.primaryTeal, 0.15),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  'SN: $matchedSerial',
                                  textDirection: TextDirection.ltr,
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.bold,
                                    fontFamily: 'monospace',
                                    color: AppTheme.primaryTeal,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'إجراءات سريعة',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),
                  ...actions.map(
                    (act) => Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: InkWell(
                        onTap: () => Navigator.of(ctx).pop(act.value),
                        borderRadius: BorderRadius.circular(10),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: isDark
                                ? Colors.grey.shade800
                                : const Color(0xFFF7F9FA),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: isDark
                                  ? Colors.grey.shade700
                                  : Colors.grey.shade200,
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(act.icon, size: 20, color: act.color),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  act.label,
                                  style: const TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              Icon(
                                Icons.chevron_left_rounded,
                                size: 20,
                                color: Colors.grey.shade500,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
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

class _QuickActionEntry {
  final String value;
  final IconData icon;
  final String label;
  final Color color;

  const _QuickActionEntry({
    required this.value,
    required this.icon,
    required this.label,
    required this.color,
  });
}

class _InventoryItemPickerSheet extends StatefulWidget {
  final String title;
  final List<_JsonMap> items;
  final String initialLabelSummary;
  final Future<String> Function() getLabelSummary;
  final _ActiveCurrency currency;
  final Future<void> Function() onOpenLabelSettings;

  const _InventoryItemPickerSheet({
    required this.title,
    required this.items,
    required this.initialLabelSummary,
    required this.getLabelSummary,
    required this.currency,
    required this.onOpenLabelSettings,
  });

  @override
  State<_InventoryItemPickerSheet> createState() =>
      _InventoryItemPickerSheetState();
}

class _InventoryItemPickerSheetState extends State<_InventoryItemPickerSheet> {
  final _searchCtrl = TextEditingController();
  String _query = '';
  late String _labelSummary;

  @override
  void initState() {
    super.initState();
    _labelSummary = widget.initialLabelSummary;
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  List<_JsonMap> get _filtered {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return widget.items;
    return widget.items.where((it) {
      final hay =
          '${_dlgItemName(it)} ${_dlgItemCode(it)} ${_dlgItemSerial(it)} ${_dlgItemCategory(it)}'
              .toLowerCase();
      return hay.contains(q);
    }).toList();
  }

  Future<void> _openSettingsAndRefresh() async {
    await widget.onOpenLabelSettings();
    final updated = await widget.getLabelSummary();
    if (!mounted) return;
    setState(() => _labelSummary = updated);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final list = _filtered;
    final moneyDir =
        widget.currency.symbol == '\$' ? TextDirection.ltr : TextDirection.rtl;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Container(
        height: MediaQuery.of(context).size.height * 0.82,
        decoration: BoxDecoration(
          color: isDark ? Colors.grey.shade900 : Colors.white,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            children: [
              const SizedBox(height: 10),
              Container(
                width: 42,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.grey.shade400,
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 8, 6),
                child: Row(
                  children: [
                    const Icon(
                      Icons.qr_code_rounded,
                      color: AppTheme.primaryTeal,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        widget.title,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'إغلاق',
                      onPressed: () => Navigator.of(context).pop(null),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _searchCtrl,
                        onChanged: (v) => setState(() => _query = v),
                        decoration: InputDecoration(
                          hintText: 'ابحث باسم الصنف أو الباركود...',
                          prefixIcon: const Icon(Icons.search_rounded),
                          isDense: true,
                          filled: true,
                          fillColor: isDark
                              ? Colors.grey.shade800
                              : const Color(0xFFF3F6F8),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide.none,
                          ),
                          suffixIcon: _query.isNotEmpty
                              ? IconButton(
                                  icon:
                                      const Icon(Icons.close_rounded, size: 18),
                                  onPressed: () {
                                    _searchCtrl.clear();
                                    setState(() => _query = '');
                                  },
                                )
                              : null,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ActionChip(
                      avatar: const Icon(
                        Icons.straighten_rounded,
                        size: 16,
                        color: AppTheme.primaryTeal,
                      ),
                      label: Text(
                        _labelSummary,
                        style: const TextStyle(fontSize: 11.5),
                      ),
                      onPressed: _openSettingsAndRefresh,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              const Divider(height: 1),
              Expanded(
                child: list.isEmpty
                    ? Center(
                        child: Text(
                          'لا توجد أصناف مطابقة للبحث.',
                          style: TextStyle(color: Colors.grey.shade600),
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        itemCount: list.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 6),
                        itemBuilder: (ctx, i) {
                          final it = list[i];
                          final name = _dlgItemName(it);
                          final code = _dlgItemCode(it);
                          final qty = _dlgItemQty(it);
                          final unit = _dlgItemUnit(it);
                          final sale = _dlgItemSale(it);

                          return InkWell(
                            onTap: () => Navigator.of(ctx).pop(it),
                            borderRadius: BorderRadius.circular(12),
                            child: Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: isDark
                                    ? Colors.grey.shade800
                                    : const Color(0xFFF8FAFB),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: isDark
                                      ? Colors.grey.shade700
                                      : Colors.grey.shade200,
                                ),
                              ),
                              child: Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.all(8),
                                    decoration: BoxDecoration(
                                      color: _tint(AppTheme.primaryTeal, 0.12),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: const Icon(
                                      Icons.inventory_2_outlined,
                                      size: 20,
                                      color: AppTheme.primaryTeal,
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontWeight: FontWeight.bold,
                                            fontSize: 13.5,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          code.isNotEmpty
                                              ? code
                                              : 'بدون باركود (سيُستخدم معرف مؤقت)',
                                          textDirection: code.isNotEmpty
                                              ? TextDirection.ltr
                                              : TextDirection.rtl,
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            color: code.isNotEmpty
                                                ? Colors.grey.shade600
                                                : Colors.orange.shade800,
                                            fontFamily: code.isNotEmpty
                                                ? 'monospace'
                                                : null,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Column(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      Text(
                                        widget.currency.format(sale),
                                        textDirection: moneyDir,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 12.5,
                                          color: AppTheme.primaryTeal,
                                        ),
                                      ),
                                      Text(
                                        'رصيد: ${_formatQtyValue(qty)} $unit',
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: Colors.grey.shade600,
                                        ),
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
          ),
        ),
      ),
    );
  }
}

class _FakeBarcodePainter extends CustomPainter {
  final String data;
  const _FakeBarcodePainter(this.data);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = Colors.black;
    final seedStr = data.isEmpty ? 'ONYX-001' : data;
    int hash = 17;
    for (int i = 0; i < seedStr.length; i++) {
      hash = (hash * 31 + seedStr.codeUnitAt(i)) & 0x7FFFFFFF;
    }
    const totalUnits = 64;
    final unitW = size.width / totalUnits;
    int cursor = 0;
    while (cursor < totalUnits) {
      final isEdge = cursor < 3 || cursor >= totalUnits - 3;
      if (isEdge) {
        if (cursor % 2 == 0) {
          canvas.drawRect(
            Rect.fromLTWH(cursor * unitW, 0, unitW, size.height),
            paint,
          );
        }
        cursor++;
      } else {
        hash = (hash * 1103515245 + 12345) & 0x7FFFFFFF;
        final barW = (hash % 2) + 1;
        final spaceW = ((hash >> 3) % 2) + 1;
        if (cursor + barW <= totalUnits - 3) {
          canvas.drawRect(
            Rect.fromLTWH(cursor * unitW, 0, barW * unitW, size.height),
            paint,
          );
        }
        cursor += barW + spaceW;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _FakeBarcodePainter oldDelegate) =>
      oldDelegate.data != data;
}

class _LabelConfigEditor extends StatefulWidget {
  final _LabelPrintConfig config;
  final ValueChanged<_LabelPrintConfig> onChanged;
  final bool saveAsDefault;
  final ValueChanged<bool> onSaveAsDefaultChanged;
  final _ActiveCurrency currency;
  final String previewItemName;
  final String previewBarcode;
  final String previewSku;
  final double previewPrice;
  final bool previewIsSerial;

  const _LabelConfigEditor({
    required this.config,
    required this.onChanged,
    required this.saveAsDefault,
    required this.onSaveAsDefaultChanged,
    required this.currency,
    this.previewItemName = 'صنف تجريبي',
    this.previewBarcode = 'ONX-000101',
    this.previewSku = 'ONX-000101',
    this.previewPrice = 0.0,
    this.previewIsSerial = false,
  });

  @override
  State<_LabelConfigEditor> createState() => _LabelConfigEditorState();
}

class _LabelConfigEditorState extends State<_LabelConfigEditor> {
  late TextEditingController _widthCtrl;
  late TextEditingController _heightCtrl;

  @override
  void initState() {
    super.initState();
    _widthCtrl = TextEditingController(text: _formatMm(widget.config.widthMm));
    _heightCtrl =
        TextEditingController(text: _formatMm(widget.config.heightMm));
  }

  @override
  void didUpdateWidget(covariant _LabelConfigEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.config.presetId != widget.config.presetId &&
        widget.config.presetId == 'custom') {
      _widthCtrl.text = _formatMm(widget.config.widthMm);
      _heightCtrl.text = _formatMm(widget.config.heightMm);
    }
  }

  @override
  void dispose() {
    _widthCtrl.dispose();
    _heightCtrl.dispose();
    super.dispose();
  }

  void _selectPreset(_LabelPreset preset) {
    if (preset.id == 'custom') {
      final w = _parseDoubleSafe(
        _widthCtrl.text,
        fallback: widget.config.isA4Grid ? 50.0 : widget.config.widthMm,
      ).clamp(25.0, 210.0).toDouble();
      final h = _parseDoubleSafe(
        _heightCtrl.text,
        fallback: widget.config.isA4Grid ? 20.0 : widget.config.heightMm,
      ).clamp(12.0, 297.0).toDouble();
      _widthCtrl.text = _formatMm(w);
      _heightCtrl.text = _formatMm(h);
      widget.onChanged(
        widget.config.copyWith(
          presetId: 'custom',
          widthMm: w,
          heightMm: h,
          isA4Grid: false,
        ),
      );
      return;
    }

    widget.onChanged(
      widget.config.copyWith(
        presetId: preset.id,
        widthMm: preset.widthMm,
        heightMm: preset.heightMm,
        isA4Grid: preset.isA4Grid,
        a4Columns: preset.a4Columns,
        a4Rows: preset.a4Rows,
      ),
    );
  }

  void _applyCustomSize() {
    final w = _parseDoubleSafe(_widthCtrl.text, fallback: widget.config.widthMm)
        .clamp(25.0, 210.0)
        .toDouble();
    final h =
        _parseDoubleSafe(_heightCtrl.text, fallback: widget.config.heightMm)
            .clamp(12.0, 297.0)
            .toDouble();
    widget.onChanged(
      widget.config.copyWith(
        presetId: 'custom',
        widthMm: w,
        heightMm: h,
        isA4Grid: false,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cfg = widget.config;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final previewPrice = widget.previewPrice > 0
        ? widget.previewPrice
        : widget.currency.samplePreviewPrice;
    final priceText = widget.currency.format(previewPrice);
    final moneyDir =
        widget.currency.symbol == '\$' ? TextDirection.ltr : TextDirection.rtl;

    final ratio = cfg.isA4Grid
        ? ((210.0 - 16.0) / cfg.a4Columns) / ((297.0 - 26.0) / cfg.a4Rows)
        : (cfg.widthMm / cfg.heightMm);
    final clampedRatio = ratio.clamp(1.2, 3.2).toDouble();
    const previewWidth = 220.0;
    final previewHeight = (previewWidth / clampedRatio).clamp(68.0, 145.0).toDouble();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'مقاس الملصق',
          style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: _kLabelPresets.map((preset) {
            final selected = cfg.presetId == preset.id;
            return ChoiceChip(
              label: Text(
                preset.label,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: selected ? FontWeight.bold : FontWeight.normal,
                ),
              ),
              selected: selected,
              selectedColor: _tint(AppTheme.primaryTeal, 0.22),
              checkmarkColor: AppTheme.primaryTeal,
              onSelected: (_) => _selectPreset(preset),
            );
          }).toList(),
        ),
        if (cfg.presetId == 'custom') ...[
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _widthCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  textDirection: TextDirection.ltr,
                  decoration: const InputDecoration(
                    labelText: 'العرض (مم)',
                    helperText: '25 - 210',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (_) => _applyCustomSize(),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _heightCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  textDirection: TextDirection.ltr,
                  decoration: const InputDecoration(
                    labelText: 'الارتفاع (مم)',
                    helperText: '12 - 297',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (_) => _applyCustomSize(),
                ),
              ),
            ],
          ),
        ],
        if (cfg.isA4Grid) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: isDark ? Colors.grey.shade800 : const Color(0xFFF3F6F8),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'توزيع شبكة A4 (${cfg.a4Columns * cfg.a4Rows} ملصق في الصفحة)',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Text('الأعمدة:', style: TextStyle(fontSize: 12)),
                    const SizedBox(width: 6),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      onPressed: cfg.a4Columns > 2
                          ? () => widget.onChanged(
                                cfg.copyWith(a4Columns: cfg.a4Columns - 1),
                              )
                          : null,
                      icon: const Icon(Icons.remove_circle_outline, size: 20),
                    ),
                    Text(
                      '${cfg.a4Columns}',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      onPressed: cfg.a4Columns < 5
                          ? () => widget.onChanged(
                                cfg.copyWith(a4Columns: cfg.a4Columns + 1),
                              )
                          : null,
                      icon: const Icon(Icons.add_circle_outline, size: 20),
                    ),
                    const Spacer(),
                    const Text('الصفوف:', style: TextStyle(fontSize: 12)),
                    const SizedBox(width: 6),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      onPressed: cfg.a4Rows > 4
                          ? () => widget.onChanged(
                                cfg.copyWith(a4Rows: cfg.a4Rows - 1),
                              )
                          : null,
                      icon: const Icon(Icons.remove_circle_outline, size: 20),
                    ),
                    Text(
                      '${cfg.a4Rows}',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      onPressed: cfg.a4Rows < 12
                          ? () => widget.onChanged(
                                cfg.copyWith(a4Rows: cfg.a4Rows + 1),
                              )
                          : null,
                      icon: const Icon(Icons.add_circle_outline, size: 20),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 8),
        CheckboxListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          activeColor: AppTheme.primaryTeal,
          title: const Text(
            'تضمين ترويسة المتجر (أونكس نبراس)',
            style: TextStyle(fontSize: 12.5),
          ),
          value: cfg.includeHeader,
          onChanged: (v) =>
              widget.onChanged(cfg.copyWith(includeHeader: v == true)),
        ),
        CheckboxListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          activeColor: AppTheme.primaryTeal,
          title: const Text(
            'تضمين رمز الصنف (SKU)',
            style: TextStyle(fontSize: 12.5),
          ),
          value: cfg.includeSku,
          onChanged: (v) =>
              widget.onChanged(cfg.copyWith(includeSku: v == true)),
        ),
        CheckboxListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          activeColor: AppTheme.primaryTeal,
          title: Text(
            'تضمين سعر البيع (${widget.currency.displaySymbol})',
            style: const TextStyle(fontSize: 12.5),
          ),
          value: cfg.includePrice,
          onChanged: (v) =>
              widget.onChanged(cfg.copyWith(includePrice: v == true)),
        ),
        const SizedBox(height: 8),
        const Text(
          'معاينة تقريبية للملصق',
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 6),
        Center(
          child: Container(
            width: previewWidth,
            height: previewHeight,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: Colors.grey.shade500, width: 1.2),
              boxShadow: [
                BoxShadow(
                  color: _tint(Colors.black, 0.06),
                  blurRadius: 6,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                if (cfg.includeHeader)
                  const Text(
                    'أونكس نبراس',
                    style: TextStyle(
                      fontSize: 8.5,
                      fontWeight: FontWeight.bold,
                      color: Colors.black87,
                    ),
                  ),
                Text(
                  widget.previewItemName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.bold,
                    color: Colors.black,
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: SizedBox(
                      width: double.infinity,
                      child: CustomPaint(
                        painter: _FakeBarcodePainter(widget.previewBarcode),
                      ),
                    ),
                  ),
                ),
                Text(
                  widget.previewIsSerial
                      ? 'SN: ${widget.previewBarcode}'
                      : widget.previewBarcode,
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.bold,
                    fontFamily: 'monospace',
                    color: Colors.black,
                  ),
                ),
                if (cfg.includeSku || cfg.includePrice)
                  Row(
                    mainAxisAlignment: cfg.includeSku && cfg.includePrice
                        ? MainAxisAlignment.spaceBetween
                        : MainAxisAlignment.center,
                    children: [
                      if (cfg.includeSku && widget.previewSku.isNotEmpty)
                        Flexible(
                          child: Text(
                            'SKU: ${widget.previewSku}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textDirection: TextDirection.ltr,
                            style: const TextStyle(
                              fontSize: 8,
                              color: Colors.black87,
                            ),
                          ),
                        ),
                      if (cfg.includeSku && cfg.includePrice)
                        const SizedBox(width: 6),
                      if (cfg.includePrice)
                        Text(
                          priceText,
                          textDirection: moneyDir,
                          style: const TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.bold,
                            color: Colors.black,
                          ),
                        ),
                    ],
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 4),
        Center(
          child: Text(
            'المقاس: ${cfg.displaySummary}${_isValidEan13(widget.previewBarcode) ? ' | EAN-13' : ' | Code128'}',
            style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
          ),
        ),
        const SizedBox(height: 4),
        SwitchListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          activeTrackColor: _tint(AppTheme.primaryTeal, 0.5),
          activeThumbColor: AppTheme.primaryTeal,
          title: const Text(
            'حفظ كإعداد افتراضي للطباعة القادمة',
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
          ),
          value: widget.saveAsDefault,
          onChanged: widget.onSaveAsDefaultChanged,
        ),
      ],
    );
  }
}

class _SerialLabelPrintDialog extends StatefulWidget {
  final String title;
  final String confirmLabel;
  final int labelCount;
  final _LabelPrintConfig initialConfig;
  final bool defaultSaveAsDefault;
  final _ActiveCurrency currency;

  const _SerialLabelPrintDialog({
    required this.title,
    required this.confirmLabel,
    required this.labelCount,
    required this.initialConfig,
    this.defaultSaveAsDefault = false,
    required this.currency,
  });

  @override
  State<_SerialLabelPrintDialog> createState() =>
      _SerialLabelPrintDialogState();
}

class _SerialLabelPrintDialogState extends State<_SerialLabelPrintDialog> {
  late _LabelPrintConfig _config;
  late bool _saveAsDefault;

  @override
  void initState() {
    super.initState();
    _config = widget.initialConfig;
    _saveAsDefault = widget.defaultSaveAsDefault;
  }

  @override
  Widget build(BuildContext context) {
    final isSettingsOnly = widget.labelCount <= 0;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: Text(
          widget.title,
          style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.bold),
        ),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: _tint(AppTheme.primaryTeal, 0.08),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    isSettingsOnly
                        ? 'اضبط مقاس الورق وتفاصيل الملصق الافتراضية لجميع عمليات الطباعة.'
                        : 'عدد الملصقات المحددة للطباعة: ${widget.labelCount} ملصق',
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.primaryTeal,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                _LabelConfigEditor(
                  config: _config,
                  onChanged: (c) => setState(() => _config = c),
                  saveAsDefault: _saveAsDefault,
                  onSaveAsDefaultChanged: (v) =>
                      setState(() => _saveAsDefault = v),
                  currency: widget.currency,
                  previewItemName: 'جهاز / صنف تجريبي',
                  previewBarcode: isSettingsOnly ? 'ONX-000101' : 'SN-2027-0001',
                  previewSku: 'ONX-000101',
                  previewPrice: widget.currency.samplePreviewPrice,
                  previewIsSerial: !isSettingsOnly,
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(null),
            child: const Text('إلغاء'),
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryTeal,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(context).pop(
              _SerialPrintRequest(
                config: _config,
                saveAsDefault: isSettingsOnly ? true : _saveAsDefault,
              ),
            ),
            icon: Icon(
              isSettingsOnly ? Icons.save_outlined : Icons.print_rounded,
              size: 18,
            ),
            label: Text(widget.confirmLabel),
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
  final _LabelPrintConfig initialConfig;
  final _ActiveCurrency currency;

  const _BarcodePrintDialog({
    required this.itemName,
    required this.barcodeValue,
    required this.itemSerial,
    required this.availableSerials,
    required this.initialConfig,
    required this.currency,
  });

  @override
  State<_BarcodePrintDialog> createState() => _BarcodePrintDialogState();
}

class _BarcodePrintDialogState extends State<_BarcodePrintDialog> {
  final _countCtrl = TextEditingController(text: '1');
  late _LabelPrintConfig _config;
  bool _saveAsDefault = false;
  bool _printSerials = false;
  bool _includeItemSerial = false;
  final Set<String> _selectedSerials = {};

  @override
  void initState() {
    super.initState();
    _config = widget.initialConfig;
    _includeItemSerial = widget.itemSerial.isNotEmpty;
    if (widget.availableSerials.isNotEmpty) {
      _selectedSerials.addAll(widget.availableSerials.take(50));
    }
  }

  @override
  void dispose() {
    _countCtrl.dispose();
    super.dispose();
  }

  void _setCount(int value) {
    final safe = value.clamp(1, 200).toInt();
    setState(() {
      _countCtrl.text = '$safe';
    });
  }

  void _submit() {
    if (_printSerials) {
      if (_selectedSerials.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            backgroundColor: AppTheme.dangerRed,
            content: Text('اختر رقماً تسلسلياً واحداً على الأقل للطباعة.'),
          ),
        );
        return;
      }
      final ordered = widget.availableSerials
          .where(_selectedSerials.contains)
          .take(200)
          .toList();
      Navigator.of(context).pop(
        _BarcodePrintRequest(
          printSerials: true,
          count: ordered.length,
          includeItemSerial: false,
          serials: ordered,
          config: _config,
          saveAsDefault: _saveAsDefault,
        ),
      );
      return;
    }

    final parsed = _parseIntSafe(_countCtrl.text, fallback: 1);
    final safeCount = parsed.clamp(1, 200).toInt();
    Navigator.of(context).pop(
      _BarcodePrintRequest(
        printSerials: false,
        count: safeCount,
        includeItemSerial: _includeItemSerial && widget.itemSerial.isNotEmpty,
        serials: const [],
        config: _config,
        saveAsDefault: _saveAsDefault,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasSerialList = widget.availableSerials.isNotEmpty;
    final previewCode = _printSerials && _selectedSerials.isNotEmpty
        ? widget.availableSerials.firstWhere(
            _selectedSerials.contains,
            orElse: () => widget.barcodeValue,
          )
        : widget.barcodeValue;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: const Text(
          'طباعة ملصقات الباركود',
          style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.bold),
        ),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: _tint(AppTheme.primaryTeal, 0.08),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.itemName,
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 14,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        widget.barcodeValue,
                        textDirection: TextDirection.ltr,
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.grey.shade700,
                          fontFamily: 'monospace',
                        ),
                      ),
                    ],
                  ),
                ),
                if (hasSerialList) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    children: [
                      ChoiceChip(
                        label: const Text('باركود الصنف'),
                        selected: !_printSerials,
                        selectedColor: _tint(AppTheme.primaryTeal, 0.22),
                        onSelected: (_) =>
                            setState(() => _printSerials = false),
                      ),
                      ChoiceChip(
                        label: Text(
                          'الأرقام التسلسلية (${widget.availableSerials.length})',
                        ),
                        selected: _printSerials,
                        selectedColor: _tint(AppTheme.primaryTeal, 0.22),
                        onSelected: (_) => setState(() => _printSerials = true),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 10),
                if (!_printSerials) ...[
                  TextField(
                    controller: _countCtrl,
                    keyboardType: TextInputType.number,
                    textDirection: TextDirection.ltr,
                    decoration: const InputDecoration(
                      labelText: 'عدد النسخ المطلوب طباعتها',
                      helperText: 'الحد المسموح من 1 إلى 200 ملصق',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [1, 5, 10, 20, 50]
                        .map(
                          (n) => ActionChip(
                            label: Text('$n نسخة'),
                            onPressed: () => _setCount(n),
                          ),
                        )
                        .toList(),
                  ),
                  if (widget.itemSerial.isNotEmpty)
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      activeColor: AppTheme.primaryTeal,
                      title: Text(
                        'طباعة سيريال الصنف (${widget.itemSerial})',
                        style: const TextStyle(fontSize: 12.5),
                      ),
                      value: _includeItemSerial,
                      onChanged: (v) =>
                          setState(() => _includeItemSerial = v == true),
                    ),
                ] else ...[
                  Row(
                    children: [
                      Text(
                        'المحدد: ${_selectedSerials.length} / ${widget.availableSerials.length}',
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const Spacer(),
                      TextButton(
                        onPressed: () => setState(() {
                          _selectedSerials
                            ..clear()
                            ..addAll(widget.availableSerials.take(200));
                        }),
                        child: const Text('تحديد الكل'),
                      ),
                      TextButton(
                        onPressed: () =>
                            setState(() => _selectedSerials.clear()),
                        child: const Text('إلغاء الكل'),
                      ),
                    ],
                  ),
                  Container(
                    constraints: const BoxConstraints(maxHeight: 150),
                    decoration: BoxDecoration(
                      border: Border.all(color: Colors.grey.shade300),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: widget.availableSerials.length,
                      itemBuilder: (ctx, i) {
                        final sn = widget.availableSerials[i];
                        final checked = _selectedSerials.contains(sn);
                        return CheckboxListTile(
                          dense: true,
                          controlAffinity: ListTileControlAffinity.leading,
                          activeColor: AppTheme.primaryTeal,
                          value: checked,
                          title: Text(
                            sn,
                            textDirection: TextDirection.ltr,
                            style: const TextStyle(
                              fontSize: 12,
                              fontFamily: 'monospace',
                            ),
                          ),
                          onChanged: (v) {
                            setState(() {
                              if (v == true) {
                                _selectedSerials.add(sn);
                              } else {
                                _selectedSerials.remove(sn);
                              }
                            });
                          },
                        );
                      },
                    ),
                  ),
                ],
                const Divider(height: 20),
                _LabelConfigEditor(
                  config: _config,
                  onChanged: (c) => setState(() => _config = c),
                  saveAsDefault: _saveAsDefault,
                  onSaveAsDefaultChanged: (v) =>
                      setState(() => _saveAsDefault = v),
                  currency: widget.currency,
                  previewItemName: widget.itemName,
                  previewBarcode: previewCode,
                  previewSku: widget.barcodeValue,
                  previewPrice: widget.currency.samplePreviewPrice,
                  previewIsSerial: _printSerials,
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(null),
            child: const Text('إلغاء'),
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryTeal,
              foregroundColor: Colors.white,
            ),
            onPressed: _submit,
            icon: const Icon(Icons.print_rounded, size: 18),
            label: Text(
              _printSerials
                  ? 'طباعة (${_selectedSerials.length})'
                  : 'طباعة',
            ),
          ),
        ],
      ),
    );
  }
}
// ===== نهاية المرحلة 5 من 6 =====
// =========================================================================
// حوارات الإضافة/التعديل، المستودعات، التسويات، التحويلات، والأرقام التسلسلية
// =========================================================================

Future<String> _nextInventoryRefNoDb(
  DatabaseExecutor db,
  String table,
  String prefix,
) async {
  final rows = await db.rawQuery('SELECT COALESCE(MAX(id), 0) AS m FROM $table');
  final maxId = rows.isEmpty ? 0 : ((rows.first['m'] as num?)?.toInt() ?? 0);
  final seq = (maxId + 1).toString().padLeft(4, '0');
  return '$prefix-${_formatDateCompact(DateTime.now())}-$seq';
}

Widget _buildLabeledDropdown<T>({
  required String label,
  required IconData icon,
  required T value,
  required List<DropdownMenuItem<T>> items,
  required ValueChanged<T?>? onChanged,
  String? helperText,
}) {
  return InputDecorator(
    decoration: InputDecoration(
      labelText: label,
      helperText: helperText,
      prefixIcon: Icon(icon, size: 20),
      border: const OutlineInputBorder(),
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    ),
    child: DropdownButtonHideUnderline(
      child: DropdownButton<T>(
        value: value,
        isExpanded: true,
        isDense: true,
        items: items,
        onChanged: onChanged,
      ),
    ),
  );
}

// =========================================================================
// 1. حوار إضافة / تعديل صنف
// =========================================================================
class _ItemFormDialog extends StatefulWidget {
  final _JsonMap? existing;
  final List<String> warehouses;
  final String? initialBarcode;
  final _ActiveCurrency currency;

  const _ItemFormDialog({
    required this.existing,
    required this.warehouses,
    this.initialBarcode,
    required this.currency,
  });

  @override
  State<_ItemFormDialog> createState() => _ItemFormDialogState();
}

class _ItemFormDialogState extends State<_ItemFormDialog> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _barcodeCtrl = TextEditingController();
  final _serialCtrl = TextEditingController();
  final _categoryCtrl = TextEditingController();
  final _unitCtrl = TextEditingController();
  final _costCtrl = TextEditingController();
  final _saleCtrl = TextEditingController();
  final _qtyCtrl = TextEditingController();
  final _minQtyCtrl = TextEditingController();

  late String _selectedWarehouse;
  bool _saving = false;
  bool _generatingCode = false;

  bool get _isEdit => widget.existing != null;

  static const List<String> _commonUnits = [
    'حبة',
    'قطعة',
    'كرتون',
    'علبة',
    'طقم',
    'متر',
    'كيلو',
    'درزن',
  ];

  @override
  void initState() {
    super.initState();
    final whList = widget.warehouses.isNotEmpty
        ? widget.warehouses
        : const ['المستودع الرئيسي'];

    if (_isEdit) {
      final ex = widget.existing!;
      _nameCtrl.text = _dlgItemName(ex);
      _barcodeCtrl.text = _dlgItemCode(ex);
      _serialCtrl.text = _dlgItemSerial(ex);
      _categoryCtrl.text = _dlgItemCategory(ex);
      _unitCtrl.text = _dlgItemUnit(ex);
      final cost = _dlgItemCost(ex);
      final sale = _dlgItemSale(ex);
      final qty = _dlgItemQty(ex);
      final minQty = _dlgItemMinQty(ex);
      _costCtrl.text = cost == 0 ? '0' : '${_numOrInt(cost)}';
      _saleCtrl.text = sale == 0 ? '0' : '${_numOrInt(sale)}';
      _qtyCtrl.text = _formatQtyValue(qty);
      _minQtyCtrl.text = _formatQtyValue(minQty);
      final existingWh = _dlgItemWarehouse(ex);
      _selectedWarehouse = whList.contains(existingWh) ? existingWh : whList.first;
    } else {
      _barcodeCtrl.text = (widget.initialBarcode ?? '').trim();
      _categoryCtrl.text = 'عام';
      _unitCtrl.text = 'حبة';
      _costCtrl.text = '0';
      _saleCtrl.text = '0';
      _qtyCtrl.text = '0';
      _minQtyCtrl.text = '15';
      _selectedWarehouse = whList.first;
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _barcodeCtrl.dispose();
    _serialCtrl.dispose();
    _categoryCtrl.dispose();
    _unitCtrl.dispose();
    _costCtrl.dispose();
    _saleCtrl.dispose();
    _qtyCtrl.dispose();
    _minQtyCtrl.dispose();
    super.dispose();
  }

  void _showError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: AppTheme.dangerRed,
        content: Text(message),
      ),
    );
  }

  Future<void> _scanBarcodeIntoField() async {
    final code = await BarcodeScannerSheet.scan(context);
    if (!mounted || code == null || code.trim().isEmpty) return;
    setState(() {
      _barcodeCtrl.text = code.trim();
    });
  }

  Future<void> _scanSerialIntoField() async {
    final code = await BarcodeScannerSheet.scan(context);
    if (!mounted || code == null || code.trim().isEmpty) return;
    setState(() {
      _serialCtrl.text = code.trim();
    });
  }

  Future<void> _autoGenerateBarcode({bool ean13 = false}) async {
    if (_generatingCode) return;
    setState(() => _generatingCode = true);
    try {
      final db = await DbHelper.instance.database;
      await _ensureInventoryTablesDb(db);
      final code = await _generateUniqueBarcodeDb(db, ean13: ean13);
      if (!mounted) return;
      setState(() {
        _barcodeCtrl.text = code;
      });
    } catch (e) {
      _showError('تعذر توليد الباركود: $e');
    } finally {
      if (mounted) setState(() => _generatingCode = false);
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;

    final name = _nameCtrl.text.trim();
    final barcode = _barcodeCtrl.text.trim();
    final serial = _serialCtrl.text.trim();
    final category = _categoryCtrl.text.trim().isEmpty
        ? 'عام'
        : _categoryCtrl.text.trim();
    final unit = _unitCtrl.text.trim().isEmpty ? 'حبة' : _unitCtrl.text.trim();
    final cost = _parseDoubleSafe(_costCtrl.text, fallback: 0.0);
    final sale = _parseDoubleSafe(_saleCtrl.text, fallback: 0.0);
    final qty = _parseDoubleSafe(_qtyCtrl.text, fallback: 0.0);
    final minQtyRaw = _parseDoubleSafe(_minQtyCtrl.text, fallback: 15.0);
    final minQty = minQtyRaw <= 0 ? 15.0 : minQtyRaw;

    if (cost < 0 || sale < 0 || qty < 0) {
      _showError('القيم المالية والكمية يجب أن تكون صفراً أو أكثر.');
      return;
    }
    if (barcode.isNotEmpty && !_asciiBarcodeRegex.hasMatch(barcode)) {
      _showError('الباركود يجب أن يحتوي على رموز إنجليزية/رقمية بدون مسافات.');
      return;
    }

    setState(() => _saving = true);

    try {
      final db = await DbHelper.instance.database;
      await _ensureInventoryTablesDb(db);

      await db.transaction((txn) async {
        final cols = await _readTableColumns(txn, 'items');
        if (cols.isEmpty) {
          throw StateError('تعذر قراءة أعمدة جدول الأصناف.');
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
        final minQtyCol = _pickColumn(cols, ['min_qty', 'reorder_level']);
        final whCol = _pickColumn(cols, ['warehouse', 'warehouse_name']);

        final existingId =
            (_isEdit && cols.contains('id')) ? widget.existing!['id'] : null;
        final oldName = _isEdit ? _dlgItemName(widget.existing!) : '';
        final oldBarcode = _isEdit ? _dlgItemCode(widget.existing!) : '';
        final oldTotalQty = _isEdit ? _dlgItemQty(widget.existing!) : 0.0;

        if (barcode.isNotEmpty) {
          final Iterable<dynamic> rawAllItems = await txn.query('items');
          final hasDuplicate = rawAllItems.whereType().any((row) {
            final rowMap = _JsonMap.from(row);
            if (_isEdit &&
                existingId != null &&
                cols.contains('id') &&
                rowMap['id'] == existingId) {
              return false;
            }
            if (_isEdit &&
                existingId == null &&
                oldBarcode.isNotEmpty &&
                _dlgItemCode(rowMap).toLowerCase() ==
                    oldBarcode.toLowerCase()) {
              return false;
            }
            if (_isEdit &&
                existingId == null &&
                oldBarcode.isEmpty &&
                _dlgItemName(rowMap).toLowerCase() == oldName.toLowerCase()) {
              return false;
            }
            final rowCode = _dlgItemCode(rowMap).toLowerCase();
            return rowCode.isNotEmpty && rowCode == barcode.toLowerCase();
          });

          if (hasDuplicate) {
            throw StateError('الباركود "$barcode" مسجل مسبقاً لصنف آخر.');
          }
        }

        final _SqlRow data = {};
        if (nameCol.isNotEmpty) data[nameCol] = name;
        if (codeCol.isNotEmpty) data[codeCol] = barcode;
        if (serialCol.isNotEmpty) data[serialCol] = serial;
        if (catCol.isNotEmpty) data[catCol] = category;
        if (unitCol.isNotEmpty) data[unitCol] = unit;
        if (costCol.isNotEmpty) data[costCol] = _numOrInt(cost);
        if (saleCol.isNotEmpty) data[saleCol] = _numOrInt(sale);
        if (qtyCol.isNotEmpty) data[qtyCol] = _numOrInt(qty);
        if (minQtyCol.isNotEmpty) data[minQtyCol] = _numOrInt(minQty);
        if (whCol.isNotEmpty) data[whCol] = _selectedWarehouse;

        if (_isEdit) {
          final whereEntry = _resolveItemWhereKey(
            cols,
            widget.existing!,
            nameCol: nameCol,
            codeCol: codeCol,
          );
          if (whereEntry == null) {
            throw StateError('تعذر تحديد مفتاح الصنف للتعديل.');
          }

          await txn.update(
            'items',
            data,
            where: '${whereEntry.key} = ?',
            whereArgs: [whereEntry.value],
          );

          final lookupBarcode = oldBarcode.isNotEmpty ? oldBarcode : barcode;
          final wsRows = existingId != null
              ? await txn.query(
                  'warehouse_stock',
                  where: 'item_id = ?',
                  whereArgs: [existingId],
                )
              : (oldBarcode.isNotEmpty
                  ? await txn.query(
                      'warehouse_stock',
                      where: 'LOWER(item_barcode) = LOWER(?)',
                      whereArgs: [oldBarcode],
                    )
                  : await txn.query(
                      'warehouse_stock',
                      where: 'LOWER(item_name) = LOWER(?)',
                      whereArgs: [oldName],
                    ));

          final whCount = wsRows.length;
          if (whCount <= 1) {
            await _upsertWarehouseStockQtyDb(
              txn,
              itemId: existingId,
              itemBarcode: barcode,
              itemName: name,
              warehouseName: whCount == 1
                  ? ('${wsRows.first['warehouse_name'] ?? _selectedWarehouse}'
                      .trim())
                  : _selectedWarehouse,
              qty: qty,
            );
          } else {
            final delta = qty - oldTotalQty;
            if (delta.abs() > 0.0001) {
              final currentInSelected = await _readWarehouseStockQtyDb(
                    txn,
                    itemId: existingId,
                    itemBarcode: lookupBarcode,
                    itemName: oldName,
                    warehouseName: _selectedWarehouse,
                  ) ??
                  0.0;
              final updatedWhQty =
                  (currentInSelected + delta).clamp(0.0, 1e12).toDouble();
              await _upsertWarehouseStockQtyDb(
                txn,
                itemId: existingId,
                itemBarcode: barcode,
                itemName: name,
                warehouseName: _selectedWarehouse,
                qty: updatedWhQty,
              );
            }
          }

          // مزامنة الاسم والباركود مع warehouse_stock وitem_serials
          if (barcode != oldBarcode || name != oldName) {
            if (existingId != null) {
              await txn.update(
                'warehouse_stock',
                {'item_barcode': barcode, 'item_name': name},
                where: 'item_id = ?',
                whereArgs: [existingId],
              );
              await txn.update(
                'item_serials',
                {'item_barcode': barcode, 'item_name': name},
                where: 'item_id = ?',
                whereArgs: [existingId],
              );
            } else if (oldBarcode.isNotEmpty) {
              await txn.update(
                'warehouse_stock',
                {'item_barcode': barcode, 'item_name': name},
                where: 'LOWER(item_barcode) = LOWER(?)',
                whereArgs: [oldBarcode],
              );
              await txn.update(
                'item_serials',
                {'item_barcode': barcode, 'item_name': name},
                where: 'LOWER(item_barcode) = LOWER(?)',
                whereArgs: [oldBarcode],
              );
            } else {
              await txn.update(
                'warehouse_stock',
                {'item_barcode': barcode, 'item_name': name},
                where: 'LOWER(item_name) = LOWER(?)',
                whereArgs: [oldName],
              );
              await txn.update(
                'item_serials',
                {'item_barcode': barcode, 'item_name': name},
                where: 'LOWER(item_name) = LOWER(?)',
                whereArgs: [oldName],
              );
            }
          }

          // تمرير تعديل الباركود أيضاً إلى جدول invoice_items إن وُجد
          if (barcode != oldBarcode) {
            final invCols = await _readTableColumns(txn, 'invoice_items');
            if (invCols.isNotEmpty) {
              final invCodeCol = _pickColumn(
                invCols,
                ['item_barcode', 'barcode', 'code'],
              );
              final invItemIdCol = _pickColumn(invCols, ['item_id']);
              final invNameCol = _pickColumn(invCols, ['item_name', 'name']);

              if (invCodeCol.isNotEmpty) {
                if (invItemIdCol.isNotEmpty && existingId != null) {
                  await txn.update(
                    'invoice_items',
                    {invCodeCol: barcode},
                    where: '$invItemIdCol = ?',
                    whereArgs: [existingId],
                  );
                } else if (oldBarcode.isNotEmpty) {
                  await txn.update(
                    'invoice_items',
                    {invCodeCol: barcode},
                    where: 'LOWER($invCodeCol) = LOWER(?)',
                    whereArgs: [oldBarcode],
                  );
                } else if (invNameCol.isNotEmpty && oldName.isNotEmpty) {
                  await txn.update(
                    'invoice_items',
                    {invCodeCol: barcode},
                    where: 'LOWER($invNameCol) = LOWER(?)',
                    whereArgs: [oldName],
                  );
                }
              }
            }
          }

          if (qtyCol.isNotEmpty) {
            final syncedTotal = await _sumWarehouseStockForItemDb(
              txn,
              itemId: existingId,
              itemBarcode: barcode,
              itemName: name,
            );
            await txn.update(
              'items',
              {qtyCol: _numOrInt(syncedTotal)},
              where: '${whereEntry.key} = ?',
              whereArgs: [whereEntry.value],
            );
          }
        } else {
          final insertedId = await txn.insert('items', data);
          await _upsertWarehouseStockQtyDb(
            txn,
            itemId: cols.contains('id') ? insertedId : null,
            itemBarcode: barcode,
            itemName: name,
            warehouseName: _selectedWarehouse,
            qty: qty,
          );
        }
      });

      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      final msg = e is StateError ? e.message : 'تعذر حفظ بيانات الصنف: $e';
      _showError(msg);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final whList = widget.warehouses.isNotEmpty
        ? widget.warehouses
        : const ['المستودع الرئيسي'];
    final sym = widget.currency.displaySymbol;
    final costPreview = _parseDoubleSafe(_costCtrl.text, fallback: 0.0);
    final salePreview = _parseDoubleSafe(_saleCtrl.text, fallback: 0.0);
    final profit = salePreview - costPreview;
    final marginPct = salePreview > 0 ? (profit / salePreview) * 100.0 : 0.0;
    final moneyDir =
        widget.currency.symbol == '\$' ? TextDirection.ltr : TextDirection.rtl;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: Row(
          children: [
            Icon(
              _isEdit ? Icons.edit_note_rounded : Icons.add_box_rounded,
              color: AppTheme.primaryTeal,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                _isEdit ? 'تعديل بيانات الصنف' : 'إضافة صنف جديد',
                style: const TextStyle(
                  fontSize: 16.5,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: 440,
          child: Form(
            key: _formKey,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextFormField(
                    controller: _nameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'اسم الصنف *',
                      prefixIcon: Icon(Icons.inventory_2_outlined),
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    validator: (v) => (v == null || v.trim().isEmpty)
                        ? 'أدخل اسم الصنف'
                        : null,
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _barcodeCtrl,
                    textDirection: TextDirection.ltr,
                    decoration: InputDecoration(
                      labelText: 'الباركود (SKU / EAN-13)',
                      prefixIcon: const Icon(Icons.qr_code_rounded),
                      border: const OutlineInputBorder(),
                      isDense: true,
                      suffixIcon: IconButton(
                        tooltip: 'مسح بالكاميرا',
                        onPressed: _scanBarcodeIntoField,
                        icon: const Icon(
                          Icons.qr_code_scanner_rounded,
                          color: AppTheme.primaryTeal,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      ActionChip(
                        avatar: _generatingCode
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.auto_fix_high_rounded, size: 16),
                        label: const Text(
                          'توليد ONX',
                          style: TextStyle(fontSize: 11.5),
                        ),
                        onPressed: _generatingCode
                            ? null
                            : () => _autoGenerateBarcode(ean13: false),
                      ),
                      ActionChip(
                        avatar: const Icon(Icons.view_week_rounded, size: 16),
                        label: const Text(
                          'توليد EAN-13',
                          style: TextStyle(fontSize: 11.5),
                        ),
                        onPressed: _generatingCode
                            ? null
                            : () => _autoGenerateBarcode(ean13: true),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _serialCtrl,
                    textDirection: TextDirection.ltr,
                    decoration: InputDecoration(
                      labelText: 'رقم تسلسلي أساسي / IMEI (اختياري)',
                      prefixIcon: const Icon(Icons.tag_rounded),
                      border: const OutlineInputBorder(),
                      isDense: true,
                      suffixIcon: IconButton(
                        tooltip: 'مسح بالكاميرا',
                        onPressed: _scanSerialIntoField,
                        icon: const Icon(
                          Icons.qr_code_scanner_rounded,
                          color: AppTheme.primaryTeal,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _categoryCtrl,
                          decoration: const InputDecoration(
                            labelText: 'الفئة / المجموعة',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextFormField(
                          controller: _unitCtrl,
                          decoration: InputDecoration(
                            labelText: 'الوحدة',
                            border: const OutlineInputBorder(),
                            isDense: true,
                            suffixIcon: PopupMenuButton<String>(
                              tooltip: 'اختر وحدة جاهزة',
                              icon: const Icon(Icons.arrow_drop_down_rounded),
                              onSelected: (u) =>
                                  setState(() => _unitCtrl.text = u),
                              itemBuilder: (ctx) => _commonUnits
                                  .map(
                                    (u) => PopupMenuItem(
                                      value: u,
                                      child: Text(u),
                                    ),
                                  )
                                  .toList(),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _costCtrl,
                          textDirection: TextDirection.ltr,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: InputDecoration(
                            labelText: 'سعر التكلفة ($sym)',
                            border: const OutlineInputBorder(),
                            isDense: true,
                          ),
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextFormField(
                          controller: _saleCtrl,
                          textDirection: TextDirection.ltr,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: InputDecoration(
                            labelText: 'سعر البيع ($sym)',
                            border: const OutlineInputBorder(),
                            isDense: true,
                          ),
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                    ],
                  ),
                  if (costPreview > 0 || salePreview > 0) ...[
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: profit >= 0
                            ? _tint(Colors.green.shade700, 0.08)
                            : _tint(AppTheme.dangerRed, 0.08),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'هامش الربح المتوقع:',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: Colors.grey.shade800,
                            ),
                          ),
                          Text(
                            '${widget.currency.format(profit)} (${marginPct.toStringAsFixed(1)}%)',
                            textDirection: moneyDir,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: profit >= 0
                                  ? Colors.green.shade800
                                  : AppTheme.dangerRed,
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
                          controller: _qtyCtrl,
                          textDirection: TextDirection.ltr,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: InputDecoration(
                            labelText:
                                _isEdit ? 'الرصيد الإجمالي' : 'الرصيد الافتتاحي',
                            border: const OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextFormField(
                          controller: _minQtyCtrl,
                          textDirection: TextDirection.ltr,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: const InputDecoration(
                            labelText: 'حد إعادة الطلب',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  _buildLabeledDropdown<String>(
                    label: _isEdit ? 'المستودع الافتراضي' : 'إيداع في المستودع',
                    icon: Icons.warehouse_outlined,
                    value: _selectedWarehouse,
                    helperText: _isEdit
                        ? 'عند وجود الصنف بعدة مستودعات يُضاف فرق الكمية هنا.'
                        : null,
                    items: whList
                        .map(
                          (w) => DropdownMenuItem<String>(
                            value: w,
                            child: Text(w, overflow: TextOverflow.ellipsis),
                          ),
                        )
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setState(() => _selectedWarehouse = v);
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.of(context).pop(false),
            child: const Text('إلغاء'),
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryTeal,
              foregroundColor: Colors.white,
            ),
            onPressed: _saving ? null : _save,
            icon: _saving
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.save_rounded, size: 18),
            label: Text(_isEdit ? 'حفظ التعديلات' : 'إضافة الصنف'),
          ),
        ],
      ),
    );
  }
}

// =========================================================================
// 2. حوار إضافة / تعديل مستودع
// =========================================================================
class _WarehouseFormDialog extends StatefulWidget {
  final _JsonMap? existing;

  const _WarehouseFormDialog({this.existing});

  @override
  State<_WarehouseFormDialog> createState() => _WarehouseFormDialogState();
}

class _WarehouseFormDialogState extends State<_WarehouseFormDialog> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _locationCtrl = TextEditingController();
  final _managerCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  bool _saving = false;

  bool get _isEdit => widget.existing != null;
  bool get _isMain =>
      _isEdit && '${widget.existing!['name'] ?? ''}'.trim() == 'المستودع الرئيسي';

  @override
  void initState() {
    super.initState();
    if (_isEdit) {
      final ex = widget.existing!;
      _nameCtrl.text = '${ex['name'] ?? ''}'.trim();
      _locationCtrl.text = '${ex['location'] ?? ''}'.trim();
      _managerCtrl.text = '${ex['manager'] ?? ''}'.trim();
      _phoneCtrl.text = '${ex['phone'] ?? ''}'.trim();
      _notesCtrl.text = '${ex['notes'] ?? ''}'.trim();
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _locationCtrl.dispose();
    _managerCtrl.dispose();
    _phoneCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;

    final name = _nameCtrl.text.trim();
    final location = _locationCtrl.text.trim();
    final manager = _managerCtrl.text.trim();
    final phone = _phoneCtrl.text.trim();
    final notes = _notesCtrl.text.trim();

    setState(() => _saving = true);
    try {
      final db = await DbHelper.instance.database;
      await _ensureInventoryTablesDb(db);

      await db.transaction((txn) async {
        final existingId = _isEdit ? widget.existing!['id'] : null;
        final oldName = _isEdit ? '${widget.existing!['name'] ?? ''}'.trim() : '';

        final dupRows = await txn.query(
          'warehouses',
          where: 'LOWER(TRIM(name)) = LOWER(?)',
          whereArgs: [name],
        );
        final hasDup = dupRows.any((r) => existingId == null || r['id'] != existingId);
        if (hasDup) {
          throw StateError('يوجد مستودع آخر بنفس الاسم "$name".');
        }

        if (_isEdit) {
          final targetName = _isMain ? 'المستودع الرئيسي' : name;
          await txn.update(
            'warehouses',
            {
              'name': targetName,
              'location': location,
              'manager': manager,
              'phone': phone,
              'notes': notes,
            },
            where: 'id = ?',
            whereArgs: [existingId],
          );

          if (!_isMain && oldName.isNotEmpty && targetName != oldName) {
            await txn.update(
              'warehouse_stock',
              {'warehouse_name': targetName},
              where: 'warehouse_name = ?',
              whereArgs: [oldName],
            );
            await txn.update(
              'item_serials',
              {'warehouse_name': targetName},
              where: 'warehouse_name = ?',
              whereArgs: [oldName],
            );
            await txn.update(
              'stock_adjustments',
              {'warehouse_name': targetName},
              where: 'warehouse_name = ?',
              whereArgs: [oldName],
            );
            await txn.update(
              'stock_transfers',
              {'from_warehouse': targetName},
              where: 'from_warehouse = ?',
              whereArgs: [oldName],
            );
            await txn.update(
              'stock_transfers',
              {'to_warehouse': targetName},
              where: 'to_warehouse = ?',
              whereArgs: [oldName],
            );

            final itemCols = await _readTableColumns(txn, 'items');
            final whCol = _pickColumn(itemCols, ['warehouse', 'warehouse_name']);
            if (whCol.isNotEmpty) {
              await txn.update(
                'items',
                {whCol: targetName},
                where: '$whCol = ?',
                whereArgs: [oldName],
              );
            }
          }
        } else {
          final _SqlRow row = {
            'name': name,
            'location': location,
            'manager': manager,
            'phone': phone,
            'notes': notes,
            'created_at': _formatDateTimeNow(),
          };
          await txn.insert('warehouses', row);
        }
      });

      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.dangerRed,
          content: Text(
            e is StateError ? e.message : 'تعذر حفظ بيانات المستودع: $e',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: Row(
          children: [
            Icon(
              _isEdit ? Icons.edit_location_alt_outlined : Icons.add_business_rounded,
              color: AppTheme.primaryTeal,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                _isEdit ? 'تعديل المستودع' : 'إضافة مستودع جديد',
                style: const TextStyle(
                  fontSize: 16.5,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: 400,
          child: Form(
            key: _formKey,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextFormField(
                    controller: _nameCtrl,
                    readOnly: _isMain,
                    decoration: InputDecoration(
                      labelText: 'اسم المستودع *',
                      helperText: _isMain
                          ? 'لا يمكن تغيير اسم المستودع الرئيسي الافتراضي'
                          : null,
                      prefixIcon: const Icon(Icons.warehouse_outlined),
                      border: const OutlineInputBorder(),
                      isDense: true,
                    ),
                    validator: (v) => (v == null || v.trim().isEmpty)
                        ? 'أدخل اسم المستودع'
                        : null,
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _locationCtrl,
                    decoration: const InputDecoration(
                      labelText: 'الموقع / العنوان',
                      prefixIcon: Icon(Icons.location_on_outlined),
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _managerCtrl,
                    decoration: const InputDecoration(
                      labelText: 'أمين المستودع / المسؤول',
                      prefixIcon: Icon(Icons.person_outline),
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _phoneCtrl,
                    textDirection: TextDirection.ltr,
                    keyboardType: TextInputType.phone,
                    decoration: const InputDecoration(
                      labelText: 'رقم التواصل',
                      prefixIcon: Icon(Icons.phone_outlined),
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _notesCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'ملاحظات',
                      prefixIcon: Icon(Icons.notes_rounded),
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.of(context).pop(false),
            child: const Text('إلغاء'),
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryTeal,
              foregroundColor: Colors.white,
            ),
            onPressed: _saving ? null : _save,
            icon: _saving
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.save_rounded, size: 18),
            label: Text(_isEdit ? 'حفظ التعديلات' : 'إضافة المستودع'),
          ),
        ],
      ),
    );
  }
}

// =========================================================================
// 3. حوار التسوية الجردية
// =========================================================================
class _AdjustmentFormDialog extends StatefulWidget {
  final List<_JsonMap> items;
  final List<String> warehouses;
  final List<_JsonMap> warehouseStocks;
  final _JsonMap? initialItem;

  const _AdjustmentFormDialog({
    required this.items,
    required this.warehouses,
    required this.warehouseStocks,
    this.initialItem,
  });

  @override
  State<_AdjustmentFormDialog> createState() => _AdjustmentFormDialogState();
}

class _AdjustmentFormDialogState extends State<_AdjustmentFormDialog> {
  final _qtyCtrl = TextEditingController();
  final _reasonCtrl = TextEditingController();

  static const List<String> _adjTypes = [
    'زيادة جردية (+)',
    'عجز جردي (-)',
    'تالف / إتلاف (-)',
    'تعديل الرصيد الفعلي (=)',
  ];

  late int _selectedItemIndex;
  late String _selectedWarehouse;
  String _adjType = _adjTypes.first;
  bool _saving = false;

  _JsonMap get _selectedItem => widget.items[_selectedItemIndex];

  double get _currentQty => _availableInWarehouse(
        widget.warehouseStocks,
        _selectedItem,
        _selectedWarehouse,
      );

  double get _inputQty => _parseDoubleSafe(_qtyCtrl.text, fallback: 0.0);

  double get _previewNewQty {
    if (_adjType == 'زيادة جردية (+)') return _currentQty + _inputQty;
    if (_adjType == 'تعديل الرصيد الفعلي (=)') return _inputQty;
    return _currentQty - _inputQty;
  }

  double get _previewDelta => _previewNewQty - _currentQty;

  @override
  void initState() {
    super.initState();
    final found = widget.initialItem != null
        ? _findItemIndex(widget.items, widget.initialItem!)
        : -1;
    _selectedItemIndex = found >= 0 ? found : 0;
    final defaultWh = _dlgItemWarehouse(_selectedItem);
    _selectedWarehouse = widget.warehouses.contains(defaultWh)
        ? defaultWh
        : widget.warehouses.first;
  }

  @override
  void dispose() {
    _qtyCtrl.dispose();
    _reasonCtrl.dispose();
    super.dispose();
  }

  void _showError(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(backgroundColor: AppTheme.dangerRed, content: Text(msg)),
    );
  }

  Future<void> _save() async {
    if (_saving) return;
    final rawVal = _qtyCtrl.text.trim();
    if (rawVal.isEmpty) {
      _showError('أدخل الكمية المطلوبة للتسوية.');
      return;
    }
    final inputVal = _parseDoubleSafe(rawVal, fallback: -1);
    if (inputVal < 0) {
      _showError('أدخل قيمة رقمية صحيحة (0 أو أكثر).');
      return;
    }
    if (_adjType != 'تعديل الرصيد الفعلي (=)' && inputVal <= 0) {
      _showError('كمية الزيادة أو الخصم يجب أن تكون أكبر من صفر.');
      return;
    }

    setState(() => _saving = true);
    try {
      final db = await DbHelper.instance.database;
      await _ensureInventoryTablesDb(db);

      await db.transaction((txn) async {
        final itemCols = await _readTableColumns(txn, 'items');
        final qtyCol = _pickColumn(itemCols, ['qty', 'quantity', 'stock']);
        final nameCol = _pickColumn(itemCols, ['name', 'item_name']);
        final codeCol = _pickColumn(itemCols, ['barcode', 'code', 'sku']);

        final item = _selectedItem;
        final itemId = itemCols.contains('id') ? item['id'] : null;
        final itemName = _dlgItemName(item);
        final itemBarcode = _dlgItemCode(item);

        final hasAnyWs = await _hasAnyWarehouseStockForItemDb(
          txn,
          itemId: itemId,
          itemBarcode: itemBarcode,
          itemName: itemName,
        );
        final explicitQty = await _readWarehouseStockQtyDb(
          txn,
          itemId: itemId,
          itemBarcode: itemBarcode,
          itemName: itemName,
          warehouseName: _selectedWarehouse,
        );

        final double oldQty;
        if (explicitQty != null) {
          oldQty = explicitQty;
        } else if (hasAnyWs) {
          oldQty = 0.0;
        } else {
          oldQty = _dlgItemWarehouse(item) == _selectedWarehouse
              ? _dlgItemQty(item)
              : 0.0;
        }

        double newQty;
        if (_adjType == 'زيادة جردية (+)') {
          newQty = oldQty + inputVal;
        } else if (_adjType == 'تعديل الرصيد الفعلي (=)') {
          newQty = inputVal;
        } else {
          newQty = oldQty - inputVal;
        }

        if (newQty < 0) {
          throw StateError(
            'لا يمكن خصم ${_formatQtyValue(inputVal)}؛ الرصيد المتوفر في "$_selectedWarehouse" هو ${_formatQtyValue(oldQty)}.',
          );
        }

        final delta = newQty - oldQty;

        await _upsertWarehouseStockQtyDb(
          txn,
          itemId: itemId,
          itemBarcode: itemBarcode,
          itemName: itemName,
          warehouseName: _selectedWarehouse,
          qty: newQty,
        );

        if (qtyCol.isNotEmpty) {
          final totalQty = await _sumWarehouseStockForItemDb(
            txn,
            itemId: itemId,
            itemBarcode: itemBarcode,
            itemName: itemName,
          );
          final whereEntry = _resolveItemWhereKey(
            itemCols,
            item,
            nameCol: nameCol,
            codeCol: codeCol,
          );
          if (whereEntry != null) {
            await txn.update(
              'items',
              {qtyCol: _numOrInt(totalQty)},
              where: '${whereEntry.key} = ?',
              whereArgs: [whereEntry.value],
            );
          }
        }

        final refNo = await _nextInventoryRefNoDb(txn, 'stock_adjustments', 'ADJ');
        final _SqlRow adjRow = {
          'ref_no': refNo,
          'item_id': itemId,
          'item_name': itemName,
          'warehouse_name': _selectedWarehouse,
          'adj_type': _adjType,
          'old_qty': oldQty,
          'change_qty': delta,
          'new_qty': newQty,
          'reason': _reasonCtrl.text.trim(),
          'date': _formatDateTimeNow(),
        };
        await txn.insert('stock_adjustments', adjRow);
      });

      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      _showError(e is StateError ? e.message : 'تعذر تنفيذ التسوية الجردية: $e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final newQty = _previewNewQty;
    final delta = _previewDelta;
    final isInvalid = newQty < 0;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.tune_rounded, color: AppTheme.primaryTeal),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'تنفيذ تسوية جردية',
                style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildLabeledDropdown<int>(
                  label: 'الصنف',
                  icon: Icons.inventory_2_outlined,
                  value: _selectedItemIndex,
                  items: List.generate(widget.items.length, (i) {
                    final it = widget.items[i];
                    final bc = _dlgItemCode(it);
                    return DropdownMenuItem<int>(
                      value: i,
                      child: Text(
                        bc.isNotEmpty
                            ? '${_dlgItemName(it)} ($bc)'
                            : _dlgItemName(it),
                        overflow: TextOverflow.ellipsis,
                      ),
                    );
                  }),
                  onChanged: (idx) {
                    if (idx == null) return;
                    setState(() {
                      _selectedItemIndex = idx;
                      final wh = _dlgItemWarehouse(widget.items[idx]);
                      if (widget.warehouses.contains(wh)) {
                        _selectedWarehouse = wh;
                      }
                    });
                  },
                ),
                const SizedBox(height: 10),
                _buildLabeledDropdown<String>(
                  label: 'المستودع',
                  icon: Icons.warehouse_outlined,
                  value: _selectedWarehouse,
                  items: widget.warehouses
                      .map(
                        (w) => DropdownMenuItem<String>(
                          value: w,
                          child: Text(w, overflow: TextOverflow.ellipsis),
                        ),
                      )
                      .toList(),
                  onChanged: (w) {
                    if (w != null) setState(() => _selectedWarehouse = w);
                  },
                ),
                const SizedBox(height: 10),
                _buildLabeledDropdown<String>(
                  label: 'نوع التسوية',
                  icon: Icons.category_outlined,
                  value: _adjType,
                  items: _adjTypes
                      .map(
                        (t) => DropdownMenuItem<String>(
                          value: t,
                          child: Text(t, overflow: TextOverflow.ellipsis),
                        ),
                      )
                      .toList(),
                  onChanged: (t) {
                    if (t != null) setState(() => _adjType = t);
                  },
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _qtyCtrl,
                  textDirection: TextDirection.ltr,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    labelText: _adjType == 'تعديل الرصيد الفعلي (=)'
                        ? 'الرصيد الفعلي بعد الجرد'
                        : 'الكمية',
                    prefixIcon: const Icon(Icons.numbers_rounded),
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: isInvalid
                        ? _tint(AppTheme.dangerRed, 0.1)
                        : _tint(AppTheme.primaryTeal, 0.08),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: isInvalid
                          ? _tint(AppTheme.dangerRed, 0.35)
                          : _tint(AppTheme.primaryTeal, 0.25),
                    ),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          children: [
                            const Text('الرصيد الحالي', style: TextStyle(fontSize: 11)),
                            Text(
                              _formatQtyValue(_currentQty),
                              textDirection: TextDirection.ltr,
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                            ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: Column(
                          children: [
                            const Text('الفرق', style: TextStyle(fontSize: 11)),
                            Text(
                              delta > 0
                                  ? '+${_formatQtyValue(delta)}'
                                  : _formatQtyValue(delta),
                              textDirection: TextDirection.ltr,
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 14,
                                color: delta >= 0
                                    ? Colors.green.shade700
                                    : AppTheme.dangerRed,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: Column(
                          children: [
                            const Text('الرصيد الجديد', style: TextStyle(fontSize: 11)),
                            Text(
                              _formatQtyValue(newQty),
                              textDirection: TextDirection.ltr,
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 14,
                                color: isInvalid
                                    ? AppTheme.dangerRed
                                    : AppTheme.primaryTeal,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _reasonCtrl,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'السبب / الملاحظة (اختياري)',
                    prefixIcon: Icon(Icons.notes_rounded),
                    border: OutlineInputBorder(),
                    isDense: true,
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
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryTeal,
              foregroundColor: Colors.white,
            ),
            onPressed: (_saving || isInvalid) ? null : _save,
            icon: _saving
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.check_circle_outline_rounded, size: 18),
            label: const Text('اعتماد التسوية'),
          ),
        ],
      ),
    );
  }
}

// =========================================================================
// 4. حوار التحويل بين المستودعات
// =========================================================================
class _TransferFormDialog extends StatefulWidget {
  final List<_JsonMap> items;
  final List<String> warehouses;
  final List<_JsonMap> warehouseStocks;
  final _JsonMap? initialItem;

  const _TransferFormDialog({
    required this.items,
    required this.warehouses,
    required this.warehouseStocks,
    this.initialItem,
  });

  @override
  State<_TransferFormDialog> createState() => _TransferFormDialogState();
}

class _TransferFormDialogState extends State<_TransferFormDialog> {
  final _qtyCtrl = TextEditingController(text: '1');
  final _noteCtrl = TextEditingController();

  late int _selectedItemIndex;
  late String _fromWarehouse;
  late String _toWarehouse;
  bool _saving = false;

  _JsonMap get _selectedItem => widget.items[_selectedItemIndex];

  double get _fromQty => _availableInWarehouse(
        widget.warehouseStocks,
        _selectedItem,
        _fromWarehouse,
      );

  double get _toQty => _availableInWarehouse(
        widget.warehouseStocks,
        _selectedItem,
        _toWarehouse,
      );

  @override
  void initState() {
    super.initState();
    final found = widget.initialItem != null
        ? _findItemIndex(widget.items, widget.initialItem!)
        : -1;
    _selectedItemIndex = found >= 0 ? found : 0;

    final item = _selectedItem;
    String initialFrom = widget.warehouses.first;
    final defaultWh = _dlgItemWarehouse(item);
    if (widget.warehouses.contains(defaultWh) &&
        _availableInWarehouse(widget.warehouseStocks, item, defaultWh) > 0) {
      initialFrom = defaultWh;
    } else {
      for (final w in widget.warehouses) {
        if (_availableInWarehouse(widget.warehouseStocks, item, w) > 0) {
          initialFrom = w;
          break;
        }
      }
    }
    _fromWarehouse = initialFrom;
    _toWarehouse = widget.warehouses.firstWhere(
      (w) => w != _fromWarehouse,
      orElse: () => _fromWarehouse,
    );
  }

  @override
  void dispose() {
    _qtyCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  void _swapWarehouses() {
    if (_fromWarehouse == _toWarehouse) return;
    setState(() {
      final tmp = _fromWarehouse;
      _fromWarehouse = _toWarehouse;
      _toWarehouse = tmp;
    });
  }

  void _showError(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(backgroundColor: AppTheme.dangerRed, content: Text(msg)),
    );
  }

  Future<void> _save() async {
    if (_saving) return;
    if (_fromWarehouse == _toWarehouse) {
      _showError('اختر مستودعاً محوّلاً إليه مختلفاً عن المصدر.');
      return;
    }
    final qty = _parseDoubleSafe(_qtyCtrl.text, fallback: 0.0);
    if (qty <= 0) {
      _showError('أدخل كمية تحويل أكبر من صفر.');
      return;
    }

    setState(() => _saving = true);
    try {
      final db = await DbHelper.instance.database;
      await _ensureInventoryTablesDb(db);

      await db.transaction((txn) async {
        final itemCols = await _readTableColumns(txn, 'items');
        final qtyCol = _pickColumn(itemCols, ['qty', 'quantity', 'stock']);
        final nameCol = _pickColumn(itemCols, ['name', 'item_name']);
        final codeCol = _pickColumn(itemCols, ['barcode', 'code', 'sku']);

        final item = _selectedItem;
        final itemId = itemCols.contains('id') ? item['id'] : null;
        final itemName = _dlgItemName(item);
        final itemBarcode = _dlgItemCode(item);

        final hasAnyWs = await _hasAnyWarehouseStockForItemDb(
          txn,
          itemId: itemId,
          itemBarcode: itemBarcode,
          itemName: itemName,
        );

        final explicitFrom = await _readWarehouseStockQtyDb(
          txn,
          itemId: itemId,
          itemBarcode: itemBarcode,
          itemName: itemName,
          warehouseName: _fromWarehouse,
        );
        final explicitTo = await _readWarehouseStockQtyDb(
          txn,
          itemId: itemId,
          itemBarcode: itemBarcode,
          itemName: itemName,
          warehouseName: _toWarehouse,
        );

        final double currentFrom;
        if (explicitFrom != null) {
          currentFrom = explicitFrom;
        } else if (hasAnyWs) {
          currentFrom = 0.0;
        } else {
          currentFrom = _dlgItemWarehouse(item) == _fromWarehouse
              ? _dlgItemQty(item)
              : 0.0;
        }

        final double currentTo;
        if (explicitTo != null) {
          currentTo = explicitTo;
        } else if (hasAnyWs) {
          currentTo = 0.0;
        } else {
          currentTo = _dlgItemWarehouse(item) == _toWarehouse
              ? _dlgItemQty(item)
              : 0.0;
        }

        if (qty > currentFrom) {
          throw StateError(
            'الكمية المطلوبة (${_formatQtyValue(qty)}) تتجاوز المتوفر في "$_fromWarehouse" (${_formatQtyValue(currentFrom)}).',
          );
        }

        await _upsertWarehouseStockQtyDb(
          txn,
          itemId: itemId,
          itemBarcode: itemBarcode,
          itemName: itemName,
          warehouseName: _fromWarehouse,
          qty: currentFrom - qty,
        );
        await _upsertWarehouseStockQtyDb(
          txn,
          itemId: itemId,
          itemBarcode: itemBarcode,
          itemName: itemName,
          warehouseName: _toWarehouse,
          qty: currentTo + qty,
        );

        if (qtyCol.isNotEmpty) {
          final totalQty = await _sumWarehouseStockForItemDb(
            txn,
            itemId: itemId,
            itemBarcode: itemBarcode,
            itemName: itemName,
          );
          final whereEntry = _resolveItemWhereKey(
            itemCols,
            item,
            nameCol: nameCol,
            codeCol: codeCol,
          );
          if (whereEntry != null) {
            await txn.update(
              'items',
              {qtyCol: _numOrInt(totalQty)},
              where: '${whereEntry.key} = ?',
              whereArgs: [whereEntry.value],
            );
          }
        }

        final refNo = await _nextInventoryRefNoDb(txn, 'stock_transfers', 'TRF');
        final _SqlRow trfRow = {
          'ref_no': refNo,
          'item_id': itemId,
          'item_name': itemName,
          'from_warehouse': _fromWarehouse,
          'to_warehouse': _toWarehouse,
          'qty': qty,
          'note': _noteCtrl.text.trim(),
          'date': _formatDateTimeNow(),
        };
        await txn.insert('stock_transfers', trfRow);
      });

      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      _showError(e is StateError ? e.message : 'تعذر تنفيذ التحويل المخزني: $e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final qtyVal = _parseDoubleSafe(_qtyCtrl.text, fallback: 0.0);
    final exceeds = qtyVal > _fromQty;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.swap_horiz_rounded, color: AppTheme.primaryTeal),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'تحويل مخزني بين مستودعين',
                style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildLabeledDropdown<int>(
                  label: 'الصنف',
                  icon: Icons.inventory_2_outlined,
                  value: _selectedItemIndex,
                  items: List.generate(widget.items.length, (i) {
                    final it = widget.items[i];
                    final bc = _dlgItemCode(it);
                    return DropdownMenuItem<int>(
                      value: i,
                      child: Text(
                        bc.isNotEmpty
                            ? '${_dlgItemName(it)} ($bc)'
                            : _dlgItemName(it),
                        overflow: TextOverflow.ellipsis,
                      ),
                    );
                  }),
                  onChanged: (idx) {
                    if (idx == null) return;
                    setState(() => _selectedItemIndex = idx);
                  },
                ),
                const SizedBox(height: 10),
                _buildLabeledDropdown<String>(
                  label: 'من مستودع (المصدر)',
                  icon: Icons.outbox_rounded,
                  value: _fromWarehouse,
                  items: widget.warehouses
                      .map(
                        (w) => DropdownMenuItem<String>(
                          value: w,
                          child: Text(
                            '$w (متوفر: ${_formatQtyValue(_availableInWarehouse(widget.warehouseStocks, _selectedItem, w))})',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      )
                      .toList(),
                  onChanged: (w) {
                    if (w == null) return;
                    setState(() {
                      _fromWarehouse = w;
                      if (_toWarehouse == _fromWarehouse) {
                        _toWarehouse = widget.warehouses.firstWhere(
                          (x) => x != _fromWarehouse,
                          orElse: () => _fromWarehouse,
                        );
                      }
                    });
                  },
                ),
                Center(
                  child: IconButton(
                    tooltip: 'عكس اتجاه التحويل',
                    onPressed: _swapWarehouses,
                    icon: const Icon(
                      Icons.swap_vert_circle_outlined,
                      color: AppTheme.primaryTeal,
                    ),
                  ),
                ),
                _buildLabeledDropdown<String>(
                  label: 'إلى مستودع (الوجهة)',
                  icon: Icons.move_to_inbox_rounded,
                  value: _toWarehouse,
                  items: widget.warehouses
                      .map(
                        (w) => DropdownMenuItem<String>(
                          value: w,
                          child: Text(
                            '$w (حالي: ${_formatQtyValue(_availableInWarehouse(widget.warehouseStocks, _selectedItem, w))})',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      )
                      .toList(),
                  onChanged: (w) {
                    if (w == null) return;
                    setState(() {
                      _toWarehouse = w;
                      if (_fromWarehouse == _toWarehouse) {
                        _fromWarehouse = widget.warehouses.firstWhere(
                          (x) => x != _toWarehouse,
                          orElse: () => _toWarehouse,
                        );
                      }
                    });
                  },
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _qtyCtrl,
                  textDirection: TextDirection.ltr,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    labelText: 'الكمية المحوّلة',
                    helperText:
                        'الرصيد المتاح في المصدر: ${_formatQtyValue(_fromQty)} | في الوجهة: ${_formatQtyValue(_toQty)}',
                    errorText: exceeds
                        ? 'الكمية أكبر من المتاح في "$_fromWarehouse"'
                        : null,
                    prefixIcon: const Icon(Icons.numbers_rounded),
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _noteCtrl,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'ملاحظة التحويل (اختياري)',
                    prefixIcon: Icon(Icons.notes_rounded),
                    border: OutlineInputBorder(),
                    isDense: true,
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
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryTeal,
              foregroundColor: Colors.white,
            ),
            onPressed: (_saving || exceeds) ? null : _save,
            icon: _saving
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.swap_horiz_rounded, size: 18),
            label: const Text('تنفيذ التحويل'),
          ),
        ],
      ),
    );
  }
}

// =========================================================================
// 5. حوار توليد دفعة أرقام تسلسلية (Serial Numbers Batch)
// =========================================================================
class _BatchSerialGeneratorDialog extends StatefulWidget {
  final List<_JsonMap> items;
  final List<String> warehouses;
  final _JsonMap? initialItem;
  final int Function(_JsonMap item) existingSerialsCountOf;

  const _BatchSerialGeneratorDialog({
    required this.items,
    required this.warehouses,
    this.initialItem,
    required this.existingSerialsCountOf,
  });

  @override
  State<_BatchSerialGeneratorDialog> createState() =>
      _BatchSerialGeneratorDialogState();
}

class _BatchSerialGeneratorDialogState
    extends State<_BatchSerialGeneratorDialog> {
  final _countCtrl = TextEditingController(text: '5');
  final _prefixCtrl = TextEditingController(text: 'SN');
  final _noteCtrl = TextEditingController();

  late int _selectedItemIndex;
  late String _selectedWarehouse;
  bool _saving = false;

  _JsonMap get _selectedItem => widget.items[_selectedItemIndex];

  @override
  void initState() {
    super.initState();
    final found = widget.initialItem != null
        ? _findItemIndex(widget.items, widget.initialItem!)
        : -1;
    _selectedItemIndex = found >= 0 ? found : 0;
    final defaultWh = _dlgItemWarehouse(_selectedItem);
    _selectedWarehouse = widget.warehouses.contains(defaultWh)
        ? defaultWh
        : widget.warehouses.first;
  }

  @override
  void dispose() {
    _countCtrl.dispose();
    _prefixCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _generateAndSave() async {
    if (_saving) return;
    final count = _parseIntSafe(_countCtrl.text, fallback: 0);
    if (count < 1 || count > 200) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: AppTheme.dangerRed,
          content: Text('عدد الأرقام التسلسلية يجب أن يكون بين 1 و200.'),
        ),
      );
      return;
    }

    final prefix = _sanitizeAsciiPrefix(_prefixCtrl.text, fallback: 'SN');

    setState(() => _saving = true);
    try {
      final db = await DbHelper.instance.database;
      await _ensureInventoryTablesDb(db);

      int insertedCount = 0;
      await db.transaction((txn) async {
        final item = _selectedItem;
        final serials = await _generateUniqueSerialsBatchDb(
          txn,
          count: count,
          prefix: prefix,
        );
        insertedCount = await _insertSerialBatchDb(
          txn,
          serials: serials,
          itemId: item['id'],
          itemBarcode: _dlgItemCode(item),
          itemName: _dlgItemName(item),
          warehouseName: _selectedWarehouse,
          status: 'متاح',
          note: _noteCtrl.text.trim(),
        );
      });

      if (!mounted) return;
      Navigator.of(context).pop(insertedCount);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.dangerRed,
          content: Text('تعذر توليد الأرقام التسلسلية: $e'),
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final existingCount = widget.existingSerialsCountOf(_selectedItem);
    final previewPrefix = _sanitizeAsciiPrefix(_prefixCtrl.text, fallback: 'SN');
    final previewYear = DateTime.now().year;
    final previewCount =
        _parseIntSafe(_countCtrl.text, fallback: 1).clamp(1, 200).toInt();
    final sampleStart = '$previewPrefix-$previewYear-0001';
    final sampleEnd =
        '$previewPrefix-$previewYear-${previewCount.toString().padLeft(4, '0')}';

    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.qr_code_2_rounded, color: AppTheme.primaryTeal),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'توليد دفعة أرقام تسلسلية',
                style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildLabeledDropdown<int>(
                  label: 'الصنف',
                  icon: Icons.inventory_2_outlined,
                  value: _selectedItemIndex,
                  helperText: 'السيريالات المسجلة مسبقاً لهذا الصنف: $existingCount',
                  items: List.generate(widget.items.length, (i) {
                    final it = widget.items[i];
                    final bc = _dlgItemCode(it);
                    return DropdownMenuItem<int>(
                      value: i,
                      child: Text(
                        bc.isNotEmpty
                            ? '${_dlgItemName(it)} ($bc)'
                            : _dlgItemName(it),
                        overflow: TextOverflow.ellipsis,
                      ),
                    );
                  }),
                  onChanged: (idx) {
                    if (idx == null) return;
                    setState(() {
                      _selectedItemIndex = idx;
                      final wh = _dlgItemWarehouse(widget.items[idx]);
                      if (widget.warehouses.contains(wh)) {
                        _selectedWarehouse = wh;
                      }
                    });
                  },
                ),
                const SizedBox(height: 10),
                _buildLabeledDropdown<String>(
                  label: 'المستودع',
                  icon: Icons.warehouse_outlined,
                  value: _selectedWarehouse,
                  items: widget.warehouses
                      .map(
                        (w) => DropdownMenuItem<String>(
                          value: w,
                          child: Text(w, overflow: TextOverflow.ellipsis),
                        ),
                      )
                      .toList(),
                  onChanged: (w) {
                    if (w != null) setState(() => _selectedWarehouse = w);
                  },
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _prefixCtrl,
                        textDirection: TextDirection.ltr,
                        decoration: const InputDecoration(
                          labelText: 'البادئة (Prefix)',
                          helperText: 'أحرف إنجليزية وأرقام',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _countCtrl,
                        textDirection: TextDirection.ltr,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'العدد (1 - 200)',
                          helperText: 'عدد القطع',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [1, 5, 10, 20, 50]
                      .map(
                        (n) => ActionChip(
                          label: Text('$n'),
                          onPressed: () => setState(() {
                            _countCtrl.text = '$n';
                          }),
                        ),
                      )
                      .toList(),
                ),
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: _tint(AppTheme.primaryTeal, 0.08),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: _tint(AppTheme.primaryTeal, 0.25),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'معاينة صيغة السيريال (التسلسل الفعلي يكمل تلقائياً):',
                        style: TextStyle(fontSize: 11.5),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        previewCount > 1
                            ? '$sampleStart  ...  $sampleEnd'
                            : sampleStart,
                        textDirection: TextDirection.ltr,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.bold,
                          fontFamily: 'monospace',
                          color: AppTheme.primaryTeal,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _noteCtrl,
                  decoration: const InputDecoration(
                    labelText: 'ملاحظة للدفعة (اختياري)',
                    prefixIcon: Icon(Icons.notes_rounded),
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.of(context).pop(null),
            child: const Text('إلغاء'),
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryTeal,
              foregroundColor: Colors.white,
            ),
            onPressed: _saving ? null : _generateAndSave,
            icon: _saving
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.auto_fix_high_rounded, size: 18),
            label: const Text('توليد وحفظ'),
          ),
        ],
      ),
    );
  }
}

// =========================================================================
// 6. حوار إضافة رقم تسلسلي فردي
// =========================================================================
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

  static const List<String> _statuses = ['متاح', 'مباع', 'تالف', 'مرتجع'];

  late int _selectedItemIndex;
  late String _selectedWarehouse;
  String _status = 'متاح';
  bool _saving = false;
  bool _generating = false;

  _JsonMap get _selectedItem => widget.items[_selectedItemIndex];

  @override
  void initState() {
    super.initState();
    final found = widget.initialItem != null
        ? _findItemIndex(widget.items, widget.initialItem!)
        : -1;
    _selectedItemIndex = found >= 0 ? found : 0;
    final defaultWh = _dlgItemWarehouse(_selectedItem);
    _selectedWarehouse = widget.warehouses.contains(defaultWh)
        ? defaultWh
        : widget.warehouses.first;
  }

  @override
  void dispose() {
    _serialCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  void _showError(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(backgroundColor: AppTheme.dangerRed, content: Text(msg)),
    );
  }

  Future<void> _scanSerial() async {
    final code = await BarcodeScannerSheet.scan(context);
    if (!mounted || code == null || code.trim().isEmpty) return;
    setState(() => _serialCtrl.text = code.trim());
  }

  Future<void> _generateOne() async {
    if (_generating) return;
    setState(() => _generating = true);
    try {
      final db = await DbHelper.instance.database;
      await _ensureInventoryTablesDb(db);
      final list = await _generateUniqueSerialsBatchDb(
        db,
        count: 1,
        prefix: 'SN',
      );
      if (!mounted || list.isEmpty) return;
      setState(() => _serialCtrl.text = list.first);
    } catch (e) {
      _showError('تعذر توليد السيريال: $e');
    } finally {
      if (mounted) setState(() => _generating = false);
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    final sn = _serialCtrl.text.trim();
    if (sn.isEmpty) {
      _showError('أدخل الرقم التسلسلي أو استخدم المسح/التوليد.');
      return;
    }
    if (!_asciiBarcodeRegex.hasMatch(sn)) {
      _showError('الرقم التسلسلي يجب أن يحتوي على أحرف إنجليزية/أرقام بدون مسافات.');
      return;
    }

    setState(() => _saving = true);
    try {
      final db = await DbHelper.instance.database;
      await _ensureInventoryTablesDb(db);

      final existing = await db.query(
        'item_serials',
        columns: ['id'],
        where: 'LOWER(TRIM(serial_no)) = LOWER(?)',
        whereArgs: [sn],
        limit: 1,
      );
      if (existing.isNotEmpty) {
        _showError('الرقم التسلسلي "$sn" مسجل مسبقاً.');
        return;
      }

      final item = _selectedItem;
      final inserted = await _insertSerialBatchDb(
        db,
        serials: [sn],
        itemId: item['id'],
        itemBarcode: _dlgItemCode(item),
        itemName: _dlgItemName(item),
        warehouseName: _selectedWarehouse,
        status: _status,
        note: _noteCtrl.text.trim(),
      );
      if (inserted <= 0) {
        _showError('تعذر إدراج السيريال، ربما يكون مكرراً.');
        return;
      }

      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      _showError('تعذر حفظ الرقم التسلسلي: $e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.add_circle_outline_rounded, color: AppTheme.primaryTeal),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'إضافة رقم تسلسلي فردي',
                style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: 410,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildLabeledDropdown<int>(
                  label: 'الصنف',
                  icon: Icons.inventory_2_outlined,
                  value: _selectedItemIndex,
                  items: List.generate(widget.items.length, (i) {
                    final it = widget.items[i];
                    final bc = _dlgItemCode(it);
                    return DropdownMenuItem<int>(
                      value: i,
                      child: Text(
                        bc.isNotEmpty
                            ? '${_dlgItemName(it)} ($bc)'
                            : _dlgItemName(it),
                        overflow: TextOverflow.ellipsis,
                      ),
                    );
                  }),
                  onChanged: (idx) {
                    if (idx == null) return;
                    setState(() {
                      _selectedItemIndex = idx;
                      final wh = _dlgItemWarehouse(widget.items[idx]);
                      if (widget.warehouses.contains(wh)) {
                        _selectedWarehouse = wh;
                      }
                    });
                  },
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _serialCtrl,
                  textDirection: TextDirection.ltr,
                  decoration: InputDecoration(
                    labelText: 'الرقم التسلسلي (Serial / IMEI) *',
                    prefixIcon: const Icon(Icons.qr_code_2_rounded),
                    border: const OutlineInputBorder(),
                    isDense: true,
                    suffixIcon: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: 'توليد تلقائي',
                          onPressed: _generating ? null : _generateOne,
                          icon: _generating
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.auto_fix_high_rounded, size: 20),
                        ),
                        IconButton(
                          tooltip: 'مسح بالكاميرا',
                          onPressed: _scanSerial,
                          icon: const Icon(
                            Icons.qr_code_scanner_rounded,
                            color: AppTheme.primaryTeal,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: _buildLabeledDropdown<String>(
                        label: 'المستودع',
                        icon: Icons.warehouse_outlined,
                        value: _selectedWarehouse,
                        items: widget.warehouses
                            .map(
                              (w) => DropdownMenuItem<String>(
                                value: w,
                                child: Text(w, overflow: TextOverflow.ellipsis),
                              ),
                            )
                            .toList(),
                        onChanged: (w) {
                          if (w != null) setState(() => _selectedWarehouse = w);
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _buildLabeledDropdown<String>(
                        label: 'الحالة',
                        icon: Icons.flag_outlined,
                        value: _status,
                        items: _statuses
                            .map(
                              (s) => DropdownMenuItem<String>(
                                value: s,
                                child: Text(s),
                              ),
                            )
                            .toList(),
                        onChanged: (s) {
                          if (s != null) setState(() => _status = s);
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _noteCtrl,
                  decoration: const InputDecoration(
                    labelText: 'ملاحظة (اختياري)',
                    prefixIcon: Icon(Icons.notes_rounded),
                    border: OutlineInputBorder(),
                    isDense: true,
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
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryTeal,
              foregroundColor: Colors.white,
            ),
            onPressed: _saving ? null : _save,
            icon: _saving
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.save_rounded, size: 18),
            label: const Text('حفظ السيريال'),
          ),
        ],
      ),
    );
  }
}
// ===== نهاية المرحلة 6 من 6 — نهاية ملف lib/screens/inventory_screen.dart =====
