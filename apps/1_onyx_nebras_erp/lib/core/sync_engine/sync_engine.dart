import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../local_db/local_database.dart';

class SyncEngine {
  final LocalDatabase _localDb;
  final SupabaseClient _supabase;
  final String tenantId;

  final ValueNotifier<bool> isOnline = ValueNotifier<bool>(true);
  final ValueNotifier<bool> isSyncing = ValueNotifier<bool>(false);
  final ValueNotifier<int> pendingCount = ValueNotifier<int>(0);
  final ValueNotifier<DateTime?> lastSyncAt = ValueNotifier<DateTime?>(null);
  final ValueNotifier<String?> lastError = ValueNotifier<String?>(null);

  Timer? _autoTimer;

  /// ترتيب الرفع حسب العلاقات بين الجداول (من الأب إلى الابن عند الإضافة/التعديل، وبالعكس عند الحذف)
  static const Map<String, int> _pushPriority = {
    'branches': 0,
    'tenant_staff': 1,
    'item_groups': 2,
    'items': 3,
    'branch_stock': 4,
    'partners': 5,
    'invoices': 6,
    'invoice_items': 7,
  };

  SyncEngine({
    required this.tenantId,
    LocalDatabase? localDb,
    SupabaseClient? supabaseClient,
  })  : _localDb = localDb ?? LocalDatabase.instance,
        _supabase = supabaseClient ?? Supabase.instance.client;

  /// تشغيل المزامنة الدورية في الخلفية
  Future<void> startAutoSync({
    Duration interval = const Duration(seconds: 45),
  }) async {
    await refreshPendingCount();
    final savedLast = await _localDb.getMeta('last_sync_at');
    if (savedLast != null) {
      lastSyncAt.value = DateTime.tryParse(savedLast)?.toLocal();
    }

    _autoTimer?.cancel();
    _autoTimer = Timer.periodic(interval, (_) => syncNow());
    unawaited(syncNow());
  }

  void stopAutoSync() {
    _autoTimer?.cancel();
    _autoTimer = null;
  }

  void dispose() {
    stopAutoSync();
    isOnline.dispose();
    isSyncing.dispose();
    pendingCount.dispose();
    lastSyncAt.dispose();
    lastError.dispose();
  }

  Future<void> refreshPendingCount() async {
    pendingCount.value = await _localDb.getPendingSyncCount();
  }

  /// تنفيذ دورة مزامنة كاملة: رفع التعديلات المحلية ثم سحب التحديثات من Supabase
  Future<bool> syncNow() async {
    if (isSyncing.value) return false;
    isSyncing.value = true;
    lastError.value = null;

    try {
      await _pushPendingChanges();
      await _pullRemoteChanges();

      final nowUtc = DateTime.now().toUtc();
      await _localDb.setMeta('last_sync_at', nowUtc.toIso8601String());
      lastSyncAt.value = nowUtc.toLocal();
      isOnline.value = true;
      await refreshPendingCount();
      return true;
    } catch (e) {
      isOnline.value = false;
      lastError.value = e.toString();
      await refreshPendingCount();
      return false;
    } finally {
      isSyncing.value = false;
    }
  }

  Future<void> _pushPendingChanges() async {
    final pending = await _localDb.getPendingSyncItems();
    if (pending.isEmpty) return;

    // ترتيب الرفع: الإدخال والتعديل من الأب إلى الابن، والحذف بالعكس
    final sorted = List>.from(pending)
      ..sort((a, b) {
        final opA = a['operation'] as String;
        final opB = b['operation'] as String;
        if (opA != opB) return opA == 'upsert' ? -1 : 1;

        final pA = _pushPriority[a['table_name']] ?? 99;
        final pB = _pushPriority[b['table_name']] ?? 99;
        return opA == 'upsert' ? pA.compareTo(pB) : pB.compareTo(pA);
      });

    for (final entry in sorted) {
      final queueId = entry['queue_id'] as int;
      final tableName = entry['table_name'] as String;
      final recordId = entry['record_id'] as String;
      final operation = entry['operation'] as String;

      try {
        if (operation == 'upsert') {
          final rawJson = entry['payload_json'] as String?;
          if (rawJson != null && rawJson.isNotEmpty) {
            final payload = jsonDecode(rawJson) as Map<String, dynamic>;

            if (tableName == 'branches') {
              payload['is_main'] = LocalDatabase.toBool(payload['is_main']);
              payload['is_active'] = LocalDatabase.toBool(payload['is_active']);
              await _supabase.from(tableName).upsert(payload);
            } else if (tableName == 'branch_stock') {
              // منع تعارض قيد UNIQUE(branch_id, item_id) عند التعديل أوفلاين من أكثر من جهاز
              await _supabase
                  .from(tableName)
                  .upsert(payload, onConflict: 'branch_id,item_id');
            } else {
              if (tableName == 'tenant_staff') {
                payload['can_delete_invoice'] =
                    LocalDatabase.toBool(payload['can_delete_invoice']);
                payload['can_edit_price'] =
                    LocalDatabase.toBool(payload['can_edit_price']);
                payload['can_view_reports'] =
                    LocalDatabase.toBool(payload['can_view_reports']);
              }
              await _supabase.from(tableName).upsert(payload);
            }
          }
        } else if (operation == 'delete') {
          await _supabase.from(tableName).delete().eq('id', recordId);
        }

        await _localDb.removeSyncItem(queueId);
      } catch (e) {
        await _localDb.markSyncError(queueId, e.toString());
        rethrow;
      }
    }
  }

  /// سحب الموظفين فقط (مفيد عند تحديث الصلاحيات من جهاز آخر)
  Future<void> pullStaffOnly() async {
    final db = await _localDb.database;
    final pendingStaff = await _localDb.getPendingRecordKeys('tenant_staff');
    final remoteStaff = await _supabase
        .from('tenant_staff')
        .select()
        .eq('tenant_activation_id', tenantId);

    for (final raw in List>.from(remoteStaff)) {
      final id = raw['id'] as String;
      if (pendingStaff.contains(id)) continue;
      await db.insert(
        'tenant_staff',
        LocalDatabase.staffRemoteToSqlite(raw),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    isOnline.value = true;
  }

  Future<void> _pullRemoteChanges() async {
    // 1. الفروع أولاً (لأن الموظفين والفواتير ومخزون الفروع ترتبط بها)
    await _pullByTenant(
      'branches',
      'tenant_id',
      LocalDatabase.branchRemoteToSqlite,
    );

    // 2. الموظفون
    await pullStaffOnly();

    // 3. مجموعات الأصناف
    await _pullByTenant(
      'item_groups',
      'tenant_id',
      (row) => {
        'id': row['id'],
        'tenant_id': row['tenant_id'],
        'name_ar': row['name_ar'],
        'name_en': row['name_en'],
      },
    );

    // 4. الأصناف
    await _pullByTenant(
      'items',
      'tenant_id',
      (row) => {
        'id': row['id'],
        'tenant_id': row['tenant_id'],
        'group_id': row['group_id'],
        'sub_department': row['sub_department'],
        'barcode': row['barcode'],
        'name_ar': row['name_ar'],
        'name_en': row['name_en'],
        'cost_price': (row['cost_price'] as num?)?.toDouble() ?? 0.0,
        'sale_price': (row['sale_price'] as num?)?.toDouble() ?? 0.0,
        'current_qty': (row['current_qty'] as num?)?.toDouble() ?? 0.0,
        'reorder_level': (row['reorder_level'] as num?)?.toDouble() ?? 5.0,
        'expiry_date': row['expiry_date']?.toString(),
        'updated_at': row['updated_at']?.toString() ??
            DateTime.now().toUtc().toIso8601String(),
      },
    );

    // 5. مخزون الفروع
    await _pullBranchStock();

    // 6. العملاء والموردون
    await _pullByTenant(
      'partners',
      'tenant_id',
      (row) => {
        'id': row['id'],
        'tenant_id': row['tenant_id'],
        'partner_type': row['partner_type'],
        'name_ar': row['name_ar'],
        'name_en': row['name_en'],
        'phone': row['phone'],
        'balance': (row['balance'] as num?)?.toDouble() ?? 0.0,
      },
    );

    // 7. الفواتير
    await _pullByTenant(
      'invoices',
      'tenant_id',
      (row) => {
        'id': row['id'],
        'tenant_id': row['tenant_id'],
        'partner_id': row['partner_id'],
        'branch_id': row['branch_id'],
        'invoice_type': row['invoice_type'],
        'payment_method': row['payment_method'] ?? 'cash',
        'total_amount': (row['total_amount'] as num?)?.toDouble() ?? 0.0,
        'invoice_date': row['invoice_date']?.toString() ??
            DateTime.now().toUtc().toIso8601String(),
      },
    );

    // 8. تفاصيل الفواتير (مربوطة عبر invoices لأنها لا تحتوي tenant_id)
    await _pullInvoiceItems();
  }

  Future<void> _pullByTenant(
    String tableName,
    String tenantColumn,
    Map<String, dynamic> Function(Map<String, dynamic> row) mapToSqlite,
  ) async {
    final db = await _localDb.database;
    final pendingIds = await _localDb.getPendingRecordKeys(tableName);

    final data =
        await _supabase.from(tableName).select().eq(tenantColumn, tenantId);

    final rows = List>.from(data);
    final batch = db.batch();

    for (final raw in rows) {
      final id = raw['id'] as String;
      if (pendingIds.contains(id)) continue;
      batch.insert(
        tableName,
        mapToSqlite(raw),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }

    await batch.commit(noResult: true);
  }

  Future<void> _pullBranchStock() async {
    final db = await _localDb.database;
    final pendingIds = await _localDb.getPendingRecordKeys('branch_stock');

    final data =
        await _supabase.from('branch_stock').select().eq('tenant_id', tenantId);

    final rows = List>.from(data);
    for (final raw in rows) {
      final id = raw['id'] as String;
      if (pendingIds.contains(id)) continue;

      final branchId = raw['branch_id'] as String;
      final itemId = raw['item_id'] as String;

      // حماية السجلات المعلقة وتفادي تكرار نفس (branch_id, item_id) بمعرّف مختلف
      final localMatch = await db.query(
        'branch_stock',
        columns: ['id'],
        where: 'branch_id = ? AND item_id = ?',
        whereArgs: [branchId, itemId],
        limit: 1,
      );
      if (localMatch.isNotEmpty) {
        final localId = localMatch.first['id'] as String;
        if (pendingIds.contains(localId)) continue;
        if (localId != id) {
          await db
              .delete('branch_stock', where: 'id = ?', whereArgs: [localId]);
        }
      }

      await db.insert(
        'branch_stock',
        {
          'id': id,
          'tenant_id': raw['tenant_id'],
          'branch_id': branchId,
          'item_id': itemId,
          'qty': (raw['qty'] as num?)?.toDouble() ?? 0.0,
          'updated_at': raw['updated_at']?.toString() ??
              DateTime.now().toUtc().toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
  }

  Future<void> _pullInvoiceItems() async {
    final db = await _localDb.database;
    final pendingIds = await _localDb.getPendingRecordKeys('invoice_items');

    final data = await _supabase
        .from('invoice_items')
        .select(
          'id, invoice_id, item_id, qty, unit_price, line_total, invoices!inner(tenant_id)',
        )
        .eq('invoices.tenant_id', tenantId);

    final rows = List>.from(data);
    final batch = db.batch();

    for (final raw in rows) {
      final id = raw['id'] as String;
      if (pendingIds.contains(id)) continue;
      batch.insert(
        'invoice_items',
        {
          'id': id,
          'invoice_id': raw['invoice_id'],
          'item_id': raw['item_id'],
          'qty': (raw['qty'] as num?)?.toDouble() ?? 0.0,
          'unit_price': (raw['unit_price'] as num?)?.toDouble() ?? 0.0,
          'line_total': (raw['line_total'] as num?)?.toDouble() ?? 0.0,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }

    await batch.commit(noResult: true);
  }
}
