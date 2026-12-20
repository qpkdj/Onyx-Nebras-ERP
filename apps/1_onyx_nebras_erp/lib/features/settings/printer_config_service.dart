import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import '../../core/local_db/local_database.dart';

class PrinterSettings {
  final String receiptPrinterName;
  final String receiptPrinterUrl;
  final int receiptPaperMm; // 58 أو 80
  final int receiptCopies;
  final bool autoPrintReceipt;
  final String receiptHeader;
  final String receiptFooter;
  final String receiptCurrency;

  final String barcodePrinterName;
  final String barcodePrinterUrl;
  final double labelWidthMm;
  final double labelHeightMm;
  final int barcodeColumns; // 1 إلى 3
  final String barcodeSymbology; // code128 | ean13 | qr
  final bool barcodeShowCompany;
  final bool barcodeShowName;
  final bool barcodeShowPrice;
  final bool barcodeShowCodeText;
  final bool barcodeShowExpiry;

  const PrinterSettings({
    this.receiptPrinterName = '',
    this.receiptPrinterUrl = '',
    this.receiptPaperMm = 80,
    this.receiptCopies = 1,
    this.autoPrintReceipt = false,
    this.receiptHeader = '',
    this.receiptFooter = 'شكراً لتعاملكم معنا',
    this.receiptCurrency = '',
    this.barcodePrinterName = '',
    this.barcodePrinterUrl = '',
    this.labelWidthMm = 50.0,
    this.labelHeightMm = 25.0,
    this.barcodeColumns = 1,
    this.barcodeSymbology = 'code128',
    this.barcodeShowCompany = true,
    this.barcodeShowName = true,
    this.barcodeShowPrice = true,
    this.barcodeShowCodeText = true,
    this.barcodeShowExpiry = false,
  });

  PrinterSettings copyWith({
    String? receiptPrinterName,
    String? receiptPrinterUrl,
    int? receiptPaperMm,
    int? receiptCopies,
    bool? autoPrintReceipt,
    String? receiptHeader,
    String? receiptFooter,
    String? receiptCurrency,
    String? barcodePrinterName,
    String? barcodePrinterUrl,
    double? labelWidthMm,
    double? labelHeightMm,
    int? barcodeColumns,
    String? barcodeSymbology,
    bool? barcodeShowCompany,
    bool? barcodeShowName,
    bool? barcodeShowPrice,
    bool? barcodeShowCodeText,
    bool? barcodeShowExpiry,
  }) {
    return PrinterSettings(
      receiptPrinterName: receiptPrinterName ?? this.receiptPrinterName,
      receiptPrinterUrl: receiptPrinterUrl ?? this.receiptPrinterUrl,
      receiptPaperMm: receiptPaperMm ?? this.receiptPaperMm,
      receiptCopies: receiptCopies ?? this.receiptCopies,
      autoPrintReceipt: autoPrintReceipt ?? this.autoPrintReceipt,
      receiptHeader: receiptHeader ?? this.receiptHeader,
      receiptFooter: receiptFooter ?? this.receiptFooter,
      receiptCurrency: receiptCurrency ?? this.receiptCurrency,
      barcodePrinterName: barcodePrinterName ?? this.barcodePrinterName,
      barcodePrinterUrl: barcodePrinterUrl ?? this.barcodePrinterUrl,
      labelWidthMm: labelWidthMm ?? this.labelWidthMm,
      labelHeightMm: labelHeightMm ?? this.labelHeightMm,
      barcodeColumns: barcodeColumns ?? this.barcodeColumns,
      barcodeSymbology: barcodeSymbology ?? this.barcodeSymbology,
      barcodeShowCompany: barcodeShowCompany ?? this.barcodeShowCompany,
      barcodeShowName: barcodeShowName ?? this.barcodeShowName,
      barcodeShowPrice: barcodeShowPrice ?? this.barcodeShowPrice,
      barcodeShowCodeText: barcodeShowCodeText ?? this.barcodeShowCodeText,
      barcodeShowExpiry: barcodeShowExpiry ?? this.barcodeShowExpiry,
    );
  }

  Map<String, dynamic> toMap() => {
        'receiptPrinterName': receiptPrinterName,
        'receiptPrinterUrl': receiptPrinterUrl,
        'receiptPaperMm': receiptPaperMm,
        'receiptCopies': receiptCopies,
        'autoPrintReceipt': autoPrintReceipt,
        'receiptHeader': receiptHeader,
        'receiptFooter': receiptFooter,
        'receiptCurrency': receiptCurrency,
        'barcodePrinterName': barcodePrinterName,
        'barcodePrinterUrl': barcodePrinterUrl,
        'labelWidthMm': labelWidthMm,
        'labelHeightMm': labelHeightMm,
        'barcodeColumns': barcodeColumns,
        'barcodeSymbology': barcodeSymbology,
        'barcodeShowCompany': barcodeShowCompany,
        'barcodeShowName': barcodeShowName,
        'barcodeShowPrice': barcodeShowPrice,
        'barcodeShowCodeText': barcodeShowCodeText,
        'barcodeShowExpiry': barcodeShowExpiry,
      };

  factory PrinterSettings.fromMap(Map<String, dynamic> m) {
    final rawPaper = (m['receiptPaperMm'] as num?)?.toInt() ?? 80;
    final rawCols = (m['barcodeColumns'] as num?)?.toInt() ?? 1;
    final rawCopies = (m['receiptCopies'] as num?)?.toInt() ?? 1;
    return PrinterSettings(
      receiptPrinterName: m['receiptPrinterName']?.toString() ?? '',
      receiptPrinterUrl: m['receiptPrinterUrl']?.toString() ?? '',
      receiptPaperMm: rawPaper == 58 ? 58 : 80,
      receiptCopies: rawCopies.clamp(1, 5),
      autoPrintReceipt: m['autoPrintReceipt'] == true,
      receiptHeader: m['receiptHeader']?.toString() ?? '',
      receiptFooter: m['receiptFooter']?.toString() ?? 'شكراً لتعاملكم معنا',
      receiptCurrency: m['receiptCurrency']?.toString() ?? '',
      barcodePrinterName: m['barcodePrinterName']?.toString() ?? '',
      barcodePrinterUrl: m['barcodePrinterUrl']?.toString() ?? '',
      labelWidthMm:
          ((m['labelWidthMm'] as num?)?.toDouble() ?? 50.0).clamp(25.0, 110.0),
      labelHeightMm:
          ((m['labelHeightMm'] as num?)?.toDouble() ?? 25.0).clamp(15.0, 100.0),
      barcodeColumns: rawCols.clamp(1, 3),
      barcodeSymbology: m['barcodeSymbology']?.toString() ?? 'code128',
      barcodeShowCompany: m['barcodeShowCompany'] != false,
      barcodeShowName: m['barcodeShowName'] != false,
      barcodeShowPrice: m['barcodeShowPrice'] != false,
      barcodeShowCodeText: m['barcodeShowCodeText'] != false,
      barcodeShowExpiry: m['barcodeShowExpiry'] == true,
    );
  }
}

class BarcodeLabelItem {
  final String id;
  final String name;
  final String barcode;
  final double price;
  final String? expiryDate;
  final int copies;

  const BarcodeLabelItem({
    required this.id,
    required this.name,
    required this.barcode,
    required this.price,
    this.expiryDate,
    this.copies = 1,
  });
}

class ReceiptLineData {
  final String name;
  final double qty;
  final double unitPrice;
  final double lineTotal;

  const ReceiptLineData({
    required this.name,
    required this.qty,
    required this.unitPrice,
    required this.lineTotal,
  });
}

class ReceiptPrintPayload {
  final String companyName;
  final String branchName;
  final String invoiceId;
  final String invoiceDate;
  final String invoiceTypeLabel;
  final String paymentMethodLabel;
  final String partnerName;
  final double totalAmount;
  final List<ReceiptLineData> lines;
  final bool isArabic;

  const ReceiptPrintPayload({
    required this.companyName,
    required this.branchName,
    required this.invoiceId,
    required this.invoiceDate,
    required this.invoiceTypeLabel,
    required this.paymentMethodLabel,
    required this.partnerName,
    required this.totalAmount,
    required this.lines,
    this.isArabic = true,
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

class PrinterConfigService {
  PrinterConfigService._();

  static const String _settingsTable = 'local_app_settings';
  static const String _printerKey = 'printer_settings_v1';

  static bool get isDesktopPrintPlatform =>
      !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

  static Future<void> ensureSettingsTable() async {
    final db = await LocalDatabase.instance.database;
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $_settingsTable (
        key TEXT PRIMARY KEY,
        value TEXT,
        updated_at TEXT
      )
    ''');
  }

  static Future<String?> readLocalSetting(String key) async {
    await ensureSettingsTable();
    final db = await LocalDatabase.instance.database;
    final rows = await db.query(
      _settingsTable,
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first['value']?.toString();
  }

  static Future<void> writeLocalSetting(String key, String value) async {
    await ensureSettingsTable();
    final db = await LocalDatabase.instance.database;
    await db.rawInsert(
      '''
      INSERT OR REPLACE INTO $_settingsTable (key, value, updated_at)
      VALUES (?, ?, ?)
      ''',
      [key, value, DateTime.now().toIso8601String()],
    );
  }

  static Future<PrinterSettings> loadSettings() async {
    try {
      final raw = await readLocalSetting(_printerKey);
      if (raw == null || raw.trim().isEmpty) return const PrinterSettings();
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return PrinterSettings.fromMap(decoded);
      }
      if (decoded is Map) {
        return PrinterSettings.fromMap(Map<String, dynamic>.from(decoded));
      }
    } catch (_) {}
    return const PrinterSettings();
  }

  static Future<void> saveSettings(PrinterSettings settings) async {
    await writeLocalSetting(_printerKey, jsonEncode(settings.toMap()));
  }

  static Future<List<Printer>> listAvailablePrinters() async {
    if (!isDesktopPrintPlatform) return const [];
    try {
      final printers = await Printing.listPrinters();
      return printers.where((p) => p.isAvailable).toList();
    } catch (_) {
      return const [];
    }
  }

  static Future<Printer?> _resolvePrinter(String url, String name) async {
    if (!isDesktopPrintPlatform || (url.isEmpty && name.isEmpty)) return null;
    final printers = await listAvailablePrinters();
    if (url.isNotEmpty) {
      for (final pr in printers) {
        if (pr.url == url) return pr;
      }
    }
    if (name.isNotEmpty) {
      for (final pr in printers) {
        if (pr.name == name) return pr;
      }
    }
    return null;
  }

  /// توليد باركود رقمي فريد بصيغة EAN-13 صالحة (بادئة داخلية 200)
  static String generateEan13Barcode() {
    final ts = DateTime.now().millisecondsSinceEpoch.toString();
    final body9 = ts.length >= 9
        ? ts.substring(ts.length - 9)
        : ts.padLeft(9, '0');
    final first12 = '200$body9';
    final check = computeEan13CheckDigit(first12);
    return '$first12$check';
  }

  static int computeEan13CheckDigit(String first12) {
    var sum = 0;
    for (var i = 0; i < 12; i++) {
      final digit = int.tryParse(first12[i]) ?? 0;
      sum += i.isEven ? digit : digit * 3;
    }
    return (10 - (sum % 10)) % 10;
  }

  static bool isValidEan13(String raw) {
    final code = raw.trim();
    if (!RegExp(r'^\d{12,13}$').hasMatch(code)) return false;
    if (code.length == 12) return true;
    final expected = computeEan13CheckDigit(code.substring(0, 12));
    return int.tryParse(code[12]) == expected;
  }

  static pw.Barcode resolveBarcodeSymbology(String symbology, String data) {
    switch (symbology) {
      case 'qr':
        return pw.Barcode.qrCode();
      case 'ean13':
        return isValidEan13(data) ? pw.Barcode.ean13() : pw.Barcode.code128();
      default:
        return pw.Barcode.code128();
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
        ('/system/fonts/SecArabic.ttf', '/system/fonts/SecArabic-Bold.ttf'),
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

    return _LoadedPdfFonts(
      base: pw.Font.helvetica(),
      bold: pw.Font.helveticaBold(),
      supportsArabic: false,
    );
  }

  static Future<Directory> resolveExportFolder(String folderName) async {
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

    final dir = Directory(p.join(baseDir.path, folderName));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  static Future<void> revealOnWindows(String filePath) async {
    if (kIsWeb || !Platform.isWindows) return;
    try {
      await Process.run('explorer.exe', ['/select,', filePath]);
    } catch (_) {}
  }

  static String _fmtNum(double v) => v.toStringAsFixed(2);
  static String _fmtQty(double v) => v.toStringAsFixed(v % 1 == 0 ? 0 : 2);

  /// توليد PDF لفاتورة حرارية بعرض 58mm أو 80mm وارتفاع محسوب بدقة
  static Future<(Uint8List, PdfPageFormat, bool)> buildThermalReceiptPdf(
    ReceiptPrintPayload payload,
    PrinterSettings settings,
  ) async {
    final fonts = await _loadFonts();
    final isRtl = payload.isArabic;
    final dir = isRtl ? pw.TextDirection.rtl : pw.TextDirection.ltr;
    final paperW = settings.receiptPaperMm.toDouble();
    final extraHeader = settings.receiptHeader.trim().isNotEmpty ? 12.0 : 0.0;
    final extraFooter = settings.receiptFooter.trim().isNotEmpty ? 14.0 : 0.0;
    final estHeightMm =
        (98.0 + extraHeader + extraFooter + payload.lines.length * 13.5)
            .clamp(110.0, 900.0);

    final format = PdfPageFormat(
      paperW * PdfPageFormat.mm,
      estHeightMm * PdfPageFormat.mm,
      marginAll: 3.0 * PdfPageFormat.mm,
    );

    final doc = pw.Document(
      theme: pw.ThemeData.withFont(base: fonts.base, bold: fonts.bold),
    );
    final curr = settings.receiptCurrency.trim().isEmpty
        ? ''
        : ' ${settings.receiptCurrency.trim()}';
    final baseFont = paperW <= 58 ? 7.2 : 8.2;
    final copies = settings.receiptCopies.clamp(1, 5);

    for (var c = 0; c < copies; c++) {
      doc.addPage(
        pw.Page(
          pageFormat: format,
          textDirection: dir,
          build: (_) => pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            mainAxisSize: pw.MainAxisSize.min,
            children: [
              pw.Text(
                payload.companyName,
                textDirection: dir,
                textAlign: pw.TextAlign.center,
                style: pw.TextStyle(
                  fontSize: baseFont + 3.0,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
              if (payload.branchName.trim().isNotEmpty)
                pw.Text(
                  payload.branchName,
                  textDirection: dir,
                  textAlign: pw.TextAlign.center,
                  style: pw.TextStyle(fontSize: baseFont),
                ),
              if (settings.receiptHeader.trim().isNotEmpty)
                pw.Padding(
                  padding: const pw.EdgeInsets.only(top: 2),
                  child: pw.Text(
                    settings.receiptHeader,
                    textDirection: dir,
                    textAlign: pw.TextAlign.center,
                    style: pw.TextStyle(fontSize: baseFont - 0.5),
                  ),
                ),
              pw.SizedBox(height: 4),
              pw.Divider(thickness: 0.7, borderStyle: pw.BorderStyle.dashed),
              _receiptInfoRow(
                isRtl ? 'رقم الفاتورة' : 'Invoice #',
                payload.invoiceId.length > 10
                    ? payload.invoiceId.substring(0, 10)
                    : payload.invoiceId,
                dir,
                baseFont,
              ),
              _receiptInfoRow(
                isRtl ? 'التاريخ' : 'Date',
                payload.invoiceDate,
                dir,
                baseFont,
              ),
              _receiptInfoRow(
                isRtl ? 'النوع' : 'Type',
                payload.invoiceTypeLabel,
                dir,
                baseFont,
              ),
              _receiptInfoRow(
                isRtl ? 'الدفع' : 'Payment',
                payload.paymentMethodLabel,
                dir,
                baseFont,
              ),
              if (payload.partnerName.trim().isNotEmpty)
                _receiptInfoRow(
                  isRtl ? 'العميل/المورد' : 'Partner',
                  payload.partnerName,
                  dir,
                  baseFont,
                ),
              pw.Divider(thickness: 0.7, borderStyle: pw.BorderStyle.dashed),
              pw.Row(
                children: isRtl
                    ? [
                        pw.Expanded(
                          flex: 3,
                          child: pw.Text(
                            'الإجمالي',
                            textDirection: dir,
                            style: pw.TextStyle(
                              fontSize: baseFont,
                              fontWeight: pw.FontWeight.bold,
                            ),
                          ),
                        ),
                        pw.Expanded(
                          flex: 2,
                          child: pw.Text(
                            'كمية×سعر',
                            textDirection: dir,
                            textAlign: pw.TextAlign.center,
                            style: pw.TextStyle(
                              fontSize: baseFont - 0.5,
                              fontWeight: pw.FontWeight.bold,
                            ),
                          ),
                        ),
                        pw.Expanded(
                          flex: 5,
                          child: pw.Text(
                            'الصنف',
                            textDirection: dir,
                            textAlign: pw.TextAlign.right,
                            style: pw.TextStyle(
                              fontSize: baseFont,
                              fontWeight: pw.FontWeight.bold,
                            ),
                          ),
                        ),
                      ]
                    : [
                        pw.Expanded(
                          flex: 5,
                          child: pw.Text(
                            'Item',
                            style: pw.TextStyle(
                              fontSize: baseFont,
                              fontWeight: pw.FontWeight.bold,
                            ),
                          ),
                        ),
                        pw.Expanded(
                          flex: 2,
                          child: pw.Text(
                            'Qty×Price',
                            textAlign: pw.TextAlign.center,
                            style: pw.TextStyle(
                              fontSize: baseFont - 0.5,
                              fontWeight: pw.FontWeight.bold,
                            ),
                          ),
                        ),
                        pw.Expanded(
                          flex: 3,
                          child: pw.Text(
                            'Total',
                            textAlign: pw.TextAlign.right,
                            style: pw.TextStyle(
                              fontSize: baseFont,
                              fontWeight: pw.FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
              ),
              pw.SizedBox(height: 2),
              for (final line in payload.lines) ...[
                pw.Padding(
                  padding: const pw.EdgeInsets.symmetric(vertical: 1.5),
                  child: pw.Row(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: isRtl
                        ? [
                            pw.Expanded(
                              flex: 3,
                              child: pw.Text(
                                _fmtNum(line.lineTotal),
                                style: pw.TextStyle(fontSize: baseFont),
                              ),
                            ),
                            pw.Expanded(
                              flex: 2,
                              child: pw.Text(
                                '${_fmtQty(line.qty)}×${_fmtNum(line.unitPrice)}',
                                textAlign: pw.TextAlign.center,
                                style: pw.TextStyle(fontSize: baseFont - 0.8),
                              ),
                            ),
                            pw.Expanded(
                              flex: 5,
                              child: pw.Text(
                                line.name,
                                textDirection: dir,
                                textAlign: pw.TextAlign.right,
                                style: pw.TextStyle(fontSize: baseFont),
                              ),
                            ),
                          ]
                        : [
                            pw.Expanded(
                              flex: 5,
                              child: pw.Text(
                                line.name,
                                style: pw.TextStyle(fontSize: baseFont),
                              ),
                            ),
                            pw.Expanded(
                              flex: 2,
                              child: pw.Text(
                                '${_fmtQty(line.qty)}×${_fmtNum(line.unitPrice)}',
                                textAlign: pw.TextAlign.center,
                                style: pw.TextStyle(fontSize: baseFont - 0.8),
                              ),
                            ),
                            pw.Expanded(
                              flex: 3,
                              child: pw.Text(
                                _fmtNum(line.lineTotal),
                                textAlign: pw.TextAlign.right,
                                style: pw.TextStyle(fontSize: baseFont),
                              ),
                            ),
                          ],
                  ),
                ),
              ],
              pw.Divider(thickness: 0.9),
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: isRtl
                    ? [
                        pw.Text(
                          '${_fmtNum(payload.totalAmount)}$curr',
                          textDirection: dir,
                          style: pw.TextStyle(
                            fontSize: baseFont + 2.2,
                            fontWeight: pw.FontWeight.bold,
                          ),
                        ),
                        pw.Text(
                          'الإجمالي النهائي',
                          textDirection: dir,
                          style: pw.TextStyle(
                            fontSize: baseFont + 1.2,
                            fontWeight: pw.FontWeight.bold,
                          ),
                        ),
                      ]
                    : [
                        pw.Text(
                          'TOTAL',
                          style: pw.TextStyle(
                            fontSize: baseFont + 1.2,
                            fontWeight: pw.FontWeight.bold,
                          ),
                        ),
                        pw.Text(
                          '${_fmtNum(payload.totalAmount)}$curr',
                          style: pw.TextStyle(
                            fontSize: baseFont + 2.2,
                            fontWeight: pw.FontWeight.bold,
                          ),
                        ),
                      ],
              ),
              pw.SizedBox(height: 6),
              pw.Center(
                child: pw.BarcodeWidget(
                  barcode: pw.Barcode.code128(),
                  data: payload.invoiceId.isEmpty ? 'ONYX' : payload.invoiceId,
                  width: (paperW - 14) * PdfPageFormat.mm,
                  height: 11 * PdfPageFormat.mm,
                  drawText: false,
                ),
              ),
              if (settings.receiptFooter.trim().isNotEmpty) ...[
                pw.SizedBox(height: 5),
                pw.Text(
                  settings.receiptFooter,
                  textDirection: dir,
                  textAlign: pw.TextAlign.center,
                  style: pw.TextStyle(fontSize: baseFont - 0.3),
                ),
              ],
              pw.SizedBox(height: 2),
              pw.Text(
                'Onyx Nebras ERP',
                textAlign: pw.TextAlign.center,
                style: pw.TextStyle(fontSize: 6, color: PdfColors.grey700),
              ),
            ],
          ),
        ),
      );
    }

    return (await doc.save(), format, fonts.supportsArabic);
  }

  static pw.Widget _receiptInfoRow(
    String label,
    String value,
    pw.TextDirection dir,
    double fontSize,
  ) {
    final isRtl = dir == pw.TextDirection.rtl;
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 0.7),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: isRtl
            ? [
                pw.Flexible(
                  child: pw.Text(
                    value,
                    textDirection: dir,
                    style: pw.TextStyle(fontSize: fontSize - 0.2),
                  ),
                ),
                pw.SizedBox(width: 4),
                pw.Text(
                  label,
                  textDirection: dir,
                  style: pw.TextStyle(
                    fontSize: fontSize - 0.2,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
              ]
            : [
                pw.Text(
                  label,
                  style: pw.TextStyle(
                    fontSize: fontSize - 0.2,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
                pw.SizedBox(width: 4),
                pw.Flexible(
                  child: pw.Text(
                    value,
                    style: pw.TextStyle(fontSize: fontSize - 0.2),
                  ),
                ),
              ],
      ),
    );
  }

  /// طباعة فاتورة مباشرة للطابعة المختارة على سطح المكتب أو فتح معاينة الطباعة
  static Future<bool> printThermalReceipt(
    ReceiptPrintPayload payload, {
    PrinterSettings? settingsOverride,
    bool forcePreview = false,
  }) async {
    final settings = settingsOverride ?? await loadSettings();
    final built = await buildThermalReceiptPdf(payload, settings);

    if (!forcePreview && isDesktopPrintPlatform) {
      final printer = await _resolvePrinter(
        settings.receiptPrinterUrl,
        settings.receiptPrinterName,
      );
      if (printer != null) {
        await Printing.directPrintPdf(
          printer: printer,
          name: 'receipt_${payload.invoiceId}',
          format: built.$2,
          onLayout: (_) async => built.$1,
        );
        return built.$3;
      }
    }

    await Printing.layoutPdf(
      name: 'receipt_${payload.invoiceId}',
      format: built.$2,
      onLayout: (_) async => built.$1,
    );
    return built.$3;
  }

  /// قراءة فاتورة من SQLite وطباعتها فوراً (تُستدعى من PosScreen)
  static Future<void> printInvoiceFromDb({
    required String invoiceId,
    required String companyName,
    bool isArabic = true,
    bool forcePreview = false,
  }) async {
    final db = await LocalDatabase.instance.database;
    final invRows = await db.rawQuery(
      '''
      SELECT inv.*,
             p.name_ar AS partner_name_ar, p.name_en AS partner_name_en,
             b.name_ar AS branch_name_ar, b.name_en AS branch_name_en
      FROM invoices inv
      LEFT JOIN partners p ON p.id = inv.partner_id
      LEFT JOIN branches b ON b.id = inv.branch_id
      WHERE inv.id = ?
      LIMIT 1
      ''',
      [invoiceId],
    );
    if (invRows.isEmpty) return;
    final inv = invRows.first;

    final lineRows = await db.rawQuery(
      '''
      SELECT ii.*, i.name_ar AS item_name_ar, i.name_en AS item_name_en
      FROM invoice_items ii
      LEFT JOIN items i ON i.id = ii.item_id
      WHERE ii.invoice_id = ?
      ''',
      [invoiceId],
    );

    String pick(String? ar, String? en) {
      if (isArabic) {
        return (ar != null && ar.trim().isNotEmpty) ? ar : (en ?? '');
      }
      return (en != null && en.trim().isNotEmpty) ? en : (ar ?? '');
    }

    String typeLabel(String t) {
      switch (t) {
        case 'sale':
          return isArabic ? 'مبيعات' : 'Sale';
        case 'purchase':
          return isArabic ? 'مشتريات' : 'Purchase';
        case 'stock_in':
          return isArabic ? 'توريد' : 'Stock In';
        case 'stock_out':
          return isArabic ? 'صرف' : 'Stock Out';
        default:
          return t;
      }
    }

    String payLabel(String pay) {
      switch (pay) {
        case 'cash':
          return isArabic ? 'كاش' : 'Cash';
        case 'credit':
          return isArabic ? 'آجل' : 'Credit';
        case 'visa':
          return isArabic ? 'فيزا' : 'Visa';
        case 'mastercard':
          return isArabic ? 'ماستركارد' : 'Mastercard';
        default:
          return pay;
      }
    }

    final rawDate = inv['invoice_date']?.toString() ?? '';
    final cleanDate = rawDate.length >= 16
        ? rawDate.substring(0, 16).replaceFirst('T', ' ')
        : rawDate;

    final payload = ReceiptPrintPayload(
      companyName: companyName,
      branchName: pick(
        inv['branch_name_ar'] as String?,
        inv['branch_name_en'] as String?,
      ),
      invoiceId: invoiceId,
      invoiceDate: cleanDate,
      invoiceTypeLabel: typeLabel(inv['invoice_type']?.toString() ?? 'sale'),
      paymentMethodLabel: payLabel(inv['payment_method']?.toString() ?? 'cash'),
      partnerName: pick(
        inv['partner_name_ar'] as String?,
        inv['partner_name_en'] as String?,
      ),
      totalAmount: (inv['total_amount'] as num?)?.toDouble() ?? 0.0,
      isArabic: isArabic,
      lines: lineRows
          .map(
            (l) => ReceiptLineData(
              name: pick(
                l['item_name_ar'] as String?,
                l['item_name_en'] as String?,
              ),
              qty: (l['qty'] as num?)?.toDouble() ?? 0,
              unitPrice: (l['unit_price'] as num?)?.toDouble() ?? 0,
              lineTotal: (l['line_total'] as num?)?.toDouble() ?? 0,
            ),
          )
          .toList(),
    );

    await printThermalReceipt(payload, forcePreview: forcePreview);
  }

  /// توليد PDF لملصقات الباركود بأبعاد مخصصة وعدد أعمدة من 1 إلى 3
  static Future<(Uint8List, PdfPageFormat, bool)> buildBarcodeLabelsPdf({
    required List<BarcodeLabelItem> items,
    required PrinterSettings settings,
    required String companyName,
    required bool isArabic,
  }) async {
    final fonts = await _loadFonts();
    final dir = isArabic ? pw.TextDirection.rtl : pw.TextDirection.ltr;
    final cols = settings.barcodeColumns.clamp(1, 3);
    const gapMm = 2.0;
    final labelW = settings.labelWidthMm;
    final labelH = settings.labelHeightMm;
    final pageW = labelW * cols + (cols - 1) * gapMm;

    final format = PdfPageFormat(
      pageW * PdfPageFormat.mm,
      labelH * PdfPageFormat.mm,
      marginAll: 0,
    );

    final expanded = <BarcodeLabelItem>[];
    for (final it in items) {
      final count = it.copies.clamp(1, 500);
      for (var i = 0; i < count; i++) {
        expanded.add(it);
      }
    }

    final doc = pw.Document(
      theme: pw.ThemeData.withFont(base: fonts.base, bold: fonts.bold),
    );
    final curr = settings.receiptCurrency.trim().isEmpty
        ? ''
        : ' ${settings.receiptCurrency.trim()}';
    final isQr = settings.barcodeSymbology == 'qr';
    final barcodeHeightMm =
        (labelH * (isQr ? 0.44 : 0.36)).clamp(7.0, 22.0);
    final smallFont = (labelH * 0.21).clamp(5.2, 7.6);
    final nameFont = (labelH * 0.24).clamp(5.8, 8.8);
    final priceFont = (labelH * 0.27).clamp(6.4, 9.6);

    for (var idx = 0; idx < expanded.length; idx += cols) {
      final rowItems = <BarcodeLabelItem?>[];
      for (var c = 0; c < cols; c++) {
        rowItems.add(idx + c < expanded.length ? expanded[idx + c] : null);
      }

      doc.addPage(
        pw.Page(
          pageFormat: format,
          textDirection: dir,
          build: (_) => pw.Row(
            children: [
              for (var c = 0; c < cols; c++) ...[
                if (c > 0) pw.SizedBox(width: gapMm * PdfPageFormat.mm),
                pw.Expanded(
                  child: rowItems[c] == null
                      ? pw.SizedBox.shrink()
                      : pw.Container(
                          padding: const pw.EdgeInsets.symmetric(
                            horizontal: 2.0 * PdfPageFormat.mm,
                            vertical: 1.2 * PdfPageFormat.mm,
                          ),
                          child: pw.Column(
                            mainAxisAlignment: pw.MainAxisAlignment.center,
                            crossAxisAlignment: pw.CrossAxisAlignment.center,
                            children: [
                              if (settings.barcodeShowCompany &&
                                  companyName.trim().isNotEmpty)
                                pw.Text(
                                  companyName,
                                  textDirection: dir,
                                  maxLines: 1,
                                  style: pw.TextStyle(
                                    fontSize: smallFont,
                                    color: PdfColors.grey800,
                                  ),
                                ),
                              if (settings.barcodeShowName)
                                pw.Text(
                                  rowItems[c]!.name,
                                  textDirection: dir,
                                  maxLines: 1,
                                  textAlign: pw.TextAlign.center,
                                  style: pw.TextStyle(
                                    fontSize: nameFont,
                                    fontWeight: pw.FontWeight.bold,
                                  ),
                                ),
                              pw.SizedBox(height: 0.8 * PdfPageFormat.mm),
                              pw.BarcodeWidget(
                                barcode: resolveBarcodeSymbology(
                                  settings.barcodeSymbology,
                                  rowItems[c]!.barcode,
                                ),
                                data: rowItems[c]!.barcode.trim(),
                                width: isQr
                                    ? barcodeHeightMm * PdfPageFormat.mm
                                    : (labelW - 6) * PdfPageFormat.mm,
                                height: barcodeHeightMm * PdfPageFormat.mm,
                                drawText: settings.barcodeShowCodeText && !isQr,
                                textStyle: pw.TextStyle(
                                  fontSize: (smallFont - 0.3).clamp(4.8, 7.0),
                                ),
                              ),
                              if (settings.barcodeShowPrice ||
                                  (settings.barcodeShowExpiry &&
                                      (rowItems[c]!.expiryDate?.isNotEmpty ??
                                          false)))
                                pw.Padding(
                                  padding: const pw.EdgeInsets.only(top: 1),
                                  child: pw.Row(
                                    mainAxisAlignment:
                                        pw.MainAxisAlignment.center,
                                    children: [
                                      if (settings.barcodeShowPrice)
                                        pw.Text(
                                          '${_fmtNum(rowItems[c]!.price)}$curr',
                                          textDirection: dir,
                                          style: pw.TextStyle(
                                            fontSize: priceFont,
                                            fontWeight: pw.FontWeight.bold,
                                          ),
                                        ),
                                      if (settings.barcodeShowPrice &&
                                          settings.barcodeShowExpiry &&
                                          (rowItems[c]!.expiryDate?.isNotEmpty ??
                                              false))
                                        pw.SizedBox(width: 4),
                                      if (settings.barcodeShowExpiry &&
                                          (rowItems[c]!.expiryDate?.isNotEmpty ??
                                              false))
                                        pw.Text(
                                          'EXP:${rowItems[c]!.expiryDate}',
                                          style: pw.TextStyle(
                                            fontSize: smallFont - 0.5,
                                            color: PdfColors.grey800,
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ),
                ),
              ],
            ],
          ),
        ),
      );
    }

    return (await doc.save(), format, fonts.supportsArabic);
  }

  static Future<bool> printBarcodeLabels({
    required List<BarcodeLabelItem> items,
    required PrinterSettings settings,
    required String companyName,
    required bool isArabic,
    bool forcePreview = false,
  }) async {
    final built = await buildBarcodeLabelsPdf(
      items: items,
      settings: settings,
      companyName: companyName,
      isArabic: isArabic,
    );

    if (!forcePreview && isDesktopPrintPlatform) {
      final printer = await _resolvePrinter(
        settings.barcodePrinterUrl,
        settings.barcodePrinterName,
      );
      if (printer != null) {
        await Printing.directPrintPdf(
          printer: printer,
          name: 'barcodes_${DateTime.now().millisecondsSinceEpoch}',
          format: built.$2,
          onLayout: (_) async => built.$1,
        );
        return built.$3;
      }
    }

    await Printing.layoutPdf(
      name: 'barcodes_${DateTime.now().millisecondsSinceEpoch}',
      format: built.$2,
      onLayout: (_) async => built.$1,
    );
    return built.$3;
  }

  static Future<String> saveAndShareBarcodePdf({
    required List<BarcodeLabelItem> items,
    required PrinterSettings settings,
    required String companyName,
    required bool isArabic,
  }) async {
    final built = await buildBarcodeLabelsPdf(
      items: items,
      settings: settings,
      companyName: companyName,
      isArabic: isArabic,
    );
    final now = DateTime.now();
    final name =
        'onyx_barcodes_${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}${now.second.toString().padLeft(2, '0')}.pdf';
    final dir = await resolveExportFolder('OnyxNebrasBarcodes');
    final file = File(p.join(dir.path, name));
    await file.writeAsBytes(built.$1, flush: true);

    if (!kIsWeb && Platform.isWindows) {
      await revealOnWindows(file.path);
    } else if (!kIsWeb && Platform.isAndroid) {
      await Printing.sharePdf(bytes: built.$1, filename: name);
    }
    return file.path;
  }
}
