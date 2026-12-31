import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

class PdfArabicHelper {
  static pw.Font? _regular;
  static pw.Font? _bold;

  static Future<pw.ThemeData> loadTheme() async {
    if (_regular == null || _bold == null) {
      final regularData = await rootBundle.load('assets/fonts/Cairo-Regular.ttf');
      final boldData = await rootBundle.load('assets/fonts/Cairo-Bold.ttf');
      _regular = pw.Font.ttf(regularData);
      _bold = pw.Font.ttf(boldData);
    }
    return pw.ThemeData.withFont(
      base: _regular!,
      bold: _bold!,
    );
  }

  static Future<pw.PageTheme> pageTheme({
    PdfPageFormat format = PdfPageFormat.a4,
  }) async {
    final theme = await loadTheme();
    return pw.PageTheme(
      pageFormat: format,
      theme: theme,
      textDirection: pw.TextDirection.rtl,
      margin: const pw.EdgeInsets.all(24),
    );
  }

  static String formatMoney(double amount, String currency) {
    final value = amount.toStringAsFixed(2);
    switch (currency.toUpperCase()) {
      case 'YER':
        return '$value ر.ي';
      case 'SAR':
        return '$value ر.س';
      case 'USD':
        return '$value \$';
      default:
        return '$value $currency';
    }
  }

  static String translateTableName(String table) {
    const map = {
      'items': 'الأصناف',
      'invoices': 'الفواتير',
      'invoice_items': 'بنود الفواتير',
      'erp_users': 'المستخدمون',
      'warehouses': 'المستودعات',
      'stock_adjustments': 'التسويات المخزنية',
      'stock_transfers': 'التحويلات المخزنية',
      'treasury_accounts': 'حسابات الخزينة والبنوك',
      'treasury_vouchers': 'السندات المالية',
      'treasury_checks': 'الشيكات',
      'treasury_closures': 'الإقفالات اليومية',
    };
    return map[table] ?? table;
  }
}
