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

    await _ensureLabelPrefsTable(db);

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

  pw.Widget _buildSingleLabelWidget(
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
    final double padV = (veryShort ? 0.7 : (compact ? 1.0 : 1.8)) *
        PdfPageFormat.mm;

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

  Future<void> _printLabelItemsPdf({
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

  Future<void> _printBarcodeLabelsPdf(
    _JsonMap item,
    int count, {
    bool includeItemSerial = false,
    _LabelPrintConfig? config,
  }) async {
    try {
      await _loadPdfFontsIfAvailable();
      final hasArabicFont = (_pdfRegularFont ?? _pdfBoldFont) != null;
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
        config: config ?? _labelConfig,
        fileName: 'barcode_$code.pdf',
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
      final hasArabicFont = (_pdfRegularFont ?? _pdfBoldFont) != null;

      final items = validEntries.map((entry) {
        final sn = '${entry['serial_no'] ?? ''}'.trim();
        final rawName = '${entry['item_name'] ?? 'Item'}'.trim();
        final labelName =
            hasArabicFont ? rawName : _pdfSafeText(rawName, 'Item');
        final itemCode = '${entry['item_barcode'] ?? ''}'.trim();
        final price = _toDouble(entry['price']);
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
        config: config ?? _labelConfig,
        fileName: 'serial_labels_$safeTag.pdf',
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

// ---------------------------------------------------------------------------
// 1) نافذة إضافة / تعديل الصنف
// ---------------------------------------------------------------------------
class _ItemFormDialog extends StatefulWidget {
  final _JsonMap? existing;
  final List<String> warehouses;

  const _ItemFormDialog({
    this.existing,
    required this.warehouses,
  });

  @override
  State<_ItemFormDialog> createState() => _ItemFormDialogState();
}

class _ItemFormDialogState extends State<_ItemFormDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameCtrl;
  late final TextEditingController _barcodeCtrl;
  late final TextEditingController _serialCtrl;
  late final TextEditingController _catCtrl;
  late final TextEditingController _unitCtrl;
  late final TextEditingController _costCtrl;
  late final TextEditingController _saleCtrl;
  late final TextEditingController _qtyCtrl;
  late final TextEditingController _minQtyCtrl;

  late List<String> _warehouseOptions;
  late String _selectedWarehouse;
  late double _initialQty;
  bool _saving = false;
  bool _generatingCode = false;
  String? _errorMsg;

  @override
  void initState() {
    super.initState();
    final ex = widget.existing;
    _warehouseOptions = List<String>.from(widget.warehouses);
    if (_warehouseOptions.isEmpty) {
      _warehouseOptions.add('المستودع الرئيسي');
    }

    final existingWh =
        ex != null ? _dlgItemWarehouse(ex) : _warehouseOptions.first;
    if (!_warehouseOptions.contains(existingWh)) {
      _warehouseOptions.insert(0, existingWh);
    }
    _selectedWarehouse = existingWh;
    _initialQty = ex != null ? _dlgItemQty(ex) : 0.0;

    _nameCtrl = TextEditingController(text: ex != null ? _dlgItemName(ex) : '');
    _barcodeCtrl =
        TextEditingController(text: ex != null ? _dlgItemCode(ex) : '');
    _serialCtrl =
        TextEditingController(text: ex != null ? _dlgItemSerial(ex) : '');
    _catCtrl =
        TextEditingController(text: ex != null ? _dlgItemCategory(ex) : 'عام');
    _unitCtrl =
        TextEditingController(text: ex != null ? _dlgItemUnit(ex) : 'حبة');
    _costCtrl = TextEditingController(
      text: ex != null ? _numOrInt(_dlgItemCost(ex)).toString() : '0',
    );
    _saleCtrl = TextEditingController(
      text: ex != null ? _numOrInt(_dlgItemSale(ex)).toString() : '0',
    );
    _qtyCtrl = TextEditingController(
      text: ex != null ? _numOrInt(_initialQty).toString() : '0',
    );
    _minQtyCtrl = TextEditingController(
      text: ex != null ? _numOrInt(_dlgItemMinQty(ex)).toString() : '15',
    );
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _barcodeCtrl.dispose();
    _serialCtrl.dispose();
    _catCtrl.dispose();
    _unitCtrl.dispose();
    _costCtrl.dispose();
    _saleCtrl.dispose();
    _qtyCtrl.dispose();
    _minQtyCtrl.dispose();
    super.dispose();
  }

  Future<void> _generateCode({required bool ean13}) async {
    setState(() {
      _generatingCode = true;
      _errorMsg = null;
    });
    try {
      final db = await DbHelper.instance.database;
      final code = await _generateUniqueBarcodeDb(db, ean13: ean13);
      if (!mounted) return;
      setState(() {
        _barcodeCtrl.text = code;
        _generatingCode = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMsg = 'تعذر توليد الباركود: $e';
        _generatingCode = false;
      });
    }
  }

  Future<void> _scanTo(TextEditingController ctrl) async {
    final code = await BarcodeScannerSheet.scan(context);
    if (!mounted || code == null || code.trim().isEmpty) return;
    setState(() => ctrl.text = code.trim());
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _errorMsg = null;
    });

    try {
      final db = await DbHelper.instance.database;
      final name = _nameCtrl.text.trim();
      final serial = _serialCtrl.text.trim();
      final cat = _catCtrl.text.trim().isEmpty ? 'عام' : _catCtrl.text.trim();
      final unit =
          _unitCtrl.text.trim().isEmpty ? 'حبة' : _unitCtrl.text.trim();
      final cost = _parseDoubleSafe(_costCtrl.text).clamp(0.0, 1e12).toDouble();
      final sale = _parseDoubleSafe(_saleCtrl.text).clamp(0.0, 1e12).toDouble();
      final qty = _parseDoubleSafe(_qtyCtrl.text).clamp(0.0, 1e12).toDouble();
      final minQty =
          _parseDoubleSafe(_minQtyCtrl.text, fallback: 15.0) <= 0
              ? 15.0
              : _parseDoubleSafe(_minQtyCtrl.text, fallback: 15.0);

      await db.transaction((txn) async {
        final cols = await _readTableColumns(txn, 'items');
        final nameCol = _pickColumn(cols, ['name', 'item_name']);
        final codeCol = _pickColumn(cols, ['barcode', 'code', 'sku']);
        final serialCol = _pickColumn(cols, ['serial_number', 'serial', 'imei']);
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

        String barcode = _barcodeCtrl.text.trim();
        if (barcode.isEmpty) {
          barcode = await _generateUniqueBarcodeDb(txn, ean13: false);
        }

        final _SqlRow data = {};
        if (nameCol.isNotEmpty) data[nameCol] = name;
        if (codeCol.isNotEmpty) data[codeCol] = barcode;
        if (serialCol.isNotEmpty) data[serialCol] = serial;
        if (catCol.isNotEmpty) data[catCol] = cat;
        if (unitCol.isNotEmpty) data[unitCol] = unit;
        if (costCol.isNotEmpty) data[costCol] = _numOrInt(cost);
        if (saleCol.isNotEmpty) data[saleCol] = _numOrInt(sale);
        if (qtyCol.isNotEmpty) data[qtyCol] = _numOrInt(qty);
        if (minCol.isNotEmpty) data[minCol] = _numOrInt(minQty);
        if (whCol.isNotEmpty) data[whCol] = _selectedWarehouse;

        final ex = widget.existing;
        if (ex == null) {
          final newId = await txn.insert('items', data);
          await _upsertWarehouseStockQtyDb(
            txn,
            itemId: cols.contains('id') ? newId : null,
            itemBarcode: barcode,
            itemName: name,
            warehouseName: _selectedWarehouse,
            qty: qty,
          );
        } else {
          final whereEntry = _resolveItemWhereKey(
            cols,
            ex,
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

          final itemId = cols.contains('id') ? ex['id'] : null;
          final oldCode = _dlgItemCode(ex);
          final oldName = _dlgItemName(ex);

          // مزامنة الاسم والباركود في جدول أرصدة المستودعات والسيريال
          if (itemId != null) {
            await txn.update(
              'warehouse_stock',
              {'item_name': name, 'item_barcode': barcode},
              where: 'item_id = ?',
              whereArgs: [itemId],
            );
            await txn.update(
              'item_serials',
              {'item_name': name, 'item_barcode': barcode},
              where: 'item_id = ?',
              whereArgs: [itemId],
            );
          } else if (oldCode.isNotEmpty) {
            await txn.update(
              'warehouse_stock',
              {'item_name': name, 'item_barcode': barcode},
              where: 'LOWER(item_barcode) = LOWER(?)',
              whereArgs: [oldCode],
            );
            await txn.update(
              'item_serials',
              {'item_name': name, 'item_barcode': barcode},
              where: 'LOWER(item_barcode) = LOWER(?)',
              whereArgs: [oldCode],
            );
          } else {
            await txn.update(
              'warehouse_stock',
              {'item_name': name, 'item_barcode': barcode},
              where: 'LOWER(item_name) = LOWER(?)',
              whereArgs: [oldName],
            );
            await txn.update(
              'item_serials',
              {'item_name': name, 'item_barcode': barcode},
              where: 'LOWER(item_name) = LOWER(?)',
              whereArgs: [oldName],
            );
          }

          final hasWs = await _hasAnyWarehouseStockForItemDb(
            txn,
            itemId: itemId,
            itemBarcode: barcode,
            itemName: name,
          );
          if (!hasWs) {
            await _upsertWarehouseStockQtyDb(
              txn,
              itemId: itemId,
              itemBarcode: barcode,
              itemName: name,
              warehouseName: _selectedWarehouse,
              qty: qty,
            );
          } else if ((qty - _initialQty).abs() > 0.0001) {
            final currentInWh = await _readWarehouseStockQtyDb(
                  txn,
                  itemId: itemId,
                  itemBarcode: barcode,
                  itemName: name,
                  warehouseName: _selectedWarehouse,
                ) ??
                0.0;
            final delta = qty - _initialQty;
            final updatedWhQty =
                (currentInWh + delta) < 0 ? 0.0 : (currentInWh + delta);
            await _upsertWarehouseStockQtyDb(
              txn,
              itemId: itemId,
              itemBarcode: barcode,
              itemName: name,
              warehouseName: _selectedWarehouse,
              qty: updatedWhQty,
            );
            if (qtyCol.isNotEmpty) {
              final realTotal = await _sumWarehouseStockForItemDb(
                txn,
                itemId: itemId,
                itemBarcode: barcode,
                itemName: name,
              );
              await txn.update(
                'items',
                {qtyCol: _numOrInt(realTotal)},
                where: '${whereEntry.key} = ?',
                whereArgs: [whereEntry.value],
              );
            }
          }
        }
      });

      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMsg = 'تعذر حفظ الصنف: $e';
        _saving = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.existing != null;
    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: Text(isEdit ? 'تعديل بيانات الصنف' : 'إضافة صنف جديد'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: SingleChildScrollView(
            child: Form(
              key: _formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_errorMsg != null) ...[
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(8),
                      margin: const EdgeInsets.only(bottom: 10),
                      decoration: BoxDecoration(
                        color: _tint(AppTheme.dangerRed, 0.12),
                        borderRadius: BorderRadius.circular(8),
                        border:
                            Border.all(color: _tint(AppTheme.dangerRed, 0.4)),
                      ),
                      child: Text(
                        _errorMsg!,
                        style: const TextStyle(
                          color: AppTheme.dangerRed,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ],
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
                  Directionality(
                    textDirection: TextDirection.ltr,
                    child: TextFormField(
                      controller: _barcodeCtrl,
                      decoration: InputDecoration(
                        labelText: 'الباركود (يولَّد تلقائياً إذا تُرك فارغاً)',
                        prefixIcon: const Icon(Icons.qr_code_2_rounded),
                        isDense: true,
                        suffixIcon: IconButton(
                          tooltip: 'مسح بالكاميرا',
                          onPressed: () => _scanTo(_barcodeCtrl),
                          icon: const Icon(Icons.qr_code_scanner_rounded),
                        ),
                      ),
                      validator: (v) {
                        final val = (v ?? '').trim();
                        if (val.isNotEmpty && !_code128TextRegex.hasMatch(val)) {
                          return 'استخدم أحرفاً/أرقاماً إنجليزية فقط';
                        }
                        return null;
                      },
                    ),
                  ),
                  const SizedBox(height: 6),
                  Align(
                    alignment: Alignment.centerRight,
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        ActionChip(
                          avatar: const Icon(Icons.auto_fix_high_rounded,
                              size: 16),
                          label: Text(
                            _generatingCode
                                ? 'جارٍ التوليد...'
                                : 'توليد Code128',
                            style: const TextStyle(fontSize: 11.5),
                          ),
                          onPressed: _generatingCode
                              ? null
                              : () => _generateCode(ean13: false),
                        ),
                        ActionChip(
                          avatar: const Icon(Icons.pin_outlined, size: 16),
                          label: const Text(
                            'توليد EAN-13',
                            style: TextStyle(fontSize: 11.5),
                          ),
                          onPressed: _generatingCode
                              ? null
                              : () => _generateCode(ean13: true),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  Directionality(
                    textDirection: TextDirection.ltr,
                    child: TextFormField(
                      controller: _serialCtrl,
                      decoration: InputDecoration(
                        labelText: 'الرقم التسلسلي / IMEI (اختياري)',
                        prefixIcon:
                            const Icon(Icons.confirmation_number_outlined),
                        isDense: true,
                        suffixIcon: IconButton(
                          tooltip: 'مسح S/N بالكاميرا',
                          onPressed: () => _scanTo(_serialCtrl),
                          icon: const Icon(Icons.qr_code_scanner_rounded),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _catCtrl,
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
                  DropdownButtonFormField<String>(
                    key: ValueKey('item_wh_$_selectedWarehouse'),
                    initialValue: _selectedWarehouse,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'المستودع الافتراضي',
                      prefixIcon: Icon(Icons.warehouse_outlined),
                      isDense: true,
                    ),
                    items: _warehouseOptions
                        .map((w) => DropdownMenuItem(value: w, child: Text(w)))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setState(() => _selectedWarehouse = v);
                    },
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
                            labelText: 'سعر التكلفة',
                            prefixText: '\$ ',
                            isDense: true,
                          ),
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
                            labelText: 'سعر البيع',
                            prefixText: '\$ ',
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
                          controller: _qtyCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: InputDecoration(
                            labelText: isEdit
                                ? 'إجمالي الرصيد (يُحدِّث المستودع)'
                                : 'الكمية الابتدائية',
                            isDense: true,
                          ),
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
                            labelText: 'حد التنبيه (الأدنى)',
                            isDense: true,
                          ),
                        ),
                      ),
                    ],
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
                    width: 15,
                    height: 15,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.save_rounded, size: 18),
            label: Text(isEdit ? 'حفظ التعديلات' : 'إضافة الصنف'),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 2) نافذة توليد دفعة أرقام تسلسلية تلقائياً
// ---------------------------------------------------------------------------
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
  late int _selectedItemIndex;
  late String _selectedWarehouse;
  late final TextEditingController _prefixCtrl;
  late final TextEditingController _countCtrl;
  late final TextEditingController _noteCtrl;
  bool _saving = false;
  String? _errorMsg;

  @override
  void initState() {
    super.initState();
    int idx = 0;
    if (widget.initialItem != null) {
      final found = widget.items.indexWhere(
        (it) =>
            (it['id'] != null && it['id'] == widget.initialItem!['id']) ||
            (_dlgItemName(it) == _dlgItemName(widget.initialItem!)),
      );
      if (found >= 0) idx = found;
    }
    _selectedItemIndex = idx;
    final current = widget.items[_selectedItemIndex];
    final wh = _dlgItemWarehouse(current);
    _selectedWarehouse = widget.warehouses.contains(wh)
        ? wh
        : (widget.warehouses.isNotEmpty
            ? widget.warehouses.first
            : 'المستودع الرئيسي');

    _prefixCtrl = TextEditingController(text: _suggestPrefix(current));
    final q = _dlgItemQty(current).round();
    final defaultCount = (q > 0 && q <= 50) ? q : 10;
    _countCtrl = TextEditingController(text: '$defaultCount');
    _noteCtrl = TextEditingController();
  }

  String _suggestPrefix(_JsonMap item) {
    final code = _dlgItemCode(item);
    if (code.isNotEmpty) {
      return _sanitizeAsciiPrefix(code, fallback: 'SN');
    }
    final name = _dlgItemName(item);
    return _sanitizeAsciiPrefix(name, fallback: 'SN');
  }

  @override
  void dispose() {
    _prefixCtrl.dispose();
    _countCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _generateAndSave() async {
    final count = _parseIntSafe(_countCtrl.text);
    if (count < 1 || count > 500) {
      setState(() => _errorMsg = 'أدخل عدداً صحيحاً بين 1 و 500.');
      return;
    }

    final prefix = _sanitizeAsciiPrefix(_prefixCtrl.text, fallback: 'SN');
    final item = widget.items[_selectedItemIndex];

    setState(() {
      _saving = true;
      _errorMsg = null;
    });

    try {
      final db = await DbHelper.instance.database;
      int inserted = 0;

      await db.transaction((txn) async {
        final generated = await _generateUniqueSerialsBatchDb(
          txn,
          count: count,
          prefix: prefix,
        );
        inserted = await _insertSerialBatchDb(
          txn,
          serials: generated,
          itemId: item['id'],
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
      setState(() {
        _errorMsg = 'تعذر توليد الأرقام التسلسلية: $e';
        _saving = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.items[_selectedItemIndex];
    final existingCount = widget.existingSerialsCountOf(item);
    final sanitizedPrefix =
        _sanitizeAsciiPrefix(_prefixCtrl.text, fallback: 'SN');

    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: const Text('توليد دفعة أرقام تسلسلية'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_errorMsg != null) ...[
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(8),
                    margin: const EdgeInsets.only(bottom: 10),
                    decoration: BoxDecoration(
                      color: _tint(AppTheme.dangerRed, 0.12),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      _errorMsg!,
                      style: const TextStyle(
                        color: AppTheme.dangerRed,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ],
                DropdownButtonFormField<int>(
                  key: ValueKey('bs_item_$_selectedItemIndex'),
                  initialValue: _selectedItemIndex,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'الصنف',
                    isDense: true,
                  ),
                  items: List.generate(widget.items.length, (i) {
                    final it = widget.items[i];
                    return DropdownMenuItem(
                      value: i,
                      child: Text(
                        _dlgItemName(it),
                        overflow: TextOverflow.ellipsis,
                      ),
                    );
                  }),
                  onChanged: (v) {
                    if (v == null) return;
                    final nextItem = widget.items[v];
                    setState(() {
                      _selectedItemIndex = v;
                      _prefixCtrl.text = _suggestPrefix(nextItem);
                      final wh = _dlgItemWarehouse(nextItem);
                      if (widget.warehouses.contains(wh)) {
                        _selectedWarehouse = wh;
                      }
                    });
                  },
                ),
                const SizedBox(height: 6),
                Text(
                  'الأرقام المسجلة حالياً لهذا الصنف: $existingCount  •  كمية المخزون: ${_formatQtyValue(_dlgItemQty(item))}',
                  style: TextStyle(
                    fontSize: 11,
                    color: AppTheme.isDark
                        ? AppTheme.darkTextMuted
                        : AppTheme.textMuted,
                  ),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  key: ValueKey('bs_wh_$_selectedWarehouse'),
                  initialValue: _selectedWarehouse,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'المستودع',
                    isDense: true,
                  ),
                  items: widget.warehouses
                      .map((w) => DropdownMenuItem(value: w, child: Text(w)))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setState(() => _selectedWarehouse = v);
                  },
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: Directionality(
                        textDirection: TextDirection.ltr,
                        child: TextField(
                          controller: _prefixCtrl,
                          onChanged: (_) => setState(() {}),
                          decoration: const InputDecoration(
                            labelText: 'البادئة (ASCII)',
                            isDense: true,
                          ),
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
                Wrap(
                  spacing: 6,
                  children: [5, 10, 20, 50].map((n) {
                    return ActionChip(
                      label: Text('$n', style: const TextStyle(fontSize: 11.5)),
                      onPressed: () => setState(() => _countCtrl.text = '$n'),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  decoration: BoxDecoration(
                    color: _tint(AppTheme.primaryTeal, 0.1),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Directionality(
                    textDirection: TextDirection.ltr,
                    child: Text(
                      'Format: $sanitizedPrefix-${_formatDateCompact(DateTime.now())}-XXXX',
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _noteCtrl,
                  decoration: const InputDecoration(
                    labelText: 'ملاحظة الدفعة (اختياري)',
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
            onPressed: _saving ? null : _generateAndSave,
            icon: _saving
                ? const SizedBox(
                    width: 15,
                    height: 15,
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

// ---------------------------------------------------------------------------
// 3) نافذة إضافة رقم تسلسلي / IMEI مفرد يدوياً أو بالمسح
// ---------------------------------------------------------------------------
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
  late int _selectedItemIndex;
  late String _selectedWarehouse;
  String _selectedStatus = 'متاح';
  final _serialCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();
  bool _saving = false;
  String? _errorMsg;

  static const List<String> _statuses = ['متاح', 'مباع', 'مرتجع', 'تالف'];

  @override
  void initState() {
    super.initState();
    int idx = 0;
    if (widget.initialItem != null) {
      final found = widget.items.indexWhere(
        (it) =>
            (it['id'] != null && it['id'] == widget.initialItem!['id']) ||
            (_dlgItemName(it) == _dlgItemName(widget.initialItem!)),
      );
      if (found >= 0) idx = found;
    }
    _selectedItemIndex = idx;
    final wh = _dlgItemWarehouse(widget.items[_selectedItemIndex]);
    _selectedWarehouse = widget.warehouses.contains(wh)
        ? wh
        : (widget.warehouses.isNotEmpty
            ? widget.warehouses.first
            : 'المستودع الرئيسي');
  }

  @override
  void dispose() {
    _serialCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _scanSerial() async {
    final code = await BarcodeScannerSheet.scan(context);
    if (!mounted || code == null || code.trim().isEmpty) return;
    setState(() => _serialCtrl.text = code.trim());
  }

  Future<void> _generateOne() async {
    try {
      final db = await DbHelper.instance.database;
      final item = widget.items[_selectedItemIndex];
      final prefix = _sanitizeAsciiPrefix(
        _dlgItemCode(item).isNotEmpty ? _dlgItemCode(item) : _dlgItemName(item),
        fallback: 'SN',
      );
      final list = await _generateUniqueSerialsBatchDb(
        db,
        count: 1,
        prefix: prefix,
      );
      if (!mounted || list.isEmpty) return;
      setState(() => _serialCtrl.text = list.first);
    } catch (e) {
      if (!mounted) return;
      setState(() => _errorMsg = 'تعذر توليد السيريال: $e');
    }
  }

  Future<void> _save() async {
    final sn = _serialCtrl.text.trim();
    if (sn.isEmpty) {
      setState(() => _errorMsg = 'أدخل الرقم التسلسلي أو امسحه بالكاميرا.');
      return;
    }
    if (!_code128TextRegex.hasMatch(sn)) {
      setState(
        () => _errorMsg = 'استخدم أحرفاً وأرقاماً إنجليزية فقط لطباعة الباركود.',
      );
      return;
    }

    setState(() {
      _saving = true;
      _errorMsg = null;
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
          _errorMsg = 'الرقم التسلسلي "$sn" مسجل مسبقاً في النظام.';
          _saving = false;
        });
        return;
      }

      final item = widget.items[_selectedItemIndex];
      await _insertSerialBatchDb(
        db,
        serials: [sn],
        itemId: item['id'],
        itemBarcode: _dlgItemCode(item),
        itemName: _dlgItemName(item),
        warehouseName: _selectedWarehouse,
        status: _selectedStatus,
        note: _noteCtrl.text.trim(),
      );

      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMsg = 'تعذر حفظ الرقم التسلسلي: $e';
        _saving = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: const Text('إضافة رقم تسلسلي / IMEI'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_errorMsg != null) ...[
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(8),
                    margin: const EdgeInsets.only(bottom: 10),
                    decoration: BoxDecoration(
                      color: _tint(AppTheme.dangerRed, 0.12),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      _errorMsg!,
                      style: const TextStyle(
                        color: AppTheme.dangerRed,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ],
                DropdownButtonFormField<int>(
                  key: ValueKey('ss_item_$_selectedItemIndex'),
                  initialValue: _selectedItemIndex,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'الصنف',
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
                    if (v != null) setState(() => _selectedItemIndex = v);
                  },
                ),
                const SizedBox(height: 10),
                Directionality(
                  textDirection: TextDirection.ltr,
                  child: TextField(
                    controller: _serialCtrl,
                    decoration: InputDecoration(
                      labelText: 'S/N or IMEI *',
                      prefixIcon: const Icon(Icons.confirmation_number_outlined),
                      isDense: true,
                      suffixIcon: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: 'توليد تلقائي',
                            onPressed: _generateOne,
                            icon: const Icon(Icons.auto_fix_high_rounded),
                          ),
                          IconButton(
                            tooltip: 'مسح بالكاميرا',
                            onPressed: _scanSerial,
                            icon: const Icon(Icons.qr_code_scanner_rounded),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        key: ValueKey('ss_wh_$_selectedWarehouse'),
                        initialValue: _selectedWarehouse,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'المستودع',
                          isDense: true,
                        ),
                        items: widget.warehouses
                            .map((w) =>
                                DropdownMenuItem(value: w, child: Text(w)))
                            .toList(),
                        onChanged: (v) {
                          if (v != null) setState(() => _selectedWarehouse = v);
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        key: ValueKey('ss_st_$_selectedStatus'),
                        initialValue: _selectedStatus,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'الحالة',
                          isDense: true,
                        ),
                        items: _statuses
                            .map((s) =>
                                DropdownMenuItem(value: s, child: Text(s)))
                            .toList(),
                        onChanged: (v) {
                          if (v != null) setState(() => _selectedStatus = v);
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
                    width: 15,
                    height: 15,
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

// ---------------------------------------------------------------------------
// 4) نافذة إضافة / تعديل مستودع
// ---------------------------------------------------------------------------
class _WarehouseFormDialog extends StatefulWidget {
  final _JsonMap? existing;

  const _WarehouseFormDialog({this.existing});

  @override
  State<_WarehouseFormDialog> createState() => _WarehouseFormDialogState();
}

class _WarehouseFormDialogState extends State<_WarehouseFormDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameCtrl;
  late final TextEditingController _locCtrl;
  late final TextEditingController _mgrCtrl;
  late final TextEditingController _phoneCtrl;
  late final TextEditingController _notesCtrl;
  bool _saving = false;
  String? _errorMsg;

  @override
  void initState() {
    super.initState();
    final ex = widget.existing;
    _nameCtrl = TextEditingController(text: '${ex?['name'] ?? ''}');
    _locCtrl = TextEditingController(text: '${ex?['location'] ?? ''}');
    _mgrCtrl = TextEditingController(text: '${ex?['manager'] ?? ''}');
    _phoneCtrl = TextEditingController(text: '${ex?['phone'] ?? ''}');
    _notesCtrl = TextEditingController(text: '${ex?['notes'] ?? ''}');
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
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _errorMsg = null;
    });

    final name = _nameCtrl.text.trim();
    final loc = _locCtrl.text.trim();
    final mgr = _mgrCtrl.text.trim();
    final phone = _phoneCtrl.text.trim();
    final notes = _notesCtrl.text.trim();

    try {
      final db = await DbHelper.instance.database;
      final ex = widget.existing;

      await db.transaction((txn) async {
        final dup = await txn.query(
          'warehouses',
          columns: ['id'],
          where: ex == null
              ? 'LOWER(name) = LOWER(?)'
              : 'LOWER(name) = LOWER(?) AND id != ?',
          whereArgs: ex == null ? [name] : [name, ex['id']],
          limit: 1,
        );
        if (dup.isNotEmpty) {
          throw StateError('يوجد مستودع آخر بنفس الاسم.');
        }

        if (ex == null) {
          final _SqlRow row = {
            'name': name,
            'location': loc,
            'manager': mgr,
            'phone': phone,
            'notes': notes,
            'created_at': _formatDateTimeNow(),
          };
          await txn.insert('warehouses', row);
        } else {
          final oldName = '${ex['name'] ?? ''}'.trim();
          await txn.update(
            'warehouses',
            {
              'name': name,
              'location': loc,
              'manager': mgr,
              'phone': phone,
              'notes': notes,
            },
            where: 'id = ?',
            whereArgs: [ex['id']],
          );

          if (oldName.isNotEmpty && oldName != name) {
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

            final itemCols = await _readTableColumns(txn, 'items');
            final whCol = _pickColumn(itemCols, ['warehouse', 'warehouse_name']);
            if (whCol.isNotEmpty) {
              await txn.update(
                'items',
                {whCol: name},
                where: '$whCol = ?',
                whereArgs: [oldName],
              );
            }
          }
        }
      });

      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMsg = '$e'.replaceFirst('Bad state: ', '');
        _saving = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.existing != null;
    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: Text(isEdit ? 'تعديل المستودع' : 'إضافة مستودع جديد'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: SingleChildScrollView(
            child: Form(
              key: _formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_errorMsg != null) ...[
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(8),
                      margin: const EdgeInsets.only(bottom: 10),
                      decoration: BoxDecoration(
                        color: _tint(AppTheme.dangerRed, 0.12),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        _errorMsg!,
                        style: const TextStyle(
                          color: AppTheme.dangerRed,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ],
                  TextFormField(
                    controller: _nameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'اسم المستودع *',
                      prefixIcon: Icon(Icons.warehouse_outlined),
                      isDense: true,
                    ),
                    validator: (v) =>
                        (v == null || v.trim().isEmpty) ? 'أدخل الاسم' : null,
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _locCtrl,
                    decoration: const InputDecoration(
                      labelText: 'الموقع / العنوان',
                      prefixIcon: Icon(Icons.location_on_outlined),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _mgrCtrl,
                          decoration: const InputDecoration(
                            labelText: 'أمين المستودع',
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextFormField(
                          controller: _phoneCtrl,
                          keyboardType: TextInputType.phone,
                          decoration: const InputDecoration(
                            labelText: 'رقم التواصل',
                            isDense: true,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _notesCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'ملاحظات',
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
            icon: const Icon(Icons.save_rounded, size: 18),
            label: Text(isEdit ? 'حفظ' : 'إضافة'),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 5) نافذة التسوية الجردية
// ---------------------------------------------------------------------------
class _AdjustmentFormDialog extends StatefulWidget {
  final List<_JsonMap> items;
  final List<String> warehouses;
  final List<_JsonMap> warehouseStocks;

  const _AdjustmentFormDialog({
    required this.items,
    required this.warehouses,
    required this.warehouseStocks,
  });

  @override
  State<_AdjustmentFormDialog> createState() => _AdjustmentFormDialogState();
}

class _AdjustmentFormDialogState extends State<_AdjustmentFormDialog> {
  static const List<String> _adjTypes = [
    'جرد فعلي (تحديد رصيد)',
    'زيادة / توريد',
    'عجز / إتلاف',
  ];

  int _selectedItemIndex = 0;
  late String _selectedWarehouse;
  String _adjType = _adjTypes.first;
  final _qtyCtrl = TextEditingController(text: '0');
  final _reasonCtrl = TextEditingController();
  bool _saving = false;
  String? _errorMsg;

  @override
  void initState() {
    super.initState();
    final wh = _dlgItemWarehouse(widget.items.first);
    _selectedWarehouse = widget.warehouses.contains(wh)
        ? wh
        : (widget.warehouses.isNotEmpty
            ? widget.warehouses.first
            : 'المستودع الرئيسي');
    _syncDefaultQty();
  }

  @override
  void dispose() {
    _qtyCtrl.dispose();
    _reasonCtrl.dispose();
    super.dispose();
  }

  double get _currentPreviewQty => _availableInWarehouse(
        widget.warehouseStocks,
        widget.items[_selectedItemIndex],
        _selectedWarehouse,
      );

  double _computeNewQty(double oldQty, double inputQty) {
    if (_adjType == _adjTypes[1]) return oldQty + inputQty;
    if (_adjType == _adjTypes[2]) {
      final res = oldQty - inputQty;
      return res < 0 ? 0.0 : res;
    }
    return inputQty < 0 ? 0.0 : inputQty;
  }

  void _syncDefaultQty() {
    if (_adjType == _adjTypes[0]) {
      _qtyCtrl.text = _numOrInt(_currentPreviewQty).toString();
    } else {
      _qtyCtrl.text = '1';
    }
  }

  Future<void> _save() async {
    final inputVal = _parseDoubleSafe(_qtyCtrl.text, fallback: -1);
    if (inputVal < 0) {
      setState(() => _errorMsg = 'أدخل كمية صحيحة (0 أو أكثر).');
      return;
    }

    setState(() {
      _saving = true;
      _errorMsg = null;
    });

    try {
      final db = await DbHelper.instance.database;
      final item = widget.items[_selectedItemIndex];
      final itemId = item['id'];
      final itemName = _dlgItemName(item);
      final itemCode = _dlgItemCode(item);
      final nowStr = _formatDateTimeNow();

      await db.transaction((txn) async {
        final itemCols = await _readTableColumns(txn, 'items');
        final qtyCol = _pickColumn(itemCols, ['qty', 'quantity', 'stock']);
        final nameCol = _pickColumn(itemCols, ['name', 'item_name']);
        final codeCol = _pickColumn(itemCols, ['barcode', 'code', 'sku']);

        final hasWs = await _hasAnyWarehouseStockForItemDb(
          txn,
          itemId: itemId,
          itemBarcode: itemCode,
          itemName: itemName,
        );
        if (!hasWs) {
          await _upsertWarehouseStockQtyDb(
            txn,
            itemId: itemId,
            itemBarcode: itemCode,
            itemName: itemName,
            warehouseName: _dlgItemWarehouse(item),
            qty: _dlgItemQty(item),
          );
        }

        final oldQty = await _readWarehouseStockQtyDb(
              txn,
              itemId: itemId,
              itemBarcode: itemCode,
              itemName: itemName,
              warehouseName: _selectedWarehouse,
            ) ??
            0.0;
        final newQty = _computeNewQty(oldQty, inputVal);
        final changeQty = newQty - oldQty;

        await _upsertWarehouseStockQtyDb(
          txn,
          itemId: itemId,
          itemBarcode: itemCode,
          itemName: itemName,
          warehouseName: _selectedWarehouse,
          qty: newQty,
        );

        final totalQty = await _sumWarehouseStockForItemDb(
          txn,
          itemId: itemId,
          itemBarcode: itemCode,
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
              {qtyCol: _numOrInt(totalQty)},
              where: '${whereEntry.key} = ?',
              whereArgs: [whereEntry.value],
            );
          }
        }

        final cntRes =
            await txn.rawQuery('SELECT COUNT(*) as c FROM stock_adjustments');
        final nextSeq =
            ((cntRes.isEmpty ? 0 : ((cntRes.first['c'] as num?)?.toInt() ?? 0)) +
                    1)
                .toString()
                .padLeft(3, '0');
        final refNo = 'ADJ-${_formatDateCompact(DateTime.now())}-$nextSeq';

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
          'date': nowStr,
        };
        await txn.insert('stock_adjustments', adjRow);
      });

      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMsg = 'تعذر حفظ التسوية: $e';
        _saving = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final oldQty = _currentPreviewQty;
    final inputVal = _parseDoubleSafe(_qtyCtrl.text).clamp(0.0, 1e12).toDouble();
    final newQty = _computeNewQty(oldQty, inputVal);
    final diff = newQty - oldQty;
    final diffColor = diff >= 0 ? AppTheme.successGreen : AppTheme.dangerRed;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: const Text('تسوية جردية'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_errorMsg != null) ...[
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(8),
                    margin: const EdgeInsets.only(bottom: 10),
                    decoration: BoxDecoration(
                      color: _tint(AppTheme.dangerRed, 0.12),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      _errorMsg!,
                      style: const TextStyle(
                        color: AppTheme.dangerRed,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ],
                DropdownButtonFormField<int>(
                  key: ValueKey('adj_item_$_selectedItemIndex'),
                  initialValue: _selectedItemIndex,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'الصنف',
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
                      final wh = _dlgItemWarehouse(widget.items[v]);
                      if (widget.warehouses.contains(wh)) {
                        _selectedWarehouse = wh;
                      }
                      _syncDefaultQty();
                    });
                  },
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  key: ValueKey('adj_wh_$_selectedWarehouse'),
                  initialValue: _selectedWarehouse,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'المستودع',
                    isDense: true,
                  ),
                  items: widget.warehouses
                      .map((w) => DropdownMenuItem(value: w, child: Text(w)))
                      .toList(),
                  onChanged: (v) {
                    if (v == null) return;
                    setState(() {
                      _selectedWarehouse = v;
                      _syncDefaultQty();
                    });
                  },
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  key: ValueKey('adj_type_$_adjType'),
                  initialValue: _adjType,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'نوع التسوية',
                    isDense: true,
                  ),
                  items: _adjTypes
                      .map((t) => DropdownMenuItem(value: t, child: Text(t)))
                      .toList(),
                  onChanged: (v) {
                    if (v == null) return;
                    setState(() {
                      _adjType = v;
                      _syncDefaultQty();
                    });
                  },
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _qtyCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: _adjType == _adjTypes[0]
                        ? 'الكمية الفعلية الجديدة'
                        : 'الكمية المراد تعديلها',
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: _tint(diffColor, 0.1),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: _tint(diffColor, 0.35)),
                  ),
                  child: Text(
                    'الحالي: ${_formatQtyValue(oldQty)}  ->  الجديد: ${_formatQtyValue(newQty)}  (الفرق: ${diff >= 0 ? "+" : ""}${_formatQtyValue(diff)})',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: diffColor,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _reasonCtrl,
                  decoration: const InputDecoration(
                    labelText: 'السبب / الملاحظة (اختياري)',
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
            icon: const Icon(Icons.check_rounded, size: 18),
            label: const Text('اعتماد التسوية'),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 6) نافذة التحويل بين المستودعات
// ---------------------------------------------------------------------------
class _TransferFormDialog extends StatefulWidget {
  final List<_JsonMap> items;
  final List<String> warehouses;
  final List<_JsonMap> warehouseStocks;

  const _TransferFormDialog({
    required this.items,
    required this.warehouses,
    required this.warehouseStocks,
  });

  @override
  State<_TransferFormDialog> createState() => _TransferFormDialogState();
}

class _TransferFormDialogState extends State<_TransferFormDialog> {
  int _selectedItemIndex = 0;
  late String _fromWh;
  late String _toWh;
  final _qtyCtrl = TextEditingController(text: '1');
  final _noteCtrl = TextEditingController();
  bool _saving = false;
  String? _errorMsg;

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

  double get _availableFrom => _availableInWarehouse(
        widget.warehouseStocks,
        widget.items[_selectedItemIndex],
        _fromWh,
      );

  double get _availableTo => _availableInWarehouse(
        widget.warehouseStocks,
        widget.items[_selectedItemIndex],
        _toWh,
      );

  Future<void> _save() async {
    if (_fromWh == _toWh) {
      setState(() => _errorMsg = 'اختر مستودعاً مستقبِلاً مختلفاً عن المصدر.');
      return;
    }
    final qty = _parseDoubleSafe(_qtyCtrl.text);
    if (qty <= 0) {
      setState(() => _errorMsg = 'أدخل كمية تحويل أكبر من صفر.');
      return;
    }

    setState(() {
      _saving = true;
      _errorMsg = null;
    });

    try {
      final db = await DbHelper.instance.database;
      final item = widget.items[_selectedItemIndex];
      final itemId = item['id'];
      final itemName = _dlgItemName(item);
      final itemCode = _dlgItemCode(item);
      final nowStr = _formatDateTimeNow();

      await db.transaction((txn) async {
        final itemCols = await _readTableColumns(txn, 'items');
        final qtyCol = _pickColumn(itemCols, ['qty', 'quantity', 'stock']);
        final nameCol = _pickColumn(itemCols, ['name', 'item_name']);
        final codeCol = _pickColumn(itemCols, ['barcode', 'code', 'sku']);

        final hasWs = await _hasAnyWarehouseStockForItemDb(
          txn,
          itemId: itemId,
          itemBarcode: itemCode,
          itemName: itemName,
        );
        if (!hasWs) {
          await _upsertWarehouseStockQtyDb(
            txn,
            itemId: itemId,
            itemBarcode: itemCode,
            itemName: itemName,
            warehouseName: _dlgItemWarehouse(item),
            qty: _dlgItemQty(item),
          );
        }

        final liveFrom = await _readWarehouseStockQtyDb(
              txn,
              itemId: itemId,
              itemBarcode: itemCode,
              itemName: itemName,
              warehouseName: _fromWh,
            ) ??
            0.0;
        if (qty > liveFrom + 0.0001) {
          throw StateError(
            'الكمية المتاحة في "$_fromWh" هي (${_formatQtyValue(liveFrom)}) فقط.',
          );
        }

        final liveTo = await _readWarehouseStockQtyDb(
              txn,
              itemId: itemId,
              itemBarcode: itemCode,
              itemName: itemName,
              warehouseName: _toWh,
            ) ??
            0.0;

        await _upsertWarehouseStockQtyDb(
          txn,
          itemId: itemId,
          itemBarcode: itemCode,
          itemName: itemName,
          warehouseName: _fromWh,
          qty: (liveFrom - qty) < 0 ? 0.0 : (liveFrom - qty),
        );
        await _upsertWarehouseStockQtyDb(
          txn,
          itemId: itemId,
          itemBarcode: itemCode,
          itemName: itemName,
          warehouseName: _toWh,
          qty: liveTo + qty,
        );

        final totalQty = await _sumWarehouseStockForItemDb(
          txn,
          itemId: itemId,
          itemBarcode: itemCode,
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
              {qtyCol: _numOrInt(totalQty)},
              where: '${whereEntry.key} = ?',
              whereArgs: [whereEntry.value],
            );
          }
        }

        final cntRes =
            await txn.rawQuery('SELECT COUNT(*) as c FROM stock_transfers');
        final nextSeq =
            ((cntRes.isEmpty ? 0 : ((cntRes.first['c'] as num?)?.toInt() ?? 0)) +
                    1)
                .toString()
                .padLeft(3, '0');
        final refNo = 'TRF-${_formatDateCompact(DateTime.now())}-$nextSeq';

        final _SqlRow trRow = {
          'ref_no': refNo,
          'item_id': itemId,
          'item_name': itemName,
          'from_warehouse': _fromWh,
          'to_warehouse': _toWh,
          'qty': qty,
          'note': _noteCtrl.text.trim(),
          'date': nowStr,
        };
        await txn.insert('stock_transfers', trRow);
      });

      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMsg = '$e'.replaceFirst('Bad state: ', '');
        _saving = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final availFrom = _availableFrom;
    final availTo = _availableTo;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: const Text('تحويل مخزني بين المستودعات'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_errorMsg != null) ...[
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(8),
                    margin: const EdgeInsets.only(bottom: 10),
                    decoration: BoxDecoration(
                      color: _tint(AppTheme.dangerRed, 0.12),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      _errorMsg!,
                      style: const TextStyle(
                        color: AppTheme.dangerRed,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ],
                DropdownButtonFormField<int>(
                  key: ValueKey('tr_item_$_selectedItemIndex'),
                  initialValue: _selectedItemIndex,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'الصنف',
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
                    if (v != null) setState(() => _selectedItemIndex = v);
                  },
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  key: ValueKey('tr_from_$_fromWh'),
                  initialValue: _fromWh,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'من مستودع (المصدر)',
                    isDense: true,
                  ),
                  items: widget.warehouses
                      .map((w) => DropdownMenuItem(value: w, child: Text(w)))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setState(() => _fromWh = v);
                  },
                ),
                const SizedBox(height: 4),
                Text(
                  'الرصيد المتاح بالمصدر: ${_formatQtyValue(availFrom)}',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: availFrom > 0
                        ? AppTheme.successGreen
                        : AppTheme.dangerRed,
                  ),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  key: ValueKey('tr_to_$_toWh'),
                  initialValue: _toWh,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'إلى مستودع (المستقبل)',
                    isDense: true,
                  ),
                  items: widget.warehouses
                      .map((w) => DropdownMenuItem(value: w, child: Text(w)))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setState(() => _toWh = v);
                  },
                ),
                const SizedBox(height: 4),
                Text(
                  'الرصيد الحالي بالمستقبل: ${_formatQtyValue(availTo)}',
                  style: TextStyle(
                    fontSize: 11,
                    color: AppTheme.isDark
                        ? AppTheme.darkTextMuted
                        : AppTheme.textMuted,
                  ),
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
                          labelText: 'الكمية المحوّلة',
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton(
                      onPressed: availFrom > 0
                          ? () => setState(
                                () => _qtyCtrl.text =
                                    _numOrInt(availFrom).toString(),
                              )
                          : null,
                      child: const Text('الكل'),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _noteCtrl,
                  decoration: const InputDecoration(
                    labelText: 'ملاحظة السند (اختياري)',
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
            icon: const Icon(Icons.swap_horiz_rounded, size: 18),
            label: const Text('تنفيذ التحويل'),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 7) محرر مقاس الملصق القابل لإعادة الاستخدام (50×20 / 60×20 / A4 3×8 / مخصص)
// ---------------------------------------------------------------------------
class _LabelConfigEditor extends StatefulWidget {
  final _LabelPrintConfig config;
  final ValueChanged<_LabelPrintConfig> onChanged;
  final bool saveAsDefault;
  final ValueChanged<bool> onSaveAsDefaultChanged;
  final bool lockSaveAsDefault;
  final ValueChanged<String?>? onErrorChanged;

  const _LabelConfigEditor({
    required this.config,
    required this.onChanged,
    required this.saveAsDefault,
    required this.onSaveAsDefaultChanged,
    this.lockSaveAsDefault = false,
    this.onErrorChanged,
  });

  @override
  State<_LabelConfigEditor> createState() => _LabelConfigEditorState();
}

class _LabelConfigEditorState extends State<_LabelConfigEditor> {
  late final TextEditingController _widthCtrl;
  late final TextEditingController _heightCtrl;
  String? _dimError;

  @override
  void initState() {
    super.initState();
    _widthCtrl = TextEditingController(text: _formatMm(widget.config.widthMm));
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
    setState(() => _dimError = null);
    widget.onErrorChanged?.call(null);

    if (preset.id == 'custom') {
      final w = widget.config.isA4Grid ? 50.0 : widget.config.widthMm;
      final h = widget.config.isA4Grid ? 20.0 : widget.config.heightMm;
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

    _widthCtrl.text = _formatMm(preset.widthMm);
    _heightCtrl.text = _formatMm(preset.heightMm);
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

  void _onCustomDimChanged() {
    final w = _parseDoubleSafe(_widthCtrl.text, fallback: -1);
    final h = _parseDoubleSafe(_heightCtrl.text, fallback: -1);
    if (w < 25 || w > 210 || h < 12 || h > 297) {
      const msg = 'العرض يجب أن يكون بين 25 و 210 مم، والارتفاع بين 12 و 297 مم.';
      setState(() => _dimError = msg);
      widget.onErrorChanged?.call(msg);
      return;
    }
    setState(() => _dimError = null);
    widget.onErrorChanged?.call(null);
    widget.onChanged(
      widget.config.copyWith(
        presetId: 'custom',
        widthMm: w,
        heightMm: h,
        isA4Grid: false,
      ),
    );
  }

  Widget _buildPreview() {
    final cfg = widget.config;
    final borderColor =
        AppTheme.isDark ? AppTheme.darkBorder : AppTheme.borderLight;
    final textColor =
        AppTheme.isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;

    if (cfg.isA4Grid) {
      return Center(
        child: Container(
          width: 78,
          height: 108,
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(4),
            border: Border.all(color: borderColor),
          ),
          child: Column(
            children: List.generate(cfg.a4Rows.clamp(4, 12), (_) {
              return Expanded(
                child: Row(
                  children: List.generate(cfg.a4Columns.clamp(2, 5), (_) {
                    return Expanded(
                      child: Container(
                        margin: const EdgeInsets.all(1),
                        decoration: BoxDecoration(
                          border: Border.all(
                            color: _tint(AppTheme.primaryTeal, 0.5),
                            width: 0.6,
                          ),
                        ),
                      ),
                    );
                  }),
                ),
              );
            }),
          ),
        ),
      );
    }

    final ratio = (cfg.widthMm / cfg.heightMm).clamp(0.7, 4.5);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 210, maxHeight: 92),
        child: AspectRatio(
          aspectRatio: ratio,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: AppTheme.primaryTeal, width: 1.1),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                if (cfg.includeHeader)
                  const Text(
                    'ONYX NEBRAS ERP',
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 6.5,
                      color: Colors.black54,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                const Text(
                  'اسم الصنف التجريبي',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 7.5,
                    color: Colors.black87,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Expanded(
                  child: Container(
                    margin: const EdgeInsets.symmetric(vertical: 2),
                    decoration: BoxDecoration(
                      border: Border.symmetric(
                        vertical: BorderSide(color: Colors.black87, width: 1.5),
                      ),
                      color: Colors.black12,
                    ),
                    alignment: Alignment.center,
                    child: const Text(
                      '||| || |||| || |||',
                      style: TextStyle(
                        fontSize: 10,
                        letterSpacing: 1.0,
                        color: Colors.black87,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                ),
                Text(
                  cfg.includePrice
                      ? 'ONX-00001  |  \$10.00'
                      : (cfg.includeSku ? 'SKU: ONX-00001' : 'ONX-00001'),
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 6.8,
                    color: textColor == AppTheme.darkTextMuted
                        ? Colors.black87
                        : Colors.black87,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cfg = widget.config;
    final mutedColor =
        AppTheme.isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'مقاس الملصق:',
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.bold,
            color: AppTheme.isDark
                ? AppTheme.darkTextPrimary
                : AppTheme.textDark,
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
              selectedColor: _tint(AppTheme.primaryTeal, 0.25),
              onSelected: (_) => _selectPreset(p),
            );
          }).toList(),
        ),
        if (cfg.presetId == 'custom') ...[
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _widthCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  onChanged: (_) => _onCustomDimChanged(),
                  decoration: const InputDecoration(
                    labelText: 'العرض (مم)',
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
                  onChanged: (_) => _onCustomDimChanged(),
                  decoration: const InputDecoration(
                    labelText: 'الارتفاع (مم)',
                    isDense: true,
                  ),
                ),
              ),
            ],
          ),
          if (_dimError != null) ...[
            const SizedBox(height: 4),
            Text(
              _dimError!,
              style: const TextStyle(fontSize: 11, color: AppTheme.dangerRed),
            ),
          ],
        ],
        if (cfg.isA4Grid) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<int>(
                  key: ValueKey('a4_cols_${cfg.a4Columns}'),
                  initialValue: cfg.a4Columns,
                  decoration: const InputDecoration(
                    labelText: 'الأعمدة',
                    isDense: true,
                  ),
                  items: [2, 3, 4, 5]
                      .map((n) => DropdownMenuItem(value: n, child: Text('$n')))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) {
                      widget.onChanged(cfg.copyWith(a4Columns: v));
                    }
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: DropdownButtonFormField<int>(
                  key: ValueKey('a4_rows_${cfg.a4Rows}'),
                  initialValue: cfg.a4Rows,
                  decoration: const InputDecoration(
                    labelText: 'الصفوف',
                    isDense: true,
                  ),
                  items: [4, 5, 6, 7, 8, 9, 10, 11, 12]
                      .map((n) => DropdownMenuItem(value: n, child: Text('$n')))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) {
                      widget.onChanged(cfg.copyWith(a4Rows: v));
                    }
                  },
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 8),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: AppTheme.isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color:
                  AppTheme.isDark ? AppTheme.darkBorder : AppTheme.borderLight,
            ),
          ),
          child: Column(
            children: [
              _buildPreview(),
              const SizedBox(height: 4),
              Text(
                cfg.isCompact
                    ? 'معاينة تقريبية (${cfg.displaySummary}) — تفعيل الوضع المضغوط تلقائياً'
                    : 'معاينة تقريبية (${cfg.displaySummary})',
                style: TextStyle(fontSize: 10, color: mutedColor),
              ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          controlAffinity: ListTileControlAffinity.leading,
          value: cfg.includeHeader,
          title: const Text(
            'إظهار ترويسة النظام (ONYX NEBRAS ERP)',
            style: TextStyle(fontSize: 12),
          ),
          onChanged: (v) =>
              widget.onChanged(cfg.copyWith(includeHeader: v ?? false)),
        ),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          controlAffinity: ListTileControlAffinity.leading,
          value: cfg.includeSku,
          title: const Text(
            'إظهار رمز SKU',
            style: TextStyle(fontSize: 12),
          ),
          onChanged: (v) =>
              widget.onChanged(cfg.copyWith(includeSku: v ?? false)),
        ),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          controlAffinity: ListTileControlAffinity.leading,
          value: cfg.includePrice,
          title: const Text(
            'إظهار سعر البيع',
            style: TextStyle(fontSize: 12),
          ),
          onChanged: (v) =>
              widget.onChanged(cfg.copyWith(includePrice: v ?? false)),
        ),
        if (!widget.lockSaveAsDefault)
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            controlAffinity: ListTileControlAffinity.leading,
            value: widget.saveAsDefault,
            title: const Text(
              'حفظ هذا المقاس كافتراضي للطباعة القادمة',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
            ),
            onChanged: (v) => widget.onSaveAsDefaultChanged(v ?? false),
          ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// 8) نافذة طباعة باركود / سيريال الصنف
// ---------------------------------------------------------------------------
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
  late _LabelPrintConfig _config;
  late Set<String> _selectedSerials;
  bool _printSerialsMode = false;
  bool _includeItemSerial = false;
  bool _saveAsDefault = false;
  String? _dimError;

  @override
  void initState() {
    super.initState();
    _config = widget.initialConfig;
    _selectedSerials = Set<String>.from(widget.availableSerials);
    _includeItemSerial = widget.itemSerial.isNotEmpty;
  }

  @override
  void dispose() {
    _countCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    if (_dimError != null) return;
    if (_printSerialsMode && _selectedSerials.isEmpty) return;
    final count = _parseIntSafe(_countCtrl.text, fallback: 1).clamp(1, 100);
    Navigator.of(context).pop(
      _BarcodePrintRequest(
        printSerials: _printSerialsMode,
        count: count,
        includeItemSerial: _includeItemSerial,
        serials: _selectedSerials.toList(),
        config: _config,
        saveAsDefault: _saveAsDefault,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final canSubmit = _dimError == null &&
        (!_printSerialsMode || _selectedSerials.isNotEmpty);

    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: const Text('طباعة ملصقات الباركود'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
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
                    'Barcode: ${widget.barcodeValue}',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: AppTheme.isDark
                          ? AppTheme.darkTextMuted
                          : AppTheme.textMuted,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                if (widget.availableSerials.isNotEmpty) ...[
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      ChoiceChip(
                        label: const Text(
                          'باركود الصنف',
                          style: TextStyle(fontSize: 11.5),
                        ),
                        selected: !_printSerialsMode,
                        selectedColor: _tint(AppTheme.primaryTeal, 0.25),
                        onSelected: (_) =>
                            setState(() => _printSerialsMode = false),
                      ),
                      ChoiceChip(
                        label: Text(
                          'الأرقام التسلسلية (${widget.availableSerials.length})',
                          style: const TextStyle(fontSize: 11.5),
                        ),
                        selected: _printSerialsMode,
                        selectedColor: _tint(AppTheme.primaryTeal, 0.25),
                        onSelected: (_) =>
                            setState(() => _printSerialsMode = true),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                ],
                if (!_printSerialsMode) ...[
                  TextField(
                    controller: _countCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'عدد الملصقات (1 - 100)',
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    children: [1, 2, 5, 10, 20].map((n) {
                      return ActionChip(
                        label: Text('$n', style: const TextStyle(fontSize: 11)),
                        onPressed: () => setState(() => _countCtrl.text = '$n'),
                      );
                    }).toList(),
                  ),
                  if (widget.itemSerial.isNotEmpty)
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      controlAffinity: ListTileControlAffinity.leading,
                      value: _includeItemSerial,
                      title: Text(
                        'تضمين S/N الصنف (${widget.itemSerial})',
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
                        'المحدد: ${_selectedSerials.length} / ${widget.availableSerials.length}',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Row(
                        children: [
                          TextButton(
                            onPressed: () => setState(() {
                              _selectedSerials =
                                  Set<String>.from(widget.availableSerials);
                            }),
                            child: const Text('الكل'),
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
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 130),
                    child: SingleChildScrollView(
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: widget.availableSerials.map((sn) {
                          final sel = _selectedSerials.contains(sn);
                          return FilterChip(
                            label: Directionality(
                              textDirection: TextDirection.ltr,
                              child: Text(
                                sn,
                                style: const TextStyle(fontSize: 10.5),
                              ),
                            ),
                            selected: sel,
                            onSelected: (v) {
                              setState(() {
                                if (v) {
                                  _selectedSerials.add(sn);
                                } else {
                                  _selectedSerials.remove(sn);
                                }
                              });
                            },
                          );
                        }).toList(),
                      ),
                    ),
                  ),
                ],
                const Divider(height: 18),
                _LabelConfigEditor(
                  config: _config,
                  onChanged: (c) => setState(() => _config = c),
                  saveAsDefault: _saveAsDefault,
                  onSaveAsDefaultChanged: (v) =>
                      setState(() => _saveAsDefault = v),
                  onErrorChanged: (err) => setState(() => _dimError = err),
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
            onPressed: canSubmit ? _submit : null,
            icon: const Icon(Icons.print_rounded, size: 18),
            label: Text(
              _printSerialsMode
                  ? 'طباعة (${_selectedSerials.length})'
                  : 'طباعة',
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 9) نافذة إعداد المقاس الافتراضي أو طباعة ملصقات الأرقام التسلسلية
// ---------------------------------------------------------------------------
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
  String? _dimError;

  @override
  void initState() {
    super.initState();
    _config = widget.initialConfig;
    _saveAsDefault = widget.defaultSaveAsDefault;
  }

  void _submit() {
    if (_dimError != null) return;
    Navigator.of(context).pop(
      _SerialPrintRequest(
        config: _config,
        saveAsDefault: widget.defaultSaveAsDefault ? true : _saveAsDefault,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: Text(widget.title),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (widget.labelCount > 0) ...[
                  Text(
                    'عدد الملصقات الجاهزة للطباعة: ${widget.labelCount}',
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                _LabelConfigEditor(
                  config: _config,
                  onChanged: (c) => setState(() => _config = c),
                  saveAsDefault: _saveAsDefault,
                  lockSaveAsDefault: widget.defaultSaveAsDefault,
                  onSaveAsDefaultChanged: (v) =>
                      setState(() => _saveAsDefault = v),
                  onErrorChanged: (err) => setState(() => _dimError = err),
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
            onPressed: _dimError == null ? _submit : null,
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
