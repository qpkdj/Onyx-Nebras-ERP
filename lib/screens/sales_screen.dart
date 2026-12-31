import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:sqflite/sqflite.dart' show ConflictAlgorithm, DatabaseExecutor;
import '../theme/app_theme.dart';
import '../database/db_helper.dart';
import '../services/currency_service.dart';
import '../widgets/barcode_scanner_dialog.dart';

typedef _JsonMap = Map<String, dynamic>;
typedef _SqlRow = Map<String, Object?>;
typedef _ColumnSet = Set<String>;

final RegExp _asciiSerialRegex = RegExp(r'^[\x21-\x7E]+$');

Color _tint(Color color, double opacity) {
  final alpha = (opacity * 255).round().clamp(0, 255).toInt();
  return color.withAlpha(alpha);
}

List<String> _parseSerialList(dynamic raw) {
  final List<String> result = [];
  if (raw is List) {
    for (final s in raw) {
      final clean = '$s'.trim();
      if (clean.isNotEmpty && !result.contains(clean)) {
        result.add(clean);
      }
    }
  } else if (raw != null) {
    for (final part in '$raw'.split(',')) {
      final clean = part.trim();
      if (clean.isNotEmpty && !result.contains(clean)) {
        result.add(clean);
      }
    }
  }
  return result;
}

class SalesScreen extends StatefulWidget {
  const SalesScreen({super.key});

  @override
  State<SalesScreen> createState() => _SalesScreenState();
}

class _SalesScreenState extends State<SalesScreen> {
  final _searchCtrl = TextEditingController();
  final _invSearchCtrl = TextEditingController();
  final _customerCtrl = TextEditingController(text: 'عميل نقدي');
  final _discountCtrl = TextEditingController(text: '0');
  final _paidCtrl = TextEditingController();

  static pw.Font? _pdfRegularFont;
  static pw.Font? _pdfBoldFont;
  static bool _pdfFontsChecked = false;
  static final RegExp _arabicRegex = RegExp(r'[\u0600-\u06FF]');
  static final RegExp _code128Regex = RegExp(r'^[\x20-\x7E]+$');
  static final RegExp _unsafeFileChars = RegExp(r'[\\/:*?"<>|]');

  int _activeTab = 0; // 0: نقطة البيع، 1: سجل الفواتير
  bool _loading = true;
  bool _saving = false;
  bool _paidTouchedManually = false;

  String _itemQuery = '';
  String _invoiceQuery = '';
  String _statusFilter = 'الكل';
  String _paymentMethod = 'نقداً';

  List<_JsonMap> _items = [];
  List<_JsonMap> _invoices = [];
  List<_JsonMap> _allSerials = [];
  Map<String, String> _invoiceSerialsMap = {};
  final List<_JsonMap> _cart = [];

  static const List<String> _paymentMethods = [
    'نقداً',
    'تحويل بنكي',
    'بطاقة Visa / Mastercard',
    'آجل',
  ];

  static const List<String> _statusFilters = [
    'الكل',
    'مدفوعة',
    'جزئية',
    'آجلة',
  ];

  @override
  void initState() {
    super.initState();
    _loadAll();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _invSearchCtrl.dispose();
    _customerCtrl.dispose();
    _discountCtrl.dispose();
    _paidCtrl.dispose();
    super.dispose();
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

  int _toInt(dynamic value) {
    if (value == null) return 0;
    if (value is num) return value.toInt();
    return int.tryParse('$value'.trim()) ?? _toDouble(value).toInt();
  }

  String _itemName(_JsonMap item) {
    final name = '${item['name'] ?? item['item_name'] ?? 'صنف'}'.trim();
    return name.isEmpty ? 'صنف' : name;
  }

  String _itemCode(_JsonMap item) {
    return '${item['barcode'] ?? item['code'] ?? item['sku'] ?? ''}'.trim();
  }

  double _itemPrice(_JsonMap item) {
    final raw = item['sale_price'] ?? item['price'] ?? item['unit_price'];
    return _toDouble(raw);
  }

  double _itemQty(_JsonMap item) {
    final raw = item['qty'] ?? item['quantity'] ?? item['stock'];
    return _toDouble(raw);
  }

  Object _numOrInt(double value) {
    if (value.isFinite && value == value.roundToDouble()) {
      return value.toInt();
    }
    return value;
  }

  String _pdfMoney(
    double value, {
    required String currencyCode,
    required bool hasArabicFont,
  }) {
    if (!hasArabicFont && CurrencyService.isArabicSymbol(currencyCode)) {
      final neg = value < 0 && value.abs() >= 0.005;
      final absVal = value.abs() < 0.005 ? 0.0 : value.abs();
      final parts = absVal.toStringAsFixed(2).split('.');
      final whole = parts[0].replaceAllMapped(
        RegExp(r'(\d)(?=(\d{3})+(?!\d))'),
        (m) => '${m[1]},',
      );
      final numStr = '$whole.${parts[1]}';
      return neg ? '-$numStr $currencyCode' : '$numStr $currencyCode';
    }
    return CurrencyService.instance.format(value, currencyCode: currencyCode);
  }

  bool _serialBelongsToTarget(
    _JsonMap serialRow, {
    required dynamic targetId,
    required String targetBarcode,
    required String targetName,
  }) {
    final sItemId = serialRow['item_id'];
    if (targetId != null && sItemId != null && targetId == sItemId) {
      return true;
    }
    final cleanCode = targetBarcode.trim().toLowerCase();
    final sCode = '${serialRow['item_barcode'] ?? ''}'.trim().toLowerCase();
    if (cleanCode.isNotEmpty && sCode.isNotEmpty && cleanCode == sCode) {
      return true;
    }
    if (targetId == null && cleanCode.isEmpty) {
      return '${serialRow['item_name'] ?? ''}'.trim().toLowerCase() ==
          targetName.trim().toLowerCase();
    }
    return false;
  }

  bool _serialBelongsToItem(_JsonMap serialRow, _JsonMap item) {
    return _serialBelongsToTarget(
      serialRow,
      targetId: item['id'],
      targetBarcode: _itemCode(item),
      targetName: _itemName(item),
    );
  }

  bool _isSameCartItem(_JsonMap line, _JsonMap item) {
    final id = item['id'];
    if (id != null && line['item_id'] == id) return true;
    final code = _itemCode(item).toLowerCase();
    final lineCode = '${line['barcode'] ?? ''}'.trim().toLowerCase();
    if (id == null && code.isNotEmpty && lineCode.isNotEmpty) {
      return lineCode == code;
    }
    if (id == null && code.isEmpty) {
      return '${line['item_name'] ?? ''}'.trim().toLowerCase() ==
          _itemName(item).toLowerCase();
    }
    return false;
  }

  int _availableSerialCountForItem(_JsonMap item) {
    int count = 0;
    for (final s in _allSerials) {
      final st = '${s['status'] ?? 'متاح'}'.trim();
      if (st == 'متاح' && _serialBelongsToItem(s, item)) {
        count++;
      }
    }
    return count;
  }

  _JsonMap? _findItemOwningSerial(_JsonMap serialRow) {
    for (final it in _items) {
      if (_serialBelongsToItem(serialRow, it)) return it;
    }
    return null;
  }

  List<String> _availableSerialsForCartLine(int lineIndex) {
    if (lineIndex < 0 || lineIndex >= _cart.length) return [];
    final line = _cart[lineIndex];
    final Set<String> usedElsewhere = {};
    for (int i = 0; i < _cart.length; i++) {
      if (i == lineIndex) continue;
      for (final sn in _parseSerialList(_cart[i]['serials'])) {
        usedElsewhere.add(sn.toLowerCase());
      }
    }

    final List<String> list = [];
    for (final s in _allSerials) {
      final st = '${s['status'] ?? 'متاح'}'.trim();
      if (st != 'متاح') continue;
      if (!_serialBelongsToTarget(
        s,
        targetId: line['item_id'],
        targetBarcode: '${line['barcode'] ?? ''}',
        targetName: '${line['item_name'] ?? ''}',
      )) {
        continue;
      }
      final sn = '${s['serial_no'] ?? ''}'.trim();
      if (sn.isEmpty || usedElsewhere.contains(sn.toLowerCase())) continue;
      if (!list.contains(sn)) list.add(sn);
    }
    list.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return list;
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

  static bool _isValidCode128(String data) {
    final trimmed = data.trim();
    return trimmed.isNotEmpty && _code128Regex.hasMatch(trimmed);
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
    String tableName,
    String colName,
    String definition,
  ) async {
    if (cols.contains(colName)) return;
    try {
      await db.execute('ALTER TABLE $tableName ADD COLUMN $colName $definition');
      cols.add(colName);
    } catch (_) {
      // تجاهل إن كان العمود موجوداً بالفعل
    }
  }

  Future<void> _ensureSalesTables(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS invoices (
        invoice_no TEXT PRIMARY KEY,
        kind TEXT NOT NULL DEFAULT 'sale',
        party_name TEXT NOT NULL,
        date TEXT NOT NULL,
        subtotal REAL NOT NULL DEFAULT 0,
        discount REAL NOT NULL DEFAULT 0,
        total REAL NOT NULL DEFAULT 0,
        currency TEXT NOT NULL DEFAULT 'YER',
        payment_method TEXT NOT NULL DEFAULT 'نقداً',
        status TEXT NOT NULL DEFAULT 'مدفوعة',
        paid REAL NOT NULL DEFAULT 0,
        remaining REAL NOT NULL DEFAULT 0
      )
    ''');

    final invCols = await _getTableColumns(db, 'invoices');
    if (invCols.isNotEmpty) {
      await _addColumnIfMissing(
        db,
        invCols,
        'invoices',
        'paid',
        'REAL NOT NULL DEFAULT 0',
      );
      await _addColumnIfMissing(
        db,
        invCols,
        'invoices',
        'remaining',
        'REAL NOT NULL DEFAULT 0',
      );
    }

    await db.execute('''
      CREATE TABLE IF NOT EXISTS invoice_items (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        invoice_no TEXT NOT NULL,
        barcode TEXT NOT NULL,
        item_name TEXT NOT NULL,
        qty INTEGER NOT NULL DEFAULT 1,
        price REAL NOT NULL DEFAULT 0,
        discount REAL NOT NULL DEFAULT 0,
        line_total REAL NOT NULL DEFAULT 0,
        serial_no TEXT DEFAULT ''
      )
    ''');

    final lineCols = await _getTableColumns(db, 'invoice_items');
    if (lineCols.isNotEmpty) {
      await _addColumnIfMissing(
        db,
        lineCols,
        'invoice_items',
        'serial_no',
        "TEXT DEFAULT ''",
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
  }

  Future<void> _adjustItemStock({
    required DatabaseExecutor txn,
    required _ColumnSet itemCols,
    required String stockCol,
    required dynamic rawItemId,
    required String barcode,
    required String itemName,
    required double delta,
  }) async {
    if (stockCol.isEmpty || delta == 0) return;

    String whereCol = '';
    Object? whereVal;

    if (rawItemId != null && itemCols.contains('id')) {
      whereCol = 'id';
      whereVal = rawItemId;
    } else if (barcode.isNotEmpty && itemCols.contains('barcode')) {
      whereCol = 'barcode';
      whereVal = barcode;
    } else if (itemName.isNotEmpty && itemCols.contains('name')) {
      whereCol = 'name';
      whereVal = itemName;
    }

    if (whereCol.isEmpty || whereVal == null) return;

    final found = await txn.query(
      'items',
      where: '$whereCol = ?',
      whereArgs: [whereVal],
      limit: 1,
    );
    if (found.isEmpty) return;

    final curQty = _toDouble(found.first[stockCol]);
    final nextQty = curQty + delta;
    final clampedQty = nextQty < 0 ? 0.0 : nextQty;
    final _SqlRow upd = {stockCol: _numOrInt(clampedQty)};
    await txn.update(
      'items',
      upd,
      where: '$whereCol = ?',
      whereArgs: [whereVal],
    );
  }

  Future<void> _loadAll() async {
    try {
      final db = await DbHelper.instance.database;
      await _ensureSalesTables(db);
      await CurrencyService.instance.loadFromDb();

      final rawItems = await DbHelper.instance.getItems();
      final rawInvoices = await DbHelper.instance.getInvoices('sale');
      final rawSerials = await DbHelper.instance.getItemSerials();

      final Map<String, String> invSerials = {};
      try {
        final lineCols = await _getTableColumns(db, 'invoice_items');
        if (lineCols.contains('serial_no')) {
          final Map<String, List<String>> acc = {};
          final sRows = await db.query(
            'invoice_items',
            columns: ['invoice_no', 'serial_no'],
            where: "serial_no IS NOT NULL AND serial_no != ''",
          );
          for (final r in sRows) {
            final invNo = '${r['invoice_no'] ?? ''}'.trim();
            final parts = _parseSerialList(r['serial_no']);
            if (invNo.isEmpty || parts.isEmpty) continue;
            final bucket = acc.putIfAbsent(invNo, () => []);
            for (final sn in parts) {
              if (!bucket.contains(sn)) bucket.add(sn);
            }
          }
          for (final entry in acc.entries) {
            invSerials[entry.key] = entry.value.join(', ');
          }
        }
      } catch (_) {
        // تجاهل إن لم تتوفر أرقام تسلسلية بعد
      }

      if (!mounted) return;
      setState(() {
        _items = rawItems.map(_toMap).toList();
        _invoices = rawInvoices.map(_toMap).toList();
        _allSerials = rawSerials.map(_toMap).toList();
        _invoiceSerialsMap = invSerials;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      _showSnack('تعذر تحميل بيانات المبيعات: $e', isError: true);
    }
  }

  double get _cartSubtotal {
    double sum = 0.0;
    for (final line in _cart) {
      sum += _toDouble(line['qty']) * _toDouble(line['price']);
    }
    return sum;
  }

  double get _discountValue {
    final val = _toDouble(_discountCtrl.text);
    if (val < 0) return 0.0;
    if (val > _cartSubtotal) return _cartSubtotal;
    return val;
  }

  double get _netTotal {
    final net = _cartSubtotal - _discountValue;
    return net < 0 ? 0.0 : net;
  }

  double get _paidValue {
    if (_paymentMethod == 'آجل' && !_paidTouchedManually) {
      return 0.0;
    }
    if (!_paidTouchedManually) {
      return _netTotal;
    }
    final val = _toDouble(_paidCtrl.text);
    return val < 0 ? 0.0 : val;
  }

  double get _remainingValue {
    final rem = _netTotal - _paidValue;
    return rem > 0 ? rem : 0.0;
  }

  double get _changeValue {
    final chg = _paidValue - _netTotal;
    return chg > 0 ? chg : 0.0;
  }

  String get _computedStatus {
    if (_netTotal <= 0) return 'مدفوعة';
    if (_paidValue <= 0.001) return 'آجلة';
    if (_paidValue + 0.001 < _netTotal) return 'جزئية';
    return 'مدفوعة';
  }

  double get _totalSalesSum {
    double sum = 0.0;
    for (final inv in _invoices) {
      sum += _toDouble(inv['total']);
    }
    return sum;
  }

  int get _paidInvoicesCount {
    int count = 0;
    for (final inv in _invoices) {
      if ('${inv['status'] ?? ''}' == 'مدفوعة') count++;
    }
    return count;
  }

  int get _creditInvoicesCount {
    int count = 0;
    for (final inv in _invoices) {
      final st = '${inv['status'] ?? ''}';
      if (st == 'آجلة' || st == 'جزئية') count++;
    }
    return count;
  }

  List<_JsonMap> get _filteredItems {
    final q = _itemQuery.trim().toLowerCase();
    if (q.isEmpty) return _items;
    return _items.where((it) {
      final name = _itemName(it).toLowerCase();
      final code = _itemCode(it).toLowerCase();
      if (name.contains(q) || code.contains(q)) return true;

      for (final s in _allSerials) {
        if ('${s['status'] ?? 'متاح'}'.trim() == 'متاح' &&
            _serialBelongsToItem(s, it) &&
            '${s['serial_no'] ?? ''}'.toLowerCase().contains(q)) {
          return true;
        }
      }
      return false;
    }).toList();
  }

  List<_JsonMap> get _filteredInvoices {
    final q = _invoiceQuery.trim().toLowerCase();
    return _invoices.where((inv) {
      final st = '${inv['status'] ?? ''}';
      final statusOk = _statusFilter == 'الكل' || st == _statusFilter;
      if (!statusOk) return false;
      if (q.isEmpty) return true;
      final invNo = '${inv['invoice_no'] ?? ''}';
      final serialsStr = _invoiceSerialsMap[invNo] ?? '';
      final hay =
          '$invNo ${inv['party_name'] ?? ''} ${inv['payment_method'] ?? ''} $serialsStr'
              .toLowerCase();
      return hay.contains(q);
    }).toList();
  }

  void _syncPaidField() {
    if (_paidTouchedManually) return;
    if (_paymentMethod == 'آجل') {
      _paidCtrl.text = '0';
    } else {
      _paidCtrl.text = _netTotal.toStringAsFixed(2);
    }
  }

  void _onSearchSubmitted(String value) {
    final query = value.trim();
    final lower = query.toLowerCase();
    if (lower.isEmpty) return;

    // 1) مطابقة الباركود المباشرة للصنف
    for (final it in _items) {
      final barcode = _itemCode(it).toLowerCase();
      if (barcode.isNotEmpty && barcode == lower) {
        _addItemToCart(it);
        _searchCtrl.clear();
        setState(() => _itemQuery = '');
        return;
      }
    }

    // 2) مطابقة الرقم التسلسلي / IMEI وإضافته تلقائياً إلى السلة
    for (final s in _allSerials) {
      final sn = '${s['serial_no'] ?? ''}'.trim();
      if (sn.toLowerCase() != lower) continue;

      final st = '${s['status'] ?? 'متاح'}'.trim();
      if (st != 'متاح') {
        _showSnack(
          'لا يمكن بيع الرقم التسلسلي "$sn" — حالته الحالية: $st',
          isError: true,
        );
        return;
      }

      final owner = _findItemOwningSerial(s);
      if (owner == null) {
        _showSnack(
          'لم يُعثر على الصنف المرتبط بالرقم التسلسلي "$sn"',
          isError: true,
        );
        return;
      }

      final added = _addItemToCartWithSerial(owner, sn);
      if (added) {
        _searchCtrl.clear();
        setState(() => _itemQuery = '');
      }
      return;
    }

    // 3) مطابقة الاسم الكامل
    for (final it in _items) {
      if (_itemName(it).toLowerCase() == lower) {
        _addItemToCart(it);
        _searchCtrl.clear();
        setState(() => _itemQuery = '');
        return;
      }
    }
  }

  void _addItemToCart(_JsonMap item) {
    final id = item['id'];
    final name = _itemName(item);
    final code = _itemCode(item);
    final price = _itemPrice(item);
    final maxQty = _itemQty(item);

    if (maxQty <= 0) {
      _showSnack('الكمية غير متوفرة حالياً للصنف "$name"', isError: true);
      return;
    }

    final existingIndex = _cart.indexWhere((line) => _isSameCartItem(line, item));

    if (existingIndex >= 0) {
      final currentQty = _toDouble(_cart[existingIndex]['qty']);
      if (currentQty + 1 > maxQty) {
        _showSnack('تجاوزت الرصيد المتاح ($maxQty)', isError: true);
        return;
      }
      setState(() {
        _cart[existingIndex]['qty'] = currentQty + 1;
        _syncPaidField();
      });
    } else {
      setState(() {
        final _JsonMap line = {
          'item_id': id,
          'item_name': name,
          'barcode': code,
          'price': price,
          'qty': 1.0,
          'max_qty': maxQty,
          'serials': <String>[],
        };
        _cart.add(line);
        _syncPaidField();
      });
    }
  }

  bool _addItemToCartWithSerial(_JsonMap item, String serialNo) {
    final cleanSn = serialNo.trim();
    if (cleanSn.isEmpty) return false;

    for (final line in _cart) {
      final existing = _parseSerialList(line['serials']);
      if (existing.any((e) => e.toLowerCase() == cleanSn.toLowerCase())) {
        _showSnack('الرقم التسلسلي ($cleanSn) مضاف بالفعل في السلة');
        return false;
      }
    }

    final name = _itemName(item);
    final maxQty = _itemQty(item);
    if (maxQty <= 0) {
      _showSnack('الكمية غير متوفرة حالياً للصنف "$name"', isError: true);
      return false;
    }

    final existingIndex = _cart.indexWhere((line) => _isSameCartItem(line, item));
    if (existingIndex >= 0) {
      final line = _cart[existingIndex];
      final currentQty = _toDouble(line['qty']);
      final serials = _parseSerialList(line['serials']);

      if (serials.length < currentQty) {
        setState(() {
          serials.add(cleanSn);
          line['serials'] = serials;
        });
        _showSnack('تم إرفاق الرقم التسلسلي ($cleanSn) للصنف "$name"');
        return true;
      }

      if (currentQty + 1 > maxQty) {
        _showSnack('تجاوزت الرصيد المتاح ($maxQty)', isError: true);
        return false;
      }

      setState(() {
        serials.add(cleanSn);
        line['serials'] = serials;
        line['qty'] = currentQty + 1;
        _syncPaidField();
      });
      _showSnack('تمت إضافة "$name" بالرقم التسلسلي ($cleanSn)');
      return true;
    }

    setState(() {
      _cart.add({
        'item_id': item['id'],
        'item_name': name,
        'barcode': _itemCode(item),
        'price': _itemPrice(item),
        'qty': 1.0,
        'max_qty': maxQty,
        'serials': <String>[cleanSn],
      });
      _syncPaidField();
    });
    _showSnack('تمت إضافة "$name" بالرقم التسلسلي ($cleanSn)');
    return true;
  }

  void _changeCartQty(int index, double delta) {
    if (index < 0 || index >= _cart.length) return;
    final line = _cart[index];
    final current = _toDouble(line['qty']);
    final maxQty = _toDouble(line['max_qty']);
    final next = current + delta;

    if (next <= 0) {
      setState(() {
        _cart.removeAt(index);
        _syncPaidField();
      });
      return;
    }

    if (maxQty > 0 && next > maxQty) {
      _showSnack('الكمية المتاحة بالمخزن هي $maxQty فقط', isError: true);
      return;
    }

    List<String>? trimmedSerials;
    final serials = _parseSerialList(line['serials']);
    if (serials.length > next.floor()) {
      final keepCount = next.floor();
      trimmedSerials = serials.sublist(keepCount);
      serials.removeRange(keepCount, serials.length);
    }

    setState(() {
      line['qty'] = next;
      line['serials'] = serials;
      _syncPaidField();
    });

    if (trimmedSerials != null && trimmedSerials.isNotEmpty) {
      _showSnack(
        'تم إلغاء تحديد الرقم التسلسلي (${trimmedSerials.join(', ')}) لتقليل الكمية',
      );
    }
  }

  void _removeSerialFromCartLine(int lineIndex, String serialNo) {
    if (lineIndex < 0 || lineIndex >= _cart.length) return;
    setState(() {
      final serials = _parseSerialList(_cart[lineIndex]['serials']);
      serials.removeWhere((e) => e.toLowerCase() == serialNo.toLowerCase());
      _cart[lineIndex]['serials'] = serials;
    });
  }

  Future<void> _openSerialPicker(int lineIndex) async {
    if (lineIndex < 0 || lineIndex >= _cart.length) return;
    final line = _cart[lineIndex];
    final maxQty = _toDouble(line['max_qty']).floor();
    final safeMaxQty = maxQty > 0 ? maxQty : 1;
    final currentSelected = _parseSerialList(line['serials']);
    final availableForLine = _availableSerialsForCartLine(lineIndex);

    final Map<String, String> allStatusMap = {};
    for (final s in _allSerials) {
      final sn = '${s['serial_no'] ?? ''}'.trim().toLowerCase();
      if (sn.isNotEmpty) {
        allStatusMap[sn] = '${s['status'] ?? 'متاح'}'.trim();
      }
    }

    final Set<String> usedElsewhere = {};
    for (int i = 0; i < _cart.length; i++) {
      if (i == lineIndex) continue;
      for (final sn in _parseSerialList(_cart[i]['serials'])) {
        usedElsewhere.add(sn.toLowerCase());
      }
    }

    final picked = await showDialog<List<String>>(
      context: context,
      builder: (ctx) => _SerialPickerDialog(
        itemName: '${line['item_name'] ?? 'صنف'}',
        currentQty: _toDouble(line['qty']).floor(),
        maxQty: safeMaxQty,
        availableSerials: availableForLine,
        initialSelected: currentSelected,
        allSerialStatusMap: allStatusMap,
        usedInOtherLines: usedElsewhere,
      ),
    );

    if (picked == null || !mounted) return;
    setState(() {
      line['serials'] = picked;
      final curQty = _toDouble(line['qty']);
      if (picked.length > curQty) {
        line['qty'] = picked.length.toDouble();
        _syncPaidField();
      }
    });
  }

  Future<void> _editCartLinePrice(int index) async {
    if (index < 0 || index >= _cart.length) return;
    final line = _cart[index];
    final newPrice = await showDialog<double>(
      context: context,
      builder: (ctx) => _EditPriceDialog(
        itemName: '${line['item_name']}',
        currentPrice: _toDouble(line['price']),
        currencySymbol: CurrencyService.instance.symbol,
      ),
    );
    if (newPrice == null || !mounted) return;
    setState(() {
      _cart[index]['price'] = newPrice;
      _syncPaidField();
    });
  }

  void _clearCart() {
    setState(() {
      _cart.clear();
      _discountCtrl.text = '0';
      _customerCtrl.text = 'عميل نقدي';
      _paymentMethod = 'نقداً';
      _paidTouchedManually = false;
      _paidCtrl.text = '0.00';
    });
  }

  Future<void> _saveInvoice({required bool printAfter}) async {
    if (_cart.isEmpty) {
      _showSnack('أضف صنفاً واحداً على الأقل إلى السلة أولاً', isError: true);
      return;
    }

    final Set<String> seenSerials = {};
    for (final l in _cart) {
      for (final sn in _parseSerialList(l['serials'])) {
        final lower = sn.toLowerCase();
        if (!seenSerials.add(lower)) {
          _showSnack(
            'الرقم التسلسلي ($sn) مكرر داخل نفس الفاتورة',
            isError: true,
          );
          return;
        }
      }
    }

    final activeCurrency = CurrencyService.instance.code;
    final customerName = _customerCtrl.text.trim().isEmpty
        ? 'عميل نقدي'
        : _customerCtrl.text.trim();
    final subtotal = _cartSubtotal;
    final discount = _discountValue;
    final total = _netTotal;
    final paid = _paidValue > total ? total : _paidValue;
    final remaining = _remainingValue;
    final status = _computedStatus;

    final now = DateTime.now();
    final invoiceNo =
        'INV-${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}-${now.millisecondsSinceEpoch % 1000000}';
    final dateStr =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')} ${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';

    final List<_JsonMap> linesSnapshot = _cart.map((l) {
      final copy = _JsonMap.from(l);
      final serials = _parseSerialList(l['serials']);
      copy['serials'] = serials;
      copy['serial_no'] = serials.join(',');
      return copy;
    }).toList();

    setState(() => _saving = true);

    try {
      final db = await DbHelper.instance.database;
      await _ensureSalesTables(db);

      await db.transaction((txn) async {
        final invCols = await _getTableColumns(txn, 'invoices');
        final _SqlRow invRow = {
          'invoice_no': invoiceNo,
          'kind': 'sale',
          'type': 'sale',
          'party_name': customerName,
          'date': dateStr,
          'subtotal': subtotal,
          'discount': discount,
          'total': total,
          'paid': paid,
          'remaining': remaining,
          'currency': activeCurrency,
          'payment_method': _paymentMethod,
          'status': status,
        };

        if (invCols.isNotEmpty) {
          final _SqlRow filteredRow = {};
          for (final entry in invRow.entries) {
            if (invCols.contains(entry.key)) {
              filteredRow[entry.key] = entry.value;
            }
          }
          await txn.insert('invoices', filteredRow);
        } else {
          await txn.insert('invoices', invRow);
        }

        final lineCols = await _getTableColumns(txn, 'invoice_items');
        final itemCols = await _getTableColumns(txn, 'items');
        final serialCols = await _getTableColumns(txn, 'item_serials');
        String stockCol = '';
        if (itemCols.contains('qty')) {
          stockCol = 'qty';
        } else if (itemCols.contains('quantity')) {
          stockCol = 'quantity';
        } else if (itemCols.contains('stock')) {
          stockCol = 'stock';
        }

        final saleTag = 'بيع: $invoiceNo';

        for (final line in linesSnapshot) {
          final qty = _toDouble(line['qty']);
          final price = _toDouble(line['price']);
          final lineTotal = qty * price;
          final rawItemId = line['item_id'];
          final lineName = '${line['item_name'] ?? ''}';
          final lineBarcode = '${line['barcode'] ?? ''}'.trim();
          final lineSerials = _parseSerialList(line['serials']);

          final _SqlRow lineRow = {
            'invoice_no': invoiceNo,
            'item_id': rawItemId,
            'item_name': lineName,
            'barcode': lineBarcode,
            'qty': _numOrInt(qty),
            'price': price,
            'discount': 0.0,
            'total': lineTotal,
            'line_total': lineTotal,
            'serial_no': lineSerials.join(','),
          };

          if (lineCols.isNotEmpty) {
            final _SqlRow filteredLineRow = {};
            for (final entry in lineRow.entries) {
              if (lineCols.contains(entry.key)) {
                filteredLineRow[entry.key] = entry.value;
              }
            }
            await txn.insert('invoice_items', filteredLineRow);
          } else {
            await txn.insert('invoice_items', lineRow);
          }

          await _adjustItemStock(
            txn: txn,
            itemCols: itemCols,
            stockCol: stockCol,
            rawItemId: rawItemId,
            barcode: lineBarcode,
            itemName: lineName,
            delta: -qty,
          );

          if (serialCols.isNotEmpty && lineSerials.isNotEmpty) {
            for (final sn in lineSerials) {
              final foundSn = await txn.query(
                'item_serials',
                columns: ['id', 'status', 'note'],
                where: 'LOWER(serial_no) = LOWER(?)',
                whereArgs: [sn],
                limit: 1,
              );
              if (foundSn.isNotEmpty) {
                final curStatus = '${foundSn.first['status'] ?? 'متاح'}'.trim();
                if (curStatus != 'متاح') {
                  throw StateError(
                    'الرقم التسلسلي ($sn) غير متاح للبيع (حالته: $curStatus)',
                  );
                }
                final prevNote = '${foundSn.first['note'] ?? ''}'.trim();
                final nextNote = prevNote.isEmpty
                    ? saleTag
                    : (prevNote.contains(saleTag)
                        ? prevNote
                        : '$prevNote | $saleTag');
                await txn.update(
                  'item_serials',
                  {'status': 'مباع', 'note': nextNote},
                  where: 'id = ?',
                  whereArgs: [foundSn.first['id']],
                );
              } else {
                await txn.insert(
                  'item_serials',
                  {
                    'item_id': rawItemId,
                    'item_barcode': lineBarcode,
                    'item_name': lineName,
                    'serial_no': sn,
                    'warehouse_name': 'المستودع الرئيسي',
                    'status': 'مباع',
                    'note': saleTag,
                    'created_at': dateStr,
                  },
                  conflictAlgorithm: ConflictAlgorithm.ignore,
                );
              }
            }
          }
        }

        // تسجيل قيد اليومية وتحديث أرصدة الحسابات تلقائياً عند توفر الجداول
        final jeCols = await _getTableColumns(txn, 'journal_entries');
        final accCols = await _getTableColumns(txn, 'accounts');
        if (jeCols.isNotEmpty && accCols.isNotEmpty) {
          final entryNo = 'JE-${DateTime.now().microsecondsSinceEpoch}';
          final debitAcc = (_paymentMethod == 'تحويل بنكي' ||
                  _paymentMethod == 'بطاقة Visa / Mastercard')
              ? '1102'
              : '1101';

          if (paid > 0.001) {
            await txn.insert('journal_entries', {
              'entry_no': entryNo,
              'date': dateStr,
              'ref_no': invoiceNo,
              'account_code': debitAcc,
              'debit': paid,
              'credit': 0.0,
              'note': 'مبيعات ($_paymentMethod) - $customerName',
            });
            await txn.rawUpdate(
              'UPDATE accounts SET balance = balance + ? WHERE code = ?',
              [paid, debitAcc],
            );
          }

          if (remaining > 0.001) {
            await txn.insert('journal_entries', {
              'entry_no': entryNo,
              'date': dateStr,
              'ref_no': invoiceNo,
              'account_code': '1201',
              'debit': remaining,
              'credit': 0.0,
              'note': 'آجل مبيعات فاتورة $invoiceNo - $customerName',
            });
            await txn.rawUpdate(
              'UPDATE accounts SET balance = balance + ? WHERE code = ?',
              [remaining, '1201'],
            );
          }

          if (total > 0.001) {
            await txn.insert('journal_entries', {
              'entry_no': entryNo,
              'date': dateStr,
              'ref_no': invoiceNo,
              'account_code': '4101',
              'debit': 0.0,
              'credit': total,
              'note': 'إيراد فاتورة $invoiceNo',
            });
            await txn.rawUpdate(
              'UPDATE accounts SET balance = balance + ? WHERE code = ?',
              [total, '4101'],
            );
          }
        }
      });

      final _JsonMap invoiceData = {
        'invoice_no': invoiceNo,
        'party_name': customerName,
        'date': dateStr,
        'subtotal': subtotal,
        'discount': discount,
        'total': total,
        'paid': paid,
        'remaining': remaining,
        'currency': activeCurrency,
        'payment_method': _paymentMethod,
        'status': status,
      };

      if (!mounted) return;
      _clearCart();
      await _loadAll();

      if (!mounted) return;
      setState(() => _saving = false);

      int totalSoldSerials = 0;
      for (final l in linesSnapshot) {
        totalSoldSerials += _parseSerialList(l['serials']).length;
      }
      _showSnack(
        totalSoldSerials > 0
            ? 'تم حفظ الفاتورة ($invoiceNo) وتحويل ($totalSoldSerials) رقم تسلسلي إلى «مباع»'
            : 'تم حفظ الفاتورة ($invoiceNo) وخصم الكميات بنجاح',
      );

      if (printAfter) {
        await _printThermalReceipt(invoiceData, linesSnapshot);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      _showSnack('تعذر حفظ الفاتورة: $e', isError: true);
    }
  }

  Future<void> _showInvoiceDetails(_JsonMap invoice) async {
    final invoiceNo = '${invoice['invoice_no'] ?? ''}';
    final activeCurrency = CurrencyService.instance.code;
    List<_JsonMap> lines = [];

    try {
      final db = await DbHelper.instance.database;
      await _ensureSalesTables(db);
      final rows = await db.query(
        'invoice_items',
        where: 'invoice_no = ?',
        whereArgs: [invoiceNo],
        orderBy: 'id ASC',
      );
      lines = rows.map(_toMap).toList();
    } catch (_) {
      lines = [];
    }

    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text('تفاصيل الفاتورة $invoiceNo'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('العميل: ${invoice['party_name'] ?? 'عميل نقدي'}'),
                  Text('التاريخ: ${invoice['date'] ?? '-'}'),
                  Text('طريقة الدفع: ${invoice['payment_method'] ?? 'نقداً'}'),
                  Text('الحالة: ${invoice['status'] ?? '-'}'),
                  const Divider(height: 18),
                  if (lines.isEmpty)
                    const Text('لا توجد أصناف تفصيلية مسجلة لهذه الفاتورة.')
                  else
                    ...lines.map((l) {
                      final qty = _toDouble(l['qty']);
                      final price = _toDouble(l['price']);
                      final lt = _toDouble(l['total'] ?? l['line_total']);
                      final serials = _parseSerialList(l['serial_no']);
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '${l['item_name'] ?? ''}',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 12.5,
                                    ),
                                  ),
                                ),
                                Text(
                                  '${qty.toStringAsFixed(qty == qty.roundToDouble() ? 0 : 2)} x ${price.toStringAsFixed(2)} = ${lt.toStringAsFixed(2)}',
                                  style: const TextStyle(fontSize: 12),
                                ),
                              ],
                            ),
                            if (serials.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 2),
                                child: Directionality(
                                  textDirection: TextDirection.ltr,
                                  child: Text(
                                    'S/N: ${serials.join(', ')}',
                                    style: TextStyle(
                                      fontSize: 10.8,
                                      color: AppTheme.primaryTeal,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      );
                    }),
                  const Divider(height: 18),
                  Text(
                    'الإجمالي: ${CurrencyService.instance.format(_toDouble(invoice['total']), currencyCode: activeCurrency)}',
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 15,
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('إغلاق'),
            ),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primaryTeal,
                foregroundColor: Colors.white,
              ),
              onPressed: () async {
                Navigator.of(ctx).pop();
                await _printThermalReceipt(invoice, lines);
              },
              icon: const Icon(Icons.print_rounded, size: 17),
              label: const Text('طباعة حرارية'),
            ),
          ],
        ),
      ),
    );
  }

  pw.Widget _pdfInfoRow(
    String label,
    String value, {
    bool bold = false,
    required bool hasArabicFont,
  }) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 1),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(label, style: const pw.TextStyle(fontSize: 8)),
          pw.SizedBox(width: 8),
          pw.Flexible(
            child: pw.Text(
              value,
              textAlign: pw.TextAlign.right,
              textDirection: _textDir(value, hasArabicFont: hasArabicFont),
              style: pw.TextStyle(
                fontSize: 8,
                fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _printThermalReceipt(_JsonMap inv, List<_JsonMap> lines) async {
    try {
      await _loadPdfFontsIfAvailable();

      final baseFont = _pdfRegularFont ?? _pdfBoldFont;
      final boldFont = _pdfBoldFont ?? _pdfRegularFont;
      final hasArabicFont = baseFont != null;
      final theme = baseFont != null
          ? pw.ThemeData.withFont(
              base: baseFont,
              bold: boldFont ?? baseFont,
            )
          : null;

      final activeCurrency = CurrencyService.instance.code;
      final doc = pw.Document();
      final invNo = '${inv['invoice_no'] ?? '-'}';
      final date = '${inv['date'] ?? '-'}';
      final party = '${inv['party_name'] ?? 'Customer'}';
      final status = '${inv['status'] ?? 'مدفوعة'}';
      final subtotal = _toDouble(inv['subtotal']);
      final discount = _toDouble(inv['discount']);
      final total = _toDouble(inv['total']);
      final rawPaid = inv['paid'];
      final rawRemaining = inv['remaining'];
      final double paid =
          rawPaid != null && (_toDouble(rawPaid) > 0 || status != 'مدفوعة')
              ? _toDouble(rawPaid)
              : (status == 'مدفوعة' ? total : 0.0);
      final double remaining = rawRemaining != null &&
              (_toDouble(rawRemaining) > 0 || status != 'مدفوعة')
          ? _toDouble(rawRemaining)
          : (status == 'مدفوعة'
              ? 0.0
              : (total - paid > 0 ? total - paid : 0.0));
      final safeInvNo = invNo.trim().replaceAll(_unsafeFileChars, '_');
      final fileName =
          'invoice_${safeInvNo.isEmpty ? 'receipt' : safeInvNo}.pdf';

      final subtotalStr = _pdfMoney(
        subtotal,
        currencyCode: activeCurrency,
        hasArabicFont: hasArabicFont,
      );
      final discountStr = _pdfMoney(
        -discount,
        currencyCode: activeCurrency,
        hasArabicFont: hasArabicFont,
      );
      final totalStr = _pdfMoney(
        total,
        currencyCode: activeCurrency,
        hasArabicFont: hasArabicFont,
      );
      final paidStr = _pdfMoney(
        paid,
        currencyCode: activeCurrency,
        hasArabicFont: hasArabicFont,
      );
      final remainingStr = _pdfMoney(
        remaining,
        currencyCode: activeCurrency,
        hasArabicFont: hasArabicFont,
      );

      final List<pw.Widget> lineWidgets = [];
      for (final l in lines) {
        final q = _toDouble(l['qty']);
        final p = _toDouble(l['price']);
        final t = q * p;
        final name = '${l['item_name'] ?? 'Item'}';
        final serials = _parseSerialList(l['serials'] ?? l['serial_no']);
        lineWidgets.add(
          pw.Padding(
            padding: const pw.EdgeInsets.symmetric(vertical: 1.5),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Expanded(
                      child: pw.Text(
                        name,
                        textDirection: _textDir(
                          name,
                          hasArabicFont: hasArabicFont,
                        ),
                        style: const pw.TextStyle(fontSize: 7.5),
                      ),
                    ),
                    pw.SizedBox(width: 6),
                    pw.Text(
                      '${q.toStringAsFixed(0)} x ${p.toStringAsFixed(2)} = ${t.toStringAsFixed(2)}',
                      style: const pw.TextStyle(fontSize: 7.5),
                    ),
                  ],
                ),
                if (serials.isNotEmpty)
                  pw.Text(
                    'S/N: ${serials.join(', ')}',
                    style: const pw.TextStyle(fontSize: 6.4),
                  ),
              ],
            ),
          ),
        );
      }

      doc.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.roll80,
          margin: const pw.EdgeInsets.all(10),
          theme: theme,
          build: (pw.Context context) {
            return pw.Column(
              mainAxisSize: pw.MainAxisSize.min,
              crossAxisAlignment: pw.CrossAxisAlignment.center,
              children: [
                pw.Text(
                  'ONYX NEBRAS ERP',
                  style: pw.TextStyle(
                    fontSize: 13,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
                pw.SizedBox(height: 2),
                pw.Text(
                  'Sales Receipt / Detailed Invoice',
                  style: const pw.TextStyle(fontSize: 8.5),
                ),
                pw.Divider(),
                _pdfInfoRow(
                  'Invoice:',
                  invNo,
                  bold: true,
                  hasArabicFont: hasArabicFont,
                ),
                _pdfInfoRow(
                  'Date:',
                  date,
                  hasArabicFont: hasArabicFont,
                ),
                _pdfInfoRow(
                  'Customer:',
                  party,
                  hasArabicFont: hasArabicFont,
                ),
                _pdfInfoRow(
                  'Status:',
                  status,
                  hasArabicFont: hasArabicFont,
                ),
                _pdfInfoRow(
                  'Currency:',
                  activeCurrency,
                  hasArabicFont: hasArabicFont,
                ),
                if (lineWidgets.isNotEmpty) ...[
                  pw.Divider(),
                  pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    children: [
                      pw.Expanded(
                        child: pw.Text(
                          'Item',
                          style: pw.TextStyle(
                            fontSize: 8,
                            fontWeight: pw.FontWeight.bold,
                          ),
                        ),
                      ),
                      pw.SizedBox(width: 6),
                      pw.Text(
                        'Qty x Price',
                        style: pw.TextStyle(
                          fontSize: 8,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                  pw.SizedBox(height: 3),
                  ...lineWidgets,
                ],
                pw.Divider(),
                if (discount > 0) ...[
                  pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    children: [
                      pw.Text(
                        'Subtotal:',
                        style: const pw.TextStyle(fontSize: 8),
                      ),
                      pw.Text(
                        subtotalStr,
                        textDirection: _textDir(
                          subtotalStr,
                          hasArabicFont: hasArabicFont,
                        ),
                        style: const pw.TextStyle(fontSize: 8),
                      ),
                    ],
                  ),
                  pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    children: [
                      pw.Text(
                        'Discount:',
                        style: const pw.TextStyle(fontSize: 8),
                      ),
                      pw.Text(
                        discountStr,
                        textDirection: _textDir(
                          discountStr,
                          hasArabicFont: hasArabicFont,
                        ),
                        style: const pw.TextStyle(fontSize: 8),
                      ),
                    ],
                  ),
                ],
                pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    pw.Text(
                      'TOTAL:',
                      style: pw.TextStyle(
                        fontSize: 12,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                    pw.Text(
                      totalStr,
                      textDirection: _textDir(
                        totalStr,
                        hasArabicFont: hasArabicFont,
                      ),
                      style: pw.TextStyle(
                        fontSize: 12,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                  ],
                ),
                pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    pw.Text('Paid:', style: const pw.TextStyle(fontSize: 8)),
                    pw.Text(
                      paidStr,
                      textDirection: _textDir(
                        paidStr,
                        hasArabicFont: hasArabicFont,
                      ),
                      style: const pw.TextStyle(fontSize: 8),
                    ),
                  ],
                ),
                if (remaining > 0)
                  pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    children: [
                      pw.Text(
                        'Remaining:',
                        style: const pw.TextStyle(fontSize: 8),
                      ),
                      pw.Text(
                        remainingStr,
                        textDirection: _textDir(
                          remainingStr,
                          hasArabicFont: hasArabicFont,
                        ),
                        style: const pw.TextStyle(fontSize: 8),
                      ),
                    ],
                  ),
                if (_isValidCode128(invNo)) ...[
                  pw.SizedBox(height: 10),
                  pw.BarcodeWidget(
                    barcode: pw.Barcode.code128(),
                    data: invNo.trim(),
                    width: 140,
                    height: 36,
                    drawText: false,
                  ),
                ],
                pw.SizedBox(height: 6),
                pw.Text(
                  'Thank you for your business!',
                  style: const pw.TextStyle(fontSize: 8.5),
                ),
              ],
            );
          },
        ),
      );

      await Printing.layoutPdf(
        onLayout: (PdfPageFormat format) async => doc.save(),
        name: fileName,
      );
    } catch (e) {
      _showSnack('تعذر تشغيل الطباعة: $e', isError: true);
    }
  }

  Future<void> _deleteInvoice(_JsonMap invoice) async {
    final invoiceNo = '${invoice['invoice_no'] ?? ''}';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('تأكيد حذف الفاتورة'),
          content: Text(
            'سيتم حذف الفاتورة ($invoiceNo) وإرجاع كميات الأصناف والأرقام التسلسلية إلى حالة «متاح» وعكس القيد المحاسبي. هل تريد المتابعة؟',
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
              child: const Text('حذف واسترجاع'),
            ),
          ],
        ),
      ),
    );

    if (confirmed != true) return;

    try {
      final db = await DbHelper.instance.database;
      await _ensureSalesTables(db);

      await db.transaction((txn) async {
        final itemCols = await _getTableColumns(txn, 'items');
        final serialCols = await _getTableColumns(txn, 'item_serials');
        String stockCol = '';
        if (itemCols.contains('qty')) {
          stockCol = 'qty';
        } else if (itemCols.contains('quantity')) {
          stockCol = 'quantity';
        } else if (itemCols.contains('stock')) {
          stockCol = 'stock';
        }

        final lines = await txn.query(
          'invoice_items',
          where: 'invoice_no = ?',
          whereArgs: [invoiceNo],
        );

        final saleTag = ' | بيع: $invoiceNo';
        for (final l in lines) {
          final soldQty = _toDouble(l['qty']);
          if (stockCol.isNotEmpty && soldQty > 0) {
            await _adjustItemStock(
              txn: txn,
              itemCols: itemCols,
              stockCol: stockCol,
              rawItemId: l['item_id'],
              barcode: '${l['barcode'] ?? ''}'.trim(),
              itemName: '${l['item_name'] ?? ''}'.trim(),
              delta: soldQty,
            );
          }

          if (serialCols.isNotEmpty) {
            final lineSerials = _parseSerialList(l['serial_no']);
            for (final sn in lineSerials) {
              final foundSn = await txn.query(
                'item_serials',
                columns: ['id', 'note'],
                where: 'LOWER(serial_no) = LOWER(?)',
                whereArgs: [sn],
                limit: 1,
              );
              if (foundSn.isNotEmpty) {
                final oldNote = '${foundSn.first['note'] ?? ''}';
                final cleanedNote = oldNote
                    .replaceAll(saleTag, '')
                    .replaceAll('بيع: $invoiceNo', '')
                    .trim();
                await txn.update(
                  'item_serials',
                  {'status': 'متاح', 'note': cleanedNote},
                  where: 'id = ?',
                  whereArgs: [foundSn.first['id']],
                );
              }
            }
          }
        }

        // عكس قيود اليومية وأرصدة الحسابات إن كانت مسجلة لهذه الفاتورة
        final jeCols = await _getTableColumns(txn, 'journal_entries');
        final accCols = await _getTableColumns(txn, 'accounts');
        if (jeCols.isNotEmpty && accCols.isNotEmpty) {
          final jeRows = await txn.query(
            'journal_entries',
            where: 'ref_no = ?',
            whereArgs: [invoiceNo],
          );
          for (final je in jeRows) {
            final accCode = '${je['account_code'] ?? ''}'.trim();
            final debit = _toDouble(je['debit']);
            final credit = _toDouble(je['credit']);
            if (accCode == '4101' && credit > 0) {
              await txn.rawUpdate(
                'UPDATE accounts SET balance = balance - ? WHERE code = ?',
                [credit, accCode],
              );
            } else if (debit > 0) {
              await txn.rawUpdate(
                'UPDATE accounts SET balance = balance - ? WHERE code = ?',
                [debit, accCode],
              );
            }
          }
          await txn.delete(
            'journal_entries',
            where: 'ref_no = ?',
            whereArgs: [invoiceNo],
          );
        }

        await txn.delete(
          'invoice_items',
          where: 'invoice_no = ?',
          whereArgs: [invoiceNo],
        );

        final invId = invoice['id'];
        if (invId != null) {
          await txn.delete('invoices', where: 'id = ?', whereArgs: [invId]);
        } else {
          await txn.delete(
            'invoices',
            where: 'invoice_no = ?',
            whereArgs: [invoiceNo],
          );
        }
      });

      await _loadAll();
      _showSnack('تم حذف الفاتورة واسترجاع الكميات والأرقام التسلسلية للمخزن');
    } catch (e) {
      _showSnack('تعذر حذف الفاتورة: $e', isError: true);
    }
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

    return ValueListenableBuilder<String>(
      valueListenable: CurrencyService.instance.codeNotifier,
      builder: (context, activeCurrency, _) {
        return LayoutBuilder(
          builder: (context, constraints) {
            final isWide = constraints.maxWidth >= 900;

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
                  childAspectRatio: isWide ? 2.3 : 1.8,
                  children: [
                    _statCard(
                      'إجمالي المبيعات',
                      CurrencyService.instance.format(
                        _totalSalesSum,
                        currencyCode: activeCurrency,
                      ),
                      Icons.payments_rounded,
                      AppTheme.primaryTeal,
                      isDark,
                    ),
                    _statCard(
                      'عدد الفواتير',
                      '${_invoices.length}',
                      Icons.receipt_long_rounded,
                      AppTheme.brightTeal,
                      isDark,
                    ),
                    _statCard(
                      'فواتير مدفوعة',
                      '$_paidInvoicesCount',
                      Icons.check_circle_outline_rounded,
                      AppTheme.successGreen,
                      isDark,
                    ),
                    _statCard(
                      'آجلة / جزئية',
                      '$_creditInvoicesCount',
                      Icons.pending_actions_rounded,
                      _creditInvoicesCount > 0
                          ? AppTheme.accentGold
                          : AppTheme.primaryTeal,
                      isDark,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                _buildTabSwitch(isDark, borderColor, mutedColor),
                const SizedBox(height: 12),
                if (_activeTab == 0)
                  _buildPosSection(
                    isDark,
                    isWide,
                    titleColor,
                    mutedColor,
                    borderColor,
                    activeCurrency,
                  )
                else
                  _buildHistorySection(
                    isDark,
                    isWide,
                    titleColor,
                    mutedColor,
                    borderColor,
                    activeCurrency,
                  ),
              ],
            );
          },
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
        spacing: 12,
        runSpacing: 10,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'المبيعات ونقطة البيع (POS)',
                style: TextStyle(
                  fontSize: isWide ? 18 : 15.5,
                  fontWeight: FontWeight.w800,
                  color: titleColor,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                'دعم الباركود والسيريال (S/N / IMEI) • الخصم • القيود التلقائية • طباعة 80mm',
                style: TextStyle(fontSize: 11.5, color: mutedColor),
              ),
            ],
          ),
          OutlinedButton.icon(
            onPressed: _loadAll,
            icon: const Icon(Icons.refresh_rounded, size: 17),
            label: const Text('تحديث البيانات'),
          ),
        ],
      ),
    );
  }

  Widget _buildTabSwitch(bool isDark, Color borderColor, Color mutedColor) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: isDark ? AppTheme.darkSurface : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: borderColor),
      ),
      child: Row(
        children: [
          Expanded(
            child: _tabPill(
              index: 0,
              label: 'نقطة البيع (${_cart.length})',
              icon: Icons.point_of_sale_rounded,
              mutedColor: mutedColor,
            ),
          ),
          Expanded(
            child: _tabPill(
              index: 1,
              label: 'سجل الفواتير (${_invoices.length})',
              icon: Icons.history_rounded,
              mutedColor: mutedColor,
            ),
          ),
        ],
      ),
    );
  }

  Widget _tabPill({
    required int index,
    required String label,
    required IconData icon,
    required Color mutedColor,
  }) {
    final active = _activeTab == index;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () => setState(() => _activeTab = index),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
        decoration: BoxDecoration(
          gradient: active ? AppTheme.tealGradient : null,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 17,
              color: active ? AppTheme.lightGold : mutedColor,
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.bold,
                  color: active ? Colors.white : mutedColor,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPosSection(
    bool isDark,
    bool isWide,
    Color titleColor,
    Color mutedColor,
    Color borderColor,
    String activeCurrency,
  ) {
    final catalog = _buildCatalogCard(
      isDark,
      isWide,
      titleColor,
      mutedColor,
      borderColor,
      activeCurrency,
    );
    final cartPanel = _buildCartCard(
      isDark,
      isWide,
      titleColor,
      mutedColor,
      borderColor,
      activeCurrency,
    );

    if (isWide) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(flex: 3, child: catalog),
          const SizedBox(width: 14),
          Expanded(flex: 2, child: cartPanel),
        ],
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        catalog,
        const SizedBox(height: 12),
        cartPanel,
      ],
    );
  }

  Widget _buildCatalogCard(
    bool isDark,
    bool isWide,
    Color titleColor,
    Color mutedColor,
    Color borderColor,
    String activeCurrency,
  ) {
    final list = _filteredItems;
    final tileBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(isWide ? 16 : 12),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _searchCtrl,
            onChanged: (v) => setState(() => _itemQuery = v),
            onSubmitted: _onSearchSubmitted,
            decoration: InputDecoration(
              hintText:
                  'ابحث باسم الصنف أو امسح الباركود / الرقم التسلسلي ثم Enter...',
              prefixIcon: const Icon(Icons.qr_code_scanner_rounded),
              suffixIcon: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'تصوير / مسح الباركود أو السيريال',
                    onPressed: () async {
                      final code = await BarcodeScannerSheet.scan(context);
                      if (code != null && code.trim().isNotEmpty) {
                        _searchCtrl.text = code.trim();
                        _onSearchSubmitted(code.trim());
                      }
                    },
                    icon: const Icon(Icons.camera_alt_rounded),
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
          const SizedBox(height: 12),
          if (list.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 34),
              child: Center(
                child: Text(
                  _items.isEmpty
                      ? 'لا توجد أصناف في المخزن حالياً'
                      : 'لا توجد أصناف مطابقة للبحث',
                  style: TextStyle(color: mutedColor, fontSize: 13),
                ),
              ),
            )
          else
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: list.length,
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: isWide ? 3 : 2,
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                mainAxisExtent: 126,
              ),
              itemBuilder: (ctx, idx) {
                final it = list[idx];
                final name = _itemName(it);
                final code = _itemCode(it);
                final price = _itemPrice(it);
                final qty = _itemQty(it);
                final availSerialCount = _availableSerialCountForItem(it);
                final outOfStock = qty <= 0;
                final lowStock = qty > 0 && qty <= 15;
                final stockColor = outOfStock
                    ? AppTheme.dangerRed
                    : (lowStock ? AppTheme.accentGold : AppTheme.successGreen);

                return InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: outOfStock ? null : () => _addItemToCart(it),
                  child: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: tileBg,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: outOfStock
                            ? _tint(AppTheme.dangerRed, 0.35)
                            : borderColor,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 12.5,
                                color: outOfStock ? mutedColor : titleColor,
                              ),
                            ),
                            if (code.isNotEmpty || availSerialCount > 0)
                              Text(
                                '${code.isNotEmpty ? code : ''}${code.isNotEmpty && availSerialCount > 0 ? ' • ' : ''}${availSerialCount > 0 ? '$availSerialCount S/N' : ''}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 10,
                                  color: availSerialCount > 0
                                      ? AppTheme.brightTeal
                                      : mutedColor,
                                  fontWeight: availSerialCount > 0
                                      ? FontWeight.w600
                                      : FontWeight.normal,
                                ),
                              ),
                          ],
                        ),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Flexible(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerRight,
                                child: Text(
                                  CurrencyService.instance.format(
                                    price,
                                    currencyCode: activeCurrency,
                                  ),
                                  style: TextStyle(
                                    fontWeight: FontWeight.w900,
                                    fontSize: 13.5,
                                    color: isDark
                                        ? AppTheme.lightGold
                                        : AppTheme.primaryTeal,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: _tint(stockColor, 0.15),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                outOfStock ? 'نفد' : '${_toInt(qty)} متاح',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                  color: stockColor,
                                ),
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
        ],
      ),
    );
  }

  Widget _buildCartCard(
    bool isDark,
    bool isWide,
    Color titleColor,
    Color mutedColor,
    Color borderColor,
    String activeCurrency,
  ) {
    final rowBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final curSymbol = CurrencyService.symbolFor(activeCurrency);

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(isWide ? 16 : 12),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'سلة الفاتورة (${_cart.length})',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: titleColor,
                ),
              ),
              if (_cart.isNotEmpty)
                TextButton.icon(
                  onPressed: _clearCart,
                  icon: const Icon(
                    Icons.delete_sweep_outlined,
                    size: 17,
                    color: AppTheme.dangerRed,
                  ),
                  label: const Text(
                    'إفراغ',
                    style: TextStyle(color: AppTheme.dangerRed, fontSize: 12),
                  ),
                ),
            ],
          ),
          const Divider(height: 14),
          if (_cart.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Center(
                child: Text(
                  'اضغط على أي صنف أو امسح باركود/سيريال لإضافته',
                  style: TextStyle(color: mutedColor, fontSize: 12.5),
                ),
              ),
            )
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: _cart.length,
              separatorBuilder: (ctx, idx) => const SizedBox(height: 8),
              itemBuilder: (ctx, idx) {
                final line = _cart[idx];
                final qty = _toDouble(line['qty']);
                final price = _toDouble(line['price']);
                final lineTotal = qty * price;
                final selectedSerials = _parseSerialList(line['serials']);
                final availSerialCount =
                    _availableSerialsForCartLine(idx).length;
                final hasSerialsHint =
                    selectedSerials.isNotEmpty || availSerialCount > 0;

                return Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: rowBg,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: borderColor),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${line['item_name']}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 12.5,
                                color: titleColor,
                              ),
                            ),
                          ),
                          InkWell(
                            onTap: () => _editCartLinePrice(idx),
                            child: Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 4),
                              child: Text(
                                CurrencyService.instance.format(
                                  price,
                                  currencyCode: activeCurrency,
                                ),
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: isDark
                                      ? AppTheme.lightGold
                                      : AppTheme.primaryTeal,
                                  decoration: TextDecoration.underline,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (selectedSerials.isNotEmpty) ...[
                        const SizedBox(height: 5),
                        Wrap(
                          spacing: 4,
                          runSpacing: 4,
                          children: selectedSerials.map((sn) {
                            return Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: _tint(AppTheme.brightTeal, 0.16),
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(
                                  color: _tint(AppTheme.brightTeal, 0.45),
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Directionality(
                                    textDirection: TextDirection.ltr,
                                    child: Text(
                                      sn,
                                      style: const TextStyle(
                                        fontSize: 9.8,
                                        fontWeight: FontWeight.bold,
                                        color: AppTheme.brightTeal,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 3),
                                  InkWell(
                                    onTap: () =>
                                        _removeSerialFromCartLine(idx, sn),
                                    child: const Icon(
                                      Icons.close_rounded,
                                      size: 12,
                                      color: AppTheme.dangerRed,
                                    ),
                                  ),
                                ],
                              ),
                            );
                          }).toList(),
                        ),
                      ],
                      const SizedBox(height: 6),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            children: [
                              _qtyIconBtn(
                                Icons.remove_rounded,
                                () => _changeCartQty(idx, -1),
                              ),
                              Padding(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 8),
                                child: Text(
                                  qty == qty.roundToDouble()
                                      ? '${qty.toInt()}'
                                      : qty.toStringAsFixed(2),
                                  style: TextStyle(
                                    fontWeight: FontWeight.w800,
                                    color: titleColor,
                                  ),
                                ),
                              ),
                              _qtyIconBtn(
                                Icons.add_rounded,
                                () => _changeCartQty(idx, 1),
                              ),
                              const SizedBox(width: 6),
                              InkWell(
                                borderRadius: BorderRadius.circular(8),
                                onTap: () => _openSerialPicker(idx),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: hasSerialsHint
                                        ? _tint(AppTheme.brightTeal, 0.16)
                                        : _tint(mutedColor, 0.12),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: hasSerialsHint
                                          ? _tint(AppTheme.brightTeal, 0.45)
                                          : borderColor,
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.confirmation_number_outlined,
                                        size: 13,
                                        color: hasSerialsHint
                                            ? AppTheme.brightTeal
                                            : mutedColor,
                                      ),
                                      const SizedBox(width: 3),
                                      Text(
                                        selectedSerials.isNotEmpty
                                            ? 'S/N (${selectedSerials.length})'
                                            : (availSerialCount > 0
                                                ? 'S/N ($availSerialCount)'
                                                : 'S/N'),
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.bold,
                                          color: hasSerialsHint
                                              ? AppTheme.brightTeal
                                              : mutedColor,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(
                                CurrencyService.instance.format(
                                  lineTotal,
                                  currencyCode: activeCurrency,
                                ),
                                style: TextStyle(
                                  fontWeight: FontWeight.w900,
                                  fontSize: 13,
                                  color: titleColor,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              },
            ),
          const Divider(height: 20),
          TextField(
            controller: _customerCtrl,
            decoration: const InputDecoration(
              labelText: 'اسم العميل',
              prefixIcon: Icon(Icons.person_outline_rounded),
              isDense: true,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            'طريقة الدفع:',
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.bold,
              color: mutedColor,
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: _paymentMethods.map((method) {
              final selected = _paymentMethod == method;
              return ChoiceChip(
                label: Text(method, style: const TextStyle(fontSize: 11)),
                selected: selected,
                selectedColor: _tint(AppTheme.primaryTeal, 0.24),
                onSelected: (_) {
                  setState(() {
                    _paymentMethod = method;
                    _paidTouchedManually = false;
                    _syncPaidField();
                  });
                },
              );
            }).toList(),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _discountCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  onChanged: (_) => setState(_syncPaidField),
                  decoration: InputDecoration(
                    labelText: 'الخصم ($curSymbol)',
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _paidCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  onChanged: (_) => setState(() => _paidTouchedManually = true),
                  decoration: InputDecoration(
                    labelText: 'المدفوع ($curSymbol)',
                    isDense: true,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: rowBg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: borderColor),
            ),
            child: Column(
              children: [
                _summaryRow(
                  'الإجمالي قبل الخصم',
                  CurrencyService.instance.format(
                    _cartSubtotal,
                    currencyCode: activeCurrency,
                  ),
                  mutedColor,
                ),
                if (_discountValue > 0)
                  _summaryRow(
                    'الخصم',
                    CurrencyService.instance.format(
                      -_discountValue,
                      currencyCode: activeCurrency,
                    ),
                    AppTheme.accentGold,
                  ),
                const Divider(height: 12),
                _summaryRow(
                  'الصافي المطلوب',
                  CurrencyService.instance.format(
                    _netTotal,
                    currencyCode: activeCurrency,
                  ),
                  isDark ? AppTheme.lightGold : AppTheme.primaryTeal,
                  isBold: true,
                  fontSize: 16,
                ),
                if (_remainingValue > 0)
                  _summaryRow(
                    'المتبقي (آجل)',
                    CurrencyService.instance.format(
                      _remainingValue,
                      currencyCode: activeCurrency,
                    ),
                    AppTheme.dangerRed,
                    isBold: true,
                  ),
                if (_changeValue > 0)
                  _summaryRow(
                    'الباقي للعميل',
                    CurrencyService.instance.format(
                      _changeValue,
                      currencyCode: activeCurrency,
                    ),
                    AppTheme.successGreen,
                    isBold: true,
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryTeal,
                  foregroundColor: Colors.white,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                ),
                onPressed:
                    _saving ? null : () => _saveInvoice(printAfter: false),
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
                label: Text(
                  _saving ? 'جارٍ الحفظ...' : 'حفظ الفاتورة',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor:
                      isDark ? AppTheme.lightGold : AppTheme.primaryTeal,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                ),
                onPressed:
                    _saving ? null : () => _saveInvoice(printAfter: true),
                icon: const Icon(Icons.print_rounded, size: 18),
                label: const Text(
                  'حفظ وطباعة 80mm',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _qtyIconBtn(IconData icon, VoidCallback onTap) {
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Container(
        width: 28,
        height: 28,
        decoration: BoxDecoration(
          color: _tint(AppTheme.primaryTeal, 0.14),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Icon(icon, size: 17, color: AppTheme.primaryTeal),
      ),
    );
  }

  Widget _summaryRow(
    String label,
    String value,
    Color color, {
    bool isBold = false,
    double fontSize = 12.5,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: fontSize - 0.5,
                fontWeight: isBold ? FontWeight.bold : FontWeight.w500,
                color: color,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            value,
            style: TextStyle(
              fontSize: fontSize,
              fontWeight: isBold ? FontWeight.w900 : FontWeight.bold,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHistorySection(
    bool isDark,
    bool isWide,
    Color titleColor,
    Color mutedColor,
    Color borderColor,
    String activeCurrency,
  ) {
    final list = _filteredInvoices;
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
                width: isWide ? 340 : double.infinity,
                child: TextField(
                  controller: _invSearchCtrl,
                  onChanged: (v) => setState(() => _invoiceQuery = v),
                  decoration: InputDecoration(
                    hintText: 'بحث برقم الفاتورة أو العميل أو السيريال/IMEI...',
                    prefixIcon: const Icon(Icons.search_rounded),
                    isDense: true,
                    suffixIcon: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: 'تصوير رقم الفاتورة أو السيريال',
                          onPressed: () async {
                            final code = await BarcodeScannerSheet.scan(context);
                            if (code != null && code.trim().isNotEmpty) {
                              _invSearchCtrl.text = code.trim();
                              setState(() => _invoiceQuery = code.trim());
                            }
                          },
                          icon: const Icon(Icons.qr_code_scanner_rounded),
                        ),
                        if (_invoiceQuery.isNotEmpty)
                          IconButton(
                            onPressed: () {
                              _invSearchCtrl.clear();
                              setState(() => _invoiceQuery = '');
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
                children: _statusFilters.map((st) {
                  final active = _statusFilter == st;
                  return ChoiceChip(
                    label: Text(st, style: const TextStyle(fontSize: 11.5)),
                    selected: active,
                    selectedColor: _tint(AppTheme.primaryTeal, 0.24),
                    onSelected: (_) => setState(() => _statusFilter = st),
                  );
                }).toList(),
              ),
            ],
          ),
          const Divider(height: 20),
          if (list.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 30),
              child: Center(
                child: Text(
                  'لا توجد فواتير مبيعات مطابقة للعرض',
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
                final inv = list[idx];
                final invNo = '${inv['invoice_no'] ?? '-'}';
                final serialsStr = _invoiceSerialsMap[invNo] ?? '';
                final total = _toDouble(inv['total']);
                final st = '${inv['status'] ?? 'مدفوعة'}';
                final stColor = st == 'مدفوعة'
                    ? AppTheme.successGreen
                    : (st == 'جزئية'
                        ? AppTheme.accentGold
                        : AppTheme.dangerRed);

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
                        backgroundColor: _tint(stColor, 0.15),
                        child: Icon(
                          Icons.receipt_long_rounded,
                          color: stColor,
                          size: 18,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${inv['party_name'] ?? 'عميل نقدي'}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 13,
                                color: titleColor,
                              ),
                            ),
                            Text(
                              '$invNo • ${inv['date'] ?? '-'} • ${inv['payment_method'] ?? 'نقداً'}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style:
                                  TextStyle(fontSize: 10.5, color: mutedColor),
                            ),
                            if (serialsStr.isNotEmpty)
                              Text(
                                'S/N: $serialsStr',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 10,
                                  color: AppTheme.brightTeal,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                          ],
                        ),
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            CurrencyService.instance.format(
                              total,
                              currencyCode: activeCurrency,
                            ),
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 13.5,
                              color: titleColor,
                            ),
                          ),
                          Text(
                            st,
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.bold,
                              color: stColor,
                            ),
                          ),
                        ],
                      ),
                      IconButton(
                        tooltip: 'عرض التفاصيل والطباعة',
                        icon: Icon(
                          Icons.visibility_outlined,
                          size: 19,
                          color: isDark
                              ? AppTheme.lightGold
                              : AppTheme.primaryTeal,
                        ),
                        onPressed: () => _showInvoiceDetails(inv),
                      ),
                      IconButton(
                        tooltip: 'حذف واسترجاع للمخزن',
                        icon: const Icon(
                          Icons.delete_outline_rounded,
                          size: 19,
                          color: AppTheme.dangerRed,
                        ),
                        onPressed: () => _deleteInvoice(inv),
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

class _SerialPickerDialog extends StatefulWidget {
  final String itemName;
  final int currentQty;
  final int maxQty;
  final List<String> availableSerials;
  final List<String> initialSelected;
  final Map<String, String> allSerialStatusMap;
  final Set<String> usedInOtherLines;

  const _SerialPickerDialog({
    required this.itemName,
    required this.currentQty,
    required this.maxQty,
    required this.availableSerials,
    required this.initialSelected,
    required this.allSerialStatusMap,
    required this.usedInOtherLines,
  });

  @override
  State<_SerialPickerDialog> createState() => _SerialPickerDialogState();
}

class _SerialPickerDialogState extends State<_SerialPickerDialog> {
  final _inputCtrl = TextEditingController();
  late final List<String> _selected;
  late final List<String> _options;
  String _query = '';
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _selected = List<String>.from(widget.initialSelected);
    _options = List<String>.from(widget.availableSerials);
    for (final sn in _selected) {
      if (!_options.contains(sn)) {
        _options.insert(0, sn);
      }
    }
  }

  @override
  void dispose() {
    _inputCtrl.dispose();
    super.dispose();
  }

  void _toggleSerial(String sn, bool checked) {
    setState(() {
      _errorText = null;
      if (checked) {
        if (_selected.any((e) => e.toLowerCase() == sn.toLowerCase())) return;
        if (_selected.length >= widget.maxQty) {
          _errorText = 'الحد الأقصى للرصيد المتاح (${widget.maxQty})';
          return;
        }
        _selected.add(sn);
      } else {
        _selected.removeWhere((e) => e.toLowerCase() == sn.toLowerCase());
      }
    });
  }

  void _submitManualOrFilter(String raw) {
    final sn = raw.trim();
    if (sn.isEmpty) return;

    final matchIdx =
        _options.indexWhere((e) => e.toLowerCase() == sn.toLowerCase());
    if (matchIdx >= 0) {
      _toggleSerial(_options[matchIdx], true);
      _inputCtrl.clear();
      setState(() => _query = '');
      return;
    }

    if (!_asciiSerialRegex.hasMatch(sn) || sn.contains(',')) {
      setState(
        () => _errorText =
            'الرقم التسلسلي يقبل أرقاماً وحروفاً إنجليزية فقط (بدون مسافات أو فواصل).',
      );
      return;
    }

    final lower = sn.toLowerCase();
    if (widget.usedInOtherLines.contains(lower)) {
      setState(() => _errorText = 'الرقم التسلسلي مستخدم في سطر آخر بالسلة');
      return;
    }

    final knownStatus = widget.allSerialStatusMap[lower];
    if (knownStatus != null && knownStatus != 'متاح') {
      setState(
        () => _errorText =
            'لا يمكن اختيار الرقم التسلسلي ($sn) — حالته: $knownStatus',
      );
      return;
    }

    if (_selected.length >= widget.maxQty) {
      setState(
        () => _errorText = 'الحد الأقصى للرصيد المتاح (${widget.maxQty})',
      );
      return;
    }

    setState(() {
      _errorText = null;
      _options.insert(0, sn);
      _selected.add(sn);
      _inputCtrl.clear();
      _query = '';
    });
  }

  @override
  Widget build(BuildContext context) {
    final q = _query.trim().toLowerCase();
    final filteredOptions = q.isEmpty
        ? _options
        : _options.where((e) => e.toLowerCase().contains(q)).toList();

    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: Text('الأرقام التسلسلية: ${widget.itemName}'),
        content: SizedBox(
          width: 410,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'المحدد: ${_selected.length}  •  الكمية في السلة: ${widget.currentQty}  •  المتاح بالمخزن: ${widget.maxQty}',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _inputCtrl,
                        textDirection: TextDirection.ltr,
                        onChanged: (v) => setState(() => _query = v),
                        onSubmitted: _submitManualOrFilter,
                        decoration: InputDecoration(
                          hintText: 'بحث أو مسح / إدخال S/N أو IMEI...',
                          prefixIcon: const Icon(Icons.qr_code_scanner_rounded),
                          isDense: true,
                          suffixIcon: IconButton(
                            tooltip: 'تصوير S/N أو IMEI بالكاميرا',
                            onPressed: () async {
                              final code =
                                  await BarcodeScannerSheet.scan(context);
                              if (code != null && code.trim().isNotEmpty) {
                                _submitManualOrFilter(code.trim());
                              }
                            },
                            icon: const Icon(Icons.camera_alt_rounded),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.primaryTeal,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 12,
                        ),
                      ),
                      onPressed: () => _submitManualOrFilter(_inputCtrl.text),
                      child: const Text('إضافة'),
                    ),
                  ],
                ),
                if (_errorText != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    _errorText!,
                    style: const TextStyle(
                      color: AppTheme.dangerRed,
                      fontSize: 11.5,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                if (filteredOptions.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 18),
                    child: Center(
                      child: Text(
                        'لا توجد أرقام تسلسلية متاحة مطابقة — يمكنك مسح أو كتابة رقم جديد أعلاه.',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 12),
                      ),
                    ),
                  )
                else
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 240),
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: filteredOptions.length,
                      itemBuilder: (ctx, i) {
                        final sn = filteredOptions[i];
                        final checked = _selected
                            .any((e) => e.toLowerCase() == sn.toLowerCase());
                        return CheckboxListTile(
                          value: checked,
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          controlAffinity: ListTileControlAffinity.leading,
                          title: Directionality(
                            textDirection: TextDirection.ltr,
                            child: Text(
                              sn,
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          onChanged: (val) => _toggleSerial(sn, val ?? false),
                        );
                      },
                    ),
                  ),
                const SizedBox(height: 4),
                const Text(
                  'ملاحظة: اختيار أرقام أكثر من كمية السلة يرفع الكمية تلقائياً (ضمن الرصيد المتاح).',
                  style: TextStyle(fontSize: 10.5),
                ),
              ],
            ),
          ),
        ),
        actions: [
          if (_selected.isNotEmpty)
            TextButton(
              onPressed: () => setState(_selected.clear),
              child: const Text(
                'إلغاء الكل',
                style: TextStyle(color: AppTheme.dangerRed),
              ),
            ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('إلغاء'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryTeal,
              foregroundColor: Colors.white,
            ),
            onPressed: () =>
                Navigator.of(context).pop(List<String>.from(_selected)),
            child: const Text('تأكيد'),
          ),
        ],
      ),
    );
  }
}

class _EditPriceDialog extends StatefulWidget {
  final String itemName;
  final double currentPrice;
  final String currencySymbol;

  const _EditPriceDialog({
    required this.itemName,
    required this.currentPrice,
    required this.currencySymbol,
  });

  @override
  State<_EditPriceDialog> createState() => _EditPriceDialogState();
}

class _EditPriceDialogState extends State<_EditPriceDialog> {
  late final TextEditingController _priceCtrl;

  @override
  void initState() {
    super.initState();
    _priceCtrl = TextEditingController(
      text: widget.currentPrice.toStringAsFixed(2),
    );
  }

  @override
  void dispose() {
    _priceCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: Text('تعديل سعر: ${widget.itemName}'),
        content: TextField(
          controller: _priceCtrl,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(
            labelText: 'سعر الوحدة الجديد (${widget.currencySymbol})',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('إلغاء'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryTeal,
              foregroundColor: Colors.white,
            ),
            onPressed: () {
              final parsed = double.tryParse(_priceCtrl.text.trim());
              if (parsed == null || parsed < 0) return;
              Navigator.of(context).pop(parsed);
            },
            child: const Text('تطبيق'),
          ),
        ],
      ),
    );
  }
}
// END_OF_SALES_SCREEN
