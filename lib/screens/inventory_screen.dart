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
    if (!context.mounted) return null;

    final req = await showDialog<_SerialPrintRequest>(
      context: context,
      builder: (ctx) => _SerialLabelPrintDialog(
        title: 'إعداد مقاس ملصق الباركود',
        confirmLabel: 'حفظ المقاس',
        labelCount: 0,
        initialConfig: current,
        defaultSaveAsDefault: true,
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
        );
      } else {
        await InventoryScreenState._printBarcodeLabelsPdfCore(
          item,
          req.count,
          includeItemSerial: req.includeItemSerial,
          config: req.config,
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
    if (!context.mounted) return;

    final req = await showDialog<_SerialPrintRequest>(
      context: context,
      builder: (ctx) => _SerialLabelPrintDialog(
        title: 'طباعة ملصقات الأرقام التسلسلية',
        confirmLabel: 'طباعة',
        labelCount: validEntries.length,
        initialConfig: savedConfig,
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
    final items = rawItems
        .where((e) => e is Map)
        .map((e) => _JsonMap.from(e as Map))
        .toList();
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
    if (!context.mounted) return false;
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _ItemFormDialog(
        existing: existing,
        warehouses: warehouses,
        initialBarcode: initialBarcode,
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
        .where((e) => e is Map)
        .map((e) => _JsonMap.from(e as Map))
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
        .where((e) => e is Map)
        .map((e) => _JsonMap.from(e as Map))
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
        .where((e) => e is Map)
        .map((e) => _JsonMap.from(e as Map))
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
        .where((e) => e is Map)
        .map((e) => _JsonMap.from(e as Map))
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
  static final RegExp _arabicRegex = RegExp(r'[\u0600-\u06FF]');

  // 0: الأصناف، 1: المستودعات، 2: التسويات، 3: التحويلات، 4: الأرقام التسلسلية
  int _activeTab = 0;
  bool _loading = true;
  bool _initialActionHandled = false;
  String _itemQuery = '';
  String _stockFilter = 'الكل';
  String _serialQuery = '';
  String _serialStatusFilter = 'الكل';
  _LabelPrintConfig _labelConfig = _LabelPrintConfig.defaultConfig;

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
    if (hasArabicFont && _arabicRegex.hasMatch(text)) {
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

  Future<void> _generateBarcodeForSingleItem(_JsonMap item) async {
    try {
      final newCode = await _generateBarcodeForSingleItemDb(item);
      await _loadAll();
      if (newCode != null) {
        _showSnack('تم توليد وحفظ الباركود: $newCode');
      }
    } catch (e) {
      _showSnack('تعذر توليد الباركود: $e', isError: true);
    }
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
              await txn.update(
                'item_serials',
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
              await txn.update(
                'item_serials',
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

  Future<void> _openAdjustmentDialog({_JsonMap? initialItem}) async {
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
        initialItem: initialItem,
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

  Future<void> _openTransferDialog({_JsonMap? initialItem}) async {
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
        initialItem: initialItem,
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

  Future<void> _openLabelSettingsDialog() async {
    final req = await showDialog<_SerialPrintRequest>(
      context: context,
      builder: (ctx) => _SerialLabelPrintDialog(
        title: 'إعداد مقاس ملصق الباركود',
        confirmLabel: 'حفظ المقاس',
        labelCount: 0,
        initialConfig: _labelConfig,
        defaultSaveAsDefault: true,
      ),
    );
    if (req == null) return;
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
      ),
    );
    if (req == null) return;

    await _applyLabelConfig(req.config, saveAsDefault: req.saveAsDefault);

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
        config: req.config,
      );
      return;
    }

    await _printBarcodeLabelsPdf(
      item,
      req.count,
      includeItemSerial: req.includeItemSerial,
      config: req.config,
    );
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
      _showSnack('لا توجد أرقام تسلسلية صالحة للطباعة (ASCII).', isError: true);
      return;
    }

    final req = await showDialog<_SerialPrintRequest>(
      context: context,
      builder: (ctx) => _SerialLabelPrintDialog(
        title: 'طباعة ملصقات الأرقام التسلسلية',
        confirmLabel: 'طباعة',
        labelCount: validEntries.length,
        initialConfig: _labelConfig,
      ),
    );
    if (req == null) return;

    await _applyLabelConfig(req.config, saveAsDefault: req.saveAsDefault);

    await _printSerialLabelsPdf(
      validEntries,
      fileTag: fileTag,
      config: req.config,
    );
  }

  static pw.Widget _buildSingleLabelWidget(
    _LabelPrintItem item, {
    required _LabelPrintConfig config,
    required bool hasArabicFont,
    required bool withBorder,
  }) {
    final bool compact = config.isCompact;
    final bool veryShort = !config.isA4Grid && config.heightMm <= 16.0;

    final double headerSize = compact ? 4.4 : 5.8;
    final double nameSize = veryShort ? 4.5 : (compact ? 5.6 : 7.3);
    final double codeSize = veryShort ? 4.2 : (compact ? 5.1 : 6.4);
    final double metaSize = veryShort ? 3.9 : (compact ? 4.6 : 5.9);
    final double gap = veryShort ? 0.5 : (compact ? 0.8 : 1.5);

    final bool hasSku = config.includeSku && item.sku.trim().isNotEmpty;
    final bool hasPrice = config.includePrice && item.price > 0;
    final bool hasSerial = item.serialLine.trim().isNotEmpty;

    final String headerText = item.isSerialLabel
        ? 'ONYX NEBRAS ERP | SERIAL'
        : 'ONYX NEBRAS ERP';

    final String mainCodeText = item.isSerialLabel
        ? 'S/N: ${item.serialLine.trim()}'
        : item.barcodeData;

    final bool showCompactHeader = config.includeHeader && !veryShort;
    final bool showHeader = compact ? showCompactHeader : config.includeHeader;

    final bool showExtraBottomRow =
        hasSku || hasPrice || (!item.isSerialLabel && hasSerial);

    final List<String> metaParts = [];
    if (hasSku && (item.isSerialLabel || item.sku.trim() != item.barcodeData)) {
      metaParts.add('SKU: ${item.sku.trim()}');
    }
    if (!item.isSerialLabel && hasSerial) {
      metaParts.add('S/N: ${item.serialLine.trim()}');
    }

    final pw.Widget content = pw.Column(
      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        if (showHeader) ...[
          pw.Text(
            headerText,
            maxLines: 1,
            textAlign: pw.TextAlign.center,
            textDirection: pw.TextDirection.ltr,
            style: pw.TextStyle(
              fontSize: headerSize,
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.grey700,
            ),
          ),
          pw.SizedBox(height: gap),
        ],
        pw.Text(
          item.itemName,
          maxLines: 1,
          textAlign: pw.TextAlign.center,
          textDirection: _textDir(
            item.itemName,
            hasArabicFont: hasArabicFont,
          ),
          style: pw.TextStyle(
            fontSize: nameSize,
            fontWeight: pw.FontWeight.bold,
          ),
        ),
        pw.SizedBox(height: gap),
        pw.Expanded(
          child: pw.Padding(
            padding: pw.EdgeInsets.symmetric(
              horizontal: (compact ? 0.8 : 1.5) * PdfPageFormat.mm,
            ),
            child: pw.BarcodeWidget(
              barcode: _selectPdfBarcode(item.barcodeData),
              data: item.barcodeData,
              drawText: false,
              width: double.infinity,
              height: double.infinity,
            ),
          ),
        ),
        pw.SizedBox(height: gap),
        if (!item.isSerialLabel && hasPrice && !hasSku && !hasSerial)
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text(
                item.barcodeData,
                maxLines: 1,
                textDirection: pw.TextDirection.ltr,
                style: pw.TextStyle(
                  fontSize: codeSize,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
              pw.Text(
                '\$${item.price.toStringAsFixed(2)}',
                maxLines: 1,
                textDirection: pw.TextDirection.ltr,
                style: pw.TextStyle(
                  fontSize: compact ? codeSize : codeSize + 0.8,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
            ],
          )
        else ...[
          pw.Text(
            mainCodeText,
            maxLines: 1,
            textAlign: pw.TextAlign.center,
            textDirection: pw.TextDirection.ltr,
            style: pw.TextStyle(
              fontSize: codeSize,
              fontWeight: pw.FontWeight.bold,
            ),
          ),
          if (showExtraBottomRow && (metaParts.isNotEmpty || hasPrice)) ...[
            pw.SizedBox(height: gap * 0.6),
            if (metaParts.isNotEmpty && hasPrice)
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Expanded(
                    child: pw.Text(
                      metaParts.join(' | '),
                      maxLines: 1,
                      textDirection: pw.TextDirection.ltr,
                      style: pw.TextStyle(
                        fontSize: metaSize,
                        color: PdfColors.grey700,
                      ),
                    ),
                  ),
                  pw.SizedBox(width: 2),
                  pw.Text(
                    '\$${item.price.toStringAsFixed(2)}',
                    maxLines: 1,
                    textDirection: pw.TextDirection.ltr,
                    style: pw.TextStyle(
                      fontSize: metaSize + 0.4,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                ],
              )
            else
              pw.Text(
                metaParts.isNotEmpty
                    ? metaParts.join(' | ')
                    : '\$${item.price.toStringAsFixed(2)}',
                maxLines: 1,
                textAlign: pw.TextAlign.center,
                textDirection: pw.TextDirection.ltr,
                style: pw.TextStyle(
                  fontSize: metaSize,
                  fontWeight:
                      hasPrice ? pw.FontWeight.bold : pw.FontWeight.normal,
                  color: hasPrice ? PdfColors.black : PdfColors.grey700,
                ),
              ),
          ],
        ],
      ],
    );

    final double padH = (compact ? 1.5 : 2.2) * PdfPageFormat.mm;
    final double padV =
        (veryShort ? 0.7 : (compact ? 1.0 : 1.8)) * PdfPageFormat.mm;

    return pw.Container(
      padding: pw.EdgeInsets.symmetric(horizontal: padH, vertical: padV),
      decoration: withBorder
          ? pw.BoxDecoration(
              border: pw.Border.all(color: PdfColors.grey400, width: 0.5),
              borderRadius: pw.BorderRadius.circular(1.5),
            )
          : null,
      child: content,
    );
  }

  static Future<void> _printLabelItemsPdf({
    required List<_LabelPrintItem> items,
    required _LabelPrintConfig config,
    required String fileName,
  }) async {
    await _loadPdfFontsIfAvailable();
    final baseFont = _pdfRegularFont ?? _pdfBoldFont;
    final boldFont = _pdfBoldFont ?? _pdfRegularFont;
    final hasArabicFont = baseFont != null;
    final theme = baseFont != null
        ? pw.ThemeData.withFont(base: baseFont, bold: boldFont ?? baseFont)
        : null;

    final doc = pw.Document(theme: theme);
    final pageFormat = config.pageFormat;

    if (config.isA4Grid) {
      final int cols = config.a4Columns.clamp(2, 5).toInt();
      final int rows = config.a4Rows.clamp(4, 12).toInt();
      final int perPage = cols * rows;
      const double marginH = 8.0;
      const double marginV = 10.0;
      const double gapMm = 3.0;
      final double cellHeight =
          ((297.0 - (marginV * 2) - ((rows - 1) * gapMm)) / rows) *
              PdfPageFormat.mm;

      for (int start = 0; start < items.length; start += perPage) {
        final chunk = items.skip(start).take(perPage).toList();
        doc.addPage(
          pw.Page(
            pageFormat: PdfPageFormat.a4,
            margin: const pw.EdgeInsets.symmetric(
              horizontal: marginH * PdfPageFormat.mm,
              vertical: marginV * PdfPageFormat.mm,
            ),
            build: (pw.Context ctx) {
              return pw.Column(
                children: List.generate(rows, (r) {
                  final rowStart = r * cols;
                  if (rowStart >= chunk.length) return pw.SizedBox();
                  return pw.Padding(
                    padding: pw.EdgeInsets.only(
                      bottom: r < rows - 1 ? gapMm * PdfPageFormat.mm : 0,
                    ),
                    child: pw.Row(
                      children: List.generate(cols, (c) {
                        final idx = rowStart + c;
                        return pw.Expanded(
                          child: pw.Padding(
                            padding: pw.EdgeInsets.only(
                              right:
                                  c < cols - 1 ? gapMm * PdfPageFormat.mm : 0,
                            ),
                            child: idx < chunk.length
                                ? pw.SizedBox(
                                    height: cellHeight,
                                    child: _buildSingleLabelWidget(
                                      chunk[idx],
                                      config: config,
                                      hasArabicFont: hasArabicFont,
                                      withBorder: true,
                                    ),
                                  )
                                : pw.SizedBox(height: cellHeight),
                          ),
                        );
                      }),
                    ),
                  );
                }),
              );
            },
          ),
        );
      }
    } else {
      for (final item in items) {
        doc.addPage(
          pw.Page(
            pageFormat: pageFormat,
            margin: pw.EdgeInsets.zero,
            build: (pw.Context ctx) {
              return _buildSingleLabelWidget(
                item,
                config: config,
                hasArabicFont: hasArabicFont,
                withBorder: false,
              );
            },
          ),
        );
      }
    }

    await Printing.layoutPdf(
      format: pageFormat,
      name: fileName,
      onLayout: (PdfPageFormat format) async => doc.save(),
    );
  }

  static Future<void> _printBarcodeLabelsPdfCore(
    _JsonMap item,
    int count, {
    bool includeItemSerial = false,
    required _LabelPrintConfig config,
  }) async {
    await _loadPdfFontsIfAvailable();
    final hasArabicFont = (_pdfRegularFont ?? _pdfBoldFont) != null;
    final safeCount = count.clamp(1, 100).toInt();
    final code = _safeAsciiBarcodeOf(item);
    final rawName = _dlgItemName(item);
    final labelName = hasArabicFont
        ? rawName
        : _pdfSafeTextStatic(rawName, 'Item #${item['id'] ?? code}');
    final price = _dlgItemSale(item);
    final sn = _dlgItemSerial(item);
    final showSn =
        includeItemSerial && sn.isNotEmpty && _code128TextRegex.hasMatch(sn);

    final items = List.generate(
      safeCount,
      (_) => _LabelPrintItem(
        itemName: labelName,
        barcodeData: code,
        sku: code,
        price: price,
        serialLine: showSn ? sn : '',
        isSerialLabel: false,
      ),
    );

    await _printLabelItemsPdf(
      items: items,
      config: config,
      fileName: 'barcode_$code.pdf',
    );
  }

  static Future<void> _printSerialLabelsPdfCore(
    List<_JsonMap> serialEntries, {
    String fileTag = 'serials',
    required _LabelPrintConfig config,
  }) async {
    final validEntries = serialEntries.where((e) {
      final sn = '${e['serial_no'] ?? ''}'.trim();
      return sn.isNotEmpty && _code128TextRegex.hasMatch(sn);
    }).take(200).toList();

    if (validEntries.isEmpty) {
      throw StateError('لا توجد أرقام تسلسلية صالحة للطباعة (ASCII).');
    }

    await _loadPdfFontsIfAvailable();
    final hasArabicFont = (_pdfRegularFont ?? _pdfBoldFont) != null;

    final items = validEntries.map((entry) {
      final sn = '${entry['serial_no'] ?? ''}'.trim();
      final rawName = '${entry['item_name'] ?? 'Item'}'.trim();
      final labelName =
          hasArabicFont ? rawName : _pdfSafeTextStatic(rawName, 'Item');
      final itemCode = '${entry['item_barcode'] ?? ''}'.trim();
      final price = _parseAnyDouble(entry['price']);
      return _LabelPrintItem(
        itemName: labelName,
        barcodeData: sn,
        sku: itemCode,
        price: price,
        serialLine: sn,
        isSerialLabel: true,
      );
    }).toList();

    final safeTag = _sanitizeAsciiPrefix(fileTag, fallback: 'SERIALS');
    await _printLabelItemsPdf(
      items: items,
      config: config,
      fileName: 'serial_labels_$safeTag.pdf',
    );
  }

  Future<void> _printBarcodeLabelsPdf(
    _JsonMap item,
    int count, {
    bool includeItemSerial = false,
    _LabelPrintConfig? config,
  }) async {
    try {
      await _printBarcodeLabelsPdfCore(
        item,
        count,
        includeItemSerial: includeItemSerial,
        config: config ?? _labelConfig,
      );
    } catch (e) {
      _showSnack('تعذر طباعة ملصقات الباركود: $e', isError: true);
    }
  }

  Future<void> _printSerialLabelsPdf(
    List<_JsonMap> serialEntries, {
    String fileTag = 'serials',
    _LabelPrintConfig? config,
  }) async {
    try {
      await _printSerialLabelsPdfCore(
        serialEntries,
        fileTag: fileTag,
        config: config ?? _labelConfig,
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
        format: PdfPageFormat.a4,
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
        format: PdfPageFormat.a5,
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
              OutlinedButton.icon(
                onPressed: scanAndHandleBarcode,
                icon: const Icon(Icons.qr_code_scanner_rounded, size: 17),
                label: const Text('مسح بالكاميرا'),
              ),
              if (_activeTab == 0 || _activeTab == 4)
                OutlinedButton.icon(
                  onPressed: openBarcodePrintPicker,
                  icon: const Icon(Icons.qr_code_2_rounded, size: 17),
                  label: const Text('طباعة باركود'),
                ),
              if (_activeTab == 0 || _activeTab == 4)
                OutlinedButton.icon(
                  onPressed: _openLabelSettingsDialog,
                  icon: const Icon(Icons.straighten_rounded, size: 17),
                  label: Text('مقاس الملصق: ${_labelConfig.displaySummary}'),
                ),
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
                            if (!mounted ||
                                code == null ||
                                code.trim().isEmpty) {
                              return;
                            }
                            _searchCtrl.text = code.trim();
                            setState(() => _itemQuery = code.trim());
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
                              PopupMenuButton<String>(
                                tooltip: 'المزيد من الخيارات',
                                icon: Icon(
                                  Icons.more_vert_rounded,
                                  size: 20,
                                  color: mutedColor,
                                ),
                                onSelected: (val) {
                                  switch (val) {
                                    case 'single_sn':
                                      _openSingleSerialDialog(initialItem: it);
                                      break;
                                    case 'adjust':
                                      _openAdjustmentDialog(initialItem: it);
                                      break;
                                    case 'transfer':
                                      _openTransferDialog(initialItem: it);
                                      break;
                                    case 'generate_code':
                                      _generateBarcodeForSingleItem(it);
                                      break;
                                    case 'copy_code':
                                      Clipboard.setData(
                                        ClipboardData(text: code),
                                      );
                                      _showSnack('تم نسخ الباركود: $code');
                                      break;
                                  }
                                },
                                itemBuilder: (_) => [
                                  const PopupMenuItem(
                                    value: 'single_sn',
                                    child: Text('إضافة رقم تسلسلي / IMEI مفرد'),
                                  ),
                                  const PopupMenuItem(
                                    value: 'adjust',
                                    child: Text('تسوية جردية لهذا الصنف'),
                                  ),
                                  const PopupMenuItem(
                                    value: 'transfer',
                                    child: Text('تحويل مخزني لهذا الصنف'),
                                  ),
                                  if (code.isEmpty)
                                    const PopupMenuItem(
                                      value: 'generate_code',
                                      child: Text('توليد باركود للصنف'),
                                    )
                                  else
                                    const PopupMenuItem(
                                      value: 'copy_code',
                                      child: Text('نسخ الباركود'),
                                    ),
                                ],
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
                        : () => _promptAndPrintSerials(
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
                            if (!mounted ||
                                code == null ||
                                code.trim().isEmpty) {
                              return;
                            }
                            _serialSearchCtrl.text = code.trim();
                            setState(() => _serialQuery = code.trim());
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
                          _promptAndPrintSerials(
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
Future<String?> _showBarcodeNotFoundDialog(
  BuildContext context,
  String cleanCode,
) {
  return showDialog<String>(
    context: context,
    builder: (ctx) => Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.qr_code_2_rounded, color: AppTheme.accentGold),
            SizedBox(width: 8),
            Expanded(child: Text('الرمز غير مسجل')),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('لم يتم العثور على صنف أو رقم تسلسلي مطابق للرمز:'),
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              decoration: BoxDecoration(
                color: _tint(AppTheme.primaryTeal, 0.1),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: _tint(AppTheme.primaryTeal, 0.35)),
              ),
              child: Directionality(
                textDirection: TextDirection.ltr,
                child: SelectableText(
                  cleanCode,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 14,
                  ),
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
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
            icon: const Icon(Icons.add_rounded, size: 18),
            label: const Text('إضافة صنف جديد'),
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
}) {
  final isDark = AppTheme.isDark;
  final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
  final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
  final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;
  final name = _dlgItemName(item);
  final code = _dlgItemCode(item);
  final qty = _dlgItemQty(item);
  final unit = _dlgItemUnit(item);
  final sale = _dlgItemSale(item);

  Widget actionTile(
    String value,
    IconData icon,
    String label, {
    Color? color,
  }) {
    final c = color ?? (isDark ? AppTheme.lightGold : AppTheme.primaryTeal);
    return ListTile(
      dense: true,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      leading: Container(
        padding: const EdgeInsets.all(7),
        decoration: BoxDecoration(
          color: _tint(c, 0.14),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Icon(icon, size: 18, color: c),
      ),
      title: Text(
        label,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w700,
          color: titleColor,
        ),
      ),
      trailing: Icon(Icons.chevron_left_rounded, size: 18, color: mutedColor),
      onTap: () => Navigator.of(context).pop(value),
    );
  }

  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => Directionality(
      textDirection: TextDirection.rtl,
      child: Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(ctx).size.height * 0.85,
        ),
        decoration: BoxDecoration(
          color: isDark ? AppTheme.darkSurface : Colors.white,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          border: Border.all(color: borderColor),
        ),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 42,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      color: borderColor,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: borderColor),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: titleColor,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${code.isEmpty ? "بدون باركود" : "باركود: $code"}  •  الرصيد: ${_formatQtyValue(qty)} $unit  •  البيع: \$${sale.toStringAsFixed(2)}',
                        style: TextStyle(fontSize: 11.5, color: mutedColor),
                      ),
                      if (matchedSerial != null && matchedSerial.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: _tint(AppTheme.brightTeal, 0.16),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Directionality(
                            textDirection: TextDirection.ltr,
                            child: Text(
                              'S/N: $matchedSerial',
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.bold,
                                color: AppTheme.brightTeal,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                if (canLocateInTable)
                  actionTile(
                    'locate',
                    Icons.manage_search_rounded,
                    'إظهار في جدول المخزن',
                    color: AppTheme.brightTeal,
                  ),
                actionTile(
                  'print',
                  Icons.qr_code_2_rounded,
                  'طباعة ملصقات باركود الصنف',
                ),
                if (matchedSerial != null && matchedSerial.isNotEmpty)
                  actionTile(
                    'print_serial',
                    Icons.print_rounded,
                    'طباعة ملصق الرقم التسلسلي ($matchedSerial)',
                    color: AppTheme.accentGold,
                  ),
                actionTile('edit', Icons.edit_outlined, 'تعديل بيانات الصنف'),
                actionTile(
                  'batch_sn',
                  Icons.auto_fix_high_rounded,
                  'توليد دفعة أرقام تسلسلية',
                  color: AppTheme.successGreen,
                ),
                actionTile(
                  'single_sn',
                  Icons.confirmation_number_outlined,
                  'إضافة رقم تسلسلي / IMEI مفرد',
                ),
                actionTile(
                  'adjust',
                  Icons.tune_rounded,
                  'تنفيذ تسوية جردية للصنف',
                  color: AppTheme.accentGold,
                ),
                actionTile(
                  'transfer',
                  Icons.swap_horiz_rounded,
                  'تحويل مخزني بين المستودعات',
                  color: AppTheme.brightTeal,
                ),
                if (code.isEmpty)
                  actionTile(
                    'generate_code',
                    Icons.qr_code_rounded,
                    'توليد باركود تلقائي للصنف',
                    color: AppTheme.successGreen,
                  )
                else
                  actionTile(
                    'copy_code',
                    Icons.copy_rounded,
                    'نسخ الباركود ($code)',
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class _InventoryItemPickerSheet extends StatefulWidget {
  final String title;
  final List<_JsonMap> items;
  final String initialLabelSummary;
  final Future<String> Function() getLabelSummary;
  final Future<void> Function() onOpenLabelSettings;

  const _InventoryItemPickerSheet({
    required this.title,
    required this.items,
    required this.initialLabelSummary,
    required this.getLabelSummary,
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

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDark;
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;
    final list = _filtered;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(context).viewInsets.bottom,
        ),
        child: Container(
          height: MediaQuery.of(context).size.height * 0.78,
          decoration: BoxDecoration(
            color: isDark ? AppTheme.darkSurface : Colors.white,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
            border: Border.all(color: borderColor),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              children: [
                Container(
                  width: 42,
                  height: 4,
                  margin: const EdgeInsets.only(top: 10, bottom: 10),
                  decoration: BoxDecoration(
                    color: borderColor,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          widget.title,
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w800,
                            color: titleColor,
                          ),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: () async {
                          await widget.onOpenLabelSettings();
                          final updated = await widget.getLabelSummary();
                          if (!mounted) return;
                          setState(() => _labelSummary = updated);
                        },
                        icon: const Icon(Icons.straighten_rounded, size: 17),
                        label: Text(
                          _labelSummary,
                          style: const TextStyle(fontSize: 11.5),
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
                  child: TextField(
                    controller: _searchCtrl,
                    onChanged: (v) => setState(() => _query = v),
                    decoration: InputDecoration(
                      hintText: 'ابحث باسم الصنف أو الباركود...',
                      prefixIcon: const Icon(Icons.search_rounded),
                      isDense: true,
                      suffixIcon: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: 'مسح بالكاميرا',
                            onPressed: () async {
                              final code =
                                  await BarcodeScannerSheet.scan(context);
                              if (!mounted ||
                                  code == null ||
                                  code.trim().isEmpty) {
                                return;
                              }
                              _searchCtrl.text = code.trim();
                              setState(() => _query = code.trim());
                            },
                            icon: const Icon(Icons.qr_code_scanner_rounded),
                          ),
                          if (_query.isNotEmpty)
                            IconButton(
                              onPressed: () {
                                _searchCtrl.clear();
                                setState(() => _query = '');
                              },
                              icon: const Icon(Icons.clear_rounded),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                Divider(height: 1, color: borderColor),
                Expanded(
                  child: list.isEmpty
                      ? Center(
                          child: Text(
                            'لا توجد أصناف مطابقة للبحث',
                            style: TextStyle(color: mutedColor),
                          ),
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.all(12),
                          itemCount: list.length,
                          separatorBuilder: (_, __) =>
                              const SizedBox(height: 8),
                          itemBuilder: (ctx, i) {
                            final it = list[i];
                            final name = _dlgItemName(it);
                            final code = _dlgItemCode(it);
                            final qty = _dlgItemQty(it);
                            final unit = _dlgItemUnit(it);
                            final sale = _dlgItemSale(it);
                            return InkWell(
                              borderRadius: BorderRadius.circular(12),
                              onTap: () => Navigator.of(context).pop(it),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 10,
                                ),
                                decoration: BoxDecoration(
                                  color: isDark
                                      ? AppTheme.darkCanvasBg
                                      : AppTheme.canvasBg,
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: borderColor),
                                ),
                                child: Row(
                                  children: [
                                    CircleAvatar(
                                      radius: 17,
                                      backgroundColor:
                                          _tint(AppTheme.primaryTeal, 0.14),
                                      child: const Icon(
                                        Icons.qr_code_2_rounded,
                                        color: AppTheme.primaryTeal,
                                        size: 18,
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
                                            style: TextStyle(
                                              fontSize: 13,
                                              fontWeight: FontWeight.bold,
                                              color: titleColor,
                                            ),
                                          ),
                                          Text(
                                            code.isEmpty
                                                ? 'سيُولّد رمز تلقائي عند الطباعة'
                                                : 'باركود: $code',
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
                                      crossAxisAlignment:
                                          CrossAxisAlignment.end,
                                      children: [
                                        Text(
                                          '${_formatQtyValue(qty)} $unit',
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.bold,
                                            color: titleColor,
                                          ),
                                        ),
                                        Text(
                                          '\$${sale.toStringAsFixed(2)}',
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: isDark
                                                ? AppTheme.lightGold
                                                : AppTheme.primaryTeal,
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
      ),
    );
  }
}

class _LabelSizeEditorSection extends StatefulWidget {
  final _LabelPrintConfig config;
  final ValueChanged<_LabelPrintConfig> onChanged;
  final String previewTitle;
  final String previewCode;

  const _LabelSizeEditorSection({
    required this.config,
    required this.onChanged,
    this.previewTitle = 'معاينة اسم الصنف',
    this.previewCode = 'ONX-00001',
  });

  @override
  State<_LabelSizeEditorSection> createState() =>
      _LabelSizeEditorSectionState();
}

class _LabelSizeEditorSectionState extends State<_LabelSizeEditorSection> {
  late final TextEditingController _widthCtrl;
  late final TextEditingController _heightCtrl;

  @override
  void initState() {
    super.initState();
    _widthCtrl =
        TextEditingController(text: _formatMm(widget.config.widthMm));
    _heightCtrl =
        TextEditingController(text: _formatMm(widget.config.heightMm));
  }

  @override
  void dispose() {
    _widthCtrl.dispose();
    _heightCtrl.dispose();
    super.dispose();
  }

  void _selectPreset(_LabelPreset preset) {
    final bool keepCustom = preset.id == 'custom' && !widget.config.isA4Grid;
    final double w = keepCustom ? widget.config.widthMm : preset.widthMm;
    final double h = keepCustom ? widget.config.heightMm : preset.heightMm;
    if (!preset.isA4Grid) {
      _widthCtrl.text = _formatMm(w);
      _heightCtrl.text = _formatMm(h);
    }
    widget.onChanged(
      widget.config.copyWith(
        presetId: preset.id,
        widthMm: w,
        heightMm: h,
        isA4Grid: preset.isA4Grid,
        a4Columns: preset.isA4Grid ? preset.a4Columns : widget.config.a4Columns,
        a4Rows: preset.isA4Grid ? preset.a4Rows : widget.config.a4Rows,
      ),
    );
  }

  void _emitCustomSize() {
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
    final isDark = AppTheme.isDark;
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;
    final aspect = cfg.isA4Grid
        ? 2.2
        : (cfg.widthMm / cfg.heightMm).clamp(1.1, 4.0).toDouble();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'مقاس الملصق / الورق',
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.bold,
            color: titleColor,
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: _kLabelPresets.map((p) {
            final selected = cfg.presetId == p.id;
            return ChoiceChip(
              label: Text(p.label, style: const TextStyle(fontSize: 11)),
              selected: selected,
              selectedColor: _tint(AppTheme.primaryTeal, 0.24),
              onSelected: (_) => _selectPreset(p),
            );
          }).toList(),
        ),
        if (cfg.presetId == 'custom' && !cfg.isA4Grid) ...[
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _widthCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  onChanged: (_) => _emitCustomSize(),
                  decoration: const InputDecoration(
                    labelText: 'العرض (مم)',
                    helperText: '25 - 210',
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _heightCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  onChanged: (_) => _emitCustomSize(),
                  decoration: const InputDecoration(
                    labelText: 'الارتفاع (مم)',
                    helperText: '12 - 297',
                    isDense: true,
                  ),
                ),
              ),
            ],
          ),
        ],
        if (cfg.isA4Grid) ...[
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<int>(
                  key: ValueKey('a4_cols_${cfg.a4Columns}'),
                  initialValue: cfg.a4Columns,
                  isDense: true,
                  decoration: const InputDecoration(
                    labelText: 'الأعمدة في الصفحة',
                    isDense: true,
                  ),
                  items: [2, 3, 4, 5]
                      .map((c) => DropdownMenuItem(value: c, child: Text('$c')))
                      .toList(),
                  onChanged: (v) {
                    if (v == null) return;
                    widget.onChanged(cfg.copyWith(a4Columns: v));
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: DropdownButtonFormField<int>(
                  key: ValueKey('a4_rows_${cfg.a4Rows}'),
                  initialValue: cfg.a4Rows,
                  isDense: true,
                  decoration: const InputDecoration(
                    labelText: 'الصفوف في الصفحة',
                    isDense: true,
                  ),
                  items: [4, 5, 6, 7, 8, 9, 10, 11, 12]
                      .map((r) => DropdownMenuItem(value: r, child: Text('$r')))
                      .toList(),
                  onChanged: (v) {
                    if (v == null) return;
                    widget.onChanged(cfg.copyWith(a4Rows: v));
                  },
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 6),
        CheckboxListTile(
          value: cfg.includeHeader,
          dense: true,
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          title: const Text(
            'إظهار ترويسة النظام (ONYX NEBRAS ERP)',
            style: TextStyle(fontSize: 12),
          ),
          onChanged: (v) =>
              widget.onChanged(cfg.copyWith(includeHeader: v ?? false)),
        ),
        CheckboxListTile(
          value: cfg.includeSku,
          dense: true,
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          title: const Text(
            'إظهار رمز SKU / الباركود الإضافي',
            style: TextStyle(fontSize: 12),
          ),
          onChanged: (v) =>
              widget.onChanged(cfg.copyWith(includeSku: v ?? false)),
        ),
        CheckboxListTile(
          value: cfg.includePrice,
          dense: true,
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          title: const Text(
            'إظهار سعر البيع على الملصق',
            style: TextStyle(fontSize: 12),
          ),
          onChanged: (v) =>
              widget.onChanged(cfg.copyWith(includePrice: v ?? false)),
        ),
        const SizedBox(height: 6),
        Center(
          child: Container(
            constraints: const BoxConstraints(maxWidth: 260),
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: borderColor),
            ),
            child: Column(
              children: [
                Text(
                  'معاينة تخطيطية (${cfg.displaySummary})',
                  style: TextStyle(fontSize: 10.5, color: mutedColor),
                ),
                const SizedBox(height: 6),
                AspectRatio(
                  aspectRatio: aspect,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(color: Colors.black54, width: 0.9),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        if (cfg.includeHeader)
                          const Text(
                            'ONYX NEBRAS ERP',
                            maxLines: 1,
                            style: TextStyle(
                              fontSize: 7,
                              fontWeight: FontWeight.bold,
                              color: Colors.black54,
                            ),
                          ),
                        Text(
                          widget.previewTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 8.5,
                            fontWeight: FontWeight.bold,
                            color: Colors.black87,
                          ),
                        ),
                        Expanded(
                          child: Container(
                            width: double.infinity,
                            margin: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: const BoxDecoration(
                              gradient: LinearGradient(
                                colors: [
                                  Colors.black,
                                  Colors.white,
                                  Colors.black,
                                  Colors.black,
                                  Colors.white,
                                  Colors.black,
                                  Colors.white,
                                  Colors.black,
                                  Colors.white,
                                  Colors.black,
                                  Colors.black,
                                  Colors.white,
                                  Colors.black,
                                ],
                              ),
                            ),
                          ),
                        ),
                        Text(
                          cfg.includePrice
                              ? '${widget.previewCode}   \$10.00'
                              : widget.previewCode,
                          maxLines: 1,
                          style: const TextStyle(
                            fontSize: 7.5,
                            fontWeight: FontWeight.bold,
                            color: Colors.black,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _BarcodePrintDialog extends StatefulWidget {
  final String itemName;
  final String barcodeValue;
  final String itemSerial;
  final List<String> availableSerials;
  final _LabelPrintConfig initialConfig;

  const _BarcodePrintDialog({
    required this.itemName,
    required this.barcodeValue,
    required this.itemSerial,
    required this.availableSerials,
    required this.initialConfig,
  });

  @override
  State<_BarcodePrintDialog> createState() => _BarcodePrintDialogState();
}

class _BarcodePrintDialogState extends State<_BarcodePrintDialog> {
  final _countCtrl = TextEditingController(text: '1');
  bool _printSerials = false;
  bool _includeItemSerial = false;
  bool _saveAsDefault = true;
  late _LabelPrintConfig _config;
  late final Set<String> _selectedSerials;

  @override
  void initState() {
    super.initState();
    _config = widget.initialConfig;
    _includeItemSerial = widget.itemSerial.isNotEmpty;
    _selectedSerials = widget.availableSerials.take(50).toSet();
  }

  @override
  void dispose() {
    _countCtrl.dispose();
    super.dispose();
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
      Navigator.of(context).pop(
        _BarcodePrintRequest(
          printSerials: true,
          count: _selectedSerials.length,
          includeItemSerial: false,
          serials: widget.availableSerials
              .where(_selectedSerials.contains)
              .toList(),
          config: _config,
          saveAsDefault: _saveAsDefault,
        ),
      );
      return;
    }

    final count = _parseIntSafe(_countCtrl.text, fallback: 1).clamp(1, 100);
    Navigator.of(context).pop(
      _BarcodePrintRequest(
        printSerials: false,
        count: count,
        includeItemSerial: _includeItemSerial,
        serials: const [],
        config: _config,
        saveAsDefault: _saveAsDefault,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasSerials = widget.availableSerials.isNotEmpty;
    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.qr_code_2_rounded, color: AppTheme.primaryTeal),
            SizedBox(width: 8),
            Expanded(child: Text('طباعة ملصقات الباركود')),
          ],
        ),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.itemName,
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 13.5,
                  ),
                ),
                Directionality(
                  textDirection: TextDirection.ltr,
                  child: Text(
                    widget.barcodeValue,
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: AppTheme.textMuted,
                    ),
                  ),
                ),
                if (hasSerials) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    children: [
                      ChoiceChip(
                        label: const Text('باركود الصنف'),
                        selected: !_printSerials,
                        selectedColor: _tint(AppTheme.primaryTeal, 0.24),
                        onSelected: (_) =>
                            setState(() => _printSerials = false),
                      ),
                      ChoiceChip(
                        label: Text(
                          'الأرقام التسلسلية (${widget.availableSerials.length})',
                        ),
                        selected: _printSerials,
                        selectedColor: _tint(AppTheme.primaryTeal, 0.24),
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
                    decoration: const InputDecoration(
                      labelText: 'عدد الملصقات (1 - 100)',
                      prefixIcon: Icon(Icons.layers_rounded),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    children: [1, 5, 10, 20, 50].map((n) {
                      return ActionChip(
                        label: Text('$n', style: const TextStyle(fontSize: 11)),
                        onPressed: () =>
                            setState(() => _countCtrl.text = '$n'),
                      );
                    }).toList(),
                  ),
                  if (widget.itemSerial.isNotEmpty)
                    CheckboxListTile(
                      value: _includeItemSerial,
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      title: Text(
                        'إظهار السيريال الأساسي (${widget.itemSerial})',
                        style: const TextStyle(fontSize: 12),
                      ),
                      onChanged: (v) =>
                          setState(() => _includeItemSerial = v ?? false),
                    ),
                ] else ...[
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'المحدد: ${_selectedSerials.length}',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Wrap(
                        spacing: 6,
                        children: [
                          TextButton(
                            onPressed: () => setState(() {
                              _selectedSerials
                                ..clear()
                                ..addAll(widget.availableSerials);
                            }),
                            child: const Text('تحديد الكل'),
                          ),
                          TextButton(
                            onPressed: () =>
                                setState(() => _selectedSerials.clear()),
                            child: const Text('مسح'),
                          ),
                        ],
                      ),
                    ],
                  ),
                  Container(
                    constraints: const BoxConstraints(maxHeight: 150),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: AppTheme.isDark
                            ? AppTheme.darkBorder
                            : AppTheme.borderLight,
                      ),
                    ),
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: widget.availableSerials.length,
                      itemBuilder: (ctx, i) {
                        final sn = widget.availableSerials[i];
                        return CheckboxListTile(
                          value: _selectedSerials.contains(sn),
                          dense: true,
                          controlAffinity: ListTileControlAffinity.leading,
                          title: Directionality(
                            textDirection: TextDirection.ltr,
                            child: Text(
                              sn,
                              style: const TextStyle(fontSize: 12),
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
                const Divider(height: 18),
                _LabelSizeEditorSection(
                  config: _config,
                  onChanged: (next) => setState(() => _config = next),
                  previewTitle: widget.itemName,
                  previewCode: _printSerials && _selectedSerials.isNotEmpty
                      ? 'S/N: ${_selectedSerials.first}'
                      : widget.barcodeValue,
                ),
                CheckboxListTile(
                  value: _saveAsDefault,
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text(
                    'حفظ هذا المقاس كإعداد افتراضي للنظام',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                  ),
                  onChanged: (v) =>
                      setState(() => _saveAsDefault = v ?? false),
                ),
              ],
            ),
          ),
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
            onPressed: _submit,
            icon: const Icon(Icons.print_rounded, size: 18),
            label: Text(_printSerials ? 'طباعة السيريالات' : 'طباعة الملصقات'),
          ),
        ],
      ),
    );
  }
}

class _SerialLabelPrintDialog extends StatefulWidget {
  final String title;
  final String confirmLabel;
  final int labelCount;
  final _LabelPrintConfig initialConfig;
  final bool defaultSaveAsDefault;

  const _SerialLabelPrintDialog({
    required this.title,
    required this.confirmLabel,
    required this.labelCount,
    required this.initialConfig,
    this.defaultSaveAsDefault = false,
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
    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: Row(
          children: [
            const Icon(Icons.straighten_rounded, color: AppTheme.primaryTeal),
            const SizedBox(width: 8),
            Expanded(child: Text(widget.title)),
          ],
        ),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (widget.labelCount > 0) ...[
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: _tint(AppTheme.primaryTeal, 0.1),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      'عدد الملصقات المجهزة للطباعة: ${widget.labelCount}',
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                _LabelSizeEditorSection(
                  config: _config,
                  onChanged: (next) => setState(() => _config = next),
                  previewTitle: widget.labelCount > 0
                      ? 'ملصق رقم تسلسلي'
                      : 'معاينة اسم الصنف',
                  previewCode: widget.labelCount > 0
                      ? 'S/N: SN-2026-0001'
                      : 'ONX-00001',
                ),
                if (!widget.defaultSaveAsDefault)
                  CheckboxListTile(
                    value: _saveAsDefault,
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: const Text(
                      'حفظ هذا المقاس كإعداد افتراضي للنظام',
                      style:
                          TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                    ),
                    onChanged: (v) =>
                        setState(() => _saveAsDefault = v ?? false),
                  ),
              ],
            ),
          ),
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
            onPressed: () => Navigator.of(context).pop(
              _SerialPrintRequest(
                config: _config,
                saveAsDefault: _saveAsDefault,
              ),
            ),
            icon: Icon(
              widget.labelCount > 0 ? Icons.print_rounded : Icons.save_rounded,
              size: 18,
            ),
            label: Text(widget.confirmLabel),
          ),
        ],
      ),
    );
  }
}

class _ItemFormDialog extends StatefulWidget {
  final _JsonMap? existing;
  final List<String> warehouses;
  final String? initialBarcode;

  const _ItemFormDialog({
    this.existing,
    required this.warehouses,
    this.initialBarcode,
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

  late final List<String> _warehouseOptions;
  late String _selectedWarehouse;
  bool _saving = false;
  bool _generatingCode = false;

  bool get _isEdit => widget.existing != null;

  @override
  void initState() {
    super.initState();
    _warehouseOptions = [...widget.warehouses];
    if (_warehouseOptions.isEmpty) {
      _warehouseOptions.add('المستودع الرئيسي');
    }

    final ex = widget.existing;
    if (ex != null) {
      _nameCtrl.text = _dlgItemName(ex);
      _barcodeCtrl.text = _dlgItemCode(ex);
      _serialCtrl.text = _dlgItemSerial(ex);
      _categoryCtrl.text = _dlgItemCategory(ex);
      _unitCtrl.text = _dlgItemUnit(ex);
      _costCtrl.text = '${_numOrInt(_dlgItemCost(ex))}';
      _saleCtrl.text = '${_numOrInt(_dlgItemSale(ex))}';
      _qtyCtrl.text = _formatQtyValue(_dlgItemQty(ex));
      _minQtyCtrl.text = _formatQtyValue(_dlgItemMinQty(ex));
      final wh = _dlgItemWarehouse(ex);
      if (!_warehouseOptions.contains(wh)) _warehouseOptions.add(wh);
      _selectedWarehouse = wh;
    } else {
      _barcodeCtrl.text = widget.initialBarcode?.trim() ?? '';
      _categoryCtrl.text = 'عام';
      _unitCtrl.text = 'حبة';
      _costCtrl.text = '0';
      _saleCtrl.text = '0';
      _qtyCtrl.text = '0';
      _minQtyCtrl.text = '15';
      _selectedWarehouse = _warehouseOptions.first;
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

  Future<void> _generateCode({required bool ean13}) async {
    setState(() => _generatingCode = true);
    try {
      final db = await DbHelper.instance.database;
      final code = await _generateUniqueBarcodeDb(db, ean13: ean13);
      if (!mounted) return;
      setState(() => _barcodeCtrl.text = code);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.dangerRed,
          content: Text('تعذر توليد الباركود: $e'),
        ),
      );
    } finally {
      if (mounted) setState(() => _generatingCode = false);
    }
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final name = _nameCtrl.text.trim();
    String barcode = _barcodeCtrl.text.trim();
    final serial = _serialCtrl.text.trim();
    final category = _categoryCtrl.text.trim().isEmpty
        ? 'عام'
        : _categoryCtrl.text.trim();
    final unit =
        _unitCtrl.text.trim().isEmpty ? 'حبة' : _unitCtrl.text.trim();
    final cost = _parseDoubleSafe(_costCtrl.text, fallback: 0.0);
    final sale = _parseDoubleSafe(_saleCtrl.text, fallback: 0.0);
    final qty = _parseDoubleSafe(_qtyCtrl.text, fallback: 0.0);
    final minQtyRaw = _parseDoubleSafe(_minQtyCtrl.text, fallback: 15.0);
    final minQty = minQtyRaw <= 0 ? 15.0 : minQtyRaw;

    if (barcode.isNotEmpty && !_asciiBarcodeRegex.hasMatch(barcode)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: AppTheme.dangerRed,
          content: Text('الباركود يجب أن يحتوي على أحرف إنجليزية وأرقام بدون مسافات.'),
        ),
      );
      return;
    }

    setState(() => _saving = true);
    try {
      final db = await DbHelper.instance.database;
      await db.transaction((txn) async {
        await _ensureInventoryTablesDb(txn);
        if (barcode.isEmpty) {
          barcode = await _generateUniqueBarcodeDb(txn, ean13: false);
        }

        final cols = await _readTableColumns(txn, 'items');
        final nameCol = _pickColumn(cols, ['name', 'item_name']);
        final codeCol = _pickColumn(cols, ['barcode', 'code', 'sku']);
        final snCol = _pickColumn(cols, ['serial_number', 'serial', 'imei']);
        final catCol = _pickColumn(cols, ['category', 'group_name', 'cat']);
        final costCol = _pickColumn(
          cols,
          ['cost_price', 'buy_price', 'purchase_price', 'cost'],
        );
        final saleCol = _pickColumn(cols, ['sale_price', 'price', 'unit_price']);
        final qtyCol = _pickColumn(cols, ['qty', 'quantity', 'stock']);
        final minCol = _pickColumn(cols, ['min_qty', 'reorder_level']);
        final whCol = _pickColumn(cols, ['warehouse', 'warehouse_name']);

        final _SqlRow payload = {};
        if (nameCol.isNotEmpty) payload[nameCol] = name;
        if (codeCol.isNotEmpty) payload[codeCol] = barcode;
        if (snCol.isNotEmpty) payload[snCol] = serial;
        if (catCol.isNotEmpty) payload[catCol] = category;
        if (cols.contains('unit')) payload['unit'] = unit;
        if (costCol.isNotEmpty) payload[costCol] = cost;
        if (saleCol.isNotEmpty) payload[saleCol] = sale;
        if (qtyCol.isNotEmpty) payload[qtyCol] = qty;
        if (minCol.isNotEmpty) payload[minCol] = minQty;
        if (whCol.isNotEmpty) payload[whCol] = _selectedWarehouse;

        if (_isEdit) {
          final ex = widget.existing!;
          final oldId = cols.contains('id') ? ex['id'] : null;
          final oldCode = _dlgItemCode(ex);
          final oldName = _dlgItemName(ex);
          final oldTotalQty = _dlgItemQty(ex);
          final whereEntry = _resolveItemWhereKey(
            cols,
            ex,
            nameCol: nameCol,
            codeCol: codeCol,
          );
          if (whereEntry == null) {
            throw StateError('تعذر تحديد مفتاح الصنف للتحديث.');
          }
          await txn.update(
            'items',
            payload,
            where: '${whereEntry.key} = ?',
            whereArgs: [whereEntry.value],
          );

          if (oldId != null) {
            await txn.update(
              'warehouse_stock',
              {'item_barcode': barcode, 'item_name': name},
              where: 'item_id = ?',
              whereArgs: [oldId],
            );
            await txn.update(
              'item_serials',
              {'item_barcode': barcode, 'item_name': name},
              where: 'item_id = ?',
              whereArgs: [oldId],
            );
          } else if (oldCode.isNotEmpty) {
            await txn.update(
              'warehouse_stock',
              {'item_barcode': barcode, 'item_name': name},
              where: 'LOWER(item_barcode) = LOWER(?)',
              whereArgs: [oldCode],
            );
            await txn.update(
              'item_serials',
              {'item_barcode': barcode, 'item_name': name},
              where: 'LOWER(item_barcode) = LOWER(?)',
              whereArgs: [oldCode],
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

          final hasWs = await _hasAnyWarehouseStockForItemDb(
            txn,
            itemId: oldId,
            itemBarcode: barcode,
            itemName: name,
          );
          if (!hasWs) {
            await _upsertWarehouseStockQtyDb(
              txn,
              itemId: oldId,
              itemBarcode: barcode,
              itemName: name,
              warehouseName: _selectedWarehouse,
              qty: qty,
            );
          } else if ((qty - oldTotalQty).abs() > 0.0001) {
            final currentInWh = await _readWarehouseStockQtyDb(
                  txn,
                  itemId: oldId,
                  itemBarcode: barcode,
                  itemName: name,
                  warehouseName: _selectedWarehouse,
                ) ??
                0.0;
            final updatedWhQty = currentInWh + (qty - oldTotalQty);
            await _upsertWarehouseStockQtyDb(
              txn,
              itemId: oldId,
              itemBarcode: barcode,
              itemName: name,
              warehouseName: _selectedWarehouse,
              qty: updatedWhQty < 0 ? 0.0 : updatedWhQty,
            );
          }
        } else {
          final insertedId = await txn.insert('items', payload);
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
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.dangerRed,
          content: Text('تعذر حفظ الصنف: $e'),
        ),
      );
      setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: Text(_isEdit ? 'تعديل بيانات الصنف' : 'إضافة صنف جديد'),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Form(
              key: _formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextFormField(
                    controller: _nameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'اسم الصنف *',
                      prefixIcon: Icon(Icons.inventory_2_outlined),
                      isDense: true,
                    ),
                    validator: (v) =>
                        (v == null || v.trim().isEmpty) ? 'أدخل اسم الصنف' : null,
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _barcodeCtrl,
                    textDirection: TextDirection.ltr,
                    decoration: InputDecoration(
                      labelText: 'الباركود (يولّد تلقائياً عند تركه فارغاً)',
                      prefixIcon: const Icon(Icons.qr_code_2_rounded),
                      isDense: true,
                      suffixIcon: IconButton(
                        tooltip: 'مسح بالكاميرا',
                        onPressed: () async {
                          final code =
                              await BarcodeScannerSheet.scan(context);
                          if (!mounted ||
                              code == null ||
                              code.trim().isEmpty) {
                            return;
                          }
                          setState(() => _barcodeCtrl.text = code.trim());
                        },
                        icon: const Icon(Icons.qr_code_scanner_rounded),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _generatingCode
                              ? null
                              : () => _generateCode(ean13: false),
                          icon: const Icon(Icons.auto_fix_high_rounded, size: 16),
                          label: const Text(
                            'توليد ONX',
                            style: TextStyle(fontSize: 11.5),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _generatingCode
                              ? null
                              : () => _generateCode(ean13: true),
                          icon: const Icon(Icons.dialpad_rounded, size: 16),
                          label: const Text(
                            'توليد EAN-13',
                            style: TextStyle(fontSize: 11.5),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _serialCtrl,
                    textDirection: TextDirection.ltr,
                    decoration: InputDecoration(
                      labelText: 'الرقم التسلسلي الأساسي / IMEI (اختياري)',
                      prefixIcon: const Icon(Icons.confirmation_number_outlined),
                      isDense: true,
                      suffixIcon: IconButton(
                        tooltip: 'مسح السيريال / IMEI',
                        onPressed: () async {
                          final code =
                              await BarcodeScannerSheet.scan(context);
                          if (!mounted ||
                              code == null ||
                              code.trim().isEmpty) {
                            return;
                          }
                          setState(() => _serialCtrl.text = code.trim());
                        },
                        icon: const Icon(Icons.qr_code_scanner_rounded),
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
                            labelText: 'التصنيف',
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextFormField(
                          controller: _unitCtrl,
                          decoration: const InputDecoration(
                            labelText: 'الوحدة',
                            isDense: true,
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
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: const InputDecoration(
                            labelText: 'سعر التكلفة (\$)',
                            isDense: true,
                          ),
                          validator: (v) {
                            final n = _parseDoubleSafe(v ?? '', fallback: -1);
                            return n < 0 ? 'قيمة غير صالحة' : null;
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextFormField(
                          controller: _saleCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: const InputDecoration(
                            labelText: 'سعر البيع (\$)',
                            isDense: true,
                          ),
                          validator: (v) {
                            final n = _parseDoubleSafe(v ?? '', fallback: -1);
                            return n < 0 ? 'قيمة غير صالحة' : null;
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _qtyCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: InputDecoration(
                            labelText: _isEdit ? 'الكمية الإجمالية' : 'الرصيد الافتتاحي',
                            isDense: true,
                          ),
                          validator: (v) {
                            final n = _parseDoubleSafe(v ?? '', fallback: -1);
                            return n < 0 ? 'قيمة غير صالحة' : null;
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextFormField(
                          controller: _minQtyCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: const InputDecoration(
                            labelText: 'حد التنبيه',
                            isDense: true,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    key: ValueKey('item_wh_$_selectedWarehouse'),
                    initialValue: _selectedWarehouse,
                    isDense: true,
                    decoration: const InputDecoration(
                      labelText: 'المستودع الرئيسي للصنف',
                      prefixIcon: Icon(Icons.warehouse_outlined),
                      isDense: true,
                    ),
                    items: _warehouseOptions
                        .map(
                          (w) => DropdownMenuItem(value: w, child: Text(w)),
                        )
                        .toList(),
                    onChanged: (v) {
                      if (v == null) return;
                      setState(() => _selectedWarehouse = v);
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

  @override
  void initState() {
    super.initState();
    final ex = widget.existing;
    if (ex != null) {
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
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final name = _nameCtrl.text.trim();
    final location = _locationCtrl.text.trim();
    final manager = _managerCtrl.text.trim();
    final phone = _phoneCtrl.text.trim();
    final notes = _notesCtrl.text.trim();

    setState(() => _saving = true);
    try {
      final db = await DbHelper.instance.database;
      await db.transaction((txn) async {
        await _ensureInventoryTablesDb(txn);

        final currentId = _isEdit ? widget.existing!['id'] : null;
        final dupRows = await txn.query(
          'warehouses',
          columns: ['id'],
          where: currentId != null
              ? 'LOWER(name) = LOWER(?) AND id != ?'
              : 'LOWER(name) = LOWER(?)',
          whereArgs: currentId != null ? [name, currentId] : [name],
          limit: 1,
        );
        if (dupRows.isNotEmpty) {
          throw StateError('يوجد مستودع آخر بنفس الاسم.');
        }

        if (_isEdit) {
          final oldName = '${widget.existing!['name'] ?? ''}'.trim();
          await txn.update(
            'warehouses',
            {
              'name': name,
              'location': location,
              'manager': manager,
              'phone': phone,
              'notes': notes,
            },
            where: 'id = ?',
            whereArgs: [currentId],
          );

          if (oldName.isNotEmpty && oldName != name) {
            final itemCols = await _readTableColumns(txn, 'items');
            if (itemCols.contains('warehouse')) {
              await txn.update(
                'items',
                {'warehouse': name},
                where: 'warehouse = ?',
                whereArgs: [oldName],
              );
            }
            if (itemCols.contains('warehouse_name')) {
              await txn.update(
                'items',
                {'warehouse_name': name},
                where: 'warehouse_name = ?',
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
            await txn.update(
              'stock_adjustments',
              {'warehouse_name': name},
              where: 'warehouse_name = ?',
              whereArgs: [oldName],
            );
            await txn.update(
              'stock_transfers',
              {'from_warehouse': name},
              where: 'from_warehouse = ?',
              whereArgs: [oldName],
            );
            await txn.update(
              'stock_transfers',
              {'to_warehouse': name},
              where: 'to_warehouse = ?',
              whereArgs: [oldName],
            );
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
          content: Text('تعذر حفظ المستودع: $e'),
        ),
      );
      setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: Text(_isEdit ? 'تعديل بيانات المستودع' : 'إضافة مستودع جديد'),
        content: SizedBox(
          width: 400,
          child: SingleChildScrollView(
            child: Form(
              key: _formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextFormField(
                    controller: _nameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'اسم المستودع *',
                      prefixIcon: Icon(Icons.warehouse_outlined),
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
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _managerCtrl,
                    decoration: const InputDecoration(
                      labelText: 'أمين المستودع',
                      prefixIcon: Icon(Icons.person_outline_rounded),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _phoneCtrl,
                    keyboardType: TextInputType.phone,
                    decoration: const InputDecoration(
                      labelText: 'رقم الهاتف',
                      prefixIcon: Icon(Icons.phone_outlined),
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
  final _qtyCtrl = TextEditingController(text: '0');
  final _reasonCtrl = TextEditingController();

  static const List<String> _adjTypes = [
    'جرد فعلي',
    'زيادة رصيد',
    'عجز / خصم',
    'تالف',
  ];

  late int _selectedItemIndex;
  late String _selectedWarehouse;
  String _adjType = 'جرد فعلي';
  bool _saving = false;

  _JsonMap get _selectedItem => widget.items[_selectedItemIndex];

  double get _currentQty => _availableInWarehouse(
        widget.warehouseStocks,
        _selectedItem,
        _selectedWarehouse,
      );

  @override
  void initState() {
    super.initState();
    final idx = widget.initialItem != null
        ? _findItemIndex(widget.items, widget.initialItem!)
        : -1;
    _selectedItemIndex = idx >= 0 ? idx : 0;
    final defaultWh = _dlgItemWarehouse(_selectedItem);
    _selectedWarehouse = widget.warehouses.contains(defaultWh)
        ? defaultWh
        : widget.warehouses.first;
    _qtyCtrl.text = _formatQtyValue(_currentQty);
  }

  @override
  void dispose() {
    _qtyCtrl.dispose();
    _reasonCtrl.dispose();
    super.dispose();
  }

  double _previewNewQty() {
    final oldQty = _currentQty;
    final val = _parseDoubleSafe(_qtyCtrl.text, fallback: 0.0);
    switch (_adjType) {
      case 'زيادة رصيد':
        return oldQty + val;
      case 'عجز / خصم':
      case 'تالف':
        return oldQty - val;
      default:
        return val;
    }
  }

  Future<void> _save() async {
    final inputVal = _parseDoubleSafe(_qtyCtrl.text, fallback: -1.0);
    if (inputVal < 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: AppTheme.dangerRed,
          content: Text('أدخل كمية صحيحة (0 أو أكبر).'),
        ),
      );
      return;
    }
    if (_adjType != 'جرد فعلي' && inputVal == 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: AppTheme.dangerRed,
          content: Text('أدخل كمية أكبر من الصفر لعملية الإضافة أو الخصم.'),
        ),
      );
      return;
    }

    setState(() => _saving = true);
    try {
      final db = await DbHelper.instance.database;
      await db.transaction((txn) async {
        await _ensureInventoryTablesDb(txn);
        final item = _selectedItem;
        final itemCols = await _readTableColumns(txn, 'items');
        final qtyCol = _pickColumn(itemCols, ['qty', 'quantity', 'stock']);
        final nameCol = _pickColumn(itemCols, ['name', 'item_name']);
        final codeCol = _pickColumn(itemCols, ['barcode', 'code', 'sku']);

        final itemId = itemCols.contains('id') ? item['id'] : null;
        final itemName = _dlgItemName(item);
        final itemBarcode = _dlgItemCode(item);

        double? dbWhQty = await _readWarehouseStockQtyDb(
          txn,
          itemId: itemId,
          itemBarcode: itemBarcode,
          itemName: itemName,
          warehouseName: _selectedWarehouse,
        );
        if (dbWhQty == null) {
          final hasAny = await _hasAnyWarehouseStockForItemDb(
            txn,
            itemId: itemId,
            itemBarcode: itemBarcode,
            itemName: itemName,
          );
          if (!hasAny && _dlgItemWarehouse(item) == _selectedWarehouse) {
            dbWhQty = _dlgItemQty(item);
          } else {
            dbWhQty = 0.0;
          }
        }

        final oldQty = dbWhQty;
        double newQty;
        double changeQty;
        if (_adjType == 'زيادة رصيد') {
          changeQty = inputVal;
          newQty = oldQty + inputVal;
        } else if (_adjType == 'عجز / خصم' || _adjType == 'تالف') {
          if (inputVal > oldQty) {
            throw StateError(
              'الكمية المطلوب خصمها أكبر من المتاح في المستودع (${_formatQtyValue(oldQty)}).',
            );
          }
          changeQty = -inputVal;
          newQty = oldQty - inputVal;
        } else {
          newQty = inputVal;
          changeQty = newQty - oldQty;
        }

        await _upsertWarehouseStockQtyDb(
          txn,
          itemId: itemId,
          itemBarcode: itemBarcode,
          itemName: itemName,
          warehouseName: _selectedWarehouse,
          qty: newQty,
        );

        final totalQty = await _sumWarehouseStockForItemDb(
          txn,
          itemId: itemId,
          itemBarcode: itemBarcode,
          itemName: itemName,
        );

        if (qtyCol.isNotEmpty) {
          final whereEntry = _resolveItemWhereKey(
            itemCols,
            item,
            nameCol: nameCol,
            codeCol: codeCol,
          );
          if (whereEntry != null) {
            await txn.update(
              'items',
              {qtyCol: totalQty},
              where: '${whereEntry.key} = ?',
              whereArgs: [whereEntry.value],
            );
          }
        }

        final countRes = await txn.rawQuery(
          'SELECT COUNT(*) as c FROM stock_adjustments',
        );
        final seq = (countRes.isEmpty
                ? 0
                : ((_JsonMap.from(countRes.first)['c'] as num?)?.toInt() ??
                    0)) +
            1;
        final refNo =
            'ADJ-${_formatDateCompact(DateTime.now())}-${seq.toString().padLeft(3, '0')}';

        final _SqlRow adjRow = {
          'ref_no': refNo,
          'item_id': itemId,
          'item_name': itemName,
          'warehouse_name': _selectedWarehouse,
          'adj_type': _adjType,
          'old_qty': oldQty,
          'change_qty': changeQty,
          'new_qty': newQty,
          'reason': _reasonCtrl.text.trim(),
          'date': _formatDateTimeNow(),
        };
        await txn.insert('stock_adjustments', adjRow);
      });

      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.dangerRed,
          content: Text('تعذر تنفيذ التسوية: $e'),
        ),
      );
      setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final oldQty = _currentQty;
    final newQty = _previewNewQty();
    final changeQty = newQty - oldQty;
    final negativeWarn = newQty < 0;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: const Text('تسوية جردية جديدة'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DropdownButtonFormField<int>(
                  key: ValueKey('adj_item_$_selectedItemIndex'),
                  initialValue: _selectedItemIndex,
                  isExpanded: true,
                  isDense: true,
                  decoration: const InputDecoration(
                    labelText: 'الصنف',
                    prefixIcon: Icon(Icons.inventory_2_outlined),
                    isDense: true,
                  ),
                  items: List.generate(widget.items.length, (i) {
                    return DropdownMenuItem(
                      value: i,
                      child: Text(
                        _dlgItemName(widget.items[i]),
                        overflow: TextOverflow.ellipsis,
                      ),
                    );
                  }),
                  onChanged: (v) {
                    if (v == null) return;
                    setState(() {
                      _selectedItemIndex = v;
                      if (_adjType == 'جرد فعلي') {
                        _qtyCtrl.text = _formatQtyValue(_currentQty);
                      }
                    });
                  },
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  key: ValueKey('adj_wh_$_selectedWarehouse'),
                  initialValue: _selectedWarehouse,
                  isDense: true,
                  decoration: const InputDecoration(
                    labelText: 'المستودع',
                    prefixIcon: Icon(Icons.warehouse_outlined),
                    isDense: true,
                  ),
                  items: widget.warehouses
                      .map((w) => DropdownMenuItem(value: w, child: Text(w)))
                      .toList(),
                  onChanged: (v) {
                    if (v == null) return;
                    setState(() {
                      _selectedWarehouse = v;
                      if (_adjType == 'جرد فعلي') {
                        _qtyCtrl.text = _formatQtyValue(_currentQty);
                      }
                    });
                  },
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: _adjTypes.map((t) {
                    return ChoiceChip(
                      label: Text(t, style: const TextStyle(fontSize: 11.5)),
                      selected: _adjType == t,
                      selectedColor: _tint(AppTheme.primaryTeal, 0.24),
                      onSelected: (_) => setState(() {
                        _adjType = t;
                        _qtyCtrl.text =
                            t == 'جرد فعلي' ? _formatQtyValue(_currentQty) : '1';
                      }),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _qtyCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: _adjType == 'جرد فعلي'
                        ? 'الكمية الفعلية بعد الجرد'
                        : 'كمية التغيير',
                    prefixIcon: const Icon(Icons.numbers_rounded),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: _tint(
                      negativeWarn
                          ? AppTheme.dangerRed
                          : (changeQty >= 0
                              ? AppTheme.successGreen
                              : AppTheme.accentGold),
                      0.12,
                    ),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    'الرصيد الحالي: ${_formatQtyValue(oldQty)}   |   الفرق: ${changeQty >= 0 ? "+" : ""}${_formatQtyValue(changeQty)}   |   الجديد: ${_formatQtyValue(newQty)}',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: negativeWarn ? AppTheme.dangerRed : null,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _reasonCtrl,
                  decoration: const InputDecoration(
                    labelText: 'السبب / الملاحظة (اختياري)',
                    prefixIcon: Icon(Icons.notes_rounded),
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
                : const Icon(Icons.check_rounded, size: 18),
            label: const Text('اعتماد التسوية'),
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

  double get _availableFrom => _availableInWarehouse(
        widget.warehouseStocks,
        _selectedItem,
        _fromWarehouse,
      );

  @override
  void initState() {
    super.initState();
    final idx = widget.initialItem != null
        ? _findItemIndex(widget.items, widget.initialItem!)
        : -1;
    _selectedItemIndex = idx >= 0 ? idx : 0;
    _pickSmartWarehouses();
  }

  void _pickSmartWarehouses() {
    String bestFrom = widget.warehouses.first;
    double bestQty = -1;
    for (final wh in widget.warehouses) {
      final q = _availableInWarehouse(widget.warehouseStocks, _selectedItem, wh);
      if (q > bestQty) {
        bestQty = q;
        bestFrom = wh;
      }
    }
    _fromWarehouse = bestFrom;
    _toWarehouse = widget.warehouses.firstWhere(
      (w) => w != _fromWarehouse,
      orElse: () => widget.warehouses.first,
    );
  }

  @override
  void dispose() {
    _qtyCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final qty = _parseDoubleSafe(_qtyCtrl.text, fallback: 0.0);
    if (_fromWarehouse == _toWarehouse) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: AppTheme.dangerRed,
          content: Text('يجب اختيار مستودع مستلم مختلف عن المستودع المصدر.'),
        ),
      );
      return;
    }
    if (qty <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: AppTheme.dangerRed,
          content: Text('أدخل كمية تحويل أكبر من الصفر.'),
        ),
      );
      return;
    }

    setState(() => _saving = true);
    try {
      final db = await DbHelper.instance.database;
      await db.transaction((txn) async {
        await _ensureInventoryTablesDb(txn);
        final item = _selectedItem;
        final itemCols = await _readTableColumns(txn, 'items');
        final qtyCol = _pickColumn(itemCols, ['qty', 'quantity', 'stock']);
        final nameCol = _pickColumn(itemCols, ['name', 'item_name']);
        final codeCol = _pickColumn(itemCols, ['barcode', 'code', 'sku']);

        final itemId = itemCols.contains('id') ? item['id'] : null;
        final itemName = _dlgItemName(item);
        final itemBarcode = _dlgItemCode(item);

        final hasAnyWs = await _hasAnyWarehouseStockForItemDb(
          txn,
          itemId: itemId,
          itemBarcode: itemBarcode,
          itemName: itemName,
        );
        final defaultWh = _dlgItemWarehouse(item);

        double fromQty = await _readWarehouseStockQtyDb(
              txn,
              itemId: itemId,
              itemBarcode: itemBarcode,
              itemName: itemName,
              warehouseName: _fromWarehouse,
            ) ??
            ((!hasAnyWs && defaultWh == _fromWarehouse)
                ? _dlgItemQty(item)
                : 0.0);

        if (qty > fromQty) {
          throw StateError(
            'الكمية غير متوفرة في "$_fromWarehouse" (المتاح: ${_formatQtyValue(fromQty)}).',
          );
        }

        double toQty = await _readWarehouseStockQtyDb(
              txn,
              itemId: itemId,
              itemBarcode: itemBarcode,
              itemName: itemName,
              warehouseName: _toWarehouse,
            ) ??
            ((!hasAnyWs && defaultWh == _toWarehouse)
                ? _dlgItemQty(item)
                : 0.0);

        await _upsertWarehouseStockQtyDb(
          txn,
          itemId: itemId,
          itemBarcode: itemBarcode,
          itemName: itemName,
          warehouseName: _fromWarehouse,
          qty: fromQty - qty,
        );
        await _upsertWarehouseStockQtyDb(
          txn,
          itemId: itemId,
          itemBarcode: itemBarcode,
          itemName: itemName,
          warehouseName: _toWarehouse,
          qty: toQty + qty,
        );

        final totalQty = await _sumWarehouseStockForItemDb(
          txn,
          itemId: itemId,
          itemBarcode: itemBarcode,
          itemName: itemName,
        );
        if (qtyCol.isNotEmpty) {
          final whereEntry = _resolveItemWhereKey(
            itemCols,
            item,
            nameCol: nameCol,
            codeCol: codeCol,
          );
          if (whereEntry != null) {
            await txn.update(
              'items',
              {qtyCol: totalQty},
              where: '${whereEntry.key} = ?',
              whereArgs: [whereEntry.value],
            );
          }
        }

        final countRes = await txn.rawQuery(
          'SELECT COUNT(*) as c FROM stock_transfers',
        );
        final seq = (countRes.isEmpty
                ? 0
                : ((_JsonMap.from(countRes.first)['c'] as num?)?.toInt() ??
                    0)) +
            1;
        final refNo =
            'TRF-${_formatDateCompact(DateTime.now())}-${seq.toString().padLeft(3, '0')}';

        final _SqlRow row = {
          'ref_no': refNo,
          'item_id': itemId,
          'item_name': itemName,
          'from_warehouse': _fromWarehouse,
          'to_warehouse': _toWarehouse,
          'qty': qty,
          'note': _noteCtrl.text.trim(),
          'date': _formatDateTimeNow(),
        };
        await txn.insert('stock_transfers', row);
      });

      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.dangerRed,
          content: Text('تعذر تنفيذ التحويل: $e'),
        ),
      );
      setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final avail = _availableFrom;
    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: const Text('سند تحويل مخزني'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DropdownButtonFormField<int>(
                  key: ValueKey('tr_item_$_selectedItemIndex'),
                  initialValue: _selectedItemIndex,
                  isExpanded: true,
                  isDense: true,
                  decoration: const InputDecoration(
                    labelText: 'الصنف',
                    prefixIcon: Icon(Icons.inventory_2_outlined),
                    isDense: true,
                  ),
                  items: List.generate(widget.items.length, (i) {
                    return DropdownMenuItem(
                      value: i,
                      child: Text(
                        _dlgItemName(widget.items[i]),
                        overflow: TextOverflow.ellipsis,
                      ),
                    );
                  }),
                  onChanged: (v) {
                    if (v == null) return;
                    setState(() {
                      _selectedItemIndex = v;
                      _pickSmartWarehouses();
                    });
                  },
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  key: ValueKey('tr_from_$_fromWarehouse'),
                  initialValue: _fromWarehouse,
                  isDense: true,
                  decoration: const InputDecoration(
                    labelText: 'من مستودع (المصدر)',
                    prefixIcon: Icon(Icons.outbox_rounded),
                    isDense: true,
                  ),
                  items: widget.warehouses
                      .map((w) => DropdownMenuItem(value: w, child: Text(w)))
                      .toList(),
                  onChanged: (v) {
                    if (v == null) return;
                    setState(() {
                      _fromWarehouse = v;
                      if (_toWarehouse == _fromWarehouse) {
                        _toWarehouse = widget.warehouses.firstWhere(
                          (w) => w != _fromWarehouse,
                          orElse: () => _fromWarehouse,
                        );
                      }
                    });
                  },
                ),
                const SizedBox(height: 6),
                Text(
                  'المتاح في المصدر: ${_formatQtyValue(avail)} ${_dlgItemUnit(_selectedItem)}',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.bold,
                    color: avail > 0
                        ? AppTheme.successGreen
                        : AppTheme.dangerRed,
                  ),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  key: ValueKey('tr_to_$_toWarehouse'),
                  initialValue: _toWarehouse,
                  isDense: true,
                  decoration: const InputDecoration(
                    labelText: 'إلى مستودع (الوجهة)',
                    prefixIcon: Icon(Icons.move_to_inbox_rounded),
                    isDense: true,
                  ),
                  items: widget.warehouses
                      .map((w) => DropdownMenuItem(value: w, child: Text(w)))
                      .toList(),
                  onChanged: (v) {
                    if (v == null) return;
                    setState(() => _toWarehouse = v);
                  },
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _qtyCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                    labelText: 'الكمية المحوّلة',
                    prefixIcon: Icon(Icons.numbers_rounded),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _noteCtrl,
                  decoration: const InputDecoration(
                    labelText: 'ملاحظة / سبب التحويل (اختياري)',
                    prefixIcon: Icon(Icons.notes_rounded),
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
                : const Icon(Icons.swap_horiz_rounded, size: 18),
            label: const Text('تنفيذ التحويل'),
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
    this.initialItem,
    required this.existingSerialsCountOf,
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

  _JsonMap get _selectedItem => widget.items[_selectedItemIndex];

  @override
  void initState() {
    super.initState();
    final idx = widget.initialItem != null
        ? _findItemIndex(widget.items, widget.initialItem!)
        : -1;
    _selectedItemIndex = idx >= 0 ? idx : 0;
    final defaultWh = _dlgItemWarehouse(_selectedItem);
    _selectedWarehouse = widget.warehouses.contains(defaultWh)
        ? defaultWh
        : widget.warehouses.first;
    _suggestPrefix();
  }

  void _suggestPrefix() {
    final code = _dlgItemCode(_selectedItem);
    if (code.isNotEmpty) {
      _prefixCtrl.text = _sanitizeAsciiPrefix(code, fallback: 'SN');
    } else {
      _prefixCtrl.text = 'SN';
    }
  }

  @override
  void dispose() {
    _prefixCtrl.dispose();
    _countCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _generate() async {
    final count = _parseIntSafe(_countCtrl.text, fallback: 0);
    if (count < 1 || count > 500) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: AppTheme.dangerRed,
          content: Text('أدخل عدداً صحيحاً بين 1 و 500.'),
        ),
      );
      return;
    }

    final prefix = _sanitizeAsciiPrefix(_prefixCtrl.text, fallback: 'SN');
    setState(() => _saving = true);
    try {
      final db = await DbHelper.instance.database;
      int inserted = 0;
      await db.transaction((txn) async {
        await _ensureInventoryTablesDb(txn);
        final item = _selectedItem;
        final cols = await _readTableColumns(txn, 'items');
        final itemId = cols.contains('id') ? item['id'] : null;
        final serials = await _generateUniqueSerialsBatchDb(
          txn,
          count: count,
          prefix: prefix,
        );
        inserted = await _insertSerialBatchDb(
          txn,
          serials: serials,
          itemId: itemId,
          itemBarcode: _dlgItemCode(item),
          itemName: _dlgItemName(item),
          warehouseName: _selectedWarehouse,
          status: 'متاح',
          note: _noteCtrl.text.trim(),
        );
      });

      if (!mounted) return;
      Navigator.of(context).pop(inserted);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.dangerRed,
          content: Text('تعذر توليد الأرقام التسلسلية: $e'),
        ),
      );
      setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final existingCount = widget.existingSerialsCountOf(_selectedItem);
    final sanitizedPrefix =
        _sanitizeAsciiPrefix(_prefixCtrl.text, fallback: 'SN');

    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: const Text('توليد دفعة أرقام تسلسلية'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DropdownButtonFormField<int>(
                  key: ValueKey('bsn_item_$_selectedItemIndex'),
                  initialValue: _selectedItemIndex,
                  isExpanded: true,
                  isDense: true,
                  decoration: const InputDecoration(
                    labelText: 'الصنف',
                    prefixIcon: Icon(Icons.inventory_2_outlined),
                    isDense: true,
                  ),
                  items: List.generate(widget.items.length, (i) {
                    return DropdownMenuItem(
                      value: i,
                      child: Text(
                        _dlgItemName(widget.items[i]),
                        overflow: TextOverflow.ellipsis,
                      ),
                    );
                  }),
                  onChanged: (v) {
                    if (v == null) return;
                    setState(() {
                      _selectedItemIndex = v;
                      final wh = _dlgItemWarehouse(_selectedItem);
                      if (widget.warehouses.contains(wh)) {
                        _selectedWarehouse = wh;
                      }
                      _suggestPrefix();
                    });
                  },
                ),
                const SizedBox(height: 6),
                Text(
                  'الأرقام التسلسلية المسجلة حالياً لهذا الصنف: $existingCount',
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: AppTheme.textMuted,
                  ),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  key: ValueKey('bsn_wh_$_selectedWarehouse'),
                  initialValue: _selectedWarehouse,
                  isDense: true,
                  decoration: const InputDecoration(
                    labelText: 'المستودع',
                    prefixIcon: Icon(Icons.warehouse_outlined),
                    isDense: true,
                  ),
                  items: widget.warehouses
                      .map((w) => DropdownMenuItem(value: w, child: Text(w)))
                      .toList(),
                  onChanged: (v) {
                    if (v == null) return;
                    setState(() => _selectedWarehouse = v);
                  },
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
                          labelText: 'البادئة (ASCII)',
                          isDense: true,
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
                          isDense: true,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  'معاينة البادئة المعتمدة: $sanitizedPrefix-...',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: AppTheme.brightTeal,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _noteCtrl,
                  decoration: const InputDecoration(
                    labelText: 'ملاحظة الدفعة (اختياري)',
                    prefixIcon: Icon(Icons.notes_rounded),
                    isDense: true,
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.of(context).pop(),
            child: const Text('إلغاء'),
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryTeal,
              foregroundColor: Colors.white,
            ),
            onPressed: _saving ? null : _generate,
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

  static const List<String> _statuses = ['متاح', 'مرتجع', 'تالف', 'مباع'];

  late int _selectedItemIndex;
  late String _selectedWarehouse;
  String _status = 'متاح';
  bool _saving = false;

  _JsonMap get _selectedItem => widget.items[_selectedItemIndex];

  @override
  void initState() {
    super.initState();
    final idx = widget.initialItem != null
        ? _findItemIndex(widget.items, widget.initialItem!)
        : -1;
    _selectedItemIndex = idx >= 0 ? idx : 0;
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

  Future<void> _save() async {
    final sn = _serialCtrl.text.trim();
    if (sn.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: AppTheme.dangerRed,
          content: Text('أدخل أو امسح الرقم التسلسلي / IMEI أولاً.'),
        ),
      );
      return;
    }
    if (!_asciiBarcodeRegex.hasMatch(sn)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: AppTheme.dangerRed,
          content: Text('الرقم التسلسلي يجب أن يكون بأحرف إنجليزية وأرقام بدون مسافات.'),
        ),
      );
      return;
    }

    setState(() => _saving = true);
    try {
      final db = await DbHelper.instance.database;
      await _ensureInventoryTablesDb(db);
      final dup = await db.query(
        'item_serials',
        columns: ['id'],
        where: 'LOWER(serial_no) = LOWER(?)',
        whereArgs: [sn],
        limit: 1,
      );
      if (dup.isNotEmpty) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            backgroundColor: AppTheme.dangerRed,
            content: Text('هذا الرقم التسلسلي / IMEI مسجل مسبقاً.'),
          ),
        );
        setState(() => _saving = false);
        return;
      }

      final item = _selectedItem;
      final cols = await _readTableColumns(db, 'items');
      final inserted = await _insertSerialBatchDb(
        db,
        serials: [sn],
        itemId: cols.contains('id') ? item['id'] : null,
        itemBarcode: _dlgItemCode(item),
        itemName: _dlgItemName(item),
        warehouseName: _selectedWarehouse,
        status: _status,
        note: _noteCtrl.text.trim(),
      );
      if (inserted == 0) {
        throw StateError('تعذر إدراج الرقم التسلسلي (ربما مكرر).');
      }

      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.dangerRed,
          content: Text('تعذر حفظ الرقم التسلسلي: $e'),
        ),
      );
      setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: const Text('إضافة رقم تسلسلي / IMEI مفرد'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<int>(
                  key: ValueKey('ssn_item_$_selectedItemIndex'),
                  initialValue: _selectedItemIndex,
                  isExpanded: true,
                  isDense: true,
                  decoration: const InputDecoration(
                    labelText: 'الصنف',
                    prefixIcon: Icon(Icons.inventory_2_outlined),
                    isDense: true,
                  ),
                  items: List.generate(widget.items.length, (i) {
                    return DropdownMenuItem(
                      value: i,
                      child: Text(
                        _dlgItemName(widget.items[i]),
                        overflow: TextOverflow.ellipsis,
                      ),
                    );
                  }),
                  onChanged: (v) {
                    if (v == null) return;
                    setState(() {
                      _selectedItemIndex = v;
                      final wh = _dlgItemWarehouse(_selectedItem);
                      if (widget.warehouses.contains(wh)) {
                        _selectedWarehouse = wh;
                      }
                    });
                  },
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  key: ValueKey('ssn_wh_$_selectedWarehouse'),
                  initialValue: _selectedWarehouse,
                  isDense: true,
                  decoration: const InputDecoration(
                    labelText: 'المستودع',
                    prefixIcon: Icon(Icons.warehouse_outlined),
                    isDense: true,
                  ),
                  items: widget.warehouses
                      .map((w) => DropdownMenuItem(value: w, child: Text(w)))
                      .toList(),
                  onChanged: (v) {
                    if (v == null) return;
                    setState(() => _selectedWarehouse = v);
                  },
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _serialCtrl,
                  textDirection: TextDirection.ltr,
                  decoration: InputDecoration(
                    labelText: 'الرقم التسلسلي / IMEI *',
                    prefixIcon: const Icon(Icons.confirmation_number_outlined),
                    isDense: true,
                    suffixIcon: IconButton(
                      tooltip: 'مسح بالكاميرا',
                      onPressed: () async {
                        final code = await BarcodeScannerSheet.scan(context);
                        if (!mounted ||
                            code == null ||
                            code.trim().isEmpty) {
                          return;
                        }
                        setState(() => _serialCtrl.text = code.trim());
                      },
                      icon: const Icon(Icons.qr_code_scanner_rounded),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  key: ValueKey('ssn_status_$_status'),
                  initialValue: _status,
                  isDense: true,
                  decoration: const InputDecoration(
                    labelText: 'الحالة',
                    prefixIcon: Icon(Icons.flag_outlined),
                    isDense: true,
                  ),
                  items: _statuses
                      .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                      .toList(),
                  onChanged: (v) {
                    if (v == null) return;
                    setState(() => _status = v);
                  },
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _noteCtrl,
                  decoration: const InputDecoration(
                    labelText: 'ملاحظة (اختياري)',
                    prefixIcon: Icon(Icons.notes_rounded),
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
            label: const Text('حفظ'),
          ),
        ],
      ),
    );
  }
}
