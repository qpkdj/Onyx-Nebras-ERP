import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import '../../core/local_db/local_database.dart';
import '../../core/sync_engine/sync_engine.dart';
import '../permissions/staff_permissions_screen.dart';
import '../shell/shell_models.dart';

class StaffLoginScreen extends StatefulWidget {
  final Map<String, dynamic> activationRecord;
  final SyncEngine syncEngine;
  final ValueChanged<StaffSession> onAuthenticated;

  const StaffLoginScreen({
    super.key,
    required this.activationRecord,
    required this.syncEngine,
    required this.onAuthenticated,
  });

  @override
  State<StaffLoginScreen> createState() => _StaffLoginScreenState();
}

class _StaffLoginScreenState extends State<StaffLoginScreen> {
  final _localDb = LocalDatabase.instance;
  final _userController = TextEditingController();
  final _passController = TextEditingController();
  final _confirmPassController = TextEditingController();

  List> _staffList = [];
  bool _isLoading = true;
  bool _isSubmitting = false;
  bool _obscurePass = true;
  bool _isFirstTimeSetup = false;
  String? _errorText;

  String get _tenantId => widget.activationRecord['id']?.toString() ?? '';

  @override
  void initState() {
    super.initState();
    _loadAccounts();
  }

  @override
  void dispose() {
    _userController.dispose();
    _passController.dispose();
    _confirmPassController.dispose();
    super.dispose();
  }

  /// مطابق تماماً لصيغة التشفير داخل StaffPermissionsScreen
  String _hashPassword(String username, String plainPassword) {
    final payload = '$_tenantId|${username.trim().toLowerCase()}|$plainPassword';
    return sha256.convert(utf8.encode(payload)).toString();
  }

  Future<void> _loadAccounts({bool tryRemote = true}) async {
    setState(() {
      _isLoading = true;
      _errorText = null;
    });

    if (tryRemote) {
      try {
        await widget.syncEngine.pullStaffOnly();
      } catch (_) {
        // استمرار طبيعي في وضع الأوفلاين
      }
    }

    final list = await _localDb.getStaffList(_tenantId);
    if (!mounted) return;

    setState(() {
      _staffList = list;
      _isFirstTimeSetup = list.isEmpty;
      if (_isFirstTimeSetup && _userController.text.isEmpty) {
        _userController.text = 'admin';
      } else if (!_isFirstTimeSetup &&
          _userController.text.isEmpty &&
          list.isNotEmpty) {
        _userController.text = list.first['username'] as String? ?? '';
      }
      _isLoading = false;
    });
  }

  Future<void> _createFirstManager() async {
    final username = _userController.text.trim();
    final pass = _passController.text;
    final confirm = _confirmPassController.text;

    if (username.isEmpty) {
      setState(() => _errorText = 'يرجى إدخال اسم مستخدم المدير');
      return;
    }
    if (pass.length < 4) {
      setState(() => _errorText = 'كلمة المرور يجب أن تكون 4 أحرف على الأقل');
      return;
    }
    if (pass != confirm) {
      setState(() => _errorText = 'كلمة المرور غير متطابقة');
      return;
    }

    setState(() {
      _isSubmitting = true;
      _errorText = null;
    });

    try {
      final created = await _localDb.upsertStaffOffline(
        tenantActivationId: _tenantId,
        username: username,
        passwordHash: _hashPassword(username, pass),
        role: 'manager',
        canDeleteInvoice: true,
        canEditPrice: true,
        canViewReports: true,
      );

      // محاولة مزامنة فورية إن توفر اتصال دون إيقاف الدخول
      widget.syncEngine.syncNow();

      if (!mounted) return;
      widget.onAuthenticated(StaffSession.fromMap(created));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorText = 'تعذر إنشاء حساب المدير: $e';
        _isSubmitting = false;
      });
    }
  }

  Future<void> _login() async {
    final username = _userController.text.trim();
    final pass = _passController.text;

    if (username.isEmpty || pass.isEmpty) {
      setState(() => _errorText = 'أدخل اسم المستخدم وكلمة المرور');
      return;
    }

    setState(() {
      _isSubmitting = true;
      _errorText = null;
    });

    try {
      final staff = await _localDb.findStaffByUsername(_tenantId, username);
      if (staff == null) {
        setState(() {
          _errorText = 'اسم المستخدم غير موجود';
          _isSubmitting = false;
        });
        return;
      }

      final expectedHash = staff['password_hash'] as String? ?? '';
      final inputHash = _hashPassword(username, pass);

      if (expectedHash != inputHash) {
        setState(() {
          _errorText = 'كلمة المرور غير صحيحة';
          _isSubmitting = false;
        });
        return;
      }

      widget.onAuthenticated(StaffSession.fromMap(staff));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorText = 'خطأ أثناء تسجيل الدخول: $e';
        _isSubmitting = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final sectorName = extractSectorName(widget.activationRecord);
    final ownerName =
        widget.activationRecord['full_name_id'] as String? ?? 'Onyx Nebras ERP';

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFF101820),
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: const Color(0xFF18222C),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: Colors.amber.withValues(alpha: 0.3),
                  ),
                ),
                child: _isLoading
                    ? const Padding(
                        padding: EdgeInsets.symmetric(vertical: 40),
                        child: Center(
                          child: CircularProgressIndicator(color: Colors.amber),
                        ),
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Center(
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(14),
                              child: Image.asset(
                                'packages/onyx_core/lib/logo/onyx_2.jpeg',
                                height: 86,
                                fit: BoxFit.contain,
                                errorBuilder: (_, __, ___) => const Icon(
                                  Icons.business_rounded,
                                  size: 64,
                                  color: Colors.amber,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            ownerName,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            sectorName,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: Colors.amberAccent,
                              fontSize: 12.5,
                            ),
                          ),
                          const SizedBox(height: 18),
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: _isFirstTimeSetup
                                  ? Colors.amber.withValues(alpha: 0.14)
                                  : Colors.teal.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              _isFirstTimeSetup
                                  ? 'التشغيل الأول: أنشئ حساب المدير الرئيسي وكلمة المرور'
                                  : 'تسجيل دخول الموظف (يعمل أوفلاين وأونلاين)',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: _isFirstTimeSetup
                                    ? Colors.amberAccent
                                    : Colors.tealAccent,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(height: 16),

                          // اختيار سريع للمستخدمين في الوضع الاعتيادي
                          if (!_isFirstTimeSetup && _staffList.isNotEmpty) ...[
                            DropdownButtonFormField<String>(
                              value: _staffList.any((s) =>
                                      s['username'] ==
                                      _userController.text.trim())
                                  ? _userController.text.trim()
                                  : null,
                              dropdownColor: const Color(0xFF18222C),
                              style: const TextStyle(color: Colors.white),
                              decoration: InputDecoration(
                                labelText: 'اختر حساباً',
                                labelStyle:
                                    const TextStyle(color: Colors.white70),
                                prefixIcon: const Icon(
                                  Icons.group_rounded,
                                  color: Colors.cyanAccent,
                                ),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              items: _staffList.map((s) {
                                final uname = s['username'] as String? ?? '';
                                final isMgr = s['role'] == 'manager';
                                return DropdownMenuItem(
                                  value: uname,
                                  child: Text(
                                    '$uname (${isMgr ? "مدير" : "كاشير"})',
                                  ),
                                );
                              }).toList(),
                              onChanged: (v) {
                                if (v != null) {
                                  setState(() => _userController.text = v);
                                }
                              },
                            ),
                            const SizedBox(height: 12),
                          ],

                          TextField(
                            controller: _userController,
                            style: const TextStyle(color: Colors.white),
                            decoration: InputDecoration(
                              labelText: 'اسم المستخدم',
                              labelStyle:
                                  const TextStyle(color: Colors.white70),
                              prefixIcon: const Icon(
                                Icons.person_rounded,
                                color: Colors.amber,
                              ),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),

                          TextField(
                            controller: _passController,
                            obscureText: _obscurePass,
                            style: const TextStyle(color: Colors.white),
                            onSubmitted: (_) => _isFirstTimeSetup
                                ? _createFirstManager()
                                : _login(),
                            decoration: InputDecoration(
                              labelText: 'كلمة المرور',
                              labelStyle:
                                  const TextStyle(color: Colors.white70),
                              prefixIcon: const Icon(
                                Icons.lock_rounded,
                                color: Colors.amber,
                              ),
                              suffixIcon: IconButton(
                                icon: Icon(
                                  _obscurePass
                                      ? Icons.visibility_rounded
                                      : Icons.visibility_off_rounded,
                                  color: Colors.white54,
                                ),
                                onPressed: () => setState(
                                  () => _obscurePass = !_obscurePass,
                                ),
                              ),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                          ),

                          if (_isFirstTimeSetup) ...[
                            const SizedBox(height: 12),
                            TextField(
                              controller: _confirmPassController,
                              obscureText: _obscurePass,
                              style: const TextStyle(color: Colors.white),
                              onSubmitted: (_) => _createFirstManager(),
                              decoration: InputDecoration(
                                labelText: 'تأكيد كلمة المرور',
                                labelStyle:
                                    const TextStyle(color: Colors.white70),
                                prefixIcon: const Icon(
                                  Icons.lock_outline_rounded,
                                  color: Colors.white70,
                                ),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                            ),
                          ],

                          if (_errorText != null) ...[
                            const SizedBox(height: 12),
                            Text(
                              _errorText!,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: Colors.redAccent,
                                fontSize: 13,
                              ),
                            ),
                          ],

                          const SizedBox(height: 18),
                          ElevatedButton.icon(
                            onPressed: _isSubmitting
                                ? null
                                : (_isFirstTimeSetup
                                    ? _createFirstManager
                                    : _login),
                            icon: _isSubmitting
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.black,
                                    ),
                                  )
                                : Icon(
                                    _isFirstTimeSetup
                                        ? Icons.admin_panel_settings_rounded
                                        : Icons.login_rounded,
                                  ),
                            label: Text(
                              _isFirstTimeSetup
                                  ? 'إنشاء المدير والدخول'
                                  : 'دخول للنظام',
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.amber.shade700,
                              foregroundColor: Colors.black,
                              padding: const EdgeInsets.symmetric(vertical: 14),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                          ),
                          const SizedBox(height: 10),
                          TextButton.icon(
                            onPressed: _isSubmitting
                                ? null
                                : () => _loadAccounts(tryRemote: true),
                            icon: const Icon(
                              Icons.cloud_sync_rounded,
                              size: 18,
                              color: Colors.cyanAccent,
                            ),
                            label: const Text(
                              'مزامنة حسابات الموظفين من السيرفر',
                              style: TextStyle(
                                color: Colors.cyanAccent,
                                fontSize: 12.5,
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
