import 'package:flutter/material.dart';
import '../../core/i18n/app_localizations.dart';
import '../../core/local_db/local_database.dart';
import '../settings/printer_config_service.dart';

enum PosPrintMode { auto, print, preview }

enum PosPrintStatus { printed, previewed, skippedAutoOff, failed }

class PosPrintOutcome {
  final PosPrintStatus status;
  final bool usedDirectPrinter;
  final String? error;

  const PosPrintOutcome({
    required this.status,
    this.usedDirectPrinter = false,
    this.error,
  });
}

class PosPrintBridge {
  PosPrintBridge._();

  static String resolveCompanyName(
    Map<String, dynamic> activationRecord, {
    required bool isArabic,
  }) {
    final candidates = [
      activationRecord['shop_name'],
      activationRecord['business_name'],
      activationRecord['company_name'],
      activationRecord['customer_name'],
    ];
    for (final c in candidates) {
      final s = c?.toString().trim() ?? '';
      if (s.isNotEmpty) return s;
    }
    return isArabic ? 'أونكس نبراس ERP' : 'Onyx Nebras ERP';
  }

  /// جلب آخر فاتورة بيع محفوظة محلياً (مفيد عند إعادة فتح شاشة POS)
  static Future<String?> getLatestSaleInvoiceId(String tenantId) async {
    final db = await LocalDatabase.instance.database;
    final rows = await db.query(
      'invoices',
      columns: ['id'],
      where: 'tenant_id = ? AND invoice_type = ?',
      whereArgs: [tenantId, 'sale'],
      orderBy: 'invoice_date DESC',
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final id = rows.first['id']?.toString().trim() ?? '';
    return id.isEmpty ? null : id;
  }

  /// تبديل خيار الطباعة التلقائية وحفظه أوفلاين في SQLite
  static Future<PrinterSettings> toggleAutoPrint(
    PrinterSettings current,
  ) async {
    final updated = current.copyWith(
      autoPrintReceipt: !current.autoPrintReceipt,
    );
    await PrinterConfigService.saveSettings(updated);
    return updated;
  }

  /// يُمرَّر مباشرة إلى `onPrintReceipt` عند استدعاء `buildOnyxScreen` في الـ Shell
  static Future<void> handleShellPrintCallback({
    required String invoiceId,
    required Map<String, dynamic> summary,
    required Map<String, dynamic> activationRecord,
    bool? isArabicOverride,
  }) async {
    final settings = await PrinterConfigService.loadSettings();
    final isArabic = isArabicOverride ?? LocaleController.instance.isArabic;
    final companyName = resolveCompanyName(
      activationRecord,
      isArabic: isArabic,
    );

    // إن لم يحدَّد mode نعتبره طلباً يدوياً صريحاً ('print') للحفاظ على التوافق
    final mode = summary['mode']?.toString() ?? 'print';
    if (mode == 'auto' && !settings.autoPrintReceipt) {
      return;
    }

    final forcePreview =
        summary['force_preview'] == true || mode == 'preview';

    await PrinterConfigService.printInvoiceFromDb(
      invoiceId: invoiceId,
      companyName: companyName,
      isArabic: isArabic,
      forcePreview: forcePreview,
    );
  }

  /// التنفيذ الموحّد من داخل `PosScreen` مع عزل أخطاء الطابعة عن حفظ الفاتورة
  static Future<PosPrintOutcome> dispatchFromPos({
    required String invoiceId,
    required Map<String, dynamic> summary,
    required Map<String, dynamic> activationRecord,
    PosPrintMode mode = PosPrintMode.auto,
    Future<void> Function(String invoiceId, Map<String, dynamic> summary)?
        onPrintReceipt,
    bool? isArabicOverride,
  }) async {
    final settings = await PrinterConfigService.loadSettings();
    final isArabic = isArabicOverride ?? LocaleController.instance.isArabic;

    if (mode == PosPrintMode.auto && !settings.autoPrintReceipt) {
      return const PosPrintOutcome(status: PosPrintStatus.skippedAutoOff);
    }

    final forcePreview = mode == PosPrintMode.preview;

    // التحقق من توفر الطابعة فعلياً على سطح المكتب قبل اعتبار العملية طباعة مباشرة
    var printerCurrentlyOnline = false;
    if (!forcePreview &&
        PrinterConfigService.isDesktopPrintPlatform &&
        (settings.receiptPrinterUrl.trim().isNotEmpty ||
            settings.receiptPrinterName.trim().isNotEmpty)) {
      final available = await PrinterConfigService.listAvailablePrinters();
      printerCurrentlyOnline = available.any(
        (pr) =>
            (settings.receiptPrinterUrl.isNotEmpty &&
                pr.url == settings.receiptPrinterUrl) ||
            (settings.receiptPrinterName.isNotEmpty &&
                pr.name == settings.receiptPrinterName),
      );
    }

    final enrichedSummary = <String, dynamic>{
      ...summary,
      'mode': mode.name,
      'force_preview': forcePreview,
      'auto_print': settings.autoPrintReceipt,
      'paper_mm': settings.receiptPaperMm,
      'copies': settings.receiptCopies,
    };

    try {
      if (onPrintReceipt != null) {
        await onPrintReceipt(invoiceId, enrichedSummary);
      } else {
        // احتياطي تلقائي إذا فُتحت PosScreen مباشرة خارج الـ Shell
        await PrinterConfigService.printInvoiceFromDb(
          invoiceId: invoiceId,
          companyName: resolveCompanyName(
            activationRecord,
            isArabic: isArabic,
          ),
          isArabic: isArabic,
          forcePreview: forcePreview,
        );
      }

      if (printerCurrentlyOnline) {
        return const PosPrintOutcome(
          status: PosPrintStatus.printed,
          usedDirectPrinter: true,
        );
      }
      return const PosPrintOutcome(
        status: PosPrintStatus.previewed,
        usedDirectPrinter: false,
      );
    } catch (e) {
      return PosPrintOutcome(
        status: PosPrintStatus.failed,
        error: e.toString(),
      );
    }
  }

  /// إظهار رسالة نتيجة الطباعة مع زر إجراء سريع (إعادة / طباعة الآن / معاينة PDF)
  static void showOutcomeSnackBar({
    required BuildContext context,
    required PosPrintOutcome outcome,
    required String invoiceId,
    required Map<String, dynamic> summary,
    required Map<String, dynamic> activationRecord,
    Future<void> Function(String invoiceId, Map<String, dynamic> summary)?
        onPrintReceipt,
    bool? isArabicOverride,
  }) {
    if (!context.mounted) return;
    final lc = LocaleController.instance;
    final isAr = isArabicOverride ?? lc.isArabic;
    String t(String ar, String en) => isAr ? ar : en;
    final shortId =
        invoiceId.length > 8 ? invoiceId.substring(0, 8) : invoiceId;

    Future<void> retryPrint(PosPrintMode retryMode) async {
      final retryOutcome = await dispatchFromPos(
        invoiceId: invoiceId,
        summary: summary,
        activationRecord: activationRecord,
        mode: retryMode,
        onPrintReceipt: onPrintReceipt,
        isArabicOverride: isAr,
      );
      if (context.mounted) {
        showOutcomeSnackBar(
          context: context,
          outcome: retryOutcome,
          invoiceId: invoiceId,
          summary: summary,
          activationRecord: activationRecord,
          onPrintReceipt: onPrintReceipt,
          isArabicOverride: isAr,
        );
      }
    }

    String msg;
    Color bg;
    SnackBarAction? action;

    switch (outcome.status) {
      case PosPrintStatus.printed:
        msg = t(
          'تم حفظ الفاتورة #$shortId وإرسالها للطباعة التلقائية',
          'Invoice #$shortId saved and sent to printer',
        );
        bg = Colors.teal.shade700;
        action = SnackBarAction(
          label: t('إعادة الطباعة', 'Reprint'),
          textColor: Colors.amberAccent,
          onPressed: () => retryPrint(PosPrintMode.print),
        );
        break;

      case PosPrintStatus.previewed:
        msg = t(
          'تم حفظ الفاتورة #$shortId وفتح نافذة الطباعة / المعاينة',
          'Invoice #$shortId saved and print dialog opened',
        );
        bg = Colors.teal.shade700;
        break;

      case PosPrintStatus.skippedAutoOff:
        msg = t(
          'تم حفظ الفاتورة #$shortId (الطباعة التلقائية متوقفة)',
          'Invoice #$shortId saved (auto-print is off)',
        );
        bg = Colors.blueGrey.shade800;
        action = SnackBarAction(
          label: t('طباعة الآن', 'Print Now'),
          textColor: Colors.amberAccent,
          onPressed: () => retryPrint(PosPrintMode.print),
        );
        break;

      case PosPrintStatus.failed:
        msg = t(
          'تم حفظ الفاتورة #$shortId بنجاح، لكن تعذرت الطباعة: ${outcome.error ?? ""}',
          'Invoice #$shortId saved, but printing failed: ${outcome.error ?? ""}',
        );
        bg = Colors.orange.shade800;
        action = SnackBarAction(
          label: t('معاينة PDF', 'Preview PDF'),
          textColor: Colors.white,
          onPressed: () => retryPrint(PosPrintMode.preview),
        );
        break;
    }

    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            msg,
            textDirection: isAr ? TextDirection.rtl : TextDirection.ltr,
          ),
          backgroundColor: bg,
          behavior: SnackBarBehavior.floating,
          duration: Duration(
            seconds: outcome.status == PosPrintStatus.failed ? 6 : 4,
          ),
          action: action,
        ),
      );
  }
}
