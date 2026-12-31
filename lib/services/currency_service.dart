import 'package:flutter/foundation.dart';
import '../database/db_helper.dart';

class CurrencyService {
  CurrencyService._();

  static final CurrencyService instance = CurrencyService._();

  /// رمز العملة الفعّالة حالياً على مستوى النظام (يتحدث فوراً مثل الوضع الداكن)
  final ValueNotifier<String> codeNotifier = ValueNotifier<String>('YER');

  static const List<String> _settingKeys = [
    'currency_code',
    'base_currency',
    'default_currency',
    'currency',
    'currency_symbol',
  ];

  String get code => codeNotifier.value;
  String get symbol => symbolFor(codeNotifier.value);

  static String normalizeCode(String? raw) {
    final v = (raw ?? '').trim();
    if (v.isEmpty) return 'YER';
    final low = v.toLowerCase();
    if (low.contains('yer') || low.contains('يمن') || low.contains('ر.ي')) {
      return 'YER';
    }
    if (low.contains('sar') || low.contains('سعود') || low.contains('ر.س')) {
      return 'SAR';
    }
    if (low.contains('usd') || low.contains('دولار') || low.contains('\$')) {
      return 'USD';
    }
    return v.toUpperCase();
  }

  static String symbolFor(String? rawCode) {
    switch (normalizeCode(rawCode)) {
      case 'YER':
        return 'ر.ي';
      case 'SAR':
        return 'ر.س';
      case 'USD':
        return '\$';
      default:
        return normalizeCode(rawCode);
    }
  }

  /// استدعِها عند فتح التطبيق أو دخول DashboardScreen
  Future<void> loadFromDb() async {
    try {
      final db = await DbHelper.instance.database;
      final map = <String, String>{};

      for (final table in const ['app_settings', 'settings']) {
        try {
          final rows = await db.query(table);
          for (final row in rows) {
            final k = '${row['key'] ?? row['setting_key'] ?? ''}'
                .trim()
                .toLowerCase();
            final v = '${row['value'] ?? row['setting_value'] ?? ''}'.trim();
            if (k.isNotEmpty && v.isNotEmpty) {
              map[k] = v;
            } else {
              row.forEach((col, val) {
                if (val != null && '$val'.trim().isNotEmpty) {
                  map[col.toLowerCase()] = '$val'.trim();
                }
              });
            }
          }
          if (map.isNotEmpty) break;
        } catch (_) {
          // الانتقال للجدول البديل إن لم يوجد هذا الجدول
        }
      }

      for (final key in _settingKeys) {
        final found = map[key];
        if (found != null && found.isNotEmpty) {
          codeNotifier.value = normalizeCode(found);
          return;
        }
      }
    } catch (_) {
      // الإبقاء على القيمة الحالية عند أي خطأ مؤقت
    }
  }

  /// استدعِها داخل زر حفظ الإعدادات عند تغيير العملة
  Future<void> setCurrency(String rawCode, {bool persist = true}) async {
    final normalized = normalizeCode(rawCode);
    codeNotifier.value = normalized;
    if (!persist) return;
    try {
      await DbHelper.instance.saveSettingsMap({
        'currency_code': normalized,
        'base_currency': normalized,
        'default_currency': normalized,
      });
    } catch (_) {
      // تم التحديث الفوري في الواجهة
    }
  }

  String format(
    num value, {
    String? currencyCode,
    int decimals = 2,
    bool withGrouping = true,
  }) {
    final target = (currencyCode != null && currencyCode.trim().isNotEmpty)
        ? normalizeCode(currencyCode)
        : codeNotifier.value;
    final amount = value.toDouble();
    final isNeg = amount < 0 && amount.abs() >= 0.005;
    final absVal = amount.abs() < 0.005 ? 0.0 : amount.abs();
    final parts = absVal.toStringAsFixed(decimals).split('.');
    final whole = withGrouping
        ? parts[0].replaceAllMapped(
            RegExp(r'(\d)(?=(\d{3})+(?!\d))'),
            (m) => '${m[1]},',
          )
        : parts[0];
    final numStr = decimals > 0 ? '$whole.${parts[1]}' : whole;

    switch (target) {
      case 'YER':
        return isNeg ? '($numStr) ر.ي' : '$numStr ر.ي';
      case 'SAR':
        return isNeg ? '($numStr) ر.س' : '$numStr ر.س';
      case 'USD':
        return isNeg ? '-\$$numStr' : '\$$numStr';
      default:
        return isNeg ? '($numStr) $target' : '$numStr $target';
    }
  }
}
// END_OF_CURRENCY_SERVICE
