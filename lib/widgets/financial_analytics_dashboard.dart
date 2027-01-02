import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import '../database/db_helper.dart';

typedef _JsonMap = Map<String, dynamic>;
typedef _JsonList = List<_JsonMap>;

double _toDouble(dynamic value) {
  if (value == null) return 0.0;
  if (value is num) return value.toDouble();
  final clean = '$value'.replaceAll(',', '').trim();
  return double.tryParse(clean) ?? 0.0;
}

String _pickStr(Map<String, dynamic> map, List<String> keys, [String fallback = '']) {
  for (final k in keys) {
    final v = map[k];
    if (v != null && '$v'.trim().isNotEmpty) return '$v'.trim();
  }
  return fallback;
}

Color _tint(Color color, double opacity) {
  return color.withAlpha((opacity * 255).round().clamp(0, 255));
}

TextDirection _moneyDir(String currency) {
  final code = currency.trim().toUpperCase();
  return (code == 'YER' || code == 'SAR') ? TextDirection.rtl : TextDirection.ltr;
}

String _formatMoney(
  double amount, {
  String currency = DbHelper.defaultCurrencyCode,
  String? customSymbol,
  int? decimals,
}) {
  final rawCode = currency.trim().toUpperCase();
  final code = rawCode.isEmpty ? DbHelper.defaultCurrencyCode : rawCode;
  final resolvedDecimals =
      (decimals ?? (code == 'YER' ? DbHelper.defaultCurrencyDecimals : 2))
          .clamp(0, 4);
  final double threshold = resolvedDecimals == 0
      ? 0.5
      : 0.5 / math.pow(10, resolvedDecimals).toDouble();
  final isNeg = amount < 0 && amount.abs() >= threshold;
  final absVal = amount.abs() < threshold ? 0.0 : amount.abs();
  final parts = absVal.toStringAsFixed(resolvedDecimals).split('.');
  final whole = parts[0].replaceAllMapped(
    RegExp(r'(\d)(?=(\d{3})+(?!\d))'),
    (m) => '${m[1]},',
  );
  final numStr = parts.length > 1 ? '$whole.${parts[1]}' : whole;
  final symbol = (customSymbol != null && customSymbol.trim().isNotEmpty)
      ? customSymbol.trim()
      : null;

  if (code == 'USD') {
    final s = symbol ?? '\$';
    return isNeg ? '-$s$numStr' : '$s$numStr';
  }
  if (code == 'SAR') {
    final s = symbol ?? 'ر.س';
    return isNeg ? '($numStr) $s' : '$numStr $s';
  }
  if (code == 'YER') {
    final s = symbol ?? DbHelper.defaultCurrencySymbol;
    return isNeg ? '($numStr) $s' : '$numStr $s';
  }
  final s = symbol ?? code;
  return isNeg ? '($numStr) $s' : '$numStr $s';
}

String _compactNumber(double v) {
  final a = v.abs();
  if (a >= 1000000) return '${(v / 1000000).toStringAsFixed(1)}M';
  if (a >= 1000) return '${(v / 1000).toStringAsFixed(a >= 10000 ? 0 : 1)}K';
  if (a == 0) return '0';
  return v.toStringAsFixed(0);
}

DateTime? _parseDate(dynamic raw) {
  if (raw == null) return null;
  if (raw is DateTime) return raw;
  if (raw is int) {
    if (raw > 1000000000000) return DateTime.fromMillisecondsSinceEpoch(raw);
    if (raw > 1000000000) return DateTime.fromMillisecondsSinceEpoch(raw * 1000);
  }
  final s = '$raw'.trim();
  if (s.isEmpty) return null;
  final iso = DateTime.tryParse(s.replaceFirst(' ', 'T'));
  if (iso != null) return iso;
  final ymd = RegExp(r'^(\d{4})[-/.](\d{1,2})[-/.](\d{1,2})').firstMatch(s);
  if (ymd != null) {
    return DateTime(int.parse(ymd.group(1)!), int.parse(ymd.group(2)!), int.parse(ymd.group(3)!));
  }
  final dmy = RegExp(r'^(\d{1,2})[-/.](\d{1,2})[-/.](\d{4})').firstMatch(s);
  if (dmy != null) {
    return DateTime(int.parse(dmy.group(3)!), int.parse(dmy.group(2)!), int.parse(dmy.group(1)!));
  }
  return null;
}

class _ExpenseSlice {
  final String label;
  final double amount;
  final Color color;
  const _ExpenseSlice({required this.label, required this.amount, required this.color});
}

class _TxnItem {
  final DateTime? parsedDate;
  final String dateText;
  final String docNo;
  final String account;
  final String kind; // sale | purchase | receipt | payment
  final String kindLabel;
  final double amount;
  final String currency;
  final String status;

  const _TxnItem({
    required this.parsedDate,
    required this.dateText,
    required this.docNo,
    required this.account,
    required this.kind,
    required this.kindLabel,
    required this.amount,
    required this.currency,
    required this.status,
  });
}

/// لوحة المؤشرات والتحليلات المالية التفاعلية لنظام أونكس نبراس الترا ERP
/// تعمل 100% أوفلاين بدون أي مكتبات خارجية.
class FinancialAnalyticsDashboard extends StatefulWidget {
  final VoidCallback? onNewInvoice;
  final VoidCallback? onNewReceiptVoucher;
  final VoidCallback? onNewPaymentVoucher;
  final VoidCallback? onOpenBalanceSheet;
  final VoidCallback? onOpenProfitLoss;
  final VoidCallback? onOpenCashFlow;

  const FinancialAnalyticsDashboard({
    super.key,
    this.onNewInvoice,
    this.onNewReceiptVoucher,
    this.onNewPaymentVoucher,
    this.onOpenBalanceSheet,
    this.onOpenProfitLoss,
    this.onOpenCashFlow,
  });

  @override
  State<FinancialAnalyticsDashboard> createState() => _FinancialAnalyticsDashboardState();
}

class _FinancialAnalyticsDashboardState extends State<FinancialAnalyticsDashboard>
    with SingleTickerProviderStateMixin {
  static const List<String> _monthsAr = [
    'يناير', 'فبراير', 'مارس', 'أبريل', 'مايو', 'يونيو',
    'يوليو', 'أغسطس', 'سبتمبر', 'أكتوبر', 'نوفمبر', 'ديسمبر',
  ];
  static const List<String> _monthsShort = [
    'ينا', 'فبر', 'مار', 'أبر', 'ماي', 'يون',
    'يول', 'أغس', 'سبت', 'أكت', 'نوف', 'ديس',
  ];
  static const List<Color> _slicePalette = [
    Color(0xFF0D6E6E),
    Color(0xFF2B6CB0),
    Color(0xFFD4A017),
    Color(0xFFD9534F),
    Color(0xFF1F9D6A),
    Color(0xFF6B46C1),
  ];

  late final AnimationController _animCtrl;
  late final Animation<double> _anim;

  bool _loading = true;
  String? _error;
  int _selectedYear = DateTime.now().year;
  bool _autoPickedYear = false;
  int? _selectedMonth;
  int? _selectedSlice;
  int _txnFilter = 0; // 0: الكل, 1: مبيعات, 2: مشتريات, 3: سندات

  String _baseCurrencyCode = DbHelper.defaultCurrencyCode;
  String _baseCurrencySymbol = DbHelper.defaultCurrencySymbol;
  int _baseCurrencyDecimals = DbHelper.defaultCurrencyDecimals;

  _JsonList _sales = [];
  _JsonList _purchases = [];
  _JsonList _vouchers = [];
  _JsonList _treasuryAccounts = [];

  @override
  void initState() {
    super.initState();
    _animCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    _anim = CurvedAnimation(parent: _animCtrl, curve: Curves.easeOutCubic);
    _loadData();
  }

  @override
  void dispose() {
    _animCtrl.dispose();
    super.dispose();
  }

  String _fmtBase(double amount) => _formatMoney(
        amount,
        currency: _baseCurrencyCode,
        customSymbol: _baseCurrencySymbol,
        decimals: _baseCurrencyDecimals,
      );

  String _fmtCurrency(double amount, String currency) {
    final code = currency.trim().toUpperCase();
    if (code.isEmpty || code == _baseCurrencyCode) {
      return _fmtBase(amount);
    }
    return _formatMoney(amount, currency: code);
  }

  Future<_JsonList> _safeQuery(dynamic db, String table) async {
    try {
      final raw = await db.query(table);
      final _JsonList out = [];
      if (raw is Iterable) {
        for (final row in raw) {
          if (row is Map) out.add(_JsonMap.from(row));
        }
      }
      return out;
    } catch (_) {
      return [];
    }
  }

  Future<void> _loadData() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      String baseCurCode = DbHelper.defaultCurrencyCode;
      String baseCurSymbol = DbHelper.defaultCurrencySymbol;
      int baseCurDecimals = DbHelper.defaultCurrencyDecimals;
      try {
        final curInfo = await DbHelper.instance.getBaseCurrencyInfo();
        final parsedCode =
            '${curInfo['code'] ?? DbHelper.defaultCurrencyCode}'.trim().toUpperCase();
        if (parsedCode.isNotEmpty) baseCurCode = parsedCode;
        final parsedSym =
            '${curInfo['symbol'] ?? DbHelper.defaultCurrencySymbol}'.trim();
        if (parsedSym.isNotEmpty) baseCurSymbol = parsedSym;
        final rawDec = curInfo['decimals'];
        baseCurDecimals = rawDec is num
            ? rawDec.toInt()
            : (int.tryParse('$rawDec') ?? DbHelper.defaultCurrencyDecimals);
      } catch (_) {
        baseCurCode = DbHelper.defaultCurrencyCode;
        baseCurSymbol = DbHelper.defaultCurrencySymbol;
        baseCurDecimals = DbHelper.defaultCurrencyDecimals;
      }

      final db = await DbHelper.instance.database;
      _JsonList sales = [];
      try {
        final rawSales = await DbHelper.instance.getInvoices('sale');
        for (final r in rawSales) {
          sales.add(_JsonMap.from(r));
        }
      } catch (_) {
        sales = await _safeQuery(db, 'invoices');
      }
      final purchases = await _safeQuery(db, 'purchase_invoices');
      final vouchers = await _safeQuery(db, 'treasury_vouchers');
      final accounts = await _safeQuery(db, 'treasury_accounts');

      int yearToUse = _selectedYear;
      if (!_autoPickedYear) {
        _autoPickedYear = true;
        final yearsWithData = <int>{};
        for (final s in sales) {
          final d = _parseDate(_pickStr(s, ['date', 'created_at']));
          if (d != null) yearsWithData.add(d.year);
        }
        for (final p in purchases) {
          final d = _parseDate(_pickStr(p, ['date', 'created_at']));
          if (d != null) yearsWithData.add(d.year);
        }
        for (final v in vouchers) {
          final d = _parseDate(_pickStr(v, ['date', 'created_at']));
          if (d != null) yearsWithData.add(d.year);
        }
        if (!yearsWithData.contains(yearToUse) && yearsWithData.isNotEmpty) {
          yearToUse = yearsWithData.reduce(math.max);
        }
      }

      if (!mounted) return;
      setState(() {
        _baseCurrencyCode = baseCurCode;
        _baseCurrencySymbol = baseCurSymbol;
        _baseCurrencyDecimals = baseCurDecimals;
        _sales = sales;
        _purchases = purchases;
        _vouchers = vouchers;
        _treasuryAccounts = accounts;
        _selectedYear = yearToUse;
        _loading = false;
      });
      _animCtrl.forward(from: 0);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'تعذر تحميل مؤشرات لوحة التحكم: $e';
        _loading = false;
      });
    }
  }

  String _classifyExpense(_JsonMap v) {
    final text = _pickStr(v, ['category', 'expense_type', 'account_name', 'description', 'notes']);
    final lower = text.toLowerCase();
    if (lower.contains('راتب') || lower.contains('رواتب') || lower.contains('أجور') || lower.contains('اجور') || lower.contains('موظف')) {
      return 'الرواتب والأجور';
    }
    if (lower.contains('ضريب') || lower.contains('زكاة') || lower.contains('جمارك') || lower.contains('رسوم')) {
      return 'الضرائب والرسوم';
    }
    if (lower.contains('إيجار') || lower.contains('ايجار')) {
      return 'الإيجارات';
    }
    final cat = _pickStr(v, ['category', 'expense_type']);
    if (cat.isNotEmpty && cat.length <= 24) return cat;
    return 'مصروفات تشغيلية';
  }

  double? _calcTrendPct(List<double> monthly) {
    final now = DateTime.now();
    int refIdx = (_selectedYear == now.year) ? now.month - 1 : 11;
    if (monthly[refIdx] == 0) {
      for (int i = 11; i >= 0; i--) {
        if (monthly[i] > 0) {
          refIdx = i;
          break;
        }
      }
    }
    if (refIdx <= 0) return null;
    final prev = monthly[refIdx - 1];
    final curr = monthly[refIdx];
    if (prev.abs() < 0.01) return null;
    return ((curr - prev) / prev.abs()) * 100.0;
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDark;
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;

    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 64),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (_error != null) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(20),
        decoration: AppTheme.cardDecoration(dark: isDark),
        child: Column(
          children: [
            const Icon(Icons.error_outline_rounded, color: AppTheme.dangerRed, size: 34),
            const SizedBox(height: 8),
            Text(_error!, textAlign: TextAlign.center, style: TextStyle(color: titleColor)),
            const SizedBox(height: 10),
            ElevatedButton.icon(
              onPressed: _loadData,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('إعادة المحاولة'),
            ),
          ],
        ),
      );
    }

    // حساب البيانات الشهرية للسنة المحددة
    final monthlyRev = List<double>.filled(12, 0.0);
    final monthlyExp = List<double>.filled(12, 0.0);
    final expenseBuckets = <String, double>{};
    double totalRev = 0.0;
    double totalPurchases = 0.0;
    double totalOperatingExp = 0.0;

    final txns = <_TxnItem>[];

    for (final s in _sales) {
      final amount = _toDouble(s['total']);
      final rawDate = _pickStr(s, ['date', 'created_at']);
      final dt = _parseDate(rawDate);
      final cur = _pickStr(s, ['currency', 'currency_code'], _baseCurrencyCode);
      final status = _pickStr(s, ['status'], 'مدفوعة');
      final invNo = _pickStr(s, ['invoice_no', 'id'], '-');
      final party = _pickStr(s, ['party_name', 'customer_name'], 'عميل نقدي');
      if (dt != null && dt.year == _selectedYear) {
        monthlyRev[dt.month - 1] += amount;
        totalRev += amount;
      }
      txns.add(_TxnItem(
        parsedDate: dt,
        dateText: rawDate.isEmpty ? '-' : rawDate,
        docNo: invNo,
        account: party,
        kind: 'sale',
        kindLabel: 'مبيعات',
        amount: amount,
        currency: cur,
        status: status,
      ));
    }

    for (final p in _purchases) {
      final status = _pickStr(p, ['status'], 'معتمدة');
      final amount = _toDouble(p['total']);
      final rawDate = _pickStr(p, ['date', 'created_at']);
      final dt = _parseDate(rawDate);
      final cur = _pickStr(p, ['currency', 'currency_code'], _baseCurrencyCode);
      final invNo = _pickStr(p, ['invoice_no', 'id'], '-');
      final sup = _pickStr(p, ['supplier_name', 'party_name'], 'مورد');
      if (status != 'مرتجع' && dt != null && dt.year == _selectedYear) {
        monthlyExp[dt.month - 1] += amount;
        totalPurchases += amount;
        expenseBuckets['المشتريات'] = (expenseBuckets['المشتريات'] ?? 0) + amount;
      }
      txns.add(_TxnItem(
        parsedDate: dt,
        dateText: rawDate.isEmpty ? '-' : rawDate,
        docNo: invNo,
        account: sup,
        kind: 'purchase',
        kindLabel: 'مشتريات',
        amount: amount,
        currency: cur,
        status: status,
      ));
    }

    for (final v in _vouchers) {
      final vType = _pickStr(v, ['voucher_type', 'type']);
      final amount = _toDouble(v['amount'] ?? v['total']);
      final rawDate = _pickStr(v, ['date', 'created_at']);
      final dt = _parseDate(rawDate);
      final cur = _pickStr(v, ['currency', 'currency_code'], _baseCurrencyCode);
      final vNo = _pickStr(v, ['voucher_no', 'doc_no', 'id'], '-');
      final desc = _pickStr(v, ['account_name', 'party_name', 'description', 'notes'], 'سند مالي');
      final status = _pickStr(v, ['status'], 'معتمد');
      final isPayment = vType == 'صرف' || vType.toLowerCase() == 'payment';
      if (isPayment && dt != null && dt.year == _selectedYear) {
        monthlyExp[dt.month - 1] += amount;
        totalOperatingExp += amount;
        final cat = _classifyExpense(v);
        expenseBuckets[cat] = (expenseBuckets[cat] ?? 0) + amount;
      }
      txns.add(_TxnItem(
        parsedDate: dt,
        dateText: rawDate.isEmpty ? '-' : rawDate,
        docNo: vNo,
        account: desc,
        kind: isPayment ? 'payment' : 'receipt',
        kindLabel: isPayment ? 'سند صرف' : 'سند قبض',
        amount: amount,
        currency: cur,
        status: status,
      ));
    }

    final totalExp = totalPurchases + totalOperatingExp;
    final netProfit = totalRev - totalExp;
    final monthlyProfit = List<double>.generate(12, (i) => monthlyRev[i] - monthlyExp[i]);

    // أرصدة الخزينة والبنوك مجمّعة حسب العملة (مع أولوية العملة الأساسية للنظام)
    final treasuryByCur = <String, double>{};
    for (final acc in _treasuryAccounts) {
      final cur = _pickStr(acc, ['currency', 'currency_code'], _baseCurrencyCode).toUpperCase();
      final bal = _toDouble(acc['balance'] ?? acc['current_balance'] ?? acc['amount'] ?? acc['opening_balance']);
      treasuryByCur[cur] = (treasuryByCur[cur] ?? 0) + bal;
    }
    final primaryTreasuryCur = treasuryByCur.containsKey(_baseCurrencyCode)
        ? _baseCurrencyCode
        : (treasuryByCur.keys.isNotEmpty
            ? treasuryByCur.keys.first
            : _baseCurrencyCode);
    final primaryTreasuryVal = treasuryByCur[primaryTreasuryCur] ?? 0.0;
    final otherCurrencies = treasuryByCur.entries
        .where((e) => e.key != primaryTreasuryCur && e.value.abs() > 0.004)
        .map((e) => _fmtCurrency(e.value, e.key))
        .toList();

    // شرائح الدائرة المفرّغة لتوزيع المصروفات
    final sortedBuckets = expenseBuckets.entries.where((e) => e.value > 0).toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final slices = <_ExpenseSlice>[
      for (int i = 0; i < sortedBuckets.length; i++)
        _ExpenseSlice(
          label: sortedBuckets[i].key,
          amount: sortedBuckets[i].value,
          color: _slicePalette[i % _slicePalette.length],
        ),
    ];

    // ترتيب الحركات من الأحدث إلى الأقدم
    txns.sort((a, b) {
      final da = a.parsedDate ?? DateTime.fromMillisecondsSinceEpoch(0);
      final db = b.parsedDate ?? DateTime.fromMillisecondsSinceEpoch(0);
      return db.compareTo(da);
    });
    final filteredTxns = txns.where((t) {
      if (_txnFilter == 1) return t.kind == 'sale';
      if (_txnFilter == 2) return t.kind == 'purchase';
      if (_txnFilter == 3) return t.kind == 'receipt' || t.kind == 'payment';
      return true;
    }).take(10).toList();

    final revTrend = _calcTrendPct(monthlyRev);
    final expTrend = _calcTrendPct(monthlyExp);
    final profitTrend = _calcTrendPct(monthlyProfit);

    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= 900;
        final isMedium = constraints.maxWidth >= 600;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // شريط العنوان ومبدّل السنة والأزرار السريعة
            _buildTopBar(isDark, isMedium, titleColor, mutedColor),
            const SizedBox(height: 14),

            // 1) بطاقات المؤشرات الرئيسية (4 KPI Cards + Sparklines)
            GridView.count(
              crossAxisCount: isWide ? 4 : (isMedium ? 2 : 1),
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
              childAspectRatio: isWide ? 1.85 : (isMedium ? 2.35 : 2.9),
              children: [
                _buildKpiCard(
                  isDark: isDark,
                  title: 'رصيد الخزينة والبنوك',
                  value: _fmtCurrency(primaryTreasuryVal, primaryTreasuryCur),
                  valueDirection: _moneyDir(primaryTreasuryCur),
                  icon: Icons.account_balance_rounded,
                  accent: AppTheme.accentGold,
                  subtitle: otherCurrencies.isNotEmpty
                      ? otherCurrencies.join('  •  ')
                      : '${_treasuryAccounts.length} حسابات مسجلة',
                  sparkValues: null,
                  trendPct: null,
                ),
                _buildKpiCard(
                  isDark: isDark,
                  title: 'صافي الأرباح ($_selectedYear)',
                  value: _fmtBase(netProfit),
                  valueDirection: _moneyDir(_baseCurrencyCode),
                  icon: Icons.trending_up_rounded,
                  accent: netProfit >= 0 ? AppTheme.successGreen : AppTheme.dangerRed,
                  sparkValues: monthlyProfit,
                  trendPct: profitTrend,
                ),
                _buildKpiCard(
                  isDark: isDark,
                  title: 'إجمالي المصروفات ($_selectedYear)',
                  value: _fmtBase(totalExp),
                  valueDirection: _moneyDir(_baseCurrencyCode),
                  icon: Icons.trending_down_rounded,
                  accent: AppTheme.dangerRed,
                  sparkValues: monthlyExp,
                  trendPct: expTrend,
                  invertTrendColor: true,
                ),
                _buildKpiCard(
                  isDark: isDark,
                  title: 'إجمالي الإيرادات ($_selectedYear)',
                  value: _fmtBase(totalRev),
                  valueDirection: _moneyDir(_baseCurrencyCode),
                  icon: Icons.north_east_rounded,
                  accent: isDark ? AppTheme.brightTeal : AppTheme.primaryTeal,
                  sparkValues: monthlyRev,
                  trendPct: revTrend,
                ),
              ],
            ),
            const SizedBox(height: 14),

            // 2) المخططان الرئيسيان: التحليل المالي الشهري + توزيع المصروفات
            if (isWide)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 7,
                    child: _buildMonthlyChartCard(
                      isDark,
                      true,
                      monthlyRev,
                      monthlyExp,
                      titleColor,
                      mutedColor,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    flex: 4,
                    child: _buildExpenseDonutCard(
                      isDark,
                      slices,
                      totalExp,
                      titleColor,
                      mutedColor,
                    ),
                  ),
                ],
              )
            else ...[
              _buildMonthlyChartCard(
                isDark,
                isMedium,
                monthlyRev,
                monthlyExp,
                titleColor,
                mutedColor,
              ),
              const SizedBox(height: 14),
              _buildExpenseDonutCard(
                isDark,
                slices,
                totalExp,
                titleColor,
                mutedColor,
              ),
            ],
            const SizedBox(height: 14),

            // 3) آخر الحركات والعمليات المالية + الوصول السريع
            if (isWide)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 8,
                    child: _buildRecentTransactionsCard(
                      isDark,
                      true,
                      filteredTxns,
                      titleColor,
                      mutedColor,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    flex: 3,
                    child: _buildQuickAccessCard(isDark, titleColor),
                  ),
                ],
              )
            else ...[
              _buildRecentTransactionsCard(
                isDark,
                isMedium,
                filteredTxns,
                titleColor,
                mutedColor,
              ),
              const SizedBox(height: 14),
              _buildQuickAccessCard(isDark, titleColor),
            ],
          ],
        );
      },
    );
  }

  Widget _buildTopBar(bool isDark, bool isMedium, Color titleColor, Color mutedColor) {
    final surface = isDark ? AppTheme.darkSurface : Colors.white;
    final border = isDark ? AppTheme.darkBorder : AppTheme.borderLight;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 10,
        runSpacing: 10,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  gradient: AppTheme.tealGradient,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.dashboard_rounded, color: AppTheme.lightGold, size: 18),
              ),
              const SizedBox(width: 10),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'مؤشرات الأداء المالي',
                    style: TextStyle(fontSize: isMedium ? 16 : 14.5, fontWeight: FontWeight.w800, color: titleColor),
                  ),
                  Text(
                    'بيانات مباشرة من قاعدة البيانات المحلية • العملة الأساسية: $_baseCurrencySymbol',
                    style: TextStyle(fontSize: 11, color: mutedColor),
                  ),
                ],
              ),
            ],
          ),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              if (widget.onNewInvoice != null)
                _actionChip('+ فاتورة جديدة', Icons.add_rounded, AppTheme.primaryTeal, widget.onNewInvoice!),
              if (widget.onNewReceiptVoucher != null)
                _actionChip('سند قبض', Icons.receipt_long_rounded, AppTheme.successGreen, widget.onNewReceiptVoucher!),
              if (widget.onNewPaymentVoucher != null)
                _actionChip('سند صرف', Icons.swap_horiz_rounded, AppTheme.accentGold, widget.onNewPaymentVoucher!),
              Container(
                decoration: BoxDecoration(
                  color: surface,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: border),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: 'السنة السابقة',
                      onPressed: () {
                        setState(() {
                          _selectedYear--;
                          _selectedMonth = null;
                        });
                        _animCtrl.forward(from: 0);
                      },
                      icon: const Icon(Icons.chevron_right_rounded, size: 18),
                    ),
                    Text(
                      '$_selectedYear',
                      style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5, color: titleColor),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: 'السنة التالية',
                      onPressed: () {
                        setState(() {
                          _selectedYear++;
                          _selectedMonth = null;
                        });
                        _animCtrl.forward(from: 0);
                      },
                      icon: const Icon(Icons.chevron_left_rounded, size: 18),
                    ),
                  ],
                ),
              ),
              IconButton.filledTonal(
                tooltip: 'تحديث المؤشرات',
                onPressed: _loadData,
                icon: const Icon(Icons.refresh_rounded, size: 19),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _actionChip(String label, IconData icon, Color color, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: Colors.white, size: 15),
            const SizedBox(width: 4),
            Text(label, style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.bold)),
          ],
        ),
      ),
    );
  }

  Widget _buildKpiCard({
    required bool isDark,
    required String title,
    required String value,
    required IconData icon,
    required Color accent,
    TextDirection valueDirection = TextDirection.rtl,
    List<double>? sparkValues,
    double? trendPct,
    bool invertTrendColor = false,
    String? subtitle,
  }) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;

    Color trendColor = mutedColor;
    String trendText = '—';
    IconData trendIcon = Icons.remove_rounded;
    if (trendPct != null) {
      final isUp = trendPct >= 0;
      final good = invertTrendColor ? !isUp : isUp;
      trendColor = good ? AppTheme.successGreen : AppTheme.dangerRed;
      trendText = '${isUp ? '+' : ''}${trendPct.toStringAsFixed(1)}%';
      trendIcon = isUp ? Icons.trending_up_rounded : Icons.trending_down_rounded;
    }

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: mutedColor),
                ),
              ),
              Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: _tint(accent, isDark ? 0.22 : 0.13),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, color: accent, size: 17),
              ),
            ],
          ),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: Text(
              value,
              textDirection: valueDirection,
              style: TextStyle(fontSize: 21, fontWeight: FontWeight.w900, color: titleColor),
            ),
          ),
          Row(
            children: [
              if (subtitle != null)
                Expanded(
                  child: Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: mutedColor),
                  ),
                )
              else
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(trendIcon, size: 14, color: trendColor),
                    const SizedBox(width: 3),
                    Text(
                      trendPct != null ? trendText : 'بانتظار مقارنة شهرين',
                      style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: trendColor),
                    ),
                  ],
                ),
              if (sparkValues != null) ...[
                const Spacer(),
                SizedBox(
                  width: 78,
                  height: 28,
                  child: AnimatedBuilder(
                    animation: _anim,
                    builder: (_, __) => CustomPaint(
                      painter: _SparklinePainter(
                        values: sparkValues,
                        color: accent,
                        progress: _anim.value,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildMonthlyChartCard(
    bool isDark,
    bool showFullMonths,
    List<double> revenues,
    List<double> expenses,
    Color titleColor,
    Color mutedColor,
  ) {
    final revColor = isDark ? AppTheme.brightTeal : AppTheme.primaryTeal;
    final expColor = AppTheme.accentGold;
    final revLineColor = AppTheme.successGreen;
    final expLineColor = const Color(0xFF3A7CA5);
    final hasAnyData = revenues.any((v) => v > 0) || expenses.any((v) => v > 0);
    final sel = _selectedMonth;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 10,
            runSpacing: 8,
            children: [
              Text(
                'التحليل المالي الشهري ($_selectedYear)',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: titleColor),
              ),
              Wrap(
                spacing: 12,
                children: [
                  _legendDot('الإيرادات', revColor, titleColor),
                  _legendDot('المصروفات', expColor, titleColor),
                ],
              ),
            ],
          ),
          if (sel != null) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: _tint(revColor, isDark ? 0.16 : 0.08),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: _tint(revColor, 0.3)),
              ),
              child: Wrap(
                spacing: 14,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text('${_monthsAr[sel]} $_selectedYear', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12, color: titleColor)),
                  Text('الإيرادات: ${_fmtBase(revenues[sel])}', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: revColor)),
                  Text('المصروفات: ${_fmtBase(expenses[sel])}', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: expColor)),
                  Text(
                    'الصافي: ${_fmtBase(revenues[sel] - expenses[sel])}',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.bold,
                      color: (revenues[sel] - expenses[sel]) >= 0 ? AppTheme.successGreen : AppTheme.dangerRed,
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 12),
          SizedBox(
            height: 245,
            child: LayoutBuilder(
              builder: (context, c) {
                final chartSize = Size(c.maxWidth, c.maxHeight);
                final labels = showFullMonths ? _monthsAr : _monthsShort;
                return Stack(
                  children: [
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTapDown: (d) {
                        final idx = _MonthlyComboChartPainter.hitTestMonth(d.localPosition, chartSize);
                        setState(() => _selectedMonth = (_selectedMonth == idx) ? null : idx);
                      },
                      child: AnimatedBuilder(
                        animation: _anim,
                        builder: (_, __) => CustomPaint(
                          size: chartSize,
                          painter: _MonthlyComboChartPainter(
                            revenues: revenues,
                            expenses: expenses,
                            monthLabels: labels,
                            selectedMonth: _selectedMonth,
                            progress: _anim.value,
                            isDark: isDark,
                            revenueColor: revColor,
                            expenseColor: expColor,
                            revLineColor: revLineColor,
                            expLineColor: expLineColor,
                          ),
                        ),
                      ),
                    ),
                    if (!hasAnyData)
                      Center(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                          decoration: BoxDecoration(
                            color: _tint(isDark ? AppTheme.darkSurface : Colors.white, 0.92),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: isDark ? AppTheme.darkBorder : AppTheme.borderLight),
                          ),
                          child: Text(
                            'لا توجد فواتير أو سندات مسجلة في سنة $_selectedYear بعد',
                            style: TextStyle(fontSize: 12, color: mutedColor, fontWeight: FontWeight.bold),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'اضغط على أي شهر لعرض تفاصيل الإيرادات والمصروفات وصافي الربح',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 10.5, color: mutedColor),
          ),
        ],
      ),
    );
  }

  Widget _buildExpenseDonutCard(
    bool isDark,
    List<_ExpenseSlice> slices,
    double totalExp,
    Color titleColor,
    Color mutedColor,
  ) {
    final sel = (_selectedSlice != null && _selectedSlice! < slices.length) ? slices[_selectedSlice!] : null;
    final centerLabel = sel?.label ?? 'إجمالي المصروفات';
    final centerVal = sel != null
        ? '${(totalExp > 0 ? (sel.amount / totalExp) * 100 : 0).toStringAsFixed(1)}%'
        : _compactNumber(totalExp);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'توزيع المصروفات',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: titleColor),
          ),
          const SizedBox(height: 14),
          SizedBox(
            height: 180,
            child: LayoutBuilder(
              builder: (context, c) {
                final size = Size(c.maxWidth, c.maxHeight);
                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (d) {
                    if (slices.isEmpty) return;
                    final idx = _ExpenseDonutPainter.hitTestSlice(d.localPosition, size, slices, totalExp);
                    setState(() => _selectedSlice = (_selectedSlice == idx) ? null : idx);
                  },
                  child: AnimatedBuilder(
                    animation: _anim,
                    builder: (_, __) => CustomPaint(
                      size: size,
                      painter: _ExpenseDonutPainter(
                        slices: slices,
                        total: totalExp,
                        selectedIndex: _selectedSlice,
                        progress: _anim.value,
                        isDark: isDark,
                        centerTitle: centerLabel,
                        centerValue: centerVal,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 14),
          if (slices.isEmpty)
            Center(
              child: Text(
                'لا توجد مصروفات أو مشتريات مسجلة في $_selectedYear',
                style: TextStyle(fontSize: 11.5, color: mutedColor),
              ),
            )
          else
            Column(
              children: List.generate(slices.length, (i) {
                final s = slices[i];
                final pct = totalExp > 0 ? (s.amount / totalExp) * 100 : 0.0;
                final isSelected = _selectedSlice == i;
                return InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => setState(() => _selectedSlice = isSelected ? null : i),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                    decoration: BoxDecoration(
                      color: isSelected ? _tint(s.color, isDark ? 0.2 : 0.1) : Colors.transparent,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      children: [
                        Container(width: 10, height: 10, decoration: BoxDecoration(color: s.color, shape: BoxShape.circle)),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            s.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12, fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600, color: titleColor),
                          ),
                        ),
                        Text(
                          '${pct.toStringAsFixed(1)}%',
                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: mutedColor),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          _fmtBase(s.amount),
                          textDirection: _moneyDir(_baseCurrencyCode),
                          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: titleColor),
                        ),
                      ],
                    ),
                  ),
                );
              }),
            ),
        ],
      ),
    );
  }

  Widget _buildRecentTransactionsCard(
    bool isDark,
    bool isWide,
    List<_TxnItem> txns,
    Color titleColor,
    Color mutedColor,
  ) {
    final border = isDark ? AppTheme.darkBorder : AppTheme.borderLight;
    final headerBg = isDark ? AppTheme.darkCanvasBg : const Color(0xFFF2F6F6);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              Text(
                'آخر الحركات والعمليات المالية',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: titleColor),
              ),
              Wrap(
                spacing: 6,
                children: [
                  _txnFilterPill('الكل', 0, isDark),
                  _txnFilterPill('مبيعات', 1, isDark),
                  _txnFilterPill('مشتريات', 2, isDark),
                  _txnFilterPill('سندات', 3, isDark),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (txns.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 28),
              child: Center(
                child: Text('لا توجد حركات مالية مطابقة حالياً', style: TextStyle(color: mutedColor, fontSize: 12.5)),
              ),
            )
          else
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: ConstrainedBox(
                constraints: BoxConstraints(minWidth: isWide ? 620 : 580),
                child: Column(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      decoration: BoxDecoration(color: headerBg, borderRadius: BorderRadius.circular(8)),
                      child: Row(
                        children: [
                          SizedBox(width: 92, child: Text('التاريخ', style: _thStyle(mutedColor))),
                          SizedBox(width: 88, child: Text('رقم المستند', style: _thStyle(mutedColor))),
                          SizedBox(width: 150, child: Text('البيان / الحساب', style: _thStyle(mutedColor))),
                          SizedBox(width: 82, child: Text('النوع', style: _thStyle(mutedColor))),
                          SizedBox(width: 96, child: Text('المبلغ', style: _thStyle(mutedColor))),
                          SizedBox(width: 78, child: Text('الحالة', textAlign: TextAlign.center, style: _thStyle(mutedColor))),
                        ],
                      ),
                    ),
                    ...txns.map((t) {
                      final statusColor = _statusBadgeColor(t.status);
                      return Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: border, width: 0.7))),
                        child: Row(
                          children: [
                            SizedBox(
                              width: 92,
                              child: Text(t.dateText, maxLines: 1, overflow: TextOverflow.ellipsis, textDirection: TextDirection.ltr, style: TextStyle(fontSize: 11, color: mutedColor)),
                            ),
                            SizedBox(
                              width: 88,
                              child: Text(t.docNo, maxLines: 1, overflow: TextOverflow.ellipsis, textDirection: TextDirection.ltr, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: titleColor)),
                            ),
                            SizedBox(
                              width: 150,
                              child: Text(t.account, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: titleColor)),
                            ),
                            SizedBox(
                              width: 82,
                              child: Text(t.kindLabel, style: TextStyle(fontSize: 11.5, color: mutedColor, fontWeight: FontWeight.w600)),
                            ),
                            SizedBox(
                              width: 96,
                              child: Text(_fmtCurrency(t.amount, t.currency), textDirection: _moneyDir(t.currency), style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: titleColor)),
                            ),
                            SizedBox(
                              width: 78,
                              child: Center(
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: _tint(statusColor, isDark ? 0.22 : 0.14),
                                    borderRadius: BorderRadius.circular(20),
                                  ),
                                  child: Text(
                                    t.status,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: statusColor),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    }),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildQuickAccessCard(bool isDark, Color titleColor) {
    final border = isDark ? AppTheme.darkBorder : AppTheme.borderLight;
    final bg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;

    Widget quickTile(String title, IconData icon, VoidCallback? onTap) {
      return InkWell(
        onTap: onTap ?? () {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('افتح شاشة «$title» من القائمة الجانبية')),
          );
        },
        borderRadius: BorderRadius.circular(10),
        child: Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: border),
          ),
          child: Row(
            children: [
              Icon(icon, size: 19, color: isDark ? AppTheme.lightGold : AppTheme.primaryTeal),
              const SizedBox(width: 10),
              Expanded(
                child: Text(title, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold, color: titleColor)),
              ),
              Icon(Icons.chevron_left_rounded, size: 18, color: isDark ? AppTheme.darkTextMuted : AppTheme.textMuted),
            ],
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('الوصول السريع', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: titleColor)),
          const SizedBox(height: 12),
          quickTile('الميزانية العمومية', Icons.balance_rounded, widget.onOpenBalanceSheet),
          quickTile('الأرباح والخسائر', Icons.show_chart_rounded, widget.onOpenProfitLoss),
          quickTile('التدفق النقدي', Icons.swap_horiz_rounded, widget.onOpenCashFlow),
        ],
      ),
    );
  }

  Widget _txnFilterPill(String label, int index, bool isDark) {
    final active = _txnFilter == index;
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => setState(() => _txnFilter = index),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: active ? AppTheme.primaryTeal : (isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: active ? AppTheme.primaryTeal : (isDark ? AppTheme.darkBorder : AppTheme.borderLight)),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.bold,
            color: active ? Colors.white : (isDark ? AppTheme.darkTextMuted : AppTheme.textMuted),
          ),
        ),
      ),
    );
  }

  Widget _legendDot(String label, Color color, Color textColor) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(width: 9, height: 9, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
        const SizedBox(width: 5),
        Text(label, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: textColor)),
      ],
    );
  }

  TextStyle _thStyle(Color color) => TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: color);

  Color _statusBadgeColor(String status) {
    final s = status.trim().toLowerCase();
    if (s == 'مدفوعة' || s == 'paid' || s == 'معتمد' || s == 'معتمدة' || s == 'approved') {
      return AppTheme.successGreen;
    }
    if (s == 'مرتجع' || s == 'ملغي' || s == 'returned') {
      return AppTheme.dangerRed;
    }
    return AppTheme.accentGold;
  }
}

// ─────────────────────────────────────────────
// رسام المنحنى المصغّر (Sparkline) لبطاقات KPI
// ─────────────────────────────────────────────
class _SparklinePainter extends CustomPainter {
  final List<double> values;
  final Color color;
  final double progress;

  _SparklinePainter({required this.values, required this.color, required this.progress});

  @override
  void paint(Canvas canvas, Size size) {
    if (values.length < 2 || size.width <= 0 || size.height <= 0) return;
    final minV = values.reduce(math.min);
    final maxV = values.reduce(math.max);
    final range = (maxV - minV).abs();
    final pts = <Offset>[];
    for (int i = 0; i < values.length; i++) {
      final x = (i / (values.length - 1)) * size.width;
      final norm = range < 0.001 ? 0.5 : (values[i] - minV) / range;
      final y = size.height - 3 - norm * (size.height - 6);
      pts.add(Offset(x, y));
    }

    final line = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (int i = 1; i < pts.length; i++) {
      final prev = pts[i - 1];
      final curr = pts[i];
      final cx = (prev.dx + curr.dx) / 2;
      line.cubicTo(cx, prev.dy, cx, curr.dy, curr.dx, curr.dy);
    }

    final area = Path.from(line)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();

    canvas.save();
    canvas.clipRect(Rect.fromLTWH(0, 0, size.width * progress.clamp(0.0, 1.0), size.height));
    canvas.drawPath(
      area,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [_tint(color, 0.28), _tint(color, 0.0)],
        ).createShader(Offset.zero & size),
    );
    canvas.drawPath(
      line,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _SparklinePainter old) =>
      old.progress != progress || old.color != color || old.values != values;
}

// ─────────────────────────────────────────────
// رسام التحليل المالي الشهري (أعمدة + منحنيات ناعمة)
// ─────────────────────────────────────────────
class _MonthlyComboChartPainter extends CustomPainter {
  static const double _leftPad = 46;
  static const double _rightPad = 10;
  static const double _topPad = 14;
  static const double _bottomPad = 26;

  final List<double> revenues;
  final List<double> expenses;
  final List<String> monthLabels;
  final int? selectedMonth;
  final double progress;
  final bool isDark;
  final Color revenueColor;
  final Color expenseColor;
  final Color revLineColor;
  final Color expLineColor;

  _MonthlyComboChartPainter({
    required this.revenues,
    required this.expenses,
    required this.monthLabels,
    required this.selectedMonth,
    required this.progress,
    required this.isDark,
    required this.revenueColor,
    required this.expenseColor,
    required this.revLineColor,
    required this.expLineColor,
  });

  static int? hitTestMonth(Offset pos, Size size) {
    final plotW = size.width - _leftPad - _rightPad;
    if (plotW <= 0 || pos.dx < _leftPad || pos.dx > size.width - _rightPad) return null;
    final step = plotW / 12;
    return ((pos.dx - _leftPad) / step).floor().clamp(0, 11);
  }

  double _niceMax(double raw) {
    if (raw <= 0) return 100;
    final mag = math.pow(10, (math.log(raw) / math.ln10).floor()).toDouble();
    final f = raw / mag;
    if (f <= 1.2) return 1.2 * mag;
    if (f <= 2) return 2 * mag;
    if (f <= 4) return 4 * mag;
    if (f <= 5) return 5 * mag;
    return 10 * mag;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final plotW = size.width - _leftPad - _rightPad;
    final plotH = size.height - _topPad - _bottomPad;
    if (plotW <= 20 || plotH <= 20) return;

    double rawMax = 0;
    for (int i = 0; i < 12; i++) {
      rawMax = math.max(rawMax, math.max(revenues[i], expenses[i]));
    }
    final maxVal = _niceMax(rawMax);
    final gridColor = isDark ? const Color(0xFF2D3E3E) : const Color(0xFFE3ECEC);
    final labelColor = isDark ? const Color(0xFF9EB0B0) : const Color(0xFF6B7F7F);

    // خطوط الشبكة الأفقية وأرقام المحور الرأسي
    const ticks = 4;
    final gridPaint = Paint()..color = gridColor..strokeWidth = 0.8;
    for (int t = 0; t <= ticks; t++) {
      final frac = t / ticks;
      final y = _topPad + plotH * (1 - frac);
      canvas.drawLine(Offset(_leftPad, y), Offset(_leftPad + plotW, y), gridPaint);
      final tp = TextPainter(
        text: TextSpan(
          text: _compactNumber(maxVal * frac),
          style: TextStyle(fontSize: 9.5, color: labelColor, fontWeight: FontWeight.w600),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(_leftPad - tp.width - 6, y - tp.height / 2));
    }

    final step = plotW / 12;
    final barW = (step * 0.27).clamp(4.0, 14.0);
    final gap = (step * 0.08).clamp(1.5, 4.0);
    final revPts = <Offset>[];
    final expPts = <Offset>[];

    for (int i = 0; i < 12; i++) {
      final cx = _leftPad + step * (i + 0.5);

      if (selectedMonth == i) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(_leftPad + step * i + 2, _topPad, step - 4, plotH),
            const Radius.circular(6),
          ),
          Paint()..color = _tint(revenueColor, isDark ? 0.16 : 0.08),
        );
      }

      final rH = (revenues[i] / maxVal) * plotH * progress;
      final eH = (expenses[i] / maxVal) * plotH * progress;
      final base = _topPad + plotH;

      // عمود الإيرادات
      canvas.drawRRect(
        RRect.fromRectAndCorners(
          Rect.fromLTWH(cx - gap / 2 - barW, base - rH, barW, rH),
          topLeft: const Radius.circular(3.5),
          topRight: const Radius.circular(3.5),
        ),
        Paint()..color = revenueColor,
      );

      // عمود المصروفات
      canvas.drawRRect(
        RRect.fromRectAndCorners(
          Rect.fromLTWH(cx + gap / 2, base - eH, barW, eH),
          topLeft: const Radius.circular(3.5),
          topRight: const Radius.circular(3.5),
        ),
        Paint()..color = expenseColor,
      );

      revPts.add(Offset(cx, base - rH));
      expPts.add(Offset(cx, base - eH));

      // اسم الشهر
      final mp = TextPainter(
        text: TextSpan(
          text: monthLabels[i],
          style: TextStyle(
            fontSize: 9.2,
            color: selectedMonth == i ? revenueColor : labelColor,
            fontWeight: selectedMonth == i ? FontWeight.w800 : FontWeight.w600,
          ),
        ),
        textDirection: TextDirection.rtl,
      )..layout();
      mp.paint(canvas, Offset(cx - mp.width / 2, base + 6));
    }

    // منحنيات الاتجاه الناعمة فوق الأعمدة
    if (rawMax > 0) {
      _drawSmoothOverlay(canvas, revPts, _topPad + plotH, revLineColor);
      _drawSmoothOverlay(canvas, expPts, _topPad + plotH, expLineColor);
    }
  }

  void _drawSmoothOverlay(Canvas canvas, List<Offset> pts, double baseY, Color color) {
    final path = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (int i = 1; i < pts.length; i++) {
      final p0 = pts[i - 1];
      final p1 = pts[i];
      final cx = (p0.dx + p1.dx) / 2;
      path.cubicTo(cx, p0.dy, cx, p1.dy, p1.dx, p1.dy);
    }
    final fill = Path.from(path)
      ..lineTo(pts.last.dx, baseY)
      ..lineTo(pts.first.dx, baseY)
      ..close();
    canvas.drawPath(
      fill,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [_tint(color, 0.16), _tint(color, 0.0)],
        ).createShader(Rect.fromLTWH(_leftPad, _topPad, pts.last.dx - pts.first.dx, baseY - _topPad)),
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.1
        ..strokeCap = StrokeCap.round,
    );
    for (int i = 0; i < pts.length; i++) {
      final active = selectedMonth == i;
      canvas.drawCircle(pts[i], active ? 4.2 : 2.3, Paint()..color = color);
      if (active) {
        canvas.drawCircle(pts[i], 2.0, Paint()..color = Colors.white);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _MonthlyComboChartPainter old) =>
      old.progress != progress ||
      old.selectedMonth != selectedMonth ||
      old.isDark != isDark ||
      old.revenues != revenues ||
      old.expenses != expenses;
}

// ─────────────────────────────────────────────
// رسام الدائرة المفرّغة (Donut) لتوزيع المصروفات
// ─────────────────────────────────────────────
class _ExpenseDonutPainter extends CustomPainter {
  final List<_ExpenseSlice> slices;
  final double total;
  final int? selectedIndex;
  final double progress;
  final bool isDark;
  final String centerTitle;
  final String centerValue;

  _ExpenseDonutPainter({
    required this.slices,
    required this.total,
    required this.selectedIndex,
    required this.progress,
    required this.isDark,
    required this.centerTitle,
    required this.centerValue,
  });

  static int? hitTestSlice(Offset pos, Size size, List<_ExpenseSlice> slices, double total) {
    if (total <= 0 || slices.isEmpty) return null;
    final center = Offset(size.width / 2, size.height / 2);
    final outer = (math.min(size.width, size.height) / 2) - 6;
    final inner = outer * 0.48;
    final dx = pos.dx - center.dx;
    final dy = pos.dy - center.dy;
    final dist = math.sqrt(dx * dx + dy * dy);
    if (dist < inner || dist > outer + 8) return null;
    double angle = math.atan2(dy, dx) + math.pi / 2;
    if (angle < 0) angle += 2 * math.pi;
    double acc = 0;
    for (int i = 0; i < slices.length; i++) {
      final sweep = (slices[i].amount / total) * 2 * math.pi;
      if (angle >= acc && angle <= acc + sweep) return i;
      acc += sweep;
    }
    return null;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final baseRadius = (math.min(size.width, size.height) / 2) - 18;
    final strokeW = (baseRadius * 0.36).clamp(16.0, 28.0);
    final trackColor = isDark ? const Color(0xFF283A3A) : const Color(0xFFE7EFEF);

    if (total <= 0 || slices.isEmpty) {
      canvas.drawCircle(
        center,
        baseRadius,
        Paint()
          ..color = trackColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeW,
      );
    } else {
      double start = -math.pi / 2;
      final gap = slices.length > 1 ? 0.035 : 0.0;
      for (int i = 0; i < slices.length; i++) {
        final s = slices[i];
        final fullSweep = (s.amount / total) * 2 * math.pi * progress;
        final drawSweep = math.max(0.0, fullSweep - gap);
        final isSel = selectedIndex == i;
        final r = isSel ? baseRadius + 4 : baseRadius;
        canvas.drawArc(
          Rect.fromCircle(center: center, radius: r),
          start + gap / 2,
          drawSweep,
          false,
          Paint()
            ..color = s.color
            ..style = PaintingStyle.stroke
            ..strokeWidth = isSel ? strokeW + 5 : strokeW
            ..strokeCap = StrokeCap.butt,
        );
        start += fullSweep;
      }
    }

    final titlePainter = TextPainter(
      text: TextSpan(
        text: centerTitle,
        style: TextStyle(
          fontSize: 10,
          color: isDark ? const Color(0xFF9EB0B0) : const Color(0xFF6B7F7F),
          fontWeight: FontWeight.w600,
        ),
      ),
      textAlign: TextAlign.center,
      textDirection: TextDirection.rtl,
      maxLines: 1,
    )..layout(maxWidth: baseRadius * 1.35);
    titlePainter.paint(canvas, Offset(center.dx - titlePainter.width / 2, center.dy - titlePainter.height - 1));

    final valPainter = TextPainter(
      text: TextSpan(
        text: centerValue,
        style: TextStyle(
          fontSize: 16,
          color: isDark ? Colors.white : const Color(0xFF142A2A),
          fontWeight: FontWeight.w900,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    valPainter.paint(canvas, Offset(center.dx - valPainter.width / 2, center.dy + 1));
  }

  @override
  bool shouldRepaint(covariant _ExpenseDonutPainter old) =>
      old.progress != progress ||
      old.selectedIndex != selectedIndex ||
      old.isDark != isDark ||
      old.total != total;
}
// END_OF_FINANCIAL_ANALYTICS_DASHBOARD
