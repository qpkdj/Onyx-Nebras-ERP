import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import '../settings/printer_config_service.dart';

class ReportSummaryMetric {
  final String label;
  final String value;

  const ReportSummaryMetric({required this.label, required this.value});
}

class ReportExportPayload {
  final String title;
  final String companyName;
  final String filterSummary;
  final List<String> columns;
  final List<List<String>> rows;
  final List<ReportSummaryMetric> metrics;
  final bool isArabic;

  const ReportExportPayload({
    required this.title,
    required this.companyName,
    required this.filterSummary,
    required this.columns,
    required this.rows,
    this.metrics = const [],
    this.isArabic = true,
  });
}

class _ReportPdfFonts {
  final pw.Font base;
  final pw.Font bold;
  final bool supportsArabic;

  const _ReportPdfFonts({
    required this.base,
    required this.bold,
    required this.supportsArabic,
  });
}

class ReportsPrintService {
  ReportsPrintService._();

  static Future<pw.Font?> _tryAsset(String path) async {
    try {
      final data = await rootBundle.load(path);
      return pw.Font.ttf(data);
    } catch (_) {
      return null;
    }
  }

  static Future<pw.Font?> _tryFile(String path) async {
    try {
      final f = File(path);
      if (!await f.exists()) return null;
      final bytes = await f.readAsBytes();
      return pw.Font.ttf(ByteData.sublistView(bytes));
    } catch (_) {
      return null;
    }
  }

  static Future<_ReportPdfFonts> _loadFonts() async {
    final cairo = await _tryAsset('assets/fonts/Cairo-Regular.ttf');
    if (cairo != null) {
      final cairoBold = await _tryAsset('assets/fonts/Cairo-Bold.ttf');
      return _ReportPdfFonts(
        base: cairo,
        bold: cairoBold ?? cairo,
        supportsArabic: true,
      );
    }

    if (!kIsWeb && Platform.isWindows) {
      const pairs = <(String, String)>[
        (r'C:\Windows\Fonts\tahoma.ttf', r'C:\Windows\Fonts\tahomabd.ttf'),
        (r'C:\Windows\Fonts\arial.ttf', r'C:\Windows\Fonts\arialbd.ttf'),
        (r'C:\Windows\Fonts\segoeui.ttf', r'C:\Windows\Fonts\segoeuib.ttf'),
      ];
      for (final pr in pairs) {
        final reg = await _tryFile(pr.$1);
        if (reg != null) {
          final bold = await _tryFile(pr.$2);
          return _ReportPdfFonts(
            base: reg,
            bold: bold ?? reg,
            supportsArabic: true,
          );
        }
      }
    }

    if (!kIsWeb && Platform.isAndroid) {
      const pairs = <(String, String)>[
        (
          '/system/fonts/NotoNaskhArabic-Regular.ttf',
          '/system/fonts/NotoNaskhArabic-Bold.ttf'
        ),
        (
          '/system/fonts/NotoSansArabic-Regular.ttf',
          '/system/fonts/NotoSansArabic-Bold.ttf'
        ),
        (
          '/system/fonts/DroidNaskh-Regular.ttf',
          '/system/fonts/DroidNaskh-Bold.ttf'
        ),
      ];
      for (final pr in pairs) {
        final reg = await _tryFile(pr.$1);
        if (reg != null) {
          final bold = await _tryFile(pr.$2);
          return _ReportPdfFonts(
            base: reg,
            bold: bold ?? reg,
            supportsArabic: true,
          );
        }
      }
    }

    return _ReportPdfFonts(
      base: pw.Font.helvetica(),
      bold: pw.Font.helveticaBold(),
      supportsArabic: false,
    );
  }

  static String _stamp() {
    final n = DateTime.now();
    return '${n.year}${n.month.toString().padLeft(2, '0')}${n.day.toString().padLeft(2, '0')}_'
        '${n.hour.toString().padLeft(2, '0')}${n.minute.toString().padLeft(2, '0')}${n.second.toString().padLeft(2, '0')}';
  }

  /// توليد تقرير A4 PDF مع دعم RTL الكامل وتوجيه أفقي تلقائي عند زيادة الأعمدة
  static Future<(Uint8List, PdfPageFormat, bool)> buildReportPdf(
    ReportExportPayload data,
  ) async {
    final fonts = await _loadFonts();
    final isRtl = data.isArabic;
    final dir = isRtl ? pw.TextDirection.rtl : pw.TextDirection.ltr;
    final landscape = data.columns.length >= 6;
    final format = landscape ? PdfPageFormat.a4.landscape : PdfPageFormat.a4;

    final doc = pw.Document(
      theme: pw.ThemeData.withFont(base: fonts.base, bold: fonts.bold),
    );

    final headers = isRtl ? data.columns.reversed.toList() : data.columns;
    final tableRows = isRtl
        ? data.rows.map((r) => r.reversed.toList()).toList()
        : data.rows;
    final printedAt = DateTime.now().toString().substring(0, 16);

    doc.addPage(
      pw.MultiPage(
        pageFormat: format,
        margin: const pw.EdgeInsets.all(18),
        textDirection: dir,
        header: (ctx) => pw.Column(
          crossAxisAlignment:
              isRtl ? pw.CrossAxisAlignment.end : pw.CrossAxisAlignment.start,
          children: [
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: isRtl
                  ? [
                      pw.Text(
                        printedAt,
                        style: const pw.TextStyle(
                          fontSize: 8.5,
                          color: PdfColors.grey700,
                        ),
                      ),
                      pw.Text(
                        '${data.companyName}  —  ${data.title}',
                        textDirection: dir,
                        style: pw.TextStyle(
                          fontSize: 13,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                    ]
                  : [
                      pw.Text(
                        '${data.companyName}  —  ${data.title}',
                        style: pw.TextStyle(
                          fontSize: 13,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                      pw.Text(
                        printedAt,
                        style: const pw.TextStyle(
                          fontSize: 8.5,
                          color: PdfColors.grey700,
                        ),
                      ),
                    ],
            ),
            if (data.filterSummary.trim().isNotEmpty)
              pw.Padding(
                padding: const pw.EdgeInsets.only(top: 3),
                child: pw.Text(
                  data.filterSummary,
                  textDirection: dir,
                  style: const pw.TextStyle(
                    fontSize: 8.5,
                    color: PdfColors.grey800,
                  ),
                ),
              ),
            pw.Divider(thickness: 0.8),
            pw.SizedBox(height: 4),
          ],
        ),
        footer: (ctx) => pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(
              'Onyx Nebras ERP',
              style: const pw.TextStyle(fontSize: 7.5, color: PdfColors.grey600),
            ),
            pw.Text(
              '${ctx.pageNumber} / ${ctx.pagesCount}',
              style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700),
            ),
          ],
        ),
        build: (_) => [
          if (data.metrics.isNotEmpty) ...[
            pw.Wrap(
              spacing: 8,
              runSpacing: 6,
              alignment:
                  isRtl ? pw.WrapAlignment.end : pw.WrapAlignment.start,
              children: data.metrics
                  .map(
                    (m) => pw.Container(
                      padding: const pw.EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: pw.BoxDecoration(
                        color: PdfColors.grey200,
                        borderRadius: pw.BorderRadius.circular(5),
                      ),
                      child: pw.Column(
                        crossAxisAlignment: isRtl
                            ? pw.CrossAxisAlignment.end
                            : pw.CrossAxisAlignment.start,
                        children: [
                          pw.Text(
                            m.label,
                            textDirection: dir,
                            style: const pw.TextStyle(
                              fontSize: 7.5,
                              color: PdfColors.grey800,
                            ),
                          ),
                          pw.Text(
                            m.value,
                            textDirection: dir,
                            style: pw.TextStyle(
                              fontSize: 10,
                              fontWeight: pw.FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                  .toList(),
            ),
            pw.SizedBox(height: 10),
          ],
          if (tableRows.isEmpty)
            pw.Padding(
              padding: const pw.EdgeInsets.all(20),
              child: pw.Center(
                child: pw.Text(
                  isRtl ? 'لا توجد بيانات مطابقة' : 'No matching records',
                  textDirection: dir,
                ),
              ),
            )
          else
            pw.Table(
              border: pw.TableBorder.all(color: PdfColors.grey400, width: 0.45),
              defaultVerticalAlignment: pw.TableCellVerticalAlignment.middle,
              children: [
                pw.TableRow(
                  decoration: const pw.BoxDecoration(color: PdfColors.blueGrey800),
                  children: headers
                      .map(
                        (h) => pw.Padding(
                          padding: const pw.EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 5,
                          ),
                          child: pw.Text(
                            h,
                            textDirection: dir,
                            textAlign: pw.TextAlign.center,
                            style: pw.TextStyle(
                              color: PdfColors.white,
                              fontWeight: pw.FontWeight.bold,
                              fontSize: landscape ? 8.0 : 8.5,
                            ),
                          ),
                        ),
                      )
                      .toList(),
                ),
                for (var rIdx = 0; rIdx < tableRows.length; rIdx++)
                  pw.TableRow(
                    decoration: pw.BoxDecoration(
                      color: rIdx.isEven ? PdfColors.white : PdfColors.grey100,
                    ),
                    children: tableRows[rIdx]
                        .map(
                          (cell) => pw.Padding(
                            padding: const pw.EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 3.5,
                            ),
                            child: pw.Text(
                              cell,
                              textDirection: dir,
                              textAlign: pw.TextAlign.center,
                              style: pw.TextStyle(
                                fontSize: landscape ? 7.5 : 8.0,
                              ),
                            ),
                          ),
                        )
                        .toList(),
                  ),
              ],
            ),
        ],
      ),
    );

    return (await doc.save(), format, fonts.supportsArabic);
  }

  static Future<bool> printReportA4(ReportExportPayload data) async {
    final built = await buildReportPdf(data);
    await Printing.layoutPdf(
      name: 'onyx_report_${_stamp()}',
      format: built.$2,
      onLayout: (_) async => built.$1,
    );
    return built.$3;
  }

  static Future<String> saveReportPdf(ReportExportPayload data) async {
    final built = await buildReportPdf(data);
    final dir = await PrinterConfigService.resolveExportFolder(
      'OnyxNebrasReports',
    );
    final fileName = 'onyx_report_${_stamp()}.pdf';
    final file = File(p.join(dir.path, fileName));
    await file.writeAsBytes(built.$1, flush: true);

    if (!kIsWeb && Platform.isWindows) {
      await PrinterConfigService.revealOnWindows(file.path);
    } else if (!kIsWeb && Platform.isAndroid) {
      await Printing.sharePdf(bytes: built.$1, filename: fileName);
    }
    return file.path;
  }

  /// تصدير CSV مع UTF-8 BOM ليفتح العربية بدون تشويه داخل Excel على Windows
  static Future<String> saveReportCsv(ReportExportPayload data) async {
    String esc(String s) {
      final clean = s.replaceAll('"', '""');
      if (clean.contains(',') || clean.contains('"') || clean.contains('\n')) {
        return '"$clean"';
      }
      return clean;
    }

    final sb = StringBuffer();
    sb.write('\uFEFF'); // UTF-8 BOM
    sb.writeln(data.columns.map(esc).join(','));
    for (final row in data.rows) {
      sb.writeln(row.map(esc).join(','));
    }

    final dir = await PrinterConfigService.resolveExportFolder(
      'OnyxNebrasReports',
    );
    final file = File(p.join(dir.path, 'onyx_report_${_stamp()}.csv'));
    await file.writeAsBytes(utf8.encode(sb.toString()), flush: true);

    if (!kIsWeb && Platform.isWindows) {
      await PrinterConfigService.revealOnWindows(file.path);
    }
    return file.path;
  }

  /// طباعة الملخص المالي حرارياً (Z-Report) بعرض 58mm أو 80mm
  static Future<bool> printFinancialThermalSummary({
    required String companyName,
    required String title,
    required String filterSummary,
    required List<ReportSummaryMetric> metrics,
    required bool isArabic,
  }) async {
    final fonts = await _loadFonts();
    final settings = await PrinterConfigService.loadSettings();
    final isRtl = isArabic;
    final dir = isRtl ? pw.TextDirection.rtl : pw.TextDirection.ltr;
    final paperW = settings.receiptPaperMm.toDouble();
    final estH = (75.0 + metrics.length * 9.5).clamp(100.0, 500.0);
    final format = PdfPageFormat(
      paperW * PdfPageFormat.mm,
      estH * PdfPageFormat.mm,
      marginAll: 3.0 * PdfPageFormat.mm,
    );
    final baseFont = paperW <= 58 ? 7.4 : 8.5;

    final doc = pw.Document(
      theme: pw.ThemeData.withFont(base: fonts.base, bold: fonts.bold),
    );
    doc.addPage(
      pw.Page(
        pageFormat: format,
        textDirection: dir,
        build: (_) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          mainAxisSize: pw.MainAxisSize.min,
          children: [
            pw.Text(
              companyName,
              textDirection: dir,
              textAlign: pw.TextAlign.center,
              style: pw.TextStyle(
                fontSize: baseFont + 2.5,
                fontWeight: pw.FontWeight.bold,
              ),
            ),
            pw.Text(
              title,
              textDirection: dir,
              textAlign: pw.TextAlign.center,
              style: pw.TextStyle(
                fontSize: baseFont + 0.8,
                fontWeight: pw.FontWeight.bold,
              ),
            ),
            pw.Text(
              filterSummary,
              textDirection: dir,
              textAlign: pw.TextAlign.center,
              style: pw.TextStyle(fontSize: baseFont - 0.8),
            ),
            pw.Divider(thickness: 0.7, borderStyle: pw.BorderStyle.dashed),
            for (final m in metrics)
              pw.Padding(
                padding: const pw.EdgeInsets.symmetric(vertical: 2),
                child: pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: isRtl
                      ? [
                          pw.Text(
                            m.value,
                            textDirection: dir,
                            style: pw.TextStyle(
                              fontSize: baseFont,
                              fontWeight: pw.FontWeight.bold,
                            ),
                          ),
                          pw.Flexible(
                            child: pw.Text(
                              m.label,
                              textDirection: dir,
                              style: pw.TextStyle(fontSize: baseFont - 0.2),
                            ),
                          ),
                        ]
                      : [
                          pw.Flexible(
                            child: pw.Text(
                              m.label,
                              style: pw.TextStyle(fontSize: baseFont - 0.2),
                            ),
                          ),
                          pw.Text(
                            m.value,
                            style: pw.TextStyle(
                              fontSize: baseFont,
                              fontWeight: pw.FontWeight.bold,
                            ),
                          ),
                        ],
                ),
              ),
            pw.Divider(thickness: 0.7, borderStyle: pw.BorderStyle.dashed),
            pw.Text(
              DateTime.now().toString().substring(0, 16),
              textAlign: pw.TextAlign.center,
              style: pw.TextStyle(fontSize: 6.5, color: PdfColors.grey700),
            ),
            pw.Text(
              'Onyx Nebras ERP',
              textAlign: pw.TextAlign.center,
              style: pw.TextStyle(fontSize: 6.0, color: PdfColors.grey700),
            ),
          ],
        ),
      ),
    );

    final bytes = await doc.save();
    if (PrinterConfigService.isDesktopPrintPlatform &&
        (settings.receiptPrinterUrl.isNotEmpty ||
            settings.receiptPrinterName.isNotEmpty)) {
      final printers = await PrinterConfigService.listAvailablePrinters();
      final match = printers
          .where((pr) =>
              (settings.receiptPrinterUrl.isNotEmpty &&
                  pr.url == settings.receiptPrinterUrl) ||
              (settings.receiptPrinterName.isNotEmpty &&
                  pr.name == settings.receiptPrinterName))
          .firstOrNull;
      if (match != null) {
        await Printing.directPrintPdf(
          printer: match,
          name: 'financial_z_${_stamp()}',
          format: format,
          onLayout: (_) async => bytes,
        );
        return fonts.supportsArabic;
      }
    }

    await Printing.layoutPdf(
      name: 'financial_z_${_stamp()}',
      format: format,
      onLayout: (_) async => bytes,
    );
    return fonts.supportsArabic;
  }
}
