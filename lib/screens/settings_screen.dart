import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _companyCtrl = TextEditingController(text: 'أونكس نبراس - Onyx Nebras ERP');
  final _phoneCtrl = TextEditingController(text: '735114406');
  final _addressCtrl = TextEditingController(text: 'صنعاء - اليمن');
  final _taxCtrl = TextEditingController(text: '0');

  String _sector = 'إلكترونيات وهواتف';
  String _printerSize = '80mm حراري';
  String _baseCurrency = 'USD';
  bool _autoBackup = true;
  bool _offlineLock = true;
  bool _showDevSupport = false;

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

  void _showMsg(String text, Color color) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(backgroundColor: color, content: Text(text)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isWide = MediaQuery.of(context).size.width >= 950;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('الإعدادات والترخيص والنسخ الاحتياطي', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: AppTheme.textDark)),
            Text('تهيئة المنشأة، اختيار القطاع، إعدادات الطابعة الحرارية، وحماية قاعدة البيانات', style: TextStyle(fontSize: 12, color: AppTheme.textMuted)),
          ],
        ),
        const SizedBox(height: 18),
        if (isWide)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 3, child: _buildCompanyAndPrintCard()),
              const SizedBox(width: 18),
              Expanded(flex: 2, child: _buildLicenseAndBackupCard()),
            ],
          )
        else ...[
          _buildCompanyAndPrintCard(),
          const SizedBox(height: 16),
          _buildLicenseAndBackupCard(),
        ],
      ],
    );
  }

  Widget _buildCompanyAndPrintCard() {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: AppTheme.cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.storefront_rounded, color: AppTheme.primaryTeal),
              SizedBox(width: 8),
              Text('بيانات المنشأة ونظام الفوترة', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: AppTheme.textDark)),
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
              onPressed: () => _showMsg('تم حفظ إعدادات المنشأة والقطاع ($_sector) بنجاح', AppTheme.successGreen),
              icon: const Icon(Icons.save_rounded, size: 18),
              label: const Text('حفظ جميع الإعدادات', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLicenseAndBackupCard() {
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
                onChanged: (v) => setState(() => _autoBackup = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                activeColor: AppTheme.lightGold,
                title: const Text('تشغيل Offline-First وتشفير محلي', style: TextStyle(color: Colors.white, fontSize: 12.5)),
                value: _offlineLock,
                onChanged: (v) => setState(() => _offlineLock = v),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(18),
          decoration: AppTheme.cardDecoration(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('إدارة النسخ الاحتياطي لقاعدة البيانات', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.bold, color: AppTheme.textDark)),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(backgroundColor: AppTheme.accentGold, foregroundColor: AppTheme.sidebarBg),
                      onPressed: () => _showMsg('تم إنشاء نسخة احتياطية محلية من SQLite بنجاح', AppTheme.successGreen),
                      icon: const Icon(Icons.backup_rounded, size: 17),
                      label: const Text('نسخة احتياطية', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => _showMsg('اختر ملف النسخة الاحتياطية للاستعادة', AppTheme.primaryTeal),
                      icon: const Icon(Icons.restore_rounded, size: 17, color: AppTheme.primaryTeal),
                      label: const Text('استعادة', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: AppTheme.primaryTeal)),
                    ),
                  ),
                ],
              ),
              const Divider(height: 24),
              InkWell(
                onTap: () => setState(() => _showDevSupport = !_showDevSupport),
                child: const Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('الدعم الفني والمطور (نبراس SofT)', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold, color: AppTheme.primaryTeal)),
                    Icon(Icons.support_agent_rounded, color: AppTheme.primaryTeal, size: 19),
                  ],
                ),
              ),
              if (_showDevSupport) ...[
                const SizedBox(height: 8),
                const Text('تيليجرام: @softnebras  •  واتساب: 735114406', style: TextStyle(fontSize: 12, color: AppTheme.textMuted)),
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
