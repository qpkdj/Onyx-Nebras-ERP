/// نموذج نتيجة تحليل رقم الهاتف وفصله عن رمز الدولة
class ParsedPhoneNumber {
  final String rawInput;
  final String isoCode;
  final String countryNameAr;
  final String countryNameEn;
  final String flagEmoji;
  final String dialCode; // مثال: +967
  final String nationalNumber; // بدون صفر بادئ إن وجد
  final String e164; // مثال: +967735114406
  final bool isValid;

  const ParsedPhoneNumber({
    required this.rawInput,
    required this.isoCode,
    required this.countryNameAr,
    required this.countryNameEn,
    required this.flagEmoji,
    required this.dialCode,
    required this.nationalNumber,
    required this.e164,
    required this.isValid,
  });

  Map<String, dynamic> toJson() => {
        'raw_input': rawInput,
        'iso_code': isoCode,
        'country_name_ar': countryNameAr,
        'country_name_en': countryNameEn,
        'flag_emoji': flagEmoji,
        'dial_code': dialCode,
        'national_number': nationalNumber,
        'e164': e164,
        'is_valid': isValid,
      };
}

class _CountryPhoneSpec {
  final String iso;
  final String nameAr;
  final String nameEn;
  final String flag;
  final String dialCode;
  final int minLen;
  final int maxLen;

  const _CountryPhoneSpec({
    required this.iso,
    required this.nameAr,
    required this.nameEn,
    required this.flag,
    required this.dialCode,
    required this.minLen,
    required this.maxLen,
  });
}

/// محلل ذكي لأرقام الهواتف في منظومة أونكس نبراس
/// يدعم اللصق المباشر، تحويل الأرقام العربية/الفارسية، فصل المفتاح، والتحقق من التطابق
class PhoneSmartParser {
  PhoneSmartParser._();

  static const List<_CountryPhoneSpec> _countries = [
    _CountryPhoneSpec(iso: 'YE', nameAr: 'اليمن', nameEn: 'Yemen', flag: '🇾🇪', dialCode: '+967', minLen: 9, maxLen: 9),
    _CountryPhoneSpec(iso: 'SA', nameAr: 'السعودية', nameEn: 'Saudi Arabia', flag: '🇸🇦', dialCode: '+966', minLen: 9, maxLen: 9),
    _CountryPhoneSpec(iso: 'AE', nameAr: 'الإمارات', nameEn: 'UAE', flag: '🇦🇪', dialCode: '+971', minLen: 9, maxLen: 9),
    _CountryPhoneSpec(iso: 'QA', nameAr: 'قطر', nameEn: 'Qatar', flag: '🇶🇦', dialCode: '+974', minLen: 8, maxLen: 8),
    _CountryPhoneSpec(iso: 'KW', nameAr: 'الكويت', nameEn: 'Kuwait', flag: '🇰🇼', dialCode: '+965', minLen: 8, maxLen: 8),
    _CountryPhoneSpec(iso: 'BH', nameAr: 'البحرين', nameEn: 'Bahrain', flag: '🇧🇭', dialCode: '+973', minLen: 8, maxLen: 8),
    _CountryPhoneSpec(iso: 'OM', nameAr: 'عُمان', nameEn: 'Oman', flag: '🇴🇲', dialCode: '+968', minLen: 8, maxLen: 8),
    _CountryPhoneSpec(iso: 'EG', nameAr: 'مصر', nameEn: 'Egypt', flag: '🇪🇬', dialCode: '+20', minLen: 10, maxLen: 11),
    _CountryPhoneSpec(iso: 'JO', nameAr: 'الأردن', nameEn: 'Jordan', flag: '🇯🇴', dialCode: '+962', minLen: 9, maxLen: 9),
    _CountryPhoneSpec(iso: 'IQ', nameAr: 'العراق', nameEn: 'Iraq', flag: '🇮🇶', dialCode: '+964', minLen: 10, maxLen: 10),
    _CountryPhoneSpec(iso: 'TR', nameAr: 'تركيا', nameEn: 'Turkey', flag: '🇹🇷', dialCode: '+90', minLen: 10, maxLen: 10),
    _CountryPhoneSpec(iso: 'US', nameAr: 'الولايات المتحدة', nameEn: 'United States', flag: '🇺🇸', dialCode: '+1', minLen: 10, maxLen: 10),
  ];

  static List> get supportedCountries => _countries
      .map((c) => {
            'iso': c.iso,
            'name_ar': c.nameAr,
            'name_en': c.nameEn,
            'flag': c.flag,
            'dial_code': c.dialCode,
          })
      .toList();

  /// تحويل الأرقام العربية الشرقية والفارسية إلى أرقام لاتينية وتنظيف الرموز
  static String normalizeDigits(String input) {
    const map = {
      '٠': '0', '١': '1', '٢': '2', '٣': '3', '٤': '4',
      '٥': '5', '٦': '6', '٧': '7', '٨': '8', '٩': '9',
      '۰': '0', '۱': '1', '۲': '2', '۳': '3', '۴': '4',
      '۵': '5', '۶': '6', '۷': '7', '۸': '8', '۹': '9',
    };
    final buffer = StringBuffer();
    for (final ch in input.runes) {
      final s = String.fromCharCode(ch);
      buffer.write(map[s] ?? s);
    }
    return buffer.toString().trim();
  }

  /// تحليل رقم الهاتف مع إمكانية فرض دولة افتراضية عند غياب المفتاح الدولي
  static ParsedPhoneNumber parse(
    String input, {
    String defaultIso = 'YE',
  }) {
    final normalized = normalizeDigits(input);
    var digitsOnly = normalized.replaceAll(RegExp(r'[^0-9]'), '');

    if (digitsOnly.startsWith('00')) {
      digitsOnly = digitsOnly.substring(2);
    }

    _CountryPhoneSpec? matched;
    String national = digitsOnly;

    // مطابقة أطول مفتاح دولة أولاً لتجنب الالتباس (مثل +967 vs +96)
    final sorted = List<_CountryPhoneSpec>.from(_countries)
      ..sort((a, b) => b.dialCode.length.compareTo(a.dialCode.length));

    for (final c in sorted) {
      final codeDigits = c.dialCode.replaceAll('+', '');
      if (normalized.startsWith(c.dialCode) ||
          (digitsOnly.startsWith(codeDigits) &&
              digitsOnly.length >= codeDigits.length + c.minLen - 1)) {
        matched = c;
        national = digitsOnly.substring(codeDigits.length);
        break;
      }
    }

    matched ??= _countries.firstWhere(
      (c) => c.iso == defaultIso.toUpperCase(),
      orElse: () => _countries.first,
    );

    // إزالة الصفر المحلي البادئ إن وجد
    while (national.startsWith('0') && national.length > matched.minLen) {
      national = national.substring(1);
    }
    if (national.startsWith('0') && matched.iso == 'YE' && national.length == 10) {
      national = national.substring(1);
    }

    final isValid = national.length >= matched.minLen &&
        national.length <= matched.maxLen &&
        RegExp(r'^[0-9]+$').hasMatch(national);

    final e164 = '${matched.dialCode}$national';

    return ParsedPhoneNumber(
      rawInput: input,
      isoCode: matched.iso,
      countryNameAr: matched.nameAr,
      countryNameEn: matched.nameEn,
      flagEmoji: matched.flag,
      dialCode: matched.dialCode,
      nationalNumber: national,
      e164: e164,
      isValid: isValid,
    );
  }

  /// التحقق من تطابق رقمين بعد توحيدهما إلى صيغة E.164
  static bool areMatching(
    String first,
    String second, {
    String defaultIso = 'YE',
  }) {
    final a = parse(first, defaultIso: defaultIso);
    final b = parse(second, defaultIso: defaultIso);
    if (a.nationalNumber.isEmpty || b.nationalNumber.isEmpty) return false;
    return a.e164 == b.e164;
  }

  /// توليد رابط واتساب مباشر (wa.me) إذا كان الرقم صالحاً
  static String? buildWhatsAppUrl(
    String phone, {
    String defaultIso = 'YE',
    String? message,
  }) {
    final parsed = parse(phone, defaultIso: defaultIso);
    if (!parsed.isValid) return null;
    final cleanNumber = parsed.e164.replaceAll('+', '');
    if (message == null || message.trim().isEmpty) {
      return 'https://wa.me/$cleanNumber';
    }
    return 'https://wa.me/$cleanNumber?text=${Uri.encodeComponent(message.trim())}';
  }
}
