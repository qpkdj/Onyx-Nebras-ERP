import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../local_db/local_database.dart';

/// ملخص نتيجة دورة المزامنة (رفع أو سحب أو مزامنة كاملة)
class SyncResult {
  final int pushed;
  final int pulled;
  final int failed;
  final int skipped;
  final bool alreadyRunning;
  final List<String> errors;

  const SyncResult({
    this.pushed = 0,
    this.pulled = 0,
    this.failed = 0,
    this.skipped = 0,
    this.alreadyRunning = false,
    this.errors = const <String>[],
  });

  bool get hasErrors => failed > 0 || errors.isNotEmpty;

  SyncResult merge(SyncResult other) {
    return SyncResult(
      pushed: pushed + other.pushed,
      pulled: pulled + other.pulled,
      failed: failed + other.failed,
      skipped: skipped + other.skipped,
      alreadyRunning: alreadyRunning || other.alreadyRunning,
      errors: <String>[...errors, ...other.errors],
    );
  }
}

class SyncEngine {
  final LocalDatabase _localDb;
  final SupabaseClient? _supabase;

  /// جداول محلية فقط حتى تُنشأ في Supabase
  static const Set<String> _localOnlyTables = <String>{
    'vouchers',
  };

  /// الجداول المعتمدة في Supabase للمزامنة
  static const Set<String> _allowedRemoteTables = <String>{
    'tenants',
    'sectors',
    'erp_activations',
    'tenant_staff',
    'branches',
    'item_groups',
    'items',
    'branch_stock',
    'partners',
    'invoices',
    'invoice_items',
  };

  static const int _invoiceChunkSize = 100;
  static const int _defaultMaxRetries = 10;

  Timer? _autoSyncTimer;

  /// للاستماع من الواجهة (أيقونة المزامنة / آخر مزامنة ناجحة)
  final ValueNotifier<bool> isSyncing = ValueNotifier<bool>(false);
  final ValueNotifier<DateTime?> lastSyncAt = ValueNotifier<DateTime?>(null);

  SyncEngine({
    LocalDatabase? localDb,
    SupabaseClient? supabase,
  })  : _localDb = localDb ?? LocalDatabase.instance,
        _supabase = supabase ?? _trySupabaseClient();

  static SupabaseClient? _trySupabaseClient() {
    try {
      return Supabase.instance.client;
    } catch (_) {
      return null;
    }
  }

  bool get isCloudConfigured => _supabase != null;

  /// عدد العمليات المعلقة حالياً في طابور الرفع
  Future<int> getPendingCount() async {
    final pending = await _localDb.getPendingSyncItems();
    return pending.length;
  }

  /// تشغيل مزامنة دورية تلقائية في الخلفية
  void startAutoSync({
    Duration interval = const Duration(minutes: 2),
    String? tenantId,
    String? tenantActivationId,
  }) {
    stopAutoSync();
    _autoSyncTimer = Timer.periodic(interval, (_) {
      unawaited(
        syncAll(
          tenantId: tenantId,
          tenantActivationId: tenantActivationId,
        ),
      );
    });
  }

  void stopAutoSync() {
    _autoSyncTimer?.cancel();
    _autoSyncTimer = null;
  }

  void dispose() {
    stopAutoSync();
    isSyncing.dispose();
    lastSyncAt.dispose();
  }

  // =========================================================================
  // الدورة الكاملة: رفع الطابور المحلي ← سحب القطاعات والفروع والأصناف والفواتير والموظفين
  // =========================================================================

  Future<SyncResult> syncAll({
    String? tenantId,
    String? tenantActivationId,
    DateTime? invoicesSince,
    int maxRetries = _defaultMaxRetries,
  }) async {
    final client = _supabase;
    if (client == null) {
      return const SyncResult(
        errors: <String>['Supabase client is not initialized'],
      );
    }

    if (isSyncing.value) {
      return const SyncResult(alreadyRunning: true);
    }

    isSyncing.value = true;
    var aggregate = const SyncResult();

    try {
      final activation = await _localDb.getSavedActivationRecord();
      final resolvedTenantId = (tenantId != null && tenantId.trim().isNotEmpty)
          ? tenantId.trim()
          : (activation?['tenant_id']?.toString().trim() ?? '');
      final resolvedActivationId =
          (tenantActivationId != null && tenantActivationId.trim().isNotEmpty)
              ? tenantActivationId.trim()
              : (activation?['id']?.toString().trim() ?? '');

      // 1. دفع التعديلات المحلية المعلقة أولاً
      final pushResult = await pushPendingChanges(maxRetries: maxRetries);
      aggregate = aggregate.merge(pushResult);

      // 2. سحب القطاعات (متاحة للقراءة العامة)
      try {
        final sectorsCount = await pullSectors();
        aggregate = aggregate.merge(SyncResult(pulled: sectorsCount));
      } catch (e) {
        aggregate = aggregate.merge(
          SyncResult(errors: <String>['sectors: ${_truncate(e.toString())}']),
        );
      }

      // 3. سحب بيانات المنشأة إذا توفر tenant_id
      if (resolvedTenantId.isNotEmpty) {
        final catalogResult = await pullCatalog(resolvedTenantId);
        aggregate = aggregate.merge(catalogResult);

        final invoicesResult = await pullInvoicesAndLines(
          resolvedTenantId,
          since: invoicesSince,
        );
        aggregate = aggregate.merge(invoicesResult);
      } else {
        aggregate = aggregate.merge(
          const SyncResult(
            errors: <String>['Missing tenant_id in activation record'],
          ),
        );
      }

      // 4. سحب الموظفين والصلاحيات عبر tenant_activation_id
      if (resolvedActivationId.isNotEmpty) {
        try {
          final staffCount = await syncStaff(resolvedActivationId);
          aggregate = aggregate.merge(SyncResult(pulled: staffCount));
        } catch (e) {
          aggregate = aggregate.merge(
            SyncResult(
              errors: <String>['tenant_staff: ${_truncate(e.toString())}'],
            ),
          );
        }
      }

      // 5. تحديث حالة التفعيل من السحابة بصمت (إن سمحت الجلسة)
      await refreshActivation(
        activationId: resolvedActivationId.isNotEmpty ? resolvedActivationId : null,
        deviceHwid: activation?['device_hwid']?.toString(),
      );

      if (!aggregate.hasErrors) {
        lastSyncAt.value = DateTime.now();
      }
      return aggregate;
    } finally {
      isSyncing.value = false;
    }
  }

  // =========================================================================
  // 1. دفع التعديلات المحلية المعلقة من sync_queue إلى Supabase
  // =========================================================================

  Future<SyncResult> pushPendingChanges({
    int maxRetries = _defaultMaxRetries,
  }) async {
    final client = _supabase;
    if (client == null) {
      return const SyncResult(
        errors: <String>['Supabase client is not initialized'],
      );
    }

    final pending = await _localDb.getPendingSyncItems();
    if (pending.isEmpty) return const SyncResult();

    // ترتيب صريح: الأولوية الأعلى أولاً (الأب قبل الابن) ثم الأقدم
    final sorted = List>.from(pending)
      ..sort((a, b) {
        final pa = (a['priority'] as num?)?.toInt() ?? 0;
        final pb = (b['priority'] as num?)?.toInt() ?? 0;
        if (pb != pa) return pb.compareTo(pa);
        final ta = a['created_at']?.toString() ?? '';
        final tb = b['created_at']?.toString() ?? '';
        return ta.compareTo(tb);
      });

    int pushed = 0;
    int failed = 0;
    int skipped = 0;
    final errors = <String>[];

    // منع إرسال الأبناء في نفس الدورة إذا فشل سجل الأب
    final failedBranchIds = <String>{};
    final failedItemIds = <String>{};
    final failedInvoiceIds = <String>{};

    for (final entry in sorted) {
      final queueId = entry['id']?.toString().trim() ?? '';
      final table = entry['table_name']?.toString().trim() ?? '';
      final recordId = entry['record_id']?.toString().trim() ?? '';
      final operation =
          (entry['operation']?.toString().trim() ?? 'upsert').toLowerCase();
      final rawPayload = entry['payload_json']?.toString() ?? '{}';
      final retryCount = (entry['retry_count'] as num?)?.toInt() ?? 0;

      if (queueId.isEmpty || table.isEmpty || recordId.isEmpty) {
        skipped++;
        continue;
      }

      if (_localOnlyTables.contains(table) ||
          !_allowedRemoteTables.contains(table)) {
        skipped++;
        continue;
      }

      if (retryCount >= maxRetries) {
        skipped++;
        continue;
      }

      try {
        if (operation == 'delete') {
          await client.from(table).delete().eq('id', recordId);
          await _localDb.removeSyncItem(queueId);
          pushed++;
          continue;
        }

        final dynamic decoded = jsonDecode(rawPayload);
        Map<String, dynamic> rawMap;
        if (decoded is Map<String, dynamic>) {
          rawMap = decoded;
        } else if (decoded is Map) {
          rawMap = Map<String, dynamic>.from(decoded);
        } else {
          await _localDb.recordSyncFailure(
            queueId,
            'Invalid payload_json format',
          );
          failed++;
          errors.add('$table/$recordId: invalid JSON object');
          continue;
        }

        final payload = LocalDatabase.toSupabasePayload(table, rawMap);

        // تخطي مؤقت للسجلات التابعة إذا فشل أصلها في نفس الدورة
        if (table == 'branch_stock') {
          final bId = payload['branch_id']?.toString() ?? '';
          final iId = payload['item_id']?.toString() ?? '';
          if (failedBranchIds.contains(bId) || failedItemIds.contains(iId)) {
            skipped++;
            continue;
          }
        } else if (table == 'invoice_items') {
          final invId = payload['invoice_id']?.toString() ?? '';
          if (failedInvoiceIds.contains(invId)) {
            skipped++;
            continue;
          }
        }

        await client.from(table).upsert(payload);
        await _localDb.removeSyncItem(queueId);
        pushed++;
      } catch (e) {
        if (table == 'branches') failedBranchIds.add(recordId);
        if (table == 'items') failedItemIds.add(recordId);
        if (table == 'invoices') failedInvoiceIds.add(recordId);

        final msg = _truncate(e.toString());
        await _localDb.recordSyncFailure(queueId, msg);
        failed++;
        errors.add('$table/$recordId: $msg');
      }
    }

    return SyncResult(
      pushed: pushed,
      failed: failed,
      skipped: skipped,
      errors: errors,
    );
  }

  // =========================================================================
  // 2. دوال السحب العامة والخاصة بكل وحدة
  // =========================================================================

  Future<List>> fetchRemoteTable({
    required String table,
    required String tenantId,
  }) async {
    final client = _supabase;
    if (client == null ||
        tenantId.trim().isEmpty ||
        !_allowedRemoteTables.contains(table)) {
      return >[];
    }

    final data = await client
        .from(table)
        .select()
        .eq('tenant_id', tenantId.trim());

    return data
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  }

  Future<int> pullSectors() async {
    final client = _supabase;
    if (client == null) return 0;

    final data = await client.from('sectors').select();
    final rows = data
        .map((row) => Map<String, dynamic>.from(row))
        .toList();

    for (final row in rows) {
      await _localDb.upsertRowFromRemote('sectors', row);
    }
    return rows.length;
  }

  /// سحب الموظفين والصلاحيات بناءً على tenant_activation_id
  Future<int> syncStaff(String tenantActivationId) async {
    final client = _supabase;
    final cleanId = tenantActivationId.trim();
    if (client == null || cleanId.isEmpty) return 0;

    final data = await client
        .from('tenant_staff')
        .select()
        .eq('tenant_activation_id', cleanId);

    final rows = data
        .map((row) => Map<String, dynamic>.from(row))
        .toList();

    for (final row in rows) {
      await _localDb.upsertRowFromRemote('tenant_staff', row);
    }
    return rows.length;
  }

  /// سحب الفروع، مجموعات الأصناف، الأصناف، أرصدة الفروع، والشركاء
  Future<SyncResult> pullCatalog(String tenantId) async {
    final cleanTenantId = tenantId.trim();
    if (_supabase == null || cleanTenantId.isEmpty) {
      return const SyncResult();
    }

    int pulled = 0;
    final errors = <String>[];

    // الترتيب مهم: الفروع والمجموعات قبل الأصناف وbranch_stock
    const orderedTables = <String>[
      'branches',
      'item_groups',
      'items',
      'branch_stock',
      'partners',
    ];

    for (final table in orderedTables) {
      try {
        final rows = await fetchRemoteTable(
          table: table,
          tenantId: cleanTenantId,
        );
        for (final row in rows) {
          await _localDb.upsertRowFromRemote(table, row);
        }
        pulled += rows.length;
      } catch (e) {
        errors.add('$table: ${_truncate(e.toString())}');
      }
    }

    return SyncResult(pulled: pulled, errors: errors);
  }

  /// سحب الفواتير ثم بنودها عبر دفعات invoice_id (لأن invoice_items بدون tenant_id)
  Future<SyncResult> pullInvoicesAndLines(
    String tenantId, {
    DateTime? since,
  }) async {
    final client = _supabase;
    final cleanTenantId = tenantId.trim();
    if (client == null || cleanTenantId.isEmpty) {
      return const SyncResult();
    }

    int pulled = 0;
    final errors = <String>[];

    try {
      var query = client
          .from('invoices')
          .select()
          .eq('tenant_id', cleanTenantId);

      if (since != null) {
        query = query.gte('invoice_date', since.toUtc().toIso8601String());
      }

      final rawInvoices = await query;
      final invoices = rawInvoices
          .map((row) => Map<String, dynamic>.from(row))
          .toList();

      final invoiceIds = <String>[];
      for (final inv in invoices) {
        await _localDb.upsertRowFromRemote('invoices', inv);
        final id = inv['id']?.toString().trim() ?? '';
        if (id.isNotEmpty) invoiceIds.add(id);
      }
      pulled += invoices.length;

      // سحب بنود الفواتير على دفعات لتجنب تجاوز طول عنوان الطلب
      for (var i = 0; i < invoiceIds.length; i += _invoiceChunkSize) {
        final end = (i + _invoiceChunkSize < invoiceIds.length)
            ? i + _invoiceChunkSize
            : invoiceIds.length;
        final chunk = invoiceIds.sublist(i, end);

        final rawLines = await client
            .from('invoice_items')
            .select()
            .inFilter('invoice_id', chunk);

        final lines = rawLines
            .map((row) => Map<String, dynamic>.from(row))
            .toList();

        for (final line in lines) {
          await _localDb.upsertRowFromRemote('invoice_items', line);
        }
        pulled += lines.length;
      }
    } catch (e) {
      errors.add('invoices/invoice_items: ${_truncate(e.toString())}');
    }

    return SyncResult(pulled: pulled, errors: errors);
  }

  /// تحديث سجل التفعيل المحلي من Supabase عند توفر الصلاحية
  Future?> refreshActivation({
    String? activationId,
    String? deviceHwid,
  }) async {
    final client = _supabase;
    if (client == null) return null;

    try {
      Map<String, dynamic>? row;
      if (activationId != null && activationId.trim().isNotEmpty) {
        final data = await client
            .from('erp_activations')
            .select()
            .eq('id', activationId.trim())
            .maybeSingle();
        if (data != null) row = Map<String, dynamic>.from(data);
      } else if (deviceHwid != null && deviceHwid.trim().isNotEmpty) {
        final data = await client
            .from('erp_activations')
            .select()
            .eq('device_hwid', deviceHwid.trim())
            .limit(1)
            .maybeSingle();
        if (data != null) row = Map<String, dynamic>.from(data);
      }

      if (row != null) {
        await _localDb.saveActivationRecord(row);
      }
      return row;
    } catch (_) {
      return null;
    }
  }

  static String _truncate(String value, {int maxLength = 400}) {
    if (value.length <= maxLength) return value;
    return '${value.substring(0, maxLength)}...';
  }
}
