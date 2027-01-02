import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:sqflite/sqflite.dart';
import '../database/db_helper.dart';

class SyncResult {
  final int pushed;
  final int pulled;
  final int auditSent;
  final int commandsExecuted;
  final String syncedAt;

  const SyncResult({
    required this.pushed,
    required this.pulled,
    required this.auditSent,
    required this.commandsExecuted,
    required this.syncedAt,
  });
}

class PairingTicket {
  final String token;
  final String pin;
  final String workspaceId;
  final String? branchId;
  final String targetRole;
  final DateTime expiresAt;

  const PairingTicket({
    required this.token,
    required this.pin,
    required this.workspaceId,
    required this.branchId,
    required this.targetRole,
    required this.expiresAt,
  });

  String toQrPayload() => jsonEncode({
        'v': 2,
        't': token,
        'w': workspaceId,
        if (branchId != null && branchId!.isNotEmpty) 'b': branchId,
        'r': targetRole,
      });
}

class DeviceSyncStatus {
  final bool configured;
  final bool paired;
  final String deviceId;
  final String deviceName;
  final String workspaceId;
  final String branchId;
  final String deviceRole; // owner | staff
  final String lastSyncAt;
  final bool posLocked;
  final String posLockReason;

  const DeviceSyncStatus({
    required this.configured,
    required this.paired,
    required this.deviceId,
    required this.deviceName,
    required this.workspaceId,
    required this.branchId,
    required this.deviceRole,
    required this.lastSyncAt,
    required this.posLocked,
    required this.posLockReason,
  });

  bool get isOwner => paired && deviceRole == 'owner';
}

class OwnerFeedData {
  final List> branches;
  final List> devices;
  final List> branchStats;
  final int warning24h;
  final int critical24h;
  final List> auditLogs;
  final List> commands;
  final String serverTime;

  const OwnerFeedData({
    required this.branches,
    required this.devices,
    required this.branchStats,
    required this.warning24h,
    required this.critical24h,
    required this.auditLogs,
    required this.commands,
    required this.serverTime,
  });
}

class DeviceSyncService {
  DeviceSyncService._();
  static final DeviceSyncService instance = DeviceSyncService._();

  static const String _supabaseUrl = String.fromEnvironment('SUPABASE_URL');
  static const String _supabaseAnonKey = String.fromEnvironment(
    'SUPABASE_ANON_KEY',
  );

  static const String _kDeviceId = 'sync_device_id';
  static const String _kDeviceName = 'sync_device_name';
  static const String _kWorkspaceId = 'sync_workspace_id';
  static const String _kBranchId = 'sync_branch_id';
  static const String _kDeviceRole = 'sync_device_role';
  static const String _kDeviceToken = 'sync_device_token';
  static const String _kLastSeq = 'sync_last_seq';
  static const String _kLastSyncAt = 'sync_last_at';
  static const String kPosRemoteLocked = 'pos_remote_locked';
  static const String kPosRemoteLockReason = 'pos_remote_lock_reason';

  bool _isSyncing = false;
  Timer? _autoTimer;

  bool get isServerConfigured =>
      _supabaseUrl.trim().isNotEmpty && _supabaseAnonKey.trim().isNotEmpty;

  String get _platformName {
    if (Platform.isAndroid) return 'android';
    if (Platform.isWindows) return 'windows';
    return Platform.operatingSystem;
  }

  String _defaultDeviceName() {
    try {
      final host = Platform.localHostname.trim();
      if (host.isNotEmpty) return host;
    } catch (_) {}
    return Platform.isAndroid ? 'جهاز أندرويد' : 'جهاز ويندوز';
  }

  String? _nullableUuid(String? raw) {
    final clean = (raw ?? '').trim();
    return clean.isEmpty ? null : clean;
  }

  Future<String> _ensureDeviceId() async {
    final existing = await DbHelper.instance.getSetting(_kDeviceId);
    if (existing.trim().isNotEmpty) return existing.trim();

    final rng = Random.secure();
    final bytes = List<int>.generate(12, (_) => rng.nextInt(256));
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    final prefix = Platform.isAndroid ? 'and' : 'win';
    final id = '$prefix-$hex';

    await DbHelper.instance.saveSettingsMap({
      _kDeviceId: id,
      _kDeviceName: _defaultDeviceName(),
    });
    return id;
  }

  Future<void> _ensureAuditTable(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS local_audit_queue (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        actor_username TEXT NOT NULL DEFAULT '',
        action_type TEXT NOT NULL,
        severity TEXT NOT NULL DEFAULT 'info',
        ref_no TEXT NOT NULL DEFAULT '',
        summary TEXT NOT NULL,
        details_json TEXT NOT NULL DEFAULT '{}',
        occurred_at TEXT NOT NULL,
        sent INTEGER NOT NULL DEFAULT 0
      )
    ''');
  }

  Future<DeviceSyncStatus> getStatus() async {
    final deviceId = await _ensureDeviceId();
    final deviceName = await DbHelper.instance.getSetting(
      _kDeviceName,
      fallback: _defaultDeviceName(),
    );
    final ws = await DbHelper.instance.getSetting(_kWorkspaceId);
    final branchId = await DbHelper.instance.getSetting(_kBranchId);
    final role = await DbHelper.instance.getSetting(
      _kDeviceRole,
      fallback: 'staff',
    );
    final token = await DbHelper.instance.getSetting(_kDeviceToken);
    final lastAt = await DbHelper.instance.getSetting(_kLastSyncAt);
    final locked = await DbHelper.instance.getSetting(
      kPosRemoteLocked,
      fallback: '0',
    );
    final lockReason = await DbHelper.instance.getSetting(kPosRemoteLockReason);

    return DeviceSyncStatus(
      configured: isServerConfigured,
      paired: ws.trim().isNotEmpty && token.trim().isNotEmpty,
      deviceId: deviceId,
      deviceName: deviceName,
      workspaceId: ws.trim(),
      branchId: branchId.trim(),
      deviceRole: role.trim().isEmpty ? 'staff' : role.trim(),
      lastSyncAt: lastAt.trim(),
      posLocked: locked.trim() == '1',
      posLockReason: lockReason.trim(),
    );
  }

  void startAutoSync({
    Duration interval = const Duration(seconds: 60),
    String Function()? actorProvider,
  }) {
    _autoTimer?.cancel();
    _autoTimer = Timer.periodic(interval, (_) async {
      if (_isSyncing || !isServerConfigured) return;
      try {
        final status = await getStatus();
        if (!status.paired) return;
        await syncNow(actorUsername: actorProvider?.call() ?? '');
      } catch (_) {}
    });
  }

  void stopAutoSync() {
    _autoTimer?.cancel();
    _autoTimer = null;
  }

  /// تسجيل حدث رقابة محلياً (يُرفع للسيرفر تلقائياً في أقرب مزامنة)
  Future<void> logAuditEvent({
    required String actionType,
    required String summary,
    String severity = 'info', // info | warning | critical
    String refNo = '',
    String actorUsername = '',
    Map<String, dynamic> details = const {},
  }) async {
    final cleanSummary = summary.trim();
    if (cleanSummary.isEmpty) return;
    final db = await DbHelper.instance.database;
    await _ensureAuditTable(db);
    await db.insert('local_audit_queue', {
      'actor_username': actorUsername.trim(),
      'action_type': actionType.trim().isEmpty ? 'general' : actionType.trim(),
      'severity': (severity == 'warning' || severity == 'critical')
          ? severity
          : 'info',
      'ref_no': refNo.trim(),
      'summary': cleanSummary,
      'details_json': jsonEncode(details),
      'occurred_at': DateTime.now().toUtc().toIso8601String(),
      'sent': 0,
    });
  }

  Future<dynamic> _callRpc(
    String functionName,
    Map<String, dynamic> body,
  ) async {
    if (!isServerConfigured) {
      throw StateError(
        'إعدادات SUPABASE_URL و SUPABASE_ANON_KEY غير ممرّرة في هذا البناء.',
      );
    }

    final base = _supabaseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.parse('$base/rest/v1/rpc/$functionName');
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    try {
      final req = await client.postUrl(uri);
      req.headers.set('apikey', _supabaseAnonKey.trim());
      req.headers.set('Authorization', 'Bearer ${_supabaseAnonKey.trim()}');
      req.headers.set('Content-Type', 'application/json; charset=utf-8');
      req.add(utf8.encode(jsonEncode(body)));

      final res = await req.close().timeout(const Duration(seconds: 30));
      final raw = await res.transform(utf8.decoder).join();

      if (res.statusCode < 200 || res.statusCode >= 300) {
        String msg = 'فشل الاتصال بالسيرفر (${res.statusCode})';
        try {
          final err = jsonDecode(raw);
          if (err is Map && err['message'] != null) {
            msg = '${err['message']}';
          }
        } catch (_) {}
        throw StateError(msg);
      }

      if (raw.trim().isEmpty) return null;
      return jsonDecode(raw);
    } finally {
      client.close(force: true);
    }
  }

  /// إنشاء مساحة عمل جديدة للمدير العام (أول مرة فقط)
  Future<DeviceSyncStatus> ensureOwnerWorkspace() async {
    final status = await getStatus();
    if (status.paired) {
      if (!status.isOwner) {
        throw StateError('هذا الجهاز مرتبط بصلاحية موظف، وليس مالكاً.');
      }
      return status;
    }

    final created = await _callRpc('create_sync_workspace', {
      'p_device_id': status.deviceId,
      'p_device_name': status.deviceName,
      'p_platform': _platformName,
    });
    if (created is! Map) {
      throw StateError('استجابة غير متوقعة عند إنشاء مساحة العمل.');
    }

    final wsId = '${created['workspace_id'] ?? ''}'.trim();
    final branchId = '${created['branch_id'] ?? ''}'.trim();
    final devToken = '${created['device_token'] ?? ''}'.trim();
    if (wsId.isEmpty || devToken.isEmpty) {
      throw StateError('تعذر استلام بيانات مساحة العمل من السيرفر.');
    }

    await DbHelper.instance.saveSettingsMap({
      _kWorkspaceId: wsId,
      _kBranchId: branchId,
      _kDeviceRole: 'owner',
      _kDeviceToken: devToken,
      _kLastSeq: '0',
      _kLastSyncAt: '',
    });

    return getStatus();
  }

  /// إنشاء فرع / محل جديد (للمدير العام فقط)
  Future> createBranch({
    required String code,
    required String name,
    String location = '',
  }) async {
    final status = await ensureOwnerWorkspace();
    final devToken = await DbHelper.instance.getSetting(_kDeviceToken);
    final res = await _callRpc('create_sync_branch', {
      'p_workspace_id': status.workspaceId,
      'p_owner_device_id': status.deviceId,
      'p_owner_token': devToken,
      'p_code': code.trim().toUpperCase(),
      'p_name': name.trim(),
      'p_location': location.trim(),
    });
    if (res is Map) return Map<String, dynamic>.from(res);
    throw StateError('تعذر إنشاء الفرع.');
  }

  /// توليد باركود ورمز ربط مؤقت (للمدير العام فقط)
  Future<PairingTicket> createPairingQr({
    String? branchId,
    String targetRole = 'staff',
  }) async {
    final status = await ensureOwnerWorkspace();
    final devToken = await DbHelper.instance.getSetting(_kDeviceToken);
    final targetBranch = _nullableUuid(branchId) ?? _nullableUuid(status.branchId);

    final qr = await _callRpc('create_pairing_qr', {
      'p_workspace_id': status.workspaceId,
      'p_device_id': status.deviceId,
      'p_device_token': devToken,
      'p_branch_id': targetBranch,
      'p_target_role': targetRole == 'owner' ? 'owner' : 'staff',
    });
    if (qr is! Map) {
      throw StateError('تعذر إنشاء باركود الربط.');
    }

    final expRaw = '${qr['expires_at'] ?? ''}';
    final expiresAt = DateTime.tryParse(expRaw)?.toLocal() ??
        DateTime.now().add(const Duration(minutes: 10));

    return PairingTicket(
      token: '${qr['token'] ?? ''}'.trim(),
      pin: '${qr['pin'] ?? ''}'.trim(),
      workspaceId: '${qr['workspace_id'] ?? status.workspaceId}'.trim(),
      branchId: _nullableUuid('${qr['branch_id'] ?? ''}'),
      targetRole: '${qr['target_role'] ?? targetRole}'.trim(),
      expiresAt: expiresAt,
    );
  }

  /// ربط الجهاز بمسح الباركود أو إدخال الرمز اليدوي (8 خانات)
  Future<void> redeemPairingPayload(String rawInput) async {
    final cleaned = rawInput.trim();
    if (cleaned.isEmpty) {
      throw StateError('رمز الربط فارغ.');
    }

    String token = cleaned;
    String? workspaceId;
    if (cleaned.startsWith('{')) {
      try {
        final decoded = jsonDecode(cleaned);
        if (decoded is Map) {
          token = '${decoded['t'] ?? ''}'.trim();
          workspaceId = _nullableUuid('${decoded['w'] ?? ''}');
        }
      } catch (_) {
        throw StateError('تنسيق الباركود غير صالح.');
      }
    }
    if (token.isEmpty) {
      throw StateError('الباركود لا يحتوي على رمز ربط صالح.');
    }

    final status = await getStatus();
    final res = await _callRpc('redeem_pairing_qr', {
      'p_token': token,
      'p_workspace_id': workspaceId,
      'p_device_id': status.deviceId,
      'p_device_name': status.deviceName,
      'p_platform': _platformName,
    });
    if (res is! Map) {
      throw StateError('تعذر إتمام الربط مع السيرفر.');
    }

    final wsId = '${res['workspace_id'] ?? ''}'.trim();
    final devToken = '${res['device_token'] ?? ''}'.trim();
    final branchId = '${res['branch_id'] ?? ''}'.trim();
    final role = '${res['device_role'] ?? 'staff'}'.trim();
    if (wsId.isEmpty || devToken.isEmpty) {
      throw StateError('لم يرجع السيرفر بيانات الربط كاملة.');
    }

    await DbHelper.instance.saveSettingsMap({
      _kWorkspaceId: wsId,
      _kBranchId: branchId,
      _kDeviceRole: role.isEmpty ? 'staff' : role,
      _kDeviceToken: devToken,
      _kLastSeq: '0',
      _kLastSyncAt: '',
    });
  }

  Future<List>> listPairedDevices() async {
    final status = await getStatus();
    final devToken = await DbHelper.instance.getSetting(_kDeviceToken);
    if (!status.paired) return [];

    final res = await _callRpc('list_workspace_devices', {
      'p_workspace_id': status.workspaceId,
      'p_device_id': status.deviceId,
      'p_device_token': devToken,
    });
    if (res is List) {
      return res
          .whereType()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    }
    return [];
  }

  /// تجميد / تفعيل / فصل جهاز (للمدير العام فقط)
  Future<void> setDeviceAccess({
    required String targetDeviceId,
    required bool isActive,
    bool delete = false,
  }) async {
    final status = await getStatus();
    final devToken = await DbHelper.instance.getSetting(_kDeviceToken);
    if (!status.isOwner) {
      throw StateError('هذه العملية متاحة للمدير العام فقط.');
    }

    await _callRpc('set_sync_device_access', {
      'p_workspace_id': status.workspaceId,
      'p_owner_device_id': status.deviceId,
      'p_owner_token': devToken,
      'p_target_device_id': targetDeviceId.trim(),
      'p_is_active': isActive,
      'p_delete': delete,
    });

    if (delete && targetDeviceId.trim() == status.deviceId) {
      await unpairLocalOnly();
    }
  }

  Future<void> unpairLocalOnly() async {
    await DbHelper.instance.saveSettingsMap({
      _kWorkspaceId: '',
      _kBranchId: '',
      _kDeviceRole: 'staff',
      _kDeviceToken: '',
      _kLastSeq: '0',
      _kLastSyncAt: '',
    });
  }

  /// إرسال أمر تحكم عن بُعد لفرع محدد أو لكل المحلات (للمدير العام فقط)
  Future<String> sendRemoteCommand({
    required String commandType,
    required Map<String, dynamic> payload,
    String? targetBranchId,
    String? targetDeviceId,
  }) async {
    final status = await getStatus();
    final devToken = await DbHelper.instance.getSetting(_kDeviceToken);
    if (!status.isOwner) {
      throw StateError('إرسال الأوامر متاح للمدير العام فقط.');
    }

    final res = await _callRpc('send_remote_command', {
      'p_workspace_id': status.workspaceId,
      'p_owner_device_id': status.deviceId,
      'p_owner_token': devToken,
      'p_command_type': commandType.trim(),
      'p_payload': payload,
      'p_target_branch_id': _nullableUuid(targetBranchId),
      'p_target_device_id': _nullableUuid(targetDeviceId),
    });
    return '${res ?? ''}';
  }

  /// جلب لوحة متابعة المدير العام الشاملة
  Future<OwnerFeedData> getOwnerFeed({
    String? branchId,
    String? severity,
    int limit = 60,
  }) async {
    final status = await getStatus();
    final devToken = await DbHelper.instance.getSetting(_kDeviceToken);
    if (!status.isOwner) {
      throw StateError('لوحة المدير العام مخصصة لجهاز المالك فقط.');
    }

    final res = await _callRpc('get_owner_feed', {
      'p_workspace_id': status.workspaceId,
      'p_owner_device_id': status.deviceId,
      'p_owner_token': devToken,
      'p_branch_id': _nullableUuid(branchId),
      'p_severity': (severity == null || severity.trim().isEmpty)
          ? null
          : severity.trim(),
      'p_limit': limit,
    });
    if (res is! Map) {
      throw StateError('تعذر قراءة بيانات المراقبة.');
    }

    List> mapList(dynamic raw) {
      if (raw is! List) return [];
      return raw
          .whereType()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    }

    final alerts = res['alerts'] is Map
        ? Map<String, dynamic>.from(res['alerts'] as Map)
        : <String, dynamic>{};

    return OwnerFeedData(
      branches: mapList(res['branches']),
      devices: mapList(res['devices']),
      branchStats: mapList(res['branch_stats']),
      warning24h: (alerts['warning_24h'] is num)
          ? (alerts['warning_24h'] as num).toInt()
          : int.tryParse('${alerts['warning_24h'] ?? 0}') ?? 0,
      critical24h: (alerts['critical_24h'] is num)
          ? (alerts['critical_24h'] as num).toInt()
          : int.tryParse('${alerts['critical_24h'] ?? 0}') ?? 0,
      auditLogs: mapList(res['audit_logs']),
      commands: mapList(res['commands']),
      serverTime: '${res['server_time'] ?? ''}',
    );
  }

  /// مزامنة كاملة: سحب البيانات، رفع المحلي، رفع طابور الرقابة، وتنفيذ الأوامر عن بُعد
  Future<SyncResult> syncNow({String actorUsername = ''}) async {
    if (_isSyncing) {
      throw StateError('توجد مزامنة قيد التنفيذ حالياً، انتظر لحظة.');
    }
    _isSyncing = true;
    try {
      final status = await getStatus();
      final devToken = await DbHelper.instance.getSetting(_kDeviceToken);
      if (!status.paired) {
        throw StateError('هذا الجهاز غير مرتبط بعد. اربطه بالباركود أولاً.');
      }

      final db = await DbHelper.instance.database;
      await _ensureAuditTable(db);

      // 1) سحب كل الدفعات الأحدث من last_seq
      int lastSeq = int.tryParse(
            await DbHelper.instance.getSetting(_kLastSeq, fallback: '0'),
          ) ??
          0;
      int pulledTotal = 0;
      bool hasMore = true;

      while (hasMore) {
        final res = await _callRpc('pull_sync_batch', {
          'p_workspace_id': status.workspaceId,
          'p_device_id': status.deviceId,
          'p_device_token': devToken,
          'p_after_seq': lastSeq,
        });
        if (res is! Map) break;

        final rawRecords = res['records'];
        final List> batch = [];
        if (rawRecords is List) {
          for (final r in rawRecords) {
            if (r is Map) batch.add(Map<String, dynamic>.from(r));
          }
        }

        if (batch.isNotEmpty) {
          await _applyPulledBatch(db, batch);
          pulledTotal += batch.length;
        }

        final nextSeq = (res['last_seq'] is num)
            ? (res['last_seq'] as num).toInt()
            : int.tryParse('${res['last_seq'] ?? lastSeq}') ?? lastSeq;
        hasMore =
            res['has_more'] == true && batch.isNotEmpty && nextSeq > lastSeq;
        lastSeq = nextSeq;
      }

      if (pulledTotal > 0) {
        await DbHelper.instance.syncAllCustomerBalances();
        await DbHelper.instance.syncAllSupplierBalances();
      }

      // 2) رفع البيانات المحلية على دفعات (100 سجل لكل دفعة)
      final records = await _collectLocalRecords(db);
      int pushedTotal = 0;
      const chunkSize = 100;
      for (int i = 0; i < records.length; i += chunkSize) {
        final end =
            (i + chunkSize < records.length) ? i + chunkSize : records.length;
        final chunk = records.sublist(i, end);
        final pushRes = await _callRpc('push_sync_batch', {
          'p_workspace_id': status.workspaceId,
          'p_device_id': status.deviceId,
          'p_device_token': devToken,
          'p_records': chunk,
        });
        if (pushRes is Map && pushRes['pushed'] is num) {
          pushedTotal += (pushRes['pushed'] as num).toInt();
        } else {
          pushedTotal += chunk.length;
        }
      }

      // 3) رفع طابور سجل الرقابة غير المرسل
      final auditSent = await _flushAuditQueue(
        db: db,
        status: status,
        devToken: devToken,
        actorUsername: actorUsername,
      );

      // 4) سحب وتنفيذ الأوامر عن بُعد وتأكيدها
      final cmdsExecuted = await _pullAndExecuteCommands(
        db: db,
        status: status,
        devToken: devToken,
      );

      final now = DateTime.now();
      final stamped =
          '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')} '
          '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';

      await DbHelper.instance.saveSettingsMap({
        _kLastSeq: '$lastSeq',
        _kLastSyncAt: stamped,
      });

      return SyncResult(
        pushed: pushedTotal,
        pulled: pulledTotal,
        auditSent: auditSent,
        commandsExecuted: cmdsExecuted,
        syncedAt: stamped,
      );
    } finally {
      _isSyncing = false;
    }
  }

  Future<int> _flushAuditQueue({
    required Database db,
    required DeviceSyncStatus status,
    required String devToken,
    required String actorUsername,
  }) async {
    final rows = await db.query(
      'local_audit_queue',
      where: 'sent = 0',
      orderBy: 'id ASC',
      limit: 100,
    );
    if (rows.isEmpty) return 0;

    final events = rows.map((r) {
      Map<String, dynamic> details = {};
      try {
        final decoded = jsonDecode('${r['details_json'] ?? '{}'}');
        if (decoded is Map) details = Map<String, dynamic>.from(decoded);
      } catch (_) {}
      return {
        'actor_username': '${r['actor_username'] ?? ''}',
        'action_type': '${r['action_type'] ?? 'general'}',
        'severity': '${r['severity'] ?? 'info'}',
        'ref_no': '${r['ref_no'] ?? ''}',
        'summary': '${r['summary'] ?? ''}',
        'details': details,
        'occurred_at': '${r['occurred_at'] ?? ''}',
      };
    }).toList();

    await _callRpc('push_audit_events', {
      'p_workspace_id': status.workspaceId,
      'p_device_id': status.deviceId,
      'p_device_token': devToken,
      'p_actor_username': actorUsername.trim(),
      'p_events': events,
    });

    final ids = rows.map((r) => r['id']).toList();
    final placeholders = List.filled(ids.length, '?').join(',');
    await db.rawUpdate(
      'UPDATE local_audit_queue SET sent = 1 WHERE id IN ($placeholders)',
      ids,
    );
    return rows.length;
  }

  Future<int> _pullAndExecuteCommands({
    required Database db,
    required DeviceSyncStatus status,
    required String devToken,
  }) async {
    final res = await _callRpc('pull_remote_commands', {
      'p_workspace_id': status.workspaceId,
      'p_device_id': status.deviceId,
      'p_device_token': devToken,
    });
    if (res is! List || res.isEmpty) return 0;

    int done = 0;
    for (final raw in res) {
      if (raw is! Map) continue;
      final cmdId = '${raw['id'] ?? ''}'.trim();
      final type = '${raw['command_type'] ?? ''}'.trim();
      final payload = raw['payload'] is Map
          ? Map<String, dynamic>.from(raw['payload'] as Map)
          : <String, dynamic>{};
      if (cmdId.isEmpty || type.isEmpty) continue;

      String ackStatus = 'executed';
      String note = '';
      try {
        note = await _executeCommandLocally(db, type, payload);
        done++;
      } catch (e) {
        ackStatus = 'failed';
        note = '$e';
      }

      try {
        await _callRpc('ack_remote_command', {
          'p_workspace_id': status.workspaceId,
          'p_device_id': status.deviceId,
          'p_device_token': devToken,
          'p_command_id': cmdId,
          'p_status': ackStatus,
          'p_result_note': note,
        });
      } catch (_) {}
    }
    return done;
  }

  Future<String> _executeCommandLocally(
    Database db,
    String commandType,
    Map<String, dynamic> payload,
  ) async {
    switch (commandType) {
      case 'lock_pos':
        final reason = '${payload['reason'] ?? 'تم إقفال شاشة البيع من الإدارة العامة'}'.trim();
        await DbHelper.instance.saveSettingsMap({
          kPosRemoteLocked: '1',
          kPosRemoteLockReason: reason,
        });
        return 'تم إقفال نقطة البيع';

      case 'unlock_pos':
        await DbHelper.instance.saveSettingsMap({
          kPosRemoteLocked: '0',
          kPosRemoteLockReason: '',
        });
        return 'تم فتح نقطة البيع';

      case 'force_sync':
        return 'تمت المزامنة الفورية';

      case 'update_price':
        final barcode = '${payload['barcode'] ?? ''}'.trim();
        if (barcode.isEmpty) throw StateError('الباركود مفقود');
        final cols = await _tableCols(db, 'items');
        if (cols.isEmpty) throw StateError('جدول الأصناف غير متوفر');

        final Map<String, Object?> updates = {};
        final saleVal = double.tryParse('${payload['sale_price'] ?? ''}');
        final costVal = double.tryParse('${payload['cost_price'] ?? ''}');
        if (saleVal != null) {
          for (final c in ['sale_price', 'sell_price', 'price']) {
            if (cols.contains(c)) {
              updates[c] = saleVal;
              break;
            }
          }
        }
        if (costVal != null) {
          for (final c in ['cost_price', 'buy_price', 'purchase_price']) {
            if (cols.contains(c)) {
              updates[c] = costVal;
              break;
            }
          }
        }
        if (updates.isEmpty) throw StateError('لا توجد حقول أسعار صالحة للتحديث');
        final count = await db.update(
          'items',
          updates,
          where: 'barcode = ?',
          whereArgs: [barcode],
        );
        if (count == 0) throw StateError('الصنف غير موجود ($barcode)');
        return 'تم تحديث سعر الصنف $barcode';

      case 'toggle_user':
        final username = '${payload['username'] ?? ''}'.trim();
        final active = payload['is_active'] == true ? 1 : 0;
        if (username.isEmpty) throw StateError('اسم المستخدم مفقود');
        final cols = await _tableCols(db, 'users');
        if (!cols.contains('is_active')) {
          throw StateError('حقل is_active غير موجود في جدول users');
        }
        final count = await db.update(
          'users',
          {'is_active': active},
          where: 'LOWER(TRIM(username)) = LOWER(?)',
          whereArgs: [username],
        );
        if (count == 0) throw StateError('المستخدم غير موجود ($username)');
        return active == 1 ? 'تم تفعيل $username' : 'تم تعطيل $username';

      case 'update_permissions':
        final username = '${payload['username'] ?? ''}'.trim();
        if (username.isEmpty) throw StateError('اسم المستخدم مفقود');
        final cols = await _tableCols(db, 'users');
        final Map<String, Object?> updates = {};
        for (final entry in payload.entries) {
          if (entry.key == 'username' || entry.key == 'password') continue;
          if (cols.contains(entry.key)) {
            updates[entry.key] = entry.value is bool
                ? (entry.value == true ? 1 : 0)
                : entry.value;
          }
        }
        if (updates.isEmpty) throw StateError('لا توجد صلاحيات مطابقة');
        final count = await db.update(
          'users',
          updates,
          where: 'LOWER(TRIM(username)) = LOWER(?)',
          whereArgs: [username],
        );
        if (count == 0) throw StateError('المستخدم غير موجود ($username)');
        return 'تم تحديث صلاحيات $username';

      case 'update_settings':
        const allowedKeys = {
          'company_name',
          'max_discount_pct',
          'tax_rate',
          'currency_code',
          'receipt_header',
          'receipt_footer',
        };
        final Map<String, String> safe = {};
        for (final e in payload.entries) {
          if (allowedKeys.contains(e.key)) {
            safe[e.key] = '${e.value ?? ''}';
          }
        }
        if (safe.isEmpty) throw StateError('لا توجد إعدادات مسموحة للتحديث');
        await DbHelper.instance.saveSettingsMap(safe);
        return 'تم تحديث ${safe.length} إعدادات';

      default:
        throw StateError('أمر غير معروف: $commandType');
    }
  }

  Future<Set<String>> _tableCols(DatabaseExecutor db, String table) async {
    try {
      final rows = await db.rawQuery('PRAGMA table_info($table)');
      return rows
          .map((r) => '${r['name'] ?? ''}'.trim())
          .where((s) => s.isNotEmpty)
          .toSet();
    } catch (_) {
      return {};
    }
  }

  Future<List>> _collectLocalRecords(Database db) async {
    final List> out = [];

    Future<void> addSimple(
      String table,
      String keyCol, {
      List<String> stripCols = const [],
    }) async {
      final cols = await _tableCols(db, table);
      if (cols.isEmpty) return;
      final rows = await db.query(table);
      for (final raw in rows) {
        final key = '${raw[keyCol] ?? ''}'.trim();
        if (key.isEmpty) continue;
        final payload = Map<String, dynamic>.from(raw);
        for (final c in stripCols) {
          payload.remove(c);
        }
        out.add({
          'table_name': table,
          'record_key': key,
          'payload': payload,
          'is_deleted': false,
        });
      }
    }

    await addSimple('accounts', 'code');
    await addSimple('currencies', 'code');
    await addSimple('warehouses', 'name', stripCols: ['id']);
    await addSimple('customers', 'code', stripCols: ['id']);
    await addSimple('suppliers', 'code', stripCols: ['id']);
    await addSimple('items', 'barcode');
    await addSimple('item_serials', 'serial_no', stripCols: ['id', 'item_id']);
    await addSimple('vouchers', 'voucher_no', stripCols: ['party_id']);

    // الفواتير مجمّعة مع بنودها
    if ((await _tableCols(db, 'invoices')).isNotEmpty) {
      final invoices = await db.query('invoices');
      for (final inv in invoices) {
        final invNo = '${inv['invoice_no'] ?? ''}'.trim();
        if (invNo.isEmpty) continue;
        final payload = Map<String, dynamic>.from(inv)..remove('party_id');
        final lines = await db.query(
          'invoice_items',
          where: 'invoice_no = ?',
          whereArgs: [invNo],
        );
        payload['_lines'] = lines
            .map((l) => Map<String, dynamic>.from(l)..remove('id'))
            .toList();
        out.add({
          'table_name': 'invoices',
          'record_key': invNo,
          'payload': payload,
          'is_deleted': false,
        });
      }
    }

    // قيود اليومية مجمّعة حسب entry_no
    if ((await _tableCols(db, 'journal_entries')).isNotEmpty) {
      final journals = await db.query('journal_entries');
      final Map<String, List>> grouped = {};
      for (final j in journals) {
        final eNo = '${j['entry_no'] ?? ''}'.trim();
        if (eNo.isEmpty) continue;
        grouped.putIfAbsent(eNo, () => []).add(
              Map<String, dynamic>.from(j)..remove('id'),
            );
      }
      for (final entry in grouped.entries) {
        out.add({
          'table_name': 'journal_entries',
          'record_key': entry.key,
          'payload': {'_lines': entry.value},
          'is_deleted': false,
        });
      }
    }

    return out;
  }

  Future<void> _applyPulledBatch(
    Database db,
    List> batch,
  ) async {
    await db.transaction((txn) async {
      final Map<String, Set<String>> colCache = {};
      Future<Set<String>> colsFor(String t) async {
        return colCache[t] ??= await _tableCols(txn, t);
      }

      Map<String, Object?> filterRow(
        Map<String, dynamic> src,
        Set<String> cols,
      ) {
        final Map<String, Object?> row = {};
        for (final e in src.entries) {
          if (e.key.startsWith('_')) continue;
          if (cols.contains(e.key)) row[e.key] = e.value;
        }
        return row;
      }

      Future<int?> findPartyId(String table, String name) async {
        final clean = name.trim();
        if (clean.isEmpty) return null;
        final rows = await txn.query(
          table,
          columns: ['id'],
          where: 'LOWER(TRIM(name)) = LOWER(?)',
          whereArgs: [clean],
          limit: 1,
        );
        if (rows.isEmpty) return null;
        final v = rows.first['id'];
        return v is num ? v.toInt() : int.tryParse('$v');
      }

      for (final rec in batch) {
        final table = '${rec['table_name'] ?? ''}'.trim();
        final key = '${rec['record_key'] ?? ''}'.trim();
        final isDeleted = rec['is_deleted'] == true;
        final rawPayload = rec['payload'];
        final payload = rawPayload is Map
            ? Map<String, dynamic>.from(rawPayload)
            : <String, dynamic>{};
        if (table.isEmpty || key.isEmpty) continue;

        final cols = await colsFor(table);
        if (cols.isEmpty) continue;

        if (table == 'customers' || table == 'suppliers') {
          if (isDeleted) {
            await txn.delete(table, where: 'code = ?', whereArgs: [key]);
            continue;
          }
          final row = filterRow(payload, cols)..remove('id');
          row['code'] = key;
          final existing = await txn.query(
            table,
            columns: ['id'],
            where: 'code = ?',
            whereArgs: [key],
            limit: 1,
          );
          if (existing.isNotEmpty) {
            await txn.update(table, row, where: 'code = ?', whereArgs: [key]);
          } else {
            await txn.insert(
              table,
              row,
              conflictAlgorithm: ConflictAlgorithm.ignore,
            );
          }
        } else if (table == 'warehouses') {
          if (isDeleted) {
            await txn.delete(table, where: 'name = ?', whereArgs: [key]);
            continue;
          }
          final row = filterRow(payload, cols)..remove('id');
          row['name'] = key;
          final existing = await txn.query(
            table,
            columns: ['id'],
            where: 'name = ?',
            whereArgs: [key],
            limit: 1,
          );
          if (existing.isNotEmpty) {
            await txn.update(table, row, where: 'name = ?', whereArgs: [key]);
          } else {
            await txn.insert(
              table,
              row,
              conflictAlgorithm: ConflictAlgorithm.ignore,
            );
          }
        } else if (table == 'item_serials') {
          if (isDeleted) {
            await txn.delete(table, where: 'serial_no = ?', whereArgs: [key]);
            continue;
          }
          final row = filterRow(payload, cols)
            ..remove('id')
            ..remove('item_id');
          row['serial_no'] = key;
          final existing = await txn.query(
            table,
            columns: ['id'],
            where: 'serial_no = ?',
            whereArgs: [key],
            limit: 1,
          );
          if (existing.isNotEmpty) {
            await txn.update(
              table,
              row,
              where: 'serial_no = ?',
              whereArgs: [key],
            );
          } else {
            await txn.insert(
              table,
              row,
              conflictAlgorithm: ConflictAlgorithm.ignore,
            );
          }
        } else if (table == 'invoices') {
          if (isDeleted) {
            await txn.delete(
              'invoice_items',
              where: 'invoice_no = ?',
              whereArgs: [key],
            );
            await txn.delete(
              'invoices',
              where: 'invoice_no = ?',
              whereArgs: [key],
            );
            continue;
          }
          final row = filterRow(payload, cols);
          row['invoice_no'] = key;
          final kind = '${row['kind'] ?? 'sale'}';
          final pName = '${row['party_name'] ?? ''}';
          if (cols.contains('party_id')) {
            row['party_id'] = await findPartyId(
              (kind == 'sale' || kind == 'sale_return')
                  ? 'customers'
                  : 'suppliers',
              pName,
            );
          }
          await txn.insert(
            'invoices',
            row,
            conflictAlgorithm: ConflictAlgorithm.replace,
          );

          final lines = payload['_lines'];
          if (lines is List) {
            final lineCols = await colsFor('invoice_items');
            await txn.delete(
              'invoice_items',
              where: 'invoice_no = ?',
              whereArgs: [key],
            );
            for (final l in lines) {
              if (l is! Map) continue;
              final lRow = filterRow(Map<String, dynamic>.from(l), lineCols)
                ..remove('id');
              lRow['invoice_no'] = key;
              await txn.insert('invoice_items', lRow);
            }
          }
        } else if (table == 'vouchers') {
          if (isDeleted) {
            await txn.delete(
              'vouchers',
              where: 'voucher_no = ?',
              whereArgs: [key],
            );
            continue;
          }
          final row = filterRow(payload, cols);
          row['voucher_no'] = key;
          if (cols.contains('party_id')) {
            final pType = '${row['party_type'] ?? ''}'.trim();
            final pName = '${row['party_name'] ?? ''}';
            if (pType == 'customer') {
              row['party_id'] = await findPartyId('customers', pName);
            } else if (pType == 'supplier') {
              row['party_id'] = await findPartyId('suppliers', pName);
            }
          }
          await txn.insert(
            'vouchers',
            row,
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        } else if (table == 'journal_entries') {
          await txn.delete(
            'journal_entries',
            where: 'entry_no = ?',
            whereArgs: [key],
          );
          if (isDeleted) continue;
          final lines = payload['_lines'];
          if (lines is List) {
            for (final l in lines) {
              if (l is! Map) continue;
              final jRow = filterRow(Map<String, dynamic>.from(l), cols)
                ..remove('id');
              jRow['entry_no'] = key;
              await txn.insert('journal_entries', jRow);
            }
          }
        } else {
          final pk = table == 'items' ? 'barcode' : 'code';
          if (isDeleted) {
            await txn.delete(table, where: '$pk = ?', whereArgs: [key]);
            continue;
          }
          final row = filterRow(payload, cols);
          row[pk] = key;
          await txn.insert(
            table,
            row,
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
      }
    });
  }
}
