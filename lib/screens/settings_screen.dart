import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import '../database/db_helper.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _companyCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _addressCtrl = TextEditingController();
  final _taxCtrl = TextEditingController();

  String _sector = 'إلكترونيات وهواتف';
  String _printerSize = '80mm حراري';
  String _baseCurrency = 'USD';
  bool _autoBackup = true;
  bool _offlineLock = true;
  bool _showDevSupport = false;
  bool _loading = true;
  List _backups = [];

  final List _sectors = [
    'إلكترونيات وهواتف',
    'سوبرماركت ومواد غذائية',
    'ملابس وأحذية',
    'ورش وصيانة سيارات',
    'أدوات منزلية',
    'مستحضرات تجميل وعطور',
    'مكتبات وقرطاسية',
    'مستشفيات وصيدليات',
  ];

  @override
  void initState() {
    super.initState();
    _loadAll();
  }

  Future<void> _loadAll() async {
    final s = await DbHelper.instance.getAllSettings();
    final backups = await DbHelper.instance.listBackups();
    if (!mounted) return;
    setState(() {
      _companyCtrl.text = '${s['company_name'] ?? 'أونكس نبراس - Onyx Nebras ERP'}';
      _phoneCtrl.text = '${s['phone'] ?? '735114406'}';
      _addressCtrl.text = '${s['address'] ?? 'صنعاء - اليمن'}';
      _taxCtrl.text = '${s['tax_rate'] ?? '0'}';
      final sec = '${s['sector'] ?? _sector}';
      _sector = _sectors.contains(sec) ? sec : _sectors.first;
      _printerSize = '${s['printer_size'] ?? '80mm حراري'}';
      _baseCurrency = '${s['base_currency'] ?? 'USD'}';
      _autoBackup = '${s['auto_backup'] ?? '1'}' == '1';
      _offlineLock = '${s['offline_lock'] ?? '1'}' == '1';
      _backups = backups;
      _loading = false;
    });
  }

  Future<void> _saveSettings() async {
    await DbHelper.instance.saveSettingsMap({
      'company_name': _companyCtrl.text.trim(),
      'phone': _phoneCtrl.text.trim(),
      'address': _addressCtrl.text.trim(),
      'tax_rate': _taxCtrl.text.trim().isEmpty ? '0' : _taxCtrl.text.trim(),
      'sector': _sector,
      'printer_size': _printerSize,
      'base_currency': _baseCurrency,
      'auto_backup': _autoBackup ? '1' : '0',
      'offline_lock': _offlineLock ? '1' : '0',
    });
    _showMsg('تم حفظ الإعدادات بشكل دائم في قاعدة البيانات SQLite', AppTheme.successGreen);
  }

  Future<void> _createBackup() async {
    final path = await DbHelper.instance.backupDatabase();
    final backups = await DbHelper.instance.listBackups();
    if (!mounted) return;
    setState(() => _backups = backups);
    _showMsg('تم إنشاء نسخة احتياطية فعلية بنجاح: ${path.split('/').last}', AppTheme.successGreen);
  }

  Future<void> _restoreFrom(String path, String name) async {
    final ok = await DbHelper.instance.restoreDatabase(path);
    if (!mounted) return;
    if (ok) {
      await _loadAll();
      _showMsg('تمت استعادة قاعدة البيانات من $name بنجاح', AppTheme.successGreen);
    } else {
      _showMsg('تعذّر العثور على ملف النسخة الاحتياطية', AppTheme.dangerRed);
    }
  }

  void _showMsg(String text, Color color) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(backgroundColor: color, content: Text(text)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDark;
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;

    if (_loading) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(40),
          child: CircularProgressIndicator(
            color: isDark ? AppTheme.lightGold : AppTheme.primaryTeal,
          ),
        ),
      );
    }

    final isWide = MediaQuery.of(context).size.width >= 950;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'الإعدادات والترخيص والنسخ الاحتياطي',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: titleColor),
            ),
            Text(
              'جميع الإعدادات والنسخ الاحتياطية محفوظة فعلياً داخل SQLite',
              style: TextStyle(fontSize: 12, color: mutedColor),
            ),
          ],
        ),
        const SizedBox(height: 18),
        if (isWide)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 3, child: _buildCompanyAndPrintCard(isDark)),
              const SizedBox(width: 18),
              Expanded(flex: 2, child: _buildLicenseAndBackupCard(isDark)),
            ],
          )
        else ...[
          _buildCompanyAndPrintCard(isDark),
          const SizedBox(height: 16),
          _buildLicenseAndBackupCard(isDark),
        ],
      ],
    );
  }

  Widget _buildCompanyAndPrintCard(bool isDark) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final surfaceColor = isDark ? AppTheme.darkSurface : Colors.white;
    final accentIcon = isDark ? AppTheme.lightGold : AppTheme.primaryTeal;

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.storefront_rounded, color: accentIcon),
              const SizedBox(width: 8),
              Text(
                'بيانات المنشأة ونظام الفوترة',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: titleColor),
              ),
            ],
          ),
          const Divider(height: 24),
          TextField(
            controller: _companyCtrl,
            decoration: const InputDecoration(labelText: 'اسم المنشأة / المتجر', prefixIcon: Icon(Icons.business_rounded)),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _phoneCtrl,
                  decoration: const InputDecoration(labelText: 'رقم التواصل', prefixIcon: Icon(Icons.phone_rounded)),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _taxCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'نسبة الضريبة %', prefixIcon: Icon(Icons.percent_rounded)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _addressCtrl,
            decoration: const InputDecoration(labelText: 'العنوان', prefixIcon: Icon(Icons.location_on_outlined)),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            value: _sector,
            isExpanded: true,
            dropdownColor: surfaceColor,
            decoration: const InputDecoration(labelText: 'القطاع التجاري للنظام', prefixIcon: Icon(Icons.category_rounded)),
            items: _sectors.map((s) => DropdownMenuItem<String>(value: '$s', child: Text('$s'))).toList(),
            onChanged: (v) => setState(() => _sector = v ?? _sector),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  value: _printerSize,
                  isExpanded: true,
                  dropdownColor: surfaceColor,
                  decoration: const InputDecoration(labelText: 'مقاس الطابعة', prefixIcon: Icon(Icons.print_rounded)),
                  items: const [
                    DropdownMenuItem(value: '80mm حراري', child: Text('80mm حراري')),
                    DropdownMenuItem(value: '58mm حراري', child: Text('58mm حراري')),
                    DropdownMenuItem(value: 'A4 مكتبي', child: Text('A4 مكتبي')),
                  ],
                  onChanged: (v) => setState(() => _printerSize = v ?? _printerSize),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: DropdownButtonFormField<String>(
                  value: _baseCurrency,
                  isExpanded: true,
                  dropdownColor: surfaceColor,
                  decoration: const InputDecoration(labelText: 'العملة الأساسية', prefixIcon: Icon(Icons.currency_exchange_rounded)),
                  items: const [
                    DropdownMenuItem(value: 'USD', child: Text('دولار (USD)')),
                    DropdownMenuItem(value: 'YER', child: Text('ريال يمني (YER)')),
                    DropdownMenuItem(value: 'SAR', child: Text('ريال سعودي (SAR)')),
                  ],
                  onChanged: (v) => setState(() => _baseCurrency = v ?? _baseCurrency),
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primaryTeal,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
              onPressed: _saveSettings,
              icon: const Icon(Icons.save_rounded, size: 18),
              label: const Text('حفظ جميع الإعدادات في SQLite', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLicenseAndBackupCard(bool isDark) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final innerBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;
    final accentIcon = isDark ? AppTheme.lightGold : AppTheme.primaryTeal;

    return Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            gradient: AppTheme.darkExecutiveGradient,
            borderRadius: BorderRadius.circular(18),
            boxShadow: AppTheme.softShadow,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  Icon(Icons.verified_user_rounded, color: AppTheme.lightGold, size: 22),
                  SizedBox(width: 8),
                  Text('حالة الترخيص والحماية', style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.bold)),
                ],
              ),
              const SizedBox(height: 12),
              _licenseRow('الإصدار', 'Onyx Nebras Ultra ERP v2.0'),
              _licenseRow('الحماية', 'HWID Device-Locked • Offline'),
              _licenseRow('الحالة', 'مفعّل • نشط'),
              const Divider(color: Colors.white24, height: 22),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                activeColor: AppTheme.lightGold,
                title: const Text('النسخ الاحتياطي التلقائي عند الإغلاق', style: TextStyle(color: Colors.white, fontSize: 12.5)),
                value: _autoBackup,
                onChanged: (v) {
                  setState(() => _autoBackup = v);
                  DbHelper.instance.saveSettingsMap({'auto_backup': v ? '1' : '0'});
                },
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                activeColor: AppTheme.lightGold,
                title: const Text('تشغيل Offline-First وتشفير محلي', style: TextStyle(color: Colors.white, fontSize: 12.5)),
                value: _offlineLock,
                onChanged: (v) {
                  setState(() => _offlineLock = v);
                  DbHelper.instance.saveSettingsMap({'offline_lock': v ? '1' : '0'});
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(18),
          decoration: AppTheme.cardDecoration(dark: isDark),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('النسخ الاحتياطية (SQLite)', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.bold, color: titleColor)),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(backgroundColor: AppTheme.accentGold, foregroundColor: AppTheme.sidebarBg),
                    onPressed: _createBackup,
                    icon: const Icon(Icons.backup_rounded, size: 16),
                    label: const Text('نسخة الآن', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold)),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (_backups.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text('لا توجد نسخ احتياطية محفوظة بعد. اضغط "نسخة الآن" لإنشاء أول نسخة.', style: TextStyle(fontSize: 12, color: mutedColor)),
                )
              else
                ..._backups.map((b) {
                  final name = '${b['name']}';
                  final path = '${b['path']}';
                  final size = '${b['size_kb']}';
                  return Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(color: innerBg, borderRadius: BorderRadius.circular(10), border: Border.all(color: borderColor)),
                    child: Row(
                      children: [
                        Icon(Icons.storage_rounded, size: 18, color: accentIcon),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: titleColor)),
                              Text('الحجم: $size KB', style: TextStyle(fontSize: 10, color: mutedColor)),
                            ],
                          ),
                        ),
                        TextButton.icon(
                          onPressed: () => _restoreFrom(path, name),
                          icon: Icon(Icons.restore_rounded, size: 15, color: accentIcon),
                          label: Text('استعادة', style: TextStyle(fontSize: 11, color: accentIcon, fontWeight: FontWeight.bold)),
                        ),
                      ],
                    ),
                  );
                }),
              const Divider(height: 24),
              InkWell(
                onTap: () => setState(() => _showDevSupport = !_showDevSupport),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('الدعم الفني والمطور (نبراس SofT)', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold, color: accentIcon)),
                    Icon(Icons.support_agent_rounded, color: accentIcon, size: 19),
                  ],
                ),
              ),
              if (_showDevSupport) ...[
                const SizedBox(height: 8),
                Text('تيليجرام: @softnebras  •  واتساب: 735114406', style: TextStyle(fontSize: 12, color: mutedColor)),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _licenseRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(color: Colors.white60, fontSize: 12)),
          Text(value, style: const TextStyle(color: AppTheme.lightGold, fontSize: 12, fontWeight: FontWeight.bold)),
        ],
      ),
    );
  }
}
