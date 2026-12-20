import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart'
    show databaseFactoryFfi, sqfliteFfiInit;

class LocalDatabase {
  LocalDatabase._();
  static final LocalDatabase instance = LocalDatabase._();

  static const String _dbName = 'onyx_nebras_erp.db';
  static const int _dbVersion = 5;

  Database? _db;

  /// خريطة الأعمدة المعتمدة لكل جدول محلي (متوافقة مع Supabase)
  static const Map<String, Set<String>> _tableColumns = {
    'tenants': {
      'id',
      'company_name',
      'sector_id',
      'owner_name',
      'owner_phone_e164',
      'status',
      'created_at',
      'updated_at',
    },
    'sectors': {
      'id',
      'name_ar',
      'sub_departments',
      'created_at',
    },
    'erp_activations': {
      'id',
      'agent_id',
      'tenant_id',
      'sector_id',
      'full_name_id',
      'national_id',
      'id_front_url',
      'id_back_url',
      'country_code',
      'phone_number',
      'google_account',
      'device_hwid',
      'platform',
      'license_serial',
      'is_verified_by_owner',
      'status',
      'expires_at',
      'activated_at',
      'last_heartbeat_at',
      'created_at',
      'updated_at',
    },
    'tenant_staff': {
      'id',
      'tenant_activation_id',
      'username',
      'password_hash',
      'role',
      'can_delete_invoice',
      'can_edit_price',
      'can_view_reports',
      'branch_id',
      'created_at',
    },
    'branches': {
      'id',
      'tenant_id',
      'name_ar',
      'name_en',
      'code',
      'phone',
      'address',
      'is_main',
      'is_active',
      'created_at',
      'updated_at',
    },
    'item_groups': {
      'id',
      'tenant_id',
      'name_ar',
      'name_en',
    },
    'items': {
      'id',
      'tenant_id',
      'group_id',
      'sub_department',
      'barcode',
      'name_ar',
      'name_en',
      'cost_price',
      'sale_price',
      'current_qty',
      'reorder_level',
      'expiry_date',
      'updated_at',
    },
    'branch_stock': {
      'id',
      'tenant_id',
      'branch_id',
      'item_id',
      'qty',
      'updated_at',
    },
    'partners': {
      'id',
      'tenant_id',
      'partner_type',
      'name_ar',
      'name_en',
      'phone',
      'balance',
    },
    'invoices': {
      'id',
      'tenant_id',
      'partner_id',
      'branch_id',
      'invoice_type',
      'payment_method',
      'total_amount',
      'invoice_date',
    },
    'invoice_items': {
      'id',
      'invoice_id',
      'item_id',
      'qty',
      'unit_price',
      'line_total',
    },
    // محلي فقط لحين إنشاء جدول vouchers في Supabase
    'vouchers': {
      'id',
      'tenant_id',
      'partner_id',
      'voucher_type',
      'payment_method',
      'amount',
      'notes',
      'created_at',
    },
  };

  /// الحقول المنطقية التي تُخزَّن كـ INTEGER (0/1) في SQLite وbool في Supabase
  static const Map<String, Set<String>> _boolColumns = {
    'erp_activations': {'is_verified_by_owner'},
    'tenant_staff': {'can_delete_invoice', 'can_edit_price', 'can_view_reports'},
    'branches': {'is_main', 'is_active'},
  };

  Future<Database> get database async {
    if (_db != null && _db!.isOpen) return _db!;
    _db = await _initDb();
    return _db!;
  }

  Future<Database> _initDb() async {
    if (!kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    }

    final Directory dir = await getApplicationDocumentsDirectory();
    final String dbPath = p.join(dir.path, 'OnyxNebrasERP', _dbName);
    await Directory(p.dirname(dbPath)).create(recursive: true);

    return openDatabase(
      dbPath,
      version: _dbVersion,
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
    );
  }

  Future<void> _onCreate(Database db, int version) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS tenants (
        id TEXT PRIMARY KEY,
        company_name TEXT NOT NULL,
        sector_id TEXT DEFAULT 'mobile_electronics',
        owner_name TEXT,
        owner_phone_e164 TEXT,
        status TEXT DEFAULT 'active',
        created_at TEXT,
        updated_at TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS sectors (
        id TEXT PRIMARY KEY,
        name_ar TEXT NOT NULL,
        sub_departments TEXT,
        created_at TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS erp_activations (
        id TEXT PRIMARY KEY,
        agent_id TEXT,
        tenant_id TEXT,
        sector_id TEXT DEFAULT 'mobile_electronics',
        full_name_id TEXT,
        national_id TEXT,
        id_front_url TEXT,
        id_back_url TEXT,
        country_code TEXT,
        phone_number TEXT,
        google_account TEXT,
        device_hwid TEXT,
        platform TEXT,
        license_serial TEXT,
        is_verified_by_owner INTEGER DEFAULT 0,
        status TEXT DEFAULT 'pending',
        expires_at TEXT,
        activated_at TEXT,
        last_heartbeat_at TEXT,
        created_at TEXT,
        updated_at TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS tenant_staff (
        id TEXT PRIMARY KEY,
        tenant_activation_id TEXT NOT NULL,
        username TEXT NOT NULL,
        password_hash TEXT NOT NULL,
        role TEXT DEFAULT 'cashier',
        can_delete_invoice INTEGER DEFAULT 0,
        can_edit_price INTEGER DEFAULT 0,
        can_view_reports INTEGER DEFAULT 0,
        branch_id TEXT,
        created_at TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS branches (
        id TEXT PRIMARY KEY,
        tenant_id TEXT NOT NULL,
        name_ar TEXT NOT NULL,
        name_en TEXT,
        code TEXT,
        phone TEXT,
        address TEXT,
        is_main INTEGER DEFAULT 0,
        is_active INTEGER DEFAULT 1,
        created_at TEXT,
        updated_at TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS item_groups (
        id TEXT PRIMARY KEY,
        tenant_id TEXT NOT NULL,
        name_ar TEXT NOT NULL,
        name_en TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS items (
        id TEXT PRIMARY KEY,
        tenant_id TEXT NOT NULL,
        group_id TEXT,
        sub_department TEXT,
        barcode TEXT,
        name_ar TEXT NOT NULL,
        name_en TEXT,
        cost_price REAL DEFAULT 0,
        sale_price REAL DEFAULT 0,
        current_qty REAL DEFAULT 0,
        reorder_level REAL DEFAULT 0,
        expiry_date TEXT,
        updated_at TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS branch_stock (
        id TEXT PRIMARY KEY,
        tenant_id TEXT NOT NULL,
        branch_id TEXT NOT NULL,
        item_id TEXT NOT NULL,
        qty REAL DEFAULT 0,
        updated_at TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS partners (
        id TEXT PRIMARY KEY,
        tenant_id TEXT NOT NULL,
        partner_type TEXT NOT NULL,
        name_ar TEXT NOT NULL,
        name_en TEXT,
        phone TEXT,
        balance REAL DEFAULT 0
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS invoices (
        id TEXT PRIMARY KEY,
        tenant_id TEXT NOT NULL,
        partner_id TEXT,
        branch_id TEXT,
        invoice_type TEXT NOT NULL,
        payment_method TEXT DEFAULT 'cash',
        total_amount REAL DEFAULT 0,
        invoice_date TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS invoice_items (
        id TEXT PRIMARY KEY,
        invoice_id TEXT NOT NULL,
        item_id TEXT,
        qty REAL DEFAULT 0,
        unit_price REAL DEFAULT 0,
        line_total REAL DEFAULT 0
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS vouchers (
        id TEXT PRIMARY KEY,
        tenant_id TEXT NOT NULL,
        partner_id TEXT,
        voucher_type TEXT NOT NULL,
        payment_method TEXT DEFAULT 'cash',
        amount REAL DEFAULT 0,
        notes TEXT,
        created_at TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS sync_queue (
        id TEXT PRIMARY KEY,
        tenant_id TEXT,
        table_name TEXT NOT NULL,
        record_id TEXT NOT NULL,
        operation TEXT NOT NULL DEFAULT 'upsert',
        payload_json TEXT NOT NULL,
        priority INTEGER DEFAULT 10,
        retry_count INTEGER DEFAULT 0,
        last_error TEXT,
        created_at TEXT NOT NULL
      )
    ''');

    await _createIndexes(db);
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    await _onCreate(db, newVersion);

    // ترقية آمنة لقواعد البيانات المحلية السابقة إن وجدت
    await _ensureColumn(db, 'erp_activations', 'tenant_id', 'TEXT');
    await _ensureColumn(db, 'erp_activations', 'status', "TEXT DEFAULT 'pending'");
    await _ensureColumn(db, 'erp_activations', 'expires_at', 'TEXT');
    await _ensureColumn(db, 'erp_activations', 'activated_at', 'TEXT');
    await _ensureColumn(db, 'erp_activations', 'last_heartbeat_at', 'TEXT');
    await _ensureColumn(db, 'erp_activations', 'updated_at', 'TEXT');

    await _ensureColumn(db, 'branches', 'phone', 'TEXT');
    await _ensureColumn(db, 'branches', 'address', 'TEXT');
    await _ensureColumn(db, 'branches', 'is_main', 'INTEGER DEFAULT 0');
    await _ensureColumn(db, 'branches', 'created_at', 'TEXT');

    await _ensureColumn(db, 'items', 'name_en', 'TEXT');
    await _ensureColumn(db, 'items', 'sub_department', 'TEXT');
    await _ensureColumn(db, 'items', 'expiry_date', 'TEXT');
    await _ensureColumn(db, 'items', 'updated_at', 'TEXT');

    await _ensureColumn(db, 'partners', 'name_en', 'TEXT');
    await _ensureColumn(db, 'partners', 'partner_type', "TEXT DEFAULT 'customer'");

    await _ensureColumn(db, 'invoices', 'branch_id', 'TEXT');
    await _ensureColumn(db, 'invoices', 'payment_method', "TEXT DEFAULT 'cash'");
    await _ensureColumn(db, 'invoices', 'total_amount', 'REAL DEFAULT 0');
    await _ensureColumn(db, 'invoices', 'invoice_date', 'TEXT');

    await _ensureColumn(db, 'invoice_items', 'line_total', 'REAL DEFAULT 0');
    await _ensureColumn(db, 'sync_queue', 'last_error', 'TEXT');

    await _createIndexes(db);
  }

  Future<void> _createIndexes(Database db) async {
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_erp_activations_hwid ON erp_activations(device_hwid)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_tenant_staff_activation_user ON tenant_staff(tenant_activation_id, username)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_branches_tenant ON branches(tenant_id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_item_groups_tenant ON item_groups(tenant_id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_items_tenant_barcode ON items(tenant_id, barcode)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_items_tenant_group ON items(tenant_id, group_id)',
    );
    await db.execute(
      'CREATE UNIQUE INDEX IF NOT EXISTS idx_branch_stock_unique ON branch_stock(tenant_id, branch_id, item_id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_partners_tenant_type ON partners(tenant_id, partner_type)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_invoices_tenant_date ON invoices(tenant_id, invoice_date)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_invoice_items_invoice ON invoice_items(invoice_id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_vouchers_tenant_date ON vouchers(tenant_id, created_at)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_sync_queue_priority ON sync_queue(priority, created_at)',
    );
  }

  Future<void> _ensureColumn(
    Database db,
    String table,
    String column,
    String definition,
  ) async {
    final rows = await db.rawQuery('PRAGMA table_info("$table")');
    final exists = rows.any(
      (row) => (row['name']?.toString().toLowerCase() ?? '') == column.toLowerCase(),
    );
    if (!exists) {
      await db.execute('ALTER TABLE "$table" ADD COLUMN "$column" $definition');
    }
  }

  // =========================================================================
  // أدوات مساعدة (UUID v4، تنقية الأعمدة، وتحويل القيم المنطقية)
  // =========================================================================

  static String generateId() {
    final rand = Random.secure();
    final bytes = List<int>.generate(16, (_) => rand.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-'
        '${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-'
        '${hex.substring(16, 20)}-'
        '${hex.substring(20, 32)}';
  }

  static int _toIntBool(dynamic value, {bool defaultValue = false}) {
    if (value == null) return defaultValue ? 1 : 0;
    if (value is bool) return value ? 1 : 0;
    if (value is num) return value != 0 ? 1 : 0;
    final s = value.toString().trim().toLowerCase();
    if (s == 'true' || s == '1' || s == 'yes') return 1;
    if (s == 'false' || s == '0' || s == 'no') return 0;
    return defaultValue ? 1 : 0;
  }

  static bool _toBool(dynamic value, {bool defaultValue = false}) {
    return _toIntBool(value, defaultValue: defaultValue) == 1;
  }

  static double _toDouble(dynamic value, {double defaultValue = 0.0}) {
    if (value == null) return defaultValue;
    if (value is num) return value.toDouble();
    return double.tryParse(value.toString().trim()) ?? defaultValue;
  }

  static Map<String, dynamic> _prepareForSqlite(
    String table,
    Map<String, dynamic> raw,
  ) {
    final allowed = _tableColumns[table];
    final bools = _boolColumns[table] ?? const <String>{};
    final result = <String, dynamic>{};

    raw.forEach((key, value) {
      if (allowed != null && !allowed.contains(key)) return;
      if (bools.contains(key)) {
        result[key] = _toIntBool(value);
      } else if (key == 'sub_departments' && value != null && value is! String) {
        result[key] = jsonEncode(value);
      } else {
        result[key] = value;
      }
    });
    return result;
  }

  /// يحوّل صفاً محلياً إلى حمولة JSON جاهزة للإرسال إلى Supabase
  static Map<String, dynamic> toSupabasePayload(
    String table,
    Map<String, dynamic> row,
  ) {
    final allowed = _tableColumns[table];
    final bools = _boolColumns[table] ?? const <String>{};
    final result = <String, dynamic>{};

    row.forEach((key, value) {
      if (allowed != null && !allowed.contains(key)) return;
      if (bools.contains(key)) {
        result[key] = _toBool(value);
      } else if (key == 'sub_departments' && value is String) {
        try {
          result[key] = jsonDecode(value);
        } catch (_) {
          result[key] = value;
        }
      } else {
        result[key] = value;
      }
    });
    return result;
  }

  /// إدراج أو تحديث سجل وارد من Supabase دون إعادة إضافته إلى طابور المزامنة
  Future<void> upsertRowFromRemote(
    String table,
    Map<String, dynamic> remoteRow,
  ) async {
    final db = await database;
    final clean = _prepareForSqlite(table, remoteRow);
    if (clean.isEmpty || clean['id'] == null) return;
    await db.insert(
      table,
      clean,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  // =========================================================================
  // التفعيل والقطاعات (erp_activations / sectors)
  // =========================================================================

  Future?> getSavedActivationRecord() async {
    final db = await database;
    final rows = await db.query(
      'erp_activations',
      orderBy: 'COALESCE(updated_at, created_at) DESC',
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return Map<String, dynamic>.from(rows.first);
  }

  Future<void> saveActivationRecord(Map<String, dynamic> record) async {
    final db = await database;
    final now = DateTime.now().toUtc().toIso8601String();
    final copy = Map<String, dynamic>.from(record);
    copy['id'] ??= generateId();
    copy['created_at'] ??= now;
    copy['updated_at'] = now;

    final clean = _prepareForSqlite('erp_activations', copy);
    await db.insert(
      'erp_activations',
      clean,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List>> getSectors() async {
    final db = await database;
    final rows = await db.query('sectors', orderBy: 'name_ar ASC');
    return rows.map((r) => Map<String, dynamic>.from(r)).toList();
  }

  // =========================================================================
  // طابور المزامنة (sync_queue)
  // =========================================================================

  Future<void> _enqueueWithExecutor(
    DatabaseExecutor executor, {
    required String tableName,
    required String recordId,
    required Map<String, dynamic> payload,
    String? tenantId,
    String operation = 'upsert',
    int priority = 20,
  }) async {
    final now = DateTime.now().toUtc().toIso8601String();
    await executor.insert(
      'sync_queue',
      {
        'id': generateId(),
        'tenant_id': tenantId ?? '',
        'table_name': tableName,
        'record_id': recordId,
        'operation': operation,
        'payload_json': jsonEncode(toSupabasePayload(tableName, payload)),
        'priority': priority,
        'retry_count': 0,
        'last_error': null,
        'created_at': now,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> enqueueSyncItem({
    required String tableName,
    required String recordId,
    required Map<String, dynamic> payload,
    String? tenantId,
    String operation = 'upsert',
    int priority = 20,
  }) async {
    final db = await database;
    await _enqueueWithExecutor(
      db,
      tableName: tableName,
      recordId: recordId,
      payload: payload,
      tenantId: tenantId,
      operation: operation,
      priority: priority,
    );
  }

  Future<List>> getPendingSyncItems() async {
    final db = await database;
    final rows = await db.query(
      'sync_queue',
      orderBy: 'priority DESC, created_at ASC',
    );
    return rows.map((r) => Map<String, dynamic>.from(r)).toList();
  }

  Future<void> removeSyncItem(String id) async {
    final db = await database;
    await db.delete('sync_queue', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> recordSyncFailure(String id, String errorMessage) async {
    final db = await database;
    await db.rawUpdate(
      '''
      UPDATE sync_queue
      SET retry_count = COALESCE(retry_count, 0) + 1,
          last_error = ?
      WHERE id = ?
      ''',
      [errorMessage, id],
    );
  }

  // =========================================================================
  // الموظفون والصلاحيات (tenant_staff)
  // =========================================================================

  Future<List>> getStaffList(
    String tenantActivationId,
  ) async {
    final db = await database;
    final rows = await db.query(
      'tenant_staff',
      where: 'tenant_activation_id = ?',
      whereArgs: [tenantActivationId],
      orderBy: 'username ASC',
    );
    return rows.map((r) => Map<String, dynamic>.from(r)).toList();
  }

  Future?> findStaffByUsername(
    String tenantActivationId,
    String username,
  ) async {
    final db = await database;
    final rows = await db.query(
      'tenant_staff',
      where: 'tenant_activation_id = ? AND LOWER(username) = LOWER(?)',
      whereArgs: [tenantActivationId, username.trim()],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return Map<String, dynamic>.from(rows.first);
  }

  Future> upsertStaffOffline({
    String? id,
    required String tenantActivationId,
    required String username,
    required String passwordHash,
    String role = 'cashier',
    bool canDeleteInvoice = false,
    bool canEditPrice = false,
    bool canViewReports = false,
    String? branchId,
    String? tenantIdForSync,
    bool enqueueForSync = true,
  }) async {
    final db = await database;
    final staffId = (id != null && id.trim().isNotEmpty) ? id.trim() : generateId();
    final now = DateTime.now().toUtc().toIso8601String();

    final row = <String, dynamic>{
      'id': staffId,
      'tenant_activation_id': tenantActivationId,
      'username': username.trim(),
      'password_hash': passwordHash,
      'role': role,
      'can_delete_invoice': canDeleteInvoice ? 1 : 0,
      'can_edit_price': canEditPrice ? 1 : 0,
      'can_view_reports': canViewReports ? 1 : 0,
      'branch_id': branchId,
      'created_at': now,
    };

    await db.transaction((txn) async {
      await txn.insert(
        'tenant_staff',
        row,
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      if (enqueueForSync) {
        await _enqueueWithExecutor(
          txn,
          tableName: 'tenant_staff',
          recordId: staffId,
          payload: row,
          tenantId: tenantIdForSync,
          priority: 30,
        );
      }
    });

    return Map<String, dynamic>.from(row);
  }

  // =========================================================================
  // الفروع (branches)
  // =========================================================================

  Future<List>> getBranches(String tenantId) async {
    final db = await database;
    final rows = await db.query(
      'branches',
      where: 'tenant_id = ?',
      whereArgs: [tenantId],
      orderBy: 'is_main DESC, name_ar ASC',
    );
    return rows.map((r) => Map<String, dynamic>.from(r)).toList();
  }

  Future> upsertBranchOffline({
    String? id,
    required String tenantId,
    required String nameAr,
    String? nameEn,
    String? code,
    String? phone,
    String? address,
    bool isMain = false,
    bool isActive = true,
    bool enqueueForSync = true,
  }) async {
    final db = await database;
    final branchId =
        (id != null && id.trim().isNotEmpty) ? id.trim() : generateId();
    final now = DateTime.now().toUtc().toIso8601String();

    final row = <String, dynamic>{
      'id': branchId,
      'tenant_id': tenantId,
      'name_ar': nameAr.trim(),
      'name_en': nameEn?.trim(),
      'code': code?.trim(),
      'phone': phone?.trim(),
      'address': address?.trim(),
      'is_main': isMain ? 1 : 0,
      'is_active': isActive ? 1 : 0,
      'created_at': now,
      'updated_at': now,
    };

    await db.transaction((txn) async {
      await txn.insert(
        'branches',
        row,
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      if (enqueueForSync) {
        await _enqueueWithExecutor(
          txn,
          tableName: 'branches',
          recordId: branchId,
          payload: row,
          tenantId: tenantId,
          priority: 40,
        );
      }
    });

    return Map<String, dynamic>.from(row);
  }

  // =========================================================================
  // الفواتير وبنودها مع تحديث المخزون (items + branch_stock) ورصيد الشريك
  // =========================================================================

  double _stockDirection(String invoiceType) {
    final t = invoiceType.trim().toLowerCase();
    if (t == 'purchase' || t == 'sale_return') return 1.0;
    return -1.0; // sale / purchase_return
  }

  double _creditBalanceDirection(String invoiceType) {
    final t = invoiceType.trim().toLowerCase();
    if (t == 'sale' || t == 'purchase') return 1.0;
    if (t == 'sale_return' || t == 'purchase_return') return -1.0;
    return 0.0;
  }

  Future<void> _adjustItemAndBranchStock(
    Transaction txn, {
    required String tenantId,
    required String itemId,
    String? branchId,
    required double deltaQty,
    required String now,
    required bool enqueueForSync,
  }) async {
    if (itemId.isEmpty || deltaQty == 0) return;

    await txn.rawUpdate(
      '''
      UPDATE items
      SET current_qty = COALESCE(current_qty, 0) + ?,
          updated_at = ?
      WHERE id = ? AND tenant_id = ?
      ''',
      [deltaQty, now, itemId, tenantId],
    );

    if (enqueueForSync) {
      final itemRows = await txn.query(
        'items',
        where: 'id = ? AND tenant_id = ?',
        whereArgs: [itemId, tenantId],
        limit: 1,
      );
      if (itemRows.isNotEmpty) {
        await _enqueueWithExecutor(
          txn,
          tableName: 'items',
          recordId: itemId,
          payload: Map<String, dynamic>.from(itemRows.first),
          tenantId: tenantId,
          priority: 30,
        );
      }
    }

    if (branchId != null && branchId.isNotEmpty) {
      final stockRows = await txn.query(
        'branch_stock',
        where: 'tenant_id = ? AND branch_id = ? AND item_id = ?',
        whereArgs: [tenantId, branchId, itemId],
        limit: 1,
      );

      Map<String, dynamic> stockRow;
      if (stockRows.isEmpty) {
        final newStockId = generateId();
        stockRow = <String, dynamic>{
          'id': newStockId,
          'tenant_id': tenantId,
          'branch_id': branchId,
          'item_id': itemId,
          'qty': deltaQty,
          'updated_at': now,
        };
        await txn.insert(
          'branch_stock',
          stockRow,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      } else {
        final current = Map<String, dynamic>.from(stockRows.first);
        final newQty = _toDouble(current['qty']) + deltaQty;
        stockRow = <String, dynamic>{
          ...current,
          'qty': newQty,
          'updated_at': now,
        };
        await txn.update(
          'branch_stock',
          {'qty': newQty, 'updated_at': now},
          where: 'id = ?',
          whereArgs: [current['id']],
        );
      }

      if (enqueueForSync) {
        await _enqueueWithExecutor(
          txn,
          tableName: 'branch_stock',
          recordId: stockRow['id'].toString(),
          payload: stockRow,
          tenantId: tenantId,
          priority: 25,
        );
      }
    }
  }

  Future> saveInvoiceWithLines({
    String? invoiceId,
    required String tenantId,
    String? partnerId,
    String? branchId,
    required String invoiceType,
    String paymentMethod = 'cash',
    String? invoiceDate,
    required List> lines, // [{item_id, qty, unit_price}]
    bool enqueueForSync = true,
  }) async {
    final db = await database;
    final id = (invoiceId != null && invoiceId.trim().isNotEmpty)
        ? invoiceId.trim()
        : generateId();
    final now = DateTime.now().toUtc().toIso8601String();
    final dateStr = invoiceDate ?? now;
    final normalizedMethod = paymentMethod.trim().toLowerCase();

    final normalizedLines = >[];
    double totalAmount = 0.0;

    for (final line in lines) {
      final qty = _toDouble(line['qty']);
      final unitPrice = _toDouble(line['unit_price']);
      final lineTotal = line.containsKey('line_total')
          ? _toDouble(line['line_total'])
          : qty * unitPrice;
      totalAmount += lineTotal;

      final lineId = (line['id'] != null && line['id'].toString().trim().isNotEmpty)
          ? line['id'].toString().trim()
          : generateId();

      normalizedLines.add(<String, dynamic>{
        'id': lineId,
        'invoice_id': id,
        'item_id': line['item_id']?.toString(),
        'qty': qty,
        'unit_price': unitPrice,
        'line_total': lineTotal,
      });
    }

    final invoiceRow = <String, dynamic>{
      'id': id,
      'tenant_id': tenantId,
      'partner_id': (partnerId != null && partnerId.isNotEmpty) ? partnerId : null,
      'branch_id': (branchId != null && branchId.isNotEmpty) ? branchId : null,
      'invoice_type': invoiceType.trim().toLowerCase(),
      'payment_method': normalizedMethod,
      'total_amount': totalAmount,
      'invoice_date': dateStr,
    };

    await db.transaction((txn) async {
      // عكس أثر الفاتورة السابقة إن كانت تُعدَّل حتى لا يتضاعف المخزون أو الرصيد
      final existingInvoices = await txn.query(
        'invoices',
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );

      if (existingInvoices.isNotEmpty) {
        final prev = Map<String, dynamic>.from(existingInvoices.first);
        final prevType = prev['invoice_type']?.toString() ?? 'sale';
        final prevBranch = prev['branch_id']?.toString();
        final prevPartner = prev['partner_id']?.toString();
        final prevMethod = (prev['payment_method']?.toString() ?? '').toLowerCase();
        final prevTotal = _toDouble(prev['total_amount']);

        final prevLines = await txn.query(
          'invoice_items',
          where: 'invoice_id = ?',
          whereArgs: [id],
        );
        for (final oldLine in prevLines) {
          final oldItemId = oldLine['item_id']?.toString() ?? '';
          final oldQty = _toDouble(oldLine['qty']);
          await _adjustItemAndBranchStock(
            txn,
            tenantId: tenantId,
            itemId: oldItemId,
            branchId: prevBranch,
            deltaQty: -_stockDirection(prevType) * oldQty,
            now: now,
            enqueueForSync: enqueueForSync,
          );
        }

        if (prevPartner != null && prevPartner.isNotEmpty && prevMethod == 'credit') {
          await txn.rawUpdate(
            'UPDATE partners SET balance = COALESCE(balance, 0) + ? WHERE id = ? AND tenant_id = ?',
            [-_creditBalanceDirection(prevType) * prevTotal, prevPartner, tenantId],
          );
        }

        await txn.delete(
          'invoice_items',
          where: 'invoice_id = ?',
          whereArgs: [id],
        );
      }

      // حفظ الفاتورة الجديدة
      await txn.insert(
        'invoices',
        invoiceRow,
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

      if (enqueueForSync) {
        await _enqueueWithExecutor(
          txn,
          tableName: 'invoices',
          recordId: id,
          payload: invoiceRow,
          tenantId: tenantId,
          priority: 20,
        );
      }

      // حفظ البنود وتحديث المخزون
      final dir = _stockDirection(invoiceType);
      for (final line in normalizedLines) {
        await txn.insert(
          'invoice_items',
          line,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );

        final itemId = line['item_id']?.toString() ?? '';
        final qty = _toDouble(line['qty']);
        await _adjustItemAndBranchStock(
          txn,
          tenantId: tenantId,
          itemId: itemId,
          branchId: branchId,
          deltaQty: dir * qty,
          now: now,
          enqueueForSync: enqueueForSync,
        );

        if (enqueueForSync) {
          await _enqueueWithExecutor(
            txn,
            tableName: 'invoice_items',
            recordId: line['id'].toString(),
            payload: line,
            tenantId: tenantId,
            priority: 10,
          );
        }
      }

      // تحديث رصيد الشريك إذا كانت الفاتورة آجلة (credit)
      if (partnerId != null &&
          partnerId.isNotEmpty &&
          normalizedMethod == 'credit') {
        final balanceDelta = _creditBalanceDirection(invoiceType) * totalAmount;
        await txn.rawUpdate(
          'UPDATE partners SET balance = COALESCE(balance, 0) + ? WHERE id = ? AND tenant_id = ?',
          [balanceDelta, partnerId, tenantId],
        );

        if (enqueueForSync) {
          final partnerRows = await txn.query(
            'partners',
            where: 'id = ? AND tenant_id = ?',
            whereArgs: [partnerId, tenantId],
            limit: 1,
          );
          if (partnerRows.isNotEmpty) {
            await _enqueueWithExecutor(
              txn,
              tableName: 'partners',
              recordId: partnerId,
              payload: Map<String, dynamic>.from(partnerRows.first),
              tenantId: tenantId,
              priority: 30,
            );
          }
        }
      }
    });

    return {
      'invoice': invoiceRow,
      'lines': normalizedLines,
    };
  }

  // =========================================================================
  // السندات المحلية (vouchers - غير مربوطة بـ Supabase حتى إنشاء الجدول)
  // =========================================================================

  Future<List>> getVouchers(String tenantId) async {
    final db = await database;
    final rows = await db.query(
      'vouchers',
      where: 'tenant_id = ?',
      whereArgs: [tenantId],
      orderBy: 'created_at DESC',
    );
    return rows.map((r) => Map<String, dynamic>.from(r)).toList();
  }

  Future<void> close() async {
    final db = _db;
    if (db == null) return;
    if (db.isOpen) {
      await db.close();
    }
    _db = null;
  }
}
