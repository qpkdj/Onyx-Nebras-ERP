import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

class ReportExportPayload {
  final String modeKey;
  final String reportTitle;
  final String companyName;
  final String dateRangeLabel;
  final String branchLabel;
  final bool isArabic;
  final bool landscape;
  final List<MapEntry<String, String>> summaryItems;
  final List<String> headers;
  final List<List<String>> rows;
  final List<double>? columnFlex;

  const ReportExportPayload({
    required this.modeKey,
    required this.reportTitle,
    required this.companyName,
    required this.dateRangeLabel,
    required this.branchLabel,
    required this.isArabic,
    required this.headers,
    required this.rows,
    this.summaryItems = const [],
    this.landscape = true,
    this.columnFlex,
  });
}

class ExportResult {
  final String? filePath;
  final bool usedArabicFont;

  const ExportResult({
    this.filePath,
    this.usedArabicFont = true,
  });
}

class _LoadedPdfFonts {
  final pw.Font base;
  final pw.Font bold;
  final bool supportsArabic;

  const _LoadedPdfFonts({
    required this.base,
    required this.bold,
    required this.supportsArabic,
  });
}

class ReportExporter {
  ReportExporter._();

  static final PdfColor _headerBg = PdfColor.fromInt(0xFF18222C);
  static final PdfColor _accentColor = PdfColor.fromInt(0xFFB45309);
  static final PdfColor _zebraBg = PdfColor.fromInt(0xFFF3F6F9);
  static final PdfColor _cardBg = PdfColor.fromInt(0xFFF8FAFC);
  static final PdfColor _borderColor = PdfColor.fromInt(0xFFCBD5E1);
  static final PdfColor _mutedText = PdfColor.fromInt(0xFF475569);

  static String _buildFileName(String modeKey, String extension) {
    final now = DateTime.now();
    final stamp =
        '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_'
        '${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}${now.second.toString().padLeft(2, '0')}';
    final safeMode = modeKey.replaceAll(RegExp(r'[^a-zA-Z0-9_]'), '_');
    return 'onyx_report_${safeMode}_$stamp.$extension';
  }

  static String _escapeCsvCell(String value) {
    final escaped = value.replaceAll('"', '""');
    return '"$escaped"';
  }

  /// بناء نص CSV مع الترويسة والملخص وجدول البيانات
  static String buildCsvString(ReportExportPayload payload) {
    final buf = StringBuffer();

    buf.writeln(
      [_escapeCsvCell(payload.companyName), _escapeCsvCell(payload.reportTitle)]
          .join(','),
    );
    buf.writeln(
      [
        _escapeCsvCell(payload.isArabic ? 'الفترة' : 'Date Range'),
        _escapeCsvCell(payload.dateRangeLabel),
        _escapeCsvCell(payload.isArabic ? 'الفرع' : 'Branch'),
        _escapeCsvCell(payload.branchLabel),
      ].join(','),
    );

    if (payload.summaryItems.isNotEmpty) {
      buf.writeln();
      for (final item in payload.summaryItems) {
        buf.writeln(
          [_escapeCsvCell(item.key), _escapeCsvCell(item.value)].join(','),
        );
      }
    }

    buf.writeln();
    buf.writeln(payload.headers.map(_escapeCsvCell).join(','));
    for (final row in payload.rows) {
      buf.writeln(row.map(_escapeCsvCell).join(','));
    }

    return buf.toString();
  }

  /// حفظ ملف CSV بترميز UTF-8 BOM (متوافق مع Microsoft Excel للعربية)
  static Future<ExportResult> saveCsvFile(ReportExportPayload payload) async {
    final csvText = buildCsvString(payload);
    final bomBytes = <int>[0xEF, 0xBB, 0xBF, ...utf8.encode(csvText)];
    final fileName = _buildFileName(payload.modeKey, 'csv');
    final file = await _saveBytesToExportDir(fileName, Uint8List.fromList(bomBytes));
    await _revealOnDesktop(file.path);
    return ExportResult(filePath: file.path);
  }

  /// معاينة/طباعة/حفظ PDF عبر نافذة النظام (Windows & Android)
  static Future<ExportResult> previewAndPrintPdf(
    ReportExportPayload payload,
  ) async {
    final built = await _buildPdfBytes(payload);
    final pageFormat =
        payload.landscape ? PdfPageFormat.a4.landscape : PdfPageFormat.a4;
    final fileName = _buildFileName(payload.modeKey, 'pdf');

    await Printing.layoutPdf(
      name: fileName,
      format: pageFormat,
      onLayout: (_) async => built.$1,
    );

    return ExportResult(usedArabicFont: built.$2);
  }

  /// حفظ ملف PDF فعلي على الجهاز + مشاركته تلقائياً على Android أو تحديده في المجلد على Windows
  static Future<ExportResult> saveAndSharePdf(
    ReportExportPayload payload,
  ) async {
    final built = await _buildPdfBytes(payload);
    final fileName = _buildFileName(payload.modeKey, 'pdf');
    final file = await _saveBytesToExportDir(fileName, built.$1);

    if (!kIsWeb && Platform.isWindows) {
      await _revealOnDesktop(file.path);
    } else if (!kIsWeb && Platform.isAndroid) {
      await Printing.sharePdf(bytes: built.$1, filename: fileName);
    }

    return ExportResult(
      filePath: file.path,
      usedArabicFont: built.$2,
    );
  }

  static Future<Directory> _resolveExportDirectory() async {
    Directory? baseDir;
    if (!kIsWeb && Platform.isWindows) {
      try {
        baseDir = await getDownloadsDirectory();
      } catch (_) {}
      baseDir ??= await getApplicationDocumentsDirectory();
    } else if (!kIsWeb && Platform.isAndroid) {
      try {
        baseDir = await getDownloadsDirectory();
      } catch (_) {}
      try {
        baseDir ??= await getExternalStorageDirectory();
      } catch (_) {}
      baseDir ??= await getApplicationDocumentsDirectory();
    } else {
      baseDir = await getApplicationDocumentsDirectory();
    }

    final exportDir = Directory(p.join(baseDir.path, 'OnyxNebrasReports'));
    if (!await exportDir.exists()) {
      await exportDir.create(recursive: true);
    }
    return exportDir;
  }

  static Future<File> _saveBytesToExportDir(
    String fileName,
    Uint8List bytes,
  ) async {
    final dir = await _resolveExportDirectory();
    final file = File(p.join(dir.path, fileName));
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  static Future<void> _revealOnDesktop(String filePath) async {
    if (kIsWeb || !Platform.isWindows) return;
    try {
      await Process.run('explorer.exe', ['/select,', filePath]);
    } catch (_) {
      // تجاهل أي خطأ عند فتح المستكشف مع بقاء الملف محفوظاً بنجاح
    }
  }

  static Future<pw.Font?> _tryLoadAssetFont(String assetPath) async {
    try {
      final data = await rootBundle.load(assetPath);
      return pw.Font.ttf(data);
    } catch (_) {
      return null;
    }
  }

  static Future<pw.Font?> _tryLoadDiskFont(String filePath) async {
    try {
      final file = File(filePath);
      if (!await file.exists()) return null;
      final bytes = await file.readAsBytes();
      return pw.Font.ttf(ByteData.sublistView(bytes));
    } catch (_) {
      return null;
    }
  }

  static Future<_LoadedPdfFonts> _loadFonts() async {
    // 1. الأولوية للخطوط المدمجة في assets/fonts إن وُجدت
    final bundledRegular =
        await _tryLoadAssetFont('assets/fonts/Cairo-Regular.ttf');
    if (bundledRegular != null) {
      final bundledBold =
          await _tryLoadAssetFont('assets/fonts/Cairo-Bold.ttf');
      return _LoadedPdfFonts(
        base: bundledRegular,
        bold: bundledBold ?? bundledRegular,
        supportsArabic: true,
      );
    }

    // 2. خطوط النظام العربية المدمجة في Windows
    if (!kIsWeb && Platform.isWindows) {
      const winPairs = <(String, String)>[
        (r'C:\Windows\Fonts\tahoma.ttf', r'C:\Windows\Fonts\tahomabd.ttf'),
        (r'C:\Windows\Fonts\arial.ttf', r'C:\Windows\Fonts\arialbd.ttf'),
        (r'C:\Windows\Fonts\segoeui.ttf', r'C:\Windows\Fonts\segoeuib.ttf'),
      ];
      for (final pair in winPairs) {
        final reg = await _tryLoadDiskFont(pair.$1);
        if (reg != null) {
          final bold = await _tryLoadDiskFont(pair.$2);
          return _LoadedPdfFonts(
            base: reg,
            bold: bold ?? reg,
            supportsArabic: true,
          );
        }
      }
    }

    // 3. خطوط النظام العربية المدمجة في Android
    if (!kIsWeb && Platform.isAndroid) {
      const androidPairs = <(String, String)>[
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
        (
          '/system/fonts/SecArabic.ttf',
          '/system/fonts/SecArabic-Bold.ttf'
        ),
      ];
      for (final pair in androidPairs) {
        final reg = await _tryLoadDiskFont(pair.$1);
        if (reg != null) {
          final bold = await _tryLoadDiskFont(pair.$2);
          return _LoadedPdfFonts(
            base: reg,
            bold: bold ?? reg,
            supportsArabic: true,
          );
        }
      }
    }

    // 4. خط احتياطي (لاتيني فقط) لمنع تعطل التوليد
    return _LoadedPdfFonts(
      base: pw.Font.helvetica(),
      bold: pw.Font.helveticaBold(),
      supportsArabic: false,
    );
  }

  static Future<(Uint8List, bool)> _buildPdfBytes(
    ReportExportPayload payload,
  ) async {
    final fonts = await _loadFonts();
    final isRtl = payload.isArabic;
    final dir = isRtl ? pw.TextDirection.rtl : pw.TextDirection.ltr;
    final textAlign = isRtl ? pw.TextAlign.right : pw.TextAlign.left;
    final pageFormat =
        payload.landscape ? PdfPageFormat.a4.landscape : PdfPageFormat.a4;

    final now = DateTime.now();
    final generatedAt =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')} '
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';

    final doc = pw.Document(
      theme: pw.ThemeData.withFont(base: fonts.base, bold: fonts.bold),
    );

    final colCount = payload.headers.length;
    final rawFlex = (payload.columnFlex != null &&
            payload.columnFlex!.length == colCount)
        ? payload.columnFlex!
        : List<double>.filled(colCount, 1.0);

    // عكس ترتيب الأعمدة في وضع RTL لأن pw.Table يرسم الأعمدة من اليسار إلى اليمين
    final displayHeaders =
        isRtl ? payload.headers.reversed.toList() : payload.headers;
    final displayFlex = isRtl ? rawFlex.reversed.toList() : rawFlex;

    final columnWidths = <int, pw.TableColumnWidth>{
      for (var i = 0; i < displayFlex.length; i++)
        i: pw.FlexColumnWidth(displayFlex[i]),
    };

    pw.Widget buildCell(
      String text, {
      required bool isHeader,
    }) {
      return pw.Container(
        padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 5),
        alignment:
            isRtl ? pw.Alignment.centerRight : pw.Alignment.centerLeft,
        child: pw.Text(
          text,
          textDirection: dir,
          textAlign: textAlign,
          style: pw.TextStyle(
            fontSize: isHeader ? 8.5 : 8,
            fontWeight:
                isHeader ? pw.FontWeight.bold : pw.FontWeight.normal,
            color: isHeader ? PdfColors.white : PdfColors.black,
          ),
        ),
      );
    }

    final tableRows = <pw.TableRow>[
      pw.TableRow(
        decoration: pw.BoxDecoration(color: _headerBg),
        children: displayHeaders
            .map((h) => buildCell(h, isHeader: true))
            .toList(),
      ),
      for (var rIdx = 0; rIdx < payload.rows.length; rIdx++)
        pw.TableRow(
          decoration: rIdx.isOdd
              ? pw.BoxDecoration(color: _zebraBg)
              : const pw.BoxDecoration(),
          children: (isRtl
                  ? payload.rows[rIdx].reversed.toList()
                  : payload.rows[rIdx])
              .map((cell) => buildCell(cell, isHeader: false))
              .toList(),
        ),
    ];

    doc.addPage(
      pw.MultiPage(
        pageFormat: pageFormat,
        margin: const pw.EdgeInsets.all(22),
        textDirection: dir,
        header: (ctx) => pw.Container(
          margin: const pw.EdgeInsets.only(bottom: 10),
          padding: const pw.EdgeInsets.only(bottom: 8),
          decoration: pw.BoxDecoration(
            border: pw.Border(
              bottom: pw.BorderSide(color: _accentColor, width: 1.5),
            ),
          ),
          child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Column(
                crossAxisAlignment: isRtl
                    ? pw.CrossAxisAlignment.end
                    : pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    payload.companyName,
                    textDirection: dir,
                    style: pw.TextStyle(
                      fontSize: 13,
                      fontWeight: pw.FontWeight.bold,
                      color: _headerBg,
                    ),
                  ),
                  pw.SizedBox(height: 2),
                  pw.Text(
                    payload.reportTitle,
                    textDirection: dir,
                    style: pw.TextStyle(
                      fontSize: 11,
                      fontWeight: pw.FontWeight.bold,
                      color: _accentColor,
                    ),
                  ),
                ],
              ),
              pw.Column(
                crossAxisAlignment: isRtl
                    ? pw.CrossAxisAlignment.start
                    : pw.CrossAxisAlignment.end,
                children: [
                  pw.Text(
                    '${isRtl ? 'الفترة' : 'Period'}: ${payload.dateRangeLabel}',
                    textDirection: dir,
                    style: pw.TextStyle(fontSize: 8.5, color: _mutedText),
                  ),
                  pw.Text(
                    '${isRtl ? 'الفرع' : 'Branch'}: ${payload.branchLabel}',
                    textDirection: dir,
                    style: pw.TextStyle(fontSize: 8.5, color: _mutedText),
                  ),
                  pw.Text(
                    '${isRtl ? 'تاريخ التصدير' : 'Exported'}: $generatedAt',
                    textDirection: dir,
                    style: pw.TextStyle(fontSize: 8, color: _mutedText),
                  ),
                ],
              ),
            ],
          ),
        ),
        footer: (ctx) => pw.Container(
          margin: const pw.EdgeInsets.only(top: 8),
          padding: const pw.EdgeInsets.only(top: 4),
          decoration: pw.BoxDecoration(
            border: pw.Border(
              top: pw.BorderSide(color: _borderColor, width: 0.5),
            ),
          ),
          child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text(
                isRtl ? 'أونكس نبراس ERP' : 'Onyx Nebras ERP',
                textDirection: dir,
                style: pw.TextStyle(fontSize: 7.5, color: _mutedText),
              ),
              pw.Text(
                '${ctx.pageNumber} / ${ctx.pagesCount}',
                style: pw.TextStyle(fontSize: 8, color: _mutedText),
              ),
            ],
          ),
        ),
        build: (ctx) => [
          if (payload.summaryItems.isNotEmpty) ...[
            pw.Wrap(
              spacing: 8,
              runSpacing: 6,
              children: payload.summaryItems
                  .map(
                    (entry) => pw.Container(
                      padding: const pw.EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: pw.BoxDecoration(
                        color: _cardBg,
                        border: pw.Border.all(color: _borderColor, width: 0.6),
                        borderRadius: const pw.BorderRadius.all(
                          pw.Radius.circular(4),
                        ),
                      ),
                      child: pw.Column(
                        crossAxisAlignment: isRtl
                            ? pw.CrossAxisAlignment.end
                            : pw.CrossAxisAlignment.start,
                        children: [
                          pw.Text(
                            entry.key,
                            textDirection: dir,
                            style: pw.TextStyle(
                              fontSize: 7.5,
                              color: _mutedText,
                            ),
                          ),
                          pw.SizedBox(height: 2),
                          pw.Text(
                            entry.value,
                            textDirection: dir,
                            style: pw.TextStyle(
                              fontSize: 10,
                              fontWeight: pw.FontWeight.bold,
                              color: _headerBg,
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
          if (payload.rows.isEmpty)
            pw.Container(
              padding: const pw.EdgeInsets.all(20),
              alignment: pw.Alignment.center,
              child: pw.Text(
                isRtl ? 'لا توجد صفوف للعرض' : 'No rows to display',
                textDirection: dir,
                style: pw.TextStyle(fontSize: 10, color: _mutedText),
              ),
            )
          else
            pw.Table(
              border: pw.TableBorder.all(color: _borderColor, width: 0.5),
              columnWidths: columnWidths,
              children: tableRows,
            ),
        ],
      ),
    );

    final bytes = await doc.save();
    return (bytes, fonts.supportsArabic);
  }
}
