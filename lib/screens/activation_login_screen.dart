import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/license_service.dart';
import '../theme/app_theme.dart';

Color _tint(Color color, double opacity) {
  final alpha = (opacity * 255).round().clamp(0, 255);
  return color.withAlpha(alpha);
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
  // 0: طلب شراء (الربط بالوكيل/المطور)، 1: تفعيل بكود، 2: تسجيل دخول عميل مسجل
  int _mode = 0;
  bool _loadingMeta = true;
  bool _busy = false;
  bool _obscurePassword = true;

  String _hwid = '';
  String? _pendingRequestCode;
  String? _statusMessage;
  bool _statusIsError = false;

  List<LicensePlan> _plans = LicensePlan.fallbackPlans;
  String _selectedPlanCode = 'pro_1y';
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

  @override
  void initState() {
    super.initState();
    _statusMessage = widget.initialNotice;
    _statusIsError = widget.initialNotice != null;
    _initData();
  }

  @override
  void dispose() {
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
    setState(() {
      _hwid = hwid;
      _pendingRequestCode = pending;
      _plans = plans.isNotEmpty ? plans : LicensePlan.fallbackPlans;
      if (!_plans.any((p) => p.code == _selectedPlanCode)) {
        _selectedPlanCode = _plans.first.code;
      }
      _loadingMeta = false;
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

  Future<void> _copyText(String text, String label) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: AppTheme.primaryTeal,
        content: Text('تم نسخ $label إلى الحافظة'),
      ),
    );
  }

  Future<void> _submitPurchaseRequest() async {
    final shop = _shopCtrl.text.trim();
    final phone = _phoneCtrl.text.trim();
    if (shop.length < 2) {
      _setFeedback('أدخل اسم المحل أو المنشأة أولاً', isError: true);
      return;
    }
    if (phone.length < 7) {
      _setFeedback('أدخل رقم هاتف صحيح للتواصل وتأكيد الاشتراك', isError: true);
      return;
    }

    setState(() => _busy = true);
    final res = await LicenseService.submitPurchaseRequest(
      shopName: shop,
      customerName: _customerCtrl.text.trim(),
      phone: phone,
      sector: _selectedSector,
      planCode: _selectedPlanCode,
      agentCode: _agentCodeCtrl.text.trim(),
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

  Future<void> _checkPendingApproval() async {
    final code = _pendingRequestCode;
    if (code == null || code.isEmpty) return;

    setState(() => _busy = true);
    final res = await LicenseService.checkPurchaseRequestStatus(code);
    if (!mounted) return;
    setState(() => _busy = false);

    if (res.ok && res.status == 'approved' && res.license != null) {
      widget.onActivated(res.license!);
      return;
    }
    if (res.status == 'rejected') {
      setState(() => _pendingRequestCode = null);
    }
    _setFeedback(res.message, isError: !res.ok);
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
      widget.onActivated(res.license!);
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
      widget.onActivated(res.license!);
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
                    constraints: const BoxConstraints(maxWidth: 960),
                    decoration: AppTheme.cardDecoration(dark: isDark),
                    clipBehavior: Clip.antiAlias,
                    child: isWide
                        ? IntrinsicHeight(
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                SizedBox(
                                  width: 340,
                                  child: _buildBrandSide(),
                                ),
                                Expanded(
                                  child: _buildFormSide(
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
    return Container(
      padding: const EdgeInsets.all(22),
      decoration: const BoxDecoration(
        gradient: AppTheme.tealGradient,
      ),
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
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: _tint(AppTheme.lightGold, 0.16),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: _tint(AppTheme.lightGold, 0.45),
                      ),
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
                        Text(
                          'أونكس نبراس ERP',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 19,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        Text(
                          'تطوير نبراس SofT • بوابة التفعيل الموحدة',
                          style: TextStyle(
                            color: AppTheme.lightGold,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              const Text(
                'فعّل نسختك أول مرة لربط جهازك بسحابة المنشأة وحساب الوكيل والمطور.',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 16),
              _featureBullet('ربط فوري بتطبيق الوكيل والمطور على Android'),
              _featureBullet('حماية HWID للأجهزة مع إمكانية النقل بواسطة المطور'),
              _featureBullet('عمل مستمر دون إنترنت مع تحقق دوري آمن'),
            ],
          ),
          const SizedBox(height: 18),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: _tint(Colors.black, 0.25),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: _tint(AppTheme.lightGold, 0.35)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'معرّف هذا الجهاز (HWID):',
                  style: TextStyle(
                    color: AppTheme.lightGold,
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: SelectableText(
                        _loadingMeta ? 'جارٍ القراءة...' : _hwid,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.6,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'نسخ HWID',
                      onPressed: _hwid.isEmpty
                          ? null
                          : () => _copyText(_hwid, 'معرّف الجهاز HWID'),
                      icon: const Icon(
                        Icons.copy_rounded,
                        color: AppTheme.lightGold,
                        size: 19,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _featureBullet(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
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
              style: const TextStyle(color: Colors.white, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFormSide(
    Color titleColor,
    Color mutedColor,
    Color borderColor,
  ) {
    return Padding(
      padding: const EdgeInsets.all(20),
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
            _buildPurchaseRequestForm(titleColor, mutedColor)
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
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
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
    Color titleColor,
    Color mutedColor,
  ) {
    final planItems = _plans.map((p) {
      final priceTxt =
          p.priceUsd > 0 ? ' - \$${p.priceUsd.toStringAsFixed(0)}' : '';
      return DropdownMenuItem<String>(
        value: p.code,
        child: Text(
          '${p.nameAr}$priceTxt',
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
      textInputAction: TextInputAction.next,
      decoration: const InputDecoration(
        labelText: 'رقم الهاتف / واتساب *',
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
              color: _tint(AppTheme.primaryTeal, 0.1),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: _tint(AppTheme.primaryTeal, 0.4)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'لديك طلب تفعيل قيد المراجعة برقم: $_pendingRequestCode',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 12.5,
                    color: titleColor,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'أرسل هذا الرقم للوكيل أو المطور. بمجرد الاعتماد من تطبيقهما على Android، اضغط زر التحقق لفتح النظام.',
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
                      onPressed: _busy ? null : _checkPendingApproval,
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
          decoration: const InputDecoration(labelText: 'نشاط المنشأة / القطاع'),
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
        InputDecorator(
          decoration: const InputDecoration(labelText: 'الباقة المطلوبة'),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              isExpanded: true,
              isDense: true,
              value: _selectedPlanCode,
              items: planItems,
              onChanged: _busy
                  ? null
                  : (v) {
                      if (v != null) setState(() => _selectedPlanCode = v);
                    },
            ),
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _agentCodeCtrl,
          textCapitalization: TextCapitalization.characters,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) {
            if (!_busy) _submitPurchaseRequest();
          },
          decoration: const InputDecoration(
            labelText: 'رمز الوكيل المعتمد (اختياري، مثل AG-101)',
            prefixIcon: Icon(Icons.badge_outlined),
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
            onPressed: _busy ? null : _submitPurchaseRequest,
            icon: _busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.send_rounded),
            label: Text(
              _busy ? 'جارٍ إرسال الطلب...' : 'إرسال طلب التفعيل للوكيل والمطور',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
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
          textCapitalization: TextCapitalization.characters,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) {
            if (!_busy) _activateByCode();
          },
          decoration: const InputDecoration(
            labelText: 'كود التفعيل (ONYX-XXXX-XXXX-XXXX-XXXX)',
            prefixIcon: Icon(Icons.vpn_key_rounded),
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
