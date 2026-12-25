import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart' show DatabaseExecutor;
import '../database/db_helper.dart';
import '../theme/app_theme.dart';

typedef _JsonMap = Map<String, dynamic>;
typedef _StringMap = Map<String, String>;
typedef _SqlRow = Map<String, Object?>;
typedef _ColumnSet = Set<String>;
typedef _MapList = List<_JsonMap>;

Color _tint(Color color, double opacity) {
  final alpha = (opacity * 255).round().clamp(0, 255);
  return color.withAlpha(alpha);
}

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _companyNameCtrl = TextEditingController();
  final _companyPhoneCtrl = TextEditingController();
  final _companyAddressCtrl = TextEditingController();
  final _taxNumberCtrl = TextEditingController();
  final _taxRateCtrl = TextEditingController(text: '0');
  final _invoiceHeaderCtrl = TextEditingController();
  final _invoiceFooterCtrl = TextEditingController();
  final _printCopiesCtrl = TextEditingController(text: '1');
  final _backupNoteCtrl = TextEditingController();

  static pw.Font? _pdfRegularFont;
  static pw.Font? _pdfBoldFont;
  static bool _pdfFontsChecked = false;
  static final RegExp _arabicRegex = RegExp(r'[\u0600-\u06FF]');

  int _activeTab = 0; // 0: المنشأة، 1: المظهر والطباعة، 2: النسخ الاحتياطي، 3: قاعدة البيانات
  bool _loading = true;
  bool _saving = false;
  bool _busyDb = false;

  String _currency = 'USD';
  String _paperSize = '80mm';
  String _labelSize = '58x34mm';
  bool _isDarkMode = false;
  bool _showBarcode = true;
  bool _autoPrintSale = false;
  bool _autoBackup = true;

  String _dbPath = '';
  String _backupDirPath = '';
  int _dbSizeBytes = 0;
  String _integrityStatus = 'لم يتم الفحص بعد';

  List<_JsonMap> _backups = [];
  _JsonMap _tableCounts = {};

  static const String _prefPrefix = 'onyx_';

  static const List<String> _currencies = [
    'USD',
    'YER',
    'SAR',
    'AED',
    'EGP',
    'OMR',
  ];

  static const List<String> _paperSizes = [
    '80mm',
    '58mm',
    'A4',
  ];

  static const List<String> _labelSizes = [
    '58x34mm',
    '50x25mm',
    '40x30mm',
  ];

  static const List<String> _knownTables = [
    'items',
    'invoices',
    'invoice_items',
    'erp_users',
    'warehouses',
    'stock_adjustments',
    'stock_transfers',
    'treasury_accounts',
    'treasury_vouchers',
    'treasury_checks',
    'treasury_closures',
  ];

  @override
  void initState() {
    super.initState();
    _isDarkMode = AppTheme.themeModeNotifier.value == ThemeMode.dark;
    _loadAll();
  }

  @override
  void dispose() {
    _companyNameCtrl.dispose();
    _companyPhoneCtrl.dispose();
    _companyAddressCtrl.dispose();
    _taxNumberCtrl.dispose();
    _taxRateCtrl.dispose();
    _invoiceHeaderCtrl.dispose();
    _invoiceFooterCtrl.dispose();
    _printCopiesCtrl.dispose();
    _backupNoteCtrl.dispose();
    super.dispose();
  }

  static Future<void> _loadPdfFontsIfAvailable() async {
    if (_pdfFontsChecked) return;
    _pdfFontsChecked = true;

    try {
      final regData = await rootBundle.load('assets/fonts/Cairo-Regular.ttf');
      _pdfRegularFont = pw.Font.ttf(regData);
    } catch (_) {
      _pdfRegularFont = null;
    }

    try {
      final boldData = await rootBundle.load('assets/fonts/Cairo-Bold.ttf');
      _pdfBoldFont = pw.Font.ttf(boldData);
    } catch (_) {
      _pdfBoldFont = _pdfRegularFont;
    }
  }

  static pw.TextDirection _textDir(
    String text, {
    required bool hasArabicFont,
  }) {
    if (hasArabicFont && _arabicRegex.hasMatch(text)) {
      return pw.TextDirection.rtl;
    }
    return pw.TextDirection.ltr;
  }

  String _pathKey(String rawPath) {
    final normalized = p.normalize(p.absolute(rawPath));
    return Platform.isWindows ? normalized.toLowerCase() : normalized;
  }

  _JsonMap _toMap(dynamic raw) {
    if (raw is Map) {
      return _JsonMap.from(raw);
    }
    return {};
  }

  int _toInt(dynamic value) {
    if (value == null) return 0;
    if (value is num) return value.toInt();
    return int.tryParse('$value'.trim()) ?? 0;
  }

  bool _toBool(String? value, bool fallback) {
    if (value == null || value.trim().isEmpty) return fallback;
    final norm = value.trim().toLowerCase();
    return norm == '1' || norm == 'true' || norm == 'yes';
  }

  String _formatNow() {
    final now = DateTime.now();
    final m = now.month.toString().padLeft(2, '0');
    final d = now.day.toString().padLeft(2, '0');
    final h = now.hour.toString().padLeft(2, '0');
    final min = now.minute.toString().padLeft(2, '0');
    return '${now.year}-$m-$d $h:$min';
  }

  String _timestampForFile() {
    final now = DateTime.now();
    final m = now.month.toString().padLeft(2, '0');
    final d = now.day.toString().padLeft(2, '0');
    final h = now.hour.toString().padLeft(2, '0');
    final min = now.minute.toString().padLeft(2, '0');
    final s = now.second.toString().padLeft(2, '0');
    return '${now.year}$m${d}_$h$min$s';
  }

  String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  String _pdfSafeText(String raw, String fallback) {
    final cleaned = raw.replaceAll(RegExp(r'[^\x20-\x7E]'), '').trim();
    return cleaned.isEmpty ? fallback : cleaned;
  }

  bool _isValidSqliteHeader(List<int> bytes) {
    if (bytes.length < 16) return false;
    const expected = 'SQLite format 3';
    for (int i = 0; i < expected.length; i++) {
      if (bytes[i] != expected.codeUnitAt(i)) return false;
    }
    return bytes[15] == 0;
  }

  String _tableLabel(String tableName) {
    switch (tableName) {
      case 'items':
        return 'الأصناف';
      case 'invoices':
        return 'الفواتير';
      case 'invoice_items':
        return 'بنود الفواتير';
      case 'erp_users':
        return 'المستخدمون';
      case 'warehouses':
        return 'المستودعات';
      case 'stock_adjustments':
        return 'تسويات الجرد';
      case 'stock_transfers':
        return 'التحويلات المخزنية';
      case 'treasury_accounts':
        return 'الخزائن والبنوك';
      case 'treasury_vouchers':
        return 'السندات المالية';
      case 'treasury_checks':
        return 'الشيكات';
      case 'treasury_closures':
        return 'إقفالات الصندوق';
      default:
        return tableName;
    }
  }

  Future<void> _ensureSettingsTables(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS app_settings (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL DEFAULT ''
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS backup_history (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        file_name TEXT NOT NULL,
        file_path TEXT UNIQUE NOT NULL,
        size_bytes INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL,
        note TEXT DEFAULT ''
      )
    ''');
  }

  Future<Directory> _resolveBackupDir() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docs.path, 'onyx_nebras_backups'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<_ColumnSet> _getTableColumns(
    DatabaseExecutor db,
    String tableName,
  ) async {
    final _ColumnSet cols = {};
    try {
      final rows = await db.rawQuery('PRAGMA table_info($tableName)');
      for (final r in rows) {
        final col = '${_toMap(r)['name'] ?? ''}'.trim();
        if (col.isNotEmpty) cols.add(col);
      }
    } catch (_) {
      return cols;
    }
    return cols;
  }

  Future<_StringMap> _readSettingsValues(DatabaseExecutor db) async {
    final _StringMap data = {};

    try {
      final prefs = await SharedPreferences.getInstance();
      for (final k in prefs.getKeys()) {
        if (k.startsWith(_prefPrefix)) {
          final cleanKey = k.substring(_prefPrefix.length);
          final rawVal = prefs.get(k);
          if (rawVal != null) {
            data[cleanKey] = '$rawVal';
          }
        }
      }
    } catch (_) {
      // تجاهل أخطاء التفضيلات المحلية عند التهيئة
    }

    try {
      final existing = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='table' AND name='settings'",
      );
      if (existing.isNotEmpty) {
        final cols = await _getTableColumns(db, 'settings');
        final keyCol =
            cols.contains('key') ? 'key' : (cols.contains('k') ? 'k' : '');
        final valCol =
            cols.contains('value') ? 'value' : (cols.contains('v') ? 'v' : '');
        if (keyCol.isNotEmpty && valCol.isNotEmpty) {
          final rows = await db.query('settings');
          for (final r in rows) {
            final m = _toMap(r);
            final k = '${m[keyCol] ?? ''}'.trim();
            if (k.isNotEmpty) {
              data[k] = '${m[valCol] ?? ''}';
            }
          }
        }
      }
    } catch (_) {
      // متابعة القراءة من جدول app_settings
    }

    try {
      final rows = await db.query('app_settings');
      for (final r in rows) {
        final m = _toMap(r);
        final k = '${m['key'] ?? ''}'.trim();
        if (k.isNotEmpty) {
          data[k] = '${m['value'] ?? ''}';
        }
      }
    } catch (_) {
      return data;
    }

    return data;
  }

  Future<_MapList> _loadBackupsList(
    DatabaseExecutor db,
    Directory backupDir,
  ) async {
    final _JsonMap byPath = {};

    try {
      final rows = await db.query('backup_history', orderBy: 'id DESC');
      for (final r in rows) {
        final m = _toMap(r);
        final pathStr = '${m['file_path'] ?? ''}'.trim();
        if (pathStr.isEmpty) continue;
        final f = File(pathStr);
        final exists = await f.exists();
        int size = _toInt(m['size_bytes']);
        if (exists) {
          size = await f.length();
        }
        final _JsonMap entry = {
          'id': m['id'],
          'file_name': '${m['file_name'] ?? p.basename(pathStr)}',
          'file_path': pathStr,
          'size_bytes': size,
          'created_at': '${m['created_at'] ?? ''}',
          'note': '${m['note'] ?? ''}',
          'exists': exists,
        };
        byPath[_pathKey(pathStr)] = entry;
      }
    } catch (_) {
      // الاستمرار بمسح المجلد الفعلي
    }

    try {
      if (await backupDir.exists()) {
        final entities = await backupDir.list().toList();
        for (final entity in entities) {
          if (entity is! File) continue;
          final name = p.basename(entity.path);
          if (!name.toLowerCase().endsWith('.db')) continue;
          final key = _pathKey(entity.path);
          if (byPath.containsKey(key)) continue;
          final stat = await entity.stat();
          final dt = stat.modified;
          final mStr = dt.month.toString().padLeft(2, '0');
          final dStr = dt.day.toString().padLeft(2, '0');
          final hStr = dt.hour.toString().padLeft(2, '0');
          final minStr = dt.minute.toString().padLeft(2, '0');
          final _JsonMap extra = {
            'id': null,
            'file_name': name,
            'file_path': entity.path,
            'size_bytes': stat.size,
            'created_at': '${dt.year}-$mStr-$dStr $hStr:$minStr',
            'note': 'ملف نسخة محفوظ في المجلد',
            'exists': true,
          };
          byPath[key] = extra;
        }
      }
    } catch (_) {
      // تجاهل أخطاء قراءة المجلد
    }

    final _MapList list = [];
    for (final val in byPath.values) {
      list.add(_toMap(val));
    }
    list.sort((a, b) => '${b['created_at']}'.compareTo('${a['created_at']}'));
    return list;
  }

  Future<_JsonMap> _loadTableCounts(DatabaseExecutor db) async {
    final _JsonMap counts = {};
    for (final tbl in _knownTables) {
      try {
        final check = await db.rawQuery(
          "SELECT name FROM sqlite_master WHERE type='table' AND name=?",
          [tbl],
        );
        if (check.isEmpty) continue;
        final res = await db.rawQuery('SELECT COUNT(*) as c FROM $tbl');
        final c = res.isEmpty ? 0 : _toInt(_toMap(res.first)['c']);
        counts[tbl] = c;
      } catch (_) {
        continue;
      }
    }
    return counts;
  }

  Future<void> _loadAll() async {
    try {
      final db = await DbHelper.instance.database;
      await _ensureSettingsTables(db);

      final dbPath = db.path;
      int dbBytes = 0;
      if (dbPath.isNotEmpty) {
        final f = File(dbPath);
        if (await f.exists()) {
          dbBytes = await f.length();
        }
      }

      final backupDir = await _resolveBackupDir();
      final cfg = await _readSettingsValues(db);
      final backups = await _loadBackupsList(db, backupDir);
      final counts = await _loadTableCounts(db);

      if (!mounted) return;
      setState(() {
        _companyNameCtrl.text = cfg['company_name'] ?? 'أونكس نبراس للتجارة';
        _companyPhoneCtrl.text = cfg['company_phone'] ?? '';
        _companyAddressCtrl.text = cfg['company_address'] ?? '';
        _taxNumberCtrl.text = cfg['tax_number'] ?? '';
        _taxRateCtrl.text = cfg['tax_rate'] ?? '0';
        _invoiceHeaderCtrl.text =
            cfg['invoice_header'] ?? 'أهلاً بكم في أونكس نبراس ERP';
        _invoiceFooterCtrl.text =
            cfg['invoice_footer'] ?? 'شكراً لتعاملكم معنا';
        _printCopiesCtrl.text = cfg['print_copies'] ?? '1';

        final cur = cfg['currency'] ?? 'USD';
        _currency = _currencies.contains(cur) ? cur : _currencies.first;

        final ps = cfg['paper_size'] ?? '80mm';
        _paperSize = _paperSizes.contains(ps) ? ps : _paperSizes.first;

        final ls = cfg['label_size'] ?? '58x34mm';
        _labelSize = _labelSizes.contains(ls) ? ls : _labelSizes.first;

        if (cfg.containsKey('dark_mode')) {
          _isDarkMode = _toBool(cfg['dark_mode'], AppTheme.isDark);
        } else {
          _isDarkMode = AppTheme.themeModeNotifier.value == ThemeMode.dark;
        }
        _showBarcode = _toBool(cfg['show_barcode'], true);
        _autoPrintSale = _toBool(cfg['auto_print_sale'], false);
        _autoBackup = _toBool(cfg['auto_backup'], true);

        _dbPath = dbPath;
        _backupDirPath = backupDir.path;
        _dbSizeBytes = dbBytes;
        _backups = backups;
        _tableCounts = counts;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      _showSnack('تعذر تحميل الإعدادات: $e', isError: true);
    }
  }

  Future<void> _saveSettings() async {
    final taxRate = double.tryParse(_taxRateCtrl.text.trim());
    if (taxRate == null || taxRate < 0 || taxRate > 100) {
      _showSnack('أدخل نسبة ضريبة صحيحة بين 0 و 100', isError: true);
      return;
    }

    final copies = int.tryParse(_printCopiesCtrl.text.trim());
    if (copies == null || copies < 1 || copies > 20) {
      _showSnack('أدخل عدد نسخ طباعة بين 1 و 20', isError: true);
      return;
    }

    final _StringMap payload = {
      'company_name': _companyNameCtrl.text.trim().isEmpty
          ? 'أونكس نبراس للتجارة'
          : _companyNameCtrl.text.trim(),
      'company_phone': _companyPhoneCtrl.text.trim(),
      'company_address': _companyAddressCtrl.text.trim(),
      'tax_number': _taxNumberCtrl.text.trim(),
      'currency': _currency,
      'tax_rate':
          taxRate.toStringAsFixed(taxRate == taxRate.roundToDouble() ? 0 : 2),
      'invoice_header': _invoiceHeaderCtrl.text.trim(),
      'invoice_footer': _invoiceFooterCtrl.text.trim(),
      'paper_size': _paperSize,
      'label_size': _labelSize,
      'print_copies': '$copies',
      'dark_mode': _isDarkMode ? '1' : '0',
      'show_barcode': _showBarcode ? '1' : '0',
      'auto_print_sale': _autoPrintSale ? '1' : '0',
      'auto_backup': _autoBackup ? '1' : '0',
    };

    setState(() => _saving = true);

    try {
      final prefs = await SharedPreferences.getInstance();
      for (final entry in payload.entries) {
        await prefs.setString('$_prefPrefix${entry.key}', entry.value);
      }

      final db = await DbHelper.instance.database;
      await _ensureSettingsTables(db);
      await db.transaction((txn) async {
        for (final entry in payload.entries) {
          final _SqlRow row = {
            'key': entry.key,
            'value': entry.value,
          };
          await txn.rawInsert(
            'INSERT OR REPLACE INTO app_settings (key, value) VALUES (?, ?)',
            [row['key'], row['value']],
          );
        }
      });

      try {
        await DbHelper.instance.saveSettingsMap(payload);
      } catch (_) {
        try {
          await DbHelper.instance.saveSettingsMap({
            'dark_mode': _isDarkMode ? '1' : '0',
          });
        } catch (_) {
          // تم الحفظ بالفعل في SharedPreferences وجدول app_settings
        }
      }

      AppTheme.themeModeNotifier.value =
          _isDarkMode ? ThemeMode.dark : ThemeMode.light;

      if (!mounted) return;
      setState(() => _saving = false);
      _showSnack('تم حفظ جميع الإعدادات بنجاح');
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      _showSnack('تعذر حفظ الإعدادات: $e', isError: true);
    }
  }

  Future<void> _toggleDarkModeImmediate(bool nextDark) async {
    setState(() => _isDarkMode = nextDark);
    AppTheme.themeModeNotifier.value =
        nextDark ? ThemeMode.dark : ThemeMode.light;
    try {
      await DbHelper.instance.saveSettingsMap({
        'dark_mode': nextDark ? '1' : '0',
      });
    } catch (_) {
      // متابعة الحفظ في التفضيلات المحلية وapp_settings
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('${_prefPrefix}dark_mode', nextDark ? '1' : '0');
      final db = await DbHelper.instance.database;
      await _ensureSettingsTables(db);
      await db.rawInsert(
        'INSERT OR REPLACE INTO app_settings (key, value) VALUES (?, ?)',
        ['dark_mode', nextDark ? '1' : '0'],
      );
    } catch (_) {
      return;
    }
  }

  Future<String> _createBackupInternal({
    String note = '',
    bool silent = false,
  }) async {
    final db = await DbHelper.instance.database;
    await _ensureSettingsTables(db);

    try {
      await db.rawQuery('PRAGMA wal_checkpoint(FULL)');
    } catch (_) {
      // بعض إصدارات SQLite لا تستخدم وضع WAL
    }

    final dbPath = db.path;
    final srcFile = File(dbPath);
    if (!await srcFile.exists()) {
      throw Exception('ملف قاعدة البيانات غير موجود في المسار: $dbPath');
    }

    final backupDir = await _resolveBackupDir();
    final fileName = 'onyx_backup_${_timestampForFile()}.db';
    final dstPath = p.join(backupDir.path, fileName);
    final dstFile = await srcFile.copy(dstPath);
    final size = await dstFile.length();

    final _SqlRow logRow = {
      'file_name': fileName,
      'file_path': dstPath,
      'size_bytes': size,
      'created_at': _formatNow(),
      'note': note.trim().isEmpty ? 'نسخة احتياطية يدوية' : note.trim(),
    };
    await db.insert('backup_history', logRow);

    if (!silent) {
      await _loadAll();
    }
    return dstPath;
  }

  Future<void> _createBackup() async {
    setState(() => _busyDb = true);
    try {
      final path = await _createBackupInternal(note: _backupNoteCtrl.text);
      _backupNoteCtrl.clear();
      if (!mounted) return;
      setState(() => _busyDb = false);
      _showSnack('تم إنشاء النسخة الاحتياطية بنجاح: ${p.basename(path)}');
    } catch (e) {
      if (!mounted) return;
      setState(() => _busyDb = false);
      _showSnack('تعذر إنشاء النسخة الاحتياطية: $e', isError: true);
    }
  }

  Future<void> _exportBackupFile(_JsonMap backup) async {
    final pathStr = '${backup['file_path'] ?? ''}';
    final src = File(pathStr);
    if (!await src.exists()) {
      _showSnack('ملف النسخة الاحتياطية غير موجود على الجهاز', isError: true);
      return;
    }

    setState(() => _busyDb = true);
    try {
      final bytes = await src.readAsBytes();
      final fileName = '${backup['file_name'] ?? 'onyx_backup.db'}';

      final outputPath = await FilePicker.platform.saveFile(
        dialogTitle: 'حفظ نسخة احتياطية من قاعدة البيانات',
        fileName: fileName,
        type: FileType.any,
        bytes: bytes,
      );

      if (outputPath != null && outputPath.trim().isNotEmpty) {
        if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
          if (_pathKey(outputPath) != _pathKey(src.path)) {
            await File(outputPath).writeAsBytes(bytes, flush: true);
          }
        }
        if (mounted) {
          _showSnack('تم تصدير النسخة الاحتياطية بنجاح');
        }
      }
    } catch (e) {
      if (mounted) {
        _showSnack('تعذر تصدير النسخة: $e', isError: true);
      }
    } finally {
      if (mounted) {
        setState(() => _busyDb = false);
      }
    }
  }

  Future<void> _restoreFromPath(String backupPath, String label) async {
    final srcFile = File(backupPath);
    if (!await srcFile.exists()) {
      _showSnack('ملف النسخة المحددة غير موجود', isError: true);
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('تأكيد استعادة النسخة الاحتياطية'),
          content: Text(
            'سيتم إنشاء نسخة أمان تلقائية للبيانات الحالية ثم استبدال قاعدة البيانات بالملف "$label". بعد الاستعادة يجب إعادة تشغيل التطبيق لتحديث جميع الشاشات. هل تريد المتابعة؟',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('إلغاء'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.dangerRed,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('استعادة الآن'),
            ),
          ],
        ),
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() => _busyDb = true);

    String? safetyBackupPath;
    try {
      final raf = await srcFile.open();
      late final List<int> header;
      try {
        header = await raf.read(16);
      } finally {
        await raf.close();
      }

      if (!_isValidSqliteHeader(header)) {
        if (!mounted) return;
        setState(() => _busyDb = false);
        _showSnack('الملف المحدد ليس قاعدة بيانات SQLite صالحة', isError: true);
        return;
      }

      final db = await DbHelper.instance.database;
      final targetPath = db.path;

      if (_pathKey(backupPath) == _pathKey(targetPath)) {
        if (!mounted) return;
        setState(() => _busyDb = false);
        _showSnack(
          'لا يمكن استعادة قاعدة البيانات النشطة فوق نفسها، اختر ملف نسخة احتياطية مختلفاً',
          isError: true,
        );
        return;
      }

      safetyBackupPath = await _createBackupInternal(
        note: 'نسخة أمان تلقائية قبل الاستعادة',
        silent: true,
      );

      await db.close();

      const sidecars = ['-wal', '-shm', '-journal'];
      for (final ext in sidecars) {
        final f = File('$targetPath$ext');
        if (await f.exists()) {
          try {
            await f.delete();
          } catch (_) {
            continue;
          }
        }
      }

      await srcFile.copy(targetPath);

      if (!mounted) return;
      setState(() => _busyDb = false);

      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text('تمت الاستعادة بنجاح'),
            content: const Text(
              'تم استبدال قاعدة البيانات بالنسخة المحددة بنجاح. أغلق التطبيق وأعد فتحه الآن لتحميل البيانات المستعادة بأمان.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('لاحقاً'),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryTeal,
                  foregroundColor: Colors.white,
                ),
                onPressed: () {
                  if (Platform.isAndroid) {
                    SystemNavigator.pop();
                  } else {
                    exit(0);
                  }
                },
                child: const Text('إغلاق التطبيق الآن'),
              ),
            ],
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _busyDb = false);
      final safetyHint = safetyBackupPath == null
          ? ''
          : ' (تم حفظ نسخة أمان في: ${p.basename(safetyBackupPath)})';
      _showSnack(
        'تعذر استعادة النسخة الاحتياطية: $e$safetyHint',
        isError: true,
      );
    }
  }

  Future<void> _pickAndRestoreBackup() async {
    try {
      final result = await FilePicker.platform.pickFiles(type: FileType.any);
      if (result == null || result.files.isEmpty) return;
      final pickedPath = result.files.single.path;
      if (pickedPath == null || pickedPath.trim().isEmpty) {
        _showSnack('تعذر الوصول إلى مسار الملف المحدد', isError: true);
        return;
      }
      await _restoreFromPath(pickedPath, p.basename(pickedPath));
    } catch (e) {
      _showSnack('تعذر فتح مستعرض الملفات: $e', isError: true);
    }
  }

  Future<void> _deleteBackup(_JsonMap backup) async {
    final name = '${backup['file_name'] ?? ''}';
    final pathStr = '${backup['file_path'] ?? ''}';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('حذف النسخة الاحتياطية'),
          content: Text('هل تريد حذف النسخة الاحتياطية "$name" نهائياً؟'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('إلغاء'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.dangerRed,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('حذف'),
            ),
          ],
        ),
      ),
    );

    if (confirmed != true || !mounted) return;

    try {
      final f = File(pathStr);
      if (await f.exists()) {
        await f.delete();
      }
      final db = await DbHelper.instance.database;
      if (backup['id'] != null) {
        await db.delete(
          'backup_history',
          where: 'id = ?',
          whereArgs: [backup['id']],
        );
      } else {
        await db.delete(
          'backup_history',
          where: 'file_path = ?',
          whereArgs: [pathStr],
        );
      }
      if (!mounted) return;
      await _loadAll();
      _showSnack('تم حذف النسخة الاحتياطية');
    } catch (e) {
      _showSnack('تعذر حذف النسخة: $e', isError: true);
    }
  }

  Future<void> _checkDbIntegrity() async {
    setState(() => _busyDb = true);
    try {
      final db = await DbHelper.instance.database;
      final rows = await db.rawQuery('PRAGMA integrity_check');
      String resultText = 'ok';
      if (rows.isNotEmpty) {
        final first = _toMap(rows.first);
        final fallbackVal = first.values.isNotEmpty ? first.values.first : 'ok';
        resultText = '${first['integrity_check'] ?? fallbackVal}';
      }
      final isOk = resultText.trim().toLowerCase() == 'ok';
      if (!mounted) return;
      setState(() {
        _integrityStatus = isOk ? 'سليمة بالكامل (OK)' : resultText;
        _busyDb = false;
      });
      _showSnack(
        isOk
            ? 'فحص قاعدة البيانات: سليمة بالكامل'
            : 'تحذير سلامة قاعدة البيانات: $resultText',
        isError: !isOk,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _integrityStatus = 'تعذر الفحص: $e';
        _busyDb = false;
      });
      _showSnack('تعذر فحص قاعدة البيانات: $e', isError: true);
    }
  }

  Future<void> _optimizeDatabase() async {
    setState(() => _busyDb = true);
    try {
      final db = await DbHelper.instance.database;
      await db.execute('VACUUM');
      if (!mounted) return;
      await _loadAll();
      if (!mounted) return;
      setState(() => _busyDb = false);
      _showSnack('تم ضغط وتحسين قاعدة البيانات (VACUUM) بنجاح');
    } catch (e) {
      if (!mounted) return;
      setState(() => _busyDb = false);
      _showSnack('تعذر تحسين قاعدة البيانات: $e', isError: true);
    }
  }

  Future<void> _printTestReceipt() async {
    try {
      await _loadPdfFontsIfAvailable();
      final baseFont = _pdfRegularFont ?? _pdfBoldFont;
      final boldFont = _pdfBoldFont ?? _pdfRegularFont;
      final hasArabicFont = baseFont != null;
      final theme = baseFont != null
          ? pw.ThemeData.withFont(base: baseFont, bold: boldFont ?? baseFont)
          : null;

      final doc = pw.Document();
      final PdfPageFormat fmt = _paperSize == '58mm'
          ? PdfPageFormat.roll57
          : (_paperSize == 'A4' ? PdfPageFormat.a4 : PdfPageFormat.roll80);

      final rawCompany = _companyNameCtrl.text.trim().isEmpty
          ? 'ONYX NEBRAS ERP'
          : _companyNameCtrl.text.trim();
      final rawHeader = _invoiceHeaderCtrl.text.trim().isEmpty
          ? 'Test Print Header'
          : _invoiceHeaderCtrl.text.trim();
      final rawFooter = _invoiceFooterCtrl.text.trim().isEmpty
          ? 'Thank you!'
          : _invoiceFooterCtrl.text.trim();

      final company =
          hasArabicFont ? rawCompany : _pdfSafeText(rawCompany, 'ONYX NEBRAS ERP');
      final header =
          hasArabicFont ? rawHeader : _pdfSafeText(rawHeader, 'Test Print Header');
      final footer =
          hasArabicFont ? rawFooter : _pdfSafeText(rawFooter, 'Thank you!');
      final phone = _pdfSafeText(_companyPhoneCtrl.text, '-');

      doc.addPage(
        pw.Page(
          pageFormat: fmt,
          margin: const pw.EdgeInsets.all(10),
          theme: theme,
          build: (pw.Context ctx) {
            return pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.center,
              children: [
                pw.Text(
                  company,
                  textDirection: _textDir(company, hasArabicFont: hasArabicFont),
                  style: pw.TextStyle(
                    fontSize: _paperSize == 'A4' ? 18 : 12,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
                pw.SizedBox(height: 2),
                pw.Text(
                  header,
                  textDirection: _textDir(header, hasArabicFont: hasArabicFont),
                  style: const pw.TextStyle(fontSize: 8.5),
                ),
                pw.Text('Tel: $phone', style: const pw.TextStyle(fontSize: 8)),
                pw.Divider(),
                pw.Text(
                  'PRINTER TEST ($_paperSize)',
                  style: pw.TextStyle(
                    fontSize: 9.5,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
                pw.SizedBox(height: 4),
                pw.Text(
                  'Date: ${_formatNow()}',
                  style: const pw.TextStyle(fontSize: 8),
                ),
                pw.Text(
                  'Currency: $_currency   |   Tax: ${_taxRateCtrl.text}%',
                  style: const pw.TextStyle(fontSize: 8),
                ),
                pw.Text(
                  'Label Preset: $_labelSize   |   Copies: ${_printCopiesCtrl.text}',
                  style: const pw.TextStyle(fontSize: 8),
                ),
                if (_showBarcode) ...[
                  pw.SizedBox(height: 8),
                  pw.BarcodeWidget(
                    barcode: pw.Barcode.code128(),
                    data: 'ONYX-TEST-2026',
                    width: _paperSize == '58mm' ? 110 : 145,
                    height: 32,
                    drawText: false,
                  ),
                ],
                pw.Divider(),
                pw.Text(
                  footer,
                  textDirection: _textDir(footer, hasArabicFont: hasArabicFont),
                  style: const pw.TextStyle(fontSize: 8.5),
                ),
              ],
            );
          },
        ),
      );

      await Printing.layoutPdf(
        onLayout: (PdfPageFormat format) async => doc.save(),
        name: 'onyx_test_receipt.pdf',
      );
    } catch (e) {
      _showSnack('تعذر تشغيل الطباعة التجريبية: $e', isError: true);
    }
  }

  Future<void> _exportDiagnosticsPdf() async {
    try {
      await _loadPdfFontsIfAvailable();
      final baseFont = _pdfRegularFont ?? _pdfBoldFont;
      final boldFont = _pdfBoldFont ?? _pdfRegularFont;
      final hasArabicFont = baseFont != null;
      final theme = baseFont != null
          ? pw.ThemeData.withFont(base: baseFont, bold: boldFont ?? baseFont)
          : null;

      final integrityText = hasArabicFont
          ? _integrityStatus
          : _pdfSafeText(_integrityStatus, 'Not checked');

      final doc = pw.Document();
      final List<pw.TableRow> rows = [];
      rows.add(
        pw.TableRow(
          decoration: const pw.BoxDecoration(color: PdfColors.grey300),
          children: [
            _pdfCell('Table', bold: true),
            _pdfCell('Records', bold: true),
          ],
        ),
      );

      for (final entry in _tableCounts.entries) {
        rows.add(
          pw.TableRow(
            children: [
              _pdfCell(entry.key),
              _pdfCell('${entry.value}'),
            ],
          ),
        );
      }

      doc.addPage(
        pw.MultiPage(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.all(24),
          theme: theme,
          build: (pw.Context ctx) {
            return [
              pw.Text(
                'ONYX NEBRAS ERP - System Diagnostics Report',
                style: pw.TextStyle(
                  fontSize: 15,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
              pw.SizedBox(height: 4),
              pw.Text(
                'Generated: ${_formatNow()}   |   DB Size: ${_formatBytes(_dbSizeBytes)}   |   Backups: ${_backups.length}',
                style: const pw.TextStyle(fontSize: 9.5),
              ),
              pw.SizedBox(height: 4),
              pw.Text(
                'Integrity: $integrityText',
                textDirection: _textDir(
                  integrityText,
                  hasArabicFont: hasArabicFont,
                ),
                style: const pw.TextStyle(fontSize: 9.5),
              ),
              pw.SizedBox(height: 4),
              pw.Text(
                'Config: Currency=$_currency | Paper=$_paperSize | Labels=$_labelSize | Tax=${_taxRateCtrl.text}%',
                style: const pw.TextStyle(fontSize: 9.5),
              ),
              pw.Divider(height: 18),
              pw.Table(
                border: pw.TableBorder.all(width: 0.5, color: PdfColors.grey600),
                columnWidths: {
                  0: const pw.FlexColumnWidth(2.4),
                  1: const pw.FlexColumnWidth(1.0),
                },
                children: rows,
              ),
            ];
          },
        ),
      );

      await Printing.layoutPdf(
        onLayout: (PdfPageFormat format) async => doc.save(),
        name: 'onyx_diagnostics.pdf',
      );
    } catch (e) {
      _showSnack('تعذر تصدير التقرير التشخيصي PDF: $e', isError: true);
    }
  }

  pw.Widget _pdfCell(String text, {bool bold = false}) {
    return pw.Padding(
      padding: const pw.EdgeInsets.all(6),
      child: pw.Text(
        text,
        style: pw.TextStyle(
          fontSize: 9,
          fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
        ),
      ),
    );
  }

  Future<void> _copyText(String text, String label) async {
    await Clipboard.setData(ClipboardData(text: text));
    _showSnack('تم نسخ $label');
  }

  void _showSnack(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: isError ? AppTheme.dangerRed : AppTheme.primaryTeal,
        content: Text(message),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDark;
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;

    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= 820;

        if (_loading) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 60),
            child: Center(child: CircularProgressIndicator()),
          );
        }

        final lastBackup = _backups.isEmpty
            ? 'لا يوجد'
            : '${_backups.first['created_at'] ?? 'غير معروف'}';

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildHeader(isDark, isWide, titleColor, mutedColor),
            const SizedBox(height: 12),
            GridView.count(
              crossAxisCount: isWide ? 4 : 2,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              childAspectRatio: isWide ? 2.3 : 1.75,
              children: [
                _statCard(
                  'حجم قاعدة البيانات',
                  _formatBytes(_dbSizeBytes),
                  Icons.storage_rounded,
                  AppTheme.primaryTeal,
                  isDark,
                ),
                _statCard(
                  'النسخ المحفوظة',
                  '${_backups.length}',
                  Icons.backup_rounded,
                  AppTheme.brightTeal,
                  isDark,
                ),
                _statCard(
                  'آخر نسخة',
                  lastBackup,
                  Icons.history_rounded,
                  AppTheme.accentGold,
                  isDark,
                ),
                _statCard(
                  'العملة والورق',
                  '$_currency • $_paperSize',
                  Icons.tune_rounded,
                  AppTheme.successGreen,
                  isDark,
                ),
              ],
            ),
            const SizedBox(height: 12),
            _buildTabSwitch(isDark, borderColor, mutedColor),
            const SizedBox(height: 12),
            if (_activeTab == 0)
              _buildCompanyTab(
                isDark,
                isWide,
                titleColor,
                mutedColor,
                borderColor,
              )
            else if (_activeTab == 1)
              _buildAppearancePrintTab(
                isDark,
                isWide,
                titleColor,
                mutedColor,
                borderColor,
              )
            else if (_activeTab == 2)
              _buildBackupTab(
                isDark,
                isWide,
                titleColor,
                mutedColor,
                borderColor,
              )
            else
              _buildDatabaseTab(
                isDark,
                isWide,
                titleColor,
                mutedColor,
                borderColor,
              ),
          ],
        );
      },
    );
  }

  Widget _buildHeader(
    bool isDark,
    bool isWide,
    Color titleColor,
    Color mutedColor,
  ) {
    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(isWide ? 18 : 14),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Wrap(
        spacing: 10,
        runSpacing: 10,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'الإعدادات والنسخ الاحتياطي',
                style: TextStyle(
                  fontSize: isWide ? 18 : 15.5,
                  fontWeight: FontWeight.w800,
                  color: titleColor,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                'بيانات المنشأة • الطباعة الحرارية • النسخ والاستعادة • صيانة SQLite',
                style: TextStyle(fontSize: 11.5, color: mutedColor),
              ),
            ],
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: _busyDb ? null : _loadAll,
                icon: const Icon(Icons.refresh_rounded, size: 17),
                label: const Text('تحديث'),
              ),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryTeal,
                  foregroundColor: Colors.white,
                ),
                onPressed: _saving ? null : _saveSettings,
                icon: _saving
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.save_rounded, size: 18),
                label: Text(
                  _saving ? 'جارٍ الحفظ...' : 'حفظ الإعدادات',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildTabSwitch(bool isDark, Color borderColor, Color mutedColor) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: isDark ? AppTheme.darkSurface : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: borderColor),
      ),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          _tabChip(0, 'المنشأة والفواتير', Icons.business_outlined, mutedColor),
          _tabChip(1, 'المظهر والطباعة', Icons.print_outlined, mutedColor),
          _tabChip(
            2,
            'النسخ الاحتياطي (${_backups.length})',
            Icons.backup_outlined,
            mutedColor,
          ),
          _tabChip(
            3,
            'قاعدة البيانات والنظام',
            Icons.storage_outlined,
            mutedColor,
          ),
        ],
      ),
    );
  }

  Widget _tabChip(int index, String label, IconData icon, Color mutedColor) {
    final active = _activeTab == index;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () => setState(() => _activeTab = index),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 12),
        decoration: BoxDecoration(
          gradient: active ? AppTheme.tealGradient : null,
          borderRadius: BorderRadius.circular(10),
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

  Widget _buildCompanyTab(
    bool isDark,
    bool isWide,
    Color titleColor,
    Color mutedColor,
    Color borderColor,
  ) {
    final curItems = _currencies.map((c) {
      return DropdownMenuItem<String>(value: c, child: Text(c));
    }).toList();

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(isWide ? 20 : 14),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(2.5),
                decoration: BoxDecoration(
                  gradient: AppTheme.goldGradient,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Image.asset(
                    'assets/images/logo.png',
                    width: 44,
                    height: 44,
                    fit: BoxFit.cover,
                    errorBuilder: (ctx, error, stack) => Container(
                      width: 44,
                      height: 44,
                      color: AppTheme.primaryTeal,
                      child: const Icon(
                        Icons.layers_rounded,
                        color: AppTheme.lightGold,
                        size: 24,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'بيانات المنشأة وتنسيق الفواتير',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                        color: titleColor,
                      ),
                    ),
                    Text(
                      'تُحفظ محلياً في SQLite وتُستخدم في الإيصالات والتقارير',
                      style: TextStyle(fontSize: 11.5, color: mutedColor),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const Divider(height: 22),
          if (isWide) ...[
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _companyNameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'اسم الشركة / المتجر',
                      prefixIcon: Icon(Icons.storefront_outlined),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: _companyPhoneCtrl,
                    keyboardType: TextInputType.phone,
                    decoration: const InputDecoration(
                      labelText: 'رقم الهاتف / التواصل',
                      prefixIcon: Icon(Icons.phone_outlined),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _companyAddressCtrl,
                    decoration: const InputDecoration(
                      labelText: 'العنوان / الفرع',
                      prefixIcon: Icon(Icons.location_on_outlined),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: _taxNumberCtrl,
                    decoration: const InputDecoration(
                      labelText: 'الرقم الضريبي / السجل التجاري',
                      prefixIcon: Icon(Icons.receipt_outlined),
                    ),
                  ),
                ),
              ],
            ),
          ] else ...[
            TextField(
              controller: _companyNameCtrl,
              decoration: const InputDecoration(
                labelText: 'اسم الشركة / المتجر',
                prefixIcon: Icon(Icons.storefront_outlined),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _companyPhoneCtrl,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(
                labelText: 'رقم الهاتف / التواصل',
                prefixIcon: Icon(Icons.phone_outlined),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _companyAddressCtrl,
              decoration: const InputDecoration(
                labelText: 'العنوان / الفرع',
                prefixIcon: Icon(Icons.location_on_outlined),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _taxNumberCtrl,
              decoration: const InputDecoration(
                labelText: 'الرقم الضريبي / السجل التجاري',
                prefixIcon: Icon(Icons.receipt_outlined),
              ),
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: InputDecorator(
                  decoration: const InputDecoration(
                    labelText: 'العملة الافتراضية',
                    prefixIcon: Icon(Icons.currency_exchange_rounded),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      isExpanded: true,
                      isDense: true,
                      value: _currency,
                      items: curItems,
                      onChanged: (v) {
                        if (v != null) setState(() => _currency = v);
                      },
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: _taxRateCtrl,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'نسبة الضريبة الافتراضية (%)',
                    prefixIcon: Icon(Icons.percent_rounded),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _invoiceHeaderCtrl,
            decoration: const InputDecoration(
              labelText: 'ترويسة الفاتورة (Header)',
              prefixIcon: Icon(Icons.vertical_align_top_rounded),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _invoiceFooterCtrl,
            maxLines: 2,
            decoration: const InputDecoration(
              labelText: 'تذييل الفاتورة (Footer)',
              prefixIcon: Icon(Icons.vertical_align_bottom_rounded),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAppearancePrintTab(
    bool isDark,
    bool isWide,
    Color titleColor,
    Color mutedColor,
    Color borderColor,
  ) {
    final rowBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(isWide ? 20 : 14),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'المظهر وإعدادات الطباعة والباركود',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.bold,
              color: titleColor,
            ),
          ),
          const Divider(height: 20),
          Container(
            decoration: BoxDecoration(
              color: rowBg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: borderColor),
            ),
            child: SwitchListTile(
              title: Text(
                'الوضع الداكن (Dark Mode)',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 13.5,
                  color: titleColor,
                ),
              ),
              subtitle: Text(
                'تبديل فوري وحفظ تلقائي للمظهر على هذا الجهاز',
                style: TextStyle(fontSize: 11.5, color: mutedColor),
              ),
              secondary: Icon(
                _isDarkMode
                    ? Icons.dark_mode_rounded
                    : Icons.light_mode_rounded,
                color: _isDarkMode ? AppTheme.lightGold : AppTheme.primaryTeal,
              ),
              value: _isDarkMode,
              activeThumbColor: AppTheme.primaryTeal,
              onChanged: _toggleDarkModeImmediate,
            ),
          ),
          const SizedBox(height: 14),
          Text(
            'مقاس ورق الفواتير والإيصالات:',
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.bold,
              color: titleColor,
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: _paperSizes.map((ps) {
              return ChoiceChip(
                label: Text(ps == 'A4' ? 'A4 مكتبي' : 'حراري $ps'),
                selected: _paperSize == ps,
                selectedColor: _tint(AppTheme.primaryTeal, 0.24),
                onSelected: (_) => setState(() => _paperSize = ps),
              );
            }).toList(),
          ),
          const SizedBox(height: 14),
          Text(
            'مقاس ملصقات الباركود:',
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.bold,
              color: titleColor,
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: _labelSizes.map((ls) {
              return ChoiceChip(
                label: Text(ls),
                selected: _labelSize == ls,
                selectedColor: _tint(AppTheme.primaryTeal, 0.24),
                onSelected: (_) => setState(() => _labelSize = ls),
              );
            }).toList(),
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: isWide ? 260 : double.infinity,
            child: TextField(
              controller: _printCopiesCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'عدد نسخ الطباعة الافتراضي',
                prefixIcon: Icon(Icons.copy_all_rounded),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Container(
            decoration: BoxDecoration(
              color: rowBg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: borderColor),
            ),
            child: Column(
              children: [
                SwitchListTile(
                  title: Text(
                    'إظهار الباركود أسفل الفاتورة',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                      color: titleColor,
                    ),
                  ),
                  value: _showBarcode,
                  activeThumbColor: AppTheme.primaryTeal,
                  onChanged: (v) => setState(() => _showBarcode = v),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  title: Text(
                    'تفعيل الطباعة التلقائية بعد حفظ الفاتورة',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                      color: titleColor,
                    ),
                  ),
                  value: _autoPrintSale,
                  activeThumbColor: AppTheme.primaryTeal,
                  onChanged: (v) => setState(() => _autoPrintSale = v),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryTeal,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
            ),
            onPressed: _printTestReceipt,
            icon: const Icon(Icons.print_rounded, size: 18),
            label: Text(
              'طباعة إيصال تجريبي ($_paperSize)',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBackupTab(
    bool isDark,
    bool isWide,
    Color titleColor,
    Color mutedColor,
    Color borderColor,
  ) {
    final rowBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(isWide ? 20 : 14),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'النسخ الاحتياطي واستعادة البيانات (SQLite)',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.bold,
              color: titleColor,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'مجلد النسخ: $_backupDirPath',
            style: TextStyle(fontSize: 11, color: mutedColor),
          ),
          const Divider(height: 18),
          if (isWide)
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _backupNoteCtrl,
                    decoration: const InputDecoration(
                      labelText: 'ملاحظة للنسخة الجديدة (اختياري)',
                      prefixIcon: Icon(Icons.note_add_outlined),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.primaryTeal,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 15,
                    ),
                  ),
                  onPressed: _busyDb ? null : _createBackup,
                  icon: const Icon(Icons.backup_rounded, size: 18),
                  label: Text(
                    _busyDb ? 'جارٍ التنفيذ...' : 'إنشاء نسخة الآن',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 15,
                    ),
                  ),
                  onPressed: _busyDb ? null : _pickAndRestoreBackup,
                  icon: const Icon(Icons.folder_open_rounded, size: 18),
                  label: const Text('استعادة من ملف'),
                ),
              ],
            )
          else ...[
            TextField(
              controller: _backupNoteCtrl,
              decoration: const InputDecoration(
                labelText: 'ملاحظة للنسخة الجديدة (اختياري)',
                prefixIcon: Icon(Icons.note_add_outlined),
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.primaryTeal,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: _busyDb ? null : _createBackup,
                  icon: const Icon(Icons.backup_rounded, size: 18),
                  label: Text(_busyDb ? 'جارٍ التنفيذ...' : 'إنشاء نسخة الآن'),
                ),
                OutlinedButton.icon(
                  onPressed: _busyDb ? null : _pickAndRestoreBackup,
                  icon: const Icon(Icons.folder_open_rounded, size: 18),
                  label: const Text('استعادة من ملف'),
                ),
              ],
            ),
          ],
          const SizedBox(height: 10),
          Container(
            decoration: BoxDecoration(
              color: rowBg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: borderColor),
            ),
            child: SwitchListTile(
              title: Text(
                'النسخ الاحتياطي التلقائي عند الإغلاق / الدوري',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.bold,
                  color: titleColor,
                ),
              ),
              subtitle: Text(
                'يُحفظ كخيار معتمد لتفعيله في دورة إغلاق التطبيق أو المهام الدورية',
                style: TextStyle(fontSize: 11, color: mutedColor),
              ),
              value: _autoBackup,
              activeThumbColor: AppTheme.primaryTeal,
              onChanged: (v) => setState(() => _autoBackup = v),
            ),
          ),
          const Divider(height: 22),
          Text(
            'النسخ المتوفرة (${_backups.length})',
            style: TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 13.5,
              color: titleColor,
            ),
          ),
          const SizedBox(height: 10),
          if (_backups.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 28),
              child: Center(
                child: Text(
                  'لا توجد نسخ احتياطية محفوظة بعد — اضغط "إنشاء نسخة الآن"',
                  style: TextStyle(color: mutedColor, fontSize: 13),
                ),
              ),
            )
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: _backups.length,
              separatorBuilder: (ctx, idx) => const SizedBox(height: 8),
              itemBuilder: (ctx, idx) {
                final bk = _backups[idx];
                final name = '${bk['file_name'] ?? ''}';
                final pathStr = '${bk['file_path'] ?? ''}';
                final createdAt = '${bk['created_at'] ?? ''}';
                final note = '${bk['note'] ?? ''}'.trim();
                final sizeBytes = _toInt(bk['size_bytes']);
                final exists = bk['exists'] != false;

                return Container(
                  padding: EdgeInsets.symmetric(
                    horizontal: isWide ? 14 : 10,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: rowBg,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: exists
                          ? borderColor
                          : _tint(AppTheme.dangerRed, 0.4),
                    ),
                  ),
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 18,
                        backgroundColor: exists
                            ? _tint(AppTheme.primaryTeal, 0.15)
                            : _tint(AppTheme.dangerRed, 0.15),
                        child: Icon(
                          exists
                              ? Icons.save_as_rounded
                              : Icons.broken_image_outlined,
                          size: 18,
                          color: exists
                              ? AppTheme.primaryTeal
                              : AppTheme.dangerRed,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 12.5,
                                color: titleColor,
                              ),
                            ),
                            Text(
                              '$createdAt  •  ${_formatBytes(sizeBytes)}${exists ? "" : "  •  الملف مفقود"}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 10.5,
                                color: mutedColor,
                              ),
                            ),
                            if (note.isNotEmpty)
                              Text(
                                note,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: mutedColor,
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (exists) ...[
                        IconButton(
                          tooltip: 'تصدير نسخة إلى ملف آخر',
                          onPressed:
                              _busyDb ? null : () => _exportBackupFile(bk),
                          icon: Icon(
                            Icons.download_rounded,
                            size: 20,
                            color: isDark
                                ? AppTheme.lightGold
                                : AppTheme.primaryTeal,
                          ),
                        ),
                        IconButton(
                          tooltip: 'استعادة هذه النسخة',
                          onPressed: _busyDb
                              ? null
                              : () => _restoreFromPath(pathStr, name),
                          icon: const Icon(
                            Icons.restore_rounded,
                            size: 20,
                            color: AppTheme.successGreen,
                          ),
                        ),
                      ],
                      IconButton(
                        tooltip: 'حذف النسخة',
                        onPressed: _busyDb ? null : () => _deleteBackup(bk),
                        icon: const Icon(
                          Icons.delete_outline_rounded,
                          size: 20,
                          color: AppTheme.dangerRed,
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _buildDatabaseTab(
    bool isDark,
    bool isWide,
    Color titleColor,
    Color mutedColor,
    Color borderColor,
  ) {
    final rowBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final countEntries = _tableCounts.entries.toList();

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(isWide ? 20 : 14),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'صيانة قاعدة البيانات ومعلومات النظام',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.bold,
              color: titleColor,
            ),
          ),
          const Divider(height: 18),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: rowBg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: borderColor),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'مسار قاعدة البيانات المحلية:',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: titleColor,
                        ),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: () =>
                          _copyText(_dbPath, 'مسار قاعدة البيانات'),
                      icon: const Icon(Icons.copy_rounded, size: 16),
                      label: const Text('نسخ المسار'),
                    ),
                  ],
                ),
                SelectableText(
                  _dbPath.isEmpty ? '-' : _dbPath,
                  style: TextStyle(fontSize: 11.5, color: mutedColor),
                ),
                const SizedBox(height: 8),
                Text(
                  'حالة السلامة: $_integrityStatus  •  الحجم: ${_formatBytes(_dbSizeBytes)}',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: _integrityStatus.contains('سليمة')
                        ? AppTheme.successGreen
                        : (isDark ? AppTheme.lightGold : AppTheme.primaryTeal),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryTeal,
                  foregroundColor: Colors.white,
                ),
                onPressed: _busyDb ? null : _checkDbIntegrity,
                icon: const Icon(Icons.verified_outlined, size: 18),
                label: const Text('فحص سلامة SQLite'),
              ),
              OutlinedButton.icon(
                onPressed: _busyDb ? null : _optimizeDatabase,
                icon: const Icon(Icons.cleaning_services_outlined, size: 18),
                label: const Text('ضغط وتحسين (VACUUM)'),
              ),
              OutlinedButton.icon(
                onPressed: _exportDiagnosticsPdf,
                icon: const Icon(Icons.picture_as_pdf_rounded, size: 18),
                label: const Text('تقرير تشخيصي PDF'),
              ),
            ],
          ),
          const Divider(height: 22),
          Text(
            'إحصائيات الجداول النشطة',
            style: TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 13.5,
              color: titleColor,
            ),
          ),
          const SizedBox(height: 10),
          if (countEntries.isEmpty)
            Text(
              'لا توجد جداول مقروءة حتى الآن',
              style: TextStyle(color: mutedColor, fontSize: 12.5),
            )
          else
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: countEntries.length,
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: isWide ? 4 : 2,
                crossAxisSpacing: 8,
                mainAxisSpacing: 8,
                mainAxisExtent: 64,
              ),
              itemBuilder: (ctx, idx) {
                final entry = countEntries[idx];
                return Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: rowBg,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: borderColor),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _tableLabel(entry.key),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          color: mutedColor,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        '${entry.value}',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w900,
                          color: isDark
                              ? AppTheme.lightGold
                              : AppTheme.primaryTeal,
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          const Divider(height: 22),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: _tint(AppTheme.primaryTeal, isDark ? 0.14 : 0.08),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: _tint(AppTheme.primaryTeal, 0.35)),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.info_outline_rounded,
                  color: AppTheme.primaryTeal,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'أونكس نبراس ERP  •  الإصدار 1.0.0  •  وضع العمل بدون إنترنت (Offline-First • SQLite)  •  تطوير نبراس SofT',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: titleColor,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _statCard(
    String title,
    String value,
    IconData icon,
    Color color,
    bool isDark,
  ) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: _tint(color, isDark ? 0.2 : 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: color, size: 19),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10.5,
                    color: mutedColor,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text(
                    value,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: titleColor,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
