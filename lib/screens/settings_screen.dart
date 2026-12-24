import 'dart:io';
import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import '../database/db_helper.dart';

class BackupAndSettingsScreen extends StatefulWidget {
  const BackupAndSettingsScreen({super.key});

  @override
  State<BackupAndSettingsScreen> createState() => _BackupAndSettingsScreenState();
}

class _BackupAndSettingsScreenState extends State<BackupAndSettingsScreen> {
  // 0: إعدادات المنشأة, 1: النسخ الاحتياطي والحماية, 2: سجل النسخ والصيانة
  int _activeTab = 0;
  bool _loading = true;
  bool _busy = false;
  bool _showDevSupport = false;

  // إعدادات المنشأة
  final _companyCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _addressCtrl = TextEditingController();
  final _taxNoCtrl = TextEditingController();
  final _footerCtrl = TextEditingController();
  final _taxRateCtrl = TextEditingController(text: '0');
  final _pinCtrl = TextEditingController();

  String _sector = 'إلكترونيات وهواتف';
  String _defaultCurrency = 'USD';
  String _printerPaper = '80mm';
  bool _autoBackupEnabled = true;
  String _autoBackupFreq = 'يومياً';
  int _maxBackupsKeep = 10;
  bool _protectDbWithPin = false;
  String _savedPin = '1234';

  static const List<String> _sectors = [
    'إلكترونيات وهواتف',
    'سوبرماركت ومواد غذائية',
    'ملابس وأحذية',
    'ورش وصيانة سيارات',
    'أدوات منزلية',
    'مستحضرات تجميل وعطور',
    'مكتبات وقرطاسية',
    'مستشفيات وصيدليات',
  ];

  // معلومات القاعدة والنسخ الاحتياطية
  String _dbPath = '';
  int _dbSizeBytes = 0;
  String _integrityStatus = 'لم يتم الفحص بعد';
  List> _backups = [];
  Map<String, int> _tableCounts = {};

  @override
  void initState() {
    super.initState();
    _initAndLoad();
  }

  @override
  void dispose() {
    _companyCtrl.dispose();
    _phoneCtrl.dispose();
    _addressCtrl.dispose();
    _taxNoCtrl.dispose();
    _footerCtrl.dispose();
    _taxRateCtrl.dispose();
    _pinCtrl.dispose();
    super.dispose();
  }

  Future<void> _ensureTables() async {
    final db = await DbHelper.instance.database;

    await db.execute('''
      CREATE TABLE IF NOT EXISTS erp_settings (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS backup_history (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        file_name TEXT NOT NULL,
        file_path TEXT NOT NULL,
        size_kb REAL NOT NULL,
        kind TEXT NOT NULL,
        created_at TEXT NOT NULL
      )
    ''');
  }

  Future<String> _getSetting(dynamic db, String key, String fallback) async {
    final rows = await db.query('erp_settings', where: 'key = ?', whereArgs: [key]);
    if (rows.isEmpty) return fallback;
    return '${rows.first['value']}';
  }

  Future<void> _setSetting(dynamic db, String key, String value) async {
    await db.rawInsert(
      'INSERT OR REPLACE INTO erp_settings (key, value) VALUES (?, ?)',
      [key, value],
    );
  }

  Future<void> _initAndLoad() async {
    await _ensureTables();
    final db = await DbHelper.instance.database;
    _dbPath = db.path;

    final dbFile = File(_dbPath);
    if (await dbFile.exists()) {
      _dbSizeBytes = await dbFile.length();
    }

    _companyCtrl.text = await _getSetting(db, 'company_name', 'أونكس نبراس Ultra ERP');
    _phoneCtrl.text = await _getSetting(db, 'company_phone', '735114406');
    _addressCtrl.text = await _getSetting(db, 'company_address', 'صنعاء - اليمن');
    _taxNoCtrl.text = await _getSetting(db, 'tax_number', '');
    _footerCtrl.text = await _getSetting(db, 'receipt_footer', 'شكراً لتعاملكم معنا');
    _taxRateCtrl.text = await _getSetting(db, 'tax_rate', '0');

    final sec = await _getSetting(db, 'sector', _sectors.first);
    _sector = _sectors.contains(sec) ? sec : _sectors.first;

    _defaultCurrency = await _getSetting(db, 'default_currency', 'USD');
    _printerPaper = await _getSetting(db, 'printer_paper', '80mm');
    _autoBackupEnabled = (await _getSetting(db, 'auto_backup_enabled', '1')) == '1';
    _autoBackupFreq = await _getSetting(db, 'auto_backup_freq', 'يومياً');
    _maxBackupsKeep = int.tryParse(await _getSetting(db, 'max_backups_keep', '10')) ?? 10;
    _protectDbWithPin = (await _getSetting(db, 'protect_db_pin', '0')) == '1';
    _savedPin = await _getSetting(db, 'db_admin_pin', '1234');

    final backups = await db.query('backup_history', orderBy: 'id DESC', limit: 60);

    final tables = [
      'items',
      'invoices',
      'purchase_invoices',
      'treasury_accounts',
      'treasury_vouchers',
      'erp_users',
    ];
    final Map<String, int> counts = {};
    for (final t in tables) {
      try {
        final r = await db.rawQuery('SELECT COUNT(*) as c FROM $t');
        counts[t] = (r.first['c'] as int?) ?? 0;
      } catch (_) {
        counts[t] = 0;
      }
    }

    if (!mounted) return;
    setState(() {
      _backups = backups;
      _tableCounts = counts;
      _loading = false;
    });
  }

  Future<void> _saveSettings() async {
    setState(() => _busy = true);
    final db = await DbHelper.instance.database;

    await _setSetting(db, 'company_name', _companyCtrl.text.trim());
    await _setSetting(db, 'company_phone', _phoneCtrl.text.trim());
    await _setSetting(db, 'company_address', _addressCtrl.text.trim());
    await _setSetting(db, 'tax_number', _taxNoCtrl.text.trim());
    await _setSetting(db, 'receipt_footer', _footerCtrl.text.trim());
    await _setSetting(db, 'tax_rate', _taxRateCtrl.text.trim().isEmpty ? '0' : _taxRateCtrl.text.trim());
    await _setSetting(db, 'sector', _sector);
    await _setSetting(db, 'default_currency', _defaultCurrency);
    await _setSetting(db, 'printer_paper', _printerPaper);
    await _setSetting(db, 'auto_backup_enabled', _autoBackupEnabled ? '1' : '0');
    await _setSetting(db, 'auto_backup_freq', _autoBackupFreq);
    await _setSetting(db, 'max_backups_keep', '$_maxBackupsKeep');
    await _setSetting(db, 'protect_db_pin', _protectDbWithPin ? '1' : '0');
    if (_pinCtrl.text.trim().length >= 4) {
      _savedPin = _pinCtrl.text.trim();
      await _setSetting(db, 'db_admin_pin', _savedPin);
      _pinCtrl.clear();
    }

    await _pruneOldBackups(db);
    if (!mounted) return;
    setState(() => _busy = false);
    _showMsg('تم حفظ جميع الإعدادات بنجاح', AppTheme.successGreen);
  }

  Future<void> _pruneOldBackups(dynamic db) async {
    try {
      final all = await db.query('backup_history', orderBy: 'id DESC');
      if (all.length <= _maxBackupsKeep) return;
      for (int i = _maxBackupsKeep; i < all.length; i++) {
        final row = all[i];
        final f = File('${row['file_path']}');
        if (await f.exists()) {
          await f.delete();
        }
        await db.delete('backup_history', where: 'id = ?', whereArgs: [row['id']]);
      }
    } catch (_) {}
  }

  Future<bool> _verifyPinIfNeeded() async {
    if (!_protectDbWithPin) return true;
    final ctrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: AppTheme.isDark ? AppTheme.darkSurface : Colors.white,
          title: const Text('أدخل رمز حماية قاعدة البيانات'),
          content: TextField(
            controller: ctrl,
            obscureText: true,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'رمز PIN للمدير'),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.white),
              onPressed: () => Navigator.pop(ctx, ctrl.text.trim() == _savedPin),
              child: const Text('تأكيد'),
            ),
          ],
        ),
      ),
    );
    ctrl.dispose();
    if (ok != true) {
      _showMsg('رمز الحماية غير صحيح أو تم الإلغاء', AppTheme.dangerRed);
      return false;
    }
    return true;
  }

  Future<void> _createBackup({String kind = 'يدوي'}) async {
    setState(() => _busy = true);
    try {
      final src = File(_dbPath);
      if (!await src.exists()) {
        _showMsg('ملف قاعدة البيانات غير موجود', AppTheme.dangerRed);
        return;
      }

      final backupDir = Directory('${src.parent.path}${Platform.pathSeparator}backups');
      if (!await backupDir.exists()) {
        await backupDir.create(recursive: true);
      }

      final now = DateTime.now();
      final stamp =
          '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}${now.second.toString().padLeft(2, '0')}';
      final fileName = 'onyx_backup_$stamp.db';
      final dstPath = '${backupDir.path}${Platform.pathSeparator}$fileName';

      await src.copy(dstPath);
      final sizeKb = (await File(dstPath).length()) / 1024.0;
      final dateStr = '${now.day}/${now.month}/${now.year} ${now.hour}:${now.minute.toString().padLeft(2, '0')}';

      final db = await DbHelper.instance.database;
      await db.insert('backup_history', {
        'file_name': fileName,
        'file_path': dstPath,
        'size_kb': sizeKb,
        'kind': kind,
        'created_at': dateStr,
      });

      await _pruneOldBackups(db);
      await _initAndLoad();
      _showMsg('تم إنشاء نسخة احتياطية بنجاح ($fileName)', AppTheme.successGreen);
    } catch (e) {
      _showMsg('فشل إنشاء النسخة الاحتياطية: $e', AppTheme.dangerRed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restoreBackup(Map<String, dynamic> row) async {
    if (!await _verifyPinIfNeeded()) return;
    final path = '${row['file_path']}';
    final file = File(path);
    if (!await file.exists()) {
      _showMsg('ملف النسخة الاحتياطية غير موجود على الجهاز', AppTheme.dangerRed);
      return;
    }

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: AppTheme.isDark ? AppTheme.darkSurface : Colors.white,
          title: const Text('تأكيد الاستعادة الآمنة'),
          content: Text('سيتم أخذ نسخة أمان حالية أولاً ثم استعادة (${row['file_name']}). هل تريد المتابعة؟'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: AppTheme.accentGold, foregroundColor: Colors.black),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('استعادة الآن'),
            ),
          ],
        ),
      ),
    );
    if (confirm != true) return;

    setState(() => _busy = true);
    try {
      await _createBackup(kind: 'قبل الاستعادة');
      await file.copy(_dbPath);
      await _initAndLoad();
      _showMsg('تمت استعادة النسخة الاحتياطية بنجاح، يُفضل إعادة تشغيل التطبيق', AppTheme.successGreen);
    } catch (e) {
      _showMsg('فشل الاستعادة: $e', AppTheme.dangerRed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteBackup(Map<String, dynamic> row) async {
    if (!await _verifyPinIfNeeded()) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: AppTheme.isDark ? AppTheme.darkSurface : Colors.white,
          title: const Text('تأكيد حذف النسخة'),
          content: Text('هل أنت متأكد من حذف (${row['file_name']}) نهائياً؟'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: AppTheme.dangerRed, foregroundColor: Colors.white),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('حذف'),
            ),
          ],
        ),
      ),
    );
    if (confirm != true) return;

    try {
      final f = File('${row['file_path']}');
      if (await f.exists()) await f.delete();
      final db = await DbHelper.instance.database;
      await db.delete('backup_history', where: 'id = ?', whereArgs: [row['id']]);
      await _initAndLoad();
      _showMsg('تم حذف النسخة الاحتياطية', AppTheme.primaryTeal);
    } catch (_) {
      _showMsg('تعذر حذف ملف النسخة', AppTheme.dangerRed);
    }
  }

  Future<void> _checkDbIntegrity() async {
    setState(() => _busy = true);
    try {
      final db = await DbHelper.instance.database;
      final res = await db.rawQuery('PRAGMA integrity_check');
      final val = res.isNotEmpty ? '${res.first.values.first}' : 'unknown';
      if (!mounted) return;
      setState(() {
        _integrityStatus = val.toLowerCase() == 'ok' ? 'سليمة 100% (OK)' : 'تنبيه: $val';
      });
      _showMsg(
        'نتيجة فحص قاعدة البيانات: $_integrityStatus',
        val.toLowerCase() == 'ok' ? AppTheme.successGreen : AppTheme.dangerRed,
      );
    } catch (e) {
      _showMsg('خطأ أثناء الفحص: $e', AppTheme.dangerRed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _vacuumDb() async {
    setState(() => _busy = true);
    try {
      final db = await DbHelper.instance.database;
      await db.execute('VACUUM');
      await _initAndLoad();
      _showMsg('تم ضغط وتحسين قاعدة البيانات بنجاح', AppTheme.successGreen);
    } catch (e) {
      _showMsg('تعذر تحسين القاعدة: $e', AppTheme.dangerRed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showMsg(String text, Color color) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(backgroundColor: color, content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDark;
    final isWide = MediaQuery.of(context).size.width >= 950;
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final surfaceColor = isDark ? AppTheme.darkSurface : Colors.white;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;

    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 60),
        child: Center(child: CircularProgressIndicator()),
      );
    }

    final sizeKb = (_dbSizeBytes / 1024.0).toStringAsFixed(1);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 10,
          runSpacing: 10,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'الإعدادات والنسخ الاحتياطي',
                  style: TextStyle(fontSize: isWide ? 20 : 17.5, fontWeight: FontWeight.w800, color: titleColor),
                ),
                Text(
                  'بيانات المنشأة • النسخ الاحتياطي التلقائي • حماية قاعدة البيانات',
                  style: TextStyle(fontSize: 11.5, color: mutedColor),
                ),
              ],
            ),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(backgroundColor: AppTheme.successGreen, foregroundColor: Colors.white),
              onPressed: _busy ? null : () => _createBackup(kind: 'يدوي'),
              icon: const Icon(Icons.backup_rounded, size: 18),
              label: const Text('نسخة احتياطية الآن', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        ),
        const SizedBox(height: 14),
        GridView.count(
          crossAxisCount: isWide ? 4 : 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: isWide ? 2.15 : 1.5,
          children: [
            _statCard('حجم القاعدة', '$sizeKb KB', Icons.storage_rounded, AppTheme.primaryTeal, isDark, isWide),
            _statCard('النسخ المحفوظة', '${_backups.length}', Icons.save_rounded, AppTheme.successGreen, isDark, isWide),
            _statCard('النسخ التلقائي', _autoBackupEnabled ? _autoBackupFreq : 'معطل', Icons.autorenew_rounded, AppTheme.accentGold, isDark, isWide),
            _statCard('حماية القاعدة', _protectDbWithPin ? 'مفعّلة (PIN)' : 'غير مقفلة', Icons.lock_rounded, _protectDbWithPin ? AppTheme.brightTeal : AppTheme.dangerRed, isDark, isWide),
          ],
        ),
        const SizedBox(height: 14),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(color: surfaceColor, borderRadius: BorderRadius.circular(12), border: Border.all(color: borderColor)),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _tabPill('إعدادات المنشأة', Icons.storefront_rounded, 0, isDark),
                _tabPill('النسخ والحماية', Icons.shield_rounded, 1, isDark),
                _tabPill('سجل النسخ والصيانة', Icons.history_rounded, 2, isDark),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        if (_activeTab == 0)
          _buildCompanySettingsTab(isDark, isWide)
        else if (_activeTab == 1)
          _buildBackupSecurityTab(isDark, isWide)
        else
          _buildBackupHistoryTab(isDark, isWide),
      ],
    );
  }

  Widget _buildCompanySettingsTab(bool isDark, bool isWide) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final surfaceColor = isDark ? AppTheme.darkSurface : Colors.white;

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(isWide ? 18 : 14),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('البيانات الأساسية وإعدادات الفاتورة', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: titleColor)),
          const Divider(height: 20),
          TextField(controller: _companyCtrl, decoration: const InputDecoration(labelText: 'اسم المنشأة / المتجر', prefixIcon: Icon(Icons.business_rounded))),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(child: TextField(controller: _phoneCtrl, decoration: const InputDecoration(labelText: 'رقم الهاتف', prefixIcon: Icon(Icons.phone_rounded)))),
              const SizedBox(width: 10),
              Expanded(child: TextField(controller: _taxNoCtrl, decoration: const InputDecoration(labelText: 'الرقم الضريبي (اختياري)'))),
            ],
          ),
          const SizedBox(height: 10),
          TextField(controller: _addressCtrl, decoration: const InputDecoration(labelText: 'العنوان', prefixIcon: Icon(Icons.location_on_outlined))),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            value: _sector,
            isExpanded: true,
            dropdownColor: surfaceColor,
            decoration: const InputDecoration(labelText: 'القطاع التجاري للنظام', prefixIcon: Icon(Icons.category_rounded)),
            items: _sectors.map((s) => DropdownMenuItem<String>(value: s, child: Text(s))).toList(),
            onChanged: (v) => setState(() => _sector = v ?? _sector),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  value: _defaultCurrency,
                  dropdownColor: surfaceColor,
                  decoration: const InputDecoration(labelText: 'العملة الافتراضية'),
                  items: const [
                    DropdownMenuItem(value: 'USD', child: Text('دولار USD')),
                    DropdownMenuItem(value: 'YER', child: Text('ريال يمني YER')),
                    DropdownMenuItem(value: 'SAR', child: Text('ريال سعودي SAR')),
                  ],
                  onChanged: (v) => setState(() => _defaultCurrency = v ?? 'USD'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: DropdownButtonFormField<String>(
                  value: _printerPaper,
                  dropdownColor: surfaceColor,
                  decoration: const InputDecoration(labelText: 'مقاس الطباعة الحرارية'),
                  items: const [
                    DropdownMenuItem(value: '80mm', child: Text('حراري 80mm')),
                    DropdownMenuItem(value: '58mm', child: Text('حراري 58mm')),
                    DropdownMenuItem(value: 'A4', child: Text('رسمي A4')),
                  ],
                  onChanged: (v) => setState(() => _printerPaper = v ?? '80mm'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _taxRateCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'نسبة الضريبة (%)'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: TextField(controller: _footerCtrl, decoration: const InputDecoration(labelText: 'رسالة تذييل الفاتورة')),
              ),
            ],
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(vertical: 12)),
              onPressed: _busy ? null : _saveSettings,
              icon: const Icon(Icons.save_rounded, size: 18),
              label: const Text('حفظ إعدادات المنشأة', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBackupSecurityTab(bool isDark, bool isWide) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final innerBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;
    final surfaceColor = isDark ? AppTheme.darkSurface : Colors.white;

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(isWide ? 18 : 14),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('النسخ الاحتياطي التلقائي وحماية قاعدة البيانات', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: titleColor)),
          const Divider(height: 20),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(color: innerBg, borderRadius: BorderRadius.circular(12), border: Border.all(color: borderColor)),
            child: SwitchListTile(
              contentPadding: EdgeInsets.zero,
              activeColor: AppTheme.successGreen,
              title: Text('تفعيل النسخ الاحتياطي التلقائي', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: titleColor)),
              subtitle: Text('حفظ نسخة تلقائية من SQLite لتفادي فقدان البيانات', style: TextStyle(fontSize: 11, color: mutedColor)),
              value: _autoBackupEnabled,
              onChanged: (v) => setState(() => _autoBackupEnabled = v),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  value: _autoBackupFreq,
                  dropdownColor: surfaceColor,
                  decoration: const InputDecoration(labelText: 'تكرار النسخ التلقائي'),
                  items: const [
                    DropdownMenuItem(value: 'يومياً', child: Text('يومياً')),
                    DropdownMenuItem(value: 'أسبوعياً', child: Text('أسبوعياً')),
                    DropdownMenuItem(value: 'عند الإغلاق', child: Text('عند الإغلاق')),
                  ],
                  onChanged: (v) => setState(() => _autoBackupFreq = v ?? 'يومياً'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: DropdownButtonFormField<int>(
                  value: _maxBackupsKeep,
                  dropdownColor: surfaceColor,
                  decoration: const InputDecoration(labelText: 'الاحتفاظ بآخر (نسخ)'),
                  items: const [
                    DropdownMenuItem(value: 5, child: Text('5 نسخ')),
                    DropdownMenuItem(value: 10, child: Text('10 نسخ')),
                    DropdownMenuItem(value: 30, child: Text('30 نسخة')),
                  ],
                  onChanged: (v) => setState(() => _maxBackupsKeep = v ?? 10),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(color: innerBg, borderRadius: BorderRadius.circular(12), border: Border.all(color: borderColor)),
            child: SwitchListTile(
              contentPadding: EdgeInsets.zero,
              activeColor: AppTheme.accentGold,
              title: Text('قفل عمليات الاستعادة والحذف برمز PIN', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: titleColor)),
              subtitle: Text('حماية إضافية تمنع استبدال أو حذف قاعدة البيانات بدون رمز المدير', style: TextStyle(fontSize: 11, color: mutedColor)),
              value: _protectDbWithPin,
              onChanged: (v) => setState(() => _protectDbWithPin = v),
            ),
          ),
          if (_protectDbWithPin) ...[
            const SizedBox(height: 10),
            TextField(
              controller: _pinCtrl,
              obscureText: true,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'تغيير رمز الحماية (4 أرقام على الأقل)',
                prefixIcon: Icon(Icons.pin_rounded),
              ),
            ),
          ],
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(vertical: 12)),
              onPressed: _busy ? null : _saveSettings,
              icon: const Icon(Icons.verified_user_rounded, size: 18),
              label: const Text('حفظ إعدادات الحماية والنسخ التلقائي', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBackupHistoryTab(bool isDark, bool isWide) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final innerBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;
    final accentIcon = isDark ? AppTheme.lightGold : AppTheme.primaryTeal;

    return Column(
      children: [
        Container(
          width: double.infinity,
          padding: EdgeInsets.all(isWide ? 16 : 12),
          decoration: AppTheme.cardDecoration(dark: isDark),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('أدوات صيانة وفحص سلامة قاعدة البيانات', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.bold, color: titleColor)),
              const SizedBox(height: 6),
              Text('الحالة: $_integrityStatus  •  المسار: $_dbPath', style: TextStyle(fontSize: 10.5, color: mutedColor)),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.white),
                    onPressed: _busy ? null : _checkDbIntegrity,
                    icon: const Icon(Icons.health_and_safety_rounded, size: 17),
                    label: const Text('فحص سلامة القاعدة'),
                  ),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(foregroundColor: accentIcon),
                    onPressed: _busy ? null : _vacuumDb,
                    icon: const Icon(Icons.cleaning_services_rounded, size: 17),
                    label: const Text('تحسين وضغط المساحة (VACUUM)'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: _tableCounts.entries
                    .map(
                      (e) => Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(color: innerBg, borderRadius: BorderRadius.circular(8), border: Border.all(color: borderColor)),
                        child: Text('${e.key}: ${e.value}', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: mutedColor)),
                      ),
                    )
                    .toList(),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Container(
          width: double.infinity,
          padding: EdgeInsets.all(isWide ? 16 : 12),
          decoration: AppTheme.cardDecoration(dark: isDark),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('سجل النسخ الاحتياطية (${_backups.length})', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.bold, color: titleColor)),
              const SizedBox(height: 10),
              if (_backups.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 26),
                  child: Center(child: Text('لا توجد نسخ احتياطية محفوظة بعد', style: TextStyle(color: mutedColor))),
                )
              else
                ..._backups.map((b) {
                  final kb = (b['size_kb'] as num?)?.toDouble() ?? 0.0;
                  return Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(color: innerBg, borderRadius: BorderRadius.circular(12), border: Border.all(color: borderColor)),
                    child: Row(
                      children: [
                        const CircleAvatar(
                          radius: 17,
                          backgroundColor: Colors.teal,
                          child: Icon(Icons.storage_rounded, color: Colors.white, size: 17),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('${b['file_name']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5, color: titleColor)),
                              Text('${b['kind']} • ${kb.toStringAsFixed(1)} KB • ${b['created_at']}', style: TextStyle(fontSize: 10.5, color: mutedColor)),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'استعادة آمنة',
                          icon: const Icon(Icons.restore_rounded, color: AppTheme.accentGold),
                          onPressed: _busy ? null : () => _restoreBackup(b),
                        ),
                        IconButton(
                          tooltip: 'حذف النسخة',
                          icon: const Icon(Icons.delete_outline_rounded, color: AppTheme.dangerRed),
                          onPressed: _busy ? null : () => _deleteBackup(b),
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

  Widget _statCard(String title, String value, IconData icon, Color color, bool isDark, bool isWide) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;

    return Container(
      padding: EdgeInsets.all(isWide ? 14 : 10),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Row(
        children: [
          Container(
            padding: EdgeInsets.all(isWide ? 10 : 8),
            decoration: BoxDecoration(color: color.withOpacity(isDark ? 0.22 : 0.12), borderRadius: BorderRadius.circular(12)),
            child: Icon(icon, color: color, size: isWide ? 22 : 19),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: isWide ? 11 : 10, color: mutedColor, fontWeight: FontWeight.bold)),
                const SizedBox(height: 2),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text(value, style: TextStyle(fontSize: isWide ? 17 : 15, fontWeight: FontWeight.w800, color: titleColor)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _tabPill(String label, IconData icon, int index, bool isDark) {
    final active = _activeTab == index;
    final inactiveColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;

    return InkWell(
      onTap: () => setState(() => _activeTab = index),
      borderRadius: BorderRadius.circular(10),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(gradient: active ? AppTheme.tealGradient : null, borderRadius: BorderRadius.circular(10)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: active ? AppTheme.lightGold : inactiveColor),
            const SizedBox(width: 5),
            Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: active ? Colors.white : inactiveColor)),
          ],
        ),
      ),
    );
  }
}
