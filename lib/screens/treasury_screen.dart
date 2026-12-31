import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:sqflite/sqflite.dart' show DatabaseExecutor;
import '../database/db_helper.dart';
import '../services/currency_service.dart';
import '../theme/app_theme.dart';

typedef _JsonMap = Map<String, dynamic>;
typedef _SqlRow = Map<String, Object?>;
typedef _ColumnSet = Set<String>;

Color _tint(Color color, double opacity) {
  final alpha = (opacity * 255).round().clamp(0, 255).toInt();
  return color.withAlpha(alpha);
}

class TreasuryScreen extends StatefulWidget {
  const TreasuryScreen({super.key});

  @override
  State<TreasuryScreen> createState() => _TreasuryScreenState();
}

class _TreasuryScreenState extends State<TreasuryScreen> {
  final _voucherSearchCtrl = TextEditingController();
  final _checkSearchCtrl = TextEditingController();

  static pw.Font? _pdfRegularFont;
  static pw.Font? _pdfBoldFont;
  static bool _pdfFontsChecked = false;
  static final RegExp _arabicRegex = RegExp(r'[\u0600-\u06FF]');

  int _activeTab = 0; // 0: الحسابات، 1: السندات، 2: الشيكات، 3: إقفال الصندوق
  bool _loading = true;

  String _voucherQuery = '';
  String _voucherTypeFilter = 'الكل';
  String _checkQuery = '';
  String _checkStatusFilter = 'الكل';

  List<_JsonMap> _accounts = [];
  List<_JsonMap> _vouchers = [];
  List<_JsonMap> _checks = [];
  List<_JsonMap> _closures = [];

  static const List<String> _voucherFilters = [
    'الكل',
    'قبض',
    'صرف',
    'تحويل',
  ];

  static const List<String> _checkFilters = [
    'الكل',
    'تحت التحصيل',
    'محصّل',
    'مصروف',
    'مرتجع',
    'ملغي',
  ];

  @override
  void initState() {
    super.initState();
    _loadAll();
  }

  @override
  void dispose() {
    _voucherSearchCtrl.dispose();
    _checkSearchCtrl.dispose();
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

  String _activeCurrencyCode() {
    final code = CurrencyService.instance.codeNotifier.value.trim();
    return code.isEmpty ? 'USD' : code;
  }

  String _pdfMoney(
    double amount, {
    required String currencyCode,
    required bool hasArabicFont,
  }) {
    if (hasArabicFont) {
      return CurrencyService.instance.format(
        amount,
        currencyCode: currencyCode,
      );
    }
    final code = currencyCode.trim().isEmpty ? 'USD' : currencyCode.trim();
    return '${amount.toStringAsFixed(2)} $code';
  }

  _JsonMap _toMap(dynamic raw) {
    if (raw is Map) {
      return _JsonMap.from(raw);
    }
    return {};
  }

  double _toDouble(dynamic value) {
    if (value == null) return 0.0;
    if (value is num) return value.toDouble();
    return double.tryParse('$value'.trim()) ?? 0.0;
  }

  int _toInt(dynamic value) {
    if (value == null) return 0;
    if (value is num) return value.toInt();
    return int.tryParse('$value'.trim()) ?? _toDouble(value).toInt();
  }

  String _todayIso() {
    final now = DateTime.now();
    final m = now.month.toString().padLeft(2, '0');
    final d = now.day.toString().padLeft(2, '0');
    return '${now.year}-$m-$d';
  }

  String _formatNow() {
    final now = DateTime.now();
    final h = now.hour.toString().padLeft(2, '0');
    final min = now.minute.toString().padLeft(2, '0');
    return '${_todayIso()} $h:$min';
  }

  String _refCode(String prefix) {
    final now = DateTime.now();
    final m = now.month.toString().padLeft(2, '0');
    final d = now.day.toString().padLeft(2, '0');
    final suffix =
        (now.millisecondsSinceEpoch % 100000).toString().padLeft(5, '0');
    return '$prefix-${now.year}$m$d-$suffix';
  }

  String _pdfSafeText(String raw, String fallback) {
    final cleaned = raw.replaceAll(RegExp(r'[^\x20-\x7E]'), '').trim();
    return cleaned.isEmpty ? fallback : cleaned;
  }

  String _pdfDisplayText(
    String raw,
    String fallback, {
    required bool hasArabicFont,
  }) {
    final trimmed = raw.trim();
    if (hasArabicFont) {
      return trimmed.isEmpty ? fallback : trimmed;
    }
    return _pdfSafeText(trimmed, fallback);
  }

  String _safeBarcode(String raw, String fallback) {
    final trimmed = raw.trim();
    final isAscii = RegExp(r'^[\x20-\x7E]+$').hasMatch(trimmed);
    if (trimmed.isNotEmpty && isAscii) return trimmed;
    return fallback;
  }

  Future<void> _ensureColumn(
    DatabaseExecutor db,
    String table,
    String colName,
    String definition,
  ) async {
    try {
      final rows = await db.rawQuery('PRAGMA table_info($table)');
      final _ColumnSet cols = {};
      for (final r in rows) {
        final name = '${_toMap(r)['name'] ?? ''}'.trim();
        if (name.isNotEmpty) cols.add(name);
      }
      if (!cols.contains(colName)) {
        await db.execute('ALTER TABLE $table ADD COLUMN $colName $definition');
      }
    } catch (_) {
      return;
    }
  }

  Future<void> _ensureTreasuryTables(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS treasury_accounts (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT UNIQUE NOT NULL,
        account_type TEXT NOT NULL DEFAULT 'خزينة نقدية',
        account_no TEXT DEFAULT '',
        currency TEXT NOT NULL DEFAULT 'USD',
        balance REAL NOT NULL DEFAULT 0,
        notes TEXT DEFAULT '',
        created_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS treasury_vouchers (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        voucher_no TEXT NOT NULL,
        voucher_type TEXT NOT NULL,
        account_id INTEGER,
        account_name TEXT NOT NULL,
        to_account_id INTEGER,
        to_account_name TEXT DEFAULT '',
        party_name TEXT DEFAULT '',
        amount REAL NOT NULL DEFAULT 0,
        payment_method TEXT DEFAULT 'نقداً',
        reference_no TEXT DEFAULT '',
        note TEXT DEFAULT '',
        date TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS treasury_checks (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        check_no TEXT NOT NULL,
        check_type TEXT NOT NULL,
        bank_name TEXT DEFAULT '',
        party_name TEXT NOT NULL,
        account_id INTEGER,
        account_name TEXT DEFAULT '',
        amount REAL NOT NULL DEFAULT 0,
        issue_date TEXT NOT NULL,
        due_date TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'تحت التحصيل',
        note TEXT DEFAULT ''
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS treasury_closures (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        closure_no TEXT NOT NULL,
        account_id INTEGER,
        account_name TEXT NOT NULL,
        closure_date TEXT NOT NULL,
        opening_balance REAL NOT NULL DEFAULT 0,
        total_receipts REAL NOT NULL DEFAULT 0,
        total_payments REAL NOT NULL DEFAULT 0,
        expected_balance REAL NOT NULL DEFAULT 0,
        actual_balance REAL NOT NULL DEFAULT 0,
        variance REAL NOT NULL DEFAULT 0,
        closed_by TEXT DEFAULT '',
        note TEXT DEFAULT ''
      )
    ''');

    await _ensureColumn(
      db,
      'treasury_accounts',
      'account_no',
      "TEXT DEFAULT ''",
    );
    await _ensureColumn(
      db,
      'treasury_accounts',
      'currency',
      "TEXT DEFAULT 'USD'",
    );
    await _ensureColumn(db, 'treasury_accounts', 'notes', "TEXT DEFAULT ''");
    await _ensureColumn(db, 'treasury_vouchers', 'to_account_id', 'INTEGER');
    await _ensureColumn(
      db,
      'treasury_vouchers',
      'to_account_name',
      "TEXT DEFAULT ''",
    );
    await _ensureColumn(
      db,
      'treasury_vouchers',
      'reference_no',
      "TEXT DEFAULT ''",
    );
    await _ensureColumn(db, 'treasury_checks', 'account_id', 'INTEGER');
    await _ensureColumn(
      db,
      'treasury_checks',
      'account_name',
      "TEXT DEFAULT ''",
    );
    await _ensureColumn(
      db,
      'treasury_closures',
      'closed_by',
      "TEXT DEFAULT ''",
    );

    final countRes =
        await db.rawQuery('SELECT COUNT(*) as c FROM treasury_accounts');
    final count =
        countRes.isEmpty ? 0 : _toInt(_toMap(countRes.first)['c']);

    if (count == 0) {
      final now = _formatNow();
      final defaultCurrency = _activeCurrencyCode();
      final _SqlRow mainCash = {
        'name': 'الخزينة الرئيسية',
        'account_type': 'خزينة نقدية',
        'account_no': 'CASH-01',
        'currency': defaultCurrency,
        'balance': 0.0,
        'notes': 'الصندوق النقدي الافتراضي للنظام',
        'created_at': now,
      };
      final _SqlRow mainBank = {
        'name': 'الحساب البنكي الرئيسي',
        'account_type': 'حساب بنكي',
        'account_no': 'BANK-01',
        'currency': defaultCurrency,
        'balance': 0.0,
        'notes': 'الحساب البنكي والتحويلات',
        'created_at': now,
      };
      await db.insert('treasury_accounts', mainCash);
      await db.insert('treasury_accounts', mainBank);
    }
  }

  Future<void> _loadAll() async {
    try {
      try {
        await CurrencyService.instance.loadFromDb();
      } catch (_) {
        // المتابعة بالعملة الحالية المحملة بالذاكرة
      }
      final db = await DbHelper.instance.database;
      await _ensureTreasuryTables(db);

      final rawAccounts =
          await db.query('treasury_accounts', orderBy: 'id ASC');
      final rawVouchers =
          await db.query('treasury_vouchers', orderBy: 'id DESC');
      final rawChecks = await db.query('treasury_checks', orderBy: 'id DESC');
      final rawClosures =
          await db.query('treasury_closures', orderBy: 'id DESC');

      final List<_JsonMap> accounts = [];
      for (final r in rawAccounts) {
        accounts.add(_toMap(r));
      }

      final List<_JsonMap> vouchers = [];
      for (final r in rawVouchers) {
        vouchers.add(_toMap(r));
      }

      final List<_JsonMap> checks = [];
      for (final r in rawChecks) {
        checks.add(_toMap(r));
      }

      final List<_JsonMap> closures = [];
      for (final r in rawClosures) {
        closures.add(_toMap(r));
      }

      if (!mounted) return;
      setState(() {
        _accounts = accounts;
        _vouchers = vouchers;
        _checks = checks;
        _closures = closures;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      _showSnack('تعذر تحميل بيانات الخزينة والبنوك: $e', isError: true);
    }
  }

  double get _totalBalance {
    double sum = 0.0;
    for (final a in _accounts) {
      sum += _toDouble(a['balance']);
    }
    return sum;
  }

  double get _totalReceipts {
    double sum = 0.0;
    for (final v in _vouchers) {
      if ('${v['voucher_type'] ?? ''}' == 'قبض') {
        sum += _toDouble(v['amount']);
      }
    }
    return sum;
  }

  double get _totalPayments {
    double sum = 0.0;
    for (final v in _vouchers) {
      if ('${v['voucher_type'] ?? ''}' == 'صرف') {
        sum += _toDouble(v['amount']);
      }
    }
    return sum;
  }

  int get _pendingChecksCount {
    int count = 0;
    for (final c in _checks) {
      if ('${c['status'] ?? ''}' == 'تحت التحصيل') count++;
    }
    return count;
  }

  List<_JsonMap> get _filteredVouchers {
    final q = _voucherQuery.trim().toLowerCase();
    return _vouchers.where((v) {
      final type = '${v['voucher_type'] ?? ''}';
      if (_voucherTypeFilter != 'الكل' && type != _voucherTypeFilter) {
        return false;
      }
      if (q.isEmpty) return true;
      final hay =
          '${v['voucher_no'] ?? ''} ${v['party_name'] ?? ''} ${v['account_name'] ?? ''} ${v['to_account_name'] ?? ''} ${v['note'] ?? ''} ${v['reference_no'] ?? ''}'
              .toLowerCase();
      return hay.contains(q);
    }).toList();
  }

  List<_JsonMap> get _filteredChecks {
    final q = _checkQuery.trim().toLowerCase();
    return _checks.where((c) {
      final status = '${c['status'] ?? ''}';
      if (_checkStatusFilter != 'الكل' && status != _checkStatusFilter) {
        return false;
      }
      if (q.isEmpty) return true;
      final hay =
          '${c['check_no'] ?? ''} ${c['party_name'] ?? ''} ${c['bank_name'] ?? ''} ${c['account_name'] ?? ''} ${c['note'] ?? ''}'
              .toLowerCase();
      return hay.contains(q);
    }).toList();
  }

  Future<void> _openAccountDialog({_JsonMap? existing}) async {
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _AccountFormDialog(existing: existing),
    );
    if (saved == true && mounted) {
      await _loadAll();
      _showSnack(
        existing == null
            ? 'تمت إضافة الحساب بنجاح'
            : 'تم تحديث بيانات الحساب بنجاح',
      );
    }
  }

  Future<void> _deleteAccount(_JsonMap acc) async {
    if (_accounts.length <= 1) {
      _showSnack(
        'يجب الإبقاء على خزينة أو حساب بنكي واحد على الأقل',
        isError: true,
      );
      return;
    }

    final name = '${acc['name'] ?? ''}';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('تأكيد حذف الحساب'),
          content: Text(
            'هل تريد حذف الحساب "$name"؟ السندات السابقة ستبقى محفوظة في السجل.',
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
              child: const Text('حذف'),
            ),
          ],
        ),
      ),
    );

    if (confirmed != true || !mounted) return;
    try {
      final db = await DbHelper.instance.database;
      await db.delete(
        'treasury_accounts',
        where: 'id = ?',
        whereArgs: [acc['id']],
      );
      if (!mounted) return;
      await _loadAll();
      _showSnack('تم حذف الحساب بنجاح');
    } catch (e) {
      _showSnack('تعذر حذف الحساب: $e', isError: true);
    }
  }

  Future<void> _openVoucherDialog({String initialType = 'قبض'}) async {
    if (_accounts.isEmpty) {
      _showSnack('أضف خزينة أو حساباً بنكياً أولاً', isError: true);
      return;
    }
    if (initialType == 'تحويل' && _accounts.length < 2) {
      _showSnack('أضف حساباً ثانياً على الأقل لإجراء التحويلات', isError: true);
      return;
    }

    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _VoucherFormDialog(
        accounts: _accounts,
        initialType: initialType,
      ),
    );
    if (saved == true && mounted) {
      await _loadAll();
      _showSnack('تم حفظ السند المالي وتحديث الأرصدة بنجاح');
    }
  }

  Future<void> _deleteVoucher(_JsonMap voucher) async {
    final voucherNo = '${voucher['voucher_no'] ?? ''}';
    final amount = _toDouble(voucher['amount']);
    final amountText = CurrencyService.instance.format(
      amount,
      currencyCode: _activeCurrencyCode(),
    );

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('تأكيد حذف السند'),
          content: Text(
            'سيتم حذف السند ($voucherNo) وعكس أثره المالي ($amountText) على أرصدة الحسابات المرتبطة. متابعة؟',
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
              child: const Text('حذف وعكس الأثر'),
            ),
          ],
        ),
      ),
    );

    if (confirmed != true || !mounted) return;

    try {
      final db = await DbHelper.instance.database;
      bool missingVoucher = false;

      await db.transaction((txn) async {
        final vRows = await txn.query(
          'treasury_vouchers',
          where: 'id = ?',
          whereArgs: [voucher['id']],
          limit: 1,
        );
        if (vRows.isEmpty) {
          missingVoucher = true;
          return;
        }

        final vData = _toMap(vRows.first);
        final vType = '${vData['voucher_type'] ?? ''}';
        final vAmount = _toDouble(vData['amount']);
        final accId = vData['account_id'];
        final toAccId = vData['to_account_id'];

        if (accId != null) {
          final rows = await txn.query(
            'treasury_accounts',
            where: 'id = ?',
            whereArgs: [accId],
            limit: 1,
          );
          if (rows.isNotEmpty) {
            final curBal = _toDouble(rows.first['balance']);
            double nextBal = curBal;
            if (vType == 'قبض') {
              nextBal = curBal - vAmount;
            } else if (vType == 'صرف' || vType == 'تحويل') {
              nextBal = curBal + vAmount;
            }
            final _SqlRow upd = {'balance': nextBal};
            await txn.update(
              'treasury_accounts',
              upd,
              where: 'id = ?',
              whereArgs: [accId],
            );
          }
        }

        if (vType == 'تحويل' && toAccId != null) {
          final rows = await txn.query(
            'treasury_accounts',
            where: 'id = ?',
            whereArgs: [toAccId],
            limit: 1,
          );
          if (rows.isNotEmpty) {
            final curBal = _toDouble(rows.first['balance']);
            final _SqlRow upd = {'balance': curBal - vAmount};
            await txn.update(
              'treasury_accounts',
              upd,
              where: 'id = ?',
              whereArgs: [toAccId],
            );
          }
        }

        await txn.delete(
          'treasury_vouchers',
          where: 'id = ?',
          whereArgs: [voucher['id']],
        );
      });

      if (!mounted) return;
      await _loadAll();
      if (missingVoucher) {
        _showSnack('هذا السند محذوف مسبقاً', isError: true);
        return;
      }
      _showSnack('تم حذف السند وعكس الأثر المالي بنجاح');
    } catch (e) {
      _showSnack('تعذر حذف السند: $e', isError: true);
    }
  }

  Future<void> _openCheckDialog() async {
    if (_accounts.isEmpty) {
      _showSnack('أضف حساباً بنكياً أو خزينة أولاً', isError: true);
      return;
    }
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _CheckFormDialog(accounts: _accounts),
    );
    if (saved == true && mounted) {
      await _loadAll();
      _showSnack('تم تسجيل الشيك بنجاح');
    }
  }

  Future<void> _updateCheckStatus(_JsonMap check, String newStatus) async {
    final checkNo = '${check['check_no'] ?? ''}';
    final amount = _toDouble(check['amount']);
    final amountText = CurrencyService.instance.format(
      amount,
      currencyCode: _activeCurrencyCode(),
    );
    final accName = '${check['account_name'] ?? ''}';
    final isSettlement = newStatus == 'محصّل' || newStatus == 'مصروف';

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text('تغيير حالة الشيك ($checkNo)'),
          content: Text(
            isSettlement
                ? 'سيتم تحديث حالة الشيك إلى "$newStatus" وتسجيل سند مالي تلقائي بقيمة $amountText على الحساب "${accName.isEmpty ? "المرتبط" : accName}". متابعة؟'
                : 'هل تريد تغيير حالة الشيك إلى "$newStatus"؟',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('إلغاء'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: newStatus == 'مرتجع' || newStatus == 'ملغي'
                    ? AppTheme.dangerRed
                    : AppTheme.primaryTeal,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('تأكيد'),
            ),
          ],
        ),
      ),
    );

    if (confirmed != true || !mounted) return;

    try {
      final db = await DbHelper.instance.database;
      String? errMsg;

      await db.transaction((txn) async {
        final chkRows = await txn.query(
          'treasury_checks',
          where: 'id = ?',
          whereArgs: [check['id']],
          limit: 1,
        );
        if (chkRows.isEmpty) {
          errMsg = 'سجل الشيك غير موجود (ربما تم حذفه)';
          return;
        }
        final chk = _toMap(chkRows.first);
        final currentStatus = '${chk['status'] ?? ''}';
        if (currentStatus != 'تحت التحصيل') {
          errMsg = 'تم تحديث حالة هذا الشيك مسبقاً إلى "$currentStatus"';
          return;
        }

        final realCheckNo = '${chk['check_no'] ?? checkNo}';
        final realCheckType = '${chk['check_type'] ?? 'وارد'}';
        final realAmount = _toDouble(chk['amount']);
        final realAccId = chk['account_id'];
        final realAccName = '${chk['account_name'] ?? accName}';
        final realParty = '${chk['party_name'] ?? ''}';

        if (isSettlement) {
          if (realAccId == null) {
            errMsg = 'لا يوجد حساب مرتبط بهذا الشيك لتنفيذ $newStatus';
            return;
          }
          final rows = await txn.query(
            'treasury_accounts',
            where: 'id = ?',
            whereArgs: [realAccId],
            limit: 1,
          );
          if (rows.isEmpty) {
            errMsg = 'الحساب المرتبط بالشيك غير موجود (ربما تم حذفه)';
            return;
          }
          final curBal = _toDouble(rows.first['balance']);
          final liveAccName = '${rows.first['name'] ?? realAccName}';
          if (newStatus == 'مصروف' && realAmount > curBal) {
            errMsg = 'الرصيد غير كافٍ في الحساب "$liveAccName" لصرف الشيك';
            return;
          }
          final nextBal = newStatus == 'محصّل'
              ? curBal + realAmount
              : curBal - realAmount;
          final _SqlRow accUpd = {'balance': nextBal};
          await txn.update(
            'treasury_accounts',
            accUpd,
            where: 'id = ?',
            whereArgs: [realAccId],
          );

          final _SqlRow voucherRow = {
            'voucher_no': _refCode(newStatus == 'محصّل' ? 'RCP' : 'PAY'),
            'voucher_type': newStatus == 'محصّل' ? 'قبض' : 'صرف',
            'account_id': realAccId,
            'account_name': liveAccName,
            'to_account_id': null,
            'to_account_name': '',
            'party_name': realParty,
            'amount': realAmount,
            'payment_method': 'شيك',
            'reference_no': realCheckNo,
            'note':
                'سند تلقائي نتيجة $newStatus شيك $realCheckType رقم $realCheckNo',
            'date': _formatNow(),
          };
          await txn.insert('treasury_vouchers', voucherRow);
        }

        final _SqlRow checkUpd = {'status': newStatus};
        await txn.update(
          'treasury_checks',
          checkUpd,
          where: 'id = ?',
          whereArgs: [check['id']],
        );
      });

      if (!mounted) return;
      final msg = errMsg;
      if (msg != null) {
        await _loadAll();
        _showSnack(msg, isError: true);
        return;
      }

      await _loadAll();
      _showSnack('تم تحديث حالة الشيك إلى "$newStatus" بنجاح');
    } catch (e) {
      _showSnack('تعذر تحديث حالة الشيك: $e', isError: true);
    }
  }

  Future<void> _deleteCheck(_JsonMap check) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('حذف سجل الشيك'),
          content: Text(
            'هل تريد حذف سجل الشيك (${check['check_no'] ?? ''})؟ لن يؤثر ذلك على السندات المرحلة مسبقاً.',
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
              child: const Text('حذف'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      final db = await DbHelper.instance.database;
      await db.delete(
        'treasury_checks',
        where: 'id = ?',
        whereArgs: [check['id']],
      );
      if (!mounted) return;
      await _loadAll();
      _showSnack('تم حذف سجل الشيك');
    } catch (e) {
      _showSnack('تعذر حذف الشيك: $e', isError: true);
    }
  }

  Future<void> _openClosureDialog() async {
    if (_accounts.isEmpty) {
      _showSnack(
        'أضف خزينة أو حساباً أولاً قبل تنفيذ إقفال الصندوق',
        isError: true,
      );
      return;
    }
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _ClosureFormDialog(
        accounts: _accounts,
        vouchers: _vouchers,
      ),
    );
    if (saved == true && mounted) {
      await _loadAll();
      _showSnack('تم اعتماد إقفال الصندوق وحفظ التقرير بنجاح');
    }
  }

  Future<void> _deleteClosure(_JsonMap cl) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('حذف سجل الإقفال'),
          content: Text('هل تريد حذف سجل الإقفال (${cl['closure_no'] ?? ''})؟'),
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
      final db = await DbHelper.instance.database;
      await db.delete(
        'treasury_closures',
        where: 'id = ?',
        whereArgs: [cl['id']],
      );
      if (!mounted) return;
      await _loadAll();
      _showSnack('تم حذف سجل الإقفال');
    } catch (e) {
      _showSnack('تعذر حذف سجل الإقفال: $e', isError: true);
    }
  }

  Future<void> _printVoucherPdf(_JsonMap v) async {
    try {
      await _loadPdfFontsIfAvailable();
      final baseFont = _pdfRegularFont ?? _pdfBoldFont;
      final boldFont = _pdfBoldFont ?? _pdfRegularFont;
      final hasArabicFont = baseFont != null;
      final activeCurrency = _activeCurrencyCode();
      final theme = baseFont != null
          ? pw.ThemeData.withFont(base: baseFont, bold: boldFont ?? baseFont)
          : null;

      final doc = pw.Document();
      final vNo = '${v['voucher_no'] ?? '-'}';
      final vType = '${v['voucher_type'] ?? ''}';
      final enType = vType == 'قبض'
          ? 'Receipt Voucher'
          : (vType == 'صرف' ? 'Payment Voucher' : 'Account Transfer Voucher');
      final date = '${v['date'] ?? '-'}';
      final amount = _toDouble(v['amount']);
      final amountText = _pdfMoney(
        amount,
        currencyCode: activeCurrency,
        hasArabicFont: hasArabicFont,
      );
      final accName = _pdfDisplayText(
        '${v['account_name'] ?? ''}',
        'Account',
        hasArabicFont: hasArabicFont,
      );
      final toName = _pdfDisplayText(
        '${v['to_account_name'] ?? ''}',
        'Target Account',
        hasArabicFont: hasArabicFont,
      );
      final party = _pdfDisplayText(
        '${v['party_name'] ?? ''}',
        '-',
        hasArabicFont: hasArabicFont,
      );
      final method = _pdfDisplayText(
        '${v['payment_method'] ?? ''}',
        'Cash',
        hasArabicFont: hasArabicFont,
      );
      final ref = _pdfDisplayText(
        '${v['reference_no'] ?? ''}',
        '-',
        hasArabicFont: hasArabicFont,
      );
      final note = _pdfDisplayText(
        '${v['note'] ?? ''}',
        '-',
        hasArabicFont: hasArabicFont,
      );

      doc.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a5,
          margin: const pw.EdgeInsets.all(24),
          theme: theme,
          build: (pw.Context ctx) {
            return pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(
                  'ONYX NEBRAS ERP',
                  style: pw.TextStyle(
                    fontSize: 16,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
                pw.SizedBox(height: 2),
                pw.Text(
                  enType,
                  style: pw.TextStyle(
                    fontSize: 12.5,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
                pw.Divider(height: 18),
                pw.Text(
                  'Voucher No: $vNo',
                  style: const pw.TextStyle(fontSize: 10),
                ),
                pw.SizedBox(height: 4),
                pw.Text(
                  'Date: $date',
                  style: const pw.TextStyle(fontSize: 10),
                ),
                pw.SizedBox(height: 4),
                pw.Text(
                  'Account: $accName',
                  textDirection: _textDir(accName, hasArabicFont: hasArabicFont),
                  style: const pw.TextStyle(fontSize: 10),
                ),
                if (vType == 'تحويل') ...[
                  pw.SizedBox(height: 4),
                  pw.Text(
                    'To Account: $toName',
                    textDirection: _textDir(
                      toName,
                      hasArabicFont: hasArabicFont,
                    ),
                    style: const pw.TextStyle(fontSize: 10),
                  ),
                ],
                pw.SizedBox(height: 4),
                pw.Text(
                  'Party: $party',
                  textDirection: _textDir(party, hasArabicFont: hasArabicFont),
                  style: const pw.TextStyle(fontSize: 10),
                ),
                pw.SizedBox(height: 4),
                pw.Text(
                  'Method: $method   |   Ref: $ref',
                  textDirection: _textDir(
                    '$method $ref',
                    hasArabicFont: hasArabicFont,
                  ),
                  style: const pw.TextStyle(fontSize: 10),
                ),
                pw.Divider(height: 18),
                pw.Row(
                  mainAxisSize: pw.MainAxisSize.min,
                  children: [
                    pw.Text(
                      'Amount:',
                      style: pw.TextStyle(
                        fontSize: 15,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                    pw.SizedBox(width: 6),
                    pw.Text(
                      amountText,
                      textDirection: _textDir(
                        amountText,
                        hasArabicFont: hasArabicFont,
                      ),
                      style: pw.TextStyle(
                        fontSize: 15,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                  ],
                ),
                pw.SizedBox(height: 8),
                pw.Text(
                  'Note: $note',
                  textDirection: _textDir(note, hasArabicFont: hasArabicFont),
                  style: const pw.TextStyle(fontSize: 9.5),
                ),
                pw.SizedBox(height: 26),
                pw.BarcodeWidget(
                  barcode: pw.Barcode.code128(),
                  data: _safeBarcode(vNo, 'VOUCHER-001'),
                  width: 155,
                  height: 36,
                  drawText: false,
                ),
              ],
            );
          },
        ),
      );

      await Printing.layoutPdf(
        onLayout: (PdfPageFormat format) async => doc.save(),
        name: 'onyx_voucher.pdf',
      );
    } catch (e) {
      _showSnack('تعذر طباعة السند: $e', isError: true);
    }
  }

  Future<void> _printClosurePdf(_JsonMap cl) async {
    try {
      await _loadPdfFontsIfAvailable();
      final baseFont = _pdfRegularFont ?? _pdfBoldFont;
      final boldFont = _pdfBoldFont ?? _pdfRegularFont;
      final hasArabicFont = baseFont != null;
      final activeCurrency = _activeCurrencyCode();
      final theme = baseFont != null
          ? pw.ThemeData.withFont(base: baseFont, bold: boldFont ?? baseFont)
          : null;

      final doc = pw.Document();
      final cNo = '${cl['closure_no'] ?? '-'}';
      final date = '${cl['closure_date'] ?? '-'}';
      final acc = _pdfDisplayText(
        '${cl['account_name'] ?? ''}',
        'Cash Box',
        hasArabicFont: hasArabicFont,
      );
      final closedBy = _pdfDisplayText(
        '${cl['closed_by'] ?? ''}',
        '-',
        hasArabicFont: hasArabicFont,
      );
      final opening = _toDouble(cl['opening_balance']);
      final receipts = _toDouble(cl['total_receipts']);
      final payments = _toDouble(cl['total_payments']);
      final expected = _toDouble(cl['expected_balance']);
      final actual = _toDouble(cl['actual_balance']);
      final variance = _toDouble(cl['variance']);
      final isMatched = variance.abs() < 0.005;
      final varianceText = isMatched
          ? _pdfMoney(
              0,
              currencyCode: activeCurrency,
              hasArabicFont: hasArabicFont,
            )
          : '${variance > 0 ? "+" : "-"}${_pdfMoney(variance.abs(), currencyCode: activeCurrency, hasArabicFont: hasArabicFont)}';

      doc.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.roll80,
          margin: const pw.EdgeInsets.all(10),
          theme: theme,
          build: (pw.Context ctx) {
            return pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.center,
              children: [
                pw.Text(
                  'ONYX NEBRAS ERP',
                  style: pw.TextStyle(
                    fontSize: 12.5,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
                pw.Text(
                  'Daily Cash Closure Report',
                  style: const pw.TextStyle(fontSize: 8.5),
                ),
                pw.Divider(),
                _pdfPair('Closure No:', cNo),
                _pdfPair('Date:', date),
                _pdfPair(
                  'Account:',
                  acc,
                  hasArabicFont: hasArabicFont,
                ),
                _pdfPair(
                  'Closed By:',
                  closedBy,
                  hasArabicFont: hasArabicFont,
                ),
                pw.Divider(),
                _pdfPair(
                  'Opening:',
                  _pdfMoney(
                    opening,
                    currencyCode: activeCurrency,
                    hasArabicFont: hasArabicFont,
                  ),
                  hasArabicFont: hasArabicFont,
                ),
                _pdfPair(
                  'Receipts (+):',
                  _pdfMoney(
                    receipts,
                    currencyCode: activeCurrency,
                    hasArabicFont: hasArabicFont,
                  ),
                  hasArabicFont: hasArabicFont,
                ),
                _pdfPair(
                  'Payments (-):',
                  _pdfMoney(
                    payments,
                    currencyCode: activeCurrency,
                    hasArabicFont: hasArabicFont,
                  ),
                  hasArabicFont: hasArabicFont,
                ),
                _pdfPair(
                  'Expected:',
                  _pdfMoney(
                    expected,
                    currencyCode: activeCurrency,
                    hasArabicFont: hasArabicFont,
                  ),
                  bold: true,
                  hasArabicFont: hasArabicFont,
                ),
                _pdfPair(
                  'Actual Count:',
                  _pdfMoney(
                    actual,
                    currencyCode: activeCurrency,
                    hasArabicFont: hasArabicFont,
                  ),
                  bold: true,
                  hasArabicFont: hasArabicFont,
                ),
                _pdfPair(
                  'Variance:',
                  varianceText,
                  bold: true,
                  hasArabicFont: hasArabicFont,
                ),
                pw.SizedBox(height: 10),
                pw.BarcodeWidget(
                  barcode: pw.Barcode.code128(),
                  data: _safeBarcode(cNo, 'CLS-001'),
                  width: 140,
                  height: 32,
                  drawText: false,
                ),
              ],
            );
          },
        ),
      );

      await Printing.layoutPdf(
        onLayout: (PdfPageFormat format) async => doc.save(),
        name: 'onyx_closure.pdf',
      );
    } catch (e) {
      _showSnack('تعذر طباعة تقرير الإقفال: $e', isError: true);
    }
  }

  Future<void> _printTreasuryReportPdf() async {
    try {
      await _loadPdfFontsIfAvailable();
      final baseFont = _pdfRegularFont ?? _pdfBoldFont;
      final boldFont = _pdfBoldFont ?? _pdfRegularFont;
      final hasArabicFont = baseFont != null;
      final activeCurrency = _activeCurrencyCode();
      final theme = baseFont != null
          ? pw.ThemeData.withFont(base: baseFont, bold: boldFont ?? baseFont)
          : null;

      final doc = pw.Document();
      final List<pw.TableRow> accRows = [];
      accRows.add(
        pw.TableRow(
          decoration: const pw.BoxDecoration(color: PdfColors.grey300),
          children: [
            _pdfCell('Account', bold: true),
            _pdfCell('Code', bold: true),
            _pdfCell('Currency', bold: true),
            _pdfCell('Balance', bold: true),
          ],
        ),
      );

      for (final a in _accounts) {
        accRows.add(
          pw.TableRow(
            children: [
              _pdfCell(
                _pdfDisplayText(
                  '${a['name'] ?? ''}',
                  'Account #${a['id'] ?? ''}',
                  hasArabicFont: hasArabicFont,
                ),
                hasArabicFont: hasArabicFont,
              ),
              _pdfCell(
                _pdfDisplayText(
                  '${a['account_no'] ?? ''}',
                  '-',
                  hasArabicFont: hasArabicFont,
                ),
                hasArabicFont: hasArabicFont,
              ),
              _pdfCell(activeCurrency),
              _pdfCell(
                _pdfMoney(
                  _toDouble(a['balance']),
                  currencyCode: activeCurrency,
                  hasArabicFont: hasArabicFont,
                ),
                hasArabicFont: hasArabicFont,
              ),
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
                'ONYX NEBRAS ERP - Treasury & Banks Summary',
                style: pw.TextStyle(
                  fontSize: 15,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
              pw.SizedBox(height: 6),
              pw.Wrap(
                spacing: 14,
                runSpacing: 4,
                children: [
                  _pdfInlineStat('Date:', _formatNow()),
                  _pdfInlineStat(
                    'Total Liquidity:',
                    _pdfMoney(
                      _totalBalance,
                      currencyCode: activeCurrency,
                      hasArabicFont: hasArabicFont,
                    ),
                    hasArabicFont: hasArabicFont,
                  ),
                  _pdfInlineStat(
                    'Receipts:',
                    _pdfMoney(
                      _totalReceipts,
                      currencyCode: activeCurrency,
                      hasArabicFont: hasArabicFont,
                    ),
                    hasArabicFont: hasArabicFont,
                  ),
                  _pdfInlineStat(
                    'Payments:',
                    _pdfMoney(
                      _totalPayments,
                      currencyCode: activeCurrency,
                      hasArabicFont: hasArabicFont,
                    ),
                    hasArabicFont: hasArabicFont,
                  ),
                  _pdfInlineStat('Pending Checks:', '$_pendingChecksCount'),
                ],
              ),
              pw.Divider(height: 18),
              pw.Table(
                border: pw.TableBorder.all(width: 0.5, color: PdfColors.grey600),
                columnWidths: {
                  0: const pw.FlexColumnWidth(2.2),
                  1: const pw.FlexColumnWidth(1.3),
                  2: const pw.FlexColumnWidth(0.9),
                  3: const pw.FlexColumnWidth(1.5),
                },
                children: accRows,
              ),
            ];
          },
        ),
      );

      await Printing.layoutPdf(
        onLayout: (PdfPageFormat format) async => doc.save(),
        name: 'onyx_treasury_summary.pdf',
      );
    } catch (e) {
      _showSnack('تعذر تصدير تقرير الخزينة PDF: $e', isError: true);
    }
  }

  pw.Widget _pdfInlineStat(
    String label,
    String value, {
    bool hasArabicFont = false,
  }) {
    return pw.Row(
      mainAxisSize: pw.MainAxisSize.min,
      children: [
        pw.Text(label, style: const pw.TextStyle(fontSize: 9.2)),
        pw.SizedBox(width: 3),
        pw.Text(
          value,
          textDirection: _textDir(value, hasArabicFont: hasArabicFont),
          style: pw.TextStyle(
            fontSize: 9.2,
            fontWeight: pw.FontWeight.bold,
          ),
        ),
      ],
    );
  }

  pw.Widget _pdfPair(
    String k,
    String v, {
    bool bold = false,
    bool hasArabicFont = false,
  }) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 1.5),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text(
            k,
            style: pw.TextStyle(
              fontSize: 8,
              fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
            ),
          ),
          pw.Text(
            v,
            textDirection: _textDir(v, hasArabicFont: hasArabicFont),
            style: pw.TextStyle(
              fontSize: 8,
              fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
            ),
          ),
        ],
      ),
    );
  }

  pw.Widget _pdfCell(
    String text, {
    bool bold = false,
    bool hasArabicFont = false,
  }) {
    return pw.Padding(
      padding: const pw.EdgeInsets.all(6),
      child: pw.Text(
        text,
        textDirection: _textDir(text, hasArabicFont: hasArabicFont),
        style: pw.TextStyle(
          fontSize: 9,
          fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
        ),
      ),
    );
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

    return ValueListenableBuilder<String>(
      valueListenable: CurrencyService.instance.codeNotifier,
      builder: (context, activeCurrency, _) {
        return LayoutBuilder(
          builder: (context, constraints) {
            final isWide = constraints.maxWidth >= 820;

            if (_loading) {
              return const Padding(
                padding: EdgeInsets.symmetric(vertical: 60),
                child: Center(child: CircularProgressIndicator()),
              );
            }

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
                      'إجمالي السيولة',
                      CurrencyService.instance.format(
                        _totalBalance,
                        currencyCode: activeCurrency,
                      ),
                      Icons.account_balance_wallet_rounded,
                      AppTheme.primaryTeal,
                      isDark,
                    ),
                    _statCard(
                      'إجمالي المقبوضات',
                      CurrencyService.instance.format(
                        _totalReceipts,
                        currencyCode: activeCurrency,
                      ),
                      Icons.trending_up_rounded,
                      AppTheme.successGreen,
                      isDark,
                    ),
                    _statCard(
                      'إجمالي المدفوعات',
                      CurrencyService.instance.format(
                        _totalPayments,
                        currencyCode: activeCurrency,
                      ),
                      Icons.trending_down_rounded,
                      AppTheme.dangerRed,
                      isDark,
                    ),
                    _statCard(
                      'شيكات تحت التحصيل',
                      '$_pendingChecksCount',
                      Icons.fact_check_rounded,
                      _pendingChecksCount > 0
                          ? AppTheme.accentGold
                          : AppTheme.brightTeal,
                      isDark,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                _buildTabSwitch(isDark, borderColor, mutedColor),
                const SizedBox(height: 12),
                if (_activeTab == 0)
                  _buildAccountsTab(
                    isDark,
                    isWide,
                    titleColor,
                    mutedColor,
                    borderColor,
                    activeCurrency,
                  )
                else if (_activeTab == 1)
                  _buildVouchersTab(
                    isDark,
                    isWide,
                    titleColor,
                    mutedColor,
                    borderColor,
                    activeCurrency,
                  )
                else if (_activeTab == 2)
                  _buildChecksTab(
                    isDark,
                    isWide,
                    titleColor,
                    mutedColor,
                    borderColor,
                    activeCurrency,
                  )
                else
                  _buildClosuresTab(
                    isDark,
                    isWide,
                    titleColor,
                    mutedColor,
                    borderColor,
                    activeCurrency,
                  ),
              ],
            );
          },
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
    final primaryLabel = _activeTab == 1
        ? 'سند مالي جديد'
        : (_activeTab == 2
            ? 'تسجيل شيك'
            : (_activeTab == 3 ? 'إقفال صندوق' : 'إضافة حساب'));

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
                'الخزينة والبنوك والسندات المالية',
                style: TextStyle(
                  fontSize: isWide ? 18 : 15.5,
                  fontWeight: FontWeight.w800,
                  color: titleColor,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                'إدارة الصناديق والحسابات البنكية • القبض والصرف • الشيكات • إقفال اليومية',
                style: TextStyle(fontSize: 11.5, color: mutedColor),
              ),
            ],
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: _printTreasuryReportPdf,
                icon: const Icon(Icons.picture_as_pdf_rounded, size: 17),
                label: const Text('تقرير PDF'),
              ),
              OutlinedButton.icon(
                onPressed: _loadAll,
                icon: const Icon(Icons.refresh_rounded, size: 17),
                label: const Text('تحديث'),
              ),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryTeal,
                  foregroundColor: Colors.white,
                ),
                onPressed: () {
                  if (_activeTab == 1) {
                    _openVoucherDialog(initialType: 'قبض');
                  } else if (_activeTab == 2) {
                    _openCheckDialog();
                  } else if (_activeTab == 3) {
                    _openClosureDialog();
                  } else {
                    _openAccountDialog();
                  }
                },
                icon: const Icon(Icons.add_rounded, size: 19),
                label: Text(
                  primaryLabel,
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
          _tabChip(
            0,
            'الحسابات (${_accounts.length})',
            Icons.account_balance_outlined,
            mutedColor,
          ),
          _tabChip(
            1,
            'السندات (${_vouchers.length})',
            Icons.receipt_long_outlined,
            mutedColor,
          ),
          _tabChip(
            2,
            'الشيكات (${_checks.length})',
            Icons.fact_check_outlined,
            mutedColor,
          ),
          _tabChip(
            3,
            'الإقفالات (${_closures.length})',
            Icons.lock_clock_rounded,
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

  Widget _buildAccountsTab(
    bool isDark,
    bool isWide,
    Color titleColor,
    Color mutedColor,
    Color borderColor,
    String activeCurrency,
  ) {
    final rowBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(isWide ? 18 : 12),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                'الخزائن والحسابات البنكية (${_accounts.length})',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                  color: titleColor,
                ),
              ),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  OutlinedButton.icon(
                    onPressed: () => _openVoucherDialog(initialType: 'قبض'),
                    icon: const Icon(
                      Icons.arrow_downward_rounded,
                      size: 16,
                      color: AppTheme.successGreen,
                    ),
                    label: const Text('سند قبض'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _openVoucherDialog(initialType: 'صرف'),
                    icon: const Icon(
                      Icons.arrow_upward_rounded,
                      size: 16,
                      color: AppTheme.dangerRed,
                    ),
                    label: const Text('سند صرف'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _openVoucherDialog(initialType: 'تحويل'),
                    icon: const Icon(
                      Icons.swap_horiz_rounded,
                      size: 16,
                      color: AppTheme.primaryTeal,
                    ),
                    label: const Text('تحويل'),
                  ),
                ],
              ),
            ],
          ),
          const Divider(height: 16),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: _accounts.length,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: isWide ? 2 : 1,
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              mainAxisExtent: 126,
            ),
            itemBuilder: (ctx, idx) {
              final acc = _accounts[idx];
              final name = '${acc['name'] ?? ''}';
              final accType = '${acc['account_type'] ?? 'خزينة نقدية'}';
              final accNo = '${acc['account_no'] ?? ''}'.trim();
              final savedCurrency = '${acc['currency'] ?? ''}'.trim();
              final currency =
                  savedCurrency.isEmpty ? activeCurrency : savedCurrency;
              final balance = _toDouble(acc['balance']);
              final notes = '${acc['notes'] ?? ''}'.trim();

              final isBank = accType.contains('بنك');
              final isCard =
                  accType.contains('Visa') || accType.contains('نقطة بيع');
              final iconData = isCard
                  ? Icons.credit_card_rounded
                  : (isBank
                      ? Icons.account_balance_rounded
                      : Icons.payments_rounded);
              final accent = isCard
                  ? AppTheme.accentGold
                  : (isBank ? AppTheme.brightTeal : AppTheme.primaryTeal);

              return Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: rowBg,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: borderColor),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        CircleAvatar(
                          radius: 19,
                          backgroundColor: _tint(accent, 0.16),
                          child: Icon(iconData, color: accent, size: 20),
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
                                  fontSize: 13.5,
                                  color: titleColor,
                                ),
                              ),
                              Text(
                                '$accType${accNo.isEmpty ? "" : "  •  $accNo"}',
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
                        _badge(currency, accent, isDark),
                      ],
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerRight,
                                child: Text(
                                  CurrencyService.instance.format(
                                    balance,
                                    currencyCode: activeCurrency,
                                  ),
                                  style: TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w900,
                                    color: balance < 0
                                        ? AppTheme.dangerRed
                                        : (isDark
                                            ? AppTheme.lightGold
                                            : AppTheme.primaryTeal),
                                  ),
                                ),
                              ),
                              if (notes.isNotEmpty)
                                Text(
                                  notes,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    color: mutedColor,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: 'تعديل الحساب',
                              onPressed: () =>
                                  _openAccountDialog(existing: acc),
                              icon: Icon(
                                Icons.edit_outlined,
                                size: 19,
                                color: isDark
                                    ? AppTheme.lightGold
                                    : AppTheme.primaryTeal,
                              ),
                            ),
                            IconButton(
                              tooltip: 'حذف الحساب',
                              onPressed: () => _deleteAccount(acc),
                              icon: const Icon(
                                Icons.delete_outline_rounded,
                                size: 19,
                                color: AppTheme.dangerRed,
                              ),
                            ),
                          ],
                        ),
                      ],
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

  Widget _buildVouchersTab(
    bool isDark,
    bool isWide,
    Color titleColor,
    Color mutedColor,
    Color borderColor,
    String activeCurrency,
  ) {
    final list = _filteredVouchers;
    final rowBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(isWide ? 18 : 12),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: isWide ? 340 : double.infinity,
                child: TextField(
                  controller: _voucherSearchCtrl,
                  onChanged: (v) => setState(() => _voucherQuery = v),
                  decoration: InputDecoration(
                    hintText: 'بحث برقم السند أو الطرف أو الحساب...',
                    prefixIcon: const Icon(Icons.search_rounded),
                    isDense: true,
                    suffixIcon: _voucherQuery.isNotEmpty
                        ? IconButton(
                            onPressed: () {
                              _voucherSearchCtrl.clear();
                              setState(() => _voucherQuery = '');
                            },
                            icon: const Icon(Icons.clear_rounded),
                          )
                        : null,
                  ),
                ),
              ),
              Wrap(
                spacing: 6,
                children: _voucherFilters.map((f) {
                  return ChoiceChip(
                    label: Text(f, style: const TextStyle(fontSize: 11.5)),
                    selected: _voucherTypeFilter == f,
                    selectedColor: _tint(AppTheme.primaryTeal, 0.24),
                    onSelected: (_) => setState(() => _voucherTypeFilter = f),
                  );
                }).toList(),
              ),
            ],
          ),
          const Divider(height: 20),
          if (list.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 30),
              child: Center(
                child: Text(
                  'لا توجد سندات مالية مطابقة للعرض',
                  style: TextStyle(color: mutedColor, fontSize: 13),
                ),
              ),
            )
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: list.length,
              separatorBuilder: (ctx, idx) => const SizedBox(height: 8),
              itemBuilder: (ctx, idx) {
                final v = list[idx];
                final type = '${v['voucher_type'] ?? ''}';
                final isReceipt = type == 'قبض';
                final isTransfer = type == 'تحويل';
                final col = isReceipt
                    ? AppTheme.successGreen
                    : (isTransfer ? AppTheme.brightTeal : AppTheme.dangerRed);
                final amount = _toDouble(v['amount']);
                final amountText = CurrencyService.instance.format(
                  amount,
                  currencyCode: activeCurrency,
                );
                final accName = '${v['account_name'] ?? ''}';
                final toName = '${v['to_account_name'] ?? ''}';
                final party = '${v['party_name'] ?? ''}'.trim();
                final note = '${v['note'] ?? ''}'.trim();

                return Container(
                  padding: EdgeInsets.symmetric(
                    horizontal: isWide ? 14 : 10,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: rowBg,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: borderColor),
                  ),
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 18,
                        backgroundColor: _tint(col, 0.15),
                        child: Icon(
                          isReceipt
                              ? Icons.arrow_downward_rounded
                              : (isTransfer
                                  ? Icons.swap_horiz_rounded
                                  : Icons.arrow_upward_rounded),
                          color: col,
                          size: 19,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  isTransfer
                                      ? '$accName ← $toName'
                                      : (party.isEmpty ? accName : party),
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 13,
                                    color: titleColor,
                                  ),
                                ),
                                _badge(type, col, isDark),
                                _badge(
                                  '${v['payment_method'] ?? 'نقداً'}',
                                  AppTheme.primaryTeal,
                                  isDark,
                                ),
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${v['voucher_no'] ?? '-'}  •  ${v['date'] ?? '-'}  •  $accName',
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
                      const SizedBox(width: 6),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 120),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            '${isReceipt ? "+" : (isTransfer ? "" : "-")}$amountText',
                            style: TextStyle(
                              fontWeight: FontWeight.w900,
                              fontSize: 13.5,
                              color: col,
                            ),
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'طباعة السند PDF',
                        onPressed: () => _printVoucherPdf(v),
                        icon: Icon(
                          Icons.print_rounded,
                          size: 19,
                          color: isDark
                              ? AppTheme.lightGold
                              : AppTheme.primaryTeal,
                        ),
                      ),
                      IconButton(
                        tooltip: 'حذف وعكس الأثر',
                        onPressed: () => _deleteVoucher(v),
                        icon: const Icon(
                          Icons.delete_outline_rounded,
                          size: 19,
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

  Widget _buildChecksTab(
    bool isDark,
    bool isWide,
    Color titleColor,
    Color mutedColor,
    Color borderColor,
    String activeCurrency,
  ) {
    final list = _filteredChecks;
    final rowBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(isWide ? 18 : 12),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: isWide ? 320 : double.infinity,
                child: TextField(
                  controller: _checkSearchCtrl,
                  onChanged: (v) => setState(() => _checkQuery = v),
                  decoration: InputDecoration(
                    hintText: 'بحث برقم الشيك أو الطرف أو البنك...',
                    prefixIcon: const Icon(Icons.search_rounded),
                    isDense: true,
                    suffixIcon: _checkQuery.isNotEmpty
                        ? IconButton(
                            onPressed: () {
                              _checkSearchCtrl.clear();
                              setState(() => _checkQuery = '');
                            },
                            icon: const Icon(Icons.clear_rounded),
                          )
                        : null,
                  ),
                ),
              ),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: _checkFilters.map((st) {
                  return ChoiceChip(
                    label: Text(st, style: const TextStyle(fontSize: 11)),
                    selected: _checkStatusFilter == st,
                    selectedColor: _tint(AppTheme.primaryTeal, 0.24),
                    onSelected: (_) => setState(() => _checkStatusFilter = st),
                  );
                }).toList(),
              ),
            ],
          ),
          const Divider(height: 20),
          if (list.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 30),
              child: Center(
                child: Text(
                  'لا توجد شيكات مسجلة مطابقة للعرض',
                  style: TextStyle(color: mutedColor, fontSize: 13),
                ),
              ),
            )
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: list.length,
              separatorBuilder: (ctx, idx) => const SizedBox(height: 8),
              itemBuilder: (ctx, idx) {
                final c = list[idx];
                final checkNo = '${c['check_no'] ?? '-'}';
                final checkType = '${c['check_type'] ?? 'وارد'}';
                final status = '${c['status'] ?? 'تحت التحصيل'}';
                final isPending = status == 'تحت التحصيل';
                final isIncoming = checkType == 'وارد';
                final amount = _toDouble(c['amount']);

                final stColor = status == 'محصّل' || status == 'مصروف'
                    ? AppTheme.successGreen
                    : (isPending ? AppTheme.accentGold : AppTheme.dangerRed);

                return Container(
                  padding: EdgeInsets.symmetric(
                    horizontal: isWide ? 14 : 10,
                    vertical: 10,
                  ),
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
                          CircleAvatar(
                            radius: 18,
                            backgroundColor: _tint(stColor, 0.15),
                            child: Icon(
                              Icons.fact_check_rounded,
                              color: stColor,
                              size: 19,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Text(
                                      '${c['party_name'] ?? ''}',
                                      style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 13.5,
                                        color: titleColor,
                                      ),
                                    ),
                                    _badge(
                                      'شيك $checkType',
                                      AppTheme.primaryTeal,
                                      isDark,
                                    ),
                                    _badge(status, stColor, isDark),
                                  ],
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'رقم: $checkNo  •  ${c['bank_name'] ?? '-'}  •  استحقاق: ${c['due_date'] ?? '-'}',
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
                          const SizedBox(width: 8),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 125),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(
                                CurrencyService.instance.format(
                                  amount,
                                  currencyCode: activeCurrency,
                                ),
                                style: TextStyle(
                                  fontWeight: FontWeight.w900,
                                  fontSize: 14,
                                  color: titleColor,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            'الحساب المرتبط: ${c['account_name'] ?? '-'}  •  إصدار: ${c['issue_date'] ?? '-'}',
                            style: TextStyle(fontSize: 10.5, color: mutedColor),
                          ),
                          Wrap(
                            spacing: 4,
                            children: [
                              if (isPending) ...[
                                TextButton.icon(
                                  onPressed: () => _updateCheckStatus(
                                    c,
                                    isIncoming ? 'محصّل' : 'مصروف',
                                  ),
                                  icon: const Icon(
                                    Icons.check_circle_outline_rounded,
                                    size: 16,
                                    color: AppTheme.successGreen,
                                  ),
                                  label: Text(
                                    isIncoming ? 'تحصيل' : 'صرف',
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      color: AppTheme.successGreen,
                                    ),
                                  ),
                                ),
                                TextButton.icon(
                                  onPressed: () =>
                                      _updateCheckStatus(c, 'مرتجع'),
                                  icon: const Icon(
                                    Icons.assignment_return_outlined,
                                    size: 16,
                                    color: AppTheme.accentGold,
                                  ),
                                  label: const Text(
                                    'مرتجع',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: AppTheme.accentGold,
                                    ),
                                  ),
                                ),
                                TextButton.icon(
                                  onPressed: () =>
                                      _updateCheckStatus(c, 'ملغي'),
                                  icon: const Icon(
                                    Icons.cancel_outlined,
                                    size: 16,
                                    color: AppTheme.dangerRed,
                                  ),
                                  label: const Text(
                                    'إلغاء',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: AppTheme.dangerRed,
                                    ),
                                  ),
                                ),
                              ],
                              IconButton(
                                tooltip: 'حذف سجل الشيك',
                                onPressed: () => _deleteCheck(c),
                                icon: const Icon(
                                  Icons.delete_outline_rounded,
                                  size: 19,
                                  color: AppTheme.dangerRed,
                                ),
                              ),
                            ],
                          ),
                        ],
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

  Widget _buildClosuresTab(
    bool isDark,
    bool isWide,
    Color titleColor,
    Color mutedColor,
    Color borderColor,
    String activeCurrency,
  ) {
    final rowBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(isWide ? 18 : 12),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'سجل إقفالات الصندوق واليومية (${_closures.length})',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                  color: titleColor,
                ),
              ),
              TextButton.icon(
                onPressed: _openClosureDialog,
                icon: const Icon(Icons.lock_clock_rounded, size: 17),
                label: const Text('إقفال جديد'),
              ),
            ],
          ),
          const Divider(height: 16),
          if (_closures.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 30),
              child: Center(
                child: Text(
                  'لا توجد تقارير إقفال مسجلة حتى الآن',
                  style: TextStyle(color: mutedColor, fontSize: 13),
                ),
              ),
            )
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: _closures.length,
              separatorBuilder: (ctx, idx) => const SizedBox(height: 8),
              itemBuilder: (ctx, idx) {
                final cl = _closures[idx];
                final expected = _toDouble(cl['expected_balance']);
                final actual = _toDouble(cl['actual_balance']);
                final variance = _toDouble(cl['variance']);
                final isMatched = variance.abs() < 0.005;
                final varColor = isMatched
                    ? AppTheme.successGreen
                    : (variance > 0 ? AppTheme.brightTeal : AppTheme.dangerRed);
                final varLabel = isMatched
                    ? 'مطابق'
                    : (variance > 0
                        ? 'فائض +${CurrencyService.instance.format(variance, currencyCode: activeCurrency)}'
                        : 'عجز -${CurrencyService.instance.format(variance.abs(), currencyCode: activeCurrency)}');

                return Container(
                  padding: EdgeInsets.symmetric(
                    horizontal: isWide ? 14 : 10,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: rowBg,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: borderColor),
                  ),
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 18,
                        backgroundColor: _tint(varColor, 0.15),
                        child: Icon(
                          Icons.lock_clock_rounded,
                          color: varColor,
                          size: 19,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              children: [
                                Text(
                                  '${cl['account_name'] ?? ''}',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 13.5,
                                    color: titleColor,
                                  ),
                                ),
                                _badge(varLabel, varColor, isDark),
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${cl['closure_no'] ?? '-'}  •  ${cl['closure_date'] ?? '-'}  •  المسؤول: ${cl['closed_by'] ?? '-'}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 10.5,
                                color: mutedColor,
                              ),
                            ),
                            Text(
                              'المتوقع: ${CurrencyService.instance.format(expected, currencyCode: activeCurrency)}  •  الفعلي: ${CurrencyService.instance.format(actual, currencyCode: activeCurrency)}',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 11, color: mutedColor),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'طباعة إقفال 80mm',
                        onPressed: () => _printClosurePdf(cl),
                        icon: Icon(
                          Icons.print_rounded,
                          size: 19,
                          color: isDark
                              ? AppTheme.lightGold
                              : AppTheme.primaryTeal,
                        ),
                      ),
                      IconButton(
                        tooltip: 'حذف السجل',
                        onPressed: () => _deleteClosure(cl),
                        icon: const Icon(
                          Icons.delete_outline_rounded,
                          size: 19,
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

  Widget _badge(String text, Color color, bool isDark) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: _tint(color, isDark ? 0.22 : 0.12),
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: _tint(color, 0.4)),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.bold,
          color: color,
        ),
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
                      fontSize: 16.5,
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

class _AccountFormDialog extends StatefulWidget {
  final _JsonMap? existing;

  const _AccountFormDialog({required this.existing});

  @override
  State<_AccountFormDialog> createState() => _AccountFormDialogState();
}

class _AccountFormDialogState extends State<_AccountFormDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _noCtrl;
  late final TextEditingController _balCtrl;
  late final TextEditingController _notesCtrl;

  late String _accountType;
  late String _currency;
  bool _saving = false;
  String? _errorText;

  static const List<String> _types = [
    'خزينة نقدية',
    'حساب بنكي',
    'محفظة إلكترونية',
    'نقطة بيع (Visa / Mastercard)',
  ];

  static const List<String> _currencies = [
    'USD',
    'YER',
    'SAR',
  ];

  bool get _isEditing => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _nameCtrl = TextEditingController(text: '${e?['name'] ?? ''}');
    _noCtrl = TextEditingController(text: '${e?['account_no'] ?? ''}');
    _balCtrl = TextEditingController(text: '${e?['balance'] ?? 0}');
    _notesCtrl = TextEditingController(text: '${e?['notes'] ?? ''}');

    final t = '${e?['account_type'] ?? ''}';
    _accountType = _types.contains(t) ? t : _types.first;

    final savedCur = '${e?['currency'] ?? ''}'.trim();
    final activeCur = CurrencyService.instance.codeNotifier.value.trim();
    if (savedCur.isNotEmpty) {
      _currency = savedCur;
    } else if (activeCur.isNotEmpty) {
      _currency = activeCur;
    } else {
      _currency = _currencies.first;
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _noCtrl.dispose();
    _balCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _nameCtrl.text.trim();
    final bal = double.tryParse(_balCtrl.text.trim());

    if (name.isEmpty) {
      setState(() => _errorText = 'أدخل اسم الخزينة أو الحساب البنكي');
      return;
    }
    if (bal == null || !bal.isFinite || (!_isEditing && bal < 0)) {
      setState(() => _errorText = 'أدخل رصيداً صحيحاً');
      return;
    }

    setState(() {
      _saving = true;
      _errorText = null;
    });

    try {
      final db = await DbHelper.instance.database;
      final dup = await db.query(
        'treasury_accounts',
        where: 'LOWER(name) = LOWER(?)',
        whereArgs: [name],
      );
      if (!mounted) return;
      if (dup.isNotEmpty) {
        if (!_isEditing || dup.first['id'] != widget.existing?['id']) {
          setState(() {
            _saving = false;
            _errorText = 'يوجد حساب مسجل بهذا الاسم مسبقاً';
          });
          return;
        }
      }

      final now = DateTime.now();
      final m = now.month.toString().padLeft(2, '0');
      final d = now.day.toString().padLeft(2, '0');
      final _SqlRow values = {
        'name': name,
        'account_type': _accountType,
        'account_no': _noCtrl.text.trim(),
        'currency': _currency,
        'balance': bal,
        'notes': _notesCtrl.text.trim(),
      };

      if (_isEditing) {
        await db.update(
          'treasury_accounts',
          values,
          where: 'id = ?',
          whereArgs: [widget.existing?['id']],
        );
      } else {
        values['created_at'] = '${now.year}-$m-$d';
        await db.insert('treasury_accounts', values);
      }

      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _errorText = 'تعذر حفظ الحساب: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final typeItems = _types.map((t) {
      return DropdownMenuItem<String>(value: t, child: Text(t));
    }).toList();

    final currencyOptions = List<String>.from(_currencies);
    if (!currencyOptions.contains(_currency)) {
      currencyOptions.add(_currency);
    }
    final curItems = currencyOptions.map((c) {
      return DropdownMenuItem<String>(value: c, child: Text(c));
    }).toList();

    return ValueListenableBuilder<String>(
      valueListenable: CurrencyService.instance.codeNotifier,
      builder: (context, activeCurrency, _) {
        final curSymbol = CurrencyService.symbolFor(activeCurrency);
        return Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: Text(_isEditing ? 'تعديل الحساب' : 'إضافة خزينة أو حساب بنكي'),
            content: SingleChildScrollView(
              child: SizedBox(
                width: 390,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_errorText != null) ...[
                      Text(
                        _errorText!,
                        style: const TextStyle(
                          color: AppTheme.dangerRed,
                          fontWeight: FontWeight.bold,
                          fontSize: 12,
                        ),
                      ),
                      const SizedBox(height: 8),
                    ],
                    TextField(
                      controller: _nameCtrl,
                      decoration: const InputDecoration(
                        labelText: 'اسم الحساب / الخزينة',
                      ),
                    ),
                    const SizedBox(height: 10),
                    InputDecorator(
                      decoration: const InputDecoration(labelText: 'نوع الحساب'),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          isExpanded: true,
                          isDense: true,
                          value: _accountType,
                          items: typeItems,
                          onChanged: (v) {
                            if (v != null) setState(() => _accountType = v);
                          },
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          flex: 2,
                          child: TextField(
                            controller: _noCtrl,
                            decoration: const InputDecoration(
                              labelText: 'رقم الحساب / الرمز',
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: InputDecorator(
                            decoration:
                                const InputDecoration(labelText: 'العملة'),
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
                      ],
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _balCtrl,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                        signed: true,
                      ),
                      decoration: InputDecoration(
                        labelText: _isEditing
                            ? 'الرصيد الحالي ($curSymbol)'
                            : 'الرصيد الافتتاحي ($curSymbol)',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _notesCtrl,
                      decoration: const InputDecoration(labelText: 'ملاحظات'),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed:
                    _saving ? null : () => Navigator.of(context).pop(false),
                child: const Text('إلغاء'),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryTeal,
                  foregroundColor: Colors.white,
                ),
                onPressed: _saving ? null : _save,
                child: Text(_saving ? 'جارٍ الحفظ...' : 'حفظ'),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _VoucherFormDialog extends StatefulWidget {
  final List<_JsonMap> accounts;
  final String initialType;

  const _VoucherFormDialog({
    required this.accounts,
    required this.initialType,
  });

  @override
  State<_VoucherFormDialog> createState() => _VoucherFormDialogState();
}

class _VoucherFormDialogState extends State<_VoucherFormDialog> {
  final _partyCtrl = TextEditingController();
  final _amountCtrl = TextEditingController();
  final _refCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();

  late String _voucherType;
  int _accountIndex = 0;
  int _toAccountIndex = 0;
  String _paymentMethod = 'نقداً';
  bool _saving = false;
  String? _errorText;

  static const List<String> _types = ['قبض', 'صرف', 'تحويل'];
  static const List<String> _methods = [
    'نقداً',
    'تحويل بنكي',
    'بطاقة Visa / Mastercard',
    'شيك',
  ];

  @override
  void initState() {
    super.initState();
    _voucherType = _types.contains(widget.initialType)
        ? widget.initialType
        : _types.first;
    _toAccountIndex = widget.accounts.length > 1 ? 1 : 0;
  }

  @override
  void dispose() {
    _partyCtrl.dispose();
    _amountCtrl.dispose();
    _refCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  double _toDouble(dynamic value) {
    if (value == null) return 0.0;
    if (value is num) return value.toDouble();
    return double.tryParse('$value'.trim()) ?? 0.0;
  }

  Future<void> _save() async {
    final amount = double.tryParse(_amountCtrl.text.trim()) ?? -1;
    if (!amount.isFinite || amount <= 0) {
      setState(() => _errorText = 'أدخل مبلغاً صحيحاً أكبر من الصفر');
      return;
    }

    if (_voucherType == 'تحويل') {
      if (widget.accounts.length < 2) {
        setState(() => _errorText = 'أضف حساباً ثانياً لإتمام التحويل');
        return;
      }
      if (_accountIndex == _toAccountIndex) {
        setState(() => _errorText = 'اختر حساباً محولاً إليه مختلفاً');
        return;
      }
    }

    final srcAcc = widget.accounts[_accountIndex];
    final srcId = srcAcc['id'];
    final toAcc =
        _voucherType == 'تحويل' ? widget.accounts[_toAccountIndex] : null;
    final toId = toAcc?['id'];
    final activeCurrency =
        CurrencyService.instance.codeNotifier.value.trim().isEmpty
            ? 'USD'
            : CurrencyService.instance.codeNotifier.value.trim();

    final now = DateTime.now();
    final m = now.month.toString().padLeft(2, '0');
    final d = now.day.toString().padLeft(2, '0');
    final h = now.hour.toString().padLeft(2, '0');
    final min = now.minute.toString().padLeft(2, '0');
    final suffix =
        (now.millisecondsSinceEpoch % 100000).toString().padLeft(5, '0');
    final prefix = _voucherType == 'قبض'
        ? 'RCP'
        : (_voucherType == 'صرف' ? 'PAY' : 'TRF');
    final voucherNo = '$prefix-${now.year}$m$d-$suffix';
    final dateStr = '${now.year}-$m-$d $h:$min';

    setState(() {
      _saving = true;
      _errorText = null;
    });

    try {
      final db = await DbHelper.instance.database;
      String? txError;

      await db.transaction((txn) async {
        final srcRows = await txn.query(
          'treasury_accounts',
          where: 'id = ?',
          whereArgs: [srcId],
          limit: 1,
        );
        if (srcRows.isEmpty) {
          txError = 'الحساب المحدد غير موجود';
          return;
        }
        final srcBal = _toDouble(srcRows.first['balance']);
        final srcName = '${srcRows.first['name'] ?? ''}';

        if ((_voucherType == 'صرف' || _voucherType == 'تحويل') &&
            amount > srcBal) {
          final balText = CurrencyService.instance.format(
            srcBal,
            currencyCode: activeCurrency,
          );
          txError = 'الرصيد المتاح ($balText) غير كافٍ في "$srcName"';
          return;
        }

        final nextSrcBal =
            _voucherType == 'قبض' ? srcBal + amount : srcBal - amount;
        final _SqlRow srcUpd = {'balance': nextSrcBal};
        await txn.update(
          'treasury_accounts',
          srcUpd,
          where: 'id = ?',
          whereArgs: [srcId],
        );

        String realToName = '';
        if (_voucherType == 'تحويل' && toId != null) {
          final dstRows = await txn.query(
            'treasury_accounts',
            where: 'id = ?',
            whereArgs: [toId],
            limit: 1,
          );
          if (dstRows.isEmpty) {
            txError = 'الحساب المستقبل غير موجود';
            return;
          }
          final dstBal = _toDouble(dstRows.first['balance']);
          realToName = '${dstRows.first['name'] ?? ''}';
          final _SqlRow dstUpd = {'balance': dstBal + amount};
          await txn.update(
            'treasury_accounts',
            dstUpd,
            where: 'id = ?',
            whereArgs: [toId],
          );
        }

        final _SqlRow vRow = {
          'voucher_no': voucherNo,
          'voucher_type': _voucherType,
          'account_id': srcId,
          'account_name': srcName,
          'to_account_id': _voucherType == 'تحويل' ? toId : null,
          'to_account_name': realToName,
          'party_name': _voucherType == 'تحويل'
              ? 'تحويل داخلي'
              : _partyCtrl.text.trim(),
          'amount': amount,
          'payment_method': _paymentMethod,
          'reference_no': _refCtrl.text.trim(),
          'note': _noteCtrl.text.trim(),
          'date': dateStr,
        };
        await txn.insert('treasury_vouchers', vRow);
      });

      if (!mounted) return;
      if (txError != null) {
        setState(() {
          _saving = false;
          _errorText = txError;
        });
        return;
      }

      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _errorText = 'تعذر حفظ السند: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final methodItems = _methods.map((m) {
      return DropdownMenuItem<String>(value: m, child: Text(m));
    }).toList();

    return ValueListenableBuilder<String>(
      valueListenable: CurrencyService.instance.codeNotifier,
      builder: (context, activeCurrency, _) {
        final curSymbol = CurrencyService.symbolFor(activeCurrency);
        final accItems = widget.accounts.asMap().entries.map((entry) {
          final idx = entry.key;
          final a = entry.value;
          final balText = CurrencyService.instance.format(
            _toDouble(a['balance']),
            currencyCode: activeCurrency,
          );
          return DropdownMenuItem<int>(
            value: idx,
            child: Text(
              '${a['name'] ?? ''} ($balText)',
              overflow: TextOverflow.ellipsis,
            ),
          );
        }).toList();

        return Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text('سند مالي جديد'),
            content: SingleChildScrollView(
              child: SizedBox(
                width: 400,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_errorText != null) ...[
                      Text(
                        _errorText!,
                        style: const TextStyle(
                          color: AppTheme.dangerRed,
                          fontWeight: FontWeight.bold,
                          fontSize: 12,
                        ),
                      ),
                      const SizedBox(height: 8),
                    ],
                    Wrap(
                      spacing: 8,
                      children: _types.map((t) {
                        return ChoiceChip(
                          label: Text(t),
                          selected: _voucherType == t,
                          selectedColor: _tint(AppTheme.primaryTeal, 0.24),
                          onSelected: (_) => setState(() => _voucherType = t),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 12),
                    InputDecorator(
                      decoration: InputDecoration(
                        labelText: _voucherType == 'تحويل'
                            ? 'من حساب'
                            : (_voucherType == 'قبض'
                                ? 'إلى حساب / خزينة'
                                : 'من حساب / خزينة'),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<int>(
                          isExpanded: true,
                          isDense: true,
                          value: _accountIndex,
                          items: accItems,
                          onChanged: (v) {
                            if (v != null) setState(() => _accountIndex = v);
                          },
                        ),
                      ),
                    ),
                    if (_voucherType == 'تحويل') ...[
                      const SizedBox(height: 10),
                      InputDecorator(
                        decoration:
                            const InputDecoration(labelText: 'إلى حساب'),
                        child: DropdownButtonHideUnderline(
                          child: DropdownButton<int>(
                            isExpanded: true,
                            isDense: true,
                            value: _toAccountIndex,
                            items: accItems,
                            onChanged: (v) {
                              if (v != null) {
                                setState(() => _toAccountIndex = v);
                              }
                            },
                          ),
                        ),
                      ),
                    ] else ...[
                      const SizedBox(height: 10),
                      TextField(
                        controller: _partyCtrl,
                        decoration: InputDecoration(
                          labelText: _voucherType == 'قبض'
                              ? 'استلمنا من (العميل / الجهة)'
                              : 'صرفنا إلى (المورد / المصروف)',
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),
                    TextField(
                      controller: _amountCtrl,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: InputDecoration(
                        labelText: 'المبلغ ($curSymbol)',
                      ),
                    ),
                    const SizedBox(height: 10),
                    InputDecorator(
                      decoration:
                          const InputDecoration(labelText: 'طريقة الدفع'),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          isExpanded: true,
                          isDense: true,
                          value: _paymentMethod,
                          items: methodItems,
                          onChanged: (v) {
                            if (v != null) setState(() => _paymentMethod = v);
                          },
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _refCtrl,
                      decoration: const InputDecoration(
                        labelText: 'رقم مرجعي / إيصال (اختياري)',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _noteCtrl,
                      decoration: const InputDecoration(
                        labelText: 'البيان / ملاحظات',
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed:
                    _saving ? null : () => Navigator.of(context).pop(false),
                child: const Text('إلغاء'),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryTeal,
                  foregroundColor: Colors.white,
                ),
                onPressed: _saving ? null : _save,
                child: Text(_saving ? 'جارٍ الحفظ...' : 'اعتماد السند'),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _CheckFormDialog extends StatefulWidget {
  final List<_JsonMap> accounts;

  const _CheckFormDialog({required this.accounts});

  @override
  State<_CheckFormDialog> createState() => _CheckFormDialogState();
}

class _CheckFormDialogState extends State<_CheckFormDialog> {
  final _checkNoCtrl = TextEditingController();
  final _bankCtrl = TextEditingController();
  final _partyCtrl = TextEditingController();
  final _amountCtrl = TextEditingController();
  final _issueCtrl = TextEditingController();
  final _dueCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();

  String _checkType = 'وارد';
  int _accountIndex = 0;
  bool _saving = false;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    final today = _fmtDate(DateTime.now());
    _issueCtrl.text = today;
    _dueCtrl.text = today;
  }

  @override
  void dispose() {
    _checkNoCtrl.dispose();
    _bankCtrl.dispose();
    _partyCtrl.dispose();
    _amountCtrl.dispose();
    _issueCtrl.dispose();
    _dueCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  String _fmtDate(DateTime dt) {
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '${dt.year}-$m-$d';
  }

  Future<void> _pickDate(TextEditingController ctrl) async {
    final first = DateTime(2020);
    final last = DateTime(2040);
    final parsed = DateTime.tryParse(ctrl.text.trim());
    DateTime initial = parsed ?? DateTime.now();
    if (initial.isBefore(first)) initial = first;
    if (initial.isAfter(last)) initial = last;

    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: first,
      lastDate: last,
    );
    if (picked != null && mounted) {
      ctrl.text = _fmtDate(picked);
      setState(() {});
    }
  }

  Future<void> _save() async {
    final checkNo = _checkNoCtrl.text.trim();
    final party = _partyCtrl.text.trim();
    final amount = double.tryParse(_amountCtrl.text.trim()) ?? -1;

    if (checkNo.isEmpty || party.isEmpty) {
      setState(() => _errorText = 'أدخل رقم الشيك واسم الطرف');
      return;
    }
    if (!amount.isFinite || amount <= 0) {
      setState(() => _errorText = 'أدخل قيمة شيك صحيحة أكبر من الصفر');
      return;
    }

    final acc = widget.accounts[_accountIndex];

    setState(() {
      _saving = true;
      _errorText = null;
    });

    try {
      final db = await DbHelper.instance.database;
      final _SqlRow row = {
        'check_no': checkNo,
        'check_type': _checkType,
        'bank_name': _bankCtrl.text.trim(),
        'party_name': party,
        'account_id': acc['id'],
        'account_name': '${acc['name'] ?? ''}',
        'amount': amount,
        'issue_date': _issueCtrl.text.trim(),
        'due_date': _dueCtrl.text.trim(),
        'status': 'تحت التحصيل',
        'note': _noteCtrl.text.trim(),
      };
      await db.insert('treasury_checks', row);

      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _errorText = 'تعذر حفظ الشيك: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final accItems = widget.accounts.asMap().entries.map((entry) {
      final idx = entry.key;
      final a = entry.value;
      return DropdownMenuItem<int>(
        value: idx,
        child: Text('${a['name'] ?? ''}', overflow: TextOverflow.ellipsis),
      );
    }).toList();

    return ValueListenableBuilder<String>(
      valueListenable: CurrencyService.instance.codeNotifier,
      builder: (context, activeCurrency, _) {
        final curSymbol = CurrencyService.symbolFor(activeCurrency);
        return Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text('تسجيل شيك جديد'),
            content: SingleChildScrollView(
              child: SizedBox(
                width: 400,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_errorText != null) ...[
                      Text(
                        _errorText!,
                        style: const TextStyle(
                          color: AppTheme.dangerRed,
                          fontWeight: FontWeight.bold,
                          fontSize: 12,
                        ),
                      ),
                      const SizedBox(height: 8),
                    ],
                    Wrap(
                      spacing: 8,
                      children: [
                        ChoiceChip(
                          label: const Text('شيك وارد (تحصيل)'),
                          selected: _checkType == 'وارد',
                          selectedColor: _tint(AppTheme.primaryTeal, 0.24),
                          onSelected: (_) =>
                              setState(() => _checkType = 'وارد'),
                        ),
                        ChoiceChip(
                          label: const Text('شيك صادر (دفع)'),
                          selected: _checkType == 'صادر',
                          selectedColor: _tint(AppTheme.primaryTeal, 0.24),
                          onSelected: (_) =>
                              setState(() => _checkType = 'صادر'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _checkNoCtrl,
                      decoration: const InputDecoration(labelText: 'رقم الشيك'),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _partyCtrl,
                      decoration: InputDecoration(
                        labelText: _checkType == 'وارد'
                            ? 'المستلم منه (الساحب)'
                            : 'المستفيد',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _bankCtrl,
                      decoration: const InputDecoration(labelText: 'اسم البنك'),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _amountCtrl,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: InputDecoration(
                        labelText: 'المبلغ ($curSymbol)',
                      ),
                    ),
                    const SizedBox(height: 10),
                    InputDecorator(
                      decoration: const InputDecoration(
                        labelText: 'الحساب المرتبط عند التحصيل/الصرف',
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<int>(
                          isExpanded: true,
                          isDense: true,
                          value: _accountIndex,
                          items: accItems,
                          onChanged: (v) {
                            if (v != null) setState(() => _accountIndex = v);
                          },
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _issueCtrl,
                            readOnly: true,
                            onTap: () => _pickDate(_issueCtrl),
                            decoration: const InputDecoration(
                              labelText: 'تاريخ الإصدار',
                              suffixIcon: Icon(
                                Icons.calendar_today_rounded,
                                size: 17,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: _dueCtrl,
                            readOnly: true,
                            onTap: () => _pickDate(_dueCtrl),
                            decoration: const InputDecoration(
                              labelText: 'تاريخ الاستحقاق',
                              suffixIcon: Icon(
                                Icons.calendar_today_rounded,
                                size: 17,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _noteCtrl,
                      decoration: const InputDecoration(labelText: 'ملاحظات'),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed:
                    _saving ? null : () => Navigator.of(context).pop(false),
                child: const Text('إلغاء'),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryTeal,
                  foregroundColor: Colors.white,
                ),
                onPressed: _saving ? null : _save,
                child: Text(_saving ? 'جارٍ الحفظ...' : 'حفظ الشيك'),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ClosureFormDialog extends StatefulWidget {
  final List<_JsonMap> accounts;
  final List<_JsonMap> vouchers;

  const _ClosureFormDialog({
    required this.accounts,
    required this.vouchers,
  });

  @override
  State<_ClosureFormDialog> createState() => _ClosureFormDialogState();
}

class _ClosureFormDialogState extends State<_ClosureFormDialog> {
  final _actualCtrl = TextEditingController();
  final _closedByCtrl = TextEditingController(text: 'المدير المالي');
  final _noteCtrl = TextEditingController();

  int _accountIndex = 0;
  bool _syncBalance = false;
  bool _saving = false;
  String? _errorText;

  double _todayReceipts = 0.0;
  double _todayPayments = 0.0;
  double _expectedBalance = 0.0;
  double _openingBalance = 0.0;

  @override
  void initState() {
    super.initState();
    _recomputeForSelected();
  }

  @override
  void dispose() {
    _actualCtrl.dispose();
    _closedByCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  double _toDouble(dynamic value) {
    if (value == null) return 0.0;
    if (value is num) return value.toDouble();
    return double.tryParse('$value'.trim()) ?? 0.0;
  }

  int _toInt(dynamic value) {
    if (value == null) return 0;
    if (value is num) return value.toInt();
    return int.tryParse('$value'.trim()) ?? _toDouble(value).toInt();
  }

  String _todayIso() {
    final now = DateTime.now();
    final m = now.month.toString().padLeft(2, '0');
    final d = now.day.toString().padLeft(2, '0');
    return '${now.year}-$m-$d';
  }

  void _recomputeForSelected() {
    final acc = widget.accounts[_accountIndex];
    final accId = _toInt(acc['id']);
    final bal = _toDouble(acc['balance']);
    final today = _todayIso();

    double receipts = 0.0;
    double payments = 0.0;

    for (final v in widget.vouchers) {
      final dateStr = '${v['date'] ?? ''}';
      if (!dateStr.startsWith(today)) continue;

      final type = '${v['voucher_type'] ?? ''}';
      final amount = _toDouble(v['amount']);
      final srcId = _toInt(v['account_id']);
      final dstId = _toInt(v['to_account_id']);

      if (type == 'قبض' && srcId == accId) {
        receipts += amount;
      } else if (type == 'صرف' && srcId == accId) {
        payments += amount;
      } else if (type == 'تحويل') {
        if (srcId == accId) payments += amount;
        if (dstId == accId) receipts += amount;
      }
    }

    _todayReceipts = receipts;
    _todayPayments = payments;
    _expectedBalance = bal;
    _openingBalance = bal - receipts + payments;
    _actualCtrl.text = bal.toStringAsFixed(2);
  }

  Future<void> _save() async {
    final actual = double.tryParse(_actualCtrl.text.trim());
    if (actual == null || !actual.isFinite || actual < 0) {
      setState(() => _errorText = 'أدخل الرصيد الفعلي المجرد بشكل صحيح');
      return;
    }

    final acc = widget.accounts[_accountIndex];
    final accId = acc['id'];
    final variance = actual - _expectedBalance;

    final now = DateTime.now();
    final m = now.month.toString().padLeft(2, '0');
    final d = now.day.toString().padLeft(2, '0');
    final h = now.hour.toString().padLeft(2, '0');
    final min = now.minute.toString().padLeft(2, '0');
    final suffix =
        (now.millisecondsSinceEpoch % 100000).toString().padLeft(5, '0');
    final closureNo = 'CLS-${now.year}$m$d-$suffix';
    final dateStr = '${now.year}-$m-$d $h:$min';

    setState(() {
      _saving = true;
      _errorText = null;
    });

    try {
      final db = await DbHelper.instance.database;
      await db.transaction((txn) async {
        final _SqlRow row = {
          'closure_no': closureNo,
          'account_id': accId,
          'account_name': '${acc['name'] ?? ''}',
          'closure_date': dateStr,
          'opening_balance': _openingBalance,
          'total_receipts': _todayReceipts,
          'total_payments': _todayPayments,
          'expected_balance': _expectedBalance,
          'actual_balance': actual,
          'variance': variance,
          'closed_by': _closedByCtrl.text.trim(),
          'note': _noteCtrl.text.trim(),
        };
        await txn.insert('treasury_closures', row);

        if (_syncBalance && accId != null) {
          final _SqlRow upd = {'balance': actual};
          await txn.update(
            'treasury_accounts',
            upd,
            where: 'id = ?',
            whereArgs: [accId],
          );
        }
      });

      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _errorText = 'تعذر حفظ إقفال الصندوق: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final accItems = widget.accounts.asMap().entries.map((entry) {
      final idx = entry.key;
      final a = entry.value;
      return DropdownMenuItem<int>(
        value: idx,
        child: Text('${a['name'] ?? ''}', overflow: TextOverflow.ellipsis),
      );
    }).toList();

    final parsedActual = double.tryParse(_actualCtrl.text.trim());
    final effectiveActual = (parsedActual != null && parsedActual.isFinite)
        ? parsedActual
        : _expectedBalance;
    final variance = effectiveActual - _expectedBalance;
    final isMatched = variance.abs() < 0.005;
    final varColor = isMatched
        ? AppTheme.successGreen
        : (variance > 0 ? AppTheme.brightTeal : AppTheme.dangerRed);

    return ValueListenableBuilder<String>(
      valueListenable: CurrencyService.instance.codeNotifier,
      builder: (context, activeCurrency, _) {
        final curSymbol = CurrencyService.symbolFor(activeCurrency);
        return Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text('إقفال صندوق / يومية جديدة'),
            content: SingleChildScrollView(
              child: SizedBox(
                width: 390,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_errorText != null) ...[
                      Text(
                        _errorText!,
                        style: const TextStyle(
                          color: AppTheme.dangerRed,
                          fontWeight: FontWeight.bold,
                          fontSize: 12,
                        ),
                      ),
                      const SizedBox(height: 8),
                    ],
                    InputDecorator(
                      decoration: const InputDecoration(
                        labelText: 'الخزينة / الحساب',
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<int>(
                          isExpanded: true,
                          isDense: true,
                          value: _accountIndex,
                          items: accItems,
                          onChanged: (v) {
                            if (v != null) {
                              setState(() {
                                _accountIndex = v;
                                _recomputeForSelected();
                              });
                            }
                          },
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: _tint(AppTheme.primaryTeal, 0.08),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Column(
                        children: [
                          _infoLine(
                            'الرصيد الافتتاحي لليوم',
                            CurrencyService.instance.format(
                              _openingBalance,
                              currencyCode: activeCurrency,
                            ),
                          ),
                          _infoLine(
                            'مقبوضات اليوم (+)',
                            CurrencyService.instance.format(
                              _todayReceipts,
                              currencyCode: activeCurrency,
                            ),
                          ),
                          _infoLine(
                            'مدفوعات اليوم (-)',
                            CurrencyService.instance.format(
                              _todayPayments,
                              currencyCode: activeCurrency,
                            ),
                          ),
                          const Divider(height: 10),
                          _infoLine(
                            'الرصيد الدفتري المتوقع',
                            CurrencyService.instance.format(
                              _expectedBalance,
                              currencyCode: activeCurrency,
                            ),
                            bold: true,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _actualCtrl,
                      onChanged: (_) => setState(() {}),
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: InputDecoration(
                        labelText: 'الرصيد الفعلي بعد الجرد ($curSymbol)',
                      ),
                    ),
                    const SizedBox(height: 6),
                    Align(
                      alignment: Alignment.centerRight,
                      child: Text(
                        isMatched
                            ? 'الفرق: مطابق تماماً (${CurrencyService.instance.format(0, currencyCode: activeCurrency)})'
                            : 'الفرق: ${variance > 0 ? "فائض +" : "عجز -"}${CurrencyService.instance.format(variance.abs(), currencyCode: activeCurrency)}',
                        style: TextStyle(
                          color: varColor,
                          fontWeight: FontWeight.bold,
                          fontSize: 12,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _closedByCtrl,
                      decoration: const InputDecoration(
                        labelText: 'اسم المسؤول عن الإقفال',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _noteCtrl,
                      decoration: const InputDecoration(
                        labelText: 'ملاحظات الإقفال',
                      ),
                    ),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      value: _syncBalance,
                      onChanged: (v) =>
                          setState(() => _syncBalance = v ?? false),
                      title: const Text(
                        'تحديث رصيد الحساب بالرصيد الفعلي بعد الإقفال',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed:
                    _saving ? null : () => Navigator.of(context).pop(false),
                child: const Text('إلغاء'),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryTeal,
                  foregroundColor: Colors.white,
                ),
                onPressed: _saving ? null : _save,
                child: Text(_saving ? 'جارٍ الاعتماد...' : 'اعتماد الإقفال'),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _infoLine(String label, String value, {bool bold = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: bold ? FontWeight.bold : FontWeight.normal,
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                value,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: bold ? FontWeight.w900 : FontWeight.bold,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
// END_OF_TREASURY_SCREEN
