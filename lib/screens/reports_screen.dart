import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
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

// ─────────────────────────────────────────────
// أداة مدمجة لتهيئة الخط العربي (Cairo) أوفلاين وتنسيق PDF RTL
// ─────────────────────────────────────────────
class _ReportsPdfArabic {
  static pw.Font? _regular;
  static pw.Font? _bold;

  static final PdfColor brandTeal = PdfColor.fromInt(0xFF0D4F4F);
  static final PdfColor softTeal = PdfColor.fromInt(0xFFEBF4F4);
  static final PdfColor stripeBg = PdfColor.fromInt(0xFFF7F9F9);
  static final PdfColor goldAccent = PdfColor.fromInt(0xFFC59B27);
  static final PdfColor greenText = PdfColor.fromInt(0xFF1B7F4B);
  static final PdfColor greenBg = PdfColor.fromInt(0xFFEAF7F0);
  static final PdfColor redText = PdfColor.fromInt(0xFFB42318);
  static final PdfColor redBg = PdfColor.fromInt(0xFFFDF0EE);

  static Future<pw.PageTheme> loadPageTheme({
    PdfPageFormat format = PdfPageFormat.a4,
  }) async {
    if (_regular == null || _bold == null) {
      try {
        final regData = await rootBundle.load('assets/fonts/Cairo-Regular.ttf');
        final boldData = await rootBundle.load('assets/fonts/Cairo-Bold.ttf');
        _regular = pw.Font.ttf(regData);
        _bold = pw.Font.ttf(boldData);
      } catch (_) {
        throw Exception(
          'ملفات الخط العربي غير موجودة (assets/fonts/Cairo-Regular.ttf و Cairo-Bold.ttf). '
          'ارفع الملفين الثابتين داخل assets/fonts/ وفعّلهما في pubspec.yaml ثم أعد البناء.',
        );
      }
    }

    final theme = pw.ThemeData.withFont(
      base: _regular!,
      bold: _bold!,
    );

    return pw.PageTheme(
      pageFormat: format,
      margin: const pw.EdgeInsets.all(24),
      theme: theme,
      textDirection: pw.TextDirection.rtl,
    );
  }

  static String formatDateTime(DateTime now) {
    String p(int v) => v.toString().padLeft(2, '0');
    return '${now.year}/${p(now.month)}/${p(now.day)}  ${p(now.hour)}:${p(now.minute)}';
  }

  static bool isArabicCurrency(String? rawCurrency) {
    final code = (rawCurrency ?? '').trim().toUpperCase();
    return code == 'YER' || code == 'SAR';
  }

  /// غيّر القيمة الافتراضية هنا إذا كان نظامك يعتمد YER أو SAR بشكل أساسي
  static String formatMoney(double amount, {String? currency}) {
    final code = (currency ?? '').trim().toUpperCase();
    final isNeg = amount < 0 && amount.abs() >= 0.005;
    final absVal = (amount.abs() < 0.005 ? 0.0 : amount.abs()).toStringAsFixed(2);

    switch (code) {
      case 'YER':
        return isNeg ? '($absVal) ر.ي' : '$absVal ر.ي';
      case 'SAR':
        return isNeg ? '($absVal) ر.س' : '$absVal ر.س';
      case 'USD':
        return isNeg ? '-\$$absVal' : '\$$absVal';
      default:
        return isNeg ? '-\$$absVal' : '\$$absVal';
    }
  }

  static String translatePaymentMethod(dynamic raw) {
    final val = '${raw ?? ''}'.trim();
    if (val.isEmpty) return 'نقدي';
    switch (val.toLowerCase()) {
      case 'cash':
        return 'نقدي';
      case 'credit':
        return 'آجل';
      case 'card':
      case 'visa':
      case 'mastercard':
        return 'بطاقة بنكية';
      case 'transfer':
      case 'bank':
        return 'تحويل بنكي';
      default:
        return val;
    }
  }

  static String translateStatus(dynamic raw) {
    final val = '${raw ?? ''}'.trim();
    if (val.isEmpty) return '-';
    switch (val.toLowerCase()) {
      case 'paid':
        return 'مدفوعة';
      case 'credit':
      case 'unpaid':
        return 'آجل';
      case 'returned':
        return 'مرتجع';
      default:
        return val;
    }
  }

  static pw.Widget buildHeader({
    required String reportTitle,
    required String printDate,
    String? subtitle,
  }) {
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        pw.Container(
          padding: const pw.EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: pw.BoxDecoration(
            color: brandTeal,
            borderRadius: pw.BorderRadius.circular(8),
          ),
          child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            crossAxisAlignment: pw.CrossAxisAlignment.center,
            children: [
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    'أونكس نبراس الترا المحاسبي',
                    style: pw.TextStyle(
                      fontSize: 16,
                      fontWeight: pw.FontWeight.bold,
                      color: PdfColors.white,
                    ),
                  ),
                  pw.SizedBox(height: 2),
                  pw.Text(
                    reportTitle,
                    style: pw.TextStyle(
                      fontSize: 11,
                      color: goldAccent,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                ],
              ),
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  pw.Text(
                    'تاريخ الطباعة',
                    style: const pw.TextStyle(
                      fontSize: 8.5,
                      color: PdfColors.grey200,
                    ),
                  ),
                  pw.Text(
                    printDate,
                    textDirection: pw.TextDirection.ltr,
                    style: pw.TextStyle(
                      fontSize: 9.5,
                      fontWeight: pw.FontWeight.bold,
                      color: PdfColors.white,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        if (subtitle != null && subtitle.trim().isNotEmpty) ...[
          pw.SizedBox(height: 6),
          pw.Text(
            subtitle,
            style: const pw.TextStyle(
              fontSize: 9,
              color: PdfColors.grey700,
            ),
          ),
        ],
        pw.SizedBox(height: 10),
      ],
    );
  }

  static pw.Widget summaryBox({
    required String label,
    required String value,
    required PdfColor valueColor,
    required PdfColor bgColor,
    bool ltrValue = false,
  }) {
    return pw.Expanded(
      child: pw.Container(
        padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 7),
        decoration: pw.BoxDecoration(
          color: bgColor,
          borderRadius: pw.BorderRadius.circular(6),
          border: pw.Border.all(color: PdfColors.grey300, width: 0.7),
        ),
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.center,
          children: [
            pw.Text(
              label,
              style: const pw.TextStyle(
                fontSize: 8.5,
                color: PdfColors.grey700,
              ),
            ),
            pw.SizedBox(height: 3),
            pw.Text(
              value,
              textDirection:
                  ltrValue ? pw.TextDirection.ltr : pw.TextDirection.rtl,
              style: pw.TextStyle(
                fontSize: 10.5,
                fontWeight: pw.FontWeight.bold,
                color: valueColor,
              ),
            ),
          ],
        ),
      ),
    );
  }

  static pw.Widget cell(
    String text, {
    bool isHeader = false,
    bool isBold = false,
    pw.TextAlign align = pw.TextAlign.center,
    pw.TextDirection direction = pw.TextDirection.rtl,
    PdfColor? textColor,
    double fontSize = 9,
    pw.EdgeInsets padding =
        const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 6),
  }) {
    return pw.Padding(
      padding: padding,
      child: pw.Text(
        text,
        textAlign: align,
        textDirection: direction,
        style: pw.TextStyle(
          fontSize: fontSize,
          fontWeight:
              (isHeader || isBold) ? pw.FontWeight.bold : pw.FontWeight.normal,
          color: textColor ?? (isHeader ? PdfColors.white : PdfColors.grey900),
        ),
      ),
    );
  }

  static pw.Widget buildFooter(pw.Context context) {
    return pw.Container(
      padding: const pw.EdgeInsets.only(top: 6),
      decoration: const pw.BoxDecoration(
        border: pw.Border(
          top: pw.BorderSide(color: PdfColors.grey300, width: 0.6),
        ),
      ),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text(
            'صادر من نظام أونكس نبراس الترا ERP - نبراس SofT',
            style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600),
          ),
          pw.Text(
            'صفحة ${context.pageNumber} من ${context.pagesCount}',
            style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600),
          ),
        ],
      ),
    );
  }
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
  // تصدير PDF عربي RTL لتقرير المبيعات
  // ─────────────────────────────────────────────
  Future<void> _printSalesSummaryPdf(
    _JsonList filtered,
    double totalSales,
    double paidTotal,
    double creditTotal,
  ) async {
    try {
      final pageTheme = await _ReportsPdfArabic.loadPageTheme();
      final doc = pw.Document();
      final printDate = _ReportsPdfArabic.formatDateTime(DateTime.now());

      final filterParts = <String>[
        'عدد الفواتير المعروضة: ${filtered.length}',
        if (_statusFilter == 1) 'الحالة: مدفوعة فقط',
        if (_statusFilter == 2) 'الحالة: آجل (ذمم) فقط',
        if (_searchQuery.isNotEmpty) 'البحث: $_searchQuery',
      ];

      final headersRtl = const [
        'رقم الفاتورة',
        'العميل',
        'التاريخ',
        'طريقة الدفع',
        'الحالة',
        'الإجمالي',
      ];

      final rows = <pw.TableRow>[
        pw.TableRow(
          repeat: true,
          decoration: pw.BoxDecoration(color: _ReportsPdfArabic.brandTeal),
          children: headersRtl.reversed
              .map((h) => _ReportsPdfArabic.cell(h, isHeader: true))
              .toList(),
        ),
        for (int i = 0; i < filtered.length; i++)
          () {
            final inv = filtered[i];
            final total = _toDouble(inv['total']);
            final currency = '${inv['currency'] ?? ''}'.trim();
            final isArabicCur = _ReportsPdfArabic.isArabicCurrency(currency);
            final status = _ReportsPdfArabic.translateStatus(inv['status']);
            final isPaid = status == 'مدفوعة';
            final method = _ReportsPdfArabic.translatePaymentMethod(
              inv['payment_method'],
            );
            final partyName = '${inv['party_name'] ?? 'عميل نقدي'}'.trim();

            final cellsRtl = <pw.Widget>[
              _ReportsPdfArabic.cell(
                '${inv['invoice_no'] ?? '-'}',
                direction: pw.TextDirection.ltr,
              ),
              _ReportsPdfArabic.cell(
                partyName.isEmpty ? 'عميل نقدي' : partyName,
                align: pw.TextAlign.right,
              ),
              _ReportsPdfArabic.cell(
                '${inv['date'] ?? '-'}',
                direction: pw.TextDirection.ltr,
              ),
              _ReportsPdfArabic.cell(method),
              _ReportsPdfArabic.cell(
                status,
                isBold: true,
                textColor: isPaid
                    ? _ReportsPdfArabic.greenText
                    : _ReportsPdfArabic.goldAccent,
              ),
              _ReportsPdfArabic.cell(
                _ReportsPdfArabic.formatMoney(total, currency: currency),
                isBold: true,
                direction: isArabicCur
                    ? pw.TextDirection.rtl
                    : pw.TextDirection.ltr,
              ),
            ];

            return pw.TableRow(
              decoration: i.isOdd
                  ? pw.BoxDecoration(color: _ReportsPdfArabic.stripeBg)
                  : null,
              children: cellsRtl.reversed.toList(),
            );
          }(),
      ];

      doc.addPage(
        pw.MultiPage(
          pageTheme: pageTheme,
          footer: _ReportsPdfArabic.buildFooter,
          build: (pw.Context context) => [
            _ReportsPdfArabic.buildHeader(
              reportTitle: 'تقرير ملخص المبيعات',
              printDate: printDate,
              subtitle: filterParts.join('  •  '),
            ),
            pw.Row(
              children: [
                _ReportsPdfArabic.summaryBox(
                  label: 'إجمالي المبيعات',
                  value: _ReportsPdfArabic.formatMoney(totalSales),
                  valueColor: _ReportsPdfArabic.brandTeal,
                  bgColor: _ReportsPdfArabic.softTeal,
                  ltrValue: true,
                ),
                pw.SizedBox(width: 8),
                _ReportsPdfArabic.summaryBox(
                  label: 'المحصّل (مدفوع)',
                  value: _ReportsPdfArabic.formatMoney(paidTotal),
                  valueColor: _ReportsPdfArabic.greenText,
                  bgColor: _ReportsPdfArabic.greenBg,
                  ltrValue: true,
                ),
                pw.SizedBox(width: 8),
                _ReportsPdfArabic.summaryBox(
                  label: 'الآجل (ذمم)',
                  value: _ReportsPdfArabic.formatMoney(creditTotal),
                  valueColor: _ReportsPdfArabic.goldAccent,
                  bgColor: _ReportsPdfArabic.stripeBg,
                  ltrValue: true,
                ),
              ],
            ),
            pw.SizedBox(height: 12),
            if (filtered.isEmpty)
              pw.Container(
                padding: const pw.EdgeInsets.all(20),
                alignment: pw.Alignment.center,
                decoration: pw.BoxDecoration(
                  border: pw.Border.all(color: PdfColors.grey300),
                  borderRadius: pw.BorderRadius.circular(6),
                ),
                child: pw.Text(
                  'لا توجد فواتير مطابقة لخيارات التصفية الحالية',
                  style: const pw.TextStyle(
                    fontSize: 10,
                    color: PdfColors.grey700,
                  ),
                ),
              )
            else
              pw.Table(
                border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.7),
                defaultVerticalAlignment: pw.TableCellVerticalAlignment.middle,
                // ترتيب المفاتيح بعد عكس الصفوف (0 = أقصى اليسار، 5 = أقصى اليمين)
                columnWidths: const {
                  0: pw.FlexColumnWidth(1.2), // الإجمالي
                  1: pw.FlexColumnWidth(0.9), // الحالة
                  2: pw.FlexColumnWidth(1.1), // طريقة الدفع
                  3: pw.FlexColumnWidth(1.2), // التاريخ
                  4: pw.FlexColumnWidth(1.8), // العميل
                  5: pw.FlexColumnWidth(1.2), // رقم الفاتورة
                },
                children: rows,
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
  // تصدير PDF عربي RTL للأرباح والخسائر
  // ─────────────────────────────────────────────
  Future<void> _printProfitLossPdf({
    required double totalSales,
    required double totalPurchases,
    required double totalExpenses,
    required double netProfit,
    required double marginPct,
  }) async {
    try {
      final pageTheme = await _ReportsPdfArabic.loadPageTheme();
      final doc = pw.Document();
      final printDate = _ReportsPdfArabic.formatDateTime(DateTime.now());
      final isProfit = netProfit >= 0;
      final resultColor =
          isProfit ? _ReportsPdfArabic.greenText : _ReportsPdfArabic.redText;
      final resultBg =
          isProfit ? _ReportsPdfArabic.greenBg : _ReportsPdfArabic.redBg;

      final purchaseDisplay = totalPurchases > 0 ? -totalPurchases : 0.0;
      final expenseDisplay = totalExpenses > 0 ? -totalExpenses : 0.0;

      pw.TableRow pnlRow(
        String label,
        String amount, {
        bool isTotal = false,
        PdfColor? bg,
        PdfColor? valueColor,
      }) {
        final cellsRtl = <pw.Widget>[
          _ReportsPdfArabic.cell(
            label,
            isBold: isTotal,
            align: pw.TextAlign.right,
            fontSize: isTotal ? 10.5 : 9.5,
            padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          ),
          _ReportsPdfArabic.cell(
            amount,
            isBold: isTotal,
            align: pw.TextAlign.center,
            direction: pw.TextDirection.ltr,
            textColor: valueColor,
            fontSize: isTotal ? 10.5 : 9.5,
            padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          ),
        ];

        return pw.TableRow(
          decoration: bg != null ? pw.BoxDecoration(color: bg) : null,
          children: cellsRtl.reversed.toList(),
        );
      }

      doc.addPage(
        pw.Page(
          pageTheme: pageTheme,
          build: (pw.Context context) => pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            children: [
              _ReportsPdfArabic.buildHeader(
                reportTitle: 'قائمة الدخل والأرباح والخسائر',
                printDate: printDate,
                subtitle: 'ملخص الإيرادات والمشتريات والمصروفات التشغيلية وصافي النتيجة',
              ),
              pw.Table(
                border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.7),
                defaultVerticalAlignment: pw.TableCellVerticalAlignment.middle,
                // 0 = المبلغ (يسار)، 1 = البند (يمين)
                columnWidths: const {
                  0: pw.FlexColumnWidth(1.4),
                  1: pw.FlexColumnWidth(2.6),
                },
                children: [
                  pw.TableRow(
                    decoration:
                        pw.BoxDecoration(color: _ReportsPdfArabic.brandTeal),
                    children: ['البند', 'المبلغ']
                        .reversed
                        .map(
                          (h) => _ReportsPdfArabic.cell(
                            h,
                            isHeader: true,
                            fontSize: 10,
                            padding: const pw.EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                          ),
                        )
                        .toList(),
                  ),
                  pnlRow(
                    'إجمالي إيرادات المبيعات',
                    _ReportsPdfArabic.formatMoney(totalSales),
                    valueColor: _ReportsPdfArabic.greenText,
                  ),
                  pnlRow(
                    'إجمالي المشتريات / التكلفة',
                    _ReportsPdfArabic.formatMoney(purchaseDisplay),
                    bg: _ReportsPdfArabic.stripeBg,
                    valueColor: _ReportsPdfArabic.goldAccent,
                  ),
                  pnlRow(
                    'المصروفات التشغيلية (سندات الصرف)',
                    _ReportsPdfArabic.formatMoney(expenseDisplay),
                    valueColor: _ReportsPdfArabic.redText,
                  ),
                  pnlRow(
                    isProfit ? 'صافي الربح المحقق' : 'صافي الخسارة',
                    _ReportsPdfArabic.formatMoney(netProfit),
                    isTotal: true,
                    bg: resultBg,
                    valueColor: resultColor,
                  ),
                  pnlRow(
                    'هامش الربح (%)',
                    '${marginPct.toStringAsFixed(1)}%',
                    bg: _ReportsPdfArabic.stripeBg,
                    valueColor: resultColor,
                  ),
                ],
              ),
              pw.SizedBox(height: 16),
              pw.Container(
                padding: const pw.EdgeInsets.all(12),
                decoration: pw.BoxDecoration(
                  color: resultBg,
                  borderRadius: pw.BorderRadius.circular(8),
                  border: pw.Border.all(color: resultColor, width: 0.9),
                ),
                child: pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    pw.Text(
                      isProfit ? 'النتيجة النهائية: ربح صافي' : 'النتيجة النهائية: خسارة صافية',
                      style: pw.TextStyle(
                        fontSize: 11.5,
                        fontWeight: pw.FontWeight.bold,
                        color: resultColor,
                      ),
                    ),
                    pw.Text(
                      '${_ReportsPdfArabic.formatMoney(netProfit)}  (${marginPct.toStringAsFixed(1)}%)',
                      textDirection: pw.TextDirection.ltr,
                      style: pw.TextStyle(
                        fontSize: 12,
                        fontWeight: pw.FontWeight.bold,
                        color: resultColor,
                      ),
                    ),
                  ],
                ),
              ),
              pw.Spacer(),
              _ReportsPdfArabic.buildFooter(context),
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
