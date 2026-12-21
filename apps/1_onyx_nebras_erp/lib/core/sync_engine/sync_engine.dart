import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../local_db/local_database.dart';

class SyncResult {
  final int pushed;
  final int pulled;
  final List<String> errors;
  final bool alreadyRunning;

  const SyncResult({
    required this.pushed,
    required this.pulled,
    this.errors = const [],
    this.alreadyRunning = false,
  });

  bool get hasErrors => errors.isNotEmpty;
}

class TenantSessionResult {
  final bool ok;
  final bool revoked;
  final String? reason;
  final String? message;

  const TenantSessionResult._({
    required this.ok,
    this.revoked = false,
    this.reason,
    this.message,
  });

  const TenantSessionResult.ready() : this._(ok: true);

  const TenantSessionResult.failed({
    required String message,
    bool revoked = false,
    String? reason,
  }) : this._(
          ok: false,
          revoked: revoked,
          reason: reason,
          message: message,
        );
}

class TenantSessionManager {
  final LocalDatabase localDb;
  Future<TenantSessionResult>? _inFlight;

  TenantSessionManager({required this.localDb});

  bool _matchesAndFresh(
    Session? session, {
    required String expectedTenantId,
    required String expectedActivationId,
  }) {
    if (session == null) return false;

    final meta = session.user.appMetadata;
    final jwtTenant = meta['tenant_id']?.toString().trim() ?? '';
    final jwtActivation = meta['activation_id']?.toString().trim() ?? '';

    if (expectedTenantId.trim().isNotEmpty &&
        jwtTenant != expectedTenantId.trim()) {
      return false;
    }
    if (expectedActivationId.trim().isNotEmpty &&
        jwtActivation != expectedActivationId.trim()) {
      return false;
    }

    final expiresAt = session.expiresAt;
    if (expiresAt != null) {
      final nowSec = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
      if (expiresAt - nowSec <= 60) return false;
    }
    return true;
  }

  Future<TenantSessionResult> ensureSession({
    required SupabaseClient client,
    required String expectedTenantId,
    required String expectedActivationId,
    bool forceRefresh = false,
  }) {
    final running = _inFlight;
    if (running != null) return running;

    final future = _runEnsureSession(
      client: client,
      expectedTenantId: expectedTenantId,
      expectedActivationId: expectedActivationId,
      forceRefresh: forceRefresh,
    );
    _inFlight = future;
    future.whenComplete(() => _inFlight = null);
    return future;
  }

  Future<TenantSessionResult> _runEnsureSession({
    required SupabaseClient client,
    required String expectedTenantId,
    required String expectedActivationId,
    required bool forceRefresh,
  }) async {
    if (!forceRefresh &&
        _matchesAndFresh(
          client.auth.currentSession,
          expectedTenantId: expectedTenantId,
          expectedActivationId: expectedActivationId,
        )) {
      return const TenantSessionResult.ready();
    }

    if (client.auth.currentSession != null) {
      try {
        final refreshed = await client.auth.refreshSession();
        if (_matchesAndFresh(
          refreshed.session,
          expectedTenantId: expectedTenantId,
          expectedActivationId: expectedActivationId,
        )) {
          return const TenantSessionResult.ready();
        }
      } catch (_) {}
    }

    final saved = await localDb.getSavedActivationRecord();
    if (saved == null) {
      return const TenantSessionResult.failed(
        message: 'لا يوجد سجل تفعيل محفوظ على هذا الجهاز.',
      );
    }

    final hwid = (saved['device_hwid'] ?? '').toString().trim().toUpperCase();
    final serial =
        (saved['license_serial'] ?? '').toString().trim().toUpperCase();
    final platform = (saved['platform'] ?? '').toString().trim().toLowerCase();

    if (hwid.isEmpty || serial.isEmpty) {
      return const TenantSessionResult.failed(
        message: 'بيانات HWID أو السريال غير مكتملة في التفعيل المحلي.',
      );
    }

    try {
      final res = await client.functions.invoke(
        'tenant_session',
        body: {
          'device_hwid': hwid,
          'license_serial': serial,
          if (platform.isNotEmpty) 'platform': platform,
        },
      );

      final data = res.data;
      if (data is! Map || data['valid'] != true || data['session'] is! Map) {
        final reason = (data is Map && data['reason'] != null)
            ? data['reason'].toString()
            : 'invalid_response';
        return TenantSessionResult.failed(
          message: 'استجابة غير صالحة من tenant_session: $reason',
          reason: reason,
        );
      }

      final sessionMap = Map<String, dynamic>.from(data['session'] as Map);
      final refreshToken = sessionMap['refresh_token']?.toString().trim() ?? '';
      if (refreshToken.isEmpty) {
        return const TenantSessionResult.failed(
          message: 'لم تُعِد الدالة refresh_token للجلسة.',
        );
      }

      final authRes = await client.auth.setSession(refreshToken);
      if (!_matchesAndFresh(
        authRes.session,
        expectedTenantId: expectedTenantId,
        expectedActivationId: expectedActivationId,
      )) {
        return const TenantSessionResult.failed(
          message: 'الجلسة الصادرة لا تطابق معرّف المنشأة أو التفعيل.',
        );
      }

      if (data['activation'] is Map) {
        await localDb.saveActivationRecord(
          Map<String, dynamic>.from(data['activation'] as Map),
        );
      }

      return const TenantSessionResult.ready();
    } on FunctionException catch (e) {
      String reason = e.reasonPhrase ?? 'function_error';
      if (e.details is Map && (e.details as Map)['reason'] != null) {
        reason = (e.details as Map)['reason'].toString();
      }

      if (e.status == 403 || e.status == 404) {
        if (e.status == 403) {
          final updated = Map<String, dynamic>.from(saved);
          updated['status'] = reason;
          await localDb.saveActivationRecord(updated);
        }
        try {
          await client.auth.signOut(scope: SignOutScope.local);
        } catch (_) {}

        return TenantSessionResult.failed(
          revoked: true,
          reason: reason,
          message: 'تم رفض ترخيص الجهاز أثناء المزامنة ($reason).',
        );
      }

      return TenantSessionResult.failed(
        reason: reason,
        message: 'خطأ من خادم الجلسة (${e.status}): $reason',
      );
    } on AuthException catch (e) {
      return TenantSessionResult.failed(
        message: 'تعذّر حفظ جلسة المنشأة: ${e.message}',
      );
    } catch (_) {
      return const TenantSessionResult.failed(
        message: 'لا يوجد اتصال بالإنترنت لتجديد جلسة المزامنة.',
      );
    }
  }
}

class SyncEngine {
  final LocalDatabase localDb;
  final void Function(String reason)? onActivationRevoked;
  final TenantSessionManager _sessionManager;

  final ValueNotifier<bool> isSyncing = ValueNotifier<bool>(false);
  final ValueNotifier<DateTime?> lastSyncAt = ValueNotifier<DateTime?>(null);

  Timer? _autoTimer;
  Future<SyncResult>? _activeSync;

  SyncEngine({
    required this.localDb,
    this.onActivationRevoked,
  }) : _sessionManager = TenantSessionManager(localDb: localDb);

  bool get isCloudConfigured {
    try {
      Supabase.instance.client;
      return true;
    } catch (_) {
      return false;
    }
  }

  void startAutoSync({
    Duration interval = const Duration(minutes: 3),
    required String tenantId,
    required String tenantActivationId,
  }) {
    _autoTimer?.cancel();
    _autoTimer = Timer.periodic(interval, (_) {
      unawaited(
        syncAll(
          tenantId: tenantId,
          tenantActivationId: tenantActivationId,
        ),
      );
    });
  }

  Future<int> getPendingCount() => localDb.getPendingSyncCount();

  Future<SyncResult> syncAll({
    required String tenantId,
    required String tenantActivationId,
  }) {
    final running = _activeSync;
    if (running != null) {
      return Future<SyncResult>.value(const SyncResult(
        pushed: 0,
        pulled: 0,
        alreadyRunning: true,
      ));
    }

    final future = _runSyncAll(
      tenantId: tenantId,
      tenantActivationId: tenantActivationId,
    );
    _activeSync = future;
    future.whenComplete(() => _activeSync = null);
    return future;
  }

  Future<SyncResult> _runSyncAll({
    required String tenantId,
    required String tenantActivationId,
  }) async {
    SupabaseClient client;
    try {
      client = Supabase.instance.client;
    } catch (_) {
      return const SyncResult(
        pushed: 0,
        pulled: 0,
        errors: ['Supabase غير مهيّأ في هذه الجلسة.'],
      );
    }

    isSyncing.value = true;
    final errors = <String>[];
    int pushed = 0;
    int pulled = 0;

    try {
      final sessionRes = await _sessionManager.ensureSession(
        client: client,
        expectedTenantId: tenantId,
        expectedActivationId: tenantActivationId,
      );

      if (!sessionRes.ok) {
        if (sessionRes.revoked) {
          onActivationRevoked?.call(sessionRes.reason ?? 'suspended');
        }
        return SyncResult(
          pushed: 0,
          pulled: 0,
          errors: [sessionRes.message ?? 'تعذّر توثيق جلسة المنشأة.'],
        );
      }

      // 1) رفع العمليات المعلّقة بالترتيب (branches -> items -> partners -> invoices -> invoice_lines -> tenant_staff)
      final batch = await localDb.getPendingSyncBatch(limit: 100);
      for (final item in batch) {
        final queueId = item['id'].toString();
        final tableName = item['table_name'].toString();
        final payloadRaw = item['payload_json']?.toString() ?? '{}';

        Map<String, dynamic> payload;
        try {
          payload = Map<String, dynamic>.from(jsonDecode(payloadRaw) as Map);
        } catch (e) {
          errors.add('payload invalid for $queueId: $e');
          continue;
        }

        if (tenantId.isNotEmpty && tableName != 'tenants') {
          payload.putIfAbsent('tenant_id', () => tenantId);
        }

        try {
          await _upsertWithAuthRetry(
            client: client,
            tableName: tableName,
            payload: payload,
            tenantId: tenantId,
            activationId: tenantActivationId,
          );
          await localDb.removeSyncQueueItem(queueId);
          pushed++;
        } catch (e) {
          final msg = e.toString();
          if (_isRevokedMessage(msg)) {
            onActivationRevoked?.call('suspended');
            errors.add('تم إيقاف الترخيص أثناء المزامنة.');
            break;
          }
          await localDb.markSyncQueueError(queueId, msg);
          errors.add('$tableName: $msg');
        }
      }

      // 2) سحب التحديثات من الجداول الأساسية للمنشأة
      if (tenantId.isNotEmpty) {
        const pullTables = <String>[
          'branches',
          'items',
          'partners',
          'invoices',
          'invoice_lines',
        ];

        for (final tableName in pullTables) {
          try {
            final rows = await _selectTenantRowsWithRetry(
              client: client,
              tableName: tableName,
              tenantId: tenantId,
              activationId: tenantActivationId,
            );
            for (final raw in rows) {
              await localDb.upsertRowFromRemote(
                tableName,
                Map<String, dynamic>.from(raw as Map),
              );
              pulled++;
            }
          } catch (e) {
            final msg = e.toString();
            if (_isRevokedMessage(msg)) {
              onActivationRevoked?.call('suspended');
              errors.add('تم إيقاف الترخيص أثناء السحب.');
              break;
            }
            errors.add('pull $tableName: $msg');
          }
        }
      }

      lastSyncAt.value = DateTime.now();
      return SyncResult(pushed: pushed, pulled: pulled, errors: errors);
    } finally {
      isSyncing.value = false;
    }
  }

  Future<void> _upsertWithAuthRetry({
    required SupabaseClient client,
    required String tableName,
    required Map<String, dynamic> payload,
    required String tenantId,
    required String activationId,
  }) async {
    try {
      await client.from(tableName).upsert(payload, onConflict: 'id');
    } on PostgrestException catch (e) {
      if (_isAuthError(e)) {
        final refreshed = await _sessionManager.ensureSession(
          client: client,
          expectedTenantId: tenantId,
          expectedActivationId: activationId,
          forceRefresh: true,
        );
        if (!refreshed.ok) {
          if (refreshed.revoked) {
            onActivationRevoked?.call(refreshed.reason ?? 'suspended');
          }
          throw Exception(refreshed.message ?? e.message);
        }
        await client.from(tableName).upsert(payload, onConflict: 'id');
        return;
      }
      rethrow;
    }
  }

  Future<List<dynamic>> _selectTenantRowsWithRetry({
    required SupabaseClient client,
    required String tableName,
    required String tenantId,
    required String activationId,
  }) async {
    try {
      final res = await client
          .from(tableName)
          .select()
          .eq('tenant_id', tenantId)
          .limit(500);
      return res as List<dynamic>;
    } on PostgrestException catch (e) {
      if (_isAuthError(e)) {
        final refreshed = await _sessionManager.ensureSession(
          client: client,
          expectedTenantId: tenantId,
          expectedActivationId: activationId,
          forceRefresh: true,
        );
        if (!refreshed.ok) {
          if (refreshed.revoked) {
            onActivationRevoked?.call(refreshed.reason ?? 'suspended');
          }
          throw Exception(refreshed.message ?? e.message);
        }
        final res = await client
            .from(tableName)
            .select()
            .eq('tenant_id', tenantId)
            .limit(500);
        return res as List<dynamic>;
      }
      rethrow;
    }
  }

  bool _isAuthError(PostgrestException e) {
    final code = (e.code ?? '').toUpperCase();
    return code == 'PGRST301' ||
        code == '401' ||
        e.message.toLowerCase().contains('jwt');
  }

  bool _isRevokedMessage(String msg) {
    final l = msg.toLowerCase();
    return l.contains('suspended') ||
        l.contains('revoked') ||
        l.contains('expired') ||
        l.contains('403');
  }

  void dispose() {
    _autoTimer?.cancel();
    isSyncing.dispose();
    lastSyncAt.dispose();
  }
}
