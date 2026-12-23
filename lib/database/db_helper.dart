import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart';

class DbHelper {
  static final DbHelper instance = DbHelper._internal();
  static Database? _database;

  DbHelper._internal();

  Future<Database> get database async {
    if (_database != null) return _database!;
    _database = await _initDatabase();
    return _database!;
  }

  Future<Database> _initDatabase() async {
    final dbPath = await getDatabasesPath();
    final path = join(dbPath, 'onyx_nebras_ultra_erp.db');
    return await openDatabase(
      path,
      version: 2,
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
    );
  }

  Future<void> _onCreate(Database db, int version) async {
    await db.execute('''
      CREATE TABLE accounts (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        code TEXT UNIQUE,
        name TEXT,
        type TEXT,
        balance REAL DEFAULT 0
      )
    ''');

    await db.execute('''
      CREATE TABLE items (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        barcode TEXT UNIQUE,
        name TEXT,
        qty INTEGER DEFAULT 0,
        price REAL DEFAULT 0
      )
    ''');

    await db.execute('''
      CREATE TABLE invoices (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        invoice_no TEXT UNIQUE,
        kind TEXT,
        party_name TEXT,
        date TEXT,
        subtotal REAL DEFAULT 0,
        discount REAL DEFAULT 0,
        total REAL,
        payment_method TEXT DEFAULT 'نقدي',
        status TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE invoice_items (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        invoice_no TEXT,
        barcode TEXT,
        item_name TEXT,
        qty INTEGER,
        price REAL,
        discount REAL DEFAULT 0,
        line_total REAL
      )
    ''');

    await db.execute('''
      CREATE TABLE journal_entries (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        entry_no TEXT,
        date TEXT,
        ref_no TEXT,
        account_code TEXT,
        debit REAL DEFAULT 0,
        credit REAL DEFAULT 0,
        note TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE vouchers (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        voucher_no TEXT UNIQUE,
        type TEXT,
        party_name TEXT,
        amount REAL,
        date TEXT
      )
    ''');

    // بيانات أولية
    await db.insert('accounts', {'code': '1001', 'name': 'الصندوق الرئيسي', 'type': 'أصول', 'balance': 120450.0});
    await db.insert('accounts', {'code': '1002', 'name': 'بنك الكريمي', 'type': 'أصول', 'balance': 195500.0});
    await db.insert('accounts', {'code': '1201', 'name': 'ذمم العملاء', 'type': 'أصول', 'balance': 0.0});
    await db.insert('accounts', {'code': '2001', 'name': 'الموردين', 'type': 'خصوم', 'balance': 42300.0});
    await db.insert('accounts', {'code': '4001', 'name': 'إيرادات المبيعات', 'type': 'إيرادات', 'balance': 428500.0});
    await db.insert('accounts', {'code': '5001', 'name': 'مصروفات الرواتب', 'type': 'مصروفات', 'balance': 85000.0});

    await db.insert('items', {'barcode': '6281001', 'name': 'صنف رقم 1 - إلكترونيات', 'qty': 45, 'price': 120.0});
    await db.insert('items', {'barcode': '6281002', 'name': 'صنف رقم 2 - إكسسوارات', 'qty': 180, 'price': 15.0});
    await db.insert('items', {'barcode': '6281003', 'name': 'صنف رقم 3 - أجهزة شبكات', 'qty': 12, 'price': 85.0});

    await db.insert('invoices', {'invoice_no': 'INV-1001', 'kind': 'sale', 'party_name': 'مؤسسة النور التجارية', 'date': '22/12/2026', 'subtotal': 4200.0, 'discount': 0.0, 'total': 4200.0, 'payment_method': 'نقدي', 'status': 'مدفوعة'});
    await db.insert('invoices', {'invoice_no': 'INV-1002', 'kind': 'sale', 'party_name': 'محلات الأمل', 'date': '23/12/2026', 'subtotal': 1850.0, 'discount': 0.0, 'total': 1850.0, 'payment_method': 'آجل', 'status': 'آجل'});
    await db.insert('invoices', {'invoice_no': 'PUR-201', 'kind': 'purchase', 'party_name': 'شركة الوفاء للاستيراد', 'date': '20/12/2026', 'subtotal': 12500.0, 'discount': 0.0, 'total': 12500.0, 'payment_method': 'نقدي', 'status': 'مكتمل'});

    await db.insert('vouchers', {'voucher_no': 'RV-501', 'type': 'سند قبض', 'party_name': 'مؤسسة النور', 'amount': 2500.0, 'date': '23/12/2026'});
    await db.insert('vouchers', {'voucher_no': 'PV-302', 'type': 'سند صرف', 'party_name': 'مصروف كهرباء', 'amount': 320.0, 'date': '23/12/2026'});
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS invoice_items (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          invoice_no TEXT,
          barcode TEXT,
          item_name TEXT,
          qty INTEGER,
          price REAL,
          discount REAL DEFAULT 0,
          line_total REAL
        )
      ''');
      await db.execute('''
        CREATE TABLE IF NOT EXISTS journal_entries (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          entry_no TEXT,
          date TEXT,
          ref_no TEXT,
          account_code TEXT,
          debit REAL DEFAULT 0,
          credit REAL DEFAULT 0,
          note TEXT
        )
      ''');
      try {
        await db.execute("ALTER TABLE invoices ADD COLUMN subtotal REAL DEFAULT 0");
      } catch (_) {}
      try {
        await db.execute("ALTER TABLE invoices ADD COLUMN discount REAL DEFAULT 0");
      } catch (_) {}
      try {
        await db.execute("ALTER TABLE invoices ADD COLUMN payment_method TEXT DEFAULT 'نقدي'");
      } catch (_) {}
    }
  }

  // ---- الحسابات ----
  Future<List> getAccounts() async {
    final db = await database;
    return await db.query('accounts', orderBy: 'code ASC');
  }

  Future<void> insertAccount(Map row) async {
    final db = await database;
    await db.insert('accounts', Map<String, Object?>.from(row), conflictAlgorithm: ConflictAlgorithm.replace);
  }

  // ---- الأصناف والمخزون ----
  Future<List> getItems() async {
    final db = await database;
    return await db.query('items', orderBy: 'id DESC');
  }

  Future<void> insertItem(Map row) async {
    final db = await database;
    await db.insert('items', Map<String, Object?>.from(row), conflictAlgorithm: ConflictAlgorithm.replace);
  }

  // ---- الفواتير التفصيلية مع الخصم التلقائي من المخزن والقيد المحاسبي ----
  Future<List> getInvoices(String kind) async {
    final db = await database;
    return await db.query('invoices', where: 'kind = ?', whereArgs: [kind], orderBy: 'id DESC');
  }

  Future<List> getInvoiceItems(String invoiceNo) async {
    final db = await database;
    return await db.query('invoice_items', where: 'invoice_no = ?', whereArgs: [invoiceNo]);
  }

  Future<void> insertDetailedInvoice(Map invoice, List lines) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.insert('invoices', Map<String, Object?>.from(invoice), conflictAlgorithm: ConflictAlgorithm.replace);

      final invoiceNo = '${invoice['invoice_no']}';
      final kind = '${invoice['kind']}';
      final total = (invoice['total'] as num?)?.toDouble() ?? 0.0;
      final date = '${invoice['date']}';
      final paymentMethod = '${invoice['payment_method'] ?? 'نقدي'}';
      final entryNo = 'JE-${DateTime.now().millisecondsSinceEpoch.toString().substring(6)}';

      for (final raw in lines) {
        final line = Map<String, Object?>.from(raw as Map);
        line['invoice_no'] = invoiceNo;
        await txn.insert('invoice_items', line);

        final barcode = '${line['barcode']}';
        final qty = (line['qty'] as num?)?.toInt() ?? 0;
        if (kind == 'sale') {
          await txn.rawUpdate('UPDATE items SET qty = qty - ? WHERE barcode = ?', [qty, barcode]);
        } else {
          await txn.rawUpdate('UPDATE items SET qty = qty + ? WHERE barcode = ?', [qty, barcode]);
        }
      }

      // قيد محاسبي مزدوج تلقائي
      if (kind == 'sale') {
        final debitAccount = paymentMethod == 'آجل'
            ? '1201'
            : paymentMethod == 'تحويل بنكي'
                ? '1002'
                : '1001';
        await txn.insert('journal_entries', {
          'entry_no': entryNo,
          'date': date,
          'ref_no': invoiceNo,
          'account_code': debitAccount,
          'debit': total,
          'credit': 0.0,
          'note': 'فاتورة مبيعات $invoiceNo',
        });
        await txn.insert('journal_entries', {
          'entry_no': entryNo,
          'date': date,
          'ref_no': invoiceNo,
          'account_code': '4001',
          'debit': 0.0,
          'credit': total,
          'note': 'إيرادات مبيعات $invoiceNo',
        });
        await txn.rawUpdate('UPDATE accounts SET balance = balance + ? WHERE code = ?', [total, debitAccount]);
        await txn.rawUpdate('UPDATE accounts SET balance = balance + ? WHERE code = ?', [total, '4001']);
      }
    });
  }

  Future<void> insertInvoice(Map row) async {
    await insertDetailedInvoice(row, []);
  }

  // ---- السندات ----
  Future<List> getVouchers() async {
    final db = await database;
    return await db.query('vouchers', orderBy: 'id DESC');
  }

  Future<void> insertVoucher(Map row) async {
    final db = await database;
    await db.insert('vouchers', Map<String, Object?>.from(row), conflictAlgorithm: ConflictAlgorithm.replace);
    final amount = (row['amount'] as num?)?.toDouble() ?? 0.0;
    if (row['type'] == 'سند قبض') {
      await db.rawUpdate('UPDATE accounts SET balance = balance + ? WHERE code = ?', [amount, '1001']);
    } else {
      await db.rawUpdate('UPDATE accounts SET balance = balance - ? WHERE code = ?', [amount, '1001']);
    }
  }

  // ---- ملخص الداشبورد ----
  Future getDashboardSummary() async {
    final db = await database;
    final salesRes = await db.rawQuery("SELECT SUM(total) as t FROM invoices WHERE kind = 'sale'");
    final purRes = await db.rawQuery("SELECT SUM(total) as t FROM invoices WHERE kind = 'purchase'");
    final cashRes = await db.rawQuery("SELECT SUM(balance) as t FROM accounts WHERE code IN ('1001', '1002')");
    final recent = await db.query('invoices', orderBy: 'id DESC', limit: 6);

    final sales = ((salesRes.first['t'] as num?)?.toDouble() ?? 0.0);
    final expenses = ((purRes.first['t'] as num?)?.toDouble() ?? 0.0);
    final cash = ((cashRes.first['t'] as num?)?.toDouble() ?? 0.0);

    return {
      'sales': sales,
      'expenses': expenses,
      'profit': sales - expenses,
      'cash': cash,
      'recent': recent,
    };
  }
}
