import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'currency_service.dart';

class ThermalPrinterService {
  static pw.Font? _regularFont;
  static pw.Font? _boldFont;
  static bool _fontsChecked = false;

  static final RegExp _arabicRegex = RegExp(r'[\u0600-\u06FF]');
  static final RegExp _code128Regex = RegExp(r'^[\x20-\x7E]+$');
  static final RegExp _nonAsciiRegex = RegExp(r'[^\x20-\x7E]');
  static final RegExp _unsafeFileChars = RegExp(r'[\\/:*?"<>|]');

  static double _toDouble(dynamic value) {
    if (value == null) return 0.0;
    if (value is num) return value.toDouble();
    return double.tryParse('$value'.trim()) ?? 0.0;
  }

  static int _toInt(dynamic value) {
    if (value == null) return 0;
    if (value is num) return value.toInt();
    return int.tryParse('$value'.trim()) ?? _toDouble(value).toInt();
  }

  static bool _isValidCode128(String data) {
    final trimmed = data.trim();
    return trimmed.isNotEmpty && _code128Regex.hasMatch(trimmed);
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

  static String _pdfDisplayText(
    String raw,
    String fallback, {
    required bool hasArabicFont,
  }) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return fallback;
    if (hasArabicFont) return trimmed;
    final cleaned = trimmed.replaceAll(_nonAsciiRegex, '').trim();
    return cleaned.isEmpty ? fallback : cleaned;
  }

  static String _pdfMoney(
    double amount, {
    required String currencyCode,
    required bool hasArabicFont,
  }) {
    final cleanCode = currencyCode.trim().isEmpty ? 'USD' : currencyCode.trim();
    if (hasArabicFont) {
      return CurrencyService.instance.format(
        amount,
        currencyCode: cleanCode,
      );
    }
    final asciiCode = cleanCode.replaceAll(_nonAsciiRegex, '').trim();
    final safeCode = asciiCode.isEmpty ? 'USD' : asciiCode;
    return '${amount.toStringAsFixed(2)} $safeCode';
  }

  static Future<void> _loadFontsIfAvailable() async {
    if (_fontsChecked) return;
    _fontsChecked = true;

    try {
      final regData = await rootBundle.load('assets/fonts/Cairo-Regular.ttf');
      _regularFont = pw.Font.ttf(regData);
    } catch (_) {
      _regularFont = null;
    }

    try {
      final boldData = await rootBundle.load('assets/fonts/Cairo-Bold.ttf');
      _boldFont = pw.Font.ttf(boldData);
    } catch (_) {
      _boldFont = _regularFont;
    }
  }

  static Future<void> printInvoice({
    required String invoiceNo,
    required String customerName,
    required String date,
    required double total,
    required String status,
    List<dynamic> lines = const [],
    String? currencyCode,
  }) async {
    try {
      await _loadFontsIfAvailable();

      String resolvedCurrency = (currencyCode ?? '').trim();
      if (resolvedCurrency.isEmpty) {
        try {
          await CurrencyService.instance.loadFromDb();
        } catch (_) {
          // المتابعة بالعملة الحالية المحملة بالذاكرة
        }
        resolvedCurrency = CurrencyService.instance.codeNotifier.value.trim();
      }
      if (resolvedCurrency.isEmpty) {
        resolvedCurrency = 'USD';
      }

      final baseFont = _regularFont ?? _boldFont;
      final boldFont = _boldFont ?? _regularFont;
      final hasArabicFont = baseFont != null;
      final theme = baseFont != null
          ? pw.ThemeData.withFont(
              base: baseFont,
              bold: boldFont ?? baseFont,
            )
          : null;

      final safeInvoiceNo = invoiceNo.trim().replaceAll(_unsafeFileChars, '_');
      final fileName =
          'invoice_${safeInvoiceNo.isEmpty ? 'receipt' : safeInvoiceNo}.pdf';
      final safeLines = lines.whereType().toList();

      final totalText = _pdfMoney(
        total,
        currencyCode: resolvedCurrency,
        hasArabicFont: hasArabicFont,
      );
      final currencyLabel = _pdfDisplayText(
        resolvedCurrency,
        'USD',
        hasArabicFont: hasArabicFont,
      );

      final doc = pw.Document();

      doc.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.roll80,
          margin: const pw.EdgeInsets.all(10),
          theme: theme,
          build: (pw.Context context) {
            return pw.Column(
              mainAxisSize: pw.MainAxisSize.min,
              crossAxisAlignment: pw.CrossAxisAlignment.center,
              children: [
                pw.Text(
                  'ONYX NEBRAS ULTRA ERP',
                  textAlign: pw.TextAlign.center,
                  style: pw.TextStyle(
                    fontSize: 13,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
                pw.SizedBox(height: 3),
                pw.Text(
                  'Sales Receipt / Detailed Invoice',
                  style: const pw.TextStyle(fontSize: 9),
                ),
                pw.Divider(),
                _infoRow(
                  'Invoice:',
                  _pdfDisplayText(
                    invoiceNo,
                    '-',
                    hasArabicFont: hasArabicFont,
                  ),
                  bold: true,
                  hasArabicFont: hasArabicFont,
                ),
                _infoRow(
                  'Date:',
                  _pdfDisplayText(
                    date,
                    '-',
                    hasArabicFont: hasArabicFont,
                  ),
                  hasArabicFont: hasArabicFont,
                ),
                _infoRow(
                  'Customer:',
                  _pdfDisplayText(
                    customerName,
                    '-',
                    hasArabicFont: hasArabicFont,
                  ),
                  hasArabicFont: hasArabicFont,
                ),
                _infoRow(
                  'Status:',
                  _pdfDisplayText(
                    status,
                    '-',
                    hasArabicFont: hasArabicFont,
                  ),
                  hasArabicFont: hasArabicFont,
                ),
                _infoRow(
                  'Currency:',
                  currencyLabel,
                  hasArabicFont: hasArabicFont,
                ),
                if (safeLines.isNotEmpty) ...[
                  pw.Divider(),
                  pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    children: [
                      pw.Expanded(
                        child: pw.Text(
                          'Item',
                          style: pw.TextStyle(
                            fontSize: 8,
                            fontWeight: pw.FontWeight.bold,
                          ),
                        ),
                      ),
                      pw.SizedBox(width: 6),
                      pw.Text(
                        'Qty x Price',
                        style: pw.TextStyle(
                          fontSize: 8,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                  pw.SizedBox(height: 3),
                  ...safeLines.map((l) {
                    final itemName = _pdfDisplayText(
                      '${l['item_name'] ?? l['name'] ?? '-'}',
                      '-',
                      hasArabicFont: hasArabicFont,
                    );
                    final qty = _toInt(l['qty'] ?? 1);
                    final price = _toDouble(l['price']);

                    return pw.Padding(
                      padding: const pw.EdgeInsets.symmetric(vertical: 1.5),
                      child: pw.Row(
                        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          pw.Expanded(
                            child: pw.Text(
                              itemName,
                              textDirection: _textDir(
                                itemName,
                                hasArabicFont: hasArabicFont,
                              ),
                              style: const pw.TextStyle(fontSize: 7.5),
                            ),
                          ),
                          pw.SizedBox(width: 6),
                          pw.Text(
                            '$qty x ${price.toStringAsFixed(2)}',
                            style: const pw.TextStyle(fontSize: 7.5),
                          ),
                        ],
                      ),
                    );
                  }),
                ],
                pw.Divider(),
                pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    pw.Text(
                      'TOTAL:',
                      style: pw.TextStyle(
                        fontSize: 12,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                    pw.SizedBox(width: 8),
                    pw.Flexible(
                      child: pw.FittedBox(
                        fit: pw.BoxFit.scaleDown,
                        child: pw.Text(
                          totalText,
                          textDirection: _textDir(
                            totalText,
                            hasArabicFont: hasArabicFont,
                          ),
                          style: pw.TextStyle(
                            fontSize: 12,
                            fontWeight: pw.FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                if (_isValidCode128(invoiceNo)) ...[
                  pw.SizedBox(height: 10),
                  pw.BarcodeWidget(
                    barcode: pw.Barcode.code128(),
                    data: invoiceNo.trim(),
                    width: 120,
                    height: 38,
                    drawText: false,
                  ),
                ],
                pw.SizedBox(height: 6),
                pw.Text(
                  'Thank you for your business!',
                  style: const pw.TextStyle(fontSize: 8.5),
                ),
              ],
            );
          },
        ),
      );

      await Printing.layoutPdf(
        onLayout: (PdfPageFormat format) async => doc.save(),
        name: fileName,
      );
    } catch (e) {
      debugPrint('ThermalPrinterService error: $e');
    }
  }

  static pw.Widget _infoRow(
    String label,
    String value, {
    bool bold = false,
    required bool hasArabicFont,
  }) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 1),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(label, style: const pw.TextStyle(fontSize: 8)),
          pw.SizedBox(width: 8),
          pw.Flexible(
            child: pw.Text(
              value,
              textAlign: pw.TextAlign.right,
              textDirection: _textDir(value, hasArabicFont: hasArabicFont),
              style: pw.TextStyle(
                fontSize: 8,
                fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
// END_OF_THERMAL_PRINTER_SERVICE
