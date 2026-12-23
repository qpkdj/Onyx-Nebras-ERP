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
      version: 3,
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
      CREATE TABLE currencies (
        code TEXT PRIMARY KEY,
        name TEXT,
        symbol TEXT,
        rate REAL DEFAULT 1.0,
        is_base INTEGER DEFAULT 0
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
        currency TEXT DEFAULT 'USD',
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
        currency TEXT DEFAULT 'USD',
        date TEXT
      )
    ''');

    await _seedInitialData(db);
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
    if (oldVersion < 3) {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS currencies (
          code TEXT PRIMARY KEY,
          name TEXT,
          symbol TEXT,
          rate REAL DEFAULT 1.0,
          is_base INTEGER DEFAULT 0
        )
      ''');
      try {
        await db.execute("ALTER TABLE invoices ADD COLUMN currency TEXT DEFAULT 'USD'");
      } catch (_) {}
      try {
        await db.execute("ALTER TABLE vouchers ADD COLUMN currency TEXT DEFAULT 'USD'");
      } catch (_) {}
      await _seedCurrencies(db);
    }
  }

  Future<void> _seedCurrencies(Database db) async {
    await db.insert('currencies', {'code': 'USD', 'name': 'دولار أمريكي', 'symbol': '\$', 'rate': 1.0, 'is_base': 1}, conflictAlgorithm: ConflictAlgorithm.ignore);
    await db.insert('currencies', {'code': 'YER', 'name': 'ريال يمني', 'symbol': 'ر.ي', 'rate': 535.0, 'is_base': 0}, conflictAlgorithm: ConflictAlgorithm.ignore);
    await db.insert('currencies', {'code': 'SAR', 'name': 'ريال سعودي', 'symbol': 'ر.س', 'rate': 3.75, 'is_base': 0}, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  Future<void> _seedInitialData(Database db) async {
    await _seedCurrencies(db);

    await db.insert('accounts', {'code': '1001', 'name': 'الصندوق الرئيسي', 'type': 'أصول', 'balance': 120450.0});
    await db.insert('accounts', {'code': '1002', 'name': 'بنك الكريمي', 'type': 'أصول', 'balance': 195500.0});
    await db.insert('accounts', {'code': '1201', 'name': 'ذمم العملاء', 'type': 'أصول', 'balance': 0.0});
    await db.insert('accounts', {'code': '2001', 'name': 'الموردين', 'type': 'خصوم', 'balance': 42300.0});
    await db.insert('accounts', {'code': '4001', 'name': 'إيرادات المبيعات', 'type': 'إيرادات', 'balance': 428500.0});
    await db.insert('accounts', {'code': '5001', 'name': 'مصروفات الرواتب', 'type': 'مصروفات', 'balance': 85000.0});

    await db.insert('items', {'barcode': '6281001', 'name': 'صنف رقم 1 - إلكترونيات', 'qty': 45, 'price': 120.0});
    await db.insert('items', {'barcode': '6281002', 'name': 'صنف رقم 2 - إكسسوارات', 'qty': 180, 'price': 15.0});
    await db.insert('items', {'barcode': '6281003', 'name': 'صنف رقم 3 - أجهزة شبكات', 'qty': 12, 'price': 85.0});

    await db.insert('invoices', {'invoice_no': 'INV-1001', 'kind': 'sale', 'party_name': 'مؤسسة النور التجارية', 'date': '22/12/2026', 'subtotal': 4200.0, 'discount': 0.0, 'total': 4200.0, 'currency': 'USD', 'payment_method': 'نقدي', 'status': 'مدفوعة'});
    await db.insert('invoices', {'invoice_no': 'INV-1002', 'kind': 'sale', 'party_name': 'محلات الأمل', 'date': '23/12/2026', 'subtotal': 1850.0, 'discount': 0.0, 'total': 1850.0, 'currency': 'USD', 'payment_method': 'آجل', 'status': 'آجل'});
    await db.insert('invoices', {'invoice_no': 'PUR-201', 'kind': 'purchase', 'party_name': 'شركة الوفاء للاستيراد', 'date': '20/12/2026', 'subtotal': 12500.0, 'discount': 0.0, 'total': 12500.0, 'currency': 'USD', 'payment_method': 'نقدي', 'status': 'مكتمل'});

    await db.insert('vouchers', {'voucher_no': 'RV-501', 'type': 'سند قبض', 'party_name': 'مؤسسة النور', 'amount': 2500.0, 'currency': 'USD', 'date': '23/12/2026'});
    await db.insert('vouchers', {'voucher_no': 'PV-302', 'type': 'سند صرف', 'party_name': 'مصروف كهرباء', 'amount': 320.0, 'currency': 'USD', 'date': '23/12/2026'});
  }

  // ---- العملات وأسعار الصرف ----
  Future<List> getCurrencies() async {
    final db = await database;
    return await db.query('currencies', orderBy: 'is_base DESC, code ASC');
  }

  Future<void> updateCurrencyRate(String code, double rate) async {
    final db = await database;
    await db.update('currencies', {'rate': rate}, where: 'code = ?', whereArgs: [code]);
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

  // ---- القيود اليومية وميزان المراجعة ----
  Future<List> getJournalEntries() async {
    final db = await database;
    return await db.query('journal_entries', orderBy: 'id DESC', limit: 100);
  }

  Future<List> getTrialBalance() async {
    final db = await database;
    return await db.rawQuery('''
      SELECT 
        a.code,
        a.name,
        a.type,
        COALESCE(SUM(j.debit), 0) as total_debit,
        COALESCE(SUM(j.credit), 0) as total_credit,
        a.balance
      FROM accounts a
      LEFT JOIN journal_entries j ON a.code = j.account_code
      GROUP BY a.code, a.name, a.type, a.balance
      ORDER BY a.code ASC
    ''');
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
  // ---- تنبيهات المخزون قريب النفاد ----
  Future<List> getLowStockItems({int threshold = 15}) async {
    final db = await database;
    return await db.query('items', where: 'qty <= ?', whereArgs: [threshold], orderBy: 'qty ASC');
  }

  // ---- تقرير حركة صنف محدد ----
  Future<List> getItemMovement(String barcode) async {
    final db = await database;
    return await db.rawQuery('''
      SELECT 
        i.invoice_no,
        i.date,
        i.kind,
        i.party_name,
        ii.qty,
        ii.price,
        ii.line_total
      FROM invoice_items ii
      INNER JOIN invoices i ON ii.invoice_no = i.invoice_no
      WHERE ii.barcode = ?
      ORDER BY i.id DESC
    ''', [barcode]);
  }

  // ---- إقفال اليومية (Z-Report) ----
  Future getDailyClosingReport(String dateStr) async {
    final db = await database;
    final salesRes = await db.rawQuery(
      "SELECT COUNT(*) as cnt, COALESCE(SUM(total), 0) as total FROM invoices WHERE kind = 'sale' AND date = ?",
      [dateStr],
    );
    final cashSalesRes = await db.rawQuery(
      "SELECT COALESCE(SUM(total), 0) as total FROM invoices WHERE kind = 'sale' AND payment_method = 'نقدي' AND date = ?",
      [dateStr],
    );
    final creditSalesRes = await db.rawQuery(
      "SELECT COALESCE(SUM(total), 0) as total FROM invoices WHERE kind = 'sale' AND payment_method = 'آجل' AND date = ?",
      [dateStr],
    );
    final bankSalesRes = await db.rawQuery(
      "SELECT COALESCE(SUM(total), 0) as total FROM invoices WHERE kind = 'sale' AND payment_method = 'تحويل بنكي' AND date = ?",
      [dateStr],
    );
    final receiptsRes = await db.rawQuery(
      "SELECT COALESCE(SUM(amount), 0) as total FROM vouchers WHERE type = 'سند قبض' AND date = ?",
      [dateStr],
    );
    final paymentsRes = await db.rawQuery(
      "SELECT COALESCE(SUM(amount), 0) as total FROM vouchers WHERE type = 'سند صرف' AND date = ?",
      [dateStr],
    );

    final cashSales = (cashSalesRes.first['total'] as num?)?.toDouble() ?? 0.0;
    final receipts = (receiptsRes.first['total'] as num?)?.toDouble() ?? 0.0;
    final payments = (paymentsRes.first['total'] as num?)?.toDouble() ?? 0.0;

    return {
      'date': dateStr,
      'invoice_count': (salesRes.first['cnt'] as num?)?.toInt() ?? 0,
      'total_sales': (salesRes.first['total'] as num?)?.toDouble() ?? 0.0,
      'cash_sales': cashSales,
      'credit_sales': (creditSalesRes.first['total'] as num?)?.toDouble() ?? 0.0,
      'bank_sales': (bankSalesRes.first['total'] as num?)?.toDouble() ?? 0.0,
      'receipts': receipts,
      'payments': payments,
      'net_cash': cashSales + receipts - payments,
    };
  }
  // ---- كشف حساب تفصيلي لحساب محدد ----
  Future<List> getAccountStatement(String accountCode) async {
    final db = await database;
    return await db.query(
      'journal_entries',
      where: 'account_code = ?',
      whereArgs: [accountCode],
      orderBy: 'id ASC',
    );
  }
}
