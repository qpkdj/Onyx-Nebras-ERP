import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import '../theme/app_theme.dart';
import '../database/db_helper.dart';

class AccountsScreen extends StatefulWidget {
  const AccountsScreen({super.key});

  @override
  State<AccountsScreen> createState() => _AccountsScreenState();
}

class _AccountsScreenState extends State<AccountsScreen> {
  // 0: دليل الحسابات, 1: ميزان المراجعة, 2: دفتر القيود اليومية
  int _activeTab = 0;

  List _accounts = [];
  List> _allEntries = [];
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
    final data = await DbHelper.instance.getAccounts();
    final db = await DbHelper.instance.database;

    List> entries = [];
    try {
      entries = await db.query('journal_entries', orderBy: 'id DESC');
    } catch (_) {
      entries = [];
    }

    if (!mounted) return;
    setState(() {
      _accounts = data;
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
    required List rows,
  }) async {
    final doc = pw.Document();
    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(24),
        build: (pw.Context context) => [
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text('ONYX NEBRAS ULTRA ERP', style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold)),
                  pw.Text('Account Statement', style: const pw.TextStyle(fontSize: 11)),
                ],
              ),
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  pw.Text('Account: $code', style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
                  pw.Text('Type: $type', style: const pw.TextStyle(fontSize: 10)),
                ],
              ),
            ],
          ),
          pw.Divider(),
          pw.SizedBox(height: 6),
          pw.Text('Name: $name', style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
          pw.SizedBox(height: 8),
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text('Total Debit: \$${totalDebit.toStringAsFixed(2)}', style: const pw.TextStyle(fontSize: 10)),
              pw.Text('Total Credit: \$${totalCredit.toStringAsFixed(2)}', style: const pw.TextStyle(fontSize: 10)),
              pw.Text('Current Balance: \$${balance.toStringAsFixed(2)}', style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
            ],
          ),
          pw.SizedBox(height: 12),
          pw.TableHelper.fromTextArray(
            headers: ['Date', 'Ref', 'Debit', 'Credit', 'Note'],
            data: rows.map((r) {
              final d = (r['debit'] as num?)?.toDouble() ?? 0.0;
              final c = (r['credit'] as num?)?.toDouble() ?? 0.0;
              return [
                '${r['date']}',
                '${r['ref_no']}',
                d > 0 ? '\$${d.toStringAsFixed(2)}' : '-',
                c > 0 ? '\$${c.toStringAsFixed(2)}' : '-',
                '${r['note']}',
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
  }

  // ─────────────────────────────────────────────
  // طباعة ميزان المراجعة PDF
  // ─────────────────────────────────────────────
  Future<void> _printTrialBalancePdf(List> rows, double sumDebit, double sumCredit) async {
    final doc = pw.Document();
    final now = DateTime.now();
    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(24),
        build: (pw.Context context) => [
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text('ONYX NEBRAS ULTRA ERP', style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold)),
                  pw.Text('Trial Balance Report', style: const pw.TextStyle(fontSize: 11)),
                ],
              ),
              pw.Text('Date: ${now.day}/${now.month}/${now.year}', style: const pw.TextStyle(fontSize: 10)),
            ],
          ),
          pw.Divider(),
          pw.SizedBox(height: 10),
          pw.TableHelper.fromTextArray(
            headers: ['Code', 'Account', 'Type', 'Debit', 'Credit', 'Balance'],
            data: rows.map((r) {
              return [
                '${r['code']}',
                '${r['name']}',
                '${r['type']}',
                '\$${(r['debit'] as double).toStringAsFixed(2)}',
                '\$${(r['credit'] as double).toStringAsFixed(2)}',
                '\$${(r['balance'] as double).toStringAsFixed(2)}',
              ];
            }).toList(),
          ),
          pw.SizedBox(height: 14),
          pw.Divider(),
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text('Total Debit: \$${sumDebit.toStringAsFixed(2)}', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 11)),
              pw.Text('Total Credit: \$${sumCredit.toStringAsFixed(2)}', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 11)),
              pw.Text(
                (sumDebit - sumCredit).abs() < 0.01 ? 'Status: BALANCED' : 'Diff: \$${(sumDebit - sumCredit).abs().toStringAsFixed(2)}',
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
  }

  // ─────────────────────────────────────────────
  // نافذة كشف الحساب التفصيلي
  // ─────────────────────────────────────────────
  void _showStatementDialog(String code, String name, String type, double balance) async {
    final allRows = await DbHelper.instance.getAccountStatement(code);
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

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final rows = allRows.where((r) {
            final d = (r['debit'] as num?)?.toDouble() ?? 0.0;
            final c = (r['credit'] as num?)?.toDouble() ?? 0.0;
            if (stFilter == 'مدين' && d <= 0) return false;
            if (stFilter == 'دائن' && c <= 0) return false;
            if (stSearch.isNotEmpty) {
              final q = stSearch.toLowerCase();
              if (!'${r['note']}'.toLowerCase().contains(q) && !'${r['ref_no']}'.toLowerCase().contains(q)) {
                return false;
              }
            }
            return true;
          }).toList();

          double totalDebit = 0;
          double totalCredit = 0;
          for (final r in allRows) {
            totalDebit += (r['debit'] as num?)?.toDouble() ?? 0.0;
            totalCredit += (r['credit'] as num?)?.toDouble() ?? 0.0;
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
                    decoration: BoxDecoration(color: color.withOpacity(isDark ? 0.22 : 0.14), borderRadius: BorderRadius.circular(12)),
                    child: Icon(_typeIcon(type), color: color, size: 22),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('كشف حساب: $name', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: titleColor)),
                        Text('رقم: $code  •  $type  •  ${allRows.length} حركة', style: TextStyle(fontSize: 11, color: mutedColor)),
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
                          Expanded(child: _miniKpi('إجمالي المدين', '\$${totalDebit.toStringAsFixed(2)}', AppTheme.successGreen, isDark)),
                          const SizedBox(width: 8),
                          Expanded(child: _miniKpi('إجمالي الدائن', '\$${totalCredit.toStringAsFixed(2)}', AppTheme.dangerRed, isDark)),
                          const SizedBox(width: 8),
                          Expanded(child: _miniKpi('الرصيد الحالي', '\$${balance.toStringAsFixed(2)}', accentIcon, isDark)),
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
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                decoration: BoxDecoration(
                                  color: active ? AppTheme.primaryTeal : innerBg,
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: active ? AppTheme.primaryTeal : borderColor),
                                ),
                                child: Text(f, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: active ? Colors.white : mutedColor)),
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
                          decoration: BoxDecoration(color: innerBg, borderRadius: BorderRadius.circular(12)),
                          child: Center(
                            child: Text('لا توجد حركات مطابقة في دفتر اليومية لهذا الحساب.', style: TextStyle(color: mutedColor, fontSize: 12.5)),
                          ),
                        )
                      else
                        ...rows.map((r) {
                          final d = (r['debit'] as num?)?.toDouble() ?? 0.0;
                          final c = (r['credit'] as num?)?.toDouble() ?? 0.0;
                          final isDebit = d > 0;
                          running += (d - c);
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
                                  backgroundColor: (isDebit ? AppTheme.successGreen : AppTheme.dangerRed).withOpacity(isDark ? 0.22 : 0.14),
                                  child: Icon(
                                    isDebit ? Icons.arrow_downward_rounded : Icons.arrow_upward_rounded,
                                    size: 16,
                                    color: isDebit ? AppTheme.successGreen : AppTheme.dangerRed,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text('${r['note']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5, color: titleColor)),
                                      Text('المرجع: ${r['ref_no']}  •  التاريخ: ${r['date']}', style: TextStyle(fontSize: 10.5, color: mutedColor)),
                                    ],
                                  ),
                                ),
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    Text(
                                      isDebit ? '+\$${d.toStringAsFixed(2)}' : '-\$${c.toStringAsFixed(2)}',
                                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: isDebit ? AppTheme.successGreen : AppTheme.dangerRed),
                                    ),
                                    Text('التراكمي: \$${running.toStringAsFixed(2)}', style: TextStyle(fontSize: 10, color: mutedColor)),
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
                TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق')),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.white),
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
  void _showManualJournalDialog() {
    if (_accounts.length < 2) return;
    final isDark = AppTheme.isDark;
    final surfaceColor = isDark ? AppTheme.darkSurface : Colors.white;
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;

    String debitCode = '${_accounts[0]['code']}';
    String creditCode = '${_accounts[1]['code']}';
    final amountCtrl = TextEditingController();
    final noteCtrl = TextEditingController();
    final refCtrl = TextEditingController(text: 'MAN-${DateTime.now().millisecondsSinceEpoch.toString().substring(8)}');

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            backgroundColor: surfaceColor,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
            title: Row(
              children: [
                const Icon(Icons.compare_arrows_rounded, color: AppTheme.accentGold),
                const SizedBox(width: 8),
                Text('إنشاء قيد يومي مزدوج', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: titleColor)),
              ],
            ),
            content: SizedBox(
              width: 440,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DropdownButtonFormField<String>(
                      value: debitCode,
                      isExpanded: true,
                      dropdownColor: surfaceColor,
                      decoration: const InputDecoration(labelText: 'الحساب المدين (من حـ/)'),
                      items: _accounts.map((a) {
                        return DropdownMenuItem<String>(value: '${a['code']}', child: Text('${a['code']} - ${a['name']}', overflow: TextOverflow.ellipsis));
                      }).toList(),
                      onChanged: (v) => setDialogState(() => debitCode = v ?? debitCode),
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      value: creditCode,
                      isExpanded: true,
                      dropdownColor: surfaceColor,
                      decoration: const InputDecoration(labelText: 'الحساب الدائن (إلى حـ/)'),
                      items: _accounts.map((a) {
                        return DropdownMenuItem<String>(value: '${a['code']}', child: Text('${a['code']} - ${a['name']}', overflow: TextOverflow.ellipsis));
                      }).toList(),
                      onChanged: (v) => setDialogState(() => creditCode = v ?? creditCode),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: amountCtrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: const InputDecoration(labelText: 'المبلغ (\$)'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: refCtrl,
                            decoration: const InputDecoration(labelText: 'رقم المرجع'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: noteCtrl,
                      maxLines: 2,
                      decoration: const InputDecoration(labelText: 'البيان / شرح القيد'),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(backgroundColor: AppTheme.accentGold, foregroundColor: AppTheme.sidebarBg),
                onPressed: () async {
                  final amt = double.tryParse(amountCtrl.text.trim()) ?? 0.0;
                  if (amt <= 0 || debitCode == creditCode) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('أدخل مبلغاً صحيحاً واختر حسابين مختلفين')),
                    );
                    return;
                  }
                  final db = await DbHelper.instance.database;
                  final now = DateTime.now();
                  final dateStr = '${now.day}/${now.month}/${now.year}';
                  final entryNo = 'JE-${now.millisecondsSinceEpoch.toString().substring(6)}';
                  final note = noteCtrl.text.trim().isEmpty ? 'قيد يومي يدوي' : noteCtrl.text.trim();
                  final ref = refCtrl.text.trim();

                  await db.transaction((txn) async {
                    await txn.insert('journal_entries', {
                      'entry_no': entryNo,
                      'date': dateStr,
                      'ref_no': ref,
                      'account_code': debitCode,
                      'debit': amt,
                      'credit': 0.0,
                      'note': note,
                    });
                    await txn.insert('journal_entries', {
                      'entry_no': entryNo,
                      'date': dateStr,
                      'ref_no': ref,
                      'account_code': creditCode,
                      'debit': 0.0,
                      'credit': amt,
                      'note': note,
                    });
                    await txn.rawUpdate('UPDATE accounts SET balance = balance + ? WHERE code = ?', [amt, debitCode]);
                    await txn.rawUpdate('UPDATE accounts SET balance = balance - ? WHERE code = ?', [amt, creditCode]);
                  });

                  if (ctx.mounted) Navigator.pop(ctx);
                  await _loadData();
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(backgroundColor: AppTheme.successGreen, content: Text('تم ترحيل القيد المزدوج $entryNo بنجاح')),
                    );
                  }
                },
                icon: const Icon(Icons.check_circle_rounded, size: 16),
                label: const Text('ترحيل القيد'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ─────────────────────────────────────────────
  // نافذة إضافة / تعديل حساب
  // ─────────────────────────────────────────────
  void _showAddOrEditAccountDialog({Map? existing}) {
    final isDark = AppTheme.isDark;
    final surfaceColor = isDark ? AppTheme.darkSurface : Colors.white;
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final accentIcon = isDark ? AppTheme.lightGold : AppTheme.primaryTeal;

    final isEdit = existing != null;
    final codeCtrl = TextEditingController(text: isEdit ? '${existing['code']}' : '');
    final nameCtrl = TextEditingController(text: isEdit ? '${existing['name']}' : '');
    final balanceCtrl = TextEditingController(text: isEdit ? '${existing['balance']}' : '0');
    String selectedType = isEdit ? '${existing['type']}' : 'أصول';

    showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: surfaceColor,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          title: Row(
            children: [
              Icon(isEdit ? Icons.edit_rounded : Icons.account_balance_wallet_rounded, color: accentIcon),
              const SizedBox(width: 8),
              Text(isEdit ? 'تعديل بيانات الحساب' : 'إضافة حساب جديد', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: titleColor)),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: codeCtrl, enabled: !isEdit, decoration: const InputDecoration(labelText: 'رقم الحساب (مثال: 1205)')),
              const SizedBox(height: 10),
              TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'اسم الحساب')),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                value: selectedType,
                dropdownColor: surfaceColor,
                decoration: const InputDecoration(labelText: 'نوع الحساب'),
                items: const [
                  DropdownMenuItem(value: 'أصول', child: Text('أصول')),
                  DropdownMenuItem(value: 'خصوم', child: Text('خصوم')),
                  DropdownMenuItem(value: 'إيرادات', child: Text('إيرادات')),
                  DropdownMenuItem(value: 'مصروفات', child: Text('مصروفات')),
                ],
                onChanged: (v) => selectedType = v ?? 'أصول',
              ),
              const SizedBox(height: 10),
              TextField(controller: balanceCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'الرصيد الحالي (\$)')),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.white),
              onPressed: () async {
                if (codeCtrl.text.trim().isEmpty || nameCtrl.text.trim().isEmpty) return;
                await DbHelper.instance.insertAccount({
                  'code': codeCtrl.text.trim(),
                  'name': nameCtrl.text.trim(),
                  'type': selectedType,
                  'balance': double.tryParse(balanceCtrl.text.trim()) ?? 0.0,
                });
                if (ctx.mounted) Navigator.pop(ctx);
                _loadData();
              },
              icon: const Icon(Icons.save_rounded, size: 16),
              label: const Text('حفظ'),
            ),
          ],
        ),
      ),
    );
  }

  // ─────────────────────────────────────────────
  // البناء الرئيسي
  // ─────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDark;
    final isWide = MediaQuery.of(context).size.width >= 950;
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
      final b = (a['balance'] as num?)?.toDouble() ?? 0.0;
      switch (a['type']) {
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
                Text('الحسابات العامة', style: TextStyle(fontSize: isWide ? 20 : 17.5, fontWeight: FontWeight.w800, color: titleColor)),
                Text(
                  'صافي المركز المالي (الأصول - الخصوم): \$${netPosition.toStringAsFixed(2)}',
                  style: TextStyle(fontSize: 12, color: accentIcon, fontWeight: FontWeight.bold),
                ),
              ],
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(backgroundColor: AppTheme.accentGold, foregroundColor: AppTheme.sidebarBg, padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10)),
                  onPressed: _showManualJournalDialog,
                  icon: const Icon(Icons.compare_arrows_rounded, size: 18),
                  label: const Text('قيد يدوي', style: TextStyle(fontWeight: FontWeight.bold)),
                ),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10)),
                  onPressed: () => _showAddOrEditAccountDialog(),
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('حساب جديد', style: TextStyle(fontWeight: FontWeight.bold)),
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
            _statCard('إجمالي الأصول', '\$${assets.toStringAsFixed(0)}', Icons.account_balance_rounded, AppTheme.primaryTeal, isDark),
            _statCard('إجمالي الخصوم', '\$${liabilities.toStringAsFixed(0)}', Icons.credit_card_rounded, AppTheme.accentGold, isDark),
            _statCard('إجمالي الإيرادات', '\$${revenues.toStringAsFixed(0)}', Icons.trending_up_rounded, AppTheme.successGreen, isDark),
            _statCard('إجمالي المصروفات', '\$${expenses.toStringAsFixed(0)}', Icons.trending_down_rounded, AppTheme.dangerRed, isDark),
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
                _tabPill('دفتر القيود (${_allEntries.length})', Icons.receipt_long_rounded, 2, isDark),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        if (_activeTab == 0)
          _buildChartOfAccountsTab(isDark, isWide, assets, liabilities, revenues, expenses)
        else if (_activeTab == 1)
          _buildTrialBalanceTab(isDark, isWide)
        else
          _buildJournalLedgerTab(isDark, isWide),
      ],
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

    final Map totalsByType = {
      'أصول': assets,
      'خصوم': liabilities,
      'إيرادات': revenues,
      'مصروفات': expenses,
    };

    final filtered = _accounts.where((a) {
      if (_filterType != 'الكل' && a['type'] != _filterType) return false;
      if (_searchQuery.isEmpty) return true;
      final q = _searchQuery.toLowerCase();
      return '${a['name']}'.toLowerCase().contains(q) || '${a['code']}'.toLowerCase().contains(q);
    }).toList();

    filtered.sort((a, b) {
      if (_sortBy == 'balance_desc') {
        return ((b['balance'] as num?)?.toDouble() ?? 0).compareTo((a['balance'] as num?)?.toDouble() ?? 0);
      }
      if (_sortBy == 'balance_asc') {
        return ((a['balance'] as num?)?.toDouble() ?? 0).compareTo((b['balance'] as num?)?.toDouble() ?? 0);
      }
      return '${a['code']}'.compareTo('${b['code']}');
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
                      PopupMenuItem(value: 'code', child: Text('ترتيب: رقم الحساب')),
                      PopupMenuItem(value: 'balance_desc', child: Text('ترتيب: أعلى رصيد')),
                      PopupMenuItem(value: 'balance_asc', child: Text('ترتيب: أقل رصيد')),
                    ],
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                      decoration: BoxDecoration(color: innerBg, borderRadius: BorderRadius.circular(12), border: Border.all(color: borderColor)),
                      child: Row(
                        children: [
                          Icon(Icons.sort_rounded, size: 18, color: accentIcon),
                          const SizedBox(width: 4),
                          Text('فرز', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: titleColor)),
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
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                          decoration: BoxDecoration(
                            color: active ? color : innerBg,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: active ? color : borderColor),
                          ),
                          child: Text(t, style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: active ? Colors.white : mutedColor)),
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
            final a = filtered[index] as Map;
            final code = '${a['code']}';
            final name = '${a['name']}';
            final type = '${a['type']}';
            final bal = (a['balance'] as num?)?.toDouble() ?? 0.0;
            final color = _typeColor(type);
            final typeTotal = (totalsByType[type] as num?)?.toDouble() ?? 1.0;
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
                          decoration: BoxDecoration(color: color.withOpacity(isDark ? 0.22 : 0.12), borderRadius: BorderRadius.circular(10)),
                          child: Icon(_typeIcon(type), color: color, size: 20),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: titleColor)),
                              Text('رقم: $code  •  $type', style: TextStyle(fontSize: 11, color: mutedColor)),
                            ],
                          ),
                        ),
                        IconButton(
                          icon: Icon(Icons.edit_outlined, size: 18, color: mutedColor),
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
                            Text('\$${bal.toStringAsFixed(2)}', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: color)),
                            Row(
                              children: [
                                Text('كشف الحساب', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: accentIcon)),
                                const SizedBox(width: 4),
                                Icon(Icons.arrow_back_ios_new_rounded, size: 12, color: accentIcon),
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

    final Map<String, double> debitMap = {};
    final Map<String, double> creditMap = {};
    double sumDebit = 0.0;
    double sumCredit = 0.0;

    for (final e in _allEntries) {
      final code = '${e['account_code']}';
      final d = (e['debit'] as num?)?.toDouble() ?? 0.0;
      final c = (e['credit'] as num?)?.toDouble() ?? 0.0;
      debitMap[code] = (debitMap[code] ?? 0.0) + d;
      creditMap[code] = (creditMap[code] ?? 0.0) + c;
      sumDebit += d;
      sumCredit += c;
    }

    final isBalanced = (sumDebit - sumCredit).abs() < 0.01;
    final List> tbRows = _accounts.map((a) {
      final code = '${a['code']}';
      final d = debitMap[code] ?? 0.0;
      final c = creditMap[code] ?? 0.0;
      return {
        'code': code,
        'name': '${a['name']}',
        'type': '${a['type']}',
        'debit': d,
        'credit': c,
        'balance': (a['balance'] as num?)?.toDouble() ?? 0.0,
      };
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
                    isBalanced ? Icons.check_circle_rounded : Icons.warning_amber_rounded,
                    color: isBalanced ? AppTheme.successGreen : AppTheme.dangerRed,
                    size: 20,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    isBalanced ? 'ميزان المراجعة متوازن' : 'يوجد فرق: \$${(sumDebit - sumCredit).abs().toStringAsFixed(2)}',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 13.5,
                      color: isBalanced ? AppTheme.successGreen : AppTheme.dangerRed,
                    ),
                  ),
                ],
              ),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.white),
                onPressed: () => _printTrialBalancePdf(tbRows, sumDebit, sumCredit),
                icon: const Icon(Icons.picture_as_pdf_rounded, size: 16),
                label: const Text('تصدير PDF'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(child: _miniKpi('مجموع المدين', '\$${sumDebit.toStringAsFixed(2)}', AppTheme.successGreen, isDark)),
              const SizedBox(width: 8),
              Expanded(child: _miniKpi('مجموع الدائن', '\$${sumCredit.toStringAsFixed(2)}', AppTheme.dangerRed, isDark)),
            ],
          ),
          const SizedBox(height: 12),
          ...tbRows.map((r) {
            final d = r['debit'] as double;
            final c = r['credit'] as double;
            final bal = r['balance'] as double;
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
                        Text('${r['name']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: titleColor)),
                        Text('${r['code']} • مدين: \$${d.toStringAsFixed(2)} • دائن: \$${c.toStringAsFixed(2)}', style: TextStyle(fontSize: 10.5, color: mutedColor)),
                      ],
                    ),
                  ),
                  Text(
                    '\$${bal.toStringAsFixed(2)}',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5, color: _typeColor('${r['type']}')),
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
      return '${e['note']}'.toLowerCase().contains(q) ||
          '${e['entry_no']}'.toLowerCase().contains(q) ||
          '${e['ref_no']}'.toLowerCase().contains(q) ||
          '${e['account_code']}'.toLowerCase().contains(q);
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
              child: Center(child: Text('لا توجد قيود مسجلة في دفتر اليومية', style: TextStyle(color: mutedColor))),
            )
          else
            ...filtered.map((e) {
              final d = (e['debit'] as num?)?.toDouble() ?? 0.0;
              final c = (e['credit'] as num?)?.toDouble() ?? 0.0;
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
                      backgroundColor: color.withOpacity(isDark ? 0.22 : 0.14),
                      child: Icon(isDebit ? Icons.arrow_downward_rounded : Icons.arrow_upward_rounded, color: color, size: 17),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('${e['note']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: titleColor)),
                          Text('قيد: ${e['entry_no']} • حساب: ${e['account_code']} • ${e['date']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.5, color: mutedColor)),
                        ],
                      ),
                    ),
                    Text(
                      isDebit ? '+\$${d.toStringAsFixed(2)}' : '-\$${c.toStringAsFixed(2)}',
                      style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: color),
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
            Icon(icon, size: 15, color: active ? AppTheme.lightGold : inactiveColor),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: active ? Colors.white : inactiveColor),
            ),
          ],
        ),
      ),
    );
  }

  Widget _statCard(String title, String value, IconData icon, Color color, bool isDark) {
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: color.withOpacity(isDark ? 0.22 : 0.12), borderRadius: BorderRadius.circular(12)),
            child: Icon(icon, color: color, size: 22),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: mutedColor, fontWeight: FontWeight.bold)),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text(value, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: color)),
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
        color: color.withOpacity(isDark ? 0.18 : 0.1),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withOpacity(isDark ? 0.35 : 0.25)),
      ),
      child: Column(
        children: [
          Text(label, style: TextStyle(fontSize: 10.5, color: color, fontWeight: FontWeight.bold)),
          const SizedBox(height: 3),
          Text(value, style: TextStyle(fontSize: 13.5, color: color, fontWeight: FontWeight.w800)),
        ],
      ),
    );
  }
}
