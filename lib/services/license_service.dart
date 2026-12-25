import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:sqflite/sqflite.dart' show ConflictAlgorithm, Database;

import '../database/db_helper.dart';

class LicensePlan {
  final String code;
  final String nameAr;
  final int durationDays;
  final int maxDevices;
  final double priceUsd;

  const LicensePlan({
    required this.code,
    required this.nameAr,
    required this.durationDays,
    required this.maxDevices,
    required this.priceUsd,
  });

  factory LicensePlan.fromJson(Map<String, dynamic> j) {
    return LicensePlan(
      code: '${j['code'] ?? ''}',
      nameAr: '${j['name_ar'] ?? ''}',
      durationDays: (j['duration_days'] is num)
          ? (j['duration_days'] as num).toInt()
          : int.tryParse('${j['duration_days'] ?? 365}') ?? 365,
      maxDevices: (j['max_devices'] is num)
          ? (j['max_devices'] as num).toInt()
          : int.tryParse('${j['max_devices'] ?? 1}') ?? 1,
      priceUsd: (j['price_usd'] is num)
          ? (j['price_usd'] as num).toDouble()
          : double.tryParse('${j['price_usd'] ?? 0}') ?? 0.0,
    );
  }

  static const List<LicensePlan> fallbackPlans = [
    LicensePlan(
      code: 'starter_6m',
      nameAr: 'الباقة الأساسية (6 أشهر - جهاز واحد)',
      durationDays: 180,
      maxDevices: 1,
      priceUsd: 25,
    ),
    LicensePlan(
      code: 'pro_1y',
      nameAr: 'باقة الأعمال (سنة - جهازان)',
      durationDays: 365,
      maxDevices: 2,
      priceUsd: 55,
    ),
    LicensePlan(
      code: 'enterprise_life',
      nameAr: 'الباقة المفتوحة (مدى الحياة - 5 أجهزة)',
      durationDays: 0,
      maxDevices: 5,
      priceUsd: 140,
    ),
  ];
}

class LocalLicenseInfo {
  final String licenseKey;
  final String shopName;
  final String customerName;
  final String sector;
  final String planCode;
  final String status;
  final String boundHwid;
  final int maxDevices;
  final DateTime? expiresAt;
  final DateTime lastVerifiedAt;
  final int offlineGraceDays;

  const LocalLicenseInfo({
    required this.licenseKey,
    required this.shopName,
    required this.customerName,
    required this.sector,
    required this.planCode,
    required this.status,
    required this.boundHwid,
    required this.maxDevices,
    required this.expiresAt,
    required this.lastVerifiedAt,
    this.offlineGraceDays = 14,
  });

  bool get isExpired {
    final exp = expiresAt;
    if (exp == null) return false;
    return DateTime.now().isAfter(exp);
  }

  bool get isActive => status == 'active' && !isExpired;

  bool get needsOnlineRefresh =>
      DateTime.now().difference(lastVerifiedAt).inDays >= offlineGraceDays;

  Map<String, dynamic> toJson() => {
        'license_key': licenseKey,
        'shop_name': shopName,
        'customer_name': customerName,
        'sector': sector,
        'plan_code': planCode,
        'status': status,
        'bound_hwid': boundHwid,
        'max_devices': maxDevices,
        'expires_at': expiresAt?.toIso8601String(),
        'last_verified_at': lastVerifiedAt.toIso8601String(),
        'offline_grace_days': offlineGraceDays,
      };

  factory LocalLicenseInfo.fromServerJson(
    Map<String, dynamic> j,
    String hwid,
  ) {
    final expRaw = j['expires_at'];
    return LocalLicenseInfo(
      licenseKey: '${j['license_key'] ?? ''}',
      shopName: '${j['shop_name'] ?? ''}',
      customerName: '${j['customer_name'] ?? ''}',
      sector: '${j['sector'] ?? ''}',
      planCode: '${j['plan_code'] ?? ''}',
      status: '${j['status'] ?? 'active'}',
      boundHwid: hwid,
      maxDevices: (j['max_devices'] is num)
          ? (j['max_devices'] as num).toInt()
          : int.tryParse('${j['max_devices'] ?? 1}') ?? 1,
      expiresAt: expRaw == null ? null : DateTime.tryParse('$expRaw'),
      lastVerifiedAt: DateTime.now(),
    );
  }

  factory LocalLicenseInfo.fromJson(Map<String, dynamic> j) {
    final expRaw = j['expires_at'];
    return LocalLicenseInfo(
      licenseKey: '${j['license_key'] ?? ''}',
      shopName: '${j['shop_name'] ?? ''}',
      customerName: '${j['customer_name'] ?? ''}',
      sector: '${j['sector'] ?? ''}',
      planCode: '${j['plan_code'] ?? ''}',
      status: '${j['status'] ?? ''}',
      boundHwid: '${j['bound_hwid'] ?? ''}',
      maxDevices: (j['max_devices'] is num)
          ? (j['max_devices'] as num).toInt()
          : int.tryParse('${j['max_devices'] ?? 1}') ?? 1,
      expiresAt: expRaw == null ? null : DateTime.tryParse('$expRaw'),
      lastVerifiedAt: DateTime.tryParse('${j['last_verified_at'] ?? ''}') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      offlineGraceDays: (j['offline_grace_days'] is num)
          ? (j['offline_grace_days'] as num).toInt()
          : int.tryParse('${j['offline_grace_days'] ?? 14}') ?? 14,
    );
  }
}

class LicenseApiResult {
  final bool ok;
  final String message;
  final String? requestCode;
  final String? status;
  final LocalLicenseInfo? license;
  final bool networkError;

  const LicenseApiResult({
    required this.ok,
    this.message = '',
    this.requestCode,
    this.status,
    this.license,
    this.networkError = false,
  });
}

class LicenseService {
  // تُمرَّر أثناء البناء عبر --dart-define من GitHub Actions Secrets
  static const String supabaseUrl = String.fromEnvironment(
    'SUPABASE_URL',
    defaultValue: '',
  );
  static const String supabaseAnonKey = String.fromEnvironment(
    'SUPABASE_ANON_KEY',
    defaultValue: '',
  );

  static const String _kHwid = 'hwid';
  static const String _kActivated = 'activated';
  static const String _kSerial = 'serial';
  static const String _kLicenseJson = 'local_license_json';
  static const String _kPendingReq = 'pending_request_code';
  static const String _kLastSeenMs = 'last_seen_epoch_ms';
  static const String _kAccessToken = 'auth_access_token';

  static bool get isConfigured =>
      supabaseUrl.trim().isNotEmpty && supabaseAnonKey.trim().isNotEmpty;

  static String get _baseUrl =>
      supabaseUrl.trim().replaceAll(RegExp(r'/+$'), '');

  static String get platformLabel => defaultTargetPlatform.name;

  static String get deviceName {
    try {
      final host = Platform.localHostname.trim();
      if (host.isNotEmpty) return '$host ($platformLabel)';
    } catch (_) {}
    return platformLabel;
  }

  static Future<Database> _ensureTable() async {
    final db = await DbHelper.instance.database;
    await db.execute('''
      CREATE TABLE IF NOT EXISTS app_meta (
        key TEXT PRIMARY KEY,
        value TEXT
      )
    ''');
    return db;
  }

  static Future<String?> _getMeta(Database db, String key) async {
    final res = await db.query(
      'app_meta',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (res.isEmpty) return null;
    final val = res.first['value'];
    if (val == null) return null;
    final str = '$val'.trim();
    return str.isEmpty ? null : str;
  }

  static Future<void> _setMeta(Database db, String key, String value) async {
    await db.insert(
      'app_meta',
      <String, Object?>{'key': key, 'value': value},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  static Future<void> _removeMeta(Database db, String key) async {
    await db.delete('app_meta', where: 'key = ?', whereArgs: [key]);
  }

  static Map<String, String> _headers({String? bearer}) => {
        'Content-Type': 'application/json',
        'apikey': supabaseAnonKey,
        'Authorization': 'Bearer ${bearer ?? supabaseAnonKey}',
      };

  static Future<String> getDeviceHwid() async {
    final db = await _ensureTable();
    final saved = await _getMeta(db, _kHwid);
    if (saved != null && saved.length >= 8) {
      return saved.toUpperCase();
    }

    String rawSeed = '';
    if (Platform.isWindows) {
      try {
        final res = await Process.run(
          'reg',
          [
            'query',
            r'HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Cryptography',
            '/v',
            'MachineGuid',
          ],
          runInShell: false,
        );
        if (res.exitCode == 0) {
          final match = RegExp(
            r'MachineGuid\s+REG_SZ\s+([A-Za-z0-9\-]+)',
            caseSensitive: false,
          ).firstMatch('${res.stdout}');
          if (match != null) {
            rawSeed = 'WIN:${match.group(1)}';
          }
        }
      } catch (_) {}
    }

    if (rawSeed.isEmpty) {
      final rand = Random.secure();
      final bytes = List<int>.generate(16, (_) => rand.nextInt(256));
      rawSeed =
          '${DateTime.now().millisecondsSinceEpoch}-$platformLabel-${base64UrlEncode(bytes)}-ONYX';
    }

    final digest = sha256
        .convert(utf8.encode('ONYX_NEBRAS::$rawSeed'))
        .toString()
        .substring(0, 12)
        .toUpperCase();
    final hwid = 'ONYX-$digest';
    await _setMeta(db, _kHwid, hwid);
    return hwid;
  }

  @Deprecated(
    'تم إيقاف توليد الأكواد محلياً لمنع تسريب المفتاح السري. الإصدار يتم عبر السيرفر (تطبيق الوكيل أو المطور) فقط.',
  )
  static String generateExpectedKey(String hwid) => '';

  /// فحص محلي سريع للترخيص الصادر من السيرفر (مع فترة السماح وفحص تراجع الساعة).
  static Future<bool> isActivated() async {
    final db = await _ensureTable();
    final local = await loadLocalLicense();
    if (local == null || !local.isActive) {
      return false;
    }

    final currentHwid = await getDeviceHwid();
    if (local.boundHwid.toUpperCase() != currentHwid.toUpperCase()) {
      return false;
    }

    final lastSeenStr = await _getMeta(db, _kLastSeenMs);
    final lastSeen = int.tryParse(lastSeenStr ?? '') ?? 0;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final clockRolledBack = lastSeen > 0 && nowMs < lastSeen - 3600000;
    if (clockRolledBack || local.needsOnlineRefresh) {
      return false;
    }

    return true;
  }

  /// متوافقة مع الشاشات القديمة: ترسل السيريال للتحقق عبر Supabase بدلاً من الفحص المحلي.
  static Future<bool> activateWithSerial(String serial) async {
    final res = await activateByKey(serial);
    return res.ok;
  }

  static Future<List<LicensePlan>> fetchPlans() async {
    if (!isConfigured) return LicensePlan.fallbackPlans;
    try {
      final uri = Uri.parse(
        '$_baseUrl/rest/v1/license_plans?is_active=eq.true&order=price_usd.asc',
      );
      final res = await http
          .get(uri, headers: _headers())
          .timeout(const Duration(seconds: 12));
      if (res.statusCode == 200) {
        final decoded = jsonDecode(utf8.decode(res.bodyBytes));
        if (decoded is List && decoded.isNotEmpty) {
          return decoded
              .whereType()
              .map((m) => LicensePlan.fromJson(Map<String, dynamic>.from(m)))
              .toList();
        }
      }
    } catch (_) {}
    return LicensePlan.fallbackPlans;
  }

  static Future<LicenseApiResult> submitPurchaseRequest({
    required String shopName,
    required String customerName,
    required String phone,
    required String sector,
    required String planCode,
    String agentCode = '',
  }) async {
    if (!isConfigured) {
      return const LicenseApiResult(
        ok: false,
        message: 'إعدادات السيرفر (SUPABASE_URL / ANON_KEY) غير ممرّرة في هذه النسخة',
      );
    }

    try {
      final hwid = await getDeviceHwid();
      final uri = Uri.parse('$_baseUrl/rest/v1/rpc/submit_activation_request');
      final res = await http
          .post(
            uri,
            headers: _headers(),
            body: jsonEncode({
              'p_shop_name': shopName.trim(),
              'p_customer_name': customerName.trim(),
              'p_phone': phone.trim(),
              'p_sector': sector.trim(),
              'p_plan_code': planCode.trim(),
              'p_hwid': hwid,
              'p_platform': platformLabel,
              'p_device_name': deviceName,
              'p_agent_code': agentCode.trim(),
            }),
          )
          .timeout(const Duration(seconds: 15));

      final data = _decodeJsonMap(res);
      if (res.statusCode >= 200 && res.statusCode < 300 && data['ok'] == true) {
        final code = '${data['request_code'] ?? ''}';
        await savePendingRequestCode(code);
        return LicenseApiResult(
          ok: true,
          requestCode: code,
          status: '${data['status'] ?? 'pending'}',
          message: data['already_pending'] == true
              ? 'لديك طلب معلّق مسبقاً برقم: $code'
              : 'تم إرسال طلبك للوكيل والمطور برقم: $code',
        );
      }

      final isServerTransient = res.statusCode >= 500 || res.statusCode == 429;
      return LicenseApiResult(
        ok: false,
        networkError: isServerTransient,
        message: '${data['error'] ?? data['message'] ?? 'تعذر إرسال الطلب'}',
      );
    } on SocketException {
      return const LicenseApiResult(
        ok: false,
        networkError: true,
        message: 'لا يوجد اتصال بالإنترنت حالياً',
      );
    } on TimeoutException {
      return const LicenseApiResult(
        ok: false,
        networkError: true,
        message: 'انتهت مهلة الاتصال بالسيرفر',
      );
    } catch (e) {
      return LicenseApiResult(
        ok: false,
        networkError: true,
        message: 'تعذر الاتصال بالسيرفر: $e',
      );
    }
  }

  static Future<LicenseApiResult> checkPurchaseRequestStatus(
    String requestCode,
  ) async {
    if (!isConfigured) {
      return const LicenseApiResult(
        ok: false,
        message: 'إعدادات السيرفر غير ممرّرة',
      );
    }

    try {
      final hwid = await getDeviceHwid();
      final uri = Uri.parse('$_baseUrl/rest/v1/rpc/check_request_status');
      final res = await http
          .post(
            uri,
            headers: _headers(),
            body: jsonEncode({
              'p_request_code': requestCode.trim(),
              'p_hwid': hwid,
            }),
          )
          .timeout(const Duration(seconds: 15));

      final data = _decodeJsonMap(res);
      if (res.statusCode >= 200 && res.statusCode < 300 && data['ok'] == true) {
        final status = '${data['status'] ?? ''}';
        if (status == 'approved' && data['license'] is Map) {
          final lic = LocalLicenseInfo.fromServerJson(
            Map<String, dynamic>.from(data['license'] as Map),
            hwid,
          );
          await saveLocalLicense(lic);
          await clearPendingRequestCode();
          return LicenseApiResult(
            ok: true,
            status: 'approved',
            license: lic,
            message: 'تمت الموافقة وتفعيل النظام بنجاح',
          );
        }
        if (status == 'rejected') {
          await clearPendingRequestCode();
          return LicenseApiResult(
            ok: false,
            status: 'rejected',
            message: 'تم رفض الطلب: ${data['note'] ?? 'تواصل مع الوكيل'}',
          );
        }
        return const LicenseApiResult(
          ok: true,
          status: 'pending',
          message: 'الطلب ما زال بانتظار موافقة الوكيل أو المطور',
        );
      }

      final isServerTransient = res.statusCode >= 500 || res.statusCode == 429;
      return LicenseApiResult(
        ok: false,
        networkError: isServerTransient,
        message: '${data['error'] ?? 'تعذر التحقق من حالة الطلب'}',
      );
    } on SocketException {
      return const LicenseApiResult(
        ok: false,
        networkError: true,
        message: 'لا يوجد اتصال بالإنترنت للتحقق من الطلب',
      );
    } on TimeoutException {
      return const LicenseApiResult(
        ok: false,
        networkError: true,
        message: 'انتهت مهلة الاتصال بالسيرفر',
      );
    } catch (_) {
      return const LicenseApiResult(
        ok: false,
        networkError: true,
        message: 'تعذر الاتصال بالسيرفر للتحقق من الطلب',
      );
    }
  }

  static Future<LicenseApiResult> activateByKey(String licenseKey) async {
    final normalizedKey = licenseKey.trim().toUpperCase();
    if (normalizedKey.length < 8) {
      return const LicenseApiResult(
        ok: false,
        message: 'أدخل كود تفعيل صحيحاً',
      );
    }
    if (!isConfigured) {
      return const LicenseApiResult(
        ok: false,
        message: 'إعدادات السيرفر (SUPABASE_URL / ANON_KEY) غير ممرّرة',
      );
    }

    try {
      final hwid = await getDeviceHwid();
      final uri = Uri.parse('$_baseUrl/rest/v1/rpc/activate_client_device');
      final res = await http
          .post(
            uri,
            headers: _headers(),
            body: jsonEncode({
              'p_license_key': normalizedKey,
              'p_hwid': hwid,
              'p_platform': platformLabel,
              'p_device_name': deviceName,
            }),
          )
          .timeout(const Duration(seconds: 15));

      final data = _decodeJsonMap(res);
      if (res.statusCode >= 200 &&
          res.statusCode < 300 &&
          data['ok'] == true &&
          data['license'] is Map) {
        final lic = LocalLicenseInfo.fromServerJson(
          Map<String, dynamic>.from(data['license'] as Map),
          hwid,
        );
        await saveLocalLicense(lic);
        await clearPendingRequestCode();
        return LicenseApiResult(
          ok: true,
          status: 'active',
          license: lic,
          message: 'تم تفعيل الترخيص بنجاح',
        );
      }

      final isServerTransient = res.statusCode >= 500 || res.statusCode == 429;
      return LicenseApiResult(
        ok: false,
        networkError: isServerTransient,
        status: data['license_status']?.toString(),
        message: '${data['error'] ?? data['message'] ?? 'تعذر تفعيل الكود'}',
      );
    } on SocketException {
      return const LicenseApiResult(
        ok: false,
        networkError: true,
        message: 'لا يوجد اتصال بالإنترنت للتفعيل',
      );
    } on TimeoutException {
      return const LicenseApiResult(
        ok: false,
        networkError: true,
        message: 'انتهت مهلة الاتصال بالسيرفر',
      );
    } catch (e) {
      return LicenseApiResult(
        ok: false,
        networkError: true,
        message: 'تعذر الاتصال بالسيرفر: $e',
      );
    }
  }

  static Future<LicenseApiResult> loginWithEmailPassword({
    required String email,
    required String password,
  }) async {
    if (!isConfigured) {
      return const LicenseApiResult(
        ok: false,
        message: 'إعدادات السيرفر غير ممرّرة',
      );
    }

    try {
      final authUri = Uri.parse('$_baseUrl/auth/v1/token?grant_type=password');
      final authRes = await http
          .post(
            authUri,
            headers: _headers(),
            body: jsonEncode({
              'email': email.trim(),
              'password': password,
            }),
          )
          .timeout(const Duration(seconds: 15));

      final authData = _decodeJsonMap(authRes);
      if (authRes.statusCode < 200 || authRes.statusCode >= 300) {
        final isServerTransient =
            authRes.statusCode >= 500 || authRes.statusCode == 429;
        return LicenseApiResult(
          ok: false,
          networkError: isServerTransient,
          message:
              '${authData['error_description'] ?? authData['msg'] ?? 'بيانات الدخول غير صحيحة'}',
        );
      }

      final token = '${authData['access_token'] ?? ''}';
      if (token.isEmpty) {
        return const LicenseApiResult(
          ok: false,
          message: 'لم يتم استلام رمز الجلسة',
        );
      }

      final db = await _ensureTable();
      await _setMeta(db, _kAccessToken, token);

      final hwid = await getDeviceHwid();
      final licUri = Uri.parse('$_baseUrl/rest/v1/rpc/get_my_active_license');
      final licRes = await http
          .post(
            licUri,
            headers: _headers(bearer: token),
            body: jsonEncode({
              'p_hwid': hwid,
              'p_platform': platformLabel,
              'p_device_name': deviceName,
            }),
          )
          .timeout(const Duration(seconds: 15));

      final licData = _decodeJsonMap(licRes);
      if (licRes.statusCode >= 200 &&
          licRes.statusCode < 300 &&
          licData['ok'] == true &&
          licData['license'] is Map) {
        final lic = LocalLicenseInfo.fromServerJson(
          Map<String, dynamic>.from(licData['license'] as Map),
          hwid,
        );
        await saveLocalLicense(lic);
        return LicenseApiResult(
          ok: true,
          status: 'active',
          license: lic,
          message: 'تم تسجيل الدخول وتفعيل الجهاز بنجاح',
        );
      }

      return LicenseApiResult(
        ok: false,
        message:
            '${licData['error'] ?? 'لا يوجد ترخيص فعّال مرتبط بهذا الحساب'}',
      );
    } on SocketException {
      return const LicenseApiResult(
        ok: false,
        networkError: true,
        message: 'لا يوجد اتصال بالإنترنت',
      );
    } on TimeoutException {
      return const LicenseApiResult(
        ok: false,
        networkError: true,
        message: 'انتهت مهلة الاتصال بالسيرفر',
      );
    } catch (e) {
      return LicenseApiResult(
        ok: false,
        networkError: true,
        message: 'خطأ في تسجيل الدخول: $e',
      );
    }
  }

  /// بوابة التشغيل عند فتح النظام: تتحقق من السيرفر وتسمح بالأوفلاين ضمن فترة السماح فقط.
  static Future<LicenseApiResult> checkStoredLicenseGate() async {
    final local = await loadLocalLicense();
    if (local == null) {
      return const LicenseApiResult(ok: false, status: 'missing');
    }

    final hwid = await getDeviceHwid();
    if (local.boundHwid.toUpperCase() != hwid.toUpperCase()) {
      await clearLocalLicense();
      return const LicenseApiResult(
        ok: false,
        status: 'hwid_mismatch',
        message: 'الترخيص غير مرتبط بهذا الجهاز',
      );
    }

    final db = await _ensureTable();
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final lastSeen = int.tryParse(await _getMeta(db, _kLastSeenMs) ?? '') ?? 0;
    final clockRolledBack = lastSeen > 0 && nowMs < lastSeen - 3600000;
    if (!clockRolledBack) {
      await _setMeta(db, _kLastSeenMs, '$nowMs');
    }

    if (local.isExpired) {
      await clearLocalLicense();
      return const LicenseApiResult(
        ok: false,
        status: 'expired',
        message: 'انتهت صلاحية الاشتراك، يرجى التجديد عبر الوكيل أو المطور',
      );
    }

    if (!isConfigured) {
      return const LicenseApiResult(
        ok: false,
        status: 'unconfigured',
        message: 'إعدادات السيرفر غير ممرّرة في هذه النسخة',
      );
    }

    final onlineRes = await activateByKey(local.licenseKey);
    if (onlineRes.ok && onlineRes.license != null) {
      return onlineRes;
    }

    // رفض صريح من السيرفر (إيقاف / انتهاء / إلغاء ربط / كود محذوف)
    if (!onlineRes.networkError) {
      await clearLocalLicense();
      return onlineRes;
    }

    // انقطاع إنترنت أو عطل مؤقت في السيرفر: السماح ضمن فترة السماح إن لم يُتلاعب بالساعة
    if (!local.needsOnlineRefresh && !clockRolledBack) {
      return LicenseApiResult(
        ok: true,
        status: 'offline_grace',
        license: local,
      );
    }

    return LicenseApiResult(
      ok: false,
      status: clockRolledBack ? 'clock_invalid' : 'grace_exceeded',
      message: clockRolledBack
          ? 'تم رصد رجوع في تاريخ الجهاز، يرجى الاتصال بالإنترنت للتحقق'
          : 'يلزم الاتصال بالإنترنت لتجديد التحقق الدوري للترخيص',
    );
  }

  static Future<void> saveLocalLicense(LocalLicenseInfo lic) async {
    final db = await _ensureTable();
    await _setMeta(db, _kLicenseJson, jsonEncode(lic.toJson()));
    await _setMeta(db, _kActivated, 'true');
    await _setMeta(db, _kSerial, lic.licenseKey);
    await _setMeta(
      db,
      _kLastSeenMs,
      '${DateTime.now().millisecondsSinceEpoch}',
    );
  }

  static Future<LocalLicenseInfo?> loadLocalLicense() async {
    final db = await _ensureTable();
    final raw = await _getMeta(db, _kLicenseJson);
    if (raw == null) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return LocalLicenseInfo.fromJson(Map<String, dynamic>.from(decoded));
      }
    } catch (_) {}
    return null;
  }

  static Future<void> clearLocalLicense() async {
    final db = await _ensureTable();
    await _removeMeta(db, _kLicenseJson);
    await _setMeta(db, _kActivated, 'false');
    await _removeMeta(db, _kSerial);
  }

  static Future<void> savePendingRequestCode(String code) async {
    final db = await _ensureTable();
    await _setMeta(db, _kPendingReq, code.trim());
  }

  static Future<String?> loadPendingRequestCode() async {
    final db = await _ensureTable();
    return _getMeta(db, _kPendingReq);
  }

  static Future<void> clearPendingRequestCode() async {
    final db = await _ensureTable();
    await _removeMeta(db, _kPendingReq);
  }

  static Map<String, dynamic> _decodeJsonMap(http.Response res) {
    try {
      final decoded = jsonDecode(utf8.decode(res.bodyBytes));
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    return {};
  }
}
