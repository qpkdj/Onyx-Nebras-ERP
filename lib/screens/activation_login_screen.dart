import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../database/db_helper.dart';
import '../services/license_service.dart';
import '../theme/app_theme.dart';

Color _tint(Color color, double opacity) {
  final alpha = (opacity * 255).round().clamp(0, 255);
  return color.withAlpha(alpha);
}

class _UpperCaseFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    return newValue.copyWith(
      text: newValue.text.toUpperCase(),
      selection: newValue.selection,
    );
  }
}

class ActivationLoginScreen extends StatefulWidget {
  final ValueChanged<LocalLicenseInfo> onActivated;
  final String? initialNotice;

  const ActivationLoginScreen({
    super.key,
    required this.onActivated,
    this.initialNotice,
  });

  @override
  State<ActivationLoginScreen> createState() => _ActivationLoginScreenState();
}

class _ActivationLoginScreenState extends State<ActivationLoginScreen> {
  // 0: طلب شراء (الربط بالوكيل المعتمد)، 1: تفعيل بكود، 2: تسجيل دخول عميل مسجل
  int _mode = 0;
  bool _loadingMeta = true;
  bool _refreshingPlans = false;
  bool _busy = false;
  bool _checkingAgent = false;
  bool _obscurePassword = true;
  bool _hwidCopied = false;
  Timer? _copyResetTimer;

  String _hwid = '';
  String? _pendingRequestCode;
  String? _statusMessage;
  bool _statusIsError = false;

  // حالة التحقق من رمز الوكيل الإجباري
  String? _verifiedAgentCode;
  String? _verifiedAgentName;
  String? _agentError;

  List<LicensePlan> _plans = LicensePlan.fallbackPlans;
  String _selectedPlanCode = '1y';
  String _selectedSector = 'إلكترونيات وجوالات';

  static const List<String> _sectors = [
    'إلكترونيات وجوالات',
    'سوبرماركت ومواد غذائية',
    'أدوات منزلية وكهربائية',
    'ورش سيارات ومعدات ثقيلة',
    'ملابس وأحذية',
    'صيدلية ومستلزمات طبية',
    'مستشفى أو مركز طبي',
    'مكتبة وقرطاسية',
    'عطور ومستحضرات تجميل',
  ];

  // حقول طلب الشراء
  final _shopCtrl = TextEditingController();
  final _customerCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _agentCodeCtrl = TextEditingController();

  // حقل كود التفعيل
  final _licenseKeyCtrl = TextEditingController();

  // حقول تسجيل الدخول
  final _emailCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();

  LicensePlan get _selectedPlan {
    for (final p in _plans) {
      if (p.code == _selectedPlanCode) return p;
    }
    return _plans.first;
  }

  bool get _isAgentVerifiedNow {
    final typed = _agentCodeCtrl.text.trim().toUpperCase();
    return _verifiedAgentCode != null && _verifiedAgentCode == typed;
  }

  @override
  void initState() {
    super.initState();
    _statusMessage = widget.initialNotice;
    _statusIsError = widget.initialNotice != null;
    _initData();
  }

  @override
  void dispose() {
    _copyResetTimer?.cancel();
    _shopCtrl.dispose();
    _customerCtrl.dispose();
    _phoneCtrl.dispose();
    _agentCodeCtrl.dispose();
    _licenseKeyCtrl.dispose();
    _emailCtrl.dispose();
    _passwordCtrl.dispose();
    super.dispose();
  }

  Future<void> _initData() async {
    final hwid = await LicenseService.getDeviceHwid();
    final pending = await LicenseService.loadPendingRequestCode();
    final plans = await LicenseService.fetchPlans();

    if (!mounted) return;
    final resolvedPlans = plans.isNotEmpty ? plans : LicensePlan.fallbackPlans;
    setState(() {
      _hwid = hwid;
      _pendingRequestCode = pending;
      _plans = resolvedPlans;
      if (!_plans.any((p) => p.code == _selectedPlanCode)) {
        _selectedPlanCode =
            _plans.any((p) => p.code == '1y') ? '1y' : _plans.first.code;
      }
      _loadingMeta = false;
    });
  }

  Future<void> _refreshPlans() async {
    if (_refreshingPlans || _busy) return;
    setState(() => _refreshingPlans = true);
    final plans = await LicenseService.fetchPlans();
    if (!mounted) return;
    final resolvedPlans = plans.isNotEmpty ? plans : LicensePlan.fallbackPlans;
    setState(() {
      _plans = resolvedPlans;
      if (!_plans.any((p) => p.code == _selectedPlanCode)) {
        _selectedPlanCode =
            _plans.any((p) => p.code == '1y') ? '1y' : _plans.first.code;
      }
      _refreshingPlans = false;
    });
  }

  void _switchMode(int index) {
    if (_busy || _mode == index) return;
    setState(() {
      _mode = index;
      _statusMessage = null;
      _statusIsError = false;
    });
  }

  void _setFeedback(String msg, {bool isError = false}) {
    if (!mounted) return;
    setState(() {
      _statusMessage = msg;
      _statusIsError = isError;
    });
  }

  String _digitsOnly(String input) {
    const ar = '٠١٢٣٤٥٦٧٨٩';
    const fa = '۰۱۲۳۴۵۶۷۸۹';
    final buf = StringBuffer();
    for (final ch in input.split('')) {
      final iAr = ar.indexOf(ch);
      final iFa = fa.indexOf(ch);
      if (iAr != -1) {
        buf.write(iAr);
      } else if (iFa != -1) {
        buf.write(iFa);
      } else if (RegExp(r'[0-9]').hasMatch(ch)) {
        buf.write(ch);
      }
    }
    return buf.toString();
  }

  Future<void> _copyText(String text, String label, {bool isHwid = false}) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    if (isHwid) {
      _copyResetTimer?.cancel();
      setState(() => _hwidCopied = true);
      _copyResetTimer = Timer(const Duration(seconds: 2), () {
        if (mounted) setState(() => _hwidCopied = false);
      });
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: AppTheme.primaryTeal,
        duration: const Duration(seconds: 2),
        content: Text('تم نسخ $label إلى الحافظة'),
      ),
    );
  }

  Future<void> _completeActivation(
    LocalLicenseInfo license, {
    bool applyEnteredShopInfo = false,
    bool isReturningLogin = false,
  }) async {
    bool alreadyReset = false;
    try {
      alreadyReset = await DbHelper.instance.isPurchaseResetDone();
    } catch (_) {
      // في حال تعذّر فحص قاعدة البيانات المحلية لا يُمنع المستخدم من الدخول بعد التفعيل
      alreadyReset = true;
    }

    if (!mounted) return;
    if (alreadyReset) {
      widget.onActivated(license);
      return;
    }

    final result = await showDialog<_PurchaseSetupResult>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _PurchaseSetupDialog(
        defaultResetData: !isReturningLogin,
        isReturningLogin: isReturningLogin,
      ),
    );

    if (!mounted) return;

    if (applyEnteredShopInfo && result != null && result.didReset) {
      final shop = _shopCtrl.text.trim();
      final phone = _phoneCtrl.text.trim();
      final Map<String, String> shopUpdates = {};
      if (shop.isNotEmpty) {
        shopUpdates['company_name'] = shop;
        if (_selectedSector.trim().isNotEmpty) {
          shopUpdates['sector'] = _selectedSector.trim();
        }
      }
      if (phone.isNotEmpty) {
        shopUpdates['phone'] = phone;
      }
      if (shopUpdates.isNotEmpty) {
        try {
          await DbHelper.instance.saveSettingsMap(shopUpdates);
        } catch (_) {
          // تجاهل خطأ تحديث بيانات المنشأة غير الحرج
        }
      }
    }

    if (!mounted) return;

    if (result != null) {
      final String? note = result.didReset
          ? (result.didSetYemeniCurrency
              ? (result.backupCreated
                  ? 'تم أخذ نسخة احتياطية وتصفير البيانات التجريبية وضبط الريال اليمني (${DbHelper.defaultCurrencySymbol}) افتراضياً.'
                  : 'تم تصفير البيانات التجريبية وضبط الريال اليمني (${DbHelper.defaultCurrencySymbol}) افتراضياً.')
              : 'تم تصفير البيانات التجريبية والبدء بنظام نظيف.')
          : (result.didSetYemeniCurrency
              ? 'تم الاحتفاظ بالبيانات الحالية وضبط الريال اليمني (${DbHelper.defaultCurrencySymbol}) افتراضياً.'
              : null);

      if (note != null) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            backgroundColor: AppTheme.primaryTeal,
            duration: const Duration(seconds: 4),
            content: Text(note),
          ),
        );
      }
    }

    widget.onActivated(license);
  }

  void _onAgentCodeChanged(String value) {
    final normalized = value.trim().toUpperCase();
    if (_verifiedAgentCode != null && _verifiedAgentCode != normalized) {
      setState(() {
        _verifiedAgentCode = null;
        _verifiedAgentName = null;
      });
    }
    if (_agentError != null) {
      setState(() => _agentError = null);
    }
  }

  Future<void> _verifyAgentCode() async {
    final code = _agentCodeCtrl.text.trim().toUpperCase();
    if (code.isEmpty) {
      setState(() {
        _agentError = 'يرجى إدخال رمز الوكيل المعتمد أولاً (مثل AG-101)';
        _verifiedAgentCode = null;
        _verifiedAgentName = null;
      });
      return;
    }

    setState(() {
      _checkingAgent = true;
      _agentError = null;
      _verifiedAgentCode = null;
      _verifiedAgentName = null;
      _statusMessage = null;
    });

    final res = await LicenseService.verifyAgentCode(code);
    if (!mounted) return;

    setState(() {
      _checkingAgent = false;
      if (res.ok && res.agentCode != null) {
        _verifiedAgentCode = res.agentCode;
        _verifiedAgentName = res.agentName ?? res.agentCode;
        _agentError = null;
      } else {
        _agentError = res.message.isNotEmpty
            ? res.message
            : 'رمز الوكيل غير صحيح أو موقوف حالياً';
      }
    });
  }

  Future<void> _submitPurchaseRequest() async {
    final shop = _shopCtrl.text.trim();
    final phone = _phoneCtrl.text.trim();
    final agentCode = _agentCodeCtrl.text.trim().toUpperCase();

    if (shop.length < 2) {
      _setFeedback('أدخل اسم المحل أو المنشأة أولاً', isError: true);
      return;
    }
    if (_digitsOnly(phone).length < 7) {
      _setFeedback('أدخل رقم هاتف صحيح للتواصل وتأكيد الاشتراك', isError: true);
      return;
    }
    if (_verifiedAgentCode == null || _verifiedAgentCode != agentCode) {
      setState(() {
        _agentError = 'يجب التحقق من رمز الوكيل المعتمد قبل إرسال الطلب';
      });
      _setFeedback('اضغط زر «تحقق» بجانب رمز الوكيل أولاً', isError: true);
      return;
    }

    setState(() => _busy = true);
    final res = await LicenseService.submitPurchaseRequest(
      shopName: shop,
      customerName: _customerCtrl.text.trim(),
      phone: phone,
      sector: _selectedSector,
      planCode: _selectedPlan.code,
      agentCode: _verifiedAgentCode!,
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (res.ok && res.requestCode != null) {
        _pendingRequestCode = res.requestCode;
      }
    });
    _setFeedback(res.message, isError: !res.ok);
  }

  Future<void> _checkPendingApproval({String? customCode}) async {
    final code = (customCode ?? _pendingRequestCode ?? '').trim().toUpperCase();
    if (code.isEmpty) return;

    setState(() => _busy = true);
    final res = await LicenseService.checkPurchaseRequestStatus(code);
    if (!mounted) return;
    setState(() => _busy = false);

    if (res.ok && res.status == 'approved' && res.license != null) {
      await _completeActivation(res.license!, applyEnteredShopInfo: true);
      return;
    }

    if (res.status == 'approved_key_only' &&
        res.licenseKey != null &&
        res.licenseKey!.isNotEmpty) {
      setState(() {
        _mode = 1;
        _licenseKeyCtrl.text = res.licenseKey!;
      });
      _setFeedback(res.message, isError: true);
      return;
    }

    if (res.status == 'rejected' && customCode == null) {
      setState(() => _pendingRequestCode = null);
    }

    _setFeedback(res.message, isError: !res.ok);
  }

  Future<void> _openCheckAnyRequestDialog() async {
    final ctrl = TextEditingController(text: _pendingRequestCode ?? '');
    final entered = await showDialog<String>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          title: const Text('متابعة حالة طلب سابق'),
          content: TextField(
            controller: ctrl,
            textDirection: TextDirection.ltr,
            textAlign: TextAlign.left,
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9\-]')),
              _UpperCaseFormatter(),
            ],
            decoration: const InputDecoration(
              labelText: 'رقم الطلب',
              hintText: 'REQ-XXXX-XXXX',
              prefixIcon: Icon(Icons.receipt_long_rounded),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('إلغاء'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primaryTeal,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
              child: const Text('فحص الحالة'),
            ),
          ],
        ),
      ),
    );
    ctrl.dispose();
    if (entered != null && entered.isNotEmpty && mounted) {
      await _checkPendingApproval(customCode: entered);
    }
  }

  Future<void> _activateByCode() async {
    final key = _licenseKeyCtrl.text.trim().toUpperCase();
    if (key.length < 8) {
      _setFeedback('أدخل كود التفعيل الصادر من الوكيل أو المطور', isError: true);
      return;
    }

    setState(() => _busy = true);
    final res = await LicenseService.activateByKey(key);
    if (!mounted) return;
    setState(() => _busy = false);

    if (res.ok && res.license != null) {
      await _completeActivation(res.license!, applyEnteredShopInfo: false);
      return;
    }
    _setFeedback(res.message, isError: true);
  }

  Future<void> _loginCustomer() async {
    final email = _emailCtrl.text.trim();
    final pass = _passwordCtrl.text;
    if (email.isEmpty || pass.isEmpty) {
      _setFeedback('أدخل البريد الإلكتروني وكلمة المرور', isError: true);
      return;
    }

    setState(() => _busy = true);
    final res = await LicenseService.loginWithEmailPassword(
      email: email,
      password: pass,
    );
    if (!mounted) return;
    setState(() => _busy = false);

    if (res.ok && res.license != null) {
      await _completeActivation(
        res.license!,
        applyEnteredShopInfo: false,
        isReturningLogin: true,
      );
      return;
    }
    _setFeedback(res.message, isError: true);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDark;
    final bgColor = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: bgColor,
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: LayoutBuilder(
                builder: (ctx, constraints) {
                  final isWide = constraints.maxWidth >= 820;
                  return Container(
                    constraints: const BoxConstraints(maxWidth: 1000),
                    decoration: AppTheme.cardDecoration(dark: isDark),
                    clipBehavior: Clip.antiAlias,
                    child: isWide
                        ? IntrinsicHeight(
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                SizedBox(
                                  width: 360,
                                  child: _buildBrandSide(),
                                ),
                                Expanded(
                                  child: _buildFormSide(
                                    isDark,
                                    titleColor,
                                    mutedColor,
                                    borderColor,
                                  ),
                                ),
                              ],
                            ),
                          )
                        : Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _buildBrandSide(),
                              _buildFormSide(
                                isDark,
                                titleColor,
                                mutedColor,
                                borderColor,
                              ),
                            ],
                          ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBrandSide() {
    return Stack(
      children: [
        const Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(gradient: AppTheme.tealGradient),
          ),
        ),
        const Positioned.fill(
          child: CustomPaint(painter: _BrandPatternPainter()),
        ),
        Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(11),
                        decoration: BoxDecoration(
                          color: _tint(AppTheme.lightGold, 0.18),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: _tint(AppTheme.lightGold, 0.5),
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: _tint(AppTheme.lightGold, 0.2),
                              blurRadius: 14,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        child: const Icon(
                          Icons.verified_user_rounded,
                          color: AppTheme.lightGold,
                          size: 28,
                        ),
                      ),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Flexible(
                                  child: Text(
                                    'أونكس نبراس',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 19,
                                      fontWeight: FontWeight.w900,
                                    ),
                                  ),
                                ),
                                SizedBox(width: 6),
                                Directionality(
                                  textDirection: TextDirection.ltr,
                                  child: Text(
                                    'ERP',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 18,
                                      fontWeight: FontWeight.w900,
                                      letterSpacing: 0.8,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            SizedBox(height: 2),
                            Text(
                              'تطوير نبراس SofT • بوابة التفعيل الموحدة',
                              style: TextStyle(
                                color: AppTheme.lightGold,
                                fontSize: 11.2,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  const Text(
                    'فعّل نسختك أول مرة لربط جهازك بسحابة المنشأة وحساب الوكيل المعتمد.',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 13.2,
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: 18),
                  _featureBullet('توجيه فوري إلى تطبيق الوكيل المعتمد على Android'),
                  _featureBullet('حماية HWID للأجهزة مع إمكانية النقل بواسطة المطور'),
                  _featureBullet('عمل مستمر دون إنترنت مع تحقق دوري آمن'),
                ],
              ),
              const SizedBox(height: 20),
              Column(
                children: [
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: _tint(Colors.black, 0.25),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: _tint(AppTheme.lightGold, 0.4),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'معرّف هذا الجهاز ',
                              style: TextStyle(
                                color: AppTheme.lightGold,
                                fontSize: 11.5,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            Directionality(
                              textDirection: TextDirection.ltr,
                              child: Text(
                                '(HWID):',
                                style: TextStyle(
                                  color: AppTheme.lightGold,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            Expanded(
                              child: Directionality(
                                textDirection: TextDirection.ltr,
                                child: SelectableText(
                                  _loadingMeta ? 'جارٍ القراءة...' : _hwid,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 14,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.7,
                                  ),
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: _hwidCopied ? 'تم النسخ' : 'نسخ HWID',
                              onPressed: _hwid.isEmpty
                                  ? null
                                  : () => _copyText(
                                        _hwid,
                                        'معرّف الجهاز HWID',
                                        isHwid: true,
                                      ),
                              icon: Icon(
                                _hwidCopied
                                    ? Icons.check_rounded
                                    : Icons.copy_rounded,
                                color: _hwidCopied
                                    ? const Color(0xFF86EFAC)
                                    : AppTheme.lightGold,
                                size: 20,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => _copyText(
                      '735114406',
                      'رقم واتساب الدعم الفني',
                    ),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 9,
                      ),
                      decoration: BoxDecoration(
                        color: _tint(Colors.white, 0.08),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: _tint(Colors.white, 0.2)),
                      ),
                      child: const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.support_agent_rounded,
                            color: AppTheme.lightGold,
                            size: 16,
                          ),
                          SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              'نسخ رقم الدعم: 735114406 • @softnebras',
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 11.5,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _featureBullet(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.check_circle_rounded,
            color: AppTheme.lightGold,
            size: 16,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(color: Colors.white, fontSize: 12.2),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFormSide(
    bool isDark,
    Color titleColor,
    Color mutedColor,
    Color borderColor,
  ) {
    return Padding(
      padding: const EdgeInsets.all(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!LicenseService.isConfigured)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: _tint(AppTheme.accentGold, 0.14),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: _tint(AppTheme.accentGold, 0.45)),
              ),
              child: Text(
                'ملاحظة للمطور: لم تُمرَّر SUPABASE_URL وSUPABASE_ANON_KEY أثناء البناء بعد.',
                style: TextStyle(fontSize: 11.5, color: titleColor),
              ),
            ),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _modeChip(
                0,
                'طلب شراء وتفعيل',
                Icons.send_to_mobile_rounded,
                mutedColor,
                borderColor,
              ),
              _modeChip(
                1,
                'لدي كود تفعيل',
                Icons.vpn_key_rounded,
                mutedColor,
                borderColor,
              ),
              _modeChip(
                2,
                'دخول عميل مسجل',
                Icons.login_rounded,
                mutedColor,
                borderColor,
              ),
            ],
          ),
          Divider(height: 22, color: borderColor),
          if (_statusMessage != null) ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: _tint(
                  _statusIsError ? AppTheme.dangerRed : AppTheme.successGreen,
                  0.12,
                ),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: _tint(
                    _statusIsError ? AppTheme.dangerRed : AppTheme.successGreen,
                    0.45,
                  ),
                ),
              ),
              child: Text(
                _statusMessage!,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: _statusIsError
                      ? AppTheme.dangerRed
                      : AppTheme.successGreen,
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],
          if (_mode == 0)
            _buildPurchaseRequestForm(isDark, titleColor, mutedColor)
          else if (_mode == 1)
            _buildLicenseKeyForm(mutedColor)
          else
            _buildEmailLoginForm(mutedColor),
          const SizedBox(height: 14),
          Text(
            'الدعم الفني والتفعيل المباشر: @softnebras • واتساب 735114406',
            style: TextStyle(fontSize: 11, color: mutedColor),
          ),
        ],
      ),
    );
  }

  Widget _modeChip(
    int index,
    String label,
    IconData icon,
    Color mutedColor,
    Color borderColor,
  ) {
    final active = _mode == index;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: _busy ? null : () => _switchMode(index),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: active ? AppTheme.primaryTeal : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: active ? AppTheme.primaryTeal : borderColor,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 16,
              color: active ? AppTheme.lightGold : mutedColor,
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: active ? Colors.white : mutedColor,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPurchaseRequestForm(
    bool isDark,
    Color titleColor,
    Color mutedColor,
  ) {
    final currentPlan = _selectedPlan;
    final agentVerified = _isAgentVerifiedNow;

    final planItems = _plans.map((p) {
      return DropdownMenuItem<String>(
        value: p.code,
        child: Text(
          p.nameAr,
          overflow: TextOverflow.ellipsis,
        ),
      );
    }).toList();

    final sectorItems = _sectors.map((s) {
      return DropdownMenuItem<String>(value: s, child: Text(s));
    }).toList();

    final ownerField = TextField(
      controller: _customerCtrl,
      textInputAction: TextInputAction.next,
      decoration: const InputDecoration(
        labelText: 'اسم المالك',
        prefixIcon: Icon(Icons.person_outline_rounded),
      ),
    );

    final phoneField = TextField(
      controller: _phoneCtrl,
      keyboardType: TextInputType.phone,
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.left,
      textInputAction: TextInputAction.next,
      decoration: const InputDecoration(
        labelText: 'رقم الهاتف / واتساب *',
        hintText: '7XXXXXXXX',
        prefixIcon: Icon(Icons.phone_outlined),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_pendingRequestCode != null) ...[
          Container(
            padding: const EdgeInsets.all(12),
            margin: const EdgeInsets.only(bottom: 12),
            decoration: BoxDecoration(
              color: _tint(AppTheme.primaryTeal, isDark ? 0.22 : 0.08),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: _tint(AppTheme.primaryTeal, 0.4)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 6,
                  children: [
                    Text(
                      'لديك طلب تفعيل قيد المراجعة برقم:',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 12.5,
                        color: titleColor,
                      ),
                    ),
                    Directionality(
                      textDirection: TextDirection.ltr,
                      child: SelectableText(
                        _pendingRequestCode!,
                        style: const TextStyle(
                          fontWeight: FontWeight.w900,
                          fontSize: 13,
                          color: AppTheme.primaryTeal,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  'بمجرد اعتماد الطلب من تطبيق الوكيل على Android، اضغط زر التحقق لفتح النظام تلقائياً.',
                  style: TextStyle(fontSize: 11.5, color: mutedColor),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.primaryTeal,
                        foregroundColor: Colors.white,
                      ),
                      onPressed: _busy ? null : () => _checkPendingApproval(),
                      icon: const Icon(Icons.refresh_rounded, size: 17),
                      label: const Text('التحقق من موافقة الوكيل'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => _copyText(
                        'طلب تفعيل أونكس نبراس\nرقم الطلب: $_pendingRequestCode\nHWID: $_hwid',
                        'بيانات الطلب',
                      ),
                      icon: const Icon(Icons.copy_rounded, size: 16),
                      label: const Text('نسخ للمراسلة'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
        TextField(
          controller: _shopCtrl,
          textInputAction: TextInputAction.next,
          decoration: const InputDecoration(
            labelText: 'اسم المحل / المنشأة *',
            prefixIcon: Icon(Icons.storefront_rounded),
          ),
        ),
        const SizedBox(height: 10),
        LayoutBuilder(
          builder: (ctx, c) {
            if (c.maxWidth < 460) {
              return Column(
                children: [
                  ownerField,
                  const SizedBox(height: 10),
                  phoneField,
                ],
              );
            }
            return Row(
              children: [
                Expanded(child: ownerField),
                const SizedBox(width: 8),
                Expanded(child: phoneField),
              ],
            );
          },
        ),
        const SizedBox(height: 10),
        InputDecorator(
          decoration: const InputDecoration(
            labelText: 'نشاط المنشأة / القطاع',
            prefixIcon: Icon(Icons.category_outlined),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              isExpanded: true,
              isDense: true,
              value: _selectedSector,
              items: sectorItems,
              onChanged: _busy
                  ? null
                  : (v) {
                      if (v != null) setState(() => _selectedSector = v);
                    },
            ),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: InputDecorator(
                decoration: const InputDecoration(
                  labelText: 'الباقة المطلوبة',
                  prefixIcon: Icon(Icons.workspace_premium_outlined),
                ),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    isExpanded: true,
                    isDense: true,
                    value: currentPlan.code,
                    items: planItems,
                    onChanged: _busy
                        ? null
                        : (v) {
                            if (v != null) {
                              setState(() => _selectedPlanCode = v);
                            }
                          },
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              height: 50,
              width: 46,
              child: Tooltip(
                message: 'تحديث الباقات من السيرفر',
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    padding: EdgeInsets.zero,
                  ),
                  onPressed: (_busy || _refreshingPlans) ? null : _refreshPlans,
                  child: _refreshingPlans
                      ? const SizedBox(
                          width: 17,
                          height: 17,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh_rounded, size: 20),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        // شريط ملخص الباقة المختارة
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: _tint(AppTheme.primaryTeal, isDark ? 0.22 : 0.07),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: _tint(AppTheme.primaryTeal, isDark ? 0.45 : 0.25),
            ),
          ),
          child: Wrap(
            alignment: WrapAlignment.spaceEvenly,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 4,
            children: [
              Text(
                'المدة: ${currentPlan.durationLabel}',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: titleColor,
                ),
              ),
              Text('|', style: TextStyle(color: mutedColor)),
              Text(
                currentPlan.devicesLabel,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: titleColor,
                ),
              ),
              if (currentPlan.priceUsd > 0) ...[
                Text('|', style: TextStyle(color: mutedColor)),
                Directionality(
                  textDirection: TextDirection.ltr,
                  child: Text(
                    currentPlan.formattedPrice,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w900,
                      color: AppTheme.primaryTeal,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        // عنوان رمز الوكيل مع مثال LTR سليم
        Row(
          children: [
            Text(
              'رمز الوكيل المعتمد *',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.bold,
                color: titleColor,
              ),
            ),
            const SizedBox(width: 6),
            Text(
              '(إجباري — مثل ',
              style: TextStyle(fontSize: 11.5, color: mutedColor),
            ),
            const Directionality(
              textDirection: TextDirection.ltr,
              child: Text(
                'AG-101',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.bold,
                  color: AppTheme.primaryTeal,
                ),
              ),
            ),
            Text(
              ')',
              style: TextStyle(fontSize: 11.5, color: mutedColor),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: TextField(
                controller: _agentCodeCtrl,
                textDirection: TextDirection.ltr,
                textAlign: TextAlign.left,
                textInputAction: TextInputAction.done,
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9\-]')),
                  _UpperCaseFormatter(),
                ],
                onChanged: _onAgentCodeChanged,
                onSubmitted: (_) {
                  if (!_checkingAgent && !_busy) _verifyAgentCode();
                },
                decoration: InputDecoration(
                  hintText: 'AG-101',
                  hintTextDirection: TextDirection.ltr,
                  errorText: _agentError,
                  prefixIcon: const Icon(Icons.badge_outlined),
                  suffixIcon: agentVerified
                      ? const Icon(
                          Icons.verified_rounded,
                          color: AppTheme.successGreen,
                        )
                      : null,
                ),
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              height: 50,
              child: OutlinedButton.icon(
                onPressed: (_checkingAgent || _busy) ? null : _verifyAgentCode,
                icon: _checkingAgent
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.search_rounded, size: 18),
                label: Text(_checkingAgent ? 'جارٍ...' : 'تحقق'),
              ),
            ),
          ],
        ),
        if (agentVerified) ...[
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: _tint(AppTheme.successGreen, 0.12),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: _tint(AppTheme.successGreen, 0.45)),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.check_circle_rounded,
                  size: 17,
                  color: AppTheme.successGreen,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 4,
                    children: [
                      Text(
                        'سيُرسل الطلب إلى تطبيق الوكيل: ${_verifiedAgentName ?? _verifiedAgentCode}',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: AppTheme.successGreen,
                        ),
                      ),
                      Directionality(
                        textDirection: TextDirection.ltr,
                        child: Text(
                          '($_verifiedAgentCode)',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w900,
                            color: AppTheme.successGreen,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ] else ...[
          const SizedBox(height: 4),
          Text(
            'مطلوب لتوجيه الطلب مباشرة إلى داخل تطبيق الوكيل المحدد فقط.',
            style: TextStyle(fontSize: 11.2, color: mutedColor),
          ),
        ],
        const SizedBox(height: 14),
        SizedBox(
          height: 48,
          child: ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryTeal,
              foregroundColor: Colors.white,
            ),
            onPressed: (_busy || !agentVerified) ? null : _submitPurchaseRequest,
            icon: _busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : Icon(
                    agentVerified
                        ? Icons.send_rounded
                        : Icons.lock_outline_rounded,
                  ),
            label: Text(
              _busy
                  ? 'جارٍ إرسال الطلب...'
                  : agentVerified
                      ? 'إرسال طلب التفعيل للوكيل $_verifiedAgentCode'
                      : 'تحقق من رمز الوكيل لإرسال الطلب',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Center(
          child: TextButton.icon(
            onPressed: _busy ? null : _openCheckAnyRequestDialog,
            icon: const Icon(Icons.search_rounded, size: 17),
            label: const Text('متابعة حالة طلب سابق'),
          ),
        ),
      ],
    );
  }

  Widget _buildLicenseKeyForm(Color mutedColor) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'أدخل كود التفعيل الذي وصلك من الوكيل أو المطور لربط هذا الجهاز مباشرةً:',
          style: TextStyle(fontSize: 12.5, color: mutedColor),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _licenseKeyCtrl,
          textDirection: TextDirection.ltr,
          textAlign: TextAlign.left,
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9\-]')),
            _UpperCaseFormatter(),
          ],
          textInputAction: TextInputAction.done,
          onSubmitted: (_) {
            if (!_busy) _activateByCode();
          },
          decoration: InputDecoration(
            labelText: 'كود التفعيل (ONYX-XXXX-XXXX-XXXX-XXXX)',
            prefixIcon: const Icon(Icons.vpn_key_rounded),
            suffixIcon: IconButton(
              tooltip: 'لصق الكود',
              onPressed: () async {
                final data = await Clipboard.getData(Clipboard.kTextPlain);
                final text = data?.text?.trim().toUpperCase() ?? '';
                if (text.isNotEmpty && mounted) {
                  setState(() => _licenseKeyCtrl.text = text);
                }
              },
              icon: const Icon(Icons.content_paste_rounded, size: 19),
            ),
          ),
        ),
        const SizedBox(height: 14),
        SizedBox(
          height: 46,
          child: ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryTeal,
              foregroundColor: Colors.white,
            ),
            onPressed: _busy ? null : _activateByCode,
            icon: _busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.verified_rounded),
            label: Text(
              _busy ? 'جارٍ التحقق من الكود...' : 'تفعيل النظام الآن',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildEmailLoginForm(Color mutedColor) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'خاص بالعملاء الذين يملكون حساباً مرتبطاً بترخيص نشط لاستعادة النظام أو ربط جهاز إضافي:',
          style: TextStyle(fontSize: 12.5, color: mutedColor),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _emailCtrl,
          keyboardType: TextInputType.emailAddress,
          textDirection: TextDirection.ltr,
          textAlign: TextAlign.left,
          textInputAction: TextInputAction.next,
          decoration: const InputDecoration(
            labelText: 'البريد الإلكتروني',
            prefixIcon: Icon(Icons.email_outlined),
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _passwordCtrl,
          obscureText: _obscurePassword,
          textDirection: TextDirection.ltr,
          textAlign: TextAlign.left,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) {
            if (!_busy) _loginCustomer();
          },
          decoration: InputDecoration(
            labelText: 'كلمة المرور',
            prefixIcon: const Icon(Icons.lock_outline_rounded),
            suffixIcon: IconButton(
              onPressed: () =>
                  setState(() => _obscurePassword = !_obscurePassword),
              icon: Icon(
                _obscurePassword
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
              ),
            ),
          ),
        ),
        const SizedBox(height: 14),
        SizedBox(
          height: 46,
          child: ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryTeal,
              foregroundColor: Colors.white,
            ),
            onPressed: _busy ? null : _loginCustomer,
            icon: _busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.login_rounded),
            label: Text(
              _busy ? 'جارٍ تسجيل الدخول...' : 'تسجيل الدخول وربط الجهاز',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
        ),
      ],
    );
  }
}

class _PurchaseSetupResult {
  final bool didReset;
  final bool didSetYemeniCurrency;
  final bool backupCreated;

  const _PurchaseSetupResult({
    required this.didReset,
    required this.didSetYemeniCurrency,
    this.backupCreated = false,
  });
}

class _PurchaseSetupDialog extends StatefulWidget {
  final bool defaultResetData;
  final bool isReturningLogin;

  const _PurchaseSetupDialog({
    required this.defaultResetData,
    required this.isReturningLogin,
  });

  @override
  State<_PurchaseSetupDialog> createState() => _PurchaseSetupDialogState();
}

class _PurchaseSetupDialogState extends State<_PurchaseSetupDialog> {
  late bool _resetData;
  bool _setYemeniCurrency = true;
  bool _applying = false;
  String? _errorMsg;

  @override
  void initState() {
    super.initState();
    _resetData = widget.defaultResetData;
  }

  Future<void> _applyAndContinue() async {
    if (_applying) return;
    setState(() {
      _applying = true;
      _errorMsg = null;
    });

    try {
      bool backupCreated = false;
      if (_resetData) {
        final backupPath = await DbHelper.instance.resetSystemForPurchase(
          createBackupFirst: true,
          setYemeniCurrencyDefault: _setYemeniCurrency,
          removeDemoUsers: true,
          resetCompanyProfile: false,
        );
        backupCreated = backupPath != null && backupPath.trim().isNotEmpty;
      } else {
        await DbHelper.instance.markPurchaseResetDone(
          setYemeniCurrencyDefault: _setYemeniCurrency,
        );
      }

      if (!mounted) return;
      Navigator.of(context).pop(
        _PurchaseSetupResult(
          didReset: _resetData,
          didSetYemeniCurrency: _setYemeniCurrency,
          backupCreated: backupCreated,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMsg = 'تعذر إتمام التهيئة: $e';
        _applying = false;
      });
    }
  }

  Widget _optionCard({
    required bool selected,
    required String title,
    required String subtitle,
    required VoidCallback? onTap,
    required Color activeColor,
    required Color titleColor,
    required Color mutedColor,
    required Color borderColor,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: selected ? _tint(activeColor, 0.1) : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? activeColor : borderColor,
            width: selected ? 1.5 : 1.0,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              selected
                  ? Icons.radio_button_checked_rounded
                  : Icons.radio_button_unchecked_rounded,
              color: selected ? activeColor : mutedColor,
              size: 20,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                      color: titleColor,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 11.4,
                      height: 1.4,
                      color: mutedColor,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDark;
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;

    return PopScope(
      canPop: false,
      child: Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          title: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: _tint(AppTheme.primaryTeal, 0.14),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.rocket_launch_rounded,
                  color: AppTheme.primaryTeal,
                  size: 21,
                ),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  'تهيئة النظام بعد التفعيل',
                  style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    widget.isReturningLogin
                        ? 'تم تسجيل الدخول وربط هذا الجهاز بنجاح. اختر طريقة تجهيز البيانات المحلية قبل الدخول:'
                        : 'تم تفعيل نسختك بنجاح! تُعرض هذه الخطوة مرة واحدة فقط لاختيار بداية نظيفة لمنشأتك:',
                    style: TextStyle(
                      fontSize: 12.2,
                      height: 1.45,
                      color: mutedColor,
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (_errorMsg != null) ...[
                    Container(
                      padding: const EdgeInsets.all(9),
                      margin: const EdgeInsets.only(bottom: 10),
                      decoration: BoxDecoration(
                        color: _tint(AppTheme.dangerRed, 0.12),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: _tint(AppTheme.dangerRed, 0.45),
                        ),
                      ),
                      child: Text(
                        _errorMsg!,
                        style: const TextStyle(
                          fontSize: 11.8,
                          color: AppTheme.dangerRed,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                  _optionCard(
                    selected: _resetData,
                    title: widget.isReturningLogin
                        ? 'تصفير البيانات المحلية والبدء بنظام نظيف'
                        : 'تصفير البيانات التجريبية والبدء بنظام نظيف (موصى به)',
                    subtitle:
                        'يمسح الأصناف والفواتير والسندات والسيريالات والمستودعات والمستخدمين التجريبيين (مع أخذ نسخة احتياطية تلقائية قبل المسح)، ويصفّر أرصدة دليل الحسابات ويُبقي التفعيل وحساب المدير (admin) وإعدادات ملصقات الباركود.',
                    onTap: _applying
                        ? null
                        : () => setState(() => _resetData = true),
                    activeColor: AppTheme.primaryTeal,
                    titleColor: titleColor,
                    mutedColor: mutedColor,
                    borderColor: borderColor,
                  ),
                  const SizedBox(height: 8),
                  _optionCard(
                    selected: !_resetData,
                    title: 'الاحتفاظ بالبيانات الحالية',
                    subtitle:
                        'يُبقي الأصناف والفواتير الموجودة على هذا الجهاز كما هي، ولن تتكرر هذه الرسالة عند تجديد الاشتراك.',
                    onTap: _applying
                        ? null
                        : () => setState(() => _resetData = false),
                    activeColor: AppTheme.successGreen,
                    titleColor: titleColor,
                    mutedColor: mutedColor,
                    borderColor: borderColor,
                  ),
                  const SizedBox(height: 10),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    controlAffinity: ListTileControlAffinity.leading,
                    activeColor: AppTheme.primaryTeal,
                    value: _setYemeniCurrency,
                    onChanged: _applying
                        ? null
                        : (v) => setState(
                              () => _setYemeniCurrency = v ?? true,
                            ),
                    title: Text(
                      'اعتماد ${DbHelper.defaultCurrencyName} (${DbHelper.defaultCurrencySymbol} - ${DbHelper.defaultCurrencyCode}) كعملة افتراضية',
                      style: TextStyle(
                        fontSize: 12.2,
                        fontWeight: FontWeight.bold,
                        color: titleColor,
                      ),
                    ),
                    subtitle: Text(
                      'يمكنك تعديل العملة وأسعار الصرف لاحقاً من شاشة الإعدادات.',
                      style: TextStyle(fontSize: 11, color: mutedColor),
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            SizedBox(
              width: double.infinity,
              height: 44,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryTeal,
                  foregroundColor: Colors.white,
                ),
                onPressed: _applying ? null : _applyAndContinue,
                icon: _applying
                    ? const SizedBox(
                        width: 17,
                        height: 17,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : Icon(
                        _resetData
                            ? Icons.cleaning_services_rounded
                            : Icons.arrow_back_rounded,
                        size: 18,
                      ),
                label: Text(
                  _applying
                      ? (_resetData
                          ? 'جارٍ التصفير وضبط العملة...'
                          : 'جارٍ الحفظ...')
                      : 'تأكيد والمتابعة إلى النظام',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BrandPatternPainter extends CustomPainter {
  const _BrandPatternPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final linePaint = Paint()
      ..color = _tint(AppTheme.lightGold, 0.08)
      ..strokeWidth = 1;

    const step = 46.0;
    for (double x = -size.height; x < size.width + size.height; x += step) {
      canvas.drawLine(
        Offset(x, 0),
        Offset(x + size.height * 0.7, size.height),
        linePaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
