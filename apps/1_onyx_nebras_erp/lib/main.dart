import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:onyx_core/phone_smart_parser.dart';
import 'package:onyx_core/sectors_config.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'core/local_db/local_database.dart';
import 'core/sync_engine/sync_engine.dart';

// تُمرَّر تلقائياً عند البناء عبر GitHub Actions:
// --dart-define=SUPABASE_URL=...
// --dart-define=SUPABASE_ANON_KEY=...
const String _supabaseUrl = String.fromEnvironment('SUPABASE_URL');
const String _supabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');

class _ErpColors {
  _ErpColors._();

  static const Color background = Color(0xFF0B1117);
  static const Color surface = Color(0xFF141C26);
  static const Color surfaceLight = Color(0xFF1D2735);
  static const Color gold = Color(0xFFD4AF37);
  static const Color teal = Color(0xFF00BFA5);
  static const Color danger = Color(0xFFEF5350);
  static const Color warning = Color(0xFFFFB300);
  static const Color info = Color(0xFF42A5F5);
  static const Color textPrimary = Color(0xFFF3F6FA);
  static const Color textMuted = Color(0xFF90A0B5);
  static const Color border = Color(0xFF263344);
}

// =============================================================================
// أدوات مساعدة (التنسيق، بصمة الجهاز، وتجزئة كلمات مرور الموظفين محلياً)
// =============================================================================

double _toDouble(dynamic value, {double fallback = 0.0}) {
  if (value == null) return fallback;
  if (value is num) return value.toDouble();
  return double.tryParse(value.toString().trim()) ?? fallback;
}

bool _toBool(dynamic value, {bool fallback = false}) {
  if (value == null) return fallback;
  if (value is bool) return value;
  if (value is num) return value != 0;
  final s = value.toString().trim().toLowerCase();
  if (s == 'true' || s == '1' || s == 'yes') return true;
  if (s == 'false' || s == '0' || s == 'no') return false;
  return fallback;
}

String _fmtMoney(num value) {
  final v = value.toDouble();
  final isWhole = (v - v.roundToDouble()).abs() < 0.005;
  return isWhole ? v.round().toString() : v.toStringAsFixed(2);
}

String _fmtDateTime(dynamic raw) {
  if (raw == null) return '-';
  final dt = DateTime.tryParse(raw.toString());
  if (dt == null) return raw.toString();
  final l = dt.toLocal();
  final y = l.year.toString().padLeft(4, '0');
  final m = l.month.toString().padLeft(2, '0');
  final d = l.day.toString().padLeft(2, '0');
  final hh = l.hour.toString().padLeft(2, '0');
  final mm = l.minute.toString().padLeft(2, '0');
  return '$y-$m-$d  $hh:$mm';
}

String _invoiceTypeLabel(String type) {
  switch (type.toLowerCase()) {
    case 'purchase':
      return 'فاتورة مشتريات';
    case 'sale_return':
      return 'مرتجع مبيعات';
    case 'purchase_return':
      return 'مرتجع مشتريات';
    default:
      return 'فاتورة مبيعات';
  }
}

String _paymentMethodLabel(String method) {
  switch (method.toLowerCase()) {
    case 'visa':
      return 'بطاقة Visa';
    case 'mastercard':
      return 'بطاقة Mastercard';
    case 'credit':
      return 'آجل (على الحساب)';
    default:
      return 'نقداً';
  }
}

String _partnerTypeLabel(String type) {
  switch (type.toLowerCase()) {
    case 'supplier':
      return 'مورد';
    case 'both':
      return 'عميل ومورد';
    default:
      return 'عميل';
  }
}

String _activationStatusLabel(String status) {
  switch (status.toLowerCase()) {
    case 'active':
      return 'نشط';
    case 'suspended':
      return 'موقوف مؤقتاً من الإدارة';
    case 'revoked':
      return 'تم إلغاء الترخيص';
    case 'expired':
      return 'منتهي الصلاحية';
    default:
      return 'بانتظار الاعتماد';
  }
}

Future<void> _copyWithSnack(
  BuildContext context,
  String text,
  String message,
) async {
  await Clipboard.setData(ClipboardData(text: text));
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(message),
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 2),
    ),
  );
}

class _DeviceIdentity {
  _DeviceIdentity._();

  static String get currentPlatform {
    if (kIsWeb) return 'web';
    if (Platform.isWindows) return 'windows';
    if (Platform.isAndroid) return 'android';
    return 'windows';
  }

  static Future<String> resolveHwid() async {
    if (kIsWeb) return 'WEB-ONX-LOCAL-0001';

    final dir = await getApplicationDocumentsDirectory();
    final file = File(p.join(dir.path, 'OnyxNebrasERP', 'device_hwid.txt'));

    try {
      if (await file.exists()) {
        final saved = (await file.readAsString()).trim().toUpperCase();
        if (saved.length >= 6) return saved;
      }
    } catch (_) {}

    final prefix = Platform.isWindows ? 'WIN' : 'AND';
    final rand = Random.secure();
    final seedBytes = <int>[
      ...utf8.encode(
        '${Platform.operatingSystem}|${Platform.localHostname}|${DateTime.now().microsecondsSinceEpoch}',
      ),
      ...List<int>.generate(16, (_) => rand.nextInt(256)),
    ];

    int h1 = 0x9E3779B1;
    int h2 = 0x85EBCA77;
    int h3 = 0xC2B2AE3D;
    for (var i = 0; i < seedBytes.length; i++) {
      final b = seedBytes[i];
      h1 = ((h1 ^ b) * 0x01000193) & 0xFFFFFFFF;
      h2 = ((h2 + b + (h1 >> 3)) * 0x27D4EB2D) & 0xFFFFFFFF;
      h3 = ((h3 ^ (h2 >> 5) ^ (b * 31)) * 0x165667B1) & 0xFFFFFFFF;
    }

    final p1 = h1.toRadixString(16).toUpperCase().padLeft(8, '0').substring(0, 4);
    final p2 = h2.toRadixString(16).toUpperCase().padLeft(8, '0').substring(0, 4);
    final p3 = h3.toRadixString(16).toUpperCase().padLeft(8, '0').substring(0, 4);
    final hwid = '$prefix-$p1-$p2-$p3';

    try {
      await Directory(p.dirname(file.path)).create(recursive: true);
      await file.writeAsString(hwid, flush: true);
    } catch (_) {}

    return hwid;
  }
}

class _LocalPasswordHasher {
  _LocalPasswordHasher._();

  static String hash(String password, {String? salt}) {
    final usedSalt = salt ?? _randomSalt();
    final digest = _computeDigest('$usedSalt::$password');
    return 'onx1\$$usedSalt\$$digest';
  }

  static bool verify(String password, String storedHash) {
    if (storedHash.isEmpty) return false;
    final parts = storedHash.split('\$');
    if (parts.length == 3 && parts[0] == 'onx1') {
      final expected = _computeDigest('${parts[1]}::$password');
      return _constantTimeEquals(expected, parts[2]);
    }
    return _constantTimeEquals(storedHash, password);
  }

  static String _randomSalt() {
    final rand = Random.secure();
    final bytes = List<int>.generate(8, (_) => rand.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  static String _computeDigest(String input) {
    final bytes = utf8.encode(input);
    final state = List<int>.from(const [
      0x6A09E667,
      0xBB67AE85,
      0x3C6EF372,
      0xA54FF53A,
      0x510E527F,
      0x9B05688C,
      0x1F83D9AB,
      0x5BE0CD19,
    ]);

    for (var round = 0; round < 2048; round++) {
      for (var i = 0; i < bytes.length; i++) {
        final idx = (i + round) & 7;
        final prev = state[(idx + 7) & 7];
        var v = state[idx] ^ bytes[i] ^ (round + 1);
        v = ((v * 0x01000193) + prev) & 0xFFFFFFFF;
        state[idx] = ((v << 7) | (v >> 25)) & 0xFFFFFFFF;
      }
    }

    return state.map((s) => s.toRadixString(16).padLeft(8, '0')).join();
  }

  static bool _constantTimeEquals(String a, String b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }
}

SupabaseClient? _tryGetSupabase() {
  try {
    return Supabase.instance.client;
  } catch (_) {
    return null;
  }
}

String _reasonToArabic(String reason) {
  switch (reason.toLowerCase()) {
    case 'missing_credentials':
      return 'بيانات بصمة الجهاز أو السريال غير مكتملة.';
    case 'not_found':
      return 'لم يتم العثور على ترخيص مطابق لبصمة الجهاز وهذا السريال.';
    case 'suspended':
      return 'هذا الترخيص موقوف مؤقتاً من قبل الإدارة.';
    case 'revoked':
      return 'تم إلغاء هذا الترخيص نهائياً.';
    case 'expired':
      return 'انتهت صلاحية هذا الترخيص. تواصل مع الموزع للتجديد.';
    case 'pending':
      return 'طلب التفعيل ما زال قيد المراجعة.';
    default:
      return 'تعذّر التحقق من الترخيص: $reason';
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  bool supabaseReady = false;
  if (_supabaseUrl.trim().isNotEmpty && _supabaseAnonKey.trim().isNotEmpty) {
    try {
      await Supabase.initialize(
        url: _supabaseUrl.trim(),
        anonKey: _supabaseAnonKey.trim(),
      );
      supabaseReady = true;
    } catch (_) {
      supabaseReady = false;
    }
  }

  runApp(OnyxNebrasErpApp(supabaseConfigured: supabaseReady));
}

class OnyxNebrasErpApp extends StatelessWidget {
  final bool supabaseConfigured;

  const OnyxNebrasErpApp({super.key, required this.supabaseConfigured});

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.dark(
      primary: _ErpColors.gold,
      onPrimary: Colors.black,
      secondary: _ErpColors.teal,
      onSecondary: Colors.black,
      surface: _ErpColors.surface,
      onSurface: _ErpColors.textPrimary,
      error: _ErpColors.danger,
    );

    return MaterialApp(
      title: 'أونكس نبراس — Onyx Nebras ERP',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        colorScheme: scheme,
        scaffoldBackgroundColor: _ErpColors.background,
        appBarTheme: const AppBarTheme(
          backgroundColor: _ErpColors.surface,
          foregroundColor: _ErpColors.textPrimary,
          elevation: 0,
          centerTitle: false,
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: _ErpColors.surfaceLight,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: _ErpColors.border),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: _ErpColors.border),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: _ErpColors.gold, width: 1.5),
          ),
        ),
        snackBarTheme: const SnackBarThemeData(
          backgroundColor: _ErpColors.surfaceLight,
          contentTextStyle: TextStyle(color: _ErpColors.textPrimary),
        ),
      ),
      builder: (context, child) => Directionality(
        textDirection: TextDirection.rtl,
        child: child ?? const SizedBox.shrink(),
      ),
      home: ErpActivationGate(supabaseConfigured: supabaseConfigured),
    );
  }
}

// =============================================================================
// 1) بوابة التفعيل (تعمل أوفلاين بعد التفعيل الأول + تحقق خلفي صامت)
// =============================================================================

class ErpActivationGate extends StatefulWidget {
  final bool supabaseConfigured;

  const ErpActivationGate({super.key, required this.supabaseConfigured});

  @override
  State<ErpActivationGate> createState() => _ErpActivationGateState();
}

class _ErpActivationGateState extends State<ErpActivationGate> {
  final _localDb = LocalDatabase.instance;

  bool _loading = true;
  String _hwid = '';
  String _platform = 'windows';
  Map<String, dynamic>? _activation;
  String? _companyName;
  String? _lockMessage;

  @override
  void initState() {
    super.initState();
    _bootstrap();
  }

  bool _isActivationValidLocally(Map<String, dynamic>? row, String hwid) {
    if (row == null) return false;
    final serial = (row['license_serial'] ?? '').toString().trim();
    if (serial.isEmpty) return false;

    final savedHwid = (row['device_hwid'] ?? '').toString().trim().toUpperCase();
    if (savedHwid.isNotEmpty && savedHwid != hwid.toUpperCase()) {
      _lockMessage = 'الترخيص المحفوظ مرتبط بجهاز آخر ($savedHwid).';
      return false;
    }

    final status = (row['status'] ?? 'active').toString().trim().toLowerCase();
    if (status != 'active') {
      _lockMessage = _activationStatusLabel(status);
      return false;
    }

    final expiresRaw = row['expires_at']?.toString().trim() ?? '';
    if (expiresRaw.isNotEmpty) {
      final exp = DateTime.tryParse(expiresRaw);
      if (exp != null && exp.toUtc().isBefore(DateTime.now().toUtc())) {
        _lockMessage = 'انتهت صلاحية هذا الترخيص. تواصل مع الموزع للتجديد.';
        return false;
      }
    }

    _lockMessage = null;
    return true;
  }

  Future<String?> _loadCompanyName(String? tenantId) async {
    if (tenantId == null || tenantId.trim().isEmpty) return null;
    final db = await _localDb.database;
    final rows = await db.query(
      'tenants',
      columns: ['company_name'],
      where: 'id = ?',
      whereArgs: [tenantId.trim()],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first['company_name']?.toString();
  }

  Future<void> _bootstrap() async {
    final hwid = await _DeviceIdentity.resolveHwid();
    final platform = _DeviceIdentity.currentPlatform;
    final saved = await _localDb.getSavedActivationRecord();
    final company = await _loadCompanyName(saved?['tenant_id']?.toString());

    final isValid = _isActivationValidLocally(saved, hwid);

    if (!mounted) return;
    setState(() {
      _hwid = hwid;
      _platform = platform;
      _activation = isValid ? saved : null;
      _companyName = company;
      _loading = false;
    });

    if (isValid && saved != null && widget.supabaseConfigured) {
      unawaited(_silentVerifyOnline(saved));
    }
  }

  Future<void> _silentVerifyOnline(Map<String, dynamic> saved) async {
    final client = _tryGetSupabase();
    if (client == null) return;

    final hwid = (saved['device_hwid'] ?? _hwid).toString().trim().toUpperCase();
    final serial = (saved['license_serial'] ?? '').toString().trim().toUpperCase();
    final platform = (saved['platform'] ?? _platform).toString().trim().toLowerCase();
    if (hwid.isEmpty || serial.isEmpty) return;

    try {
      final res = await client.functions.invoke(
        'license_generator',
        body: {
          'action': 'verify',
          'device_hwid': hwid,
          'license_serial': serial,
          'platform': platform,
        },
      );

      final body = res.data;
      if (body is Map && body['valid'] == true && body['activation'] is Map) {
        final act = Map<String, dynamic>.from(body['activation'] as Map);
        await _persistVerifiedActivation(act);
        if (!mounted) return;
        setState(() {
          _activation = act;
          _companyName = act['company_name']?.toString() ?? _companyName;
          _lockMessage = null;
        });
      }
    } on FunctionException catch (e) {
      if (e.status == 403 || e.status == 404) {
        String reason = e.status == 404 ? 'not_found' : 'suspended';
        final details = e.details;
        if (details is Map && details['reason'] != null) {
          reason = details['reason'].toString();
        }
        final updated = Map<String, dynamic>.from(saved);
        if (e.status == 403) {
          updated['status'] = reason;
          await _localDb.saveActivationRecord(updated);
        }
        try {
          await client.auth.signOut(scope: SignOutScope.local);
        } catch (_) {}
        if (!mounted) return;
        setState(() {
          _activation = null;
          _lockMessage = _reasonToArabic(reason);
        });
      }
    } catch (_) {
      // انقطاع الشبكة لا يمنع العمل أوفلاين
    }
  }

  Future<void> _persistVerifiedActivation(Map<String, dynamic> act) async {
    await _localDb.saveActivationRecord(act);

    final tenantId = act['tenant_id']?.toString().trim() ?? '';
    final companyName = act['company_name']?.toString().trim() ?? '';
    if (tenantId.isNotEmpty) {
      await _localDb.upsertRowFromRemote('tenants', {
        'id': tenantId,
        'company_name': companyName.isEmpty ? 'منشأة أونكس نبراس' : companyName,
        'sector_id': act['sector_id']?.toString() ?? 'mobile_electronics',
        'status': 'active',
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      });

      final existingBranches = await _localDb.getBranches(tenantId);
      if (existingBranches.isEmpty) {
        await _localDb.upsertBranchOffline(
          tenantId: tenantId,
          nameAr: 'الفرع الرئيسي',
          code: 'MAIN',
          isMain: true,
          enqueueForSync: true,
        );
      }
    }
  }

  Future<void> _handleActivated(Map<String, dynamic> act) async {
    await _persistVerifiedActivation(act);
    if (!mounted) return;
    setState(() {
      _activation = act;
      _companyName = act['company_name']?.toString() ?? 'منشأة أونكس نبراس';
      _lockMessage = null;
    });
  }

  Future<void> _forceReactivation(String? reason) async {
    if (!mounted) return;
    setState(() {
      _activation = null;
      _lockMessage = reason;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    final active = _activation;
    if (active == null) {
      return ErpActivationScreen(
        hwid: _hwid,
        platform: _platform,
        supabaseConfigured: widget.supabaseConfigured,
        lockMessage: _lockMessage,
        onActivated: _handleActivated,
      );
    }

    return ErpStaffGate(
      activation: active,
      companyName: _companyName ?? 'أونكس نبراس ERP',
      supabaseConfigured: widget.supabaseConfigured,
      onActivationUpdated: (updated) {
        setState(() {
          _activation = updated;
          _companyName = updated['company_name']?.toString() ?? _companyName;
        });
      },
      onActivationLocked: _forceReactivation,
    );
  }
}

class ErpActivationScreen extends StatefulWidget {
  final String hwid;
  final String platform;
  final bool supabaseConfigured;
  final String? lockMessage;
  final Future<void> Function(Map<String, dynamic> activation) onActivated;

  const ErpActivationScreen({
    super.key,
    required this.hwid,
    required this.platform,
    required this.supabaseConfigured,
    required this.onActivated,
    this.lockMessage,
  });

  @override
  State<ErpActivationScreen> createState() => _ErpActivationScreenState();
}

class _ErpActivationScreenState extends State<ErpActivationScreen> {
  final _serialCtrl = TextEditingController();
  bool _verifying = false;
  String? _error;

  @override
  void dispose() {
    _serialCtrl.dispose();
    super.dispose();
  }

  Future<void> _pasteSerial() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final raw = data?.text?.trim() ?? '';
    if (raw.isEmpty) return;
    setState(() {
      _serialCtrl.text = raw.toUpperCase().replaceAll(RegExp(r'\s+'), '');
    });
  }

  Future<void> _verifyAndActivate() async {
    final serial = _serialCtrl.text.trim().toUpperCase().replaceAll(RegExp(r'\s+'), '');
    if (serial.length < 8) {
      setState(() => _error = 'أدخل سريال تفعيل صحيح (ONX-XXXX-XXXX-XXXX-XXXX).');
      return;
    }

    final client = _tryGetSupabase();
    if (!widget.supabaseConfigured || client == null) {
      setState(
        () => _error =
            'إعدادات Supabase غير ممرّرة في هذه النسخة. أعد البناء مع SUPABASE_URL وSUPABASE_ANON_KEY.',
      );
      return;
    }

    setState(() {
      _verifying = true;
      _error = null;
    });

    try {
      final res = await client.functions.invoke(
        'license_generator',
        body: {
          'action': 'verify',
          'device_hwid': widget.hwid,
          'license_serial': serial,
          'platform': widget.platform,
        },
      );

      final data = res.data;
      if (data is Map && data['valid'] == true && data['activation'] is Map) {
        final act = Map<String, dynamic>.from(data['activation'] as Map);
        await widget.onActivated(act);
        return;
      }

      final reason = (data is Map && data['reason'] != null)
          ? data['reason'].toString()
          : 'invalid_response';
      setState(() => _error = _reasonToArabic(reason));
    } on FunctionException catch (e) {
      String reason = e.reasonPhrase ?? 'server_error';
      final details = e.details;
      if (details is Map && details['reason'] != null) {
        reason = details['reason'].toString();
      }
      setState(() => _error = _reasonToArabic(reason));
    } catch (e) {
      setState(() => _error = 'تعذّر الاتصال بالخادم. تحقق من الإنترنت ثم حاول مجدداً.');
    } finally {
      if (mounted) setState(() => _verifying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: _ErpColors.surface,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: _ErpColors.border),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(18),
                        child: Image.asset(
                          'lib/logo/erp_icon.jpeg',
                          package: 'onyx_core',
                          width: 78,
                          height: 78,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => Container(
                            width: 78,
                            height: 78,
                            decoration: BoxDecoration(
                              color: _ErpColors.gold.withAlpha(32),
                              borderRadius: BorderRadius.circular(18),
                            ),
                            child: const Icon(
                              Icons.point_of_sale_rounded,
                              size: 44,
                              color: _ErpColors.gold,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'تفعيل أونكس نبراس ERP',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'أرسل بصمة جهازك للموزع أو الوكيل المعتمد لاستلام سريال التفعيل',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: _ErpColors.textMuted, fontSize: 13),
                    ),
                    if (widget.lockMessage != null &&
                        widget.lockMessage!.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: _ErpColors.danger.withAlpha(30),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: _ErpColors.danger),
                        ),
                        child: Text(
                          widget.lockMessage!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: _ErpColors.danger),
                        ),
                      ),
                    ],
                    const SizedBox(height: 18),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: _ErpColors.surfaceLight,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: _ErpColors.gold.withAlpha(110)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'بصمة هذا الجهاز (${widget.platform.toUpperCase()})',
                            style: const TextStyle(
                              fontSize: 12,
                              color: _ErpColors.textMuted,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              Expanded(
                                child: Directionality(
                                  textDirection: TextDirection.ltr,
                                  child: SelectableText(
                                    widget.hwid,
                                    style: const TextStyle(
                                      fontSize: 18,
                                      fontWeight: FontWeight.bold,
                                      letterSpacing: 1.1,
                                      color: _ErpColors.gold,
                                    ),
                                  ),
                                ),
                              ),
                              IconButton.filledTonal(
                                tooltip: 'نسخ بصمة الجهاز',
                                onPressed: () => _copyWithSnack(
                                  context,
                                  widget.hwid,
                                  'تم نسخ بصمة الجهاز: ${widget.hwid}',
                                ),
                                icon: const Icon(Icons.copy_rounded),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    Directionality(
                      textDirection: TextDirection.ltr,
                      child: TextField(
                        controller: _serialCtrl,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          letterSpacing: 1.1,
                          fontWeight: FontWeight.bold,
                        ),
                        decoration: InputDecoration(
                          labelText: 'سريال التفعيل (ONX-XXXX-XXXX-XXXX-XXXX)',
                          prefixIcon: const Icon(Icons.vpn_key_rounded),
                          suffixIcon: IconButton(
                            tooltip: 'لصق السريال',
                            onPressed: _pasteSerial,
                            icon: const Icon(Icons.content_paste_rounded),
                          ),
                        ),
                      ),
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        _error!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: _ErpColors.danger),
                      ),
                    ],
                    const SizedBox(height: 18),
                    SizedBox(
                      height: 50,
                      child: FilledButton.icon(
                        onPressed: _verifying ? null : _verifyAndActivate,
                        icon: _verifying
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.verified_rounded),
                        label: const Text(
                          'تفعيل النسخة والتحقق أونلاين',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// =============================================================================
// 2) بوابة الموظفين المحلية (إنشاء مدير أول مرة أو تسجيل الدخول أوفلاين)
// =============================================================================

class ErpStaffGate extends StatefulWidget {
  final Map<String, dynamic> activation;
  final String companyName;
  final bool supabaseConfigured;
  final ValueChanged> onActivationUpdated;
  final Future<void> Function(String? reason) onActivationLocked;

  const ErpStaffGate({
    super.key,
    required this.activation,
    required this.companyName,
    required this.supabaseConfigured,
    required this.onActivationUpdated,
    required this.onActivationLocked,
  });

  @override
  State<ErpStaffGate> createState() => _ErpStaffGateState();
}

class _ErpStaffGateState extends State<ErpStaffGate> {
  final _localDb = LocalDatabase.instance;

  bool _loading = true;
  bool _needsSetup = false;
  Map<String, dynamic>? _loggedStaff;

  final _userCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _confirmCtrl = TextEditingController();
  bool _submitting = false;
  bool _obscure = true;
  String? _error;

  String get _activationId => widget.activation['id']?.toString() ?? '';
  String get _tenantId => widget.activation['tenant_id']?.toString() ?? '';

  @override
  void initState() {
    super.initState();
    _checkStaff();
  }

  @override
  void dispose() {
    _userCtrl.dispose();
    _passCtrl.dispose();
    _confirmCtrl.dispose();
    super.dispose();
  }

  Future<void> _checkStaff() async {
    final staff = await _localDb.getStaffList(_activationId);
    if (!mounted) return;
    setState(() {
      _needsSetup = staff.isEmpty;
      _loading = false;
    });
  }

  Future<void> _submitSetup() async {
    final username = _userCtrl.text.trim();
    final pass = _passCtrl.text;
    final confirm = _confirmCtrl.text;

    if (username.length < 2) {
      setState(() => _error = 'أدخل اسم مستخدم لا يقل عن حرفين.');
      return;
    }
    if (pass.length < 4) {
      setState(() => _error = 'كلمة المرور يجب أن تكون 4 خانات فأكثر.');
      return;
    }
    if (pass != confirm) {
      setState(() => _error = 'كلمتا المرور غير متطابقتين.');
      return;
    }

    setState(() {
      _submitting = true;
      _error = null;
    });

    try {
      String? mainBranchId;
      if (_tenantId.isNotEmpty) {
        final branches = await _localDb.getBranches(_tenantId);
        if (branches.isEmpty) {
          final created = await _localDb.upsertBranchOffline(
            tenantId: _tenantId,
            nameAr: 'الفرع الرئيسي',
            code: 'MAIN',
            isMain: true,
            enqueueForSync: true,
          );
          mainBranchId = created['id']?.toString();
        } else {
          mainBranchId = branches.first['id']?.toString();
        }
      }

      final staff = await _localDb.upsertStaffOffline(
        tenantActivationId: _activationId,
        username: username,
        passwordHash: _LocalPasswordHasher.hash(pass),
        role: 'manager',
        canDeleteInvoice: true,
        canEditPrice: true,
        canViewReports: true,
        branchId: mainBranchId,
        tenantIdForSync: _tenantId.isNotEmpty ? _tenantId : null,
        enqueueForSync: true,
      );

      if (!mounted) return;
      setState(() {
        _loggedStaff = staff;
        _needsSetup = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = 'تعذّر إنشاء حساب المدير: $e');
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _submitLogin() async {
    final username = _userCtrl.text.trim();
    final pass = _passCtrl.text;

    if (username.isEmpty || pass.isEmpty) {
      setState(() => _error = 'أدخل اسم المستخدم وكلمة المرور.');
      return;
    }

    setState(() {
      _submitting = true;
      _error = null;
    });

    try {
      final row = await _localDb.findStaffByUsername(_activationId, username);
      if (row == null) {
        setState(() => _error = 'اسم المستخدم غير موجود.');
        return;
      }
      final hash = row['password_hash']?.toString() ?? '';
      if (!_LocalPasswordHasher.verify(pass, hash)) {
        setState(() => _error = 'كلمة المرور غير صحيحة.');
        return;
      }

      if (!mounted) return;
      setState(() => _loggedStaff = row);
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    final staff = _loggedStaff;
    if (staff != null) {
      return ErpMainShell(
        activation: widget.activation,
        companyName: widget.companyName,
        currentStaff: staff,
        supabaseConfigured: widget.supabaseConfigured,
        onActivationUpdated: widget.onActivationUpdated,
        onActivationLocked: widget.onActivationLocked,
        onLogout: () {
          _passCtrl.clear();
          _confirmCtrl.clear();
          setState(() => _loggedStaff = null);
        },
      );
    }

    final sector = OnyxSectorsConfig.resolveById(
      widget.activation['sector_id']?.toString(),
    );

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: _ErpColors.surface,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: _ErpColors.border),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    CircleAvatar(
                      radius: 34,
                      backgroundColor: sector.accentColor.withAlpha(38),
                      child: Icon(
                        sector.icon,
                        size: 34,
                        color: sector.accentColor,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      widget.companyName,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _needsSetup
                          ? 'إعداد حساب المدير الأول (${sector.name(isArabic: true)})'
                          : 'تسجيل دخول الموظف (${sector.name(isArabic: true)})',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: _ErpColors.textMuted,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 20),
                    TextField(
                      controller: _userCtrl,
                      decoration: const InputDecoration(
                        labelText: 'اسم المستخدم',
                        prefixIcon: Icon(Icons.person_rounded),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _passCtrl,
                      obscureText: _obscure,
                      decoration: InputDecoration(
                        labelText: 'كلمة المرور',
                        prefixIcon: const Icon(Icons.lock_rounded),
                        suffixIcon: IconButton(
                          onPressed: () => setState(() => _obscure = !_obscure),
                          icon: Icon(
                            _obscure
                                ? Icons.visibility_rounded
                                : Icons.visibility_off_rounded,
                          ),
                        ),
                      ),
                    ),
                    if (_needsSetup) ...[
                      const SizedBox(height: 12),
                      TextField(
                        controller: _confirmCtrl,
                        obscureText: _obscure,
                        decoration: const InputDecoration(
                          labelText: 'تأكيد كلمة المرور',
                          prefixIcon: Icon(Icons.lock_outline_rounded),
                        ),
                      ),
                    ],
                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        _error!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: _ErpColors.danger),
                      ),
                    ],
                    const SizedBox(height: 18),
                    SizedBox(
                      height: 48,
                      child: FilledButton(
                        onPressed: _submitting
                            ? null
                            : (_needsSetup ? _submitSetup : _submitLogin),
                        child: _submitting
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : Text(
                                _needsSetup ? 'حفظ المدير والدخول' : 'دخول',
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// =============================================================================
// 3) الواجهة الرئيسية للنظام (Windows Rail / Android Bottom Navigation)
// =============================================================================

class ErpMainShell extends StatefulWidget {
  final Map<String, dynamic> activation;
  final String companyName;
  final Map<String, dynamic> currentStaff;
  final bool supabaseConfigured;
  final ValueChanged> onActivationUpdated;
  final Future<void> Function(String? reason) onActivationLocked;
  final VoidCallback onLogout;

  const ErpMainShell({
    super.key,
    required this.activation,
    required this.companyName,
    required this.currentStaff,
    required this.supabaseConfigured,
    required this.onActivationUpdated,
    required this.onActivationLocked,
    required this.onLogout,
  });

  @override
  State<ErpMainShell> createState() => _ErpMainShellState();
}

class _ErpMainShellState extends State<ErpMainShell> {
  final _localDb = LocalDatabase.instance;
  late final SyncEngine _syncEngine;

  int _selectedIndex = 0;
  int _refreshTick = 0;
  int _pendingSyncCount = 0;
  List<String> _lastSyncErrors = const [];

  String get _tenantId => widget.activation['tenant_id']?.toString() ?? '';
  String get _activationId => widget.activation['id']?.toString() ?? '';
  String get _staffRole =>
      (widget.currentStaff['role']?.toString() ?? 'cashier').toLowerCase();
  bool get _isManager => _staffRole == 'manager';
  bool get _canEditPrice =>
      _isManager || _toBool(widget.currentStaff['can_edit_price']);
  bool get _canViewReports =>
      _isManager || _toBool(widget.currentStaff['can_view_reports']);

  @override
  void initState() {
    super.initState();
    _syncEngine = SyncEngine(
      localDb: _localDb,
      onActivationRevoked: (reason) {
        unawaited(_handleRemoteRevocation(reason));
      },
    );
    _refreshPendingCount();
    if (_syncEngine.isCloudConfigured && _tenantId.isNotEmpty) {
      _syncEngine.startAutoSync(
        interval: const Duration(minutes: 3),
        tenantId: _tenantId,
        tenantActivationId: _activationId,
      );
    }
  }

  @override
  void dispose() {
    _syncEngine.dispose();
    super.dispose();
  }

  Future<void> _handleRemoteRevocation(String reason) async {
    try {
      final client = _tryGetSupabase();
      if (client != null) {
        await client.auth.signOut(scope: SignOutScope.local);
      }
    } catch (_) {}

    if (!mounted) return;
    await widget.onActivationLocked(_reasonToArabic(reason));
  }

  Future<void> _refreshPendingCount() async {
    final c = await _syncEngine.getPendingCount();
    if (!mounted) return;
    setState(() => _pendingSyncCount = c);
  }

  void _bumpDataChanged() {
    if (!mounted) return;
    setState(() => _refreshTick++);
    unawaited(_refreshPendingCount());
  }

  Future<void> _runManualSync() async {
    if (!_syncEngine.isCloudConfigured) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('الاتصال السحابي غير مهيّأ. يعمل النظام حالياً محلياً فقط.'),
        ),
      );
      return;
    }

    final result = await _syncEngine.syncAll(
      tenantId: _tenantId,
      tenantActivationId: _activationId,
    );

    if (!mounted) return;
    setState(() {
      _lastSyncErrors = result.errors;
      _refreshTick++;
    });
    await _refreshPendingCount();

    if (!mounted) return;
    if (result.alreadyRunning) return;
    final msg = result.hasErrors
        ? 'تم رفع ${result.pushed} وسحب ${result.pulled} مع ${result.errors.length} تنبيهات.'
        : 'اكتملت المزامنة: رفع ${result.pushed} / سحب ${result.pulled}';
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _reverifyOnline() async {
    final client = _tryGetSupabase();
    if (client == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('إعدادات Supabase غير متاحة.')),
      );
      return;
    }

    try {
      final res = await client.functions.invoke(
        'license_generator',
        body: {
          'action': 'verify',
          'device_hwid': widget.activation['device_hwid'],
          'license_serial': widget.activation['license_serial'],
          'platform': widget.activation['platform'],
        },
      );
      final body = res.data;
      if (body is Map && body['valid'] == true && body['activation'] is Map) {
        final act = Map<String, dynamic>.from(body['activation'] as Map);
        await _localDb.saveActivationRecord(act);
        widget.onActivationUpdated(act);
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('الترخيص صالح ومؤكّد من الخادم')),
        );
      }
    } on FunctionException catch (e) {
      if (e.status == 403 || e.status == 404) {
        String reason = e.status == 404 ? 'not_found' : 'suspended';
        if (e.details is Map && (e.details as Map)['reason'] != null) {
          reason = (e.details as Map)['reason'].toString();
        }
        await _handleRemoteRevocation(reason);
        return;
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذّر التحقق: ${e.reasonPhrase ?? e.status}')),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('لا يوجد اتصال بالإنترنت حالياً.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final sector = OnyxSectorsConfig.resolveById(
      widget.activation['sector_id']?.toString(),
    );
    final isWide = MediaQuery.of(context).size.width >= 820;

    final pages = <Widget>[
      _ErpDashboardTab(
        key: ValueKey('dash_$_refreshTick'),
        tenantId: _tenantId,
        companyName: widget.companyName,
        sector: sector,
        canViewReports: _canViewReports,
        syncEngine: _syncEngine,
        pendingSyncCount: _pendingSyncCount,
        onRunSync: _runManualSync,
        onNavigate: (i) => setState(() => _selectedIndex = i),
      ),
      _ErpPosTab(
        tenantId: _tenantId,
        canEditPrice: _canEditPrice,
        refreshTick: _refreshTick,
        onDataChanged: _bumpDataChanged,
      ),
      _ErpItemsTab(
        tenantId: _tenantId,
        refreshTick: _refreshTick,
        onDataChanged: _bumpDataChanged,
      ),
      _ErpPartnersTab(
        tenantId: _tenantId,
        refreshTick: _refreshTick,
        onDataChanged: _bumpDataChanged,
      ),
      _ErpSettingsTab(
        activation: widget.activation,
        tenantId: _tenantId,
        activationId: _activationId,
        isManager: _isManager,
        syncEngine: _syncEngine,
        pendingSyncCount: _pendingSyncCount,
        lastSyncErrors: _lastSyncErrors,
        onRunSync: _runManualSync,
        onReverifyOnline: _reverifyOnline,
        onDataChanged: _bumpDataChanged,
      ),
    ];

    final appBar = AppBar(
      title: Row(
        children: [
          Icon(sector.icon, color: sector.accentColor, size: 22),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.companyName,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Text(
                  '${sector.name(isArabic: true)} • ${widget.currentStaff['username'] ?? ''}',
                  style: const TextStyle(
                    fontSize: 11,
                    color: _ErpColors.gold,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      actions: [
        ValueListenableBuilder<bool>(
          valueListenable: _syncEngine.isSyncing,
          builder: (_, syncing, __) => IconButton(
            tooltip: 'مزامنة الآن',
            onPressed: syncing ? null : _runManualSync,
            icon: syncing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : (_pendingSyncCount > 0
                    ? Badge(
                        label: Text('$_pendingSyncCount'),
                        backgroundColor: _ErpColors.warning,
                        child: const Icon(Icons.sync_rounded),
                      )
                    : const Icon(Icons.sync_rounded)),
          ),
        ),
        IconButton(
          tooltip: 'تبديل الموظف / قفل',
          onPressed: widget.onLogout,
          icon: const Icon(Icons.logout_rounded),
        ),
      ],
    );

    if (isWide) {
      return Scaffold(
        appBar: appBar,
        body: Row(
          children: [
            NavigationRail(
              selectedIndex: _selectedIndex,
              backgroundColor: _ErpColors.surface,
              labelType: NavigationRailLabelType.all,
              indicatorColor: _ErpColors.gold.withAlpha(45),
              onDestinationSelected: (i) => setState(() => _selectedIndex = i),
              destinations: const [
                NavigationRailDestination(
                  icon: Icon(Icons.dashboard_outlined),
                  selectedIcon: Icon(Icons.dashboard_rounded),
                  label: Text('الرئيسية'),
                ),
                NavigationRailDestination(
                  icon: Icon(Icons.point_of_sale_outlined),
                  selectedIcon: Icon(Icons.point_of_sale_rounded),
                  label: Text('البيع'),
                ),
                NavigationRailDestination(
                  icon: Icon(Icons.inventory_2_outlined),
                  selectedIcon: Icon(Icons.inventory_2_rounded),
                  label: Text('الأصناف'),
                ),
                NavigationRailDestination(
                  icon: Icon(Icons.groups_outlined),
                  selectedIcon: Icon(Icons.groups_rounded),
                  label: Text('الشركاء'),
                ),
                NavigationRailDestination(
                  icon: Icon(Icons.settings_outlined),
                  selectedIcon: Icon(Icons.settings_rounded),
                  label: Text('الإعدادات'),
                ),
              ],
            ),
            const VerticalDivider(width: 1, color: _ErpColors.border),
            Expanded(
              child: IndexedStack(index: _selectedIndex, children: pages),
            ),
          ],
        ),
      );
    }

    return Scaffold(
      appBar: appBar,
      body: IndexedStack(index: _selectedIndex, children: pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selectedIndex,
        backgroundColor: _ErpColors.surface,
        indicatorColor: _ErpColors.gold.withAlpha(45),
        onDestinationSelected: (i) => setState(() => _selectedIndex = i),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.dashboard_outlined),
            selectedIcon: Icon(Icons.dashboard_rounded),
            label: 'الرئيسية',
          ),
          NavigationDestination(
            icon: Icon(Icons.point_of_sale_outlined),
            selectedIcon: Icon(Icons.point_of_sale_rounded),
            label: 'البيع',
          ),
          NavigationDestination(
            icon: Icon(Icons.inventory_2_outlined),
            selectedIcon: Icon(Icons.inventory_2_rounded),
            label: 'الأصناف',
          ),
          NavigationDestination(
            icon: Icon(Icons.groups_outlined),
            selectedIcon: Icon(Icons.groups_rounded),
            label: 'الشركاء',
          ),
          NavigationDestination(
            icon: Icon(Icons.settings_outlined),
            selectedIcon: Icon(Icons.settings_rounded),
            label: 'الإعدادات',
          ),
        ],
      ),
    );
  }
}

// =============================================================================
// تبويب 1: الرئيسية والملخص اليومي
// =============================================================================

class _ErpDashboardTab extends StatefulWidget {
  final String tenantId;
  final String companyName;
  final dynamic sector;
  final bool canViewReports;
  final SyncEngine syncEngine;
  final int pendingSyncCount;
  final Future<void> Function() onRunSync;
  final ValueChanged<int> onNavigate;

  const _ErpDashboardTab({
    super.key,
    required this.tenantId,
    required this.companyName,
    required this.sector,
    required this.canViewReports,
    required this.syncEngine,
    required this.pendingSyncCount,
    required this.onRunSync,
    required this.onNavigate,
  });

  @override
  State<_ErpDashboardTab> createState() => _ErpDashboardTabState();
}

class _ErpDashboardTabState extends State<_ErpDashboardTab> {
  final _localDb = LocalDatabase.instance;
  late Future> _statsFuture;

  @override
  void initState() {
    super.initState();
    _statsFuture = _loadStats();
  }

  Future> _loadStats() async {
    final db = await _localDb.database;
    final itemsRows = await db.rawQuery(
      'SELECT COUNT(*) AS cnt, SUM(CASE WHEN COALESCE(current_qty,0) <= COALESCE(reorder_level,0) AND COALESCE(reorder_level,0) > 0 THEN 1 ELSE 0 END) AS low_cnt FROM items WHERE tenant_id = ?',
      [widget.tenantId],
    );
    final partnersRows = await db.rawQuery(
      'SELECT COUNT(*) AS cnt FROM partners WHERE tenant_id = ?',
      [widget.tenantId],
    );
    final recentInvoices = await db.query(
      'invoices',
      where: 'tenant_id = ?',
      whereArgs: [widget.tenantId],
      orderBy: 'invoice_date DESC',
      limit: 200,
    );

    final nowLocal = DateTime.now();
    double todaySales = 0.0;
    double todayPurchases = 0.0;
    int todayCount = 0;

    for (final inv in recentInvoices) {
      final dt = DateTime.tryParse(inv['invoice_date']?.toString() ?? '')?.toLocal();
      if (dt == null ||
          dt.year != nowLocal.year ||
          dt.month != nowLocal.month ||
          dt.day != nowLocal.day) {
        continue;
      }
      todayCount++;
      final type = (inv['invoice_type']?.toString() ?? '').toLowerCase();
      final total = _toDouble(inv['total_amount']);
      if (type == 'sale') todaySales += total;
      if (type == 'sale_return') todaySales -= total;
      if (type == 'purchase') todayPurchases += total;
      if (type == 'purchase_return') todayPurchases -= total;
    }

    return {
      'itemsCount': (itemsRows.first['cnt'] as num?)?.toInt() ?? 0,
      'lowStockCount': (itemsRows.first['low_cnt'] as num?)?.toInt() ?? 0,
      'partnersCount': (partnersRows.first['cnt'] as num?)?.toInt() ?? 0,
      'todaySales': todaySales,
      'todayPurchases': todayPurchases,
      'todayCount': todayCount,
      'recentInvoices': recentInvoices.take(6).toList(),
    };
  }

  Widget _statCard({
    required String title,
    required String value,
    required IconData icon,
    required Color color,
    VoidCallback? onTap,
  }) {
    return Material(
      color: _ErpColors.surface,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: _ErpColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    radius: 17,
                    backgroundColor: color.withAlpha(35),
                    child: Icon(icon, size: 18, color: color),
                  ),
                  const Spacer(),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                value,
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                title,
                style: const TextStyle(
                  fontSize: 12,
                  color: _ErpColors.textMuted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder>(
      future: _statsFuture,
      builder: (context, snap) {
        if (snap.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        final data = snap.data ?? const <String, dynamic>{};
        final recent = (data['recentInvoices'] as List?) ?? const [];

        return ListView(
          padding: const EdgeInsets.all(14),
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: _ErpColors.surface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: _ErpColors.gold.withAlpha(90)),
              ),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 26,
                    backgroundColor:
                        (widget.sector.accentColor as Color).withAlpha(40),
                    child: Icon(
                      widget.sector.icon as IconData,
                      color: widget.sector.accentColor as Color,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.companyName,
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 3),
                        ValueListenableBuilder<DateTime?>(
                          valueListenable: widget.syncEngine.lastSyncAt,
                          builder: (_, dt, __) => Text(
                            dt == null
                                ? 'وضع أوفلاين • عمليات معلقة: ${widget.pendingSyncCount}'
                                : 'آخر مزامنة: ${_fmtDateTime(dt.toIso8601String())} • معلق: ${widget.pendingSyncCount}',
                            style: const TextStyle(
                              fontSize: 12,
                              color: _ErpColors.textMuted,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  FilledButton.icon(
                    onPressed: widget.onRunSync,
                    icon: const Icon(Icons.sync_rounded, size: 18),
                    label: const Text('مزامنة'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            GridView.count(
              crossAxisCount: MediaQuery.of(context).size.width >= 700 ? 4 : 2,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              crossAxisSpacing: 10,
              mainAxisSpacing: 10,
              childAspectRatio: 1.35,
              children: [
                if (widget.canViewReports)
                  _statCard(
                    title: 'مبيعات اليوم',
                    value: _fmtMoney(_toDouble(data['todaySales'])),
                    icon: Icons.trending_up_rounded,
                    color: _ErpColors.teal,
                    onTap: () => widget.onNavigate(1),
                  )
                else
                  _statCard(
                    title: 'فواتير اليوم',
                    value: '${data['todayCount'] ?? 0}',
                    icon: Icons.receipt_long_rounded,
                    color: _ErpColors.teal,
                    onTap: () => widget.onNavigate(1),
                  ),
                if (widget.canViewReports)
                  _statCard(
                    title: 'مشتريات اليوم',
                    value: _fmtMoney(_toDouble(data['todayPurchases'])),
                    icon: Icons.shopping_cart_rounded,
                    color: _ErpColors.info,
                  ),
                _statCard(
                  title: 'إجمالي الأصناف',
                  value: '${data['itemsCount'] ?? 0}',
                  icon: Icons.inventory_2_rounded,
                  color: _ErpColors.gold,
                  onTap: () => widget.onNavigate(2),
                ),
                _statCard(
                  title: 'أصناف تحت حد الطلب',
                  value: '${data['lowStockCount'] ?? 0}',
                  icon: Icons.warning_amber_rounded,
                  color: _ErpColors.danger,
                  onTap: () => widget.onNavigate(2),
                ),
              ],
            ),
            const SizedBox(height: 16),
            const Text(
              'أحدث الفواتير المسجّلة',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            if (recent.isEmpty)
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: _ErpColors.surface,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: _ErpColors.border),
                ),
                child: const Text(
                  'لا توجد فواتير مسجّلة بعد. افتح تبويب «البيع» لإصدار أول فاتورة.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: _ErpColors.textMuted),
                ),
              )
            else
              ...recent.map((inv) {
                final type = (inv['invoice_type'] ?? 'sale').toString();
                final method = (inv['payment_method'] ?? 'cash').toString();
                return Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: _ErpColors.surface,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: _ErpColors.border),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.receipt_long_rounded,
                        color: _ErpColors.gold,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _invoiceTypeLabel(type),
                              style:
                                  const TextStyle(fontWeight: FontWeight.bold),
                            ),
                            Text(
                              '${_paymentMethodLabel(method)} • ${_fmtDateTime(inv['invoice_date'])}',
                              style: const TextStyle(
                                fontSize: 11,
                                color: _ErpColors.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Text(
                        _fmtMoney(_toDouble(inv['total_amount'])),
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          color: _ErpColors.teal,
                        ),
                      ),
                    ],
                  ),
                );
              }),
          ],
        );
      },
    );
  }
}

// =============================================================================
// تبويب 2: نقطة البيع والفواتير (saveInvoiceWithLines)
// =============================================================================

class _CartLine {
  final String itemId;
  final String name;
  double qty;
  double unitPrice;

  _CartLine({
    required this.itemId,
    required this.name,
    required this.qty,
    required this.unitPrice,
  });

  double get total => qty * unitPrice;
}

class _ErpPosTab extends StatefulWidget {
  final String tenantId;
  final bool canEditPrice;
  final int refreshTick;
  final VoidCallback onDataChanged;

  const _ErpPosTab({
    required this.tenantId,
    required this.canEditPrice,
    required this.refreshTick,
    required this.onDataChanged,
  });

  @override
  State<_ErpPosTab> createState() => _ErpPosTabState();
}

class _ErpPosTabState extends State<_ErpPosTab> {
  final _localDb = LocalDatabase.instance;
  final _searchCtrl = TextEditingController();

  List> _items = [];
  List> _partners = [];
  List> _branches = [];
  final List<_CartLine> _cart = [];

  String _invoiceType = 'sale';
  String _paymentMethod = 'cash';
  String? _selectedBranchId;
  String? _selectedPartnerId;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _loadLookups();
  }

  @override
  void didUpdateWidget(covariant _ErpPosTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshTick != widget.refreshTick) {
      _loadLookups();
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadLookups() async {
    final db = await _localDb.database;
    final items = await db.query(
      'items',
      where: 'tenant_id = ?',
      whereArgs: [widget.tenantId],
      orderBy: 'name_ar ASC',
    );
    final partners = await db.query(
      'partners',
      where: 'tenant_id = ?',
      whereArgs: [widget.tenantId],
      orderBy: 'name_ar ASC',
    );
    final branches = await _localDb.getBranches(widget.tenantId);

    if (!mounted) return;
    setState(() {
      _items = items.map((e) => Map<String, dynamic>.from(e)).toList();
      _partners = partners.map((e) => Map<String, dynamic>.from(e)).toList();
      _branches = branches;

      final branchIds = _branches.map((b) => b['id']?.toString()).toSet();
      if (_selectedBranchId == null || !branchIds.contains(_selectedBranchId)) {
        _selectedBranchId =
            _branches.isNotEmpty ? _branches.first['id']?.toString() : null;
      }

      final partnerIds = _partners.map((p) => p['id']?.toString()).toSet();
      if (_selectedPartnerId != null &&
          !partnerIds.contains(_selectedPartnerId)) {
        _selectedPartnerId = null;
      }
    });
  }

  double get _cartTotal => _cart.fold(0.0, (sum, l) => sum + l.total);

  void _addToCart(Map<String, dynamic> item) {
    final id = item['id']?.toString() ?? '';
    if (id.isEmpty) return;
    final isPurchase =
        _invoiceType == 'purchase' || _invoiceType == 'purchase_return';
    final defaultPrice = _toDouble(
      isPurchase ? item['cost_price'] : item['sale_price'],
    );

    setState(() {
      final idx = _cart.indexWhere((c) => c.itemId == id);
      if (idx >= 0) {
        _cart[idx].qty += 1;
      } else {
        _cart.add(
          _CartLine(
            itemId: id,
            name: (item['name_ar'] ?? 'صنف').toString(),
            qty: 1,
            unitPrice: defaultPrice,
          ),
        );
      }
    });
  }

  Future<void> _editCartLine(_CartLine line) async {
    final qtyCtrl = TextEditingController(text: _fmtMoney(line.qty));
    final priceCtrl = TextEditingController(text: _fmtMoney(line.unitPrice));

    await showDialog(
      context: context,
      builder: (_) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: _ErpColors.surface,
          title: Text(line.name),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: qtyCtrl,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'الكمية'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: priceCtrl,
                enabled: widget.canEditPrice,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: widget.canEditPrice
                      ? 'سعر الوحدة'
                      : 'سعر الوحدة (مقفل بصلاحيتك)',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () {
                final q = _toDouble(qtyCtrl.text, fallback: line.qty);
                final pr = widget.canEditPrice
                    ? _toDouble(priceCtrl.text, fallback: line.unitPrice)
                    : line.unitPrice;
                setState(() {
                  if (q <= 0) {
                    _cart.remove(line);
                  } else {
                    line.qty = q;
                    line.unitPrice = pr;
                  }
                });
                Navigator.of(context).pop();
              },
              child: const Text('تطبيق'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _saveInvoice() async {
    if (_cart.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('أضف صنفاً واحداً على الأقل للسلة.')),
      );
      return;
    }
    if (_paymentMethod == 'credit' && _selectedPartnerId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('اختر العميل أو المورد للفاتورة الآجلة.')),
      );
      return;
    }

    setState(() => _saving = true);
    try {
      await _localDb.saveInvoiceWithLines(
        tenantId: widget.tenantId,
        partnerId: _selectedPartnerId,
        branchId: _selectedBranchId,
        invoiceType: _invoiceType,
        paymentMethod: _paymentMethod,
        lines: _cart
            .map(
              (l) => {
                'item_id': l.itemId,
                'qty': l.qty,
                'unit_price': l.unitPrice,
              },
            )
            .toList(),
        enqueueForSync: true,
      );

      final savedTotal = _cartTotal;
      setState(() => _cart.clear());
      widget.onDataChanged();

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'تم حفظ ${_invoiceTypeLabel(_invoiceType)} بإجمالي ${_fmtMoney(savedTotal)}',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذّر حفظ الفاتورة: $e')),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final q = _searchCtrl.text.trim().toLowerCase();
    final filteredItems = _items.where((it) {
      if (q.isEmpty) return true;
      final name = (it['name_ar'] ?? '').toString().toLowerCase();
      final bc = (it['barcode'] ?? '').toString().toLowerCase();
      return name.contains(q) || bc.contains(q);
    }).toList();

    final isWide = MediaQuery.of(context).size.width >= 900;

    final catalogPanel = Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
          child: TextField(
            controller: _searchCtrl,
            onChanged: (_) => setState(() {}),
            onSubmitted: (val) {
              final clean = val.trim().toLowerCase();
              if (clean.isEmpty) return;
              for (final it in _items) {
                if ((it['barcode'] ?? '').toString().trim().toLowerCase() ==
                    clean) {
                  _addToCart(it);
                  _searchCtrl.clear();
                  setState(() {});
                  break;
                }
              }
            },
            decoration: const InputDecoration(
              hintText: 'ابحث باسم الصنف أو امسح الباركود...',
              prefixIcon: Icon(Icons.qr_code_scanner_rounded),
            ),
          ),
        ),
        Expanded(
          child: filteredItems.isEmpty
              ? const Center(
                  child: Text(
                    'لا توجد أصناف مطابقة. أضف أصنافاً من تبويب «الأصناف».',
                    style: TextStyle(color: _ErpColors.textMuted),
                  ),
                )
              : GridView.builder(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: isWide ? 3 : 2,
                    crossAxisSpacing: 8,
                    mainAxisSpacing: 8,
                    childAspectRatio: 1.45,
                  ),
                  itemCount: filteredItems.length,
                  itemBuilder: (_, idx) {
                    final it = filteredItems[idx];
                    final isPurchase = _invoiceType == 'purchase' ||
                        _invoiceType == 'purchase_return';
                    final price = _toDouble(
                      isPurchase ? it['cost_price'] : it['sale_price'],
                    );
                    final qty = _toDouble(it['current_qty']);

                    return Material(
                      color: _ErpColors.surface,
                      borderRadius: BorderRadius.circular(12),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () => _addToCart(it),
                        child: Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: _ErpColors.border),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                (it['name_ar'] ?? '').toString(),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13,
                                ),
                              ),
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    _fmtMoney(price),
                                    style: const TextStyle(
                                      color: _ErpColors.gold,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  Text(
                                    'مخزون: ${_fmtMoney(qty)}',
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: qty <= 0
                                          ? _ErpColors.danger
                                          : _ErpColors.textMuted,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );

    final cartPanel = Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _ErpColors.surface,
        border: Border(
          top: isWide ? BorderSide.none : const BorderSide(color: _ErpColors.border),
          right: isWide ? const BorderSide(color: _ErpColors.border) : BorderSide.none,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  key: ValueKey('type_$_invoiceType'),
                  initialValue: _invoiceType,
                  decoration: const InputDecoration(
                    labelText: 'النوع',
                    isDense: true,
                  ),
                  items: const [
                    DropdownMenuItem(value: 'sale', child: Text('مبيعات')),
                    DropdownMenuItem(value: 'purchase', child: Text('مشتريات')),
                    DropdownMenuItem(
                      value: 'sale_return',
                      child: Text('مرتجع بيع'),
                    ),
                    DropdownMenuItem(
                      value: 'purchase_return',
                      child: Text('مرتجع شراء'),
                    ),
                  ],
                  onChanged: (v) {
                    if (v != null) setState(() => _invoiceType = v);
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: DropdownButtonFormField<String>(
                  key: ValueKey('pay_$_paymentMethod'),
                  initialValue: _paymentMethod,
                  decoration: const InputDecoration(
                    labelText: 'الدفع',
                    isDense: true,
                  ),
                  items: const [
                    DropdownMenuItem(value: 'cash', child: Text('نقداً')),
                    DropdownMenuItem(value: 'visa', child: Text('Visa')),
                    DropdownMenuItem(
                      value: 'mastercard',
                      child: Text('Mastercard'),
                    ),
                    DropdownMenuItem(value: 'credit', child: Text('آجل')),
                  ],
                  onChanged: (v) {
                    if (v != null) setState(() => _paymentMethod = v);
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              if (_branches.isNotEmpty)
                Expanded(
                  child: DropdownButtonFormField<String?>(
                    key: ValueKey('br_$_selectedBranchId'),
                    initialValue: _selectedBranchId,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'الفرع',
                      isDense: true,
                    ),
                    items: _branches
                        .map(
                          (b) => DropdownMenuItem<String?>(
                            value: b['id']?.toString(),
                            child: Text(
                              (b['name_ar'] ?? '').toString(),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (v) => setState(() => _selectedBranchId = v),
                  ),
                ),
              if (_branches.isNotEmpty) const SizedBox(width: 8),
              Expanded(
                child: DropdownButtonFormField<String?>(
                  key: ValueKey('pt_$_selectedPartnerId'),
                  initialValue: _selectedPartnerId,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'العميل / المورد',
                    isDense: true,
                  ),
                  items: [
                    const DropdownMenuItem<String?>(
                      value: null,
                      child: Text('عميل نقدي عام'),
                    ),
                    ..._partners.map(
                      (pt) => DropdownMenuItem<String?>(
                        value: pt['id']?.toString(),
                        child: Text(
                          (pt['name_ar'] ?? '').toString(),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ],
                  onChanged: (v) => setState(() => _selectedPartnerId = v),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Expanded(
            child: _cart.isEmpty
                ? const Center(
                    child: Text(
                      'السلة فارغة — اضغط على صنف لإضافته',
                      style: TextStyle(color: _ErpColors.textMuted),
                    ),
                  )
                : ListView.separated(
                    itemCount: _cart.length,
                    separatorBuilder: (_, __) =>
                        const Divider(height: 1, color: _ErpColors.border),
                    itemBuilder: (_, idx) {
                      final line = _cart[idx];
                      return ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        onTap: () => _editCartLine(line),
                        title: Text(line.name),
                        subtitle: Text(
                          '${_fmtMoney(line.qty)} × ${_fmtMoney(line.unitPrice)}',
                          style: const TextStyle(color: _ErpColors.textMuted),
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              _fmtMoney(line.total),
                              style: const TextStyle(
                                color: _ErpColors.gold,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              onPressed: () =>
                                  setState(() => _cart.removeAt(idx)),
                              icon: const Icon(
                                Icons.delete_outline_rounded,
                                size: 18,
                                color: _ErpColors.danger,
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              const Text(
                'الإجمالي:',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
              const SizedBox(width: 8),
              Text(
                _fmtMoney(_cartTotal),
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                  color: _ErpColors.teal,
                ),
              ),
              const Spacer(),
              if (_cart.isNotEmpty)
                TextButton(
                  onPressed: () => setState(() => _cart.clear()),
                  child: const Text('تفريغ'),
                ),
            ],
          ),
          const SizedBox(height: 6),
          SizedBox(
            height: 46,
            child: FilledButton.icon(
              onPressed: _saving ? null : _saveInvoice,
              icon: _saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.save_rounded),
              label: const Text(
                'حفظ الفاتورة',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ),
        ],
      ),
    );

    if (isWide) {
      return Row(
        children: [
          Expanded(flex: 3, child: catalogPanel),
          SizedBox(width: 390, child: cartPanel),
        ],
      );
    }

    return Column(
      children: [
        Expanded(flex: 5, child: catalogPanel),
        Expanded(flex: 6, child: cartPanel),
      ],
    );
  }
}

// =============================================================================
// تبويب 3: الأصناف والمخزون (items)
// =============================================================================

class _ErpItemsTab extends StatefulWidget {
  final String tenantId;
  final int refreshTick;
  final VoidCallback onDataChanged;

  const _ErpItemsTab({
    required this.tenantId,
    required this.refreshTick,
    required this.onDataChanged,
  });

  @override
  State<_ErpItemsTab> createState() => _ErpItemsTabState();
}

class _ErpItemsTabState extends State<_ErpItemsTab> {
  final _localDb = LocalDatabase.instance;
  final _searchCtrl = TextEditingController();
  List> _items = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant _ErpItemsTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshTick != widget.refreshTick) {
      _load();
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final db = await _localDb.database;
    final rows = await db.query(
      'items',
      where: 'tenant_id = ?',
      whereArgs: [widget.tenantId],
      orderBy: 'name_ar ASC',
    );
    if (!mounted) return;
    setState(() {
      _items = rows.map((e) => Map<String, dynamic>.from(e)).toList();
    });
  }

  Future<void> _openItemDialog({Map<String, dynamic>? existing}) async {
    final nameCtrl = TextEditingController(
      text: (existing?['name_ar'] ?? '').toString(),
    );
    final barcodeCtrl = TextEditingController(
      text: (existing?['barcode'] ?? '').toString(),
    );
    final costCtrl = TextEditingController(
      text: existing != null ? _fmtMoney(_toDouble(existing['cost_price'])) : '0',
    );
    final saleCtrl = TextEditingController(
      text: existing != null ? _fmtMoney(_toDouble(existing['sale_price'])) : '0',
    );
    final qtyCtrl = TextEditingController(
      text: existing != null ? _fmtMoney(_toDouble(existing['current_qty'])) : '0',
    );
    final reorderCtrl = TextEditingController(
      text:
          existing != null ? _fmtMoney(_toDouble(existing['reorder_level'])) : '0',
    );

    await showDialog(
      context: context,
      builder: (_) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: _ErpColors.surface,
          title: Text(existing == null ? 'إضافة صنف جديد' : 'تعديل الصنف'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(labelText: 'اسم الصنف *'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: barcodeCtrl,
                  decoration: const InputDecoration(labelText: 'الباركود'),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: costCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration:
                            const InputDecoration(labelText: 'سعر التكلفة'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: saleCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration:
                            const InputDecoration(labelText: 'سعر البيع'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: qtyCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration:
                            const InputDecoration(labelText: 'الكمية الحالية'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: reorderCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration:
                            const InputDecoration(labelText: 'حد إعادة الطلب'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () async {
                final name = nameCtrl.text.trim();
                if (name.isEmpty) return;

                final db = await _localDb.database;
                final id = existing?['id']?.toString() ??
                    LocalDatabase.generateId();
                final now = DateTime.now().toUtc().toIso8601String();

                final row = <String, dynamic>{
                  'id': id,
                  'tenant_id': widget.tenantId,
                  'group_id': existing?['group_id'],
                  'sub_department': existing?['sub_department'],
                  'barcode': barcodeCtrl.text.trim().isEmpty
                      ? null
                      : barcodeCtrl.text.trim(),
                  'name_ar': name,
                  'name_en': existing?['name_en'],
                  'cost_price': _toDouble(costCtrl.text),
                  'sale_price': _toDouble(saleCtrl.text),
                  'current_qty': _toDouble(qtyCtrl.text),
                  'reorder_level': _toDouble(reorderCtrl.text),
                  'expiry_date': existing?['expiry_date'],
                  'updated_at': now,
                };

                await db.insert(
                  'items',
                  row,
                  conflictAlgorithm: ConflictAlgorithm.replace,
                );
                await _localDb.enqueueSyncItem(
                  tableName: 'items',
                  recordId: id,
                  payload: row,
                  tenantId: widget.tenantId,
                  priority: 30,
                );

                if (mounted) Navigator.of(context).pop();
                await _load();
                widget.onDataChanged();
              },
              child: const Text('حفظ'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final q = _searchCtrl.text.trim().toLowerCase();
    final filtered = _items.where((it) {
      if (q.isEmpty) return true;
      final text =
          '${it['name_ar'] ?? ''} ${it['barcode'] ?? ''}'.toLowerCase();
      return text.contains(q);
    }).toList();

    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _openItemDialog(),
        backgroundColor: _ErpColors.gold,
        foregroundColor: Colors.black,
        icon: const Icon(Icons.add_rounded),
        label: const Text('إضافة صنف'),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
            child: TextField(
              controller: _searchCtrl,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                hintText: 'ابحث باسم الصنف أو الباركود...',
                prefixIcon: Icon(Icons.search_rounded),
              ),
            ),
          ),
          Expanded(
            child: filtered.isEmpty
                ? const Center(
                    child: Text(
                      'لا توجد أصناف مسجّلة بعد',
                      style: TextStyle(color: _ErpColors.textMuted),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(12, 6, 12, 88),
                    itemCount: filtered.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (_, idx) {
                      final it = filtered[idx];
                      final qty = _toDouble(it['current_qty']);
                      final reorder = _toDouble(it['reorder_level']);
                      final isLow = reorder > 0 && qty <= reorder;

                      return Material(
                        color: _ErpColors.surface,
                        borderRadius: BorderRadius.circular(12),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () => _openItemDialog(existing: it),
                          child: Container(
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: isLow
                                    ? _ErpColors.danger.withAlpha(130)
                                    : _ErpColors.border,
                              ),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        (it['name_ar'] ?? '').toString(),
                                        style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        'باركود: ${it['barcode'] ?? '-'} • تكلفة: ${_fmtMoney(_toDouble(it['cost_price']))}',
                                        style: const TextStyle(
                                          fontSize: 12,
                                          color: _ErpColors.textMuted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    Text(
                                      _fmtMoney(_toDouble(it['sale_price'])),
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                        color: _ErpColors.gold,
                                      ),
                                    ),
                                    Text(
                                      'الكمية: ${_fmtMoney(qty)}',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: isLow
                                            ? _ErpColors.danger
                                            : _ErpColors.teal,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

// =============================================================================
// تبويب 4: العملاء والموردون (partners)
// =============================================================================

class _ErpPartnersTab extends StatefulWidget {
  final String tenantId;
  final int refreshTick;
  final VoidCallback onDataChanged;

  const _ErpPartnersTab({
    required this.tenantId,
    required this.refreshTick,
    required this.onDataChanged,
  });

  @override
  State<_ErpPartnersTab> createState() => _ErpPartnersTabState();
}

class _ErpPartnersTabState extends State<_ErpPartnersTab> {
  final _localDb = LocalDatabase.instance;
  List> _partners = [];
  String _filter = 'all';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant _ErpPartnersTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshTick != widget.refreshTick) {
      _load();
    }
  }

  Future<void> _load() async {
    final db = await _localDb.database;
    final rows = await db.query(
      'partners',
      where: 'tenant_id = ?',
      whereArgs: [widget.tenantId],
      orderBy: 'name_ar ASC',
    );
    if (!mounted) return;
    setState(() {
      _partners = rows.map((e) => Map<String, dynamic>.from(e)).toList();
    });
  }

  Future<void> _openPartnerDialog({Map<String, dynamic>? existing}) async {
    final nameCtrl = TextEditingController(
      text: (existing?['name_ar'] ?? '').toString(),
    );
    final phoneCtrl = TextEditingController(
      text: (existing?['phone'] ?? '').toString(),
    );
    final balanceCtrl = TextEditingController(
      text: existing != null ? _fmtMoney(_toDouble(existing['balance'])) : '0',
    );
    String type = (existing?['partner_type'] ?? 'customer').toString();

    await showDialog(
      context: context,
      builder: (_) => StatefulBuilder(
        builder: (ctx, setModalState) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            backgroundColor: _ErpColors.surface,
            title: Text(existing == null ? 'إضافة عميل / مورد' : 'تعديل الشريك'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(labelText: 'الاسم الكامل *'),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    key: ValueKey('ptype_$type'),
                    initialValue: type,
                    decoration: const InputDecoration(labelText: 'التصنيف'),
                    items: const [
                      DropdownMenuItem(value: 'customer', child: Text('عميل')),
                      DropdownMenuItem(value: 'supplier', child: Text('مورد')),
                      DropdownMenuItem(
                        value: 'both',
                        child: Text('عميل ومورد'),
                      ),
                    ],
                    onChanged: (v) {
                      if (v != null) setModalState(() => type = v);
                    },
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: phoneCtrl,
                    keyboardType: TextInputType.phone,
                    decoration: const InputDecoration(
                      labelText: 'رقم الهاتف (يدعم +967 أو المحلي)',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: balanceCtrl,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                      signed: true,
                    ),
                    decoration:
                        const InputDecoration(labelText: 'الرصيد الحالي'),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('إلغاء'),
              ),
              FilledButton(
                onPressed: () async {
                  final name = nameCtrl.text.trim();
                  if (name.isEmpty) return;

                  final rawPhone = phoneCtrl.text.trim();
                  String? phoneE164;
                  if (rawPhone.isNotEmpty) {
                    phoneE164 =
                        PhoneSmartParser.parse(rawPhone, defaultIso: 'YE').e164;
                  }

                  final db = await _localDb.database;
                  final id = existing?['id']?.toString() ??
                      LocalDatabase.generateId();
                  final row = <String, dynamic>{
                    'id': id,
                    'tenant_id': widget.tenantId,
                    'partner_type': type,
                    'name_ar': name,
                    'name_en': existing?['name_en'],
                    'phone': phoneE164,
                    'balance': _toDouble(balanceCtrl.text),
                  };

                  await db.insert(
                    'partners',
                    row,
                    conflictAlgorithm: ConflictAlgorithm.replace,
                  );
                  await _localDb.enqueueSyncItem(
                    tableName: 'partners',
                    recordId: id,
                    payload: row,
                    tenantId: widget.tenantId,
                    priority: 30,
                  );

                  if (ctx.mounted) Navigator.of(ctx).pop();
                  await _load();
                  widget.onDataChanged();
                },
                child: const Text('حفظ'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final rows = _partners.where((p) {
      if (_filter == 'all') return true;
      return (p['partner_type'] ?? 'customer').toString() == _filter;
    }).toList();

    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _openPartnerDialog(),
        backgroundColor: _ErpColors.gold,
        foregroundColor: Colors.black,
        icon: const Icon(Icons.person_add_rounded),
        label: const Text('إضافة شريك'),
      ),
      body: Column(
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
            child: Row(
              children: [
                ChoiceChip(
                  label: const Text('الكل'),
                  selected: _filter == 'all',
                  onSelected: (_) => setState(() => _filter = 'all'),
                ),
                const SizedBox(width: 8),
                ChoiceChip(
                  label: const Text('العملاء'),
                  selected: _filter == 'customer',
                  onSelected: (_) => setState(() => _filter = 'customer'),
                ),
                const SizedBox(width: 8),
                ChoiceChip(
                  label: const Text('الموردون'),
                  selected: _filter == 'supplier',
                  onSelected: (_) => setState(() => _filter = 'supplier'),
                ),
                const SizedBox(width: 8),
                ChoiceChip(
                  label: const Text('كلاهما'),
                  selected: _filter == 'both',
                  onSelected: (_) => setState(() => _filter = 'both'),
                ),
              ],
            ),
          ),
          Expanded(
            child: rows.isEmpty
                ? const Center(
                    child: Text(
                      'لا يوجد عملاء أو موردون مسجّلون بعد',
                      style: TextStyle(color: _ErpColors.textMuted),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(12, 6, 12, 88),
                    itemCount: rows.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (_, idx) {
                      final pt = rows[idx];
                      final type = (pt['partner_type'] ?? 'customer').toString();
                      final bal = _toDouble(pt['balance']);

                      return Material(
                        color: _ErpColors.surface,
                        borderRadius: BorderRadius.circular(12),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () => _openPartnerDialog(existing: pt),
                          child: Container(
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: _ErpColors.border),
                            ),
                            child: Row(
                              children: [
                                CircleAvatar(
                                  backgroundColor:
                                      _ErpColors.teal.withAlpha(35),
                                  child: Icon(
                                    type == 'supplier'
                                        ? Icons.local_shipping_rounded
                                        : Icons.person_rounded,
                                    color: _ErpColors.teal,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        (pt['name_ar'] ?? '').toString(),
                                        style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                      Text(
                                        '${_partnerTypeLabel(type)} • ${pt['phone'] ?? '-'}',
                                        style: const TextStyle(
                                          fontSize: 12,
                                          color: _ErpColors.textMuted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Text(
                                  _fmtMoney(bal),
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    color: bal > 0
                                        ? _ErpColors.gold
                                        : _ErpColors.textPrimary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

// =============================================================================
// تبويب 5: الإعدادات، الفروع، الموظفون، الترخيص، والمزامنة
// =============================================================================

class _ErpSettingsTab extends StatefulWidget {
  final Map<String, dynamic> activation;
  final String tenantId;
  final String activationId;
  final bool isManager;
  final SyncEngine syncEngine;
  final int pendingSyncCount;
  final List<String> lastSyncErrors;
  final Future<void> Function() onRunSync;
  final Future<void> Function() onReverifyOnline;
  final VoidCallback onDataChanged;

  const _ErpSettingsTab({
    required this.activation,
    required this.tenantId,
    required this.activationId,
    required this.isManager,
    required this.syncEngine,
    required this.pendingSyncCount,
    required this.lastSyncErrors,
    required this.onRunSync,
    required this.onReverifyOnline,
    required this.onDataChanged,
  });

  @override
  State<_ErpSettingsTab> createState() => _ErpSettingsTabState();
}

class _ErpSettingsTabState extends State<_ErpSettingsTab> {
  final _localDb = LocalDatabase.instance;

  List> _branches = [];
  List> _staff = [];

  @override
  void initState() {
    super.initState();
    _loadAdminLists();
  }

  Future<void> _loadAdminLists() async {
    final branches = widget.tenantId.isNotEmpty
        ? await _localDb.getBranches(widget.tenantId)
        : >[];
    final staff = widget.activationId.isNotEmpty
        ? await _localDb.getStaffList(widget.activationId)
        : >[];
    if (!mounted) return;
    setState(() {
      _branches = branches;
      _staff = staff;
    });
  }

  Future<void> _addBranchDialog() async {
    final nameCtrl = TextEditingController();
    final codeCtrl = TextEditingController();
    final phoneCtrl = TextEditingController();

    await showDialog(
      context: context,
      builder: (_) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: _ErpColors.surface,
          title: const Text('إضافة فرع جديد'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameCtrl,
                decoration: const InputDecoration(labelText: 'اسم الفرع *'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: codeCtrl,
                decoration: const InputDecoration(labelText: 'كود الفرع'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: phoneCtrl,
                decoration: const InputDecoration(labelText: 'هاتف الفرع'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () async {
                final name = nameCtrl.text.trim();
                if (name.isEmpty || widget.tenantId.isEmpty) return;
                await _localDb.upsertBranchOffline(
                  tenantId: widget.tenantId,
                  nameAr: name,
                  code: codeCtrl.text.trim().isEmpty ? null : codeCtrl.text.trim(),
                  phone:
                      phoneCtrl.text.trim().isEmpty ? null : phoneCtrl.text.trim(),
                  isMain: _branches.isEmpty,
                  enqueueForSync: true,
                );
                if (mounted) Navigator.of(context).pop();
                await _loadAdminLists();
                widget.onDataChanged();
              },
              child: const Text('حفظ'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _addStaffDialog() async {
    final userCtrl = TextEditingController();
    final passCtrl = TextEditingController();
    String role = 'cashier';
    bool canDelete = false;
    bool canEditPrice = false;
    bool canViewReports = false;

    await showDialog(
      context: context,
      builder: (_) => StatefulBuilder(
        builder: (ctx, setModal) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            backgroundColor: _ErpColors.surface,
            title: const Text('إضافة موظف جديد'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: userCtrl,
                    decoration:
                        const InputDecoration(labelText: 'اسم المستخدم *'),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: passCtrl,
                    obscureText: true,
                    decoration:
                        const InputDecoration(labelText: 'كلمة المرور *'),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    key: ValueKey('srole_$role'),
                    initialValue: role,
                    decoration: const InputDecoration(labelText: 'الدور'),
                    items: const [
                      DropdownMenuItem(value: 'cashier', child: Text('كاشير')),
                      DropdownMenuItem(
                        value: 'accountant',
                        child: Text('محاسب'),
                      ),
                      DropdownMenuItem(value: 'manager', child: Text('مدير')),
                      DropdownMenuItem(value: 'viewer', child: Text('مشاهد')),
                    ],
                    onChanged: (v) {
                      if (v != null) setModal(() => role = v);
                    },
                  ),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('تعديل الأسعار في البيع'),
                    value: canEditPrice,
                    onChanged: (v) => setModal(() => canEditPrice = v ?? false),
                  ),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('عرض تقارير المبيعات'),
                    value: canViewReports,
                    onChanged: (v) =>
                        setModal(() => canViewReports = v ?? false),
                  ),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('حذف الفواتير'),
                    value: canDelete,
                    onChanged: (v) => setModal(() => canDelete = v ?? false),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('إلغاء'),
              ),
              FilledButton(
                onPressed: () async {
                  final u = userCtrl.text.trim();
                  final pw = passCtrl.text;
                  if (u.length < 2 || pw.length < 4) return;
                  await _localDb.upsertStaffOffline(
                    tenantActivationId: widget.activationId,
                    username: u,
                    passwordHash: _LocalPasswordHasher.hash(pw),
                    role: role,
                    canDeleteInvoice: canDelete,
                    canEditPrice: canEditPrice,
                    canViewReports: canViewReports,
                    branchId: _branches.isNotEmpty
                        ? _branches.first['id']?.toString()
                        : null,
                    tenantIdForSync:
                        widget.tenantId.isNotEmpty ? widget.tenantId : null,
                    enqueueForSync: true,
                  );
                  if (ctx.mounted) Navigator.of(ctx).pop();
                  await _loadAdminLists();
                  widget.onDataChanged();
                },
                child: const Text('حفظ'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _kv(String label, dynamic value, {bool copyable = false}) {
    final text = (value ?? '').toString().trim();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          SizedBox(
            width: 112,
            child: Text(
              label,
              style: const TextStyle(
                color: _ErpColors.textMuted,
                fontSize: 12,
              ),
            ),
          ),
          Expanded(child: Text(text.isEmpty ? '-' : text)),
          if (copyable && text.isNotEmpty)
            IconButton(
              visualDensity: VisualDensity.compact,
              onPressed: () => _copyWithSnack(context, text, 'تم النسخ'),
              icon: const Icon(Icons.copy_rounded, size: 16),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.activation;
    final verified = _toBool(a['is_verified_by_owner']);

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: _ErpColors.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: _ErpColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'بيانات الترخيص والجهاز',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: _ErpColors.gold,
                ),
              ),
              const SizedBox(height: 8),
              _kv('بصمة HWID', a['device_hwid'], copyable: true),
              _kv('السريال', a['license_serial'], copyable: true),
              _kv('المنصة', a['platform']),
              _kv('التوثيق', verified ? 'موثّق من الإدارة' : 'قيد المراجعة'),
              _kv(
                'الانتهاء',
                a['expires_at'] == null
                    ? 'دائم'
                    : _fmtDateTime(a['expires_at']),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: widget.onReverifyOnline,
                icon: const Icon(Icons.verified_user_rounded, size: 18),
                label: const Text('إعادة التحقق من الترخيص أونلاين'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: _ErpColors.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: _ErpColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'المزامنة السحابية (Supabase)',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: _ErpColors.teal,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'العمليات المعلّقة في الطابور المحلي: ${widget.pendingSyncCount}',
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: widget.onRunSync,
                icon: const Icon(Icons.sync_rounded),
                label: const Text('مزامنة الآن'),
              ),
              if (widget.lastSyncErrors.isNotEmpty) ...[
                const SizedBox(height: 10),
                const Text(
                  'ملاحظات آخر مزامنة:',
                  style: TextStyle(color: _ErpColors.warning, fontSize: 12),
                ),
                ...widget.lastSyncErrors.take(4).map(
                      (e) => Text(
                        '• $e',
                        style: const TextStyle(
                          fontSize: 11,
                          color: _ErpColors.textMuted,
                        ),
                      ),
                    ),
              ],
            ],
          ),
        ),
        if (widget.isManager) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: _ErpColors.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: _ErpColors.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'الفروع',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: _addBranchDialog,
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: const Text('إضافة فرع'),
                    ),
                  ],
                ),
                ..._branches.map(
                  (b) => ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.store_rounded, size: 18),
                    title: Text((b['name_ar'] ?? '').toString()),
                    subtitle: Text((b['code'] ?? '-').toString()),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: _ErpColors.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: _ErpColors.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'الموظفون والصلاحيات',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: _addStaffDialog,
                      icon: const Icon(Icons.person_add_rounded, size: 18),
                      label: const Text('إضافة موظف'),
                    ),
                  ],
                ),
                ..._staff.map(
                  (s) => ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.badge_rounded, size: 18),
                    title: Text((s['username'] ?? '').toString()),
                    subtitle: Text((s['role'] ?? 'cashier').toString()),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
