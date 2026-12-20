import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import '../settings/printer_config_service.dart';

class VoucherPrintData {
  final String id;
  final String voucherType; // receipt | payment
  final String partnerName;
  final String partnerRole; // customer | supplier | both
  final String partnerPhone;
  final double amount;
  final double balanceBefore;
  final double balanceAfter;
  final String paymentMethod; // cash | visa | mastercard | transfer
  final String refNo;
  final String notes;
  final String voucherDate;
  final String currency;
  final String companyName;
  final bool isArabic;

  const VoucherPrintData({
    required this.id,
    required this.voucherType,
    required this.partnerName,
    required this.partnerRole,
    this.partnerPhone = '',
    required this.amount,
    required this.balanceBefore,
    required this.balanceAfter,
    required this.paymentMethod,
    this.refNo = '',
    this.notes = '',
    required this.voucherDate,
    this.currency = '',
    required this.companyName,
    this.isArabic = true,
  });
}

class _VoucherPdfFonts {
  final pw.Font base;
  final pw.Font bold;
  final bool supportsArabic;

  const _VoucherPdfFonts({
    required this.base,
    required this.bold,
    required this.supportsArabic,
  });
}

class VoucherPrintService {
  VoucherPrintService._();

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

  static Future<_VoucherPdfFonts> _loadFonts() async {
    final cairo = await _tryAsset('assets/fonts/Cairo-Regular.ttf');
    if (cairo != null) {
      final cairoBold = await _tryAsset('assets/fonts/Cairo-Bold.ttf');
      return _VoucherPdfFonts(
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
          return _VoucherPdfFonts(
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
          return _VoucherPdfFonts(
            base: reg,
            bold: bold ?? reg,
            supportsArabic: true,
          );
        }
      }
    }

    return _VoucherPdfFonts(
      base: pw.Font.helvetica(),
      bold: pw.Font.helveticaBold(),
      supportsArabic: false,
    );
  }

  static String _fmtMoney(double v, String currency) {
    final s = v.toStringAsFixed(2);
    return currency.trim().isEmpty ? s : '$s ${currency.trim()}';
  }

  static String _payLabel(String method, bool isAr) {
    switch (method.toLowerCase()) {
      case 'cash':
        return isAr ? 'نقداً (كاش)' : 'Cash';
      case 'visa':
        return isAr ? 'فيزا (Visa)' : 'Visa';
      case 'mastercard':
        return isAr ? 'ماستركارد' : 'Mastercard';
      case 'transfer':
        return isAr ? 'حوالة / تحويل بنكي' : 'Bank Transfer';
      default:
        return method;
    }
  }

  static String _stamp() {
    final n = DateTime.now();
    return '${n.year}${n.month.toString().padLeft(2, '0')}${n.day.toString().padLeft(2, '0')}_'
        '${n.hour.toString().padLeft(2, '0')}${n.minute.toString().padLeft(2, '0')}${n.second.toString().padLeft(2, '0')}';
  }

  static Printer? _findPrinter(
    List<Printer> printers,
    PrinterSettings settings,
  ) {
    for (final pr in printers) {
      if (settings.receiptPrinterUrl.isNotEmpty &&
          pr.url == settings.receiptPrinterUrl) {
        return pr;
      }
    }
    for (final pr in printers) {
      if (settings.receiptPrinterName.isNotEmpty &&
          pr.name == settings.receiptPrinterName) {
        return pr;
      }
    }
    return null;
  }

  static pw.Widget _kvRow(
    String label,
    String value, {
    required bool isRtl,
    required pw.TextDirection dir,
    required double fontSize,
    bool boldValue = false,
  }) {
    final lbl = pw.Flexible(
      child: pw.Text(
        label,
        textDirection: dir,
        style: pw.TextStyle(fontSize: fontSize - 0.3, color: PdfColors.grey900),
      ),
    );
    final val = pw.Text(
      value,
      textDirection: dir,
      style: pw.TextStyle(
        fontSize: boldValue ? fontSize + 0.4 : fontSize,
        fontWeight: boldValue ? pw.FontWeight.bold : pw.FontWeight.normal,
      ),
    );
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 2),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: isRtl ? [val, lbl] : [lbl, val],
      ),
    );
  }

  static Future<(Uint8List, PdfPageFormat, bool)> buildVoucherPdf(
    VoucherPrintData data, {
    PrinterSettings? settings,
  }) async {
    final cfg = settings ?? await PrinterConfigService.loadSettings();
    final fonts = await _loadFonts();
    final isRtl = data.isArabic;
    final dir = isRtl ? pw.TextDirection.rtl : pw.TextDirection.ltr;
    final paperW = cfg.receiptPaperMm.toDouble();
    final baseFont = paperW <= 58 ? 7.4 : 8.5;
    final isReceipt = data.voucherType == 'receipt';
    final title = isReceipt
        ? (isRtl ? 'سند قبض' : 'RECEIPT VOUCHER')
        : (isRtl ? 'سند صرف' : 'PAYMENT VOUCHER');
    final partnerLbl = data.partnerRole == 'supplier'
        ? (isRtl ? 'المورد' : 'Supplier')
        : (data.partnerRole == 'both'
            ? (isRtl ? 'الطرف' : 'Partner')
            : (isRtl ? 'العميل' : 'Customer'));
    final shortId =
        data.id.length > 10 ? data.id.substring(0, 10) : data.id;
    final dateText = data.voucherDate.length >= 16
        ? data.voucherDate.substring(0, 16).replaceFirst('T', ' ')
        : data.voucherDate;
    final currency =
        data.currency.trim().isNotEmpty ? data.currency : cfg.receiptCurrency;

    final estH = (118.0 +
            (data.refNo.isNotEmpty ? 7.0 : 0.0) +
            (data.notes.isNotEmpty ? 12.0 : 0.0))
        .clamp(115.0, 260.0);
    final format = PdfPageFormat(
      paperW * PdfPageFormat.mm,
      estH * PdfPageFormat.mm,
      marginAll: 3.0 * PdfPageFormat.mm,
    );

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
              data.companyName,
              textDirection: dir,
              textAlign: pw.TextAlign.center,
              style: pw.TextStyle(
                fontSize: baseFont + 2.4,
                fontWeight: pw.FontWeight.bold,
              ),
            ),
            pw.SizedBox(height: 3),
            pw.Container(
              padding: const pw.EdgeInsets.symmetric(vertical: 3, horizontal: 6),
              decoration: pw.BoxDecoration(
                border: pw.Border.all(width: 0.9, color: PdfColors.black),
                borderRadius: pw.BorderRadius.circular(3),
              ),
              child: pw.Text(
                title,
                textDirection: dir,
                textAlign: pw.TextAlign.center,
                style: pw.TextStyle(
                  fontSize: baseFont + 1.2,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
            ),
            pw.SizedBox(height: 4),
            _kvRow(
              isRtl ? 'رقم السند' : 'Voucher #',
              shortId,
              isRtl: isRtl,
              dir: dir,
              fontSize: baseFont,
              boldValue: true,
            ),
            _kvRow(
              isRtl ? 'التاريخ' : 'Date',
              dateText,
              isRtl: isRtl,
              dir: dir,
              fontSize: baseFont - 0.3,
            ),
            pw.Divider(thickness: 0.6, borderStyle: pw.BorderStyle.dashed),
            _kvRow(
              partnerLbl,
              data.partnerName,
              isRtl: isRtl,
              dir: dir,
              fontSize: baseFont,
              boldValue: true,
            ),
            if (data.partnerPhone.trim().isNotEmpty)
              _kvRow(
                isRtl ? 'الهاتف' : 'Phone',
                data.partnerPhone.trim(),
                isRtl: isRtl,
                dir: dir,
                fontSize: baseFont - 0.3,
              ),
            _kvRow(
              isRtl ? 'طريقة الدفع' : 'Method',
              _payLabel(data.paymentMethod, isRtl),
              isRtl: isRtl,
              dir: dir,
              fontSize: baseFont,
            ),
            if (data.refNo.trim().isNotEmpty)
              _kvRow(
                isRtl ? 'مرجع' : 'Ref #',
                data.refNo.trim(),
                isRtl: isRtl,
                dir: dir,
                fontSize: baseFont - 0.2,
              ),
            pw.Divider(thickness: 0.7, borderStyle: pw.BorderStyle.dashed),
            pw.Container(
              padding: const pw.EdgeInsets.symmetric(vertical: 4, horizontal: 5),
              color: PdfColors.grey200,
              child: _kvRow(
                isRtl ? 'المبلغ' : 'Amount',
                _fmtMoney(data.amount, currency),
                isRtl: isRtl,
                dir: dir,
                fontSize: baseFont + 1.0,
                boldValue: true,
              ),
            ),
            pw.SizedBox(height: 3),
            _kvRow(
              isRtl ? 'الرصيد قبل السند' : 'Balance Before',
              _fmtMoney(data.balanceBefore, currency),
              isRtl: isRtl,
              dir: dir,
              fontSize: baseFont - 0.2,
            ),
            _kvRow(
              isRtl ? 'الرصيد بعد السند' : 'Balance After',
              _fmtMoney(data.balanceAfter, currency),
              isRtl: isRtl,
              dir: dir,
              fontSize: baseFont,
              boldValue: true,
            ),
            if (data.notes.trim().isNotEmpty) ...[
              pw.Divider(thickness: 0.5, borderStyle: pw.BorderStyle.dashed),
              pw.Text(
                '${isRtl ? "البيان:" : "Notes:"} ${data.notes.trim()}',
                textDirection: dir,
                style: pw.TextStyle(fontSize: baseFont - 0.4),
              ),
            ],
            pw.Divider(thickness: 0.6, borderStyle: pw.BorderStyle.dashed),
            pw.SizedBox(height: 8),
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: isRtl
                  ? [
                      pw.Text(
                        'توقيع المحاسب',
                        textDirection: dir,
                        style: pw.TextStyle(fontSize: baseFont - 0.6),
                      ),
                      pw.Text(
                        'توقيع المستلم',
                        textDirection: dir,
                        style: pw.TextStyle(fontSize: baseFont - 0.6),
                      ),
                    ]
                  : [
                      pw.Text(
                        'Cashier Sig.',
                        style: pw.TextStyle(fontSize: baseFont - 0.6),
                      ),
                      pw.Text(
                        'Receiver Sig.',
                        style: pw.TextStyle(fontSize: baseFont - 0.6),
                      ),
                    ],
            ),
            pw.SizedBox(height: 10),
            pw.Text(
              'Onyx Nebras ERP',
              textAlign: pw.TextAlign.center,
              style: pw.TextStyle(fontSize: 6.2, color: PdfColors.grey700),
            ),
          ],
        ),
      ),
    );

    return (await doc.save(), format, fonts.supportsArabic);
  }

  static Future<bool> printVoucherThermal(
    VoucherPrintData data, {
    bool forcePreview = false,
  }) async {
    final settings = await PrinterConfigService.loadSettings();
    final built = await buildVoucherPdf(data, settings: settings);
    final jobName = 'voucher_${data.voucherType}_${_stamp()}';

    if (!forcePreview &&
        PrinterConfigService.isDesktopPrintPlatform &&
        (settings.receiptPrinterUrl.isNotEmpty ||
            settings.receiptPrinterName.isNotEmpty)) {
      final printers = await PrinterConfigService.listAvailablePrinters();
      final match = _findPrinter(printers, settings);
      if (match != null) {
        await Printing.directPrintPdf(
          printer: match,
          name: jobName,
          format: built.$2,
          onLayout: (_) async => built.$1,
        );
        return built.$3;
      }
    }

    await Printing.layoutPdf(
      name: jobName,
      format: built.$2,
      onLayout: (_) async => built.$1,
    );
    return built.$3;
  }

  static Future<String> saveVoucherPdf(VoucherPrintData data) async {
    final built = await buildVoucherPdf(data);
    final dir = await PrinterConfigService.resolveExportFolder(
      'OnyxNebrasVouchers',
    );
    final fileName = 'voucher_${data.voucherType}_${_stamp()}.pdf';
    final file = File(p.join(dir.path, fileName));
    await file.writeAsBytes(built.$1, flush: true);

    if (!kIsWeb && Platform.isWindows) {
      await PrinterConfigService.revealOnWindows(file.path);
    } else if (!kIsWeb && Platform.isAndroid) {
      await Printing.sharePdf(bytes: built.$1, filename: fileName);
    }
    return file.path;
  }
}
