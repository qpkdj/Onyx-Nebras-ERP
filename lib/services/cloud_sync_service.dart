import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:sqflite/sqflite.dart';

import '../database/db_helper.dart';
import 'license_service.dart';

typedef _JsonMap = Map<String, dynamic>;
typedef _DbRow = Map<String, Object?>;
typedef _StrMap = Map<String, String>;
typedef _StrSet = Set<String>;

class SyncSessionInfo {
  final String tenantId;
  final String licenseKey;
  final String hwid;
  final String sessionToken;
  final String shopName;
  final int activeDevices;
  final int maxDevices;

  const SyncSessionInfo({
    required this.tenantId,
    required this.licenseKey,
    required this.hwid,
    required this.sessionToken,
    this.shopName = '',
    this.activeDevices = 1,
    this.maxDevices = 1,
  });
}

class SyncResult {
  final bool ok;
  final String message;
  final int pushedCount;
  final int pulledCount;
  final bool hasServerData;
  final SyncSessionInfo? session;

  const SyncResult({
    required this.ok,
    this.message = '',
    this.pushedCount = 0,
    this.pulledCount = 0,
    this.hasServerData = false,
    this.session,
  });
}

class CloudSyncService {
  CloudSyncService._();
  static final CloudSyncService instance = CloudSyncService._();

  // جداول المزامنة الـ 16 (app_meta و label_print_prefs تبقى محلية فقط)
  static const List<String> _syncedTables = [
    'app_settings',
    'currencies',
    'accounts',
    'warehouses',
    'items',
    'warehouse_stock',
    'item_serials',
    'invoices',
    'invoice_items',
    'vouchers',
    'journal_entries',
    'stock_adjustments',
    'stock_transfers',
    'users',
    'erp_users',
    'role_permissions',
  ];

  // جداول ليس لها مفتاح طبيعي فريد فتعتمد على sync_uid تلقائي لكل صف
  static const _StrSet _uidTables = {
    'invoice_items',
    'journal_entries',
    'stock_adjustments',
    'stock_transfers',
  };

  // جداول تحتوي عمود id تلقائي محلي (يُحذف عند الرفع حتى لا تتصادم الأرقام بين الأجهزة)
  static const _StrSet _autoIdTables = {
    'warehouses',
    'warehouse_stock',
    'item_serials',
    'invoice_items',
    'journal_entries',
    'stock_adjustments',
    'stock_transfers',
    'users',
    'erp_users',
    'role_permissions',
  };

  // جداول قد تحتوي item_id محلي (الربط السحابي يتم عبر الباركود والاسم وليس id المحلي)
  static const _StrSet _localItemIdTables = {
    'warehouse_stock',
    'item_serials',
    'stock_adjustments',
    'stock_transfers',
  };

  // مفاتيح داخل app_settings تخص الجهاز المحلي فقط
  static const _StrSet _localOnlySettingsKeys = {
    'factory_reset_done',
    'system_mode',
    'purchased_reset_at',
  };

  // مفاتيح حالة المزامنة داخل _sync_state
  static const String _kTenantId = 'tenant_id';
  static const String _kLicenseKey = 'license_key';
  static const String _kHwid = 'hwid';
  static const String _kSessionToken = 'session_token';
  static const String _kShopName = 'shop_name';
  static const String _kActiveDevices = 'active_devices';
  static const String _kMaxDevices = 'max_devices';
  static const String _kLastSeq = 'last_seq';
  static const String _kInitialSyncDone = 'initial_sync_done';
  static const String _kHasServerData = 'has_server_data';
  static const String _kLastSyncAt = 'last_sync_at';

  Timer? _autoTimer;
  bool _isSyncing = false;
  Database? _triggersAttachedDb;

  bool get isConfigured => LicenseService.isConfigured;
  bool get isSyncing => _isSyncing;
  bool get isAutoSyncRunning => _autoTimer != null && _autoTimer!.isActive;

  String get _baseUrl =>
      LicenseService.supabaseUrl.trim().replaceAll(RegExp(r'/+$'), '');

  _StrMap get _headers => {
        'Content-Type': 'application/json',
        'apikey': LicenseService.supabaseAnonKey,
        'Authorization': 'Bearer ${LicenseService.supabaseAnonKey}',
      };

  // ---------------- التحكم في المزامنة الدورية ----------------

  void startAutoSync({Duration interval = const Duration(seconds: 45)}) {
    if (!isConfigured) return;
    _autoTimer?.cancel();
    _autoTimer = Timer.periodic(interval, (_) {
      if (!_isSyncing) {
        unawaited(syncNow(silent: true));
      }
    });
  }

  void stopAutoSync() {
    _autoTimer?.cancel();
    _autoTimer = null;
  }

  // ---------------- تسجيل الجلسة والتحقق من السيرفر ----------------

  Future<SyncResult> registerDeviceSession({
    required String licenseKey,
    required String hwid,
  }) async {
    if (!isConfigured) {
      return const SyncResult(
        ok: false,
        message: 'إعدادات Supabase غير ممرّرة أثناء البناء',
      );
    }

    final cleanKey = licenseKey.trim().toUpperCase();
    final cleanHwid = hwid.trim().toUpperCase();
    if (cleanKey.isEmpty || cleanHwid.isEmpty) {
      return const SyncResult(
        ok: false,
        message: 'بيانات الترخيص أو معرّف الجهاز ناقصة',
      );
    }

    final db = await DbHelper.instance.database;
    await _ensureMetaTables(db);

    final prevKey = (await _readState(db, _kLicenseKey) ?? '').toUpperCase();
    final prevHwid = (await _readState(db, _kHwid) ?? '').toUpperCase();
    if (prevKey.isNotEmpty &&
        (prevKey != cleanKey || (prevHwid.isNotEmpty && prevHwid != cleanHwid))) {
      await _resetSyncCursor(db);
    }

    final res = await _postRpc('rpc_sync_register_session', {
      'p_license_key': cleanKey,
      'p_hwid': cleanHwid,
      'p_platform': LicenseService.platformLabel,
      'p_device_name': LicenseService.deviceName,
    });

    if (res['ok'] != true) {
      return SyncResult(
        ok: false,
        message: '${res['message'] ?? res['error'] ?? 'تعذر تسجيل جلسة المزامنة'}',
      );
    }

    final tenantId = '${res['tenant_id'] ?? ''}'.trim();
    final token = '${res['session_token'] ?? ''}'.trim();
    final shopName = '${res['shop_name'] ?? ''}'.trim();
    final activeDevices = _asInt(res['active_devices'], fallback: 1);
    final maxDevices = _asInt(res['max_devices'], fallback: 1);
    final hasServerData = res['has_server_data'] == true;

    if (tenantId.isEmpty || token.isEmpty) {
      return const SyncResult(
        ok: false,
        message: 'لم يصل رمز جلسة المزامنة من السيرفر',
      );
    }

    await _writeState(db, _kTenantId, tenantId);
    await _writeState(db, _kLicenseKey, cleanKey);
    await _writeState(db, _kHwid, cleanHwid);
    await _writeState(db, _kSessionToken, token);
    await _writeState(db, _kShopName, shopName);
    await _writeState(db, _kActiveDevices, '$activeDevices');
    await _writeState(db, _kMaxDevices, '$maxDevices');
    await _writeState(db, _kHasServerData, hasServerData ? '1' : '0');

    final session = SyncSessionInfo(
      tenantId: tenantId,
      licenseKey: cleanKey,
      hwid: cleanHwid,
      sessionToken: token,
      shopName: shopName,
      activeDevices: activeDevices,
      maxDevices: maxDevices,
    );

    return SyncResult(
      ok: true,
      message: '${res['message'] ?? 'تم تسجيل جلسة المزامنة'}',
      hasServerData: hasServerData,
      session: session,
    );
  }

  Future<SyncResult> ensureSession() async {
    if (!isConfigured) {
      return const SyncResult(
        ok: false,
        message: 'إعدادات Supabase غير ممرّرة',
      );
    }

    final localLic = await LicenseService.loadLocalLicense();
    if (localLic == null || localLic.licenseKey.trim().isEmpty) {
      return const SyncResult(
        ok: false,
        message: 'النظام غير مفعّل بعد على هذا الجهاز',
      );
    }

    final hwid = (await LicenseService.getDeviceHwid()).trim().toUpperCase();
    final key = localLic.licenseKey.trim().toUpperCase();

    final db = await DbHelper.instance.database;
    await _ensureMetaTables(db);
    final existing = await _loadSession(db);
    if (existing != null &&
        existing.licenseKey == key &&
        existing.hwid == hwid) {
      final hasData = (await _readState(db, _kHasServerData)) == '1';
      return SyncResult(
        ok: true,
        hasServerData: hasData,
        session: existing,
      );
    }

    return registerDeviceSession(licenseKey: key, hwid: hwid);
  }

  // ---------------- العمليات الرئيسية: سحب فقط / سحب كامل / مزامنة كاملة ----------------

  /// سحب التغييرات من السيرفر فقط دون رفع القيم الافتراضية المحلية (مناسب لشاشة الدخول)
  Future<SyncResult> pullLatest({bool includeSelf = false}) async {
    if (!isConfigured) {
      return const SyncResult(ok: false, message: 'إعدادات Supabase غير ممرّرة');
    }
    if (_isSyncing) {
      return const SyncResult(ok: false, message: 'توجد عملية مزامنة جارية');
    }

    _isSyncing = true;
    try {
      final db = await DbHelper.instance.database;
      await _ensureMetaTables(db);

      final initialDone = (await _readState(db, _kInitialSyncDone)) == '1';
      final sessionRes = await ensureSession();
      if (!sessionRes.ok || sessionRes.session == null) {
        return sessionRes;
      }
      SyncSessionInfo session = sessionRes.session!;

      // أول مرة على الجهاز الثاني: إذا وجدت بيانات على السيرفر نسحبها كاملة ونصفّر الطابور المحلي المؤقت
      if (!initialDone) {
        final regRes = await registerDeviceSession(
          licenseKey: session.licenseKey,
          hwid: session.hwid,
        );
        if (!regRes.ok || regRes.session == null) {
          return regRes;
        }
        session = regRes.session!;

        if (!regRes.hasServerData) {
          return SyncResult(
            ok: true,
            message: 'لا توجد بيانات سابقة على السيرفر بعد',
            hasServerData: false,
            pulledCount: 0,
            session: session,
          );
        }

        // تفريغ أي تعديلات تجريبية قبل سحب بيانات المنشأة الفعلية
        await db.delete('_sync_outbox');
        final pullRes = await _pullDeltaPages(
          db,
          session,
          includeSelf: true,
        );
        if (pullRes.ok) {
          await _writeState(db, _kInitialSyncDone, '1');
          await _writeState(
            db,
            _kLastSyncAt,
            DateTime.now().toUtc().toIso8601String(),
          );
          await _attachTriggersIfNeeded(db);
        }
        return pullRes;
      }

      final afterSeq =
          int.tryParse(await _readState(db, _kLastSeq) ?? '0') ?? 0;
      var pullRes = await _pullDeltaPages(
        db,
        session,
        includeSelf: includeSelf || afterSeq == 0,
      );

      if (!pullRes.ok && pullRes.message.contains('جلسة')) {
        final reReg = await registerDeviceSession(
          licenseKey: session.licenseKey,
          hwid: session.hwid,
        );
        if (reReg.ok && reReg.session != null) {
          pullRes = await _pullDeltaPages(
            db,
            reReg.session!,
            includeSelf: includeSelf || afterSeq == 0,
          );
        }
      }

      if (pullRes.ok) {
        await _writeState(
          db,
          _kLastSyncAt,
          DateTime.now().toUtc().toIso8601String(),
        );
        await _attachTriggersIfNeeded(db);
      }
      return pullRes;
    } catch (e) {
      return SyncResult(ok: false, message: 'تعذر السحب من السيرفر: $e');
    } finally {
      _isSyncing = false;
    }
  }

  /// سحب كامل من البداية (sync_seq = 0) مع تضمين سجلات الجهاز نفسه
  Future<SyncResult> pullAllFromServer() async {
    if (!isConfigured) {
      return const SyncResult(ok: false, message: 'إعدادات Supabase غير ممرّرة');
    }
    if (_isSyncing) {
      return const SyncResult(ok: false, message: 'توجد عملية مزامنة جارية');
    }

    _isSyncing = true;
    try {
      final db = await DbHelper.instance.database;
      await _ensureMetaTables(db);

      final sessionRes = await ensureSession();
      if (!sessionRes.ok || sessionRes.session == null) {
        return sessionRes;
      }

      await _writeState(db, _kLastSeq, '0');
      await db.delete('_sync_outbox');

      final pullRes = await _pullDeltaPages(
        db,
        sessionRes.session!,
        includeSelf: true,
      );
      if (pullRes.ok) {
        await _writeState(db, _kInitialSyncDone, '1');
        await _writeState(
          db,
          _kLastSyncAt,
          DateTime.now().toUtc().toIso8601String(),
        );
        await _attachTriggersIfNeeded(db);
      }
      return pullRes;
    } catch (e) {
      return SyncResult(ok: false, message: 'تعذر السحب الكامل: $e');
    } finally {
      _isSyncing = false;
    }
  }

  /// مزامنة كاملة ذكية: تضمن عدم رفع البيانات التجريبية فوق بيانات السيرفر عند أول ربط
  Future<SyncResult> syncNow({bool silent = false}) async {
    if (!isConfigured) {
      return const SyncResult(ok: false, message: 'إعدادات Supabase غير ممرّرة');
    }
    if (_isSyncing) {
      return const SyncResult(ok: false, message: 'توجد عملية مزامنة جارية');
    }

    _isSyncing = true;
    try {
      final db = await DbHelper.instance.database;
      await _ensureMetaTables(db);

      final sessionRes = await ensureSession();
      if (!sessionRes.ok || sessionRes.session == null) {
        return sessionRes;
      }
      SyncSessionInfo session = sessionRes.session!;

      final initialDone = (await _readState(db, _kInitialSyncDone)) == '1';

      if (!initialDone) {
        final regRes = await registerDeviceSession(
          licenseKey: session.licenseKey,
          hwid: session.hwid,
        );
        if (!regRes.ok || regRes.session == null) {
          return regRes;
        }
        session = regRes.session!;

        if (regRes.hasServerData) {
          // هذا الجهاز الثاني: نسحب بيانات المنشأة من السيرفر أولاً ولا نرفع أي قيم تجريبية
          await db.delete('_sync_outbox');
          final initPull = await _pullDeltaPages(
            db,
            session,
            includeSelf: true,
          );
          if (!initPull.ok) {
            if (!silent) {
              debugPrint('Initial sync pull failed: ${initPull.message}');
            }
            return initPull;
          }
          await _writeState(db, _kInitialSyncDone, '1');
          await _writeState(
            db,
            _kLastSyncAt,
            DateTime.now().toUtc().toIso8601String(),
          );
          await _attachTriggersIfNeeded(db);
          return SyncResult(
            ok: true,
            message: 'تم سحب بيانات المنشأة (${initPull.pulledCount} سجل)',
            pushedCount: 0,
            pulledCount: initPull.pulledCount,
            hasServerData: true,
            session: session,
          );
        }

        // هذا الجهاز الأول على السريال: نأخذ لقطة لبياناته الحالية ونرفعها للسيرفر
        await _ensureUidValuesPopulated(db);
        await _enqueueFullLocalSnapshot(db);
      } else {
        await _attachTriggersIfNeeded(db);
      }

      var pushRes = await _pushLocalChanges(db, session);
      if (!pushRes.ok && pushRes.message.contains('جلسة')) {
        final reReg = await registerDeviceSession(
          licenseKey: session.licenseKey,
          hwid: session.hwid,
        );
        if (reReg.ok && reReg.session != null) {
          session = reReg.session!;
          pushRes = await _pushLocalChanges(db, session);
        }
      }
      if (!pushRes.ok) {
        if (!silent) debugPrint('Sync push failed: ${pushRes.message}');
        return pushRes;
      }

      final pullRes = await _pullDeltaPages(
        db,
        session,
        includeSelf: false,
      );
      if (!pullRes.ok) {
        if (!silent) debugPrint('Sync pull failed: ${pullRes.message}');
        return pullRes;
      }

      if (!initialDone) {
        await _writeState(db, _kInitialSyncDone, '1');
        await _attachTriggersIfNeeded(db);
      }
      await _writeState(
        db,
        _kLastSyncAt,
        DateTime.now().toUtc().toIso8601String(),
      );

      return SyncResult(
        ok: true,
        message:
            'اكتملت المزامنة (رفع: ${pushRes.pushedCount} • سحب: ${pullRes.pulledCount})',
        pushedCount: pushRes.pushedCount,
        pulledCount: pullRes.pulledCount,
        session: session,
      );
    } catch (e) {
      if (!silent) debugPrint('Sync error: $e');
      return SyncResult(ok: false, message: 'خطأ في المزامنة: $e');
    } finally {
      _isSyncing = false;
    }
  }

  // ---------------- تنفيذ الرفع والسحب ----------------

  Future<SyncResult> _pushLocalChanges(
    Database db,
    SyncSessionInfo session,
  ) async {
    final outboxRows = await db.query(
      '_sync_outbox',
      orderBy: 'updated_at ASC',
    );
    if (outboxRows.isEmpty) {
      return SyncResult(ok: true, pushedCount: 0, session: session);
    }

    final existingTables = await _getExistingTables(db);
    final Map<String, _StrSet> colsCache = {};
    final List<_JsonMap> preparedChanges = [];
    final List<_StrMap> preparedAck = [];

    for (final item in outboxRows) {
      final table = '${item['table_name'] ?? ''}'.trim();
      final recordKey = '${item['record_key'] ?? ''}'.trim();
      final op = '${item['op'] ?? 'upsert'}'.trim().toLowerCase();
      final updatedAt =
          '${item['updated_at'] ?? DateTime.now().toUtc().toIso8601String()}';

      if (table.isEmpty || recordKey.isEmpty) continue;
      if (table == 'app_settings' &&
          _localOnlySettingsKeys.contains(recordKey)) {
        await _ackOutboxRow(db, table, recordKey, updatedAt);
        continue;
      }

      if (!existingTables.contains(table)) {
        await _ackOutboxRow(db, table, recordKey, updatedAt);
        continue;
      }

      if (op == 'delete') {
        preparedChanges.add({
          'table_name': table,
          'record_key': recordKey,
          'payload': <String, dynamic>{},
          'client_updated_at': updatedAt,
          'deleted_at': updatedAt,
        });
        preparedAck.add({
          'table_name': table,
          'record_key': recordKey,
          'updated_at': updatedAt,
        });
        continue;
      }

      final cols = colsCache[table] ??= await _getTableColumns(db, table);
      final localRow = await _fetchRowByKey(db, table, recordKey, cols);
      if (localRow == null) {
        // السجل حُذف بعد إضافته إلى الطابور
        preparedChanges.add({
          'table_name': table,
          'record_key': recordKey,
          'payload': <String, dynamic>{},
          'client_updated_at': updatedAt,
          'deleted_at': updatedAt,
        });
      } else {
        final payload = _sanitizePayloadForUpload(table, localRow);
        preparedChanges.add({
          'table_name': table,
          'record_key': recordKey,
          'payload': payload,
          'client_updated_at': updatedAt,
          'deleted_at': null,
        });
      }
      preparedAck.add({
        'table_name': table,
        'record_key': recordKey,
        'updated_at': updatedAt,
      });
    }

    int totalPushed = 0;
    const int chunkSize = 100;

    for (int i = 0; i < preparedChanges.length; i += chunkSize) {
      final end = (i + chunkSize < preparedChanges.length)
          ? i + chunkSize
          : preparedChanges.length;
      final chunkChanges = preparedChanges.sublist(i, end);
      final chunkAck = preparedAck.sublist(i, end);

      final res = await _postRpc('rpc_sync_push', {
        'p_license_key': session.licenseKey,
        'p_hwid': session.hwid,
        'p_session_token': session.sessionToken,
        'p_platform': LicenseService.platformLabel,
        'p_changes': chunkChanges,
      });

      if (res['ok'] != true) {
        return SyncResult(
          ok: false,
          message: '${res['message'] ?? res['error'] ?? 'فشل رفع التغييرات'}',
          pushedCount: totalPushed,
          session: session,
        );
      }

      totalPushed += _asInt(res['pushed']);

      // حذف العناصر التي رُفعت فقط (دون مسح أي تعديل أحدث تم أثناء الرفع)
      final batch = db.batch();
      for (final ack in chunkAck) {
        batch.delete(
          '_sync_outbox',
          where: 'table_name = ? AND record_key = ? AND updated_at = ?',
          whereArgs: [
            ack['table_name'],
            ack['record_key'],
            ack['updated_at'],
          ],
        );
      }
      await batch.commit(noResult: true);
    }

    return SyncResult(
      ok: true,
      pushedCount: totalPushed,
      session: session,
    );
  }

  Future<SyncResult> _pullDeltaPages(
    Database db,
    SyncSessionInfo session, {
    required bool includeSelf,
  }) async {
    int afterSeq = int.tryParse(await _readState(db, _kLastSeq) ?? '0') ?? 0;
    int totalPulled = 0;
    bool hasMore = true;

    final existingTables = await _getExistingTables(db);
    final Map<String, _StrSet> colsCache = {};

    while (hasMore) {
      final res = await _postRpc('rpc_sync_pull', {
        'p_license_key': session.licenseKey,
        'p_hwid': session.hwid,
        'p_session_token': session.sessionToken,
        'p_after_seq': afterSeq,
        'p_limit': 500,
        'p_include_self': includeSelf || afterSeq == 0,
      });

      if (res['ok'] != true) {
        return SyncResult(
          ok: false,
          message: '${res['message'] ?? res['error'] ?? 'فشل سحب التغييرات'}',
          pulledCount: totalPulled,
          session: session,
        );
      }

      final rawChanges = res['changes'];
      final List changes = rawChanges is List ? rawChanges : const [];
      final int nextSeq = _asInt(res['next_seq'], fallback: afterSeq);
      hasMore = res['has_more'] == true;

      if (changes.isNotEmpty) {
        await db.transaction((txn) async {
          await txn.update(
            '_sync_guard',
            {'suppress': 1},
            where: 'id = 1',
          );
          try {
            for (final raw in changes) {
              if (raw is! Map) continue;
              final item = Map<String, dynamic>.from(raw);
              final table = '${item['table_name'] ?? ''}'.trim();
              final recordKey = '${item['record_key'] ?? ''}'.trim();
              if (table.isEmpty || recordKey.isEmpty) continue;
              if (!existingTables.contains(table)) continue;
              if (table == 'app_settings' &&
                  _localOnlySettingsKeys.contains(recordKey)) {
                continue;
              }

              final deletedAt = item['deleted_at'];
              final bool isDeleted =
                  deletedAt != null && '$deletedAt'.trim().isNotEmpty;

              if (isDeleted) {
                await _deleteRecordLocally(txn, table, recordKey);
              } else {
                final payloadRaw = item['payload'];
                if (payloadRaw is! Map) continue;
                final cols =
                    colsCache[table] ??= await _getTableColumns(txn, table);
                await _upsertRecordLocally(
                  txn,
                  table,
                  recordKey,
                  Map<String, dynamic>.from(payloadRaw),
                  cols,
                );
              }
              totalPulled++;
            }
          } finally {
            await txn.update(
              '_sync_guard',
              {'suppress': 0},
              where: 'id = 1',
            );
          }
        });
      }

      if (nextSeq > afterSeq) {
        afterSeq = nextSeq;
        await _writeState(db, _kLastSeq, '$afterSeq');
      } else if (changes.isEmpty) {
        break;
      }
    }

    return SyncResult(
      ok: true,
      pulledCount: totalPulled,
      session: session,
    );
  }

  // ---------------- تجهيز الجداول الداخلية والـ Triggers ----------------

  Future<void> _ensureMetaTables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS _sync_state (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS _sync_guard (
        id INTEGER PRIMARY KEY CHECK (id = 1),
        suppress INTEGER NOT NULL DEFAULT 0
      )
    ''');
    await db.execute(
      'INSERT OR IGNORE INTO _sync_guard (id, suppress) VALUES (1, 0)',
    );
    await db.execute('''
      CREATE TABLE IF NOT EXISTS _sync_outbox (
        table_name TEXT NOT NULL,
        record_key TEXT NOT NULL,
        op TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        PRIMARY KEY (table_name, record_key)
      )
    ''');

    final existingTables = await _getExistingTables(db);
    for (final t in _uidTables) {
      if (!existingTables.contains(t)) continue;
      final cols = await _getTableColumns(db, t);
      if (!cols.contains('sync_uid')) {
        try {
          await db.execute('ALTER TABLE $t ADD COLUMN sync_uid TEXT');
        } catch (_) {}
      }
      try {
        await db.execute(
          'CREATE UNIQUE INDEX IF NOT EXISTS idx_${t}_sync_uid ON $t(sync_uid)',
        );
      } catch (_) {}
    }
  }

  Future<void> _ensureUidValuesPopulated(Database db) async {
    final existingTables = await _getExistingTables(db);
    await db.update('_sync_guard', {'suppress': 1}, where: 'id = 1');
    try {
      for (final t in _uidTables) {
        if (!existingTables.contains(t)) continue;
        await db.execute('''
          UPDATE $t
          SET sync_uid = lower(hex(randomblob(8))) || '-' || id
          WHERE sync_uid IS NULL OR TRIM(sync_uid) = ''
        ''');
      }
    } finally {
      await db.update('_sync_guard', {'suppress': 0}, where: 'id = 1');
    }
  }

  Future<void> _attachTriggersIfNeeded(Database db) async {
    if (!identical(_triggersAttachedDb, db)) {
      final existingTables = await _getExistingTables(db);
      const String nowExpr = "strftime('%Y-%m-%dT%H:%M:%fZ', 'now')";

      for (final table in _syncedTables) {
        if (!existingTables.contains(table)) continue;
        final exprs = _triggerKeyExpressions(table);
        if (exprs == null) continue;
        final newKey = exprs[0];
        final oldKey = exprs[1];

        final String extraNewFilter = table == 'app_settings'
            ? " AND NEW.key NOT IN ('factory_reset_done', 'system_mode', 'purchased_reset_at')"
            : '';
        final String extraOldFilter = table == 'app_settings'
            ? " AND OLD.key NOT IN ('factory_reset_done', 'system_mode', 'purchased_reset_at')"
            : '';

        if (_uidTables.contains(table)) {
          await db.execute('''
            CREATE TRIGGER IF NOT EXISTS trg_sync_${table}_ai_uid
            AFTER INSERT ON $table
            WHEN (NEW.sync_uid IS NULL OR TRIM(NEW.sync_uid) = '')
            BEGIN
              UPDATE $table
              SET sync_uid = lower(hex(randomblob(8))) || '-' || NEW.id
              WHERE id = NEW.id;
            END
          ''');
          await db.execute('''
            CREATE TRIGGER IF NOT EXISTS trg_sync_${table}_ai
            AFTER INSERT ON $table
            WHEN (SELECT suppress FROM _sync_guard WHERE id = 1) = 0
              AND NEW.sync_uid IS NOT NULL AND TRIM(NEW.sync_uid) != ''
            BEGIN
              INSERT OR REPLACE INTO _sync_outbox (table_name, record_key, op, updated_at)
              VALUES ('$table', $newKey, 'upsert', $nowExpr);
            END
          ''');
          await db.execute('''
            CREATE TRIGGER IF NOT EXISTS trg_sync_${table}_au
            AFTER UPDATE ON $table
            WHEN (SELECT suppress FROM _sync_guard WHERE id = 1) = 0
              AND NEW.sync_uid IS NOT NULL AND TRIM(NEW.sync_uid) != ''
            BEGIN
              INSERT OR REPLACE INTO _sync_outbox (table_name, record_key, op, updated_at)
              VALUES ('$table', $newKey, 'upsert', $nowExpr);
            END
          ''');
          await db.execute('''
            CREATE TRIGGER IF NOT EXISTS trg_sync_${table}_ad
            AFTER DELETE ON $table
            WHEN (SELECT suppress FROM _sync_guard WHERE id = 1) = 0
              AND OLD.sync_uid IS NOT NULL AND TRIM(OLD.sync_uid) != ''
            BEGIN
              INSERT OR REPLACE INTO _sync_outbox (table_name, record_key, op, updated_at)
              VALUES ('$table', $oldKey, 'delete', $nowExpr);
            END
          ''');
        } else {
          await db.execute('''
            CREATE TRIGGER IF NOT EXISTS trg_sync_${table}_ai
            AFTER INSERT ON $table
            WHEN (SELECT suppress FROM _sync_guard WHERE id = 1) = 0
              AND ($newKey) IS NOT NULL AND ($newKey) != ''$extraNewFilter
            BEGIN
              INSERT OR REPLACE INTO _sync_outbox (table_name, record_key, op, updated_at)
              VALUES ('$table', $newKey, 'upsert', $nowExpr);
            END
          ''');
          await db.execute('''
            CREATE TRIGGER IF NOT EXISTS trg_sync_${table}_au
            AFTER UPDATE ON $table
            WHEN (SELECT suppress FROM _sync_guard WHERE id = 1) = 0
              AND ($newKey) IS NOT NULL AND ($newKey) != ''$extraNewFilter
            BEGIN
              INSERT OR REPLACE INTO _sync_outbox (table_name, record_key, op, updated_at)
              VALUES ('$table', $newKey, 'upsert', $nowExpr);
            END
          ''');
          await db.execute('''
            CREATE TRIGGER IF NOT EXISTS trg_sync_${table}_au_ren
            AFTER UPDATE ON $table
            WHEN (SELECT suppress FROM _sync_guard WHERE id = 1) = 0
              AND ($oldKey) IS NOT NULL AND ($oldKey) != ''
              AND ($oldKey) != ($newKey)$extraOldFilter
            BEGIN
              INSERT OR REPLACE INTO _sync_outbox (table_name, record_key, op, updated_at)
              VALUES ('$table', $oldKey, 'delete', $nowExpr);
            END
          ''');
          await db.execute('''
            CREATE TRIGGER IF NOT EXISTS trg_sync_${table}_ad
            AFTER DELETE ON $table
            WHEN (SELECT suppress FROM _sync_guard WHERE id = 1) = 0
              AND ($oldKey) IS NOT NULL AND ($oldKey) != ''$extraOldFilter
            BEGIN
              INSERT OR REPLACE INTO _sync_outbox (table_name, record_key, op, updated_at)
              VALUES ('$table', $oldKey, 'delete', $nowExpr);
            END
          ''');
        }
      }

      _triggersAttachedDb = db;
    }
  }

  List<String>? _triggerKeyExpressions(String table) {
    switch (table) {
      case 'app_settings':
        return ["TRIM(COALESCE(NEW.key, ''))", "TRIM(COALESCE(OLD.key, ''))"];
      case 'currencies':
        return [
          "UPPER(TRIM(COALESCE(NEW.code, '')))",
          "UPPER(TRIM(COALESCE(OLD.code, '')))",
        ];
      case 'accounts':
        return ["TRIM(COALESCE(NEW.code, ''))", "TRIM(COALESCE(OLD.code, ''))"];
      case 'warehouses':
        return ["TRIM(COALESCE(NEW.name, ''))", "TRIM(COALESCE(OLD.name, ''))"];
      case 'items':
        return [
          "TRIM(COALESCE(NEW.barcode, ''))",
          "TRIM(COALESCE(OLD.barcode, ''))",
        ];
      case 'warehouse_stock':
        return [
          "COALESCE(NULLIF(TRIM(COALESCE(NEW.item_barcode, '')), ''), TRIM(COALESCE(NEW.item_name, ''))) || '|' || TRIM(COALESCE(NEW.warehouse_name, ''))",
          "COALESCE(NULLIF(TRIM(COALESCE(OLD.item_barcode, '')), ''), TRIM(COALESCE(OLD.item_name, ''))) || '|' || TRIM(COALESCE(OLD.warehouse_name, ''))",
        ];
      case 'item_serials':
        return [
          "UPPER(TRIM(COALESCE(NEW.serial_no, '')))",
          "UPPER(TRIM(COALESCE(OLD.serial_no, '')))",
        ];
      case 'invoices':
        return [
          "TRIM(COALESCE(NEW.invoice_no, ''))",
          "TRIM(COALESCE(OLD.invoice_no, ''))",
        ];
      case 'vouchers':
        return [
          "TRIM(COALESCE(NEW.voucher_no, ''))",
          "TRIM(COALESCE(OLD.voucher_no, ''))",
        ];
      case 'invoice_items':
      case 'journal_entries':
      case 'stock_adjustments':
      case 'stock_transfers':
        return [
          "TRIM(COALESCE(NEW.sync_uid, ''))",
          "TRIM(COALESCE(OLD.sync_uid, ''))",
        ];
      case 'users':
      case 'erp_users':
        return [
          "LOWER(TRIM(COALESCE(NEW.username, '')))",
          "LOWER(TRIM(COALESCE(OLD.username, '')))",
        ];
      case 'role_permissions':
        return [
          "TRIM(COALESCE(NEW.role, '')) || '|' || TRIM(COALESCE(NEW.permission_key, ''))",
          "TRIM(COALESCE(OLD.role, '')) || '|' || TRIM(COALESCE(OLD.permission_key, ''))",
        ];
      default:
        return null;
    }
  }

  Future<void> _enqueueFullLocalSnapshot(Database db) async {
    final existingTables = await _getExistingTables(db);
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final batch = db.batch();

    for (final table in _syncedTables) {
      if (!existingTables.contains(table)) continue;
      final rows = await db.query(table);
      for (final raw in rows) {
        final key = _buildRecordKey(table, raw);
        if (key == null || key.isEmpty) continue;
        if (table == 'app_settings' && _localOnlySettingsKeys.contains(key)) {
          continue;
        }
        batch.insert(
          '_sync_outbox',
          {
            'table_name': table,
            'record_key': key,
            'op': 'upsert',
            'updated_at': nowIso,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    }

    await batch.commit(noResult: true);
  }

  // ---------------- قراءة وكتابة الصفوف حسب المفتاح الطبيعي ----------------

  String? _buildRecordKey(String table, _DbRow row) {
    switch (table) {
      case 'app_settings':
        final k = '${row['key'] ?? ''}'.trim();
        return k.isEmpty ? null : k;
      case 'currencies':
        final c = '${row['code'] ?? ''}'.trim().toUpperCase();
        return c.isEmpty ? null : c;
      case 'accounts':
        final c = '${row['code'] ?? ''}'.trim();
        return c.isEmpty ? null : c;
      case 'warehouses':
        final n = '${row['name'] ?? ''}'.trim();
        return n.isEmpty ? null : n;
      case 'items':
        final b = '${row['barcode'] ?? ''}'.trim();
        return b.isEmpty ? null : b;
      case 'warehouse_stock':
        final bc = '${row['item_barcode'] ?? ''}'.trim();
        final name = '${row['item_name'] ?? ''}'.trim();
        final wh = '${row['warehouse_name'] ?? ''}'.trim();
        final head = bc.isNotEmpty ? bc : name;
        if (head.isEmpty || wh.isEmpty) return null;
        return '$head|$wh';
      case 'item_serials':
        final sn = '${row['serial_no'] ?? ''}'.trim().toUpperCase();
        return sn.isEmpty ? null : sn;
      case 'invoices':
        final inv = '${row['invoice_no'] ?? ''}'.trim();
        return inv.isEmpty ? null : inv;
      case 'vouchers':
        final v = '${row['voucher_no'] ?? ''}'.trim();
        return v.isEmpty ? null : v;
      case 'invoice_items':
      case 'journal_entries':
      case 'stock_adjustments':
      case 'stock_transfers':
        final uid = '${row['sync_uid'] ?? ''}'.trim();
        return uid.isEmpty ? null : uid;
      case 'users':
      case 'erp_users':
        final u = '${row['username'] ?? ''}'.trim().toLowerCase();
        return u.isEmpty ? null : u;
      case 'role_permissions':
        final role = '${row['role'] ?? ''}'.trim();
        final perm = '${row['permission_key'] ?? ''}'.trim();
        if (role.isEmpty || perm.isEmpty) return null;
        return '$role|$perm';
      default:
        return null;
    }
  }

  Future<_DbRow?> _fetchRowByKey(
    Database db,
    String table,
    String recordKey,
    _StrSet cols,
  ) async {
    List<_DbRow> rows;
    switch (table) {
      case 'app_settings':
        rows = await db.query(table, where: 'key = ?', whereArgs: [recordKey], limit: 1);
        break;
      case 'currencies':
        rows = await db.query(table, where: 'UPPER(code) = UPPER(?)', whereArgs: [recordKey], limit: 1);
        break;
      case 'accounts':
        rows = await db.query(table, where: 'code = ?', whereArgs: [recordKey], limit: 1);
        break;
      case 'warehouses':
        rows = await db.query(table, where: 'TRIM(name) = TRIM(?)', whereArgs: [recordKey], limit: 1);
        break;
      case 'items':
        rows = await db.query(table, where: 'barcode = ?', whereArgs: [recordKey], limit: 1);
        break;
      case 'warehouse_stock':
        final sep = recordKey.lastIndexOf('|');
        if (sep <= 0) return null;
        final head = recordKey.substring(0, sep).trim();
        final wh = recordKey.substring(sep + 1).trim();
        rows = await db.query(
          table,
          where: 'TRIM(item_barcode) = ? AND TRIM(warehouse_name) = ?',
          whereArgs: [head, wh],
          limit: 1,
        );
        if (rows.isEmpty) {
          rows = await db.query(
            table,
            where: "TRIM(item_name) = ? AND TRIM(warehouse_name) = ? AND (item_barcode IS NULL OR TRIM(item_barcode) = '')",
            whereArgs: [head, wh],
            limit: 1,
          );
        }
        break;
      case 'item_serials':
        rows = await db.query(
          table,
          where: 'UPPER(TRIM(serial_no)) = UPPER(?)',
          whereArgs: [recordKey],
          limit: 1,
        );
        break;
      case 'invoices':
        rows = await db.query(table, where: 'invoice_no = ?', whereArgs: [recordKey], limit: 1);
        break;
      case 'vouchers':
        rows = await db.query(table, where: 'voucher_no = ?', whereArgs: [recordKey], limit: 1);
        break;
      case 'invoice_items':
      case 'journal_entries':
      case 'stock_adjustments':
      case 'stock_transfers':
        if (!cols.contains('sync_uid')) return null;
        rows = await db.query(table, where: 'sync_uid = ?', whereArgs: [recordKey], limit: 1);
        break;
      case 'users':
      case 'erp_users':
        rows = await db.query(
          table,
          where: 'LOWER(TRIM(username)) = LOWER(?)',
          whereArgs: [recordKey],
          limit: 1,
        );
        break;
      case 'role_permissions':
        final sep = recordKey.lastIndexOf('|');
        if (sep <= 0) return null;
        rows = await db.query(
          table,
          where: 'TRIM(role) = ? AND TRIM(permission_key) = ?',
          whereArgs: [
            recordKey.substring(0, sep).trim(),
            recordKey.substring(sep + 1).trim(),
          ],
          limit: 1,
        );
        break;
      default:
        return null;
    }
    return rows.isEmpty ? null : rows.first;
  }

  _JsonMap _sanitizePayloadForUpload(
    String table,
    _DbRow row,
  ) {
    final copy = Map<String, dynamic>.from(row);
    if (_autoIdTables.contains(table)) {
      copy.remove('id');
    }
    if (_localItemIdTables.contains(table)) {
      copy.remove('item_id');
    }
    return copy;
  }

  _DbRow _filterRowToColumns(
    String table,
    _JsonMap raw,
    _StrSet cols,
  ) {
    final _DbRow clean = {};
    for (final entry in raw.entries) {
      final k = entry.key;
      if (!cols.contains(k)) continue;
      if (_autoIdTables.contains(table) && k == 'id') continue;
      if (_localItemIdTables.contains(table) && k == 'item_id') continue;
      final v = entry.value;
      if (v is bool) {
        clean[k] = v ? 1 : 0;
      } else {
        clean[k] = v;
      }
    }
    return clean;
  }

  Future<void> _upsertRecordLocally(
    Transaction txn,
    String table,
    String recordKey,
    _JsonMap payload,
    _StrSet cols,
  ) async {
    final row = _filterRowToColumns(table, payload, cols);
    if (row.isNotEmpty) {
      if (table == 'app_settings') {
        row['key'] = '${row['key'] ?? recordKey}'.trim();
        row['value'] = '${row['value'] ?? ''}';
        await txn.insert(
          table,
          row,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      } else if (table == 'currencies') {
        row['code'] = '${row['code'] ?? recordKey}'.trim().toUpperCase();
        await txn.insert(
          table,
          row,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      } else if (table == 'accounts' ||
          table == 'items' ||
          table == 'invoices' ||
          table == 'vouchers') {
        await txn.insert(
          table,
          row,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      } else if (table == 'warehouses') {
        final name = '${row['name'] ?? recordKey}'.trim();
        if (name.isNotEmpty) {
          row['name'] = name;
          final existing = await txn.query(
            table,
            columns: ['id'],
            where: 'TRIM(name) = TRIM(?)',
            whereArgs: [name],
            limit: 1,
          );
          if (existing.isNotEmpty) {
            await txn.update(
              table,
              row,
              where: 'id = ?',
              whereArgs: [existing.first['id']],
            );
          } else {
            await txn.insert(
              table,
              row,
              conflictAlgorithm: ConflictAlgorithm.ignore,
            );
          }
        }
      } else if (table == 'warehouse_stock') {
        final bc = '${row['item_barcode'] ?? ''}'.trim();
        final name = '${row['item_name'] ?? ''}'.trim();
        final wh = '${row['warehouse_name'] ?? ''}'.trim();
        if (wh.isNotEmpty && (bc.isNotEmpty || name.isNotEmpty)) {
          row['item_barcode'] = bc;
          row['warehouse_name'] = wh;
          final existing = bc.isNotEmpty
              ? await txn.query(
                  table,
                  columns: ['id'],
                  where: 'TRIM(item_barcode) = ? AND TRIM(warehouse_name) = ?',
                  whereArgs: [bc, wh],
                  limit: 1,
                )
              : await txn.query(
                  table,
                  columns: ['id'],
                  where:
                      "TRIM(item_name) = ? AND TRIM(warehouse_name) = ? AND (item_barcode IS NULL OR TRIM(item_barcode) = '')",
                  whereArgs: [name, wh],
                  limit: 1,
                );
          if (existing.isNotEmpty) {
            await txn.update(
              table,
              row,
              where: 'id = ?',
              whereArgs: [existing.first['id']],
            );
          } else {
            await txn.insert(table, row);
          }
        }
      } else if (table == 'item_serials') {
        final sn = '${row['serial_no'] ?? recordKey}'.trim();
        if (sn.isNotEmpty) {
          row['serial_no'] = sn;
          final existing = await txn.query(
            table,
            columns: ['id'],
            where: 'UPPER(TRIM(serial_no)) = UPPER(?)',
            whereArgs: [sn],
            limit: 1,
          );
          if (existing.isNotEmpty) {
            await txn.update(
              table,
              row,
              where: 'id = ?',
              whereArgs: [existing.first['id']],
            );
          } else {
            await txn.insert(
              table,
              row,
              conflictAlgorithm: ConflictAlgorithm.ignore,
            );
          }
        }
      } else if (table == 'users' || table == 'erp_users') {
        final uname = '${row['username'] ?? recordKey}'.trim();
        if (uname.isNotEmpty) {
          row['username'] = uname;
          final existing = await txn.query(
            table,
            columns: ['id'],
            where: 'LOWER(TRIM(username)) = LOWER(?)',
            whereArgs: [uname],
            limit: 1,
          );
          if (existing.isNotEmpty) {
            await txn.update(
              table,
              row,
              where: 'id = ?',
              whereArgs: [existing.first['id']],
            );
          } else {
            await txn.insert(
              table,
              row,
              conflictAlgorithm: ConflictAlgorithm.ignore,
            );
          }
        }
      } else if (table == 'role_permissions') {
        final sep = recordKey.lastIndexOf('|');
        final role =
            '${row['role'] ?? (sep > 0 ? recordKey.substring(0, sep) : '')}'
                .trim();
        final perm =
            '${row['permission_key'] ?? (sep > 0 ? recordKey.substring(sep + 1) : '')}'
                .trim();
        if (role.isNotEmpty && perm.isNotEmpty) {
          row['role'] = role;
          row['permission_key'] = perm;
          final existing = await txn.query(
            table,
            columns: ['id'],
            where: 'TRIM(role) = ? AND TRIM(permission_key) = ?',
            whereArgs: [role, perm],
            limit: 1,
          );
          if (existing.isNotEmpty) {
            await txn.update(
              table,
              row,
              where: 'id = ?',
              whereArgs: [existing.first['id']],
            );
          } else {
            await txn.insert(
              table,
              row,
              conflictAlgorithm: ConflictAlgorithm.ignore,
            );
          }
        }
      } else if (_uidTables.contains(table) && cols.contains('sync_uid')) {
        row['sync_uid'] = recordKey;
        final existing = await txn.query(
          table,
          columns: ['id'],
          where: 'sync_uid = ?',
          whereArgs: [recordKey],
          limit: 1,
        );
        if (existing.isNotEmpty) {
          await txn.update(
            table,
            row,
            where: 'id = ?',
            whereArgs: [existing.first['id']],
          );
        } else {
          await txn.insert(
            table,
            row,
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
        }
      }
    }
  }

  Future<void> _deleteRecordLocally(
    Transaction txn,
    String table,
    String recordKey,
  ) async {
    switch (table) {
      case 'app_settings':
        await txn.delete(table, where: 'key = ?', whereArgs: [recordKey]);
        break;
      case 'currencies':
        await txn.delete(
          table,
          where: 'UPPER(code) = UPPER(?)',
          whereArgs: [recordKey],
        );
        break;
      case 'accounts':
        await txn.delete(table, where: 'code = ?', whereArgs: [recordKey]);
        break;
      case 'warehouses':
        await txn.delete(
          table,
          where: 'TRIM(name) = TRIM(?)',
          whereArgs: [recordKey],
        );
        break;
      case 'items':
        await txn.delete(table, where: 'barcode = ?', whereArgs: [recordKey]);
        break;
      case 'warehouse_stock':
        final sep = recordKey.lastIndexOf('|');
        if (sep > 0) {
          final head = recordKey.substring(0, sep).trim();
          final wh = recordKey.substring(sep + 1).trim();
          final deleted = await txn.delete(
            table,
            where: 'TRIM(item_barcode) = ? AND TRIM(warehouse_name) = ?',
            whereArgs: [head, wh],
          );
          if (deleted == 0) {
            await txn.delete(
              table,
              where:
                  "TRIM(item_name) = ? AND TRIM(warehouse_name) = ? AND (item_barcode IS NULL OR TRIM(item_barcode) = '')",
              whereArgs: [head, wh],
            );
          }
        }
        break;
      case 'item_serials':
        await txn.delete(
          table,
          where: 'UPPER(TRIM(serial_no)) = UPPER(?)',
          whereArgs: [recordKey],
        );
        break;
      case 'invoices':
        await txn.delete(
          table,
          where: 'invoice_no = ?',
          whereArgs: [recordKey],
        );
        break;
      case 'vouchers':
        await txn.delete(
          table,
          where: 'voucher_no = ?',
          whereArgs: [recordKey],
        );
        break;
      case 'invoice_items':
      case 'journal_entries':
      case 'stock_adjustments':
      case 'stock_transfers':
        await txn.delete(table, where: 'sync_uid = ?', whereArgs: [recordKey]);
        break;
      case 'users':
      case 'erp_users':
        await txn.delete(
          table,
          where: 'LOWER(TRIM(username)) = LOWER(?)',
          whereArgs: [recordKey],
        );
        break;
      case 'role_permissions':
        final sep = recordKey.lastIndexOf('|');
        if (sep > 0) {
          await txn.delete(
            table,
            where: 'TRIM(role) = ? AND TRIM(permission_key) = ?',
            whereArgs: [
              recordKey.substring(0, sep).trim(),
              recordKey.substring(sep + 1).trim(),
            ],
          );
        }
        break;
    }
  }

  // ---------------- أدوات مساعدة ----------------

  Future<_JsonMap> _postRpc(
    String rpcName,
    _JsonMap body,
  ) async {
    try {
      final uri = Uri.parse('$_baseUrl/rest/v1/rpc/$rpcName');
      final res = await http
          .post(uri, headers: _headers, body: jsonEncode(body))
          .timeout(const Duration(seconds: 25));

      final decoded = jsonDecode(utf8.decode(res.bodyBytes));
      if (res.statusCode >= 200 && res.statusCode < 300) {
        if (decoded is Map) {
          return Map<String, dynamic>.from(decoded);
        }
        return {'ok': false, 'message': 'استجابة غير متوقعة من السيرفر'};
      }

      if (decoded is Map) {
        return {
          'ok': false,
          'message':
              '${decoded['message'] ?? decoded['error'] ?? 'خطأ HTTP ${res.statusCode}'}',
        };
      }
      return {'ok': false, 'message': 'خطأ من السيرفر (HTTP ${res.statusCode})'};
    } catch (e) {
      return {'ok': false, 'message': 'تعذر الاتصال بالسيرفر: $e'};
    }
  }

  Future<SyncSessionInfo?> _loadSession(Database db) async {
    final tenantId = await _readState(db, _kTenantId);
    final key = await _readState(db, _kLicenseKey);
    final hwid = await _readState(db, _kHwid);
    final token = await _readState(db, _kSessionToken);
    if (tenantId == null || key == null || hwid == null || token == null) {
      return null;
    }
    if (tenantId.isEmpty || key.isEmpty || hwid.isEmpty || token.isEmpty) {
      return null;
    }
    return SyncSessionInfo(
      tenantId: tenantId,
      licenseKey: key,
      hwid: hwid,
      sessionToken: token,
      shopName: await _readState(db, _kShopName) ?? '',
      activeDevices:
          int.tryParse(await _readState(db, _kActiveDevices) ?? '1') ?? 1,
      maxDevices: int.tryParse(await _readState(db, _kMaxDevices) ?? '1') ?? 1,
    );
  }

  Future<void> _resetSyncCursor(Database db) async {
    await _writeState(db, _kLastSeq, '0');
    await _writeState(db, _kInitialSyncDone, '0');
    await _writeState(db, _kSessionToken, '');
    await db.delete('_sync_outbox');
  }

  Future<String?> _readState(Database db, String key) async {
    final rows = await db.query(
      '_sync_state',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final val = rows.first['value'];
    return val == null ? null : '$val';
  }

  Future<void> _writeState(Database db, String key, String value) async {
    await db.insert(
      '_sync_state',
      {'key': key, 'value': value},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> _ackOutboxRow(
    Database db,
    String table,
    String recordKey,
    String updatedAt,
  ) async {
    await db.delete(
      '_sync_outbox',
      where: 'table_name = ? AND record_key = ? AND updated_at = ?',
      whereArgs: [table, recordKey, updatedAt],
    );
  }

  Future<_StrSet> _getExistingTables(DatabaseExecutor db) async {
    final rows = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table'",
    );
    return rows
        .map((r) => '${r['name'] ?? ''}'.trim())
        .where((n) => n.isNotEmpty)
        .toSet();
  }

  Future<_StrSet> _getTableColumns(
    DatabaseExecutor db,
    String tableName,
  ) async {
    final _StrSet cols = {};
    try {
      final rows = await db.rawQuery('PRAGMA table_info($tableName)');
      for (final r in rows) {
        final name = '${r['name'] ?? ''}'.trim();
        if (name.isNotEmpty) cols.add(name);
      }
    } catch (_) {}
    return cols;
  }

  int _asInt(dynamic v, {int fallback = 0}) {
    if (v is num) return v.toInt();
    return int.tryParse('${v ?? ''}') ?? fallback;
  }
}
