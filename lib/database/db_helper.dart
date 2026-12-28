import 'dart:io';
import 'dart:math';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

typedef _JsonMap = Map<String, dynamic>;
typedef _JsonList = List<_JsonMap>;
typedef _SqlRow = Map<String, Object?>;

final Random _sharedRng = Random();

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

Object _numOrInt(double value) {
  if (value.isFinite && value == value.roundToDouble()) {
    return value.toInt();
  }
  return value;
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

String _generateEan13Candidate() {
  final buf = StringBuffer('200'); // بادئة داخلية قياسية للمتاجر
  for (int i = 0; i < 9; i++) {
    buf.write(_sharedRng.nextInt(10));
  }
  final first12 = buf.toString();
  return '$first12${_ean13CheckDigit(first12)}';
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

_JsonList _toJsonList(List<_SqlRow> rows) {
  return rows.map((r) => _JsonMap.from(r)).toList();
}

class DbHelper {
  DbHelper._();
  static final DbHelper instance = DbHelper._();
  static Database? _db;

  static const String _dbName = 'onyx_nebras_erp.db';
  static const int _dbVersion = 3;

  Future<Database> get database async {
    if (_db != null) return _db!;
    _db = await _initDb();
    return _db!;
  }

  Future<String> getDatabaseFilePath() async {
    final dbPath = await getDatabasesPath();
    return p.join(dbPath, _dbName);
  }

  Future<String> getBackupDirectoryPath() async {
    final dbPath = await getDatabasesPath();
    final backupDir = Directory(p.join(dbPath, 'backups'));
    if (!await backupDir.exists()) {
      await backupDir.create(recursive: true);
    }
    return backupDir.path;
  }

  Future<Database> _initDb() async {
    final fullPath = await getDatabaseFilePath();
    return await openDatabase(
      fullPath,
      version: _dbVersion,
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
      onOpen: _onOpen,
    );
  }

  Future<void> _onCreate(Database db, int version) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS accounts (
        code TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        type TEXT NOT NULL,
        balance REAL NOT NULL DEFAULT 0
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS items (
        barcode TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        qty INTEGER NOT NULL DEFAULT 0,
        price REAL NOT NULL DEFAULT 0,
        expiry_date TEXT,
        serial_number TEXT DEFAULT '',
        category TEXT DEFAULT 'عام',
        unit TEXT DEFAULT 'حبة',
        cost_price REAL NOT NULL DEFAULT 0,
        min_qty REAL NOT NULL DEFAULT 15,
        warehouse TEXT DEFAULT 'المستودع الرئيسي'
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS invoices (
        invoice_no TEXT PRIMARY KEY,
        kind TEXT NOT NULL,
        party_name TEXT NOT NULL,
        date TEXT NOT NULL,
        subtotal REAL NOT NULL DEFAULT 0,
        discount REAL NOT NULL DEFAULT 0,
        total REAL NOT NULL DEFAULT 0,
        currency TEXT NOT NULL DEFAULT 'USD',
        payment_method TEXT NOT NULL DEFAULT 'نقدي',
        status TEXT NOT NULL
      )
    ''');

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

    await db.execute('''
      CREATE TABLE IF NOT EXISTS vouchers (
        voucher_no TEXT PRIMARY KEY,
        type TEXT NOT NULL,
        party_name TEXT NOT NULL,
        amount REAL NOT NULL DEFAULT 0,
        currency TEXT NOT NULL DEFAULT 'USD',
        date TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS journal_entries (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        entry_no TEXT NOT NULL,
        date TEXT NOT NULL,
        ref_no TEXT NOT NULL,
        account_code TEXT NOT NULL,
        debit REAL NOT NULL DEFAULT 0,
        credit REAL NOT NULL DEFAULT 0,
        note TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS currencies (
        code TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        rate REAL NOT NULL DEFAULT 1,
        is_base INTEGER NOT NULL DEFAULT 0
      )
    ''');

    await _createV2Tables(db);
    await _ensureV3Schema(db);
    await _seedDefaults(db);
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      await _createV2Tables(db);
      await _seedUsersAndSettings(db);
    }
    if (oldVersion < 3) {
      await _ensureV3Schema(db);
    }
  }

  Future<void> _onOpen(Database db) async {
    await _ensureV3Schema(db);
  }

  Future<void> _createV2Tables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS app_settings (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS users (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        username TEXT UNIQUE NOT NULL,
        password TEXT NOT NULL,
        role TEXT NOT NULL,
        active INTEGER NOT NULL DEFAULT 1,
        last_login TEXT,
        p_sales INTEGER NOT NULL DEFAULT 1,
        p_purchases INTEGER NOT NULL DEFAULT 0,
        p_inventory INTEGER NOT NULL DEFAULT 0,
        p_reports INTEGER NOT NULL DEFAULT 0,
        p_settings INTEGER NOT NULL DEFAULT 0
      )
    ''');
  }

  Future<Set<String>> _getTableColumns(
    DatabaseExecutor db,
    String tableName,
  ) async {
    final Set<String> cols = {};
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

  Future<void> _addColumnIfMissing(
    DatabaseExecutor db,
    Set<String> cols,
    String tableName,
    String columnName,
    String definition,
  ) async {
    if (cols.contains(columnName)) return;
    try {
      await db.execute(
        'ALTER TABLE $tableName ADD COLUMN $columnName $definition',
      );
      cols.add(columnName);
    } catch (_) {
      // تجاهل إن كان العمود قد أُضيف بالفعل
    }
  }

  Future<void> _ensureV3Schema(DatabaseExecutor db) async {
    final itemCols = await _getTableColumns(db, 'items');
    if (itemCols.isNotEmpty) {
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

    final invoiceItemCols = await _getTableColumns(db, 'invoice_items');
    if (invoiceItemCols.isNotEmpty) {
      await _addColumnIfMissing(
        db,
        invoiceItemCols,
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
    final whCount = countRes.isEmpty ? 0 : _toInt(countRes.first['c']);
    if (whCount == 0) {
      await db.insert(
        'warehouses',
        {
          'name': 'المستودع الرئيسي',
          'location': 'الفرع الرئيسي',
          'manager': 'أمين المخزن',
          'phone': '',
          'notes': 'المستودع الافتراضي للنظام',
          'created_at': _formatDateTimeNow(),
        },
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    }
  }

  Future<void> _seedDefaults(Database db) async {
    final accounts = <_SqlRow>[
      {'code': '1101', 'name': 'الصندوق الرئيسي', 'type': 'أصول', 'balance': 5000.0},
      {'code': '1102', 'name': 'البنك / التحويلات', 'type': 'أصول', 'balance': 12000.0},
      {'code': '1201', 'name': 'ذمم العملاء', 'type': 'أصول', 'balance': 0.0},
      {'code': '2101', 'name': 'ذمم الموردين', 'type': 'خصوم', 'balance': 0.0},
      {'code': '4101', 'name': 'إيرادات المبيعات', 'type': 'إيرادات', 'balance': 0.0},
      {'code': '5101', 'name': 'تكلفة المشتريات والمصروفات', 'type': 'مصروفات', 'balance': 0.0},
    ];
    for (final a in accounts) {
      await db.insert('accounts', a, conflictAlgorithm: ConflictAlgorithm.ignore);
    }

    final currencies = <_SqlRow>[
      {'code': 'USD', 'name': 'دولار أمريكي', 'rate': 1.0, 'is_base': 1},
      {'code': 'YER', 'name': 'ريال يمني', 'rate': 535.0, 'is_base': 0},
      {'code': 'SAR', 'name': 'ريال سعودي', 'rate': 3.75, 'is_base': 0},
    ];
    for (final c in currencies) {
      await db.insert('currencies', c, conflictAlgorithm: ConflictAlgorithm.ignore);
    }

    await _seedUsersAndSettings(db);
  }

  Future<void> _seedUsersAndSettings(Database db) async {
    const defaultSettings = <String, String>{
      'company_name': 'أونكس نبراس - Onyx Nebras ERP',
      'phone': '735114406',
      'address': 'صنعاء - اليمن',
      'tax_rate': '0',
      'sector': 'إلكترونيات وهواتف',
      'printer_size': '80mm حراري',
      'base_currency': 'USD',
      'auto_backup': '1',
      'offline_lock': '1',
    };
    for (final entry in defaultSettings.entries) {
      await db.insert(
        'app_settings',
        {'key': entry.key, 'value': entry.value},
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    }

    final defaultUsers = <_SqlRow>[
      {
        'name': 'المدير المالي',
        'username': 'admin',
        'password': '1234',
        'role': 'مدير نظام',
        'active': 1,
        'last_login': 'اليوم',
        'p_sales': 1,
        'p_purchases': 1,
        'p_inventory': 1,
        'p_reports': 1,
        'p_settings': 1,
      },
      {
        'name': 'خالد - موزع ومندوب',
        'username': 'khalid_agent',
        'password': '1234',
        'role': 'موزع / مندوب',
        'active': 1,
        'last_login': 'لم يسجل دخول بعد',
        'p_sales': 1,
        'p_purchases': 0,
        'p_inventory': 0,
        'p_reports': 1,
        'p_settings': 0,
      },
      {
        'name': 'أمين المخزن',
        'username': 'store_keeper',
        'password': '1234',
        'role': 'مخازن',
        'active': 1,
        'last_login': 'لم يسجل دخول بعد',
        'p_sales': 0,
        'p_purchases': 1,
        'p_inventory': 1,
        'p_reports': 1,
        'p_settings': 0,
      },
    ];
    for (final u in defaultUsers) {
      await db.insert('users', u, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
  }

  // ---- الإعدادات (app_settings) ----
  Future<_JsonMap> getAllSettings() async {
    final db = await database;
    final rows = await db.query('app_settings');
    final _JsonMap result = {};
    for (final r in rows) {
      result['${r['key'] ?? ''}'] = '${r['value'] ?? ''}';
    }
    return result;
  }

  Future<void> saveSettingsMap(Map values) async {
    final db = await database;
    final batch = db.batch();
    for (final entry in values.entries) {
      batch.insert(
        'app_settings',
        {'key': '${entry.key}', 'value': '${entry.value}'},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  // ---- المستخدمين والصلاحيات (users) ----
  Future<_JsonList> getUsers() async {
    final db = await database;
    final rows = await db.query('users', orderBy: 'id ASC');
    return _toJsonList(rows);
  }

  Future<_JsonMap?> authenticateUser(String username, String password) async {
    final db = await database;
    final rows = await db.query(
      'users',
      where: 'LOWER(username) = LOWER(?) AND password = ? AND active = 1',
      whereArgs: [username.trim(), password.trim()],
      limit: 1,
    );
    if (rows.isEmpty) return null;

    final now = DateTime.now();
    final loginStr =
        '${now.day}/${now.month}/${now.year} ${now.hour}:${now.minute.toString().padLeft(2, '0')}';
    await db.update(
      'users',
      {'last_login': loginStr},
      where: 'id = ?',
      whereArgs: [rows.first['id']],
    );

    final user = _JsonMap.from(rows.first);
    user['last_login'] = loginStr;
    return user;
  }

  Future<void> insertUser(Map data) async {
    final db = await database;
    await db.insert(
      'users',
      _SqlRow.from(data),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> updateUser(int id, Map data) async {
    final db = await database;
    await db.update(
      'users',
      _SqlRow.from(data),
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  // ---- الحسابات ----
  Future<_JsonList> getAccounts() async {
    final db = await database;
    final rows = await db.query('accounts', orderBy: 'code ASC');
    return _toJsonList(rows);
  }

  Future<void> insertAccount(Map data) async {
    final db = await database;
    await db.insert(
      'accounts',
      _SqlRow.from(data),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<_JsonList> getAccountStatement(String accountCode) async {
    final db = await database;
    final rows = await db.query(
      'journal_entries',
      where: 'account_code = ?',
      whereArgs: [accountCode],
      orderBy: 'id ASC',
    );
    return _toJsonList(rows);
  }

  // ---- الأصناف والمخازن ----
  Future<_JsonList> getItems() async {
    final db = await database;
    final rows = await db.query('items', orderBy: 'name ASC');
    return _toJsonList(rows);
  }

  Future<void> insertItem(Map data) async {
    final db = await database;
    final cols = await _getTableColumns(db, 'items');
    final _SqlRow row = {};

    if (cols.isEmpty) {
      for (final entry in data.entries) {
        row['${entry.key}'] = entry.value;
      }
    } else {
      for (final entry in data.entries) {
        final key = '${entry.key}'.trim();
        if (key == 'sale_price' &&
            !data.containsKey('price') &&
            cols.contains('price')) {
          row['price'] = _toDouble(entry.value);
        } else if (cols.contains(key)) {
          row[key] = entry.value;
        }
      }
    }

    final rawBarcode = '${row['barcode'] ?? ''}'.trim();
    row['barcode'] = rawBarcode.isEmpty
        ? await generateNextSequentialCode(prefix: 'ONX', executor: db)
        : rawBarcode;

    final rawName = '${row['name'] ?? ''}'.trim();
    row['name'] = rawName.isEmpty ? 'صنف' : rawName;
    if (row.containsKey('qty')) {
      row['qty'] = _numOrInt(_toDouble(row['qty']));
    }
    if (row.containsKey('price')) {
      row['price'] = _toDouble(row['price']);
    }

    await db.insert(
      'items',
      row,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );

    final serial = '${row['serial_number'] ?? ''}'.trim();
    if (serial.isNotEmpty) {
      final whRaw = '${row['warehouse'] ?? ''}'.trim();
      await _insertSerialsInternal(
        db,
        serials: [serial],
        itemBarcode: '${row['barcode']}',
        itemName: '${row['name']}',
        warehouseName: whRaw.isEmpty ? 'المستودع الرئيسي' : whRaw,
        note: 'الرقم التسلسلي الأساسي للصنف',
      );
    }
  }

  /// تحديث صنف مع تمرير أي تغيير في الباركود تلقائياً إلى الفواتير والأرقام التسلسلية
  Future<void> updateItemWithCascade({
    required String oldBarcode,
    required Map data,
    DatabaseExecutor? executor,
  }) async {
    Future<void> runUpdate(DatabaseExecutor txn) async {
      final cols = await _getTableColumns(txn, 'items');
      final _SqlRow row = {};

      for (final entry in data.entries) {
        final key = '${entry.key}'.trim();
        if (key == 'sale_price' &&
            !data.containsKey('price') &&
            cols.contains('price')) {
          row['price'] = _toDouble(entry.value);
        } else if (cols.contains(key)) {
          row[key] = entry.value;
        }
      }

      if (cols.contains('qty') && row.containsKey('qty')) {
        row['qty'] = _numOrInt(_toDouble(row['qty']));
      }
      if (cols.contains('price') && row.containsKey('price')) {
        row['price'] = _toDouble(row['price']);
      }

      final requestedBarcode = row.containsKey('barcode')
          ? '${row['barcode'] ?? ''}'.trim()
          : oldBarcode;
      final effectiveBarcode =
          requestedBarcode.isEmpty ? oldBarcode : requestedBarcode;
      if (cols.contains('barcode')) {
        row['barcode'] = effectiveBarcode;
      }

      await txn.update(
        'items',
        row,
        where: 'barcode = ?',
        whereArgs: [oldBarcode],
      );

      if (effectiveBarcode != oldBarcode) {
        await txn.update(
          'item_serials',
          {'item_barcode': effectiveBarcode},
          where: 'item_barcode = ?',
          whereArgs: [oldBarcode],
        );
        await txn.update(
          'invoice_items',
          {'barcode': effectiveBarcode},
          where: 'barcode = ?',
          whereArgs: [oldBarcode],
        );
      }

      if (row.containsKey('name')) {
        final newName = '${row['name'] ?? ''}'.trim();
        if (newName.isNotEmpty) {
          await txn.update(
            'item_serials',
            {'item_name': newName},
            where: 'item_barcode = ?',
            whereArgs: [effectiveBarcode],
          );
        }
      }
    }

    if (executor != null) {
      await runUpdate(executor);
      return;
    }
    final db = await database;
    await db.transaction((txn) => runUpdate(txn));
  }

  Future<_JsonList> getItemMovement(String barcode) async {
    final db = await database;
    final rows = await db.rawQuery('''
      SELECT ii.*, i.kind, i.party_name, i.date
      FROM invoice_items ii
      INNER JOIN invoices i ON i.invoice_no = ii.invoice_no
      WHERE ii.barcode = ?
      ORDER BY ii.id DESC
    ''', [barcode]);
    return _toJsonList(rows);
  }

  // ---- الأرقام التسلسلية (item_serials) ----
  Future<_JsonList> getItemSerials({String? itemBarcode, String? status}) async {
    final db = await database;
    final List<String> whereParts = [];
    final List<Object?> whereArgs = [];

    if (itemBarcode != null && itemBarcode.trim().isNotEmpty) {
      whereParts.add('LOWER(item_barcode) = LOWER(?)');
      whereArgs.add(itemBarcode.trim());
    }
    if (status != null && status.trim().isNotEmpty && status.trim() != 'الكل') {
      whereParts.add('status = ?');
      whereArgs.add(status.trim());
    }

    final rows = await db.query(
      'item_serials',
      where: whereParts.isEmpty ? null : whereParts.join(' AND '),
      whereArgs: whereParts.isEmpty ? null : whereArgs,
      orderBy: 'id DESC',
    );
    return _toJsonList(rows);
  }

  Future<int> _insertSerialsInternal(
    DatabaseExecutor db, {
    required List<String> serials,
    required String itemBarcode,
    required String itemName,
    String warehouseName = 'المستودع الرئيسي',
    String status = 'متاح',
    String note = '',
  }) async {
    int inserted = 0;
    final nowStr = _formatDateTimeNow();
    final safeWh =
        warehouseName.trim().isEmpty ? 'المستودع الرئيسي' : warehouseName.trim();

    for (final raw in serials) {
      final sn = raw.trim();
      if (sn.isEmpty) continue;
      final res = await db.insert(
        'item_serials',
        {
          'item_id': null,
          'item_barcode': itemBarcode.trim(),
          'item_name': itemName.trim().isEmpty ? 'صنف' : itemName.trim(),
          'serial_no': sn,
          'warehouse_name': safeWh,
          'status': status,
          'note': note.trim(),
          'created_at': nowStr,
        },
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
      if (res > 0) inserted++;
    }
    return inserted;
  }

  Future<int> insertItemSerials({
    required List<String> serials,
    required String itemBarcode,
    required String itemName,
    String warehouseName = 'المستودع الرئيسي',
    String status = 'متاح',
    String note = '',
    DatabaseExecutor? executor,
  }) async {
    final db = executor ?? await database;
    return _insertSerialsInternal(
      db,
      serials: serials,
      itemBarcode: itemBarcode,
      itemName: itemName,
      warehouseName: warehouseName,
      status: status,
      note: note,
    );
  }

  Future<void> updateItemSerialStatus(int id, String status) async {
    final db = await database;
    await db.update(
      'item_serials',
      {'status': status},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> deleteItemSerial(int id) async {
    final db = await database;
    await db.delete('item_serials', where: 'id = ?', whereArgs: [id]);
  }

  // ---- الفواتير ----
  Future<_JsonList> getInvoices(String kind) async {
    final db = await database;
    final rows = await db.query(
      'invoices',
      where: 'kind = ?',
      whereArgs: [kind],
      orderBy: 'rowid DESC',
    );
    return _toJsonList(rows);
  }

  Future<_JsonList> getInvoiceItems(String invoiceNo) async {
    final db = await database;
    final rows = await db.query(
      'invoice_items',
      where: 'invoice_no = ?',
      whereArgs: [invoiceNo],
    );
    return _toJsonList(rows);
  }

  Future<void> insertDetailedInvoice(Map invoice, List lines) async {
    final db = await database;
    final kind = '${invoice['kind'] ?? 'sale'}';
    final invoiceNo = '${invoice['invoice_no'] ?? ''}';
    final total = _toDouble(invoice['total']);
    final date = '${invoice['date'] ?? ''}';
    final payment = '${invoice['payment_method'] ?? 'نقدي'}';
    final party = '${invoice['party_name'] ?? 'عميل نقدي'}';

    await db.transaction((txn) async {
      await txn.insert(
        'invoices',
        _SqlRow.from(invoice),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

      for (final l in lines) {
        if (l is! Map) continue;
        final barcode = '${l['barcode'] ?? ''}';
        final itemName = '${l['item_name'] ?? ''}';
        final qty = _toInt(l['qty'] ?? 1);

        final singleSerial = '${l['serial_no'] ?? ''}'.trim();
        final rawSerials = l['serials'];
        final List<String> lineSerials = [];
        if (singleSerial.isNotEmpty) lineSerials.add(singleSerial);
        if (rawSerials is List) {
          for (final s in rawSerials) {
            final cleanSn = '$s'.trim();
            if (cleanSn.isNotEmpty && !lineSerials.contains(cleanSn)) {
              lineSerials.add(cleanSn);
            }
          }
        }

        await txn.insert('invoice_items', {
          'invoice_no': invoiceNo,
          'barcode': barcode,
          'item_name': itemName,
          'qty': qty,
          'price': _toDouble(l['price']),
          'discount': _toDouble(l['discount']),
          'line_total': _toDouble(l['line_total']),
          'serial_no': lineSerials.join(','),
        });

        if (kind == 'sale') {
          await txn.rawUpdate(
            'UPDATE items SET qty = qty - ? WHERE barcode = ?',
            [qty, barcode],
          );
          for (final sn in lineSerials) {
            await txn.rawUpdate(
              "UPDATE item_serials SET status = 'مباع' WHERE LOWER(serial_no) = LOWER(?)",
              [sn],
            );
          }
        } else {
          await txn.rawUpdate(
            'UPDATE items SET qty = qty + ? WHERE barcode = ?',
            [qty, barcode],
          );
          if (lineSerials.isNotEmpty) {
            await _insertSerialsInternal(
              txn,
              serials: lineSerials,
              itemBarcode: barcode,
              itemName: itemName,
              warehouseName: 'المستودع الرئيسي',
              status: 'متاح',
              note: 'فاتورة مشتريات $invoiceNo',
            );
          }
        }
      }

      final entryNo = 'JE-${DateTime.now().microsecondsSinceEpoch}';
      if (kind == 'sale') {
        final debitAcc = payment == 'آجل'
            ? '1201'
            : (payment == 'تحويل بنكي' ? '1102' : '1101');
        await txn.insert('journal_entries', {
          'entry_no': entryNo,
          'date': date,
          'ref_no': invoiceNo,
          'account_code': debitAcc,
          'debit': total,
          'credit': 0.0,
          'note': 'مبيعات ($payment) - $party',
        });
        await txn.insert('journal_entries', {
          'entry_no': entryNo,
          'date': date,
          'ref_no': invoiceNo,
          'account_code': '4101',
          'debit': 0.0,
          'credit': total,
          'note': 'إيراد فاتورة $invoiceNo',
        });
        await txn.rawUpdate(
          'UPDATE accounts SET balance = balance + ? WHERE code = ?',
          [total, debitAcc],
        );
        await txn.rawUpdate(
          'UPDATE accounts SET balance = balance + ? WHERE code = ?',
          [total, '4101'],
        );
      } else {
        final creditAcc = payment == 'آجل'
            ? '2101'
            : (payment == 'تحويل بنكي' ? '1102' : '1101');
        await txn.insert('journal_entries', {
          'entry_no': entryNo,
          'date': date,
          'ref_no': invoiceNo,
          'account_code': '5101',
          'debit': total,
          'credit': 0.0,
          'note': 'مشتريات ($payment) - $party',
        });
        await txn.insert('journal_entries', {
          'entry_no': entryNo,
          'date': date,
          'ref_no': invoiceNo,
          'account_code': creditAcc,
          'debit': 0.0,
          'credit': total,
          'note': 'سداد/استحقاق فاتورة $invoiceNo',
        });
        await txn.rawUpdate(
          'UPDATE accounts SET balance = balance + ? WHERE code = ?',
          [total, '5101'],
        );
        if (creditAcc == '2101') {
          await txn.rawUpdate(
            'UPDATE accounts SET balance = balance + ? WHERE code = ?',
            [total, creditAcc],
          );
        } else {
          await txn.rawUpdate(
            'UPDATE accounts SET balance = balance - ? WHERE code = ?',
            [total, creditAcc],
          );
        }
      }
    });
  }

  // ---- السندات ----
  Future<_JsonList> getVouchers() async {
    final db = await database;
    final rows = await db.query('vouchers', orderBy: 'rowid DESC');
    return _toJsonList(rows);
  }

  Future<void> insertVoucher(Map data) async {
    final db = await database;
    final amount = _toDouble(data['amount']);
    final isReceipt = data['type'] == 'سند قبض';
    await db.transaction((txn) async {
      await txn.insert(
        'vouchers',
        _SqlRow.from(data),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      if (isReceipt) {
        await txn.rawUpdate(
          'UPDATE accounts SET balance = balance + ? WHERE code = ?',
          [amount, '1101'],
        );
      } else {
        await txn.rawUpdate(
          'UPDATE accounts SET balance = balance - ? WHERE code = ?',
          [amount, '1101'],
        );
      }
    });
  }

  // ---- التقارير والعملات ----
  Future<_JsonList> getJournalEntries() async {
    final db = await database;
    final rows = await db.query('journal_entries', orderBy: 'id DESC');
    return _toJsonList(rows);
  }

  Future<_JsonList> getTrialBalance() async {
    final db = await database;
    final rows = await db.rawQuery('''
      SELECT a.code, a.name, a.type, a.balance,
             COALESCE(SUM(j.debit), 0) AS total_debit,
             COALESCE(SUM(j.credit), 0) AS total_credit
      FROM accounts a
      LEFT JOIN journal_entries j ON j.account_code = a.code
      GROUP BY a.code
      ORDER BY a.code ASC
    ''');
    return _toJsonList(rows);
  }

  Future<_JsonList> getCurrencies() async {
    final db = await database;
    final rows = await db.query('currencies', orderBy: 'is_base DESC, code ASC');
    return _toJsonList(rows);
  }

  Future<void> updateCurrencyRate(String code, double rate) async {
    final db = await database;
    await db.update(
      'currencies',
      {'rate': rate},
      where: 'code = ?',
      whereArgs: [code],
    );
  }

  Future<_JsonMap> getDailyClosingReport(String dateStr) async {
    final db = await database;
    final sales = await db.query(
      'invoices',
      where: 'kind = ? AND date = ?',
      whereArgs: ['sale', dateStr],
    );
    final vouchers = await db.query(
      'vouchers',
      where: 'date = ?',
      whereArgs: [dateStr],
    );

    double totalSales = 0;
    double cashSales = 0;
    double creditSales = 0;
    double bankSales = 0;
    for (final s in sales) {
      final t = _toDouble(s['total']);
      totalSales += t;
      final pm = '${s['payment_method'] ?? 'نقدي'}';
      if (pm == 'آجل') {
        creditSales += t;
      } else if (pm == 'تحويل بنكي') {
        bankSales += t;
      } else {
        cashSales += t;
      }
    }

    double receipts = 0;
    double payments = 0;
    for (final v in vouchers) {
      final a = _toDouble(v['amount']);
      if (v['type'] == 'سند قبض') {
        receipts += a;
      } else {
        payments += a;
      }
    }

    return {
      'date': dateStr,
      'invoice_count': sales.length,
      'total_sales': totalSales,
      'cash_sales': cashSales,
      'credit_sales': creditSales,
      'bank_sales': bankSales,
      'receipts': receipts,
      'payments': payments,
      'net_cash': cashSales + receipts - payments,
    };
  }

  Future<_JsonMap> getDashboardSummary() async {
    final db = await database;
    final salesRows = await db.rawQuery(
      "SELECT COALESCE(SUM(total), 0) AS s FROM invoices WHERE kind = 'sale'",
    );
    final purRows = await db.rawQuery(
      "SELECT COALESCE(SUM(total), 0) AS s FROM invoices WHERE kind = 'purchase'",
    );
    final cashRows = await db.rawQuery(
      "SELECT COALESCE(SUM(balance), 0) AS s FROM accounts WHERE code IN ('1101', '1102')",
    );
    final recent = await db.rawQuery(
      'SELECT * FROM invoices ORDER BY rowid DESC LIMIT 6',
    );

    final sales = salesRows.isEmpty ? 0.0 : _toDouble(salesRows.first['s']);
    final expenses = purRows.isEmpty ? 0.0 : _toDouble(purRows.first['s']);
    final cash = cashRows.isEmpty ? 0.0 : _toDouble(cashRows.first['s']);

    return {
      'sales': sales,
      'expenses': expenses,
      'profit': sales - expenses,
      'cash': cash,
      'recent': _toJsonList(recent),
    };
  }

  // ---- النسخ الاحتياطي والاستعادة الفعلية لـ SQLite ----
  Future<String> backupDatabase() async {
    final db = await database;
    try {
      await db.rawQuery('PRAGMA wal_checkpoint(FULL)');
    } catch (_) {
      // بعض منصات التشغيل لا تحتاج Checkpoint صريح
    }

    final sourcePath = await getDatabaseFilePath();
    final backupDirPath = await getBackupDirectoryPath();
    final now = DateTime.now();
    final stamp =
        '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}';
    final destPath = p.join(backupDirPath, 'onyx_backup_$stamp.db');

    await File(sourcePath).copy(destPath);
    return destPath;
  }

  Future<_JsonList> listBackups() async {
    try {
      final backupDirPath = await getBackupDirectoryPath();
      final dir = Directory(backupDirPath);
      if (!await dir.exists()) return [];
      final files = dir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.db'))
          .toList();
      files.sort((a, b) => b.path.compareTo(a.path));
      return files.map((f) {
        return _JsonMap.from({
          'name': p.basename(f.path),
          'path': f.path,
          'size_kb': (f.lengthSync() / 1024).toStringAsFixed(1),
        });
      }).toList();
    } catch (_) {
      return [];
    }
  }

  Future<bool> restoreDatabase(String backupFilePath) async {
    final backupFile = File(backupFilePath);
    if (!await backupFile.exists()) return false;
    if (await backupFile.length() == 0) return false;

    final destPath = await getDatabaseFilePath();
    if (_db != null) {
      await _db!.close();
      _db = null;
    }

    try {
      final walFile = File('$destPath-wal');
      final shmFile = File('$destPath-shm');
      if (await walFile.exists()) await walFile.delete();
      if (await shmFile.exists()) await shmFile.delete();
    } catch (_) {
      // تجاهل إن لم توجد ملفات WAL/SHM مؤقتة
    }

    await backupFile.copy(destPath);
    _db = await _initDb();
    return true;
  }

  // ---- توليد الباركود والأرقام التسلسلية بالترتيب ----
  Future<String> generateNextSequentialCode({
    String prefix = 'ONX',
    DatabaseExecutor? executor,
  }) async {
    final db = executor ?? await database;
    final cleanPrefix = prefix
        .trim()
        .toUpperCase()
        .replaceAll(RegExp(r'[^A-Z0-9]'), '');
    final safePrefix = cleanPrefix.isEmpty ? 'ONX' : cleanPrefix;
    final rows = await db.query('items', columns: ['barcode']);
    int maxNum = 0;
    final Set<String> existingLower = {};
    final head = '$safePrefix-';

    for (final r in rows) {
      final raw = '${r['barcode'] ?? ''}'.trim();
      if (raw.isEmpty) continue;
      final upper = raw.toUpperCase();
      existingLower.add(raw.toLowerCase());
      if (upper.startsWith(head)) {
        final part = upper.substring(head.length);
        final numVal = int.tryParse(part) ?? 0;
        if (numVal > maxNum) maxNum = numVal;
      }
    }

    int next = maxNum + 1;
    String candidate = '$safePrefix-${next.toString().padLeft(5, '0')}';
    while (existingLower.contains(candidate.toLowerCase())) {
      next++;
      candidate = '$safePrefix-${next.toString().padLeft(5, '0')}';
    }
    return candidate;
  }

  Future<String> generateNextEan13Barcode({DatabaseExecutor? executor}) async {
    final db = executor ?? await database;
    for (int attempt = 0; attempt < 50; attempt++) {
      final candidate = _generateEan13Candidate();
      final dup = await db.query(
        'items',
        columns: ['barcode'],
        where: 'barcode = ?',
        whereArgs: [candidate],
        limit: 1,
      );
      if (dup.isEmpty) return candidate;
    }
    return _generateEan13Candidate();
  }

  Future<List<String>> generateNextSerialNumbers({
    required int count,
    String prefix = 'SN',
    DatabaseExecutor? executor,
  }) async {
    final db = executor ?? await database;
    final safeCount = count.clamp(1, 500);
    final safePrefix = _sanitizeAsciiPrefix(prefix, fallback: 'SN');
    final datePart = _formatDateCompact(DateTime.now());
    final head = '$safePrefix-$datePart-'.toUpperCase();

    final rows = await db.rawQuery(
      'SELECT serial_no FROM item_serials WHERE UPPER(serial_no) LIKE UPPER(?)',
      ['$head%'],
    );
    int maxSeq = 0;
    final Set<String> takenLower = {};
    for (final r in rows) {
      final sn = '${r['serial_no'] ?? ''}'.trim();
      if (sn.isEmpty) continue;
      takenLower.add(sn.toLowerCase());
      final upper = sn.toUpperCase();
      if (upper.startsWith(head)) {
        final tail = upper.substring(head.length);
        final parsed = int.tryParse(tail);
        if (parsed != null && parsed > maxSeq) maxSeq = parsed;
      }
    }

    int seq = maxSeq + 1;
    final List<String> generated = [];
    while (generated.length < safeCount) {
      final candidate = '$safePrefix-$datePart-${seq.toString().padLeft(4, '0')}';
      seq++;
      if (takenLower.contains(candidate.toLowerCase())) continue;
      takenLower.add(candidate.toLowerCase());
      generated.add(candidate);
    }
    return generated;
  }

  Future<int> generateMissingBarcodes({bool ean13 = false}) async {
    final db = await database;
    int updated = 0;
    await db.transaction((txn) async {
      final rows = await txn.query('items', columns: ['barcode']);
      for (final r in rows) {
        final oldCode = '${r['barcode'] ?? ''}';
        if (oldCode.trim().isNotEmpty) continue;
        final newCode = ean13
            ? await generateNextEan13Barcode(executor: txn)
            : await generateNextSequentialCode(prefix: 'ONX', executor: txn);
        await txn.update(
          'items',
          {'barcode': newCode},
          where: 'barcode = ?',
          whereArgs: [oldCode],
        );
        updated++;
      }
    });
    return updated;
  }
}
