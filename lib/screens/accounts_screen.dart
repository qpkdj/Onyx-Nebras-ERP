import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import '../theme/app_theme.dart';
import '../database/db_helper.dart';

typedef _Row = Map<String, dynamic>;
typedef _RowList = List<_Row>;
typedef _DoubleMap = Map<String, double>;

double _toDouble(dynamic value) {
  if (value == null) return 0.0;
  if (value is num) return value.toDouble();
  return double.tryParse('$value'.trim()) ?? 0.0;
}

_RowList _toRowList(dynamic raw) {
  final _RowList result = [];
  if (raw is Iterable) {
    for (final item in raw) {
      if (item is Map) {
        result.add(_Row.from(item));
      }
    }
  }
  return result;
}

Color _tint(Color color, double opacity) {
  final alpha = (opacity * 255).round().clamp(0, 255);
  return color.withAlpha(alpha);
}

class AccountsScreen extends StatefulWidget {
  const AccountsScreen({super.key});

  @override
  State<AccountsScreen> createState() => _AccountsScreenState();
}

class _AccountsScreenState extends State<AccountsScreen> {
  // 0: دليل الحسابات, 1: ميزان المراجعة, 2: دفتر القيود اليومية
  int _activeTab = 0;

  _RowList _accounts = [];
  _RowList _allEntries = [];
  bool _loading = true;

  String _filterType = 'الكل';
  String _sortBy = 'code'; // code | balance_desc | balance_asc
  String _searchQuery = '';
  String _journalSearch = '';

  final _searchCtrl = TextEditingController();
  final _journalSearchCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _journalSearchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    _RowList accounts = [];
    _RowList entries = [];

    try {
      final rawAccounts = await DbHelper.instance.getAccounts();
      accounts = _toRowList(rawAccounts);
    } catch (_) {
      accounts = [];
    }

    try {
      final db = await DbHelper.instance.database;
      final rawEntries = await db.query('journal_entries', orderBy: 'id DESC');
      entries = _toRowList(rawEntries);
    } catch (_) {
      entries = [];
    }

    if (!mounted) return;
    setState(() {
      _accounts = accounts;
      _allEntries = entries;
      _loading = false;
    });
  }

  Color _typeColor(String type) {
    switch (type) {
      case 'أصول':
        return AppTheme.primaryTeal;
      case 'خصوم':
        return AppTheme.accentGold;
      case 'إيرادات':
        return AppTheme.successGreen;
      case 'مصروفات':
        return AppTheme.dangerRed;
      default:
        return AppTheme.textMuted;
    }
  }

  IconData _typeIcon(String type) {
    switch (type) {
      case 'أصول':
        return Icons.account_balance_rounded;
      case 'خصوم':
        return Icons.credit_card_rounded;
      case 'إيرادات':
        return Icons.trending_up_rounded;
      case 'مصروفات':
        return Icons.trending_down_rounded;
      default:
        return Icons.account_balance_wallet_rounded;
    }
  }

  // ─────────────────────────────────────────────
  // طباعة كشف حساب PDF
  // ─────────────────────────────────────────────
  Future<void> _printAccountStatementPdf({
    required String code,
    required String name,
    required String type,
    required double totalDebit,
    required double totalCredit,
    required double balance,
    required _RowList rows,
  }) async {
    try {
      final doc = pw.Document();
      doc.addPage(
        pw.MultiPage(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.all(24),
          build: (pw.Context ctx) => [
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      'ONYX NEBRAS ULTRA ERP',
                      style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold),
                    ),
                    pw.Text('Account Statement', style: const pw.TextStyle(fontSize: 11)),
                  ],
                ),
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    pw.Text(
                      'Account: $code',
                      style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold),
                    ),
                    pw.Text('Type: $type', style: const pw.TextStyle(fontSize: 10)),
                  ],
                ),
              ],
            ),
            pw.Divider(),
            pw.SizedBox(height: 6),
            pw.Text(
              'Name: $name',
              style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold),
            ),
            pw.SizedBox(height: 8),
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(
                  'Total Debit: \$${totalDebit.toStringAsFixed(2)}',
                  style: const pw.TextStyle(fontSize: 10),
                ),
                pw.Text(
                  'Total Credit: \$${totalCredit.toStringAsFixed(2)}',
                  style: const pw.TextStyle(fontSize: 10),
                ),
                pw.Text(
                  'Current Balance: \$${balance.toStringAsFixed(2)}',
                  style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold),
                ),
              ],
            ),
            pw.SizedBox(height: 12),
            pw.TableHelper.fromTextArray(
              headers: const ['Date', 'Ref', 'Debit', 'Credit', 'Note'],
              data: rows.map((r) {
                final d = _toDouble(r['debit']);
                final c = _toDouble(r['credit']);
                return [
                  '${r['date'] ?? ''}',
                  '${r['ref_no'] ?? ''}',
                  d > 0 ? '\$${d.toStringAsFixed(2)}' : '-',
                  c > 0 ? '\$${c.toStringAsFixed(2)}' : '-',
                  '${r['note'] ?? ''}',
                ];
              }).toList(),
            ),
          ],
        ),
      );
      await Printing.layoutPdf(
        onLayout: (PdfPageFormat format) async => doc.save(),
        name: 'statement_$code.pdf',
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.dangerRed,
          content: Text('تعذر طباعة كشف الحساب PDF: $e'),
        ),
      );
    }
  }

  // ─────────────────────────────────────────────
  // طباعة ميزان المراجعة PDF
  // ─────────────────────────────────────────────
  Future<void> _printTrialBalancePdf(
    _RowList rows,
    double sumDebit,
    double sumCredit,
  ) async {
    try {
      final doc = pw.Document();
      final now = DateTime.now();
      doc.addPage(
        pw.MultiPage(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.all(24),
          build: (pw.Context ctx) => [
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      'ONYX NEBRAS ULTRA ERP',
                      style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold),
                    ),
                    pw.Text('Trial Balance Report', style: const pw.TextStyle(fontSize: 11)),
                  ],
                ),
                pw.Text(
                  'Date: ${now.day}/${now.month}/${now.year}',
                  style: const pw.TextStyle(fontSize: 10),
                ),
              ],
            ),
            pw.Divider(),
            pw.SizedBox(height: 10),
            pw.TableHelper.fromTextArray(
              headers: const ['Code', 'Account', 'Type', 'Debit', 'Credit', 'Balance'],
              data: rows.map((r) {
                return [
                  '${r['code'] ?? ''}',
                  '${r['name'] ?? ''}',
                  '${r['type'] ?? ''}',
                  '\$${_toDouble(r['debit']).toStringAsFixed(2)}',
                  '\$${_toDouble(r['credit']).toStringAsFixed(2)}',
                  '\$${_toDouble(r['balance']).toStringAsFixed(2)}',
                ];
              }).toList(),
            ),
            pw.SizedBox(height: 14),
            pw.Divider(),
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(
                  'Total Debit: \$${sumDebit.toStringAsFixed(2)}',
                  style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 11),
                ),
                pw.Text(
                  'Total Credit: \$${sumCredit.toStringAsFixed(2)}',
                  style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 11),
                ),
                pw.Text(
                  (sumDebit - sumCredit).abs() < 0.01
                      ? 'Status: BALANCED'
                      : 'Diff: \$${(sumDebit - sumCredit).abs().toStringAsFixed(2)}',
                  style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 11),
                ),
              ],
            ),
          ],
        ),
      );
      await Printing.layoutPdf(
        onLayout: (PdfPageFormat format) async => doc.save(),
        name: 'trial_balance.pdf',
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.dangerRed,
          content: Text('تعذر تصدير ميزان المراجعة PDF: $e'),
        ),
      );
    }
  }

  // ─────────────────────────────────────────────
  // نافذة كشف الحساب التفصيلي
  // ─────────────────────────────────────────────
  Future<void> _showStatementDialog(
    String code,
    String name,
    String type,
    double balance,
  ) async {
    _RowList allRows = [];
    try {
      final raw = await DbHelper.instance.getAccountStatement(code);
      allRows = _toRowList(raw);
    } catch (_) {
      allRows = [];
    }
    if (!mounted) return;

    final isDark = AppTheme.isDark;
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final surfaceColor = isDark ? AppTheme.darkSurface : Colors.white;
    final innerBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;
    final accentIcon = isDark ? AppTheme.lightGold : AppTheme.primaryTeal;

    String stFilter = 'الكل';
    String stSearch = '';

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final rows = allRows.where((r) {
            final d = _toDouble(r['debit']);
            final c = _toDouble(r['credit']);
            if (stFilter == 'مدين' && d <= 0) return false;
            if (stFilter == 'دائن' && c <= 0) return false;
            if (stSearch.isNotEmpty) {
              final q = stSearch.toLowerCase();
              final noteMatch = '${r['note'] ?? ''}'.toLowerCase().contains(q);
              final refMatch = '${r['ref_no'] ?? ''}'.toLowerCase().contains(q);
              if (!noteMatch && !refMatch) return false;
            }
            return true;
          }).toList();

          double totalDebit = 0;
          double totalCredit = 0;
          for (final r in allRows) {
            totalDebit += _toDouble(r['debit']);
            totalCredit += _toDouble(r['credit']);
          }

          double running = 0;
          final color = _typeColor(type);

          return Directionality(
            textDirection: TextDirection.rtl,
            child: AlertDialog(
              backgroundColor: surfaceColor,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
              titlePadding: const EdgeInsets.fromLTRB(18, 16, 18, 10),
              title: Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: _tint(color, isDark ? 0.22 : 0.14),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(_typeIcon(type), color: color, size: 22),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'كشف حساب: $name',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: titleColor,
                          ),
                        ),
                        Text(
                          'رقم: $code  •  $type  •  ${allRows.length} حركة',
                          style: TextStyle(fontSize: 11, color: mutedColor),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: Icon(Icons.print_rounded, color: accentIcon),
                    tooltip: 'طباعة / تصدير PDF',
                    onPressed: () => _printAccountStatementPdf(
                      code: code,
                      name: name,
                      type: type,
                      totalDebit: totalDebit,
                      totalCredit: totalCredit,
                      balance: balance,
                      rows: rows,
                    ),
                  ),
                ],
              ),
              content: SizedBox(
                width: 620,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: _miniKpi(
                              'إجمالي المدين',
                              '\$${totalDebit.toStringAsFixed(2)}',
                              AppTheme.successGreen,
                              isDark,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _miniKpi(
                              'إجمالي الدائن',
                              '\$${totalCredit.toStringAsFixed(2)}',
                              AppTheme.dangerRed,
                              isDark,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _miniKpi(
                              'الرصيد الحالي',
                              '\$${balance.toStringAsFixed(2)}',
                              accentIcon,
                              isDark,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          SizedBox(
                            width: 220,
                            child: TextField(
                              decoration: const InputDecoration(
                                hintText: 'بحث بالمرجع أو البيان...',
                                prefixIcon: Icon(Icons.search_rounded, size: 18),
                                isDense: true,
                              ),
                              onChanged: (v) => setDialogState(() => stSearch = v.trim()),
                            ),
                          ),
                          ...['الكل', 'مدين', 'دائن'].map((f) {
                            final active = stFilter == f;
                            return InkWell(
                              onTap: () => setDialogState(() => stFilter = f),
                              borderRadius: BorderRadius.circular(8),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 8,
                                ),
                                decoration: BoxDecoration(
                                  color: active ? AppTheme.primaryTeal : innerBg,
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: active ? AppTheme.primaryTeal : borderColor,
                                  ),
                                ),
                                child: Text(
                                  f,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    color: active ? Colors.white : mutedColor,
                                  ),
                                ),
                              ),
                            );
                          }),
                        ],
                      ),
                      const SizedBox(height: 12),
                      if (rows.isEmpty)
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(24),
                          decoration: BoxDecoration(
                            color: innerBg,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Center(
                            child: Text(
                              'لا توجد حركات مطابقة في دفتر اليومية لهذا الحساب.',
                              style: TextStyle(color: mutedColor, fontSize: 12.5),
                            ),
                          ),
                        )
                      else
                        ...rows.map((r) {
                          final d = _toDouble(r['debit']);
                          final c = _toDouble(r['credit']);
                          final isDebit = d > 0;
                          running += (d - c);
                          final badgeColor = isDebit
                              ? AppTheme.successGreen
                              : AppTheme.dangerRed;

                          return Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: innerBg,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: borderColor),
                            ),
                            child: Row(
                              children: [
                                CircleAvatar(
                                  radius: 16,
                                  backgroundColor: _tint(badgeColor, isDark ? 0.22 : 0.14),
                                  child: Icon(
                                    isDebit
                                        ? Icons.arrow_downward_rounded
                                        : Icons.arrow_upward_rounded,
                                    size: 16,
                                    color: badgeColor,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '${r['note'] ?? ''}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 12.5,
                                          color: titleColor,
                                        ),
                                      ),
                                      Text(
                                        'المرجع: ${r['ref_no'] ?? '-'}  •  التاريخ: ${r['date'] ?? '-'}',
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          color: mutedColor,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    Text(
                                      isDebit
                                          ? '+\$${d.toStringAsFixed(2)}'
                                          : '-\$${c.toStringAsFixed(2)}',
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w800,
                                        color: badgeColor,
                                      ),
                                    ),
                                    Text(
                                      'التراكمي: \$${running.toStringAsFixed(2)}',
                                      style: TextStyle(
                                        fontSize: 10,
                                        color: mutedColor,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          );
                        }),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('إغلاق'),
                ),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.primaryTeal,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: () => _printAccountStatementPdf(
                    code: code,
                    name: name,
                    type: type,
                    totalDebit: totalDebit,
                    totalCredit: totalCredit,
                    balance: balance,
                    rows: rows,
                  ),
                  icon: const Icon(Icons.picture_as_pdf_rounded, size: 16),
                  label: const Text('تصدير PDF'),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  // ─────────────────────────────────────────────
  // نافذة إنشاء قيد يومي مزدوج
  // ─────────────────────────────────────────────
  Future<void> _showManualJournalDialog() async {
    final Set<String> seenCodes = {};
    final _RowList uniqueAccounts = [];
    for (final a in _accounts) {
      final code = '${a['code'] ?? ''}'.trim();
      if (code.isNotEmpty && seenCodes.add(code)) {
        uniqueAccounts.add(a);
      }
    }

    if (uniqueAccounts.length < 2) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: AppTheme.dangerRed,
          content: Text('أضف حسابين مختلفين على الأقل قبل إنشاء قيد مزدوج'),
        ),
      );
      return;
    }

    final entryNo = await showDialog<String>(
      context: context,
      builder: (ctx) => _ManualJournalDialog(accounts: uniqueAccounts),
    );

    if (entryNo != null && entryNo.isNotEmpty) {
      await _loadData();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.successGreen,
          content: Text('تم ترحيل القيد المزدوج $entryNo بنجاح'),
        ),
      );
    }
  }

  // ─────────────────────────────────────────────
  // نافذة إضافة / تعديل حساب
  // ─────────────────────────────────────────────
  Future<void> _showAddOrEditAccountDialog({_Row? existing}) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => _AccountFormDialog(existing: existing),
    );
    if (saved == true) {
      await _loadData();
    }
  }

  // ─────────────────────────────────────────────
  // البناء الرئيسي
  // ─────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDark;
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final surfaceColor = isDark ? AppTheme.darkSurface : Colors.white;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;
    final accentIcon = isDark ? AppTheme.lightGold : AppTheme.primaryTeal;

    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 60),
        child: Center(child: CircularProgressIndicator()),
      );
    }

    double assets = 0;
    double liabilities = 0;
    double revenues = 0;
    double expenses = 0;

    for (final a in _accounts) {
      final b = _toDouble(a['balance']);
      switch ('${a['type'] ?? ''}') {
        case 'أصول':
          assets += b;
          break;
        case 'خصوم':
          liabilities += b;
          break;
        case 'إيرادات':
          revenues += b;
          break;
        case 'مصروفات':
          expenses += b;
          break;
      }
    }

    final netPosition = assets - liabilities;

    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= 850;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 12,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'الحسابات العامة',
                      style: TextStyle(
                        fontSize: isWide ? 20 : 17.5,
                        fontWeight: FontWeight.w800,
                        color: titleColor,
                      ),
                    ),
                    Text(
                      'صافي المركز المالي (الأصول - الخصوم): \$${netPosition.toStringAsFixed(2)}',
                      style: TextStyle(
                        fontSize: 12,
                        color: accentIcon,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.accentGold,
                        foregroundColor: AppTheme.darkTeal,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                      ),
                      onPressed: _showManualJournalDialog,
                      icon: const Icon(Icons.compare_arrows_rounded, size: 18),
                      label: const Text(
                        'قيد يدوي',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.primaryTeal,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                      ),
                      onPressed: () => _showAddOrEditAccountDialog(),
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: const Text(
                        'حساب جديد',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                  ],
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
              childAspectRatio: isWide ? 2.2 : 1.55,
              children: [
                _statCard(
                  'إجمالي الأصول',
                  '\$${assets.toStringAsFixed(0)}',
                  Icons.account_balance_rounded,
                  AppTheme.primaryTeal,
                  isDark,
                ),
                _statCard(
                  'إجمالي الخصوم',
                  '\$${liabilities.toStringAsFixed(0)}',
                  Icons.credit_card_rounded,
                  AppTheme.accentGold,
                  isDark,
                ),
                _statCard(
                  'إجمالي الإيرادات',
                  '\$${revenues.toStringAsFixed(0)}',
                  Icons.trending_up_rounded,
                  AppTheme.successGreen,
                  isDark,
                ),
                _statCard(
                  'إجمالي المصروفات',
                  '\$${expenses.toStringAsFixed(0)}',
                  Icons.trending_down_rounded,
                  AppTheme.dangerRed,
                  isDark,
                ),
              ],
            ),
            const SizedBox(height: 14),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: surfaceColor,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: borderColor),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _tabPill('دليل الحسابات', Icons.account_tree_rounded, 0, isDark),
                    _tabPill('ميزان المراجعة', Icons.balance_rounded, 1, isDark),
                    _tabPill(
                      'دفتر القيود (${_allEntries.length})',
                      Icons.receipt_long_rounded,
                      2,
                      isDark,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),
            if (_activeTab == 0)
              _buildChartOfAccountsTab(
                isDark,
                isWide,
                assets,
                liabilities,
                revenues,
                expenses,
              )
            else if (_activeTab == 1)
              _buildTrialBalanceTab(isDark, isWide)
            else
              _buildJournalLedgerTab(isDark, isWide),
          ],
        );
      },
    );
  }

  Widget _buildChartOfAccountsTab(
    bool isDark,
    bool isWide,
    double assets,
    double liabilities,
    double revenues,
    double expenses,
  ) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final innerBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;
    final accentIcon = isDark ? AppTheme.lightGold : AppTheme.primaryTeal;

    final _DoubleMap totalsByType = {
      'أصول': assets,
      'خصوم': liabilities,
      'إيرادات': revenues,
      'مصروفات': expenses,
    };

    final filtered = _accounts.where((a) {
      final type = '${a['type'] ?? ''}';
      if (_filterType != 'الكل' && type != _filterType) return false;
      if (_searchQuery.isEmpty) return true;
      final q = _searchQuery.toLowerCase();
      return '${a['name'] ?? ''}'.toLowerCase().contains(q) ||
          '${a['code'] ?? ''}'.toLowerCase().contains(q);
    }).toList();

    filtered.sort((a, b) {
      if (_sortBy == 'balance_desc') {
        return _toDouble(b['balance']).compareTo(_toDouble(a['balance']));
      }
      if (_sortBy == 'balance_asc') {
        return _toDouble(a['balance']).compareTo(_toDouble(b['balance']));
      }
      return '${a['code'] ?? ''}'.compareTo('${b['code'] ?? ''}');
    });

    return Column(
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: AppTheme.cardDecoration(dark: isDark),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _searchCtrl,
                      decoration: InputDecoration(
                        hintText: 'ابحث برقم الحساب أو اسمه...',
                        prefixIcon: Icon(Icons.search_rounded, color: accentIcon),
                      ),
                      onChanged: (v) => setState(() => _searchQuery = v.trim()),
                    ),
                  ),
                  const SizedBox(width: 10),
                  PopupMenuButton<String>(
                    initialValue: _sortBy,
                    color: isDark ? AppTheme.darkSurface : Colors.white,
                    onSelected: (v) => setState(() => _sortBy = v),
                    itemBuilder: (_) => const [
                      PopupMenuItem<String>(
                        value: 'code',
                        child: Text('ترتيب: رقم الحساب'),
                      ),
                      PopupMenuItem<String>(
                        value: 'balance_desc',
                        child: Text('ترتيب: أعلى رصيد'),
                      ),
                      PopupMenuItem<String>(
                        value: 'balance_asc',
                        child: Text('ترتيب: أقل رصيد'),
                      ),
                    ],
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 12,
                      ),
                      decoration: BoxDecoration(
                        color: innerBg,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: borderColor),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.sort_rounded, size: 18, color: accentIcon),
                          const SizedBox(width: 4),
                          Text(
                            'فرز',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: titleColor,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: ['الكل', 'أصول', 'خصوم', 'إيرادات', 'مصروفات'].map((t) {
                    final active = _filterType == t;
                    final color = t == 'الكل' ? AppTheme.primaryTeal : _typeColor(t);
                    return Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: InkWell(
                        onTap: () => setState(() => _filterType = t),
                        borderRadius: BorderRadius.circular(10),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 7,
                          ),
                          decoration: BoxDecoration(
                            color: active ? color : innerBg,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: active ? color : borderColor),
                          ),
                          child: Text(
                            t,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: active ? Colors.white : mutedColor,
                            ),
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        if (filtered.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(28),
            decoration: AppTheme.cardDecoration(dark: isDark),
            child: Center(
              child: Text(
                'لا توجد حسابات مطابقة للبحث أو التصنيف',
                style: TextStyle(color: mutedColor, fontSize: 13),
              ),
            ),
          )
        else
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: isWide ? 3 : 1,
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              childAspectRatio: isWide ? 1.85 : 2.5,
            ),
            itemCount: filtered.length,
            itemBuilder: (context, index) {
              final a = filtered[index];
              final code = '${a['code'] ?? ''}';
              final name = '${a['name'] ?? ''}';
              final type = '${a['type'] ?? ''}';
              final bal = _toDouble(a['balance']);
              final color = _typeColor(type);
              final typeTotal = totalsByType[type] ?? 1.0;
              final ratio = typeTotal > 0 ? (bal.abs() / typeTotal).clamp(0.0, 1.0) : 0.0;

              return InkWell(
                onTap: () => _showStatementDialog(code, name, type, bal),
                borderRadius: BorderRadius.circular(16),
                child: Container(
                  padding: const EdgeInsets.all(16),
                  decoration: AppTheme.cardDecoration(dark: isDark),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: _tint(color, isDark ? 0.22 : 0.12),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Icon(_typeIcon(type), color: color, size: 20),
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
                                  'رقم: $code  •  $type',
                                  style: TextStyle(fontSize: 11, color: mutedColor),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            icon: Icon(
                              Icons.edit_outlined,
                              size: 18,
                              color: mutedColor,
                            ),
                            tooltip: 'تعديل الحساب',
                            onPressed: () => _showAddOrEditAccountDialog(existing: a),
                          ),
                        ],
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          LinearProgressIndicator(
                            value: ratio,
                            minHeight: 5,
                            backgroundColor: innerBg,
                            color: color,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          const SizedBox(height: 8),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                '\$${bal.toStringAsFixed(2)}',
                                style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w800,
                                  color: color,
                                ),
                              ),
                              Row(
                                children: [
                                  Text(
                                    'كشف الحساب',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                      color: accentIcon,
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  Icon(
                                    Icons.arrow_back_ios_new_rounded,
                                    size: 12,
                                    color: accentIcon,
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
      ],
    );
  }

  Widget _buildTrialBalanceTab(bool isDark, bool isWide) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final innerBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;

    final _DoubleMap debitMap = {};
    final _DoubleMap creditMap = {};
    double sumDebit = 0.0;
    double sumCredit = 0.0;

    for (final e in _allEntries) {
      final code = '${e['account_code'] ?? ''}';
      final d = _toDouble(e['debit']);
      final c = _toDouble(e['credit']);
      debitMap[code] = (debitMap[code] ?? 0.0) + d;
      creditMap[code] = (creditMap[code] ?? 0.0) + c;
      sumDebit += d;
      sumCredit += c;
    }

    final isBalanced = (sumDebit - sumCredit).abs() < 0.01;
    final _RowList tbRows = _accounts.map((a) {
      final code = '${a['code'] ?? ''}';
      final d = debitMap[code] ?? 0.0;
      final c = creditMap[code] ?? 0.0;
      final _Row row = {
        'code': code,
        'name': '${a['name'] ?? ''}',
        'type': '${a['type'] ?? ''}',
        'debit': d,
        'credit': c,
        'balance': _toDouble(a['balance']),
      };
      return row;
    }).toList();

    return Container(
      padding: EdgeInsets.all(isWide ? 18 : 12),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 10,
            runSpacing: 10,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    isBalanced
                        ? Icons.check_circle_rounded
                        : Icons.warning_amber_rounded,
                    color: isBalanced ? AppTheme.successGreen : AppTheme.dangerRed,
                    size: 20,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    isBalanced
                        ? 'ميزان المراجعة متوازن'
                        : 'يوجد فرق: \$${(sumDebit - sumCredit).abs().toStringAsFixed(2)}',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 13.5,
                      color: isBalanced ? AppTheme.successGreen : AppTheme.dangerRed,
                    ),
                  ),
                ],
              ),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryTeal,
                  foregroundColor: Colors.white,
                ),
                onPressed: () => _printTrialBalancePdf(tbRows, sumDebit, sumCredit),
                icon: const Icon(Icons.picture_as_pdf_rounded, size: 16),
                label: const Text('تصدير PDF'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _miniKpi(
                  'مجموع المدين',
                  '\$${sumDebit.toStringAsFixed(2)}',
                  AppTheme.successGreen,
                  isDark,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _miniKpi(
                  'مجموع الدائن',
                  '\$${sumCredit.toStringAsFixed(2)}',
                  AppTheme.dangerRed,
                  isDark,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ...tbRows.map((r) {
            final d = _toDouble(r['debit']);
            final c = _toDouble(r['credit']);
            final bal = _toDouble(r['balance']);
            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: innerBg,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: borderColor),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${r['name'] ?? ''}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                            color: titleColor,
                          ),
                        ),
                        Text(
                          '${r['code'] ?? ''} • مدين: \$${d.toStringAsFixed(2)} • دائن: \$${c.toStringAsFixed(2)}',
                          style: TextStyle(fontSize: 10.5, color: mutedColor),
                        ),
                      ],
                    ),
                  ),
                  Text(
                    '\$${bal.toStringAsFixed(2)}',
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 13.5,
                      color: _typeColor('${r['type'] ?? ''}'),
                    ),
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildJournalLedgerTab(bool isDark, bool isWide) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final innerBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;
    final accentIcon = isDark ? AppTheme.lightGold : AppTheme.primaryTeal;

    final filtered = _allEntries.where((e) {
      if (_journalSearch.isEmpty) return true;
      final q = _journalSearch.toLowerCase();
      return '${e['note'] ?? ''}'.toLowerCase().contains(q) ||
          '${e['entry_no'] ?? ''}'.toLowerCase().contains(q) ||
          '${e['ref_no'] ?? ''}'.toLowerCase().contains(q) ||
          '${e['account_code'] ?? ''}'.toLowerCase().contains(q);
    }).toList();

    return Container(
      padding: EdgeInsets.all(isWide ? 18 : 12),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        children: [
          TextField(
            controller: _journalSearchCtrl,
            decoration: InputDecoration(
              hintText: 'ابحث برقم القيد، المرجع، الحساب، أو البيان...',
              prefixIcon: Icon(Icons.search_rounded, color: accentIcon),
            ),
            onChanged: (v) => setState(() => _journalSearch = v.trim()),
          ),
          const SizedBox(height: 12),
          if (filtered.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 28),
              child: Center(
                child: Text(
                  'لا توجد قيود مسجلة في دفتر اليومية',
                  style: TextStyle(color: mutedColor),
                ),
              ),
            )
          else
            ...filtered.map((e) {
              final d = _toDouble(e['debit']);
              final c = _toDouble(e['credit']);
              final isDebit = d > 0;
              final color = isDebit ? AppTheme.successGreen : AppTheme.dangerRed;

              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: innerBg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: borderColor),
                ),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 16,
                      backgroundColor: _tint(color, isDark ? 0.22 : 0.14),
                      child: Icon(
                        isDebit
                            ? Icons.arrow_downward_rounded
                            : Icons.arrow_upward_rounded,
                        color: color,
                        size: 17,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${e['note'] ?? ''}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 13,
                              color: titleColor,
                            ),
                          ),
                          Text(
                            'قيد: ${e['entry_no'] ?? '-'} • حساب: ${e['account_code'] ?? '-'} • ${e['date'] ?? '-'}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 10.5, color: mutedColor),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      isDebit
                          ? '+\$${d.toStringAsFixed(2)}'
                          : '-\$${c.toStringAsFixed(2)}',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 13,
                        color: color,
                      ),
                    ),
                  ],
                ),
              );
            }),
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
        decoration: BoxDecoration(
          gradient: active ? AppTheme.tealGradient : null,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 15,
              color: active ? AppTheme.lightGold : inactiveColor,
            ),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: active ? Colors.white : inactiveColor,
              ),
            ),
          ],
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
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: _tint(color, isDark ? 0.22 : 0.12),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: color, size: 22),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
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
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      color: color,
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

  Widget _miniKpi(String label, String value, Color color, bool isDark) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: _tint(color, isDark ? 0.18 : 0.1),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _tint(color, isDark ? 0.35 : 0.25)),
      ),
      child: Column(
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 10.5,
              color: color,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            value,
            style: TextStyle(
              fontSize: 13.5,
              color: color,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }
}

class _ManualJournalDialog extends StatefulWidget {
  final _RowList accounts;

  const _ManualJournalDialog({required this.accounts});

  @override
  State<_ManualJournalDialog> createState() => _ManualJournalDialogState();
}

class _ManualJournalDialogState extends State<_ManualJournalDialog> {
  late String _debitCode;
  late String _creditCode;
  late final TextEditingController _amountCtrl;
  late final TextEditingController _noteCtrl;
  late final TextEditingController _refCtrl;
  bool _saving = false;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _debitCode = '${widget.accounts[0]['code']}';
    _creditCode = '${widget.accounts[1]['code']}';
    _amountCtrl = TextEditingController();
    _noteCtrl = TextEditingController();
    final suffix = DateTime.now().millisecondsSinceEpoch.toString().substring(8);
    _refCtrl = TextEditingController(text: 'MAN-$suffix');
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    _noteCtrl.dispose();
    _refCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final amt = double.tryParse(_amountCtrl.text.trim()) ?? 0.0;
    if (amt <= 0 || _debitCode == _creditCode) {
      setState(() => _errorText = 'أدخل مبلغاً صحيحاً واختر حسابين مختلفين');
      return;
    }

    setState(() {
      _saving = true;
      _errorText = null;
    });

    try {
      final db = await DbHelper.instance.database;
      final now = DateTime.now();
      final dateStr = '${now.day}/${now.month}/${now.year}';
      final entryNo = 'JE-${now.millisecondsSinceEpoch.toString().substring(6)}';
      final note = _noteCtrl.text.trim().isEmpty
          ? 'قيد يومي يدوي'
          : _noteCtrl.text.trim();
      final ref = _refCtrl.text.trim();

      await db.transaction((txn) async {
        await txn.insert('journal_entries', {
          'entry_no': entryNo,
          'date': dateStr,
          'ref_no': ref,
          'account_code': _debitCode,
          'debit': amt,
          'credit': 0.0,
          'note': note,
        });
        await txn.insert('journal_entries', {
          'entry_no': entryNo,
          'date': dateStr,
          'ref_no': ref,
          'account_code': _creditCode,
          'debit': 0.0,
          'credit': amt,
          'note': note,
        });
        await txn.rawUpdate(
          'UPDATE accounts SET balance = balance + ? WHERE code = ?',
          [amt, _debitCode],
        );
        await txn.rawUpdate(
          'UPDATE accounts SET balance = balance - ? WHERE code = ?',
          [amt, _creditCode],
        );
      });

      if (!mounted) return;
      Navigator.pop(context, entryNo);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _errorText = 'تعذر ترحيل القيد: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDark;
    final surfaceColor = isDark ? AppTheme.darkSurface : Colors.white;
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;

    final items = widget.accounts.map((a) {
      final code = '${a['code'] ?? ''}';
      return DropdownMenuItem<String>(
        value: code,
        child: Text(
          '$code - ${a['name'] ?? ''}',
          overflow: TextOverflow.ellipsis,
        ),
      );
    }).toList();

    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        backgroundColor: surfaceColor,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Row(
          children: [
            const Icon(Icons.compare_arrows_rounded, color: AppTheme.accentGold),
            const SizedBox(width: 8),
            Text(
              'إنشاء قيد يومي مزدوج',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: titleColor,
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_errorText != null) ...[
                  Text(
                    _errorText!,
                    style: const TextStyle(
                      color: AppTheme.dangerRed,
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                InputDecorator(
                  decoration: const InputDecoration(
                    labelText: 'الحساب المدين (من حـ/)',
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      value: _debitCode,
                      isExpanded: true,
                      isDense: true,
                      dropdownColor: surfaceColor,
                      items: items,
                      onChanged: (v) {
                        if (v != null) setState(() => _debitCode = v);
                      },
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                InputDecorator(
                  decoration: const InputDecoration(
                    labelText: 'الحساب الدائن (إلى حـ/)',
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      value: _creditCode,
                      isExpanded: true,
                      isDense: true,
                      dropdownColor: surfaceColor,
                      items: items,
                      onChanged: (v) {
                        if (v != null) setState(() => _creditCode = v);
                      },
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _amountCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(labelText: 'المبلغ (\$)'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: _refCtrl,
                        decoration: const InputDecoration(labelText: 'رقم المرجع'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _noteCtrl,
                  maxLines: 2,
                  decoration: const InputDecoration(labelText: 'البيان / شرح القيد'),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.pop(context),
            child: const Text('إلغاء'),
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.accentGold,
              foregroundColor: AppTheme.darkTeal,
            ),
            onPressed: _saving ? null : _submit,
            icon: const Icon(Icons.check_circle_rounded, size: 16),
            label: Text(_saving ? 'جارٍ الترحيل...' : 'ترحيل القيد'),
          ),
        ],
      ),
    );
  }
}

class _AccountFormDialog extends StatefulWidget {
  final _Row? existing;

  const _AccountFormDialog({required this.existing});

  @override
  State<_AccountFormDialog> createState() => _AccountFormDialogState();
}

class _AccountFormDialogState extends State<_AccountFormDialog> {
  static const List<String> _types = ['أصول', 'خصوم', 'إيرادات', 'مصروفات'];

  late final TextEditingController _codeCtrl;
  late final TextEditingController _nameCtrl;
  late final TextEditingController _balanceCtrl;
  late String _selectedType;
  bool _saving = false;
  String? _errorText;

  bool get _isEdit => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _codeCtrl = TextEditingController(text: _isEdit ? '${e?['code'] ?? ''}' : '');
    _nameCtrl = TextEditingController(text: _isEdit ? '${e?['name'] ?? ''}' : '');
    _balanceCtrl = TextEditingController(
      text: _isEdit ? '${e?['balance'] ?? 0}' : '0',
    );
    final rawType = _isEdit ? '${e?['type'] ?? 'أصول'}' : 'أصول';
    _selectedType = _types.contains(rawType) ? rawType : _types.first;
  }

  @override
  void dispose() {
    _codeCtrl.dispose();
    _nameCtrl.dispose();
    _balanceCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final code = _codeCtrl.text.trim();
    final name = _nameCtrl.text.trim();
    if (code.isEmpty || name.isEmpty) {
      setState(() => _errorText = 'أدخل رقم الحساب واسم الحساب');
      return;
    }

    setState(() {
      _saving = true;
      _errorText = null;
    });

    try {
      await DbHelper.instance.insertAccount({
        'code': code,
        'name': name,
        'type': _selectedType,
        'balance': double.tryParse(_balanceCtrl.text.trim()) ?? 0.0,
      });
      if (!mounted) return;
      Navigator.pop(context, true);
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
    final isDark = AppTheme.isDark;
    final surfaceColor = isDark ? AppTheme.darkSurface : Colors.white;
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final accentIcon = isDark ? AppTheme.lightGold : AppTheme.primaryTeal;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        backgroundColor: surfaceColor,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Row(
          children: [
            Icon(
              _isEdit ? Icons.edit_rounded : Icons.account_balance_wallet_rounded,
              color: accentIcon,
            ),
            const SizedBox(width: 8),
            Text(
              _isEdit ? 'تعديل بيانات الحساب' : 'إضافة حساب جديد',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.bold,
                color: titleColor,
              ),
            ),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_errorText != null) ...[
                Text(
                  _errorText!,
                  style: const TextStyle(
                    color: AppTheme.dangerRed,
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
              ],
              TextField(
                controller: _codeCtrl,
                enabled: !_isEdit,
                decoration: const InputDecoration(
                  labelText: 'رقم الحساب (مثال: 1205)',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _nameCtrl,
                decoration: const InputDecoration(labelText: 'اسم الحساب'),
              ),
              const SizedBox(height: 10),
              InputDecorator(
                decoration: const InputDecoration(labelText: 'نوع الحساب'),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    value: _selectedType,
                    isExpanded: true,
                    isDense: true,
                    dropdownColor: surfaceColor,
                    items: _types.map((t) {
                      return DropdownMenuItem<String>(value: t, child: Text(t));
                    }).toList(),
                    onChanged: (v) {
                      if (v != null) setState(() => _selectedType = v);
                    },
                  ),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _balanceCtrl,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                  signed: true,
                ),
                decoration: const InputDecoration(labelText: 'الرصيد الحالي (\$)'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.pop(context, false),
            child: const Text('إلغاء'),
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryTeal,
              foregroundColor: Colors.white,
            ),
            onPressed: _saving ? null : _save,
            icon: const Icon(Icons.save_rounded, size: 16),
            label: Text(_saving ? 'جارٍ الحفظ...' : 'حفظ'),
          ),
        ],
      ),
    );
  }
}
