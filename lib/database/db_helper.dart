import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

typedef _JsonMap = Map<String, dynamic>;
typedef _JsonList = List<_JsonMap>;
typedef _SqlRow = Map<String, Object?>;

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

_JsonList _toJsonList(List<_SqlRow> rows) {
  return rows.map((r) => _JsonMap.from(r)).toList();
}

class DbHelper {
  DbHelper._();
  static final DbHelper instance = DbHelper._();
  static Database? _db;

  static const String _dbName = 'onyx_nebras_erp.db';
  static const int _dbVersion = 2;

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
        expiry_date TEXT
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
        line_total REAL NOT NULL DEFAULT 0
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
    await _seedDefaults(db);
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      await _createV2Tables(db);
      await _seedUsersAndSettings(db);
    }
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
    await db.insert(
      'items',
      _SqlRow.from(data),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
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
        final qty = _toInt(l['qty'] ?? 1);
        await txn.insert('invoice_items', {
          'invoice_no': invoiceNo,
          'barcode': barcode,
          'item_name': '${l['item_name'] ?? ''}',
          'qty': qty,
          'price': _toDouble(l['price']),
          'discount': _toDouble(l['discount']),
          'line_total': _toDouble(l['line_total']),
        });

        if (kind == 'sale') {
          await txn.rawUpdate(
            'UPDATE items SET qty = qty - ? WHERE barcode = ?',
            [qty, barcode],
          );
        } else {
          await txn.rawUpdate(
            'UPDATE items SET qty = qty + ? WHERE barcode = ?',
            [qty, barcode],
          );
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
          // ذمم الموردين (خصوم): تزيد عند الشراء بالآجل
          await txn.rawUpdate(
            'UPDATE accounts SET balance = balance + ? WHERE code = ?',
            [total, creditAcc],
          );
        } else {
          // الصندوق / البنك (أصول): ينقص عند السداد النقدي أو البنكي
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
        return <_JsonMap>[
          {
            'name': p.basename(f.path),
            'path': f.path,
            'size_kb': (f.lengthSync() / 1024).toStringAsFixed(1),
          }
        ].first;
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

  // ---- توليد رقم تسلسلي / باركود بالترتيب ----
  Future<String> generateNextSequentialCode({String prefix = 'ONX'}) async {
    final db = await database;
    final rows = await db.query('items', columns: ['barcode']);
    int maxNum = 0;
    for (final r in rows) {
      final code = '${r['barcode'] ?? ''}';
      if (code.startsWith('$prefix-')) {
        final part = code.substring(prefix.length + 1);
        final numVal = int.tryParse(part) ?? 0;
        if (numVal > maxNum) maxNum = numVal;
      }
    }
    final next = maxNum + 1;
    return '$prefix-${next.toString().padLeft(5, '0')}';
  }
}
