import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

class LocalDatabase {
  LocalDatabase._();

  static final LocalDatabase instance = LocalDatabase._();

  static const String _dbName = 'onyx_nebras_erp_v5.db';
  static const int _dbVersion = 5;

  Database? _db;
  Future<Database>? _opening;

  static final Random _rng = Random.secure();

  static String generateId() {
    final nowMicros = DateTime.now().toUtc().microsecondsSinceEpoch;
    final randHex = List<int>.generate(12, (_) => _rng.nextInt(16))
        .map((n) => n.toRadixString(16))
        .join();
    return 'onx_${nowMicros}_$randHex';
  }

  Future<Database> get database async {
    final existing = _db;
    if (existing != null && existing.isOpen) return existing;

    final pending = _opening;
    if (pending != null) return pending;

    final future = _openDatabase();
    _opening = future;
    try {
      final db = await future;
      _db = db;
      return db;
    } finally {
      _opening = null;
    }
  }

  Future<Database> _openDatabase() async {
    final baseDir = await getDatabasesPath();
    final dbPath = p.join(baseDir, _dbName);

    return openDatabase(
      dbPath,
      version: _dbVersion,
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = ON;');
      },
      onCreate: (db, version) async {
        await _createSchema(db);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        await _createSchema(db);
      },
    );
  }

  Future<void> _createSchema(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS erp_activations (
        id TEXT PRIMARY KEY,
        tenant_id TEXT,
        device_hwid TEXT NOT NULL,
        license_serial TEXT NOT NULL,
        platform TEXT NOT NULL DEFAULT 'windows',
        sector_id TEXT,
        status TEXT NOT NULL DEFAULT 'active',
        expires_at TEXT,
        is_verified_by_owner INTEGER NOT NULL DEFAULT 0,
        company_name TEXT,
        updated_at TEXT NOT NULL
      );
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS tenants (
        id TEXT PRIMARY KEY,
        company_name TEXT NOT NULL,
        sector_id TEXT,
        status TEXT NOT NULL DEFAULT 'active',
        updated_at TEXT NOT NULL
      );
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS branches (
        id TEXT PRIMARY KEY,
        tenant_id TEXT NOT NULL,
        name_ar TEXT NOT NULL,
        code TEXT,
        phone TEXT,
        is_main INTEGER NOT NULL DEFAULT 0,
        updated_at TEXT NOT NULL
      );
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS tenant_staff (
        id TEXT PRIMARY KEY,
        tenant_activation_id TEXT NOT NULL,
        tenant_id TEXT,
        branch_id TEXT,
        username TEXT NOT NULL,
        password_hash TEXT NOT NULL,
        role TEXT NOT NULL DEFAULT 'cashier',
        can_delete_invoice INTEGER NOT NULL DEFAULT 0,
        can_edit_price INTEGER NOT NULL DEFAULT 0,
        can_view_reports INTEGER NOT NULL DEFAULT 0,
        updated_at TEXT NOT NULL
      );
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
        cost_price REAL NOT NULL DEFAULT 0,
        sale_price REAL NOT NULL DEFAULT 0,
        current_qty REAL NOT NULL DEFAULT 0,
        reorder_level REAL NOT NULL DEFAULT 0,
        expiry_date TEXT,
        updated_at TEXT NOT NULL
      );
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS partners (
        id TEXT PRIMARY KEY,
        tenant_id TEXT NOT NULL,
        partner_type TEXT NOT NULL DEFAULT 'customer',
        name_ar TEXT NOT NULL,
        name_en TEXT,
        phone TEXT,
        balance REAL NOT NULL DEFAULT 0,
        updated_at TEXT NOT NULL
      );
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS invoices (
        id TEXT PRIMARY KEY,
        tenant_id TEXT NOT NULL,
        branch_id TEXT,
        partner_id TEXT,
        invoice_type TEXT NOT NULL DEFAULT 'sale',
        payment_method TEXT NOT NULL DEFAULT 'cash',
        total_amount REAL NOT NULL DEFAULT 0,
        invoice_date TEXT NOT NULL,
        updated_at TEXT NOT NULL
      );
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS invoice_lines (
        id TEXT PRIMARY KEY,
        invoice_id TEXT NOT NULL,
        tenant_id TEXT NOT NULL,
        item_id TEXT NOT NULL,
        qty REAL NOT NULL DEFAULT 0,
        unit_price REAL NOT NULL DEFAULT 0,
        line_total REAL NOT NULL DEFAULT 0,
        updated_at TEXT NOT NULL
      );
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS sync_queue (
        id TEXT PRIMARY KEY,
        tenant_id TEXT,
        table_name TEXT NOT NULL,
        record_id TEXT NOT NULL,
        payload_json TEXT NOT NULL,
        priority INTEGER NOT NULL DEFAULT 50,
        retry_count INTEGER NOT NULL DEFAULT 0,
        last_error TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      );
    ''');

    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_items_tenant_name ON items(tenant_id, name_ar);',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_partners_tenant_name ON partners(tenant_id, name_ar);',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_invoices_tenant_date ON invoices(tenant_id, invoice_date);',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_sync_queue_prio ON sync_queue(priority ASC, created_at ASC);',
    );
  }

  // ---------------------------------------------------------------------------
  // التفعيل المحلي
  // ---------------------------------------------------------------------------

  Future?> getSavedActivationRecord() async {
    final db = await database;
    final rows = await db.query(
      'erp_activations',
      orderBy: 'updated_at DESC',
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return Map<String, dynamic>.from(rows.first);
  }

  Future<void> saveActivationRecord(Map<String, dynamic> act) async {
    final db = await database;
    final now = DateTime.now().toUtc().toIso8601String();
    final id = (act['id'] ?? '').toString().trim().isNotEmpty
        ? act['id'].toString().trim()
        : 'act_local';

    final row = <String, dynamic>{
      'id': id,
      'tenant_id': act['tenant_id']?.toString(),
      'device_hwid': (act['device_hwid'] ?? '').toString().trim().toUpperCase(),
      'license_serial':
          (act['license_serial'] ?? '').toString().trim().toUpperCase(),
      'platform': (act['platform'] ?? 'windows').toString().trim().toLowerCase(),
      'sector_id': act['sector_id']?.toString(),
      'status': (act['status'] ?? 'active').toString().trim().toLowerCase(),
      'expires_at': act['expires_at']?.toString(),
      'is_verified_by_owner': _boolToInt(act['is_verified_by_owner']),
      'company_name': act['company_name']?.toString(),
      'updated_at': act['updated_at']?.toString() ?? now,
    };

    await db.insert(
      'erp_activations',
      row,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  // ---------------------------------------------------------------------------
  // الفروع والموظفون
  // ---------------------------------------------------------------------------

  Future<List>> getBranches(String tenantId) async {
    final db = await database;
    final rows = await db.query(
      'branches',
      where: 'tenant_id = ?',
      whereArgs: [tenantId],
      orderBy: 'is_main DESC, name_ar ASC',
    );
    return rows.map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future> upsertBranchOffline({
    String? id,
    required String tenantId,
    required String nameAr,
    String? code,
    String? phone,
    bool isMain = false,
    bool enqueueForSync = true,
  }) async {
    final db = await database;
    final branchId = (id != null && id.trim().isNotEmpty) ? id.trim() : generateId();
    final now = DateTime.now().toUtc().toIso8601String();

    final row = <String, dynamic>{
      'id': branchId,
      'tenant_id': tenantId,
      'name_ar': nameAr.trim(),
      'code': code?.trim(),
      'phone': phone?.trim(),
      'is_main': isMain ? 1 : 0,
      'updated_at': now,
    };

    await db.insert(
      'branches',
      row,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );

    if (enqueueForSync) {
      await enqueueSyncItem(
        tableName: 'branches',
        recordId: branchId,
        payload: row,
        tenantId: tenantId,
        priority: 20,
      );
    }
    return row;
  }

  Future<List>> getStaffList(String activationId) async {
    final db = await database;
    final rows = await db.query(
      'tenant_staff',
      where: 'tenant_activation_id = ?',
      whereArgs: [activationId],
      orderBy: 'username ASC',
    );
    return rows.map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future?> findStaffByUsername(
    String activationId,
    String username,
  ) async {
    final db = await database;
    final rows = await db.query(
      'tenant_staff',
      where: 'tenant_activation_id = ? AND LOWER(username) = LOWER(?)',
      whereArgs: [activationId, username.trim()],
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
      'tenant_id': tenantIdForSync,
      'branch_id': branchId,
      'username': username.trim(),
      'password_hash': passwordHash,
      'role': role.trim().toLowerCase(),
      'can_delete_invoice': canDeleteInvoice ? 1 : 0,
      'can_edit_price': canEditPrice ? 1 : 0,
      'can_view_reports': canViewReports ? 1 : 0,
      'updated_at': now,
    };

    await db.insert(
      'tenant_staff',
      row,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );

    if (enqueueForSync) {
      await enqueueSyncItem(
        tableName: 'tenant_staff',
        recordId: staffId,
        payload: row,
        tenantId: tenantIdForSync,
        priority: 25,
      );
    }
    return row;
  }

  // ---------------------------------------------------------------------------
  // الفواتير وتحديث المخزون والأرصدة ذرياً
  // ---------------------------------------------------------------------------

  Future> saveInvoiceWithLines({
    required String tenantId,
    String? partnerId,
    String? branchId,
    required String invoiceType,
    required String paymentMethod,
    required List> lines,
    bool enqueueForSync = true,
  }) async {
    final db = await database;
    final invoiceId = generateId();
    final now = DateTime.now().toUtc().toIso8601String();
    final type = invoiceType.trim().toLowerCase();
    final method = paymentMethod.trim().toLowerCase();

    double invoiceTotal = 0.0;
    final normalizedLines = >[];

    for (final raw in lines) {
      final itemId = (raw['item_id'] ?? '').toString().trim();
      if (itemId.isEmpty) continue;
      final qty = _toDouble(raw['qty']);
      final unitPrice = _toDouble(raw['unit_price']);
      if (qty <= 0) continue;
      final lineTotal = qty * unitPrice;
      invoiceTotal += lineTotal;

      normalizedLines.add({
        'id': generateId(),
        'invoice_id': invoiceId,
        'tenant_id': tenantId,
        'item_id': itemId,
        'qty': qty,
        'unit_price': unitPrice,
        'line_total': lineTotal,
        'updated_at': now,
      });
    }

    final invoiceRow = <String, dynamic>{
      'id': invoiceId,
      'tenant_id': tenantId,
      'branch_id': branchId,
      'partner_id': partnerId,
      'invoice_type': type,
      'payment_method': method,
      'total_amount': invoiceTotal,
      'invoice_date': now,
      'updated_at': now,
    };

    // اتجاه المخزون: + للمشتريات ومرتجع البيع، - للمبيعات ومرتجع الشراء
    final double qtySign = (type == 'purchase' || type == 'sale_return')
        ? 1.0
        : -1.0;

    await db.transaction((txn) async {
      await txn.insert(
        'invoices',
        invoiceRow,
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

      for (final line in normalizedLines) {
        await txn.insert(
          'invoice_lines',
          line,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );

        final itemId = line['item_id'].toString();
        final deltaQty = _toDouble(line['qty']) * qtySign;
        await txn.rawUpdate(
          'UPDATE items SET current_qty = COALESCE(current_qty, 0) + ?, updated_at = ? WHERE id = ? AND tenant_id = ?',
          [deltaQty, now, itemId, tenantId],
        );
      }

      if (method == 'credit' && partnerId != null && partnerId.trim().isNotEmpty) {
        // المبيعات/مرتجع الشراء تزيد رصيد العميل؛ المشتريات/مرتجع البيع تنقصه
        final double balSign = (type == 'sale' || type == 'purchase_return')
            ? 1.0
            : -1.0;
        await txn.rawUpdate(
          'UPDATE partners SET balance = COALESCE(balance, 0) + ? WHERE id = ? AND tenant_id = ?',
          [invoiceTotal * balSign, partnerId.trim(), tenantId],
        );
      }
    });

    if (enqueueForSync) {
      await enqueueSyncItem(
        tableName: 'invoices',
        recordId: invoiceId,
        payload: invoiceRow,
        tenantId: tenantId,
        priority: 10,
      );
      for (final line in normalizedLines) {
        await enqueueSyncItem(
          tableName: 'invoice_lines',
          recordId: line['id'].toString(),
          payload: line,
          tenantId: tenantId,
          priority: 15,
        );
      }
    }

    return invoiceRow;
  }

  // ---------------------------------------------------------------------------
  // طابور المزامنة والدمج القادم من السحابة
  // ---------------------------------------------------------------------------

  Future<void> enqueueSyncItem({
    required String tableName,
    required String recordId,
    required Map<String, dynamic> payload,
    String? tenantId,
    int priority = 50,
  }) async {
    final db = await database;
    final now = DateTime.now().toUtc().toIso8601String();
    final queueId = '${tableName}_$recordId';

    await db.insert(
      'sync_queue',
      {
        'id': queueId,
        'tenant_id': tenantId,
        'table_name': tableName,
        'record_id': recordId,
        'payload_json': jsonEncode(payload),
        'priority': priority,
        'retry_count': 0,
        'last_error': null,
        'created_at': now,
        'updated_at': now,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<int> getPendingSyncCount() async {
    final db = await database;
    final rows = await db.rawQuery('SELECT COUNT(*) AS cnt FROM sync_queue;');
    if (rows.isEmpty) return 0;
    return (rows.first['cnt'] as num?)?.toInt() ?? 0;
  }

  Future<List>> getPendingSyncBatch({int limit = 50}) async {
    final db = await database;
    final rows = await db.query(
      'sync_queue',
      orderBy: 'priority ASC, created_at ASC',
      limit: limit,
    );
    return rows.map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<void> removeSyncQueueItem(String queueId) async {
    final db = await database;
    await db.delete('sync_queue', where: 'id = ?', whereArgs: [queueId]);
  }

  Future<void> markSyncQueueError(String queueId, String error) async {
    final db = await database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.rawUpdate(
      'UPDATE sync_queue SET retry_count = COALESCE(retry_count, 0) + 1, last_error = ?, updated_at = ? WHERE id = ?',
      [error, now, queueId],
    );
  }

  Future<void> upsertRowFromRemote(
    String tableName,
    Map<String, dynamic> row,
  ) async {
    final db = await database;
    const allowedTables = <String>{
      'tenants',
      'branches',
      'tenant_staff',
      'items',
      'partners',
      'invoices',
      'invoice_lines',
      'erp_activations',
    };
    if (!allowedTables.contains(tableName)) return;

    final copy = Map<String, dynamic>.from(row);
    copy.putIfAbsent(
      'updated_at',
      () => DateTime.now().toUtc().toIso8601String(),
    );
    await db.insert(
      tableName,
      copy,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  static double _toDouble(dynamic value) {
    if (value == null) return 0.0;
    if (value is num) return value.toDouble();
    return double.tryParse(value.toString().trim()) ?? 0.0;
  }

  static int _boolToInt(dynamic value) {
    if (value is bool) return value ? 1 : 0;
    if (value is num) return value != 0 ? 1 : 0;
    final s = value?.toString().trim().toLowerCase() ?? '';
    return (s == 'true' || s == '1' || s == 'yes') ? 1 : 0;
  }
}
