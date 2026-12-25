import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import '../theme/app_theme.dart';
import '../database/db_helper.dart';
import '../services/thermal_printer_service.dart';

typedef _JsonMap = Map<String, dynamic>;
typedef _JsonList = List<_JsonMap>;
typedef _LinesCache = Map<String, _JsonList>;
typedef _StringMap = Map<String, _JsonMap>;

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

_JsonList _toJsonList(dynamic raw) {
  final _JsonList result = [];
  if (raw is Iterable) {
    for (final item in raw) {
      if (item is Map) {
        result.add(_JsonMap.from(item));
      }
    }
  }
  return result;
}

Color _tint(Color color, double opacity) {
  final alpha = (opacity * 255).round().clamp(0, 255);
  return color.withAlpha(alpha);
}

class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key});

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  // 0: المبيعات, 1: كشف العملاء, 2: حركة صنف, 3: الجرد والمخزون, 4: الأرباح والخسائر
  int _tabIndex = 0;
  int _statusFilter = 0; // 0: الكل, 1: مدفوعة, 2: آجل
  String _searchQuery = '';
  String? _selectedBarcode;

  final _searchCtrl = TextEditingController();

  _JsonList _invoices = [];
  _JsonList _items = [];
  _JsonList _purchases = [];
  _JsonList _purchaseLines = [];
  _JsonList _vouchers = [];
  final _LinesCache _invoiceLinesMap = {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadAllData();
  }

  Future<_JsonList> _safeQuery(dynamic db, String table) async {
    try {
      final raw = await db.query(table);
      return _toJsonList(raw);
    } catch (_) {
      return [];
    }
  }

  Future<void> _loadAllData() async {
    try {
      final rawInvs = await DbHelper.instance.getInvoices('sale');
      final rawItems = await DbHelper.instance.getItems();
      final db = await DbHelper.instance.database;

      final invs = _toJsonList(rawInvs);
      final items = _toJsonList(rawItems);
      final purchases = await _safeQuery(db, 'purchase_invoices');
      final purchaseLines = await _safeQuery(db, 'purchase_items');
      final vouchers = await _safeQuery(db, 'treasury_vouchers');

      final _LinesCache linesCache = {};
      for (final inv in invs) {
        final no = '${inv['invoice_no'] ?? ''}';
        if (no.isEmpty) continue;
        try {
          final rawLines = await DbHelper.instance.getInvoiceItems(no);
          linesCache[no] = _toJsonList(rawLines);
        } catch (_) {
          linesCache[no] = [];
        }
      }

      if (!mounted) return;
      setState(() {
        _invoices = invs;
        _items = items;
        _purchases = purchases;
        _purchaseLines = purchaseLines;
        _vouchers = vouchers;
        _invoiceLinesMap
          ..clear()
          ..addAll(linesCache);
        if (_selectedBarcode == null && items.isNotEmpty) {
          _selectedBarcode = '${items.first['barcode'] ?? ''}';
        }
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      _showMsg('تعذر تحميل بيانات التقارير: $e', AppTheme.dangerRed);
    }
  }

  void _showMsg(String text, Color color) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(backgroundColor: color, content: Text(text)),
    );
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  // ─────────────────────────────────────────────
  // تصدير PDF لتقرير المبيعات
  // ─────────────────────────────────────────────
  Future<void> _printSalesSummaryPdf(
    _JsonList filtered,
    double totalSales,
    double paidTotal,
    double creditTotal,
  ) async {
    try {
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
                    pw.Text(
                      'ONYX NEBRAS ULTRA ERP',
                      style: pw.TextStyle(
                        fontSize: 16,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                    pw.Text(
                      'Sales Summary Report',
                      style: const pw.TextStyle(fontSize: 11),
                    ),
                  ],
                ),
                pw.Text(
                  'Date: ${now.day}/${now.month}/${now.year}',
                  style: const pw.TextStyle(fontSize: 10),
                ),
              ],
            ),
            pw.Divider(),
            pw.SizedBox(height: 8),
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(
                  'Total: \$${totalSales.toStringAsFixed(2)}',
                  style: pw.TextStyle(
                    fontWeight: pw.FontWeight.bold,
                    fontSize: 11,
                  ),
                ),
                pw.Text(
                  'Paid: \$${paidTotal.toStringAsFixed(2)}',
                  style: const pw.TextStyle(fontSize: 11),
                ),
                pw.Text(
                  'Credit: \$${creditTotal.toStringAsFixed(2)}',
                  style: const pw.TextStyle(fontSize: 11),
                ),
              ],
            ),
            pw.SizedBox(height: 12),
            pw.TableHelper.fromTextArray(
              headers: const [
                'Invoice No',
                'Customer',
                'Date',
                'Method',
                'Status',
                'Total',
              ],
              data: filtered.map((inv) {
                final t = _toDouble(inv['total']);
                return [
                  '${inv['invoice_no'] ?? '-'}',
                  '${inv['party_name'] ?? '-'}',
                  '${inv['date'] ?? '-'}',
                  '${inv['payment_method'] ?? 'Cash'}',
                  '${inv['status'] ?? '-'}',
                  '\$${t.toStringAsFixed(2)}',
                ];
              }).toList(),
            ),
          ],
        ),
      );

      await Printing.layoutPdf(
        onLayout: (PdfPageFormat format) async => doc.save(),
        name: 'sales_report.pdf',
      );
    } catch (e) {
      _showMsg('تعذر تصدير تقرير المبيعات PDF: $e', AppTheme.dangerRed);
    }
  }

  // ─────────────────────────────────────────────
  // تصدير PDF للأرباح والخسائر
  // ─────────────────────────────────────────────
  Future<void> _printProfitLossPdf({
    required double totalSales,
    required double totalPurchases,
    required double totalExpenses,
    required double netProfit,
    required double marginPct,
  }) async {
    try {
      final doc = pw.Document();
      final now = DateTime.now();

      doc.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.all(24),
          build: (pw.Context context) => pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        'ONYX NEBRAS ULTRA ERP',
                        style: pw.TextStyle(
                          fontSize: 16,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                      pw.Text(
                        'Profit & Loss Statement',
                        style: const pw.TextStyle(fontSize: 11),
                      ),
                    ],
                  ),
                  pw.Text(
                    'Date: ${now.day}/${now.month}/${now.year}',
                    style: const pw.TextStyle(fontSize: 10),
                  ),
                ],
              ),
              pw.Divider(),
              pw.SizedBox(height: 12),
              pw.TableHelper.fromTextArray(
                headers: const ['Metric', 'Amount (USD)'],
                data: [
                  ['Total Sales Revenue', '\$${totalSales.toStringAsFixed(2)}'],
                  [
                    'Total Purchases / Cost',
                    '-\$${totalPurchases.toStringAsFixed(2)}',
                  ],
                  [
                    'Operating Expenses (Vouchers)',
                    '-\$${totalExpenses.toStringAsFixed(2)}',
                  ],
                  ['Net Profit / Loss', '\$${netProfit.toStringAsFixed(2)}'],
                  ['Profit Margin %', '${marginPct.toStringAsFixed(1)}%'],
                ],
              ),
            ],
          ),
        ),
      );

      await Printing.layoutPdf(
        onLayout: (PdfPageFormat format) async => doc.save(),
        name: 'profit_loss_report.pdf',
      );
    } catch (e) {
      _showMsg('تعذر تصدير تقرير الأرباح والخسائر PDF: $e', AppTheme.dangerRed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDark;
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

    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= 820;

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
                      'القوائم والتقارير المالية',
                      style: TextStyle(
                        fontSize: isWide ? 20 : 17.5,
                        fontWeight: FontWeight.w800,
                        color: titleColor,
                      ),
                    ),
                    Text(
                      'المبيعات • كشف العملاء • حركة صنف • الجرد والمخزون • الأرباح والخسائر',
                      style: TextStyle(fontSize: 11.5, color: mutedColor),
                    ),
                  ],
                ),
                IconButton.filledTonal(
                  tooltip: 'تحديث البيانات',
                  onPressed: () {
                    setState(() => _loading = true);
                    _loadAllData();
                  },
                  icon: const Icon(Icons.refresh_rounded, size: 20),
                ),
              ],
            ),
            const SizedBox(height: 12),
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
                    _tabPill('المبيعات', Icons.analytics_rounded, 0, isDark),
                    _tabPill('كشف العملاء', Icons.groups_rounded, 1, isDark),
                    _tabPill('حركة صنف', Icons.sync_alt_rounded, 2, isDark),
                    _tabPill(
                      'الجرد والمخزون',
                      Icons.inventory_2_rounded,
                      3,
                      isDark,
                    ),
                    _tabPill(
                      'الأرباح والخسائر',
                      Icons.show_chart_rounded,
                      4,
                      isDark,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),
            if (_tabIndex == 0)
              _buildSalesReportView(isDark, isWide)
            else if (_tabIndex == 1)
              _buildCustomerStatementsView(isDark, isWide)
            else if (_tabIndex == 2)
              _buildItemLedgerView(isDark, isWide)
            else if (_tabIndex == 3)
              _buildInventoryReportView(isDark, isWide)
            else
              _buildProfitLossView(isDark, isWide),
          ],
        );
      },
    );
  }

  Widget _tabPill(String label, IconData icon, int index, bool isDark) {
    final active = _tabIndex == index;
    final inactiveColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;

    return InkWell(
      onTap: () => setState(() => _tabIndex = index),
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

  // ─────────────────────────────────────────────
  // 1. تقارير المبيعات
  // ─────────────────────────────────────────────
  Widget _buildSalesReportView(bool isDark, bool isWide) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final innerBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;
    final accentIcon = isDark ? AppTheme.lightGold : AppTheme.primaryTeal;

    double totalSales = 0;
    double paidTotal = 0;
    double creditTotal = 0;
    double totalDiscounts = 0;

    for (final inv in _invoices) {
      final total = _toDouble(inv['total']);
      final disc = _toDouble(inv['discount']);
      totalSales += total;
      totalDiscounts += disc;
      if (inv['status'] == 'مدفوعة') {
        paidTotal += total;
      } else {
        creditTotal += total;
      }
    }

    final filtered = _invoices.where((inv) {
      final isPaid = inv['status'] == 'مدفوعة';
      if (_statusFilter == 1 && !isPaid) return false;
      if (_statusFilter == 2 && isPaid) return false;
      if (_searchQuery.isEmpty) return true;
      final q = _searchQuery.toLowerCase();
      return '${inv['party_name'] ?? ''}'.toLowerCase().contains(q) ||
          '${inv['invoice_no'] ?? ''}'.toLowerCase().contains(q);
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        GridView.count(
          crossAxisCount: isWide ? 4 : 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: isWide ? 2.1 : 1.5,
          children: [
            _statCard(
              'إجمالي المبيعات',
              '\$${totalSales.toStringAsFixed(2)}',
              Icons.payments_rounded,
              AppTheme.primaryTeal,
              isDark,
              isWide,
            ),
            _statCard(
              'المحصّل (مدفوع)',
              '\$${paidTotal.toStringAsFixed(2)}',
              Icons.check_circle_rounded,
              AppTheme.successGreen,
              isDark,
              isWide,
            ),
            _statCard(
              'الآجل (ذمم)',
              '\$${creditTotal.toStringAsFixed(2)}',
              Icons.schedule_rounded,
              AppTheme.accentGold,
              isDark,
              isWide,
            ),
            _statCard(
              'إجمالي الخصومات',
              '\$${totalDiscounts.toStringAsFixed(2)}',
              Icons.discount_rounded,
              AppTheme.dangerRed,
              isDark,
              isWide,
            ),
          ],
        ),
        const SizedBox(height: 14),
        Container(
          padding: EdgeInsets.all(isWide ? 16 : 12),
          decoration: AppTheme.cardDecoration(dark: isDark),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _searchCtrl,
                      decoration: InputDecoration(
                        hintText: 'ابحث باسم العميل أو رقم الفاتورة...',
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        prefixIcon: Icon(
                          Icons.search_rounded,
                          color: accentIcon,
                          size: 20,
                        ),
                      ),
                      onChanged: (v) => setState(() => _searchQuery = v.trim()),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.primaryTeal,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: () => _printSalesSummaryPdf(
                      filtered,
                      totalSales,
                      paidTotal,
                      creditTotal,
                    ),
                    icon: const Icon(Icons.picture_as_pdf_rounded, size: 17),
                    label: const Text('PDF'),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _filterChip(
                    'الكل (${_invoices.length})',
                    0,
                    AppTheme.primaryTeal,
                    isDark,
                  ),
                  _filterChip('مدفوعة', 1, AppTheme.successGreen, isDark),
                  _filterChip('آجل (ذمم)', 2, AppTheme.accentGold, isDark),
                ],
              ),
              const SizedBox(height: 14),
              if (filtered.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 26),
                  child: Center(
                    child: Text(
                      'لا توجد فواتير مطابقة',
                      style: TextStyle(color: mutedColor, fontSize: 12.5),
                    ),
                  ),
                )
              else
                ...filtered.map((inv) {
                  final total = _toDouble(inv['total']);
                  final status = '${inv['status'] ?? '-'}';
                  final isPaid = status == 'مدفوعة';
                  final statusColor =
                      isPaid ? AppTheme.successGreen : AppTheme.accentGold;
                  final invoiceNo = '${inv['invoice_no'] ?? ''}';
                  final partyName = '${inv['party_name'] ?? 'عميل نقدي'}';
                  final date = '${inv['date'] ?? '-'}';

                  return Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: EdgeInsets.symmetric(
                      horizontal: isWide ? 14 : 10,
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
                          radius: isWide ? 19 : 16,
                          backgroundColor: _tint(
                            statusColor,
                            isDark ? 0.22 : 0.14,
                          ),
                          child: Icon(
                            Icons.receipt_long_rounded,
                            color: statusColor,
                            size: 17,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                partyName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13,
                                  color: titleColor,
                                ),
                              ),
                              Text(
                                '$invoiceNo  •  $date  •  ${inv['payment_method'] ?? 'نقدي'}',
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
                        const SizedBox(width: 6),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              '\$${total.toStringAsFixed(2)}',
                              style: TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 13.5,
                                color: titleColor,
                              ),
                            ),
                            Text(
                              status,
                              style: TextStyle(
                                color: statusColor,
                                fontSize: 10.5,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                        IconButton(
                          constraints: const BoxConstraints(),
                          padding: const EdgeInsets.only(right: 6),
                          icon: Icon(
                            Icons.print_rounded,
                            color: accentIcon,
                            size: 20,
                          ),
                          tooltip: 'إعادة طباعة حرارية',
                          onPressed: () {
                            try {
                              final lines =
                                  _invoiceLinesMap[invoiceNo] ?? const [];
                              ThermalPrinterService.printInvoice(
                                invoiceNo: invoiceNo,
                                customerName: partyName,
                                date: date,
                                total: total,
                                status: status,
                                lines: lines,
                              );
                            } catch (e) {
                              _showMsg(
                                'تعذرت الطباعة الحرارية: $e',
                                AppTheme.dangerRed,
                              );
                            }
                          },
                        ),
                      ],
                    ),
                  );
                }),
            ],
          ),
        ),
      ],
    );
  }

  // ─────────────────────────────────────────────
  // 2. كشف حساب العملاء
  // ─────────────────────────────────────────────
  Widget _buildCustomerStatementsView(bool isDark, bool isWide) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final innerBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;

    final _StringMap summary = {};
    for (final inv in _invoices) {
      final rawName = '${inv['party_name'] ?? 'عميل نقدي'}'.trim();
      final name = rawName.isEmpty ? 'عميل نقدي' : rawName;
      final total = _toDouble(inv['total']);
      final isPaid = inv['status'] == 'مدفوعة';

      if (!summary.containsKey(name)) {
        summary[name] = {
          'name': name,
          'count': 0,
          'total': 0.0,
          'paid': 0.0,
          'credit': 0.0,
          'invoices': <_JsonMap>[],
        };
      }

      final current = summary[name]!;
      current['count'] = _toInt(current['count']) + 1;
      current['total'] = _toDouble(current['total']) + total;
      if (isPaid) {
        current['paid'] = _toDouble(current['paid']) + total;
      } else {
        current['credit'] = _toDouble(current['credit']) + total;
      }
      final invList = current['invoices'] as _JsonList;
      invList.add(inv);
    }

    final customers = summary.values.toList();

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(isWide ? 18 : 12),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: customers.isEmpty
          ? Padding(
              padding: const EdgeInsets.symmetric(vertical: 28),
              child: Center(
                child: Text(
                  'لا توجد حسابات عملاء مسجلة حتى الآن',
                  style: TextStyle(color: mutedColor, fontSize: 12.5),
                ),
              ),
            )
          : Column(
              children: customers.map((c) {
                final name = '${c['name'] ?? ''}';
                final count = _toInt(c['count']);
                final total = _toDouble(c['total']);
                final paid = _toDouble(c['paid']);
                final credit = _toDouble(c['credit']);
                final invList = _toJsonList(c['invoices']);
                final badgeColor =
                    credit > 0 ? AppTheme.accentGold : AppTheme.successGreen;

                return Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  decoration: BoxDecoration(
                    color: innerBg,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: borderColor),
                  ),
                  child: Theme(
                    data: Theme.of(context).copyWith(
                      dividerColor: Colors.transparent,
                    ),
                    child: ExpansionTile(
                      tilePadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 4,
                      ),
                      leading: CircleAvatar(
                        backgroundColor: _tint(
                          badgeColor,
                          isDark ? 0.22 : 0.14,
                        ),
                        child: Icon(
                          Icons.person_rounded,
                          color: badgeColor,
                          size: 20,
                        ),
                      ),
                      title: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 13.5,
                          color: titleColor,
                        ),
                      ),
                      subtitle: Text(
                        '$count فواتير • مدفوع: \$${paid.toStringAsFixed(2)}',
                        style: TextStyle(fontSize: 11, color: mutedColor),
                      ),
                      trailing: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            '\$${total.toStringAsFixed(2)}',
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 13.5,
                              color: titleColor,
                            ),
                          ),
                          Text(
                            credit > 0
                                ? 'آجل: \$${credit.toStringAsFixed(2)}'
                                : 'مسدد بالكامل',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: credit > 0
                                  ? AppTheme.dangerRed
                                  : AppTheme.successGreen,
                            ),
                          ),
                        ],
                      ),
                      children: [
                        const Divider(height: 1),
                        Padding(
                          padding: const EdgeInsets.all(10),
                          child: Column(
                            children: invList.map((inv) {
                              final invTotal = _toDouble(inv['total']);
                              final isPaid = inv['status'] == 'مدفوعة';
                              return Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 4),
                                child: Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(
                                      '${inv['invoice_no'] ?? '-'}  (${inv['date'] ?? '-'})',
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        color: mutedColor,
                                      ),
                                    ),
                                    Row(
                                      children: [
                                        Text(
                                          '\$${invTotal.toStringAsFixed(2)}',
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.bold,
                                            color: titleColor,
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Icon(
                                          isPaid
                                              ? Icons.check_circle_rounded
                                              : Icons.schedule_rounded,
                                          size: 16,
                                          color: isPaid
                                              ? AppTheme.successGreen
                                              : AppTheme.accentGold,
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              );
                            }).toList(),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }).toList(),
            ),
    );
  }

  // ─────────────────────────────────────────────
  // 3. حركة صنف (مبيعات + مشتريات)
  // ─────────────────────────────────────────────
  Widget _buildItemLedgerView(bool isDark, bool isWide) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final innerBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;

    if (_items.isEmpty) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(32),
        decoration: AppTheme.cardDecoration(dark: isDark),
        child: Center(
          child: Text(
            'لا توجد أصناف مسجلة في المخزن بعد',
            style: TextStyle(color: mutedColor),
          ),
        ),
      );
    }

    final selectedItem = _items.firstWhere(
      (it) => '${it['barcode'] ?? ''}' == _selectedBarcode,
      orElse: () => _items.first,
    );
    final selectedBarcode = '${selectedItem['barcode'] ?? ''}';
    final currentQty = _toInt(selectedItem['qty']);
    final currentPrice = _toDouble(selectedItem['price']);

    final _JsonList movements = [];
    int totalSoldQty = 0;
    double totalSoldValue = 0.0;

    for (final inv in _invoices) {
      final no = '${inv['invoice_no'] ?? ''}';
      final lines = _invoiceLinesMap[no] ?? const [];
      for (final line in lines) {
        if ('${line['barcode'] ?? ''}' == selectedBarcode) {
          final q = _toInt(line['qty']);
          final lt = _toDouble(line['line_total']);
          totalSoldQty += q;
          totalSoldValue += lt;
          movements.add({
            'kind': 'sale',
            'invoice_no': no,
            'party_name': inv['party_name'] ?? 'عميل',
            'date': inv['date'] ?? '-',
            'qty': q,
            'line_total': lt,
          });
        }
      }
    }

    final _StringMap purchaseMap = {
      for (final p in _purchases) '${p['invoice_no'] ?? ''}': p,
    };
    for (final pl in _purchaseLines) {
      if ('${pl['barcode'] ?? ''}' == selectedBarcode) {
        final no = '${pl['invoice_no'] ?? ''}';
        final header = purchaseMap[no];
        final q = _toInt(pl['qty']);
        final lt = _toDouble(pl['line_total']);
        movements.add({
          'kind': 'purchase',
          'invoice_no': no,
          'party_name': header?['supplier_name'] ?? 'مورد',
          'date': header?['date'] ?? '-',
          'qty': q,
          'line_total': lt,
        });
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: AppTheme.cardDecoration(dark: isDark),
          child: InputDecorator(
            decoration: const InputDecoration(
              labelText: 'اختر الصنف لعرض حركته التفصيلية (بيع + شراء)',
              prefixIcon: Icon(Icons.inventory_2_outlined),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                value: selectedBarcode,
                isExpanded: true,
                isDense: true,
                dropdownColor: isDark ? AppTheme.darkSurface : Colors.white,
                items: _items.map<DropdownMenuItem<String>>((it) {
                  final bc = '${it['barcode'] ?? ''}';
                  return DropdownMenuItem<String>(
                    value: bc,
                    child: Text(
                      '${it['name'] ?? ''}  ($bc)',
                      overflow: TextOverflow.ellipsis,
                    ),
                  );
                }).toList(),
                onChanged: (v) => setState(() => _selectedBarcode = v),
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        GridView.count(
          crossAxisCount: isWide ? 4 : 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: isWide ? 2.1 : 1.5,
          children: [
            _statCard(
              'الرصيد الحالي',
              '$currentQty',
              Icons.warehouse_rounded,
              AppTheme.primaryTeal,
              isDark,
              isWide,
            ),
            _statCard(
              'سعر البيع',
              '\$${currentPrice.toStringAsFixed(2)}',
              Icons.sell_rounded,
              AppTheme.brightTeal,
              isDark,
              isWide,
            ),
            _statCard(
              'إجمالي المباع (كمية)',
              '$totalSoldQty',
              Icons.trending_up_rounded,
              AppTheme.accentGold,
              isDark,
              isWide,
            ),
            _statCard(
              'قيمة المبيعات',
              '\$${totalSoldValue.toStringAsFixed(2)}',
              Icons.payments_rounded,
              AppTheme.successGreen,
              isDark,
              isWide,
            ),
          ],
        ),
        const SizedBox(height: 14),
        Container(
          width: double.infinity,
          padding: EdgeInsets.all(isWide ? 16 : 12),
          decoration: AppTheme.cardDecoration(dark: isDark),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'سجل حركات الصنف (${movements.length})',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 14.5,
                  color: titleColor,
                ),
              ),
              const SizedBox(height: 10),
              if (movements.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Center(
                    child: Text(
                      'لا توجد حركات بيع أو شراء لهذا الصنف حتى الآن',
                      style: TextStyle(color: mutedColor, fontSize: 12.5),
                    ),
                  ),
                )
              else
                ...movements.map((m) {
                  final isSale = m['kind'] == 'sale';
                  final color =
                      isSale ? AppTheme.dangerRed : AppTheme.successGreen;
                  final qty = _toInt(m['qty']);
                  final lineTotal = _toDouble(m['line_total']);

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
                          backgroundColor: _tint(color, 0.18),
                          child: Icon(
                            isSale
                                ? Icons.arrow_upward_rounded
                                : Icons.arrow_downward_rounded,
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
                                '${m['party_name']} (${isSale ? 'بيع' : 'شراء'})',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13,
                                  color: titleColor,
                                ),
                              ),
                              Text(
                                '${m['invoice_no']}  •  ${m['date']}',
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
                              '${isSale ? 'منصرف' : 'وارد'}: $qty',
                              style: TextStyle(
                                color: color,
                                fontWeight: FontWeight.bold,
                                fontSize: 11.5,
                              ),
                            ),
                            Text(
                              '\$${lineTotal.toStringAsFixed(2)}',
                              style: TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 13,
                                color: titleColor,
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
      ],
    );
  }

  // ─────────────────────────────────────────────
  // 4. الجرد وقيمة المخزون
  // ─────────────────────────────────────────────
  Widget _buildInventoryReportView(bool isDark, bool isWide) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final innerBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;

    int totalUnits = 0;
    double totalValue = 0;
    int lowCount = 0;

    for (final it in _items) {
      final q = _toInt(it['qty']);
      final p = _toDouble(it['price']);
      totalUnits += q;
      totalValue += q * p;
      if (q <= 15) lowCount++;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        GridView.count(
          crossAxisCount: isWide ? 4 : 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: isWide ? 2.1 : 1.5,
          children: [
            _statCard(
              'إجمالي الأصناف',
              '${_items.length}',
              Icons.category_rounded,
              AppTheme.primaryTeal,
              isDark,
              isWide,
            ),
            _statCard(
              'إجمالي الوحدات',
              '$totalUnits',
              Icons.inventory_2_rounded,
              AppTheme.brightTeal,
              isDark,
              isWide,
            ),
            _statCard(
              'قيمة المخزون',
              '\$${totalValue.toStringAsFixed(2)}',
              Icons.monetization_on_rounded,
              AppTheme.accentGold,
              isDark,
              isWide,
            ),
            _statCard(
              'قريب النفاد',
              '$lowCount',
              Icons.warning_amber_rounded,
              lowCount > 0 ? AppTheme.dangerRed : AppTheme.successGreen,
              isDark,
              isWide,
            ),
          ],
        ),
        const SizedBox(height: 14),
        Container(
          width: double.infinity,
          padding: EdgeInsets.all(isWide ? 16 : 12),
          decoration: AppTheme.cardDecoration(dark: isDark),
          child: _items.isEmpty
              ? Padding(
                  padding: const EdgeInsets.symmetric(vertical: 28),
                  child: Center(
                    child: Text(
                      'المخزن فارغ حالياً',
                      style: TextStyle(color: mutedColor),
                    ),
                  ),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'تقرير الجرد التفصيلي',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 15,
                        color: titleColor,
                      ),
                    ),
                    const SizedBox(height: 10),
                    ..._items.map((it) {
                      final q = _toInt(it['qty']);
                      final p = _toDouble(it['price']);
                      final val = q * p;
                      final low = q <= 15;
                      final c = low ? AppTheme.dangerRed : AppTheme.successGreen;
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
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '${it['name'] ?? ''}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 13,
                                      color: titleColor,
                                    ),
                                  ),
                                  Text(
                                    'باركود: ${it['barcode'] ?? '-'}  •  السعر: \$${p.toStringAsFixed(2)}',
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
                                  'الكمية: $q',
                                  style: TextStyle(
                                    color: c,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 11.5,
                                  ),
                                ),
                                Text(
                                  '\$${val.toStringAsFixed(2)}',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 13,
                                    color: titleColor,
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
      ],
    );
  }

  // ─────────────────────────────────────────────
  // 5. الأرباح والخسائر (P&L)
  // ─────────────────────────────────────────────
  Widget _buildProfitLossView(bool isDark, bool isWide) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final innerBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;

    double totalSales = 0.0;
    for (final s in _invoices) {
      totalSales += _toDouble(s['total']);
    }

    double totalPurchases = 0.0;
    for (final p in _purchases) {
      if (p['status'] == 'مرتجع') continue;
      totalPurchases += _toDouble(p['total']);
    }

    double totalExpenses = 0.0;
    for (final v in _vouchers) {
      if (v['voucher_type'] == 'صرف') {
        totalExpenses += _toDouble(v['amount']);
      }
    }

    final netProfit = totalSales - totalPurchases - totalExpenses;
    final marginPct = totalSales > 0 ? (netProfit / totalSales) * 100.0 : 0.0;
    final maxVal = [totalSales, totalPurchases, totalExpenses, 1.0]
        .reduce((a, b) => a > b ? a : b);
    final resultColor =
        netProfit >= 0 ? AppTheme.successGreen : AppTheme.dangerRed;

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(isWide ? 18 : 14),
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
              Text(
                'قائمة الدخل والأرباح والخسائر (P&L)',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                  color: titleColor,
                ),
              ),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryTeal,
                  foregroundColor: Colors.white,
                ),
                onPressed: () => _printProfitLossPdf(
                  totalSales: totalSales,
                  totalPurchases: totalPurchases,
                  totalExpenses: totalExpenses,
                  netProfit: netProfit,
                  marginPct: marginPct,
                ),
                icon: const Icon(Icons.picture_as_pdf_rounded, size: 17),
                label: const Text('تصدير PDF'),
              ),
            ],
          ),
          const Divider(height: 22),
          _barRow(
            'إجمالي المبيعات',
            totalSales,
            maxVal,
            AppTheme.successGreen,
            innerBg,
            titleColor,
            mutedColor,
          ),
          const SizedBox(height: 12),
          _barRow(
            'إجمالي المشتريات',
            totalPurchases,
            maxVal,
            AppTheme.accentGold,
            innerBg,
            titleColor,
            mutedColor,
          ),
          const SizedBox(height: 12),
          _barRow(
            'المصروفات التشغيلية (سندات الصرف)',
            totalExpenses,
            maxVal,
            AppTheme.dangerRed,
            innerBg,
            titleColor,
            mutedColor,
          ),
          const Divider(height: 24),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: _tint(resultColor, isDark ? 0.18 : 0.1),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  netProfit >= 0 ? 'صافي الربح المحقق' : 'صافي الخسارة',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 14.5,
                    color: resultColor,
                  ),
                ),
                Text(
                  '\$${netProfit.toStringAsFixed(2)}  (${marginPct.toStringAsFixed(1)}%)',
                  style: TextStyle(
                    fontWeight: FontWeight.w900,
                    fontSize: 16,
                    color: resultColor,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _barRow(
    String label,
    double value,
    double maxVal,
    Color color,
    Color trackColor,
    Color titleColor,
    Color mutedColor,
  ) {
    final ratio = maxVal > 0 ? (value / maxVal).clamp(0.0, 1.0) : 0.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                color: mutedColor,
                fontWeight: FontWeight.bold,
              ),
            ),
            Text(
              '\$${value.toStringAsFixed(2)}',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w800,
                color: titleColor,
              ),
            ),
          ],
        ),
        const SizedBox(height: 5),
        LinearProgressIndicator(
          value: ratio,
          minHeight: 8,
          backgroundColor: trackColor,
          color: color,
          borderRadius: BorderRadius.circular(8),
        ),
      ],
    );
  }

  Widget _statCard(
    String title,
    String value,
    IconData icon,
    Color color,
    bool isDark,
    bool isWide,
  ) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;

    return Container(
      padding: EdgeInsets.all(isWide ? 14 : 10),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Row(
        children: [
          Container(
            padding: EdgeInsets.all(isWide ? 10 : 8),
            decoration: BoxDecoration(
              color: _tint(color, isDark ? 0.22 : 0.12),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: color, size: isWide ? 22 : 19),
          ),
          const SizedBox(width: 8),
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
                    fontSize: isWide ? 11 : 10,
                    color: mutedColor,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 2),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text(
                    value,
                    style: TextStyle(
                      fontSize: isWide ? 18 : 16,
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

  Widget _filterChip(String label, int index, Color color, bool isDark) {
    final active = _statusFilter == index;
    return InkWell(
      onTap: () => setState(() => _statusFilter = index),
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          color: active
              ? color
              : (isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: active
                ? color
                : (isDark ? AppTheme.darkBorder : AppTheme.borderLight),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.bold,
            color: active
                ? Colors.white
                : (isDark ? AppTheme.darkTextMuted : AppTheme.textMuted),
          ),
        ),
      ),
    );
  }
}
