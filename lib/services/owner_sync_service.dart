import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart' show DatabaseExecutor;

import '../database/db_helper.dart';
import 'currency_service.dart';

typedef OwnerJsonMap = Map<String, dynamic>;
typedef OwnerJsonList = List<OwnerJsonMap>;
typedef _SqlRow = Map<String, Object?>;
typedef _ColumnSet = Set<String>;
typedef _StringMap = Map<String, String>;

class OwnerSyncConfig {
  final bool enabled;
  final String role; // 'host' | 'viewer' | 'off'
  final String storeId;
  final String pairingToken;
  final String companyName;
  final String currency;
  final bool autoPushEnabled;
  final int intervalMinutes;
  final String lastPushAt;
  final String lastPullAt;
  final String lastStatus;
  final String lastError;

  const OwnerSyncConfig({
    this.enabled = false,
    this.role = 'off',
    this.storeId = '',
    this.pairingToken = '',
    this.companyName = '',
    this.currency = 'YER',
    this.autoPushEnabled = true,
    this.intervalMinutes = 5,
    this.lastPushAt = '',
    this.lastPullAt = '',
    this.lastStatus = '',
    this.lastError = '',
  });

  bool get isHost => role == 'host';
  bool get isViewer => role == 'viewer';
  bool get isConfigured =>
      storeId.trim().isNotEmpty && pairingToken.trim().isNotEmpty;

  OwnerSyncConfig copyWith({
    bool? enabled,
    String? role,
    String? storeId,
    String? pairingToken,
    String? companyName,
    String? currency,
    bool? autoPushEnabled,
    int? intervalMinutes,
    String? lastPushAt,
    String? lastPullAt,
    String? lastStatus,
    String? lastError,
  }) {
    return OwnerSyncConfig(
      enabled: enabled ?? this.enabled,
      role: role ?? this.role,
      storeId: storeId ?? this.storeId,
      pairingToken: pairingToken ?? this.pairingToken,
      companyName: companyName ?? this.companyName,
      currency: currency ?? this.currency,
      autoPushEnabled: autoPushEnabled ?? this.autoPushEnabled,
      intervalMinutes: intervalMinutes ?? this.intervalMinutes,
      lastPushAt: lastPushAt ?? this.lastPushAt,
      lastPullAt: lastPullAt ?? this.lastPullAt,
      lastStatus: lastStatus ?? this.lastStatus,
      lastError: lastError ?? this.lastError,
    );
  }

  OwnerJsonMap toMap() {
    return {
      'enabled': enabled,
      'role': role,
      'store_id': storeId,
      'pairing_token': pairingToken,
      'company_name': companyName,
      'currency': currency,
      'auto_push_enabled': autoPushEnabled,
      'interval_minutes': intervalMinutes,
      'last_push_at': lastPushAt,
      'last_pull_at': lastPullAt,
      'last_status': lastStatus,
      'last_error': lastError,
    };
  }
}

class OwnerSyncResult {
  final bool ok;
  final String message;
  final OwnerJsonMap? snapshot;
  final int statusCode;
  final String syncedAt;

  const OwnerSyncResult({
    required this.ok,
    required this.message,
    this.snapshot,
    this.statusCode = 0,
    this.syncedAt = '',
  });

  factory OwnerSyncResult.success(
    String message, {
    OwnerJsonMap? snapshot,
    int statusCode = 200,
    String syncedAt = '',
  }) {
    return OwnerSyncResult(
      ok: true,
      message: message,
      snapshot: snapshot,
      statusCode: statusCode,
      syncedAt: syncedAt,
    );
  }

  factory OwnerSyncResult.failure(
    String message, {
    int statusCode = 0,
  }) {
    return OwnerSyncResult(
      ok: false,
      message: message,
      statusCode: statusCode,
    );
  }
}

class _HttpRpcResponse {
  final bool ok;
  final int statusCode;
  final dynamic decoded;
  final String errorMessage;

  const _HttpRpcResponse({
    required this.ok,
    required this.statusCode,
    this.decoded,
    this.errorMessage = '',
  });
}

class OwnerSyncService {
  OwnerSyncService._();

  static final OwnerSyncService instance = OwnerSyncService._();

  static const String rpcUpsertSnapshot = 'upsert_owner_snapshot';
  static const String rpcFetchSnapshot = 'fetch_owner_snapshot';
  static const String qrPayloadType = 'onyx_owner_sync';

  static const String _prefPrefix = 'onyx_';
  static const String _kEnabled = 'owner_sync_enabled';
  static const String _kRole = 'owner_sync_role';
  static const String _kStoreId = 'owner_sync_store_id';
  static const String _kToken = 'owner_sync_pairing_token';
  static const String _kCompany = 'owner_sync_company_name';
  static const String _kCurrency = 'owner_sync_currency';
  static const String _kAutoPush = 'owner_sync_auto_push';
  static const String _kInterval = 'owner_sync_interval_min';
  static const String _kLastPush = 'owner_sync_last_push_at';
  static const String _kLastPull = 'owner_sync_last_pull_at';
  static const String _kLastStatus = 'owner_sync_last_status';
  static const String _kLastError = 'owner_sync_last_error';
  static const String _kCachedSnapshot = 'owner_sync_cached_snapshot';

  static const String _prefCachedSnapshotKey = 'onyx_owner_sync_cached_snapshot';

  final ValueNotifier<OwnerSyncConfig> configNotifier =
      ValueNotifier<OwnerSyncConfig>(const OwnerSyncConfig());
  final ValueNotifier<bool> syncingNotifier = ValueNotifier<bool>(false);

  Timer? _autoTimer;
  bool _pushInFlight = false;
  bool _pullInFlight = false;
  String _activeUrl = '';
  String _activeAnonKey = '';

  // ---------------------------------------------------------------------------
  // Auto-push lifecycle (called from DashboardScreen)
  // ---------------------------------------------------------------------------

  Future<void> startAutoPushIfEnabled({
    required String supabaseUrl,
    required String supabaseAnonKey,
    bool pushImmediately = true,
  }) async {
    stopAutoPushTimer();

    final cleanUrl = _cleanBaseUrl(supabaseUrl);
    final cleanKey = supabaseAnonKey.trim();
    _activeUrl = cleanUrl;
    _activeAnonKey = cleanKey;

    if (cleanUrl.isEmpty || cleanKey.isEmpty) return;

    final cfg = await loadConfig();
    if (!cfg.enabled || !cfg.isHost || !cfg.autoPushEnabled || !cfg.isConfigured) {
      return;
    }

    final safeMinutes = cfg.intervalMinutes.clamp(1, 120);
    _autoTimer = Timer.periodic(Duration(minutes: safeMinutes), (_) {
      if (_activeUrl.isEmpty || _activeAnonKey.isEmpty) return;
      unawaited(
        pushSnapshotNow(
          supabaseUrl: _activeUrl,
          supabaseAnonKey: _activeAnonKey,
        ),
      );
    });

    if (pushImmediately) {
      unawaited(
        pushSnapshotNow(
          supabaseUrl: cleanUrl,
          supabaseAnonKey: cleanKey,
        ),
      );
    }
  }

  void stopAutoPushTimer() {
    _autoTimer?.cancel();
    _autoTimer = null;
  }

  // ---------------------------------------------------------------------------
  // Configuration & Pairing
  // ---------------------------------------------------------------------------

  Future<void> _ensureTables(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS app_settings (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL DEFAULT ''
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS paired_devices (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        device_label TEXT NOT NULL DEFAULT '',
        store_id TEXT NOT NULL DEFAULT '',
        role TEXT NOT NULL DEFAULT 'viewer',
        paired_at TEXT NOT NULL DEFAULT '',
        last_sync_at TEXT NOT NULL DEFAULT '',
        is_active INTEGER NOT NULL DEFAULT 1
      )
    ''');
  }

  Future<_StringMap> _readRawSettings() async {
    final _StringMap data = {};

    try {
      final prefs = await SharedPreferences.getInstance();
      for (final key in prefs.getKeys()) {
        if (key.startsWith(_prefPrefix)) {
          final cleanKey = key.substring(_prefPrefix.length);
          final val = prefs.get(key);
          if (val != null) data[cleanKey] = '$val';
        }
      }
    } catch (_) {}

    try {
      final db = await DbHelper.instance.database;
      await _ensureTables(db);
      final rows = await db.query('app_settings');
      for (final r in rows) {
        final m = _toMap(r);
        final k = '${m['key'] ?? ''}'.trim();
        if (k.isNotEmpty) data[k] = '${m['value'] ?? ''}';
      }
    } catch (_) {}

    return data;
  }

  Future<void> _writeSettings(_StringMap values) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final entry in values.entries) {
        await prefs.setString('$_prefPrefix${entry.key}', entry.value);
      }
    } catch (_) {}

    try {
      final db = await DbHelper.instance.database;
      await _ensureTables(db);
      for (final entry in values.entries) {
        await db.rawInsert(
          'INSERT OR REPLACE INTO app_settings (key, value) VALUES (?, ?)',
          [entry.key, entry.value],
        );
      }
    } catch (_) {}
  }

  Future<OwnerSyncConfig> loadConfig() async {
    final raw = await _readRawSettings();
    final roleRaw = (raw[_kRole] ?? 'off').trim().toLowerCase();
    final role = (roleRaw == 'host' || roleRaw == 'viewer') ? roleRaw : 'off';
    final currencyRaw =
        raw[_kCurrency] ?? raw['currency'] ?? CurrencyService.instance.code;
    final intervalParsed = _toInt(raw[_kInterval]);
    final cfg = OwnerSyncConfig(
      enabled: _toBool(raw[_kEnabled], false),
      role: role,
      storeId: (raw[_kStoreId] ?? '').trim(),
      pairingToken: (raw[_kToken] ?? '').trim(),
      companyName:
          (raw[_kCompany] ?? raw['company_name'] ?? 'أونكس نبراس للتجارة').trim(),
      currency: CurrencyService.normalizeCode(currencyRaw),
      autoPushEnabled: _toBool(raw[_kAutoPush], true),
      intervalMinutes: intervalParsed <= 0 ? 5 : intervalParsed.clamp(1, 120),
      lastPushAt: (raw[_kLastPush] ?? '').trim(),
      lastPullAt: (raw[_kLastPull] ?? '').trim(),
      lastStatus: (raw[_kLastStatus] ?? '').trim(),
      lastError: (raw[_kLastError] ?? '').trim(),
    );
    configNotifier.value = cfg;
    return cfg;
  }

  Future<OwnerSyncConfig> saveConfig(OwnerSyncConfig config) async {
    final safeInterval = config.intervalMinutes.clamp(1, 120);
    final normalized = config.copyWith(
      intervalMinutes: safeInterval,
      currency: CurrencyService.normalizeCode(config.currency),
    );
    await _writeSettings({
      _kEnabled: normalized.enabled ? '1' : '0',
      _kRole: normalized.role,
      _kStoreId: normalized.storeId.trim(),
      _kToken: normalized.pairingToken.trim(),
      _kCompany: normalized.companyName.trim(),
      _kCurrency: normalized.currency,
      _kAutoPush: normalized.autoPushEnabled ? '1' : '0',
      _kInterval: '$safeInterval',
      _kLastPush: normalized.lastPushAt,
      _kLastPull: normalized.lastPullAt,
      _kLastStatus: normalized.lastStatus,
      _kLastError: normalized.lastError,
    });
    configNotifier.value = normalized;
    return normalized;
  }

  Future<OwnerSyncConfig> enableHostMode({
    String? companyName,
    String? currency,
    bool autoPushEnabled = true,
    int intervalMinutes = 5,
    bool forceNewCredentials = false,
  }) async {
    final current = await loadConfig();
    final needNew = forceNewCredentials || !current.isConfigured;
    final storeId = needNew ? _generateUuidV4() : current.storeId;
    final token = needNew ? _generateHexToken(24) : current.pairingToken;
    final nextCompany = (companyName ?? '').trim().isNotEmpty
        ? companyName!.trim()
        : (current.companyName.isNotEmpty
            ? current.companyName
            : 'أونكس نبراس للتجارة');
    final nextCurrency = (currency ?? '').trim().isNotEmpty
        ? CurrencyService.normalizeCode(currency!)
        : CurrencyService.normalizeCode(CurrencyService.instance.code);

    final updated = current.copyWith(
      enabled: true,
      role: 'host',
      storeId: storeId,
      pairingToken: token,
      companyName: nextCompany,
      currency: nextCurrency,
      autoPushEnabled: autoPushEnabled,
      intervalMinutes: intervalMinutes.clamp(1, 120),
      lastStatus: needNew
          ? 'تم إنشاء رمز ربط جديد جاهز للمسح'
          : 'تم تفعيل وضع المرسل (المتجر)',
      lastError: '',
    );

    final saved = await saveConfig(updated);
    await _recordPairedDevice(
      deviceLabel: _localDeviceLabel(),
      storeId: saved.storeId,
      role: 'host',
    );
    return saved;
  }

  Future<OwnerSyncConfig> regeneratePairingCredentials({
    String? companyName,
  }) async {
    final current = await loadConfig();
    final next = await enableHostMode(
      companyName: companyName ?? current.companyName,
      currency: current.currency,
      autoPushEnabled: current.autoPushEnabled,
      intervalMinutes: current.intervalMinutes,
      forceNewCredentials: true,
    );
    return next;
  }

  String buildPairingPayload(
    OwnerSyncConfig config, {
    String? companyNameOverride,
  }) {
    final company = (companyNameOverride ?? '').trim().isNotEmpty
        ? companyNameOverride!.trim()
        : config.companyName;
    final payload = <String, dynamic>{
      'v': 1,
      'type': qrPayloadType,
      'store_id': config.storeId.trim(),
      'token': config.pairingToken.trim(),
      'company': company,
      'currency': CurrencyService.normalizeCode(config.currency),
      'created_at': _formatNow(),
    };
    return jsonEncode(payload);
  }

  Future<OwnerSyncResult> pairAsViewerFromQr(
    String rawPayload, {
    String deviceLabel = '',
  }) async {
    final trimmed = rawPayload.trim();
    if (trimmed.isEmpty) {
      return OwnerSyncResult.failure('رمز QR فارغ أو غير صالح.');
    }

    OwnerJsonMap parsed;
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is! Map) {
        return OwnerSyncResult.failure('صيغة رمز الربط غير صحيحة.');
      }
      parsed = _toMap(decoded);
    } catch (_) {
      return OwnerSyncResult.failure('تعذر قراءة بيانات رمز QR (JSON غير صالح).');
    }

    final type = '${parsed['type'] ?? ''}'.trim();
    if (type.isNotEmpty && type != qrPayloadType) {
      return OwnerSyncResult.failure('هذا الرمز ليس مخصصاً لربط أونكس نبراس.');
    }

    final storeId = '${parsed['store_id'] ?? ''}'.trim();
    final token = '${parsed['token'] ?? ''}'.trim();
    if (storeId.isEmpty || token.length < 8) {
      return OwnerSyncResult.failure('بيانات المتجر أو رمز الأمان داخل QR ناقصة.');
    }

    stopAutoPushTimer();
    final current = await loadConfig();
    final company = '${parsed['company'] ?? ''}'.trim();
    final currency = '${parsed['currency'] ?? current.currency}'.trim();

    final updated = current.copyWith(
      enabled: true,
      role: 'viewer',
      storeId: storeId,
      pairingToken: token,
      companyName: company.isNotEmpty ? company : current.companyName,
      currency: CurrencyService.normalizeCode(currency),
      autoPushEnabled: false,
      lastStatus: 'تم الاقتران بجهاز المتجر بنجاح',
      lastError: '',
    );

    await saveConfig(updated);
    await _recordPairedDevice(
      deviceLabel:
          deviceLabel.trim().isNotEmpty ? deviceLabel.trim() : _localDeviceLabel(),
      storeId: storeId,
      role: 'viewer',
    );
    return OwnerSyncResult.success(
      'تم ربط هذا الجهاز لمتابعة "${updated.companyName}" عن بُعد.',
    );
  }

  Future<OwnerSyncConfig> disconnectSync({bool clearCredentials = false}) async {
    stopAutoPushTimer();
    final current = await loadConfig();
    final updated = current.copyWith(
      enabled: false,
      role: clearCredentials ? 'off' : current.role,
      storeId: clearCredentials ? '' : current.storeId,
      pairingToken: clearCredentials ? '' : current.pairingToken,
      lastStatus: clearCredentials ? 'تم إلغاء الربط ومسح المفتاح' : 'تم إيقاف المزامنة',
      lastError: '',
    );
    if (clearCredentials) {
      await _clearCachedSnapshot();
    }
    return saveConfig(updated);
  }

  Future<void> _recordPairedDevice({
    required String deviceLabel,
    required String storeId,
    required String role,
  }) async {
    try {
      final db = await DbHelper.instance.database;
      await _ensureTables(db);
      final now = _formatNow();
      final existing = await db.query(
        'paired_devices',
        where: 'store_id = ? AND role = ?',
        whereArgs: [storeId, role],
        limit: 1,
      );
      if (existing.isNotEmpty) {
        final id = _toInt(_toMap(existing.first)['id']);
        await db.update(
          'paired_devices',
          {
            'device_label': deviceLabel,
            'last_sync_at': now,
            'is_active': 1,
          },
          where: 'id = ?',
          whereArgs: [id],
        );
      } else {
        final _SqlRow row = {
          'device_label': deviceLabel,
          'store_id': storeId,
          'role': role,
          'paired_at': now,
          'last_sync_at': now,
          'is_active': 1,
        };
        await db.insert('paired_devices', row);
      }
    } catch (_) {}
  }

  Future<OwnerJsonList> listPairedDevices() async {
    try {
      final db = await DbHelper.instance.database;
      await _ensureTables(db);
      final rows = await db.query('paired_devices', orderBy: 'id DESC');
      return [for (final r in rows) _toMap(r)];
    } catch (_) {
      return [];
    }
  }

  Future<void> removePairedDevice(int id) async {
    try {
      final db = await DbHelper.instance.database;
      await _ensureTables(db);
      await db.delete('paired_devices', where: 'id = ?', whereArgs: [id]);
    } catch (_) {}
  }

  // ---------------------------------------------------------------------------
  // Cache
  // ---------------------------------------------------------------------------

  Future<void> _saveCachedSnapshot(OwnerJsonMap snapshot) async {
    final encoded = jsonEncode(snapshot);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefCachedSnapshotKey, encoded);
    } catch (_) {}
    try {
      final db = await DbHelper.instance.database;
      await _ensureTables(db);
      await db.rawInsert(
        'INSERT OR REPLACE INTO app_settings (key, value) VALUES (?, ?)',
        [_kCachedSnapshot, encoded],
      );
    } catch (_) {}
  }

  Future<OwnerJsonMap?> loadCachedSnapshot() async {
    String raw = '';
    try {
      final prefs = await SharedPreferences.getInstance();
      raw = prefs.getString(_prefCachedSnapshotKey) ?? '';
    } catch (_) {}

    if (raw.trim().isEmpty) {
      try {
        final db = await DbHelper.instance.database;
        await _ensureTables(db);
        final rows = await db.query(
          'app_settings',
          where: 'key = ?',
          whereArgs: [_kCachedSnapshot],
          limit: 1,
        );
        if (rows.isNotEmpty) {
          raw = '${_toMap(rows.first)['value'] ?? ''}';
        }
      } catch (_) {}
    }

    if (raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map ? _toMap(decoded) : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _clearCachedSnapshot() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_prefCachedSnapshotKey);
    } catch (_) {}
    try {
      final db = await DbHelper.instance.database;
      await _ensureTables(db);
      await db.delete(
        'app_settings',
        where: 'key = ?',
        whereArgs: [_kCachedSnapshot],
      );
    } catch (_) {}
  }

  // ---------------------------------------------------------------------------
  // Cloud Push / Pull (Supabase RPC)
  // ---------------------------------------------------------------------------

  Future<OwnerSyncResult> pushSnapshotNow({
    required String supabaseUrl,
    required String supabaseAnonKey,
    String? companyNameOverride,
  }) async {
    if (_pushInFlight) {
      return OwnerSyncResult.failure('هناك عملية رفع جارية بالفعل.');
    }

    final cleanUrl = _cleanBaseUrl(supabaseUrl);
    final cleanKey = supabaseAnonKey.trim();
    if (cleanUrl.isEmpty || cleanKey.isEmpty) {
      return OwnerSyncResult.failure(
        'إعدادات سيرفر Supabase غير ممرّرة في هذه النسخة.',
      );
    }

    final cfg = await loadConfig();
    if (!cfg.isConfigured) {
      return OwnerSyncResult.failure(
        'لم يتم تهيئة رمز الربط للمتجر بعد. افتح تبويب الربط الخارجي أولاً.',
      );
    }
    if (!cfg.isHost) {
      return OwnerSyncResult.failure(
        'هذا الجهاز مضبوط كجهاز مراقب (Viewer) وليس كجهاز متجر مرسل.',
      );
    }

    _pushInFlight = true;
    syncingNotifier.value = true;
    try {
      final snapshot = await buildLocalSnapshot(
        companyNameOverride: companyNameOverride ?? cfg.companyName,
      );
      final meta = _toMap(snapshot['meta']);
      final company = '${meta['company_name'] ?? cfg.companyName}'.trim();
      final currency = '${meta['currency'] ?? cfg.currency}'.trim();
      final deviceLabel = _localDeviceLabel();

      final rpcRes = await _postJsonRpc(
        baseUrl: cleanUrl,
        anonKey: cleanKey,
        rpcName: rpcUpsertSnapshot,
        body: {
          'p_store_id': cfg.storeId,
          'p_pairing_token': cfg.pairingToken,
          'p_company_name': company,
          'p_currency': currency,
          'p_device_label': deviceLabel,
          'p_payload': snapshot,
        },
      );

      if (!rpcRes.ok) {
        final msg = rpcRes.errorMessage.isNotEmpty
            ? rpcRes.errorMessage
            : 'فشل رفع اللقطة للسحابة (${rpcRes.statusCode})';
        await saveConfig(cfg.copyWith(lastError: msg));
        return OwnerSyncResult.failure(msg, statusCode: rpcRes.statusCode);
      }

      final now = _formatNow();
      await _saveCachedSnapshot(snapshot);
      await saveConfig(
        cfg.copyWith(
          companyName: company,
          currency: currency,
          lastPushAt: now,
          lastStatus: 'تم رفع آخر لقطة بنجاح',
          lastError: '',
        ),
      );
      await _recordPairedDevice(
        deviceLabel: deviceLabel,
        storeId: cfg.storeId,
        role: 'host',
      );
      return OwnerSyncResult.success(
        'تمت مزامنة بيانات المتجر إلى السحابة بنجاح.',
        snapshot: snapshot,
        statusCode: rpcRes.statusCode,
        syncedAt: now,
      );
    } catch (e) {
      final msg = 'تعذر رفع البيانات: $e';
      await saveConfig(cfg.copyWith(lastError: msg));
      return OwnerSyncResult.failure(msg);
    } finally {
      _pushInFlight = false;
      syncingNotifier.value = _pullInFlight;
    }
  }

  Future<OwnerSyncResult> pullSnapshotNow({
    required String supabaseUrl,
    required String supabaseAnonKey,
  }) async {
    if (_pullInFlight) {
      return OwnerSyncResult.failure('هناك عملية تحديث جارية بالفعل.');
    }

    final cleanUrl = _cleanBaseUrl(supabaseUrl);
    final cleanKey = supabaseAnonKey.trim();
    if (cleanUrl.isEmpty || cleanKey.isEmpty) {
      return OwnerSyncResult.failure(
        'إعدادات سيرفر Supabase غير ممرّرة في هذه النسخة.',
      );
    }

    final cfg = await loadConfig();
    if (!cfg.isConfigured) {
      return OwnerSyncResult.failure(
        'لم يتم ربط هذا الجهاز بأي متجر بعد. امسح رمز QR من جهاز المتجر.',
      );
    }

    _pullInFlight = true;
    syncingNotifier.value = true;
    try {
      final rpcRes = await _postJsonRpc(
        baseUrl: cleanUrl,
        anonKey: cleanKey,
        rpcName: rpcFetchSnapshot,
        body: {
          'p_store_id': cfg.storeId,
          'p_pairing_token': cfg.pairingToken,
        },
      );

      if (!rpcRes.ok) {
        final msg = rpcRes.errorMessage.isNotEmpty
            ? rpcRes.errorMessage
            : 'فشل جلب بيانات المتجر (${rpcRes.statusCode})';
        await saveConfig(cfg.copyWith(lastError: msg));
        return OwnerSyncResult.failure(msg, statusCode: rpcRes.statusCode);
      }

      OwnerJsonMap? snapshot = _extractSnapshotPayload(rpcRes.decoded);
      if (snapshot == null || snapshot.isEmpty) {
        const msg = 'لا توجد لقطة بيانات مرفوعة لهذا المتجر حتى الآن.';
        await saveConfig(cfg.copyWith(lastStatus: msg, lastError: ''));
        return OwnerSyncResult.failure(msg, statusCode: rpcRes.statusCode);
      }

      final now = _formatNow();
      final meta = _toMap(snapshot['meta']);
      final company = '${meta['company_name'] ?? cfg.companyName}'.trim();
      final currency = '${meta['currency'] ?? cfg.currency}'.trim();

      await _saveCachedSnapshot(snapshot);
      await saveConfig(
        cfg.copyWith(
          companyName: company.isNotEmpty ? company : cfg.companyName,
          currency: CurrencyService.normalizeCode(currency),
          lastPullAt: now,
          lastStatus: 'تم تحديث اللقطة من السحابة',
          lastError: '',
        ),
      );
      return OwnerSyncResult.success(
        'تم تحديث بيانات المتجر بنجاح.',
        snapshot: snapshot,
        statusCode: rpcRes.statusCode,
        syncedAt: now,
      );
    } catch (e) {
      final msg = 'تعذر جلب البيانات: $e';
      await saveConfig(cfg.copyWith(lastError: msg));
      return OwnerSyncResult.failure(msg);
    } finally {
      _pullInFlight = false;
      syncingNotifier.value = _pushInFlight;
    }
  }

  OwnerJsonMap? _extractSnapshotPayload(dynamic decoded) {
    if (decoded == null) return null;
    if (decoded is List) {
      if (decoded.isEmpty) return null;
      return _extractSnapshotPayload(decoded.first);
    }
    if (decoded is String && decoded.trim().isNotEmpty) {
      try {
        return _extractSnapshotPayload(jsonDecode(decoded));
      } catch (_) {
        return null;
      }
    }
    if (decoded is Map) {
      final m = _toMap(decoded);
      if (m.containsKey('payload') && m['payload'] is Map) {
        final inner = _toMap(m['payload']);
        if (m.containsKey('updated_at') && !inner.containsKey('server_updated_at')) {
          inner['server_updated_at'] = '${m['updated_at']}';
        }
        return inner;
      }
      if (m.containsKey('payload') && m['payload'] is String) {
        try {
          final parsed = jsonDecode('${m['payload']}');
          if (parsed is Map) return _toMap(parsed);
        } catch (_) {}
      }
      return m;
    }
    return null;
  }

  Future<_HttpRpcResponse> _postJsonRpc({
    required String baseUrl,
    required String anonKey,
    required String rpcName,
    required OwnerJsonMap body,
  }) async {
    final uri = Uri.tryParse('$baseUrl/rest/v1/rpc/$rpcName');
    if (uri == null ||
        (uri.scheme != 'https' && uri.scheme != 'http') ||
        uri.host.isEmpty) {
      return const _HttpRpcResponse(
        ok: false,
        statusCode: 0,
        errorMessage: 'رابط سيرفر Supabase غير صالح.',
      );
    }

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      final req = await client.postUrl(uri).timeout(const Duration(seconds: 20));
      final payloadBytes = utf8.encode(jsonEncode(body));
      req.headers.contentType = ContentType.json;
      req.headers.set('apikey', anonKey);
      req.headers.set('Authorization', 'Bearer $anonKey');
      req.headers.set('Accept', 'application/json');
      req.contentLength = payloadBytes.length;
      req.add(payloadBytes);

      final resp = await req.close().timeout(const Duration(seconds: 25));
      final rawText =
          await utf8.decoder.bind(resp).join().timeout(const Duration(seconds: 25));

      dynamic decoded;
      if (rawText.trim().isNotEmpty) {
        try {
          decoded = jsonDecode(rawText);
        } catch (_) {
          decoded = rawText;
        }
      }

      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        return _HttpRpcResponse(
          ok: true,
          statusCode: resp.statusCode,
          decoded: decoded,
        );
      }

      String serverMsg = '';
      if (decoded is Map) {
        final errMap = _toMap(decoded);
        serverMsg = '${errMap['message'] ?? errMap['error'] ?? errMap['hint'] ?? ''}'
            .trim();
      }
      if (resp.statusCode == 404) {
        return _HttpRpcResponse(
          ok: false,
          statusCode: 404,
          errorMessage:
              'دالة السحابة "$rpcName" غير موجودة في Supabase — نفّذ سكربت SQL أولاً.',
        );
      }
      if (resp.statusCode == 401 || resp.statusCode == 403) {
        return _HttpRpcResponse(
          ok: false,
          statusCode: resp.statusCode,
          errorMessage: serverMsg.isNotEmpty
              ? 'رفض الصلاحية: $serverMsg'
              : 'مفتاح Supabase أو رمز الاقتران غير مصرح به.',
        );
      }
      return _HttpRpcResponse(
        ok: false,
        statusCode: resp.statusCode,
        errorMessage: serverMsg.isNotEmpty
            ? 'خطأ من السيرفر (${resp.statusCode}): $serverMsg'
            : 'خطأ من السيرفر (${resp.statusCode})',
      );
    } on SocketException {
      return const _HttpRpcResponse(
        ok: false,
        statusCode: 0,
        errorMessage: 'تعذر الاتصال بالإنترنت أو بسيرفر Supabase.',
      );
    } on TimeoutException {
      return const _HttpRpcResponse(
        ok: false,
        statusCode: 0,
        errorMessage: 'انتهت مهلة الاتصال بسيرفر Supabase.',
      );
    } finally {
      client.close(force: true);
    }
  }

  // ---------------------------------------------------------------------------
  // Dynamic SQLite Snapshot Builder (Schema-tolerant)
  // ---------------------------------------------------------------------------

  Future<OwnerJsonMap> buildLocalSnapshot({String? companyNameOverride}) async {
    final db = await DbHelper.instance.database;
    await _ensureTables(db);
    final rawSettings = await _readRawSettings();

    final now = DateTime.now();
    String p2(int v) => v.toString().padLeft(2, '0');
    final todayPrefix = '${now.year}-${p2(now.month)}-${p2(now.day)}';
    final monthPrefix = '${now.year}-${p2(now.month)}';

    final companyName = (companyNameOverride ?? '').trim().isNotEmpty
        ? companyNameOverride!.trim()
        : (rawSettings['company_name'] ?? 'أونكس نبراس للتجارة').trim();
    final currency = CurrencyService.normalizeCode(
      rawSettings['currency'] ??
          rawSettings['currency_code'] ??
          CurrencyService.instance.code,
    );

    final sales = await _summarizeInvoicesTable(
      db,
      table: 'invoices',
      todayPrefix: todayPrefix,
      monthPrefix: monthPrefix,
      partyFallbacks: const ['customer_name', 'client_name', 'party_name'],
    );
    final purchases = await _summarizeInvoicesTable(
      db,
      table: 'purchase_invoices',
      todayPrefix: todayPrefix,
      monthPrefix: monthPrefix,
      partyFallbacks: const ['supplier_name', 'vendor_name', 'party_name'],
    );
    final estimatedProfitToday =
        await _estimateGrossProfit(db, todayPrefix: todayPrefix);
    final estimatedProfitMonth =
        await _estimateGrossProfit(db, monthPrefix: monthPrefix);

    final inventory = await _summarizeInventory(db);
    final customers = await _summarizeParties(
      db,
      table: 'customers',
      nameCandidates: const ['name', 'customer_name', 'full_name', 'title'],
      phoneCandidates: const ['phone', 'mobile', 'tel'],
      balanceCandidates: const ['balance', 'current_balance', 'debt', 'opening_balance'],
    );
    final suppliers = await _summarizeParties(
      db,
      table: 'suppliers',
      nameCandidates: const ['name', 'supplier_name', 'company_name', 'title'],
      phoneCandidates: const ['phone', 'mobile', 'tel'],
      balanceCandidates: const ['balance', 'current_balance', 'credit', 'opening_balance'],
    );
    final treasury = await _summarizeTreasury(
      db,
      todayPrefix: todayPrefix,
      monthPrefix: monthPrefix,
    );

    final usersCount = await _safeCount(db, 'erp_users');
    final warehousesCount = await _safeCount(db, 'warehouses');
    final transfersCount = await _safeCount(db, 'stock_transfers');
    final adjustmentsCount = await _safeCount(db, 'stock_adjustments');

    final todaySalesNet = _toDouble(sales['today_total']) - _toDouble(sales['today_returns']);
    final monthSalesNet = _toDouble(sales['month_total']) - _toDouble(sales['month_returns']);
    final todayProfit = _toDouble(sales['today_profit']) != 0
        ? _toDouble(sales['today_profit'])
        : (estimatedProfitToday ?? (todaySalesNet - _toDouble(purchases['today_total'])));
    final monthProfit = _toDouble(sales['month_profit']) != 0
        ? _toDouble(sales['month_profit'])
        : (estimatedProfitMonth ?? (monthSalesNet - _toDouble(purchases['month_total'])));

    return {
      'schema_version': 1,
      'meta': {
        'company_name': companyName,
        'company_phone': (rawSettings['company_phone'] ?? '').trim(),
        'company_address': (rawSettings['company_address'] ?? '').trim(),
        'currency': currency,
        'device_label': _localDeviceLabel(),
        'generated_at': now.toUtc().toIso8601String(),
        'generated_at_local': _formatNow(),
        'today_date': todayPrefix,
        'month': monthPrefix,
      },
      'kpis': {
        'today_sales': todaySalesNet,
        'today_sales_count': _toInt(sales['today_count']),
        'today_purchases': _toDouble(purchases['today_total']),
        'today_purchases_count': _toInt(purchases['today_count']),
        'today_profit_est': todayProfit,
        'today_receipts': _toDouble(treasury['today_receipts']),
        'today_payments': _toDouble(treasury['today_payments']),
        'month_sales': monthSalesNet,
        'month_purchases': _toDouble(purchases['month_total']),
        'month_profit_est': monthProfit,
        'cash_total': _toDouble(treasury['total_balance']),
        'receivables_total': _toDouble(customers['total_balance']) > 0
            ? _toDouble(customers['total_balance'])
            : _toDouble(sales['remaining_total']),
        'payables_total': _toDouble(suppliers['total_balance']) > 0
            ? _toDouble(suppliers['total_balance'])
            : _toDouble(purchases['remaining_total']),
        'inventory_cost_value': _toDouble(inventory['cost_value']),
        'inventory_sale_value': _toDouble(inventory['sale_value']),
        'low_stock_count': _toInt(inventory['low_stock_count']),
        'pending_checks_count': _toInt(treasury['pending_checks_count']),
        'pending_checks_total': _toDouble(treasury['pending_checks_total']),
      },
      'sales': sales,
      'purchases': purchases,
      'inventory': inventory,
      'customers': customers,
      'suppliers': suppliers,
      'treasury': treasury,
      'counts': {
        'users': usersCount,
        'warehouses': warehousesCount,
        'stock_transfers': transfersCount,
        'stock_adjustments': adjustmentsCount,
      },
    };
  }

  Future<OwnerJsonMap> _summarizeInvoicesTable(
    DatabaseExecutor db, {
    required String table,
    required String todayPrefix,
    required String monthPrefix,
    required List<String> partyFallbacks,
  }) async {
    final empty = <String, dynamic>{
      'total_count': 0,
      'total_amount': 0.0,
      'paid_total': 0.0,
      'remaining_total': 0.0,
      'returns_total': 0.0,
      'today_count': 0,
      'today_total': 0.0,
      'today_returns': 0.0,
      'today_profit': 0.0,
      'month_count': 0,
      'month_total': 0.0,
      'month_returns': 0.0,
      'month_profit': 0.0,
      'recent': OwnerJsonList.empty(),
    };

    if (!await _tableExists(db, table)) return empty;
    final cols = await _getTableColumns(db, table);
    final totalCol = _pickCol(cols, const [
      'net_total',
      'grand_total',
      'final_total',
      'total_amount',
      'total',
      'amount',
    ]);
    if (totalCol == null) return empty;

    final paidCol = _pickCol(cols, const ['paid_amount', 'amount_paid', 'paid']);
    final remCol = _pickCol(
      cols,
      const ['remaining_amount', 'due_amount', 'remaining', 'balance'],
    );
    final dateCol = _pickCol(
      cols,
      const ['invoice_date', 'created_at', 'issued_at', 'date'],
    );
    final numCol = _pickCol(
      cols,
      const ['invoice_number', 'invoice_no', 'number', 'ref_no', 'id'],
    );
    final partyCol = _pickCol(cols, partyFallbacks);
    final typeCol = _pickCol(cols, const ['invoice_type', 'doc_type', 'type']);
    final statusCol = _pickCol(cols, const ['status', 'state']);
    final payMethodCol =
        _pickCol(cols, const ['payment_method', 'payment_type', 'pay_method']);
    final profitCol =
        _pickCol(cols, const ['net_profit', 'gross_profit', 'profit']);

    final notCancelled = statusCol != null
        ? "(COALESCE(LOWER($statusCol), '') NOT LIKE '%cancel%' AND COALESCE(LOWER($statusCol), '') NOT LIKE '%void%' AND COALESCE($statusCol, '') NOT LIKE '%ملغ%')"
        : '1=1';

    final isReturnCond = typeCol != null
        ? "(COALESCE(LOWER($typeCol), '') LIKE '%return%' OR COALESCE($typeCol, '') LIKE '%مرتجع%')"
        : (statusCol != null
            ? "(COALESCE(LOWER($statusCol), '') LIKE '%return%' OR COALESCE($statusCol, '') LIKE '%مرتجع%')"
            : '0=1');

    final notReturnCond = 'NOT $isReturnCond';
    final dateExpr = dateCol != null
        ? "REPLACE(SUBSTR(COALESCE($dateCol, ''), 1, 10), '/', '-')"
        : "''";

    final paidExpr = paidCol != null ? 'COALESCE($paidCol, 0)' : '0';
    final remExpr = remCol != null
        ? 'CASE WHEN COALESCE($remCol, 0) > 0 THEN COALESCE($remCol, 0) ELSE 0 END'
        : (paidCol != null
            ? 'CASE WHEN COALESCE($totalCol, 0) - COALESCE($paidCol, 0) > 0 THEN COALESCE($totalCol, 0) - COALESCE($paidCol, 0) ELSE 0 END'
            : '0');
    final profitExpr = profitCol != null ? 'COALESCE($profitCol, 0)' : '0';

    try {
      final aggSql = '''
        SELECT
          SUM(CASE WHEN $notCancelled AND $notReturnCond THEN 1 ELSE 0 END) AS total_count,
          COALESCE(SUM(CASE WHEN $notCancelled AND $notReturnCond THEN COALESCE($totalCol, 0) ELSE 0 END), 0) AS total_amount,
          COALESCE(SUM(CASE WHEN $notCancelled AND $notReturnCond THEN $paidExpr ELSE 0 END), 0) AS paid_total,
          COALESCE(SUM(CASE WHEN $notCancelled AND $notReturnCond THEN $remExpr ELSE 0 END), 0) AS remaining_total,
          COALESCE(SUM(CASE WHEN $notCancelled AND $isReturnCond THEN COALESCE($totalCol, 0) ELSE 0 END), 0) AS returns_total,
          SUM(CASE WHEN $notCancelled AND $notReturnCond AND $dateExpr = ? THEN 1 ELSE 0 END) AS today_count,
          COALESCE(SUM(CASE WHEN $notCancelled AND $notReturnCond AND $dateExpr = ? THEN COALESCE($totalCol, 0) ELSE 0 END), 0) AS today_total,
          COALESCE(SUM(CASE WHEN $notCancelled AND $isReturnCond AND $dateExpr = ? THEN COALESCE($totalCol, 0) ELSE 0 END), 0) AS today_returns,
          COALESCE(SUM(CASE WHEN $notCancelled AND $notReturnCond AND $dateExpr = ? THEN $profitExpr ELSE 0 END), 0) AS today_profit,
          SUM(CASE WHEN $notCancelled AND $notReturnCond AND SUBSTR($dateExpr, 1, 7) = ? THEN 1 ELSE 0 END) AS month_count,
          COALESCE(SUM(CASE WHEN $notCancelled AND $notReturnCond AND SUBSTR($dateExpr, 1, 7) = ? THEN COALESCE($totalCol, 0) ELSE 0 END), 0) AS month_total,
          COALESCE(SUM(CASE WHEN $notCancelled AND $isReturnCond AND SUBSTR($dateExpr, 1, 7) = ? THEN COALESCE($totalCol, 0) ELSE 0 END), 0) AS month_returns,
          COALESCE(SUM(CASE WHEN $notCancelled AND $notReturnCond AND SUBSTR($dateExpr, 1, 7) = ? THEN $profitExpr ELSE 0 END), 0) AS month_profit
        FROM $table
      ''';

      final aggRows = await db.rawQuery(aggSql, [
        todayPrefix,
        todayPrefix,
        todayPrefix,
        todayPrefix,
        monthPrefix,
        monthPrefix,
        monthPrefix,
        monthPrefix,
      ]);

      final agg = aggRows.isNotEmpty ? _toMap(aggRows.first) : OwnerJsonMap();

      final recent = <OwnerJsonMap>[];
      final selectCols = <String>[
        if (cols.contains('id')) 'id AS _id',
        'COALESCE($totalCol, 0) AS _total',
        if (numCol != null) '$numCol AS _number',
        if (partyCol != null) '$partyCol AS _party',
        if (dateCol != null) '$dateCol AS _date',
        if (paidCol != null) '$paidCol AS _paid',
        if (remCol != null) '$remCol AS _remaining',
        if (typeCol != null) '$typeCol AS _type',
        if (statusCol != null) '$statusCol AS _status',
        if (payMethodCol != null) '$payMethodCol AS _payment_method',
      ];
      final orderBy = cols.contains('id')
          ? 'id DESC'
          : (dateCol != null ? '$dateCol DESC' : 'rowid DESC');
      final rRows = await db.rawQuery(
        'SELECT ${selectCols.join(', ')} FROM $table ORDER BY $orderBy LIMIT 20',
      );
      for (final r in rRows) {
        final m = _toMap(r);
        final totalVal = _toDouble(m['_total']);
        final paidVal = paidCol != null ? _toDouble(m['_paid']) : 0.0;
        final remVal = remCol != null
            ? _toDouble(m['_remaining'])
            : (paidCol != null && totalVal > paidVal ? totalVal - paidVal : 0.0);
        recent.add({
          'id': m['_id'],
          'number': '${m['_number'] ?? m['_id'] ?? ''}',
          'party': '${m['_party'] ?? ''}',
          'date': '${m['_date'] ?? ''}',
          'total': totalVal,
          'paid': paidVal,
          'remaining': remVal,
          'type': '${m['_type'] ?? ''}',
          'status': '${m['_status'] ?? ''}',
          'payment_method': '${m['_payment_method'] ?? ''}',
        });
      }

      return {
        'total_count': _toInt(agg['total_count']),
        'total_amount': _toDouble(agg['total_amount']),
        'paid_total': _toDouble(agg['paid_total']),
        'remaining_total': _toDouble(agg['remaining_total']),
        'returns_total': _toDouble(agg['returns_total']),
        'today_count': _toInt(agg['today_count']),
        'today_total': _toDouble(agg['today_total']),
        'today_returns': _toDouble(agg['today_returns']),
        'today_profit': _toDouble(agg['today_profit']),
        'month_count': _toInt(agg['month_count']),
        'month_total': _toDouble(agg['month_total']),
        'month_returns': _toDouble(agg['month_returns']),
        'month_profit': _toDouble(agg['month_profit']),
        'recent': recent,
      };
    } catch (_) {
      return empty;
    }
  }

  Future<double?> _estimateGrossProfit(
    DatabaseExecutor db, {
    String? todayPrefix,
    String? monthPrefix,
  }) async {
    if (!await _tableExists(db, 'invoice_items') ||
        !await _tableExists(db, 'invoices')) {
      return null;
    }
    final itemCols = await _getTableColumns(db, 'invoice_items');
    final invCols = await _getTableColumns(db, 'invoices');

    final invIdCol = _pickCol(itemCols, const ['invoice_id']);
    final qtyCol = _pickCol(itemCols, const ['quantity', 'qty']);
    final priceCol =
        _pickCol(itemCols, const ['unit_price', 'sale_price', 'price']);
    final costCol =
        _pickCol(itemCols, const ['cost_price', 'unit_cost', 'buy_price', 'purchase_price']);
    final dateCol =
        _pickCol(invCols, const ['invoice_date', 'created_at', 'issued_at', 'date']);
    final statusCol = _pickCol(invCols, const ['status', 'state']);
    final typeCol = _pickCol(invCols, const ['invoice_type', 'doc_type', 'type']);

    if (invIdCol == null ||
        qtyCol == null ||
        priceCol == null ||
        costCol == null ||
        dateCol == null ||
        !invCols.contains('id')) {
      return null;
    }

    final dateExpr = "REPLACE(SUBSTR(COALESCE(i.$dateCol, ''), 1, 10), '/', '-')";
    final dateFilter = todayPrefix != null
        ? '$dateExpr = ?'
        : (monthPrefix != null ? 'SUBSTR($dateExpr, 1, 7) = ?' : '1=1');
    final args = <Object?>[
      if (todayPrefix != null)
        todayPrefix
      else if (monthPrefix != null)
        monthPrefix,
    ];

    final notCancelled = statusCol != null
        ? "COALESCE(LOWER(i.$statusCol), '') NOT LIKE '%cancel%' AND COALESCE(LOWER(i.$statusCol), '') NOT LIKE '%void%' AND COALESCE(i.$statusCol, '') NOT LIKE '%ملغ%'"
        : '1=1';
    final notReturn = typeCol != null
        ? "COALESCE(LOWER(i.$typeCol), '') NOT LIKE '%return%' AND COALESCE(i.$typeCol, '') NOT LIKE '%مرتجع%'"
        : '1=1';

    try {
      final rows = await db.rawQuery('''
        SELECT COALESCE(SUM(
          COALESCE(ii.$qtyCol, 0) * (COALESCE(ii.$priceCol, 0) - COALESCE(ii.$costCol, 0))
        ), 0) AS p
        FROM invoice_items ii
        INNER JOIN invoices i ON i.id = ii.$invIdCol
        WHERE $dateFilter AND $notCancelled AND $notReturn
      ''', args);
      if (rows.isEmpty) return null;
      return _toDouble(_toMap(rows.first)['p']);
    } catch (_) {
      return null;
    }
  }

  Future<OwnerJsonMap> _summarizeInventory(DatabaseExecutor db) async {
    final empty = <String, dynamic>{
      'total_items': 0,
      'low_stock_count': 0,
      'out_of_stock_count': 0,
      'cost_value': 0.0,
      'sale_value': 0.0,
      'low_stock_items': OwnerJsonList.empty(),
    };
    if (!await _tableExists(db, 'items')) return empty;
    final cols = await _getTableColumns(db, 'items');
    final nameCol = _pickCol(cols, const ['name', 'item_name', 'title']);
    final qtyCol =
        _pickCol(cols, const ['quantity', 'stock', 'qty', 'current_qty']);
    final minCol =
        _pickCol(cols, const ['min_stock', 'reorder_level', 'min_qty', 'alert_qty']);
    final costCol =
        _pickCol(cols, const ['cost_price', 'purchase_price', 'buy_price', 'cost']);
    final saleCol =
        _pickCol(cols, const ['sale_price', 'sell_price', 'price', 'retail_price']);
    final barcodeCol = _pickCol(cols, const ['barcode', 'sku', 'code']);

    try {
      final totalItems = await _safeCount(db, 'items');
      final lowExpr = qtyCol == null
          ? '0'
          : (minCol != null
              ? 'COALESCE($qtyCol, 0) <= COALESCE($minCol, 5)'
              : 'COALESCE($qtyCol, 0) <= 5');
      final outExpr = qtyCol == null ? '0' : 'COALESCE($qtyCol, 0) <= 0';
      final costExpr = (qtyCol != null && costCol != null)
          ? 'CASE WHEN COALESCE($qtyCol, 0) > 0 THEN COALESCE($qtyCol, 0) * COALESCE($costCol, 0) ELSE 0 END'
          : '0';
      final saleExpr = (qtyCol != null && saleCol != null)
          ? 'CASE WHEN COALESCE($qtyCol, 0) > 0 THEN COALESCE($qtyCol, 0) * COALESCE($saleCol, 0) ELSE 0 END'
          : '0';

      final aggRows = await db.rawQuery('''
        SELECT
          SUM(CASE WHEN $lowExpr THEN 1 ELSE 0 END) AS low_count,
          SUM(CASE WHEN $outExpr THEN 1 ELSE 0 END) AS out_count,
          COALESCE(SUM($costExpr), 0) AS cost_val,
          COALESCE(SUM($saleExpr), 0) AS sale_val
        FROM items
      ''');
      final agg = aggRows.isNotEmpty ? _toMap(aggRows.first) : OwnerJsonMap();

      final lowItems = <OwnerJsonMap>[];
      if (qtyCol != null && nameCol != null) {
        final rows = await db.rawQuery('''
          SELECT
            $nameCol AS _name,
            ${barcodeCol != null ? '$barcodeCol AS _barcode,' : "'' AS _barcode,"}
            COALESCE($qtyCol, 0) AS _qty,
            ${minCol != null ? 'COALESCE($minCol, 5) AS _min,' : '5 AS _min,'}
            ${saleCol != null ? 'COALESCE($saleCol, 0) AS _sale' : '0 AS _sale'}
          FROM items
          WHERE $lowExpr
          ORDER BY COALESCE($qtyCol, 0) ASC
          LIMIT 20
        ''');
        for (final r in rows) {
          final m = _toMap(r);
          lowItems.add({
            'name': '${m['_name'] ?? ''}',
            'barcode': '${m['_barcode'] ?? ''}',
            'qty': _toDouble(m['_qty']),
            'min_stock': _toDouble(m['_min']),
            'sale_price': _toDouble(m['_sale']),
          });
        }
      }

      return {
        'total_items': totalItems,
        'low_stock_count': _toInt(agg['low_count']),
        'out_of_stock_count': _toInt(agg['out_count']),
        'cost_value': _toDouble(agg['cost_val']),
        'sale_value': _toDouble(agg['sale_val']),
        'low_stock_items': lowItems,
      };
    } catch (_) {
      return empty;
    }
  }

  Future<OwnerJsonMap> _summarizeParties(
    DatabaseExecutor db, {
    required String table,
    required List<String> nameCandidates,
    required List<String> phoneCandidates,
    required List<String> balanceCandidates,
  }) async {
    final empty = <String, dynamic>{
      'count': 0,
      'total_balance': 0.0,
      'top': OwnerJsonList.empty(),
    };
    if (!await _tableExists(db, table)) return empty;
    final cols = await _getTableColumns(db, table);
    final nameCol = _pickCol(cols, nameCandidates);
    final phoneCol = _pickCol(cols, phoneCandidates);
    final balCol = _pickCol(cols, balanceCandidates);

    try {
      final count = await _safeCount(db, table);
      double totalBalance = 0;
      final top = <OwnerJsonMap>[];

      if (balCol != null) {
        final sumRows = await db.rawQuery(
          'SELECT COALESCE(SUM(CASE WHEN COALESCE($balCol, 0) > 0 THEN COALESCE($balCol, 0) ELSE 0 END), 0) AS total_bal FROM $table',
        );
        if (sumRows.isNotEmpty) {
          totalBalance = _toDouble(_toMap(sumRows.first)['total_bal']);
        }
        if (nameCol != null) {
          final topRows = await db.rawQuery('''
            SELECT
              $nameCol AS _name,
              ${phoneCol != null ? '$phoneCol AS _phone,' : "'' AS _phone,"}
              COALESCE($balCol, 0) AS _bal
            FROM $table
            WHERE COALESCE($balCol, 0) > 0
            ORDER BY COALESCE($balCol, 0) DESC
            LIMIT 10
          ''');
          for (final r in topRows) {
            final m = _toMap(r);
            top.add({
              'name': '${m['_name'] ?? ''}',
              'phone': '${m['_phone'] ?? ''}',
              'balance': _toDouble(m['_bal']),
            });
          }
        }
      }

      return {
        'count': count,
        'total_balance': totalBalance,
        'top': top,
      };
    } catch (_) {
      return empty;
    }
  }

  Future<OwnerJsonMap> _summarizeTreasury(
    DatabaseExecutor db, {
    required String todayPrefix,
    required String monthPrefix,
  }) async {
    double totalBalance = 0;
    final accounts = <OwnerJsonMap>[];
    if (await _tableExists(db, 'treasury_accounts')) {
      final cols = await _getTableColumns(db, 'treasury_accounts');
      final nameCol = _pickCol(cols, const ['name', 'account_name', 'title']);
      final typeCol = _pickCol(cols, const ['type', 'account_type']);
      final curCol = _pickCol(cols, const ['currency', 'currency_code']);
      final balCol =
          _pickCol(cols, const ['balance', 'current_balance', 'opening_balance']);
      try {
        if (balCol != null) {
          final rows = await db.rawQuery('''
            SELECT
              ${nameCol != null ? '$nameCol AS _name,' : "'' AS _name,"}
              ${typeCol != null ? '$typeCol AS _type,' : "'' AS _type,"}
              ${curCol != null ? '$curCol AS _cur,' : "'' AS _cur,"}
              COALESCE($balCol, 0) AS _bal
            FROM treasury_accounts
            ORDER BY COALESCE($balCol, 0) DESC
            LIMIT 20
          ''');
          for (final r in rows) {
            final m = _toMap(r);
            final bal = _toDouble(m['_bal']);
            totalBalance += bal;
            accounts.add({
              'name': '${m['_name'] ?? ''}',
              'type': '${m['_type'] ?? ''}',
              'currency': '${m['_cur'] ?? ''}',
              'balance': bal,
            });
          }
        }
      } catch (_) {}
    }

    double todayReceipts = 0;
    double todayPayments = 0;
    double monthReceipts = 0;
    double monthPayments = 0;
    final recentVouchers = <OwnerJsonMap>[];
    if (await _tableExists(db, 'treasury_vouchers')) {
      final cols = await _getTableColumns(db, 'treasury_vouchers');
      final amountCol = _pickCol(cols, const ['amount', 'total', 'value']);
      final typeCol =
          _pickCol(cols, const ['voucher_type', 'type', 'direction']);
      final dateCol =
          _pickCol(cols, const ['voucher_date', 'created_at', 'date']);
      final descCol =
          _pickCol(cols, const ['description', 'notes', 'note', 'party_name', 'title']);

      if (amountCol != null && typeCol != null) {
        final isReceipt =
            "(LOWER(COALESCE($typeCol, '')) LIKE '%receipt%' OR LOWER(COALESCE($typeCol, '')) LIKE '%in%' OR COALESCE($typeCol, '') LIKE '%قبض%' OR COALESCE($typeCol, '') LIKE '%إيداع%' OR COALESCE($typeCol, '') LIKE '%ايداع%')";
        final isPayment =
            "(LOWER(COALESCE($typeCol, '')) LIKE '%payment%' OR LOWER(COALESCE($typeCol, '')) LIKE '%out%' OR COALESCE($typeCol, '') LIKE '%صرف%' OR COALESCE($typeCol, '') LIKE '%سحب%')";
        final dateExpr = dateCol != null
            ? "REPLACE(SUBSTR(COALESCE($dateCol, ''), 1, 10), '/', '-')"
            : "''";

        try {
          final rows = await db.rawQuery('''
            SELECT
              COALESCE(SUM(CASE WHEN $isReceipt AND $dateExpr = ? THEN COALESCE($amountCol, 0) ELSE 0 END), 0) AS t_in,
              COALESCE(SUM(CASE WHEN $isPayment AND $dateExpr = ? THEN COALESCE($amountCol, 0) ELSE 0 END), 0) AS t_out,
              COALESCE(SUM(CASE WHEN $isReceipt AND SUBSTR($dateExpr, 1, 7) = ? THEN COALESCE($amountCol, 0) ELSE 0 END), 0) AS m_in,
              COALESCE(SUM(CASE WHEN $isPayment AND SUBSTR($dateExpr, 1, 7) = ? THEN COALESCE($amountCol, 0) ELSE 0 END), 0) AS m_out
            FROM treasury_vouchers
          ''', [todayPrefix, todayPrefix, monthPrefix, monthPrefix]);
          if (rows.isNotEmpty) {
            final m = _toMap(rows.first);
            todayReceipts = _toDouble(m['t_in']);
            todayPayments = _toDouble(m['t_out']);
            monthReceipts = _toDouble(m['m_in']);
            monthPayments = _toDouble(m['m_out']);
          }

          final orderBy = cols.contains('id')
              ? 'id DESC'
              : (dateCol != null ? '$dateCol DESC' : 'rowid DESC');
          final rRows = await db.rawQuery('''
            SELECT
              $typeCol AS _type,
              COALESCE($amountCol, 0) AS _amount,
              ${dateCol != null ? '$dateCol AS _date,' : "'' AS _date,"}
              ${descCol != null ? '$descCol AS _desc' : "'' AS _desc"}
            FROM treasury_vouchers
            ORDER BY $orderBy
            LIMIT 15
          ''');
          for (final r in rRows) {
            final m = _toMap(r);
            recentVouchers.add({
              'type': '${m['_type'] ?? ''}',
              'amount': _toDouble(m['_amount']),
              'date': '${m['_date'] ?? ''}',
              'description': '${m['_desc'] ?? ''}',
            });
          }
        } catch (_) {}
      }
    }

    int pendingChecksCount = 0;
    double pendingChecksTotal = 0;
    if (await _tableExists(db, 'treasury_checks')) {
      final cols = await _getTableColumns(db, 'treasury_checks');
      final amountCol = _pickCol(cols, const ['amount', 'value', 'total']);
      final statusCol = _pickCol(cols, const ['status', 'state']);
      if (amountCol != null) {
        final pendingFilter = statusCol != null
            ? "COALESCE(LOWER($statusCol), '') NOT LIKE '%collected%' AND COALESCE(LOWER($statusCol), '') NOT LIKE '%cashed%' AND COALESCE(LOWER($statusCol), '') NOT LIKE '%cleared%' AND COALESCE(LOWER($statusCol), '') NOT LIKE '%cancel%' AND COALESCE($statusCol, '') NOT LIKE '%محصل%' AND COALESCE($statusCol, '') NOT LIKE '%مصروف%' AND COALESCE($statusCol, '') NOT LIKE '%ملغ%'"
            : '1=1';
        try {
          final rows = await db.rawQuery('''
            SELECT
              COUNT(*) AS c,
              COALESCE(SUM(COALESCE($amountCol, 0)), 0) AS t
            FROM treasury_checks
            WHERE $pendingFilter
          ''');
          if (rows.isNotEmpty) {
            final m = _toMap(rows.first);
            pendingChecksCount = _toInt(m['c']);
            pendingChecksTotal = _toDouble(m['t']);
          }
        } catch (_) {}
      }
    }

    return {
      'total_balance': totalBalance,
      'accounts': accounts,
      'today_receipts': todayReceipts,
      'today_payments': todayPayments,
      'month_receipts': monthReceipts,
      'month_payments': monthPayments,
      'recent_vouchers': recentVouchers,
      'pending_checks_count': pendingChecksCount,
      'pending_checks_total': pendingChecksTotal,
    };
  }

  // ---------------------------------------------------------------------------
  // Low-level SQLite & Formatting Helpers
  // ---------------------------------------------------------------------------

  Future<bool> _tableExists(DatabaseExecutor db, String table) async {
    try {
      final rows = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='table' AND name=?",
        [table],
      );
      return rows.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  Future<_ColumnSet> _getTableColumns(
    DatabaseExecutor db,
    String table,
  ) async {
    final _ColumnSet cols = {};
    try {
      final rows = await db.rawQuery('PRAGMA table_info($table)');
      for (final r in rows) {
        final name = '${_toMap(r)['name'] ?? ''}'.trim();
        if (name.isNotEmpty) cols.add(name);
      }
    } catch (_) {}
    return cols;
  }

  String? _pickCol(_ColumnSet cols, List<String> candidates) {
    for (final c in candidates) {
      if (cols.contains(c)) return c;
    }
    return null;
  }

  Future<int> _safeCount(DatabaseExecutor db, String table) async {
    if (!await _tableExists(db, table)) return 0;
    try {
      final rows = await db.rawQuery('SELECT COUNT(*) AS c FROM $table');
      return rows.isEmpty ? 0 : _toInt(_toMap(rows.first)['c']);
    } catch (_) {
      return 0;
    }
  }

  OwnerJsonMap _toMap(dynamic raw) {
    if (raw is Map) return OwnerJsonMap.from(raw);
    return OwnerJsonMap();
  }

  int _toInt(dynamic value) {
    if (value == null) return 0;
    if (value is int) return value;
    if (value is num) return value.toInt();
    final cleaned = '$value'.replaceAll(',', '').trim();
    return int.tryParse(cleaned) ?? double.tryParse(cleaned)?.toInt() ?? 0;
  }

  double _toDouble(dynamic value) {
    if (value == null) return 0;
    if (value is double) return value;
    if (value is num) return value.toDouble();
    final cleaned = '$value'.replaceAll(',', '').trim();
    return double.tryParse(cleaned) ?? 0;
  }

  bool _toBool(String? value, bool fallback) {
    if (value == null || value.trim().isEmpty) return fallback;
    final norm = value.trim().toLowerCase();
    return norm == '1' || norm == 'true' || norm == 'yes';
  }

  String _cleanBaseUrl(String raw) {
    var out = raw.trim();
    while (out.endsWith('/')) {
      out = out.substring(0, out.length - 1);
    }
    return out;
  }

  String _formatNow() {
    final now = DateTime.now();
    String p2(int v) => v.toString().padLeft(2, '0');
    return '${now.year}-${p2(now.month)}-${p2(now.day)} ${p2(now.hour)}:${p2(now.minute)}';
  }

  String _localDeviceLabel() {
    try {
      final host = Platform.localHostname.trim();
      if (host.isNotEmpty) return host;
    } catch (_) {}
    return Platform.operatingSystem;
  }

  String _generateHexToken(int byteLength) {
    final rng = Random.secure();
    final buf = StringBuffer();
    for (int i = 0; i < byteLength; i++) {
      buf.write(rng.nextInt(256).toRadixString(16).padLeft(2, '0'));
    }
    return buf.toString();
  }

  String _generateUuidV4() {
    final rng = Random.secure();
    final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-'
        '${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-'
        '${hex.substring(16, 20)}-'
        '${hex.substring(20, 32)}';
  }
}
// END_OF_OWNER_SYNC_SERVICE
