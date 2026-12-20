import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class LocalDatabase {
  LocalDatabase._();
  static final LocalDatabase instance = LocalDatabase._();

  static const String _dbFileName = 'onyx_nebras_erp.db';
  static const int _dbVersion = 2;

  Database? _db;
  String? _dbPath;
  final Random _secureRandom = Random.secure();

  Future<Database> get database async {
    if (_db != null && _db!.isOpen) return _db!;
    await init();
    return _db!;
  }

  /// تهيئة SQLite للويندوز والأندرويد وإنشاء/ترقية الجداول
  Future<void> init() async {
    if (_db != null && _db!.isOpen) return;

    if (!kIsWeb &&
        (Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    }

    final supportDir = await getApplicationSupportDirectory();
    if (!await supportDir.exists()) {
      await supportDir.create(recursive: true);
    }

    _dbPath = p.join(supportDir.path, _dbFileName);

    _db = await openDatabase(
      _dbPath!,
      version: _dbVersion,
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = ON;');
      },
      onCreate: (db, version) async {
        await _createSchema(db);
        await _upgradeToV2(db);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await _upgradeToV2(db);
        }
      },
    );
  }

  Future<void> _createSchema(Database db) async {
    // 1. حفظ التفعيل محلياً للعمل أوفلاين بدون طلب السريال كل مرة
    await db.execute('''
      CREATE TABLE IF NOT EXISTS local_activation (
        id TEXT PRIMARY KEY,
        payload_json TEXT NOT NULL,
        saved_at TEXT NOT NULL
      );
    ''');

    // 2. بيانات عامة (مثل وقت آخر مزامنة، الوضع الداكن، اللغة، والفرع النشط)
    await db.execute('''
      CREATE TABLE IF NOT EXISTS local_meta (
        meta_key TEXT PRIMARY KEY,
        meta_value TEXT NOT NULL
      );
    ''');

    // 3. طابور المزامنة للأوفلاين (Outbox)
    await db.execute('''
      CREATE TABLE IF NOT EXISTS sync_queue (
        queue_id INTEGER PRIMARY KEY AUTOINCREMENT,
        table_name TEXT NOT NULL,
        record_id TEXT NOT NULL,
        operation TEXT NOT NULL CHECK (operation IN ('upsert', 'delete')),
        payload_json TEXT,
        attempts INTEGER NOT NULL DEFAULT 0,
        last_error TEXT,
        created_at TEXT NOT NULL,
        UNIQUE(table_name, record_id)
      );
    ''');

    // 4. صلاحيات المدير والكاشير (مطابق لـ public.tenant_staff)
    await db.execute('''
      CREATE TABLE IF NOT EXISTS tenant_staff (
        id TEXT PRIMARY KEY,
        tenant_activation_id TEXT NOT NULL,
        username TEXT NOT NULL,
        password_hash TEXT NOT NULL,
        role TEXT NOT NULL CHECK (role IN ('manager', 'cashier')),
        can_delete_invoice INTEGER NOT NULL DEFAULT 0,
        can_edit_price INTEGER NOT NULL DEFAULT 0,
        can_view_reports INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL
      );
    ''');

    // 5. مجموعات الأصناف (مطابق لـ public.item_groups)
    await db.execute('''
      CREATE TABLE IF NOT EXISTS item_groups (
        id TEXT PRIMARY KEY,
        tenant_id TEXT NOT NULL,
        name_ar TEXT NOT NULL
      );
    ''');

    // 6. الأصناف (مطابق لـ public.items)
    await db.execute('''
      CREATE TABLE IF NOT EXISTS items (
        id TEXT PRIMARY KEY,
        tenant_id TEXT NOT NULL,
        group_id TEXT,
        sub_department TEXT,
        barcode TEXT,
        name_ar TEXT NOT NULL,
        cost_price REAL NOT NULL DEFAULT 0,
        sale_price REAL NOT NULL DEFAULT 0,
        current_qty REAL NOT NULL DEFAULT 0,
        reorder_level REAL NOT NULL DEFAULT 5,
        expiry_date TEXT,
        updated_at TEXT NOT NULL
      );
    ''');

    // 7. الموردون والعملاء (مطابق لـ public.partners)
    await db.execute('''
      CREATE TABLE IF NOT EXISTS partners (
        id TEXT PRIMARY KEY,
        tenant_id TEXT NOT NULL,
        partner_type TEXT NOT NULL CHECK (partner_type IN ('supplier', 'customer')),
        name_ar TEXT NOT NULL,
        phone TEXT,
        balance REAL NOT NULL DEFAULT 0
      );
    ''');

    // 8. الفواتير (مطابق لـ public.invoices)
    await db.execute('''
      CREATE TABLE IF NOT EXISTS invoices (
        id TEXT PRIMARY KEY,
        tenant_id TEXT NOT NULL,
        partner_id TEXT,
        invoice_type TEXT NOT NULL CHECK (invoice_type IN ('sale', 'purchase', 'stock_in', 'stock_out')),
        payment_method TEXT NOT NULL DEFAULT 'cash' CHECK (payment_method IN ('cash', 'credit', 'visa', 'mastercard')),
        total_amount REAL NOT NULL DEFAULT 0,
        invoice_date TEXT NOT NULL
      );
    ''');

    // 9. تفاصيل الفواتير (مطابق لـ public.invoice_items)
    await db.execute('''
      CREATE TABLE IF NOT EXISTS invoice_items (
        id TEXT PRIMARY KEY,
        invoice_id TEXT NOT NULL,
        item_id TEXT NOT NULL,
        qty REAL NOT NULL,
        unit_price REAL NOT NULL,
        line_total REAL NOT NULL,
        FOREIGN KEY (invoice_id) REFERENCES invoices(id) ON DELETE CASCADE,
        FOREIGN KEY (item_id) REFERENCES items(id) ON DELETE RESTRICT
      );
    ''');

    // فهارس تسريع البحث والتقارير المتقاطعة
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_items_barcode ON items(barcode);',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_items_group ON items(group_id);',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_invoices_date ON invoices(invoice_date);',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_invoices_partner ON invoices(partner_id);',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_inv_items_invoice ON invoice_items(invoice_id);',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_inv_items_item ON invoice_items(item_id);',
    );
  }

  Future<void> _addColumnIfMissing(
    Database db,
    String tableName,
    String columnName,
    String columnDefinition,
  ) async {
    final info = await db.rawQuery('PRAGMA table_info($tableName);');
    final exists = info.any((col) => col['name'] == columnName);
    if (!exists) {
      await db.execute(
        'ALTER TABLE $tableName ADD COLUMN $columnName $columnDefinition;',
      );
    }
  }

  /// ترقية الإصدار 2: تعدد الفروع + مخزون لكل فرع + حقول الاسم الإنجليزي
  Future<void> _upgradeToV2(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS branches (
        id TEXT PRIMARY KEY,
        tenant_id TEXT NOT NULL,
        name_ar TEXT NOT NULL,
        name_en TEXT,
        code TEXT,
        phone TEXT,
        address TEXT,
        is_main INTEGER NOT NULL DEFAULT 0,
        is_active INTEGER NOT NULL DEFAULT 1,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      );
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS branch_stock (
        id TEXT PRIMARY KEY,
        tenant_id TEXT NOT NULL,
        branch_id TEXT NOT NULL,
        item_id TEXT NOT NULL,
        qty REAL NOT NULL DEFAULT 0,
        updated_at TEXT NOT NULL,
        UNIQUE(branch_id, item_id),
        FOREIGN KEY (branch_id) REFERENCES branches(id) ON DELETE CASCADE,
        FOREIGN KEY (item_id) REFERENCES items(id) ON DELETE CASCADE
      );
    ''');

    await _addColumnIfMissing(db, 'tenant_staff', 'branch_id', 'TEXT');
    await _addColumnIfMissing(db, 'invoices', 'branch_id', 'TEXT');
    await _addColumnIfMissing(db, 'item_groups', 'name_en', 'TEXT');
    await _addColumnIfMissing(db, 'items', 'name_en', 'TEXT');
    await _addColumnIfMissing(db, 'partners', 'name_en', 'TEXT');

    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_branches_tenant ON branches(tenant_id);',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_branch_stock_tenant ON branch_stock(tenant_id);',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_branch_stock_branch ON branch_stock(branch_id);',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_invoices_branch ON invoices(branch_id);',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_staff_branch ON tenant_staff(branch_id);',
    );
  }

  /// توليد معرّف UUID v4 متوافق مع أعمدة UUID في PostgreSQL/Supabase
  String generateUuidV4() {
    final bytes = List<int>.generate(16, (_) => _secureRandom.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-'
        '${hex.substring(20, 32)}';
  }

  // ==========================================================
  // حفظ واسترجاع التفعيل والإعدادات المحلية
  // ==========================================================
  Future<void> saveActivationRecord(Map<String, dynamic> record) async {
    final db = await database;
    final id = record['id']?.toString() ?? 'current';
    await db.delete('local_activation');
    await db.insert('local_activation', {
      'id': id,
      'payload_json': jsonEncode(record),
      'saved_at': DateTime.now().toUtc().toIso8601String(),
    });
  }

  Future?> getSavedActivationRecord() async {
    final db = await database;
    final rows = await db.query('local_activation', limit: 1);
    if (rows.isEmpty) return null;
    final raw = rows.first['payload_json'] as String?;
    if (raw == null || raw.isEmpty) return null;
    return jsonDecode(raw) as Map<String, dynamic>;
  }

  Future<void> clearActivationRecord() async {
    final db = await database;
    await db.delete('local_activation');
  }

  Future<void> setMeta(String key, String value) async {
    final db = await database;
    await db.insert(
      'local_meta',
      {'meta_key': key, 'meta_value': value},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<String?> getMeta(String key) async {
    final db = await database;
    final rows = await db.query(
      'local_meta',
      where: 'meta_key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first['meta_value'] as String?;
  }

  // ==========================================================
  // تحويل السجلات المنطقية (bool <-> int 0/1)
  // ==========================================================
  static bool toBool(dynamic value) =>
      value == true || value == 1 || value == '1';

  static Map<String, dynamic> staffRowToDartMap(Map<String, dynamic> row) {
    return {
      ...row,
      'can_delete_invoice': toBool(row['can_delete_invoice']),
      'can_edit_price': toBool(row['can_edit_price']),
      'can_view_reports': toBool(row['can_view_reports']),
    };
  }

  static Map<String, dynamic> staffRemoteToSqlite(Map<String, dynamic> row) {
    return {
      'id': row['id'] as String,
      'tenant_activation_id': row['tenant_activation_id'] as String,
      'username': row['username'] as String,
      'password_hash': row['password_hash'] as String,
      'role': row['role'] as String,
      'can_delete_invoice': toBool(row['can_delete_invoice']) ? 1 : 0,
      'can_edit_price': toBool(row['can_edit_price']) ? 1 : 0,
      'can_view_reports': toBool(row['can_view_reports']) ? 1 : 0,
      'branch_id': row['branch_id'] as String?,
      'created_at': row['created_at']?.toString() ??
          DateTime.now().toUtc().toIso8601String(),
    };
  }

  static Map<String, dynamic> branchRowToDartMap(Map<String, dynamic> row) {
    return {
      ...row,
      'is_main': toBool(row['is_main']),
      'is_active': toBool(row['is_active']),
    };
  }

  static Map<String, dynamic> branchRemoteToSqlite(Map<String, dynamic> row) {
    final nowIso = DateTime.now().toUtc().toIso8601String();
    return {
      'id': row['id'] as String,
      'tenant_id': row['tenant_id'] as String,
      'name_ar': row['name_ar'] as String,
      'name_en': row['name_en'] as String?,
      'code': row['code'] as String?,
      'phone': row['phone'] as String?,
      'address': row['address'] as String?,
      'is_main': toBool(row['is_main']) ? 1 : 0,
      'is_active': toBool(row['is_active']) ? 1 : 0,
      'created_at': row['created_at']?.toString() ?? nowIso,
      'updated_at': row['updated_at']?.toString() ?? nowIso,
    };
  }

  // ==========================================================
  // إدارة طابور المزامنة (Sync Outbox)
  // ==========================================================
  Future<void> enqueueSync({
    required DatabaseExecutor executor,
    required String tableName,
    required String recordId,
    required String operation, // 'upsert' أو 'delete'
    Map<String, dynamic>? payload,
  }) async {
    await executor.insert(
      'sync_queue',
      {
        'table_name': tableName,
        'record_id': recordId,
        'operation': operation,
        'payload_json': payload == null ? null : jsonEncode(payload),
        'attempts': 0,
        'last_error': null,
        'created_at': DateTime.now().toUtc().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<int> getPendingSyncCount() async {
    final db = await database;
    final res = await db.rawQuery('SELECT COUNT(*) AS cnt FROM sync_queue');
    return Sqflite.firstIntValue(res) ?? 0;
  }

  Future<List>> getPendingSyncItems() async {
    final db = await database;
    return db.query('sync_queue', orderBy: 'queue_id ASC');
  }

  Future<Set<String>> getPendingRecordKeys(String tableName) async {
    final db = await database;
    final rows = await db.query(
      'sync_queue',
      columns: ['record_id'],
      where: 'table_name = ?',
      whereArgs: [tableName],
    );
    return rows.map((r) => r['record_id'] as String).toSet();
  }

  Future<void> removeSyncItem(int queueId) async {
    final db = await database;
    await db.delete('sync_queue', where: 'queue_id = ?', whereArgs: [queueId]);
  }

  Future<void> markSyncError(int queueId, String error) async {
    final db = await database;
    await db.rawUpdate(
      '''
      UPDATE sync_queue
      SET attempts = attempts + 1, last_error = ?
      WHERE queue_id = ?
      ''',
      [error, queueId],
    );
  }

  // ==========================================================
  // عمليات الموظفين (الدخول وإنشاء الحسابات أوفلاين)
  // ==========================================================
  Future<List>> getStaffList(String tenantId) async {
    final db = await database;
    final rows = await db.query(
      'tenant_staff',
      where: 'tenant_activation_id = ?',
      whereArgs: [tenantId],
      orderBy: 'created_at ASC',
    );
    return rows.map(staffRowToDartMap).toList();
  }

  Future?> findStaffByUsername(
    String tenantId,
    String username,
  ) async {
    final db = await database;
    final rows = await db.query(
      'tenant_staff',
      where: 'tenant_activation_id = ? AND LOWER(username) = ?',
      whereArgs: [tenantId, username.trim().toLowerCase()],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return staffRowToDartMap(rows.first);
  }

  Future> upsertStaffOffline({
    String? id,
    required String tenantActivationId,
    required String username,
    required String passwordHash,
    required String role,
    required bool canDeleteInvoice,
    required bool canEditPrice,
    required bool canViewReports,
    String? branchId,
  }) async {
    final db = await database;
    final recordId = id ?? generateUuidV4();
    final createdAt = DateTime.now().toUtc().toIso8601String();
    final isManager = role == 'manager';

    final sqliteRow = {
      'id': recordId,
      'tenant_activation_id': tenantActivationId,
      'username': username.trim(),
      'password_hash': passwordHash,
      'role': role,
      'can_delete_invoice': (isManager || canDeleteInvoice) ? 1 : 0,
      'can_edit_price': (isManager || canEditPrice) ? 1 : 0,
      'can_view_reports': (isManager || canViewReports) ? 1 : 0,
      'branch_id': branchId,
      'created_at': createdAt,
    };

    final remotePayload = staffRowToDartMap(sqliteRow);

    await db.transaction((txn) async {
      await txn.insert(
        'tenant_staff',
        sqliteRow,
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await enqueueSync(
        executor: txn,
        tableName: 'tenant_staff',
        recordId: recordId,
        operation: 'upsert',
        payload: remotePayload,
      );
    });

    return remotePayload;
  }

  Future<void> deleteStaffOffline(String staffId) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete('tenant_staff', where: 'id = ?', whereArgs: [staffId]);
      await enqueueSync(
        executor: txn,
        tableName: 'tenant_staff',
        recordId: staffId,
        operation: 'delete',
      );
    });
  }

  // ==========================================================
  // عمليات إدارة الفروع ومخزون كل فرع
  // ==========================================================
  Future<List>> getBranches(
    String tenantId, {
    bool onlyActive = false,
  }) async {
    final db = await database;
    final rows = await db.query(
      'branches',
      where: onlyActive ? 'tenant_id = ? AND is_active = 1' : 'tenant_id = ?',
      whereArgs: [tenantId],
      orderBy: 'is_main DESC, created_at ASC',
    );
    return rows.map(branchRowToDartMap).toList();
  }

  Future> upsertBranchOffline({
    String? id,
    required String tenantId,
    required String nameAr,
    String? nameEn,
    String? code,
    String? phone,
    String? address,
    required bool isMain,
    bool isActive = true,
  }) async {
    final db = await database;
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final recordId = id ?? generateUuidV4();

    String createdAt = nowIso;
    if (id != null) {
      final existing = await db.query(
        'branches',
        columns: ['created_at'],
        where: 'id = ?',
        whereArgs: [recordId],
        limit: 1,
      );
      if (existing.isNotEmpty) {
        createdAt = existing.first['created_at'] as String? ?? nowIso;
      }
    }

    final sqliteRow = {
      'id': recordId,
      'tenant_id': tenantId,
      'name_ar': nameAr.trim(),
      'name_en': (nameEn?.trim().isEmpty ?? true) ? null : nameEn!.trim(),
      'code': (code?.trim().isEmpty ?? true) ? null : code!.trim(),
      'phone': (phone?.trim().isEmpty ?? true) ? null : phone!.trim(),
      'address': (address?.trim().isEmpty ?? true) ? null : address!.trim(),
      'is_main': isMain ? 1 : 0,
      'is_active': isActive ? 1 : 0,
      'created_at': createdAt,
      'updated_at': nowIso,
    };

    await db.transaction((txn) async {
      // عند تعيين فرع رئيسي، نلغي العلامة عن بقية الفروع الرئيسية ونضيفها لطابور المزامنة
      if (isMain) {
        final others = await txn.query(
          'branches',
          where: 'tenant_id = ? AND is_main = 1 AND id != ?',
          whereArgs: [tenantId, recordId],
        );
        if (others.isNotEmpty) {
          await txn.rawUpdate(
            '''
            UPDATE branches
            SET is_main = 0, updated_at = ?
            WHERE tenant_id = ? AND is_main = 1 AND id != ?
            ''',
            [nowIso, tenantId, recordId],
          );
          for (final other in others) {
            final updatedOther = branchRowToDartMap({
              ...other,
              'is_main': 0,
              'updated_at': nowIso,
            });
            await enqueueSync(
              executor: txn,
              tableName: 'branches',
              recordId: other['id'] as String,
              operation: 'upsert',
              payload: updatedOther,
            );
          }
        }
      }

      await txn.insert(
        'branches',
        sqliteRow,
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await enqueueSync(
        executor: txn,
        tableName: 'branches',
        recordId: recordId,
        operation: 'upsert',
        payload: branchRowToDartMap(sqliteRow),
      );
    });

    return branchRowToDartMap(sqliteRow);
  }

  Future<double> getItemQtyInBranch({
    required String branchId,
    required String itemId,
  }) async {
    final db = await database;
    final rows = await db.query(
      'branch_stock',
      columns: ['qty'],
      where: 'branch_id = ? AND item_id = ?',
      whereArgs: [branchId, itemId],
      limit: 1,
    );
    if (rows.isEmpty) return 0.0;
    return (rows.first['qty'] as num?)?.toDouble() ?? 0.0;
  }

  /// تحديث رصيد الصنف داخل فرع محدد (تُستخدم داخل معاملات الفواتير أو التحويلات)
  Future<void> adjustBranchStockInTxn({
    required DatabaseExecutor txn,
    required String tenantId,
    required String branchId,
    required String itemId,
    required double delta,
    required String nowIso,
  }) async {
    final existing = await txn.query(
      'branch_stock',
      where: 'branch_id = ? AND item_id = ?',
      whereArgs: [branchId, itemId],
      limit: 1,
    );

    Map<String, dynamic> stockRow;
    if (existing.isEmpty) {
      stockRow = {
        'id': generateUuidV4(),
        'tenant_id': tenantId,
        'branch_id': branchId,
        'item_id': itemId,
        'qty': delta,
        'updated_at': nowIso,
      };
      await txn.insert('branch_stock', stockRow);
    } else {
      final currentQty = (existing.first['qty'] as num?)?.toDouble() ?? 0.0;
      final newQty = currentQty + delta;
      final stockId = existing.first['id'] as String;
      stockRow = {
        'id': stockId,
        'tenant_id': tenantId,
        'branch_id': branchId,
        'item_id': itemId,
        'qty': newQty,
        'updated_at': nowIso,
      };
      await txn.update(
        'branch_stock',
        {'qty': newQty, 'updated_at': nowIso},
        where: 'id = ?',
        whereArgs: [stockId],
      );
    }

    await enqueueSync(
      executor: txn,
      tableName: 'branch_stock',
      recordId: stockRow['id'] as String,
      operation: 'upsert',
      payload: stockRow,
    );
  }

  // ==========================================================
  // عمليات جاهزة للأصناف والمجموعات والشركاء والفواتير
  // ==========================================================
  Future<void> upsertLocalAndQueue({
    required String tableName,
    required Map<String, dynamic> row,
  }) async {
    final db = await database;
    final id = row['id'] as String;
    await db.transaction((txn) async {
      await txn.insert(
        tableName,
        row,
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await enqueueSync(
        executor: txn,
        tableName: tableName,
        recordId: id,
        operation: 'upsert',
        payload: row,
      );
    });
  }

  /// حفظ فاتورة (بيع/شراء/توريد/صرف) مع تحديث المخزون العام ومخزون الفرع ورصيد العميل/المورد داخل Transaction
  Future<String> saveInvoiceTransaction({
    required String tenantId,
    String? partnerId,
    String? branchId,
    required String invoiceType, // 'sale' | 'purchase' | 'stock_in' | 'stock_out'
    required String paymentMethod, // 'cash' | 'credit' | 'visa' | 'mastercard'
    required List> lines, // [{item_id, qty, unit_price}]
  }) async {
    final db = await database;
    final invoiceId = generateUuidV4();
    final nowIso = DateTime.now().toUtc().toIso8601String();

    double totalAmount = 0;
    for (final line in lines) {
      final qty = (line['qty'] as num).toDouble();
      final price = (line['unit_price'] as num).toDouble();
      totalAmount += qty * price;
    }

    final invoiceRow = {
      'id': invoiceId,
      'tenant_id': tenantId,
      'partner_id': partnerId,
      'branch_id': branchId,
      'invoice_type': invoiceType,
      'payment_method': paymentMethod,
      'total_amount': double.parse(totalAmount.toStringAsFixed(2)),
      'invoice_date': nowIso,
    };

    await db.transaction((txn) async {
      await txn.insert('invoices', invoiceRow);
      await enqueueSync(
        executor: txn,
        tableName: 'invoices',
        recordId: invoiceId,
        operation: 'upsert',
        payload: invoiceRow,
      );

      final isIncreaseStock =
          invoiceType == 'purchase' || invoiceType == 'stock_in';

      for (final line in lines) {
        final itemId = line['item_id'] as String;
        final qty = (line['qty'] as num).toDouble();
        final unitPrice = (line['unit_price'] as num).toDouble();
        final lineTotal = double.parse((qty * unitPrice).toStringAsFixed(2));
        final lineId = generateUuidV4();

        final lineRow = {
          'id': lineId,
          'invoice_id': invoiceId,
          'item_id': itemId,
          'qty': qty,
          'unit_price': unitPrice,
          'line_total': lineTotal,
        };

        await txn.insert('invoice_items', lineRow);
        await enqueueSync(
          executor: txn,
          tableName: 'invoice_items',
          recordId: lineId,
          operation: 'upsert',
          payload: lineRow,
        );

        // تحديث كمية الصنف الإجمالية وإضافته لطابور المزامنة
        final delta = isIncreaseStock ? qty : -qty;
        await txn.rawUpdate(
          '''
          UPDATE items
          SET current_qty = current_qty + ?, updated_at = ?
          WHERE id = ?
          ''',
          [delta, nowIso, itemId],
        );

        final updatedItems = await txn.query(
          'items',
          where: 'id = ?',
          whereArgs: [itemId],
          limit: 1,
        );
        if (updatedItems.isNotEmpty) {
          await enqueueSync(
            executor: txn,
            tableName: 'items',
            recordId: itemId,
            operation: 'upsert',
            payload: updatedItems.first,
          );
        }

        // تحديث مخزون الفرع إن كان الفرع محدداً
        if (branchId != null && branchId.isNotEmpty) {
          await adjustBranchStockInTxn(
            txn: txn,
            tenantId: tenantId,
            branchId: branchId,
            itemId: itemId,
            delta: delta,
            nowIso: nowIso,
          );
        }
      }

      // تحديث رصيد العميل أو المورد عند البيع/الشراء الآجل
      if (partnerId != null && paymentMethod == 'credit') {
        await txn.rawUpdate(
          'UPDATE partners SET balance = balance + ? WHERE id = ?',
          [totalAmount, partnerId],
        );
        final updatedPartners = await txn.query(
          'partners',
          where: 'id = ?',
          whereArgs: [partnerId],
          limit: 1,
        );
        if (updatedPartners.isNotEmpty) {
          await enqueueSync(
            executor: txn,
            tableName: 'partners',
            recordId: partnerId,
            operation: 'upsert',
            payload: updatedPartners.first,
          );
        }
      }
    });

    return invoiceId;
  }

  // ==========================================================
  // النسخ الاحتياطي التلقائي واليدوي (يحتفظ بآخر 10 نسخ)
  // ==========================================================
  Future<File?> createBackupCopy({int keepLatest = 10}) async {
    final db = await database;
    if (_dbPath == null) return null;

    final dbFile = File(_dbPath!);
    if (!await dbFile.exists()) return null;

    try {
      await db.rawQuery('PRAGMA wal_checkpoint(FULL);');
    } catch (_) {
      // بعض الأوضاع تتجاهل wal_checkpoint دون ضرر
    }

    final backupDir = Directory(p.join(p.dirname(_dbPath!), 'backups'));
    if (!await backupDir.exists()) {
      await backupDir.create(recursive: true);
    }

    final now = DateTime.now();
    final stamp =
        '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_'
        '${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}${now.second.toString().padLeft(2, '0')}';

    final backupFile = File(p.join(backupDir.path, 'onyx_backup_$stamp.db'));
    await dbFile.copy(backupFile.path);

    // تنظيف النسخ القديمة
    final files = backupDir
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.db'))
        .toList()
      ..sort((a, b) => b.path.compareTo(a.path));

    if (files.length > keepLatest) {
      for (final old in files.sublist(keepLatest)) {
        await old.delete();
      }
    }

    return backupFile;
  }

  Future<void> close({bool backupOnClose = true}) async {
    if (_db == null) return;
    if (backupOnClose) {
      try {
        await createBackupCopy();
      } catch (_) {}
    }
    await _db!.close();
    _db = null;
  }
}
