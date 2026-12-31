import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../database/db_helper.dart';

class CurrencyService {
  CurrencyService._();

  static final CurrencyService instance = CurrencyService._();
  static const String _prefPrefix = 'onyx_';

  static const List<String> supportedCodes = [
    'YER',
    'USD',
    'SAR',
    'AED',
    'EGP',
    'OMR',
  ];

  static const List<String> _settingKeys = [
    'currency',
    'currency_code',
    'base_currency',
    'default_currency',
    'currency_symbol',
  ];

  /// رمز العملة الفعّالة حالياً على مستوى النظام (يتحدث فوراً مثل الوضع الداكن)
  final ValueNotifier<String> codeNotifier = ValueNotifier<String>('YER');

  String get code => codeNotifier.value;
  String get symbol => symbolFor(codeNotifier.value);
  String get label => labelFor(codeNotifier.value);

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
    if (low.contains('aed') ||
        low.contains('إمار') ||
        low.contains('امار') ||
        low.contains('د.إ')) {
      return 'AED';
    }
    if (low.contains('egp') || low.contains('مصر') || low.contains('ج.م')) {
      return 'EGP';
    }
    if (low.contains('omr') || low.contains('عمان') || low.contains('ر.ع')) {
      return 'OMR';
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
      case 'AED':
        return 'د.إ';
      case 'EGP':
        return 'ج.م';
      case 'OMR':
        return 'ر.ع';
      default:
        return normalizeCode(rawCode);
    }
  }

  static String labelFor(String? rawCode) {
    final c = normalizeCode(rawCode);
    switch (c) {
      case 'YER':
        return 'YER — ريال يمني (ر.ي)';
      case 'USD':
        return 'USD — دولار أمريكي (\$)';
      case 'SAR':
        return 'SAR — ريال سعودي (ر.س)';
      case 'AED':
        return 'AED — درهم إماراتي (د.إ)';
      case 'EGP':
        return 'EGP — جنيه مصري (ج.م)';
      case 'OMR':
        return 'OMR — ريال عماني (ر.ع)';
      default:
        return c;
    }
  }

  static bool isArabicSymbol(String? rawCode) => normalizeCode(rawCode) != 'USD';

  /// يقرأ العملة المحفوظة من SharedPreferences وSQLite (بنفس أولوية شاشة الإعدادات)
  Future<void> loadFromDb() async {
    final map = <String, String>{};

    try {
      final prefs = await SharedPreferences.getInstance();
      for (final k in prefs.getKeys()) {
        if (!k.startsWith(_prefPrefix)) continue;
        final clean = k.substring(_prefPrefix.length).trim().toLowerCase();
        final v = '${prefs.get(k) ?? ''}'.trim();
        if (clean.isNotEmpty && v.isNotEmpty) map[clean] = v;
      }
    } catch (_) {}

    try {
      final db = await DbHelper.instance.database;
      for (final table in const ['settings', 'app_settings']) {
        try {
          final check = await db.rawQuery(
            "SELECT name FROM sqlite_master WHERE type='table' AND name=?",
            [table],
          );
          if (check.isEmpty) continue;
          final rows = await db.query(table);
          for (final row in rows) {
            final k = '${row['key'] ?? row['k'] ?? row['setting_key'] ?? ''}'
                .trim()
                .toLowerCase();
            final v =
                '${row['value'] ?? row['v'] ?? row['setting_value'] ?? ''}'
                    .trim();
            if (k.isNotEmpty && v.isNotEmpty) map[k] = v;
          }
        } catch (_) {}
      }
    } catch (_) {}

    for (final key in _settingKeys) {
      final found = map[key];
      if (found != null && found.isNotEmpty) {
        codeNotifier.value = normalizeCode(found);
        return;
      }
    }
  }

  /// يحدث العملة فوراً في الواجهة ويحفظها بجميع المفاتيح المعتمدة
  Future<void> setCurrency(String rawCode, {bool persist = true}) async {
    final normalized = normalizeCode(rawCode);
    codeNotifier.value = normalized;
    if (!persist) return;

    final updates = <String, String>{
      'currency': normalized,
      'currency_code': normalized,
      'base_currency': normalized,
      'default_currency': normalized,
    };

    try {
      final prefs = await SharedPreferences.getInstance();
      for (final e in updates.entries) {
        await prefs.setString('$_prefPrefix${e.key}', e.value);
      }
    } catch (_) {}

    try {
      final db = await DbHelper.instance.database;
      await db.execute('''
        CREATE TABLE IF NOT EXISTS app_settings (
          key TEXT PRIMARY KEY,
          value TEXT NOT NULL DEFAULT ''
        )
      ''');
      await db.transaction((txn) async {
        for (final e in updates.entries) {
          await txn.rawInsert(
            'INSERT OR REPLACE INTO app_settings (key, value) VALUES (?, ?)',
            [e.key, e.value],
          );
        }
      });
    } catch (_) {}

    try {
      await DbHelper.instance.saveSettingsMap(updates);
    } catch (_) {}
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

    if (target == 'USD') {
      return isNeg ? '-\$$numStr' : '\$$numStr';
    }
    final sym = symbolFor(target);
    return isNeg ? '($numStr) $sym' : '$numStr $sym';
  }
}
// END_OF_CURRENCY_SERVICE
