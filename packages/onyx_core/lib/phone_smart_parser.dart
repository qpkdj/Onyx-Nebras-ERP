class CountryPhoneSpec {
  final String iso;
  final String dialCode;
  final String nameAr;
  final String nameEn;
  final String flag;
  final int minLen;
  final int maxLen;
  final List<String> mobilePrefixes;

  const CountryPhoneSpec({
    required this.iso,
    required this.dialCode,
    required this.nameAr,
    required this.nameEn,
    required this.flag,
    required this.minLen,
    required this.maxLen,
    this.mobilePrefixes = const <String>[],
  });
}

class ParsedPhoneResult {
  final String raw;
  final String digits;
  final String e164;
  final String national;
  final String? iso;
  final String? dialCode;
  final String? countryNameAr;
  final String? countryNameEn;
  final String? flag;
  final bool isValid;
  final bool isLikelyMobile;
  final String? error;

  const ParsedPhoneResult({
    required this.raw,
    required this.digits,
    required this.e164,
    required this.national,
    required this.iso,
    required this.dialCode,
    required this.countryNameAr,
    required this.countryNameEn,
    required this.flag,
    required this.isValid,
    required this.isLikelyMobile,
    this.error,
  });

  Map<String, dynamic> toJson() => <String, dynamic>{
        'raw': raw,
        'digits': digits,
        'e164': e164,
        'national': national,
        'iso': iso,
        'dial_code': dialCode,
        'country_name_ar': countryNameAr,
        'country_name_en': countryNameEn,
        'flag': flag,
        'is_valid': isValid,
        'is_likely_mobile': isLikelyMobile,
        'error': error,
      };
}

class PhoneSmartParser {
  PhoneSmartParser._();

  static const List<CountryPhoneSpec> countries = <CountryPhoneSpec>[
    CountryPhoneSpec(
      iso: 'YE',
      dialCode: '967',
      nameAr: 'اليمن',
      nameEn: 'Yemen',
      flag: '🇾🇪',
      minLen: 7,
      maxLen: 9,
      mobilePrefixes: <String>['70', '71', '73', '77', '78'],
    ),
    CountryPhoneSpec(
      iso: 'SA',
      dialCode: '966',
      nameAr: 'السعودية',
      nameEn: 'Saudi Arabia',
      flag: '🇸🇦',
      minLen: 9,
      maxLen: 9,
      mobilePrefixes: <String>['50', '53', '54', '55', '56', '57', '58', '59'],
    ),
    CountryPhoneSpec(
      iso: 'AE',
      dialCode: '971',
      nameAr: 'الإمارات',
      nameEn: 'United Arab Emirates',
      flag: '🇦🇪',
      minLen: 9,
      maxLen: 9,
      mobilePrefixes: <String>['50', '52', '54', '55', '56', '58'],
    ),
    CountryPhoneSpec(
      iso: 'OM',
      dialCode: '968',
      nameAr: 'عُمان',
      nameEn: 'Oman',
      flag: '🇴🇲',
      minLen: 8,
      maxLen: 8,
      mobilePrefixes: <String>['71', '72', '78', '79', '91', '92', '93', '94', '95', '96', '97', '98', '99'],
    ),
    CountryPhoneSpec(
      iso: 'QA',
      dialCode: '974',
      nameAr: 'قطر',
      nameEn: 'Qatar',
      flag: '🇶🇦',
      minLen: 8,
      maxLen: 8,
      mobilePrefixes: <String>['33', '50', '55', '66', '70', '74', '77'],
    ),
    CountryPhoneSpec(
      iso: 'KW',
      dialCode: '965',
      nameAr: 'الكويت',
      nameEn: 'Kuwait',
      flag: '🇰🇼',
      minLen: 8,
      maxLen: 8,
      mobilePrefixes: <String>['5', '6', '9'],
    ),
    CountryPhoneSpec(
      iso: 'BH',
      dialCode: '973',
      nameAr: 'البحرين',
      nameEn: 'Bahrain',
      flag: '🇧🇭',
      minLen: 8,
      maxLen: 8,
      mobilePrefixes: <String>['3', '6'],
    ),
    CountryPhoneSpec(
      iso: 'EG',
      dialCode: '20',
      nameAr: 'مصر',
      nameEn: 'Egypt',
      flag: '🇪🇬',
      minLen: 10,
      maxLen: 10,
      mobilePrefixes: <String>['10', '11', '12', '15'],
    ),
    CountryPhoneSpec(
      iso: 'JO',
      dialCode: '962',
      nameAr: 'الأردن',
      nameEn: 'Jordan',
      flag: '🇯🇴',
      minLen: 9,
      maxLen: 9,
      mobilePrefixes: <String>['77', '78', '79'],
    ),
    CountryPhoneSpec(
      iso: 'IQ',
      dialCode: '964',
      nameAr: 'العراق',
      nameEn: 'Iraq',
      flag: '🇮🇶',
      minLen: 10,
      maxLen: 10,
      mobilePrefixes: <String>['75', '77', '78', '79'],
    ),
    CountryPhoneSpec(
      iso: 'TR',
      dialCode: '90',
      nameAr: 'تركيا',
      nameEn: 'Turkey',
      flag: '🇹🇷',
      minLen: 10,
      maxLen: 10,
      mobilePrefixes: <String>['5'],
    ),
    CountryPhoneSpec(
      iso: 'US',
      dialCode: '1',
      nameAr: 'الولايات المتحدة',
      nameEn: 'United States',
      flag: '🇺🇸',
      minLen: 10,
      maxLen: 10,
      mobilePrefixes: const <String>[],
    ),
  ];

  static CountryPhoneSpec? findByIso(String? iso) {
    if (iso == null || iso.trim().isEmpty) return null;
    final target = iso.trim().toUpperCase();
    for (final CountryPhoneSpec spec in countries) {
      if (spec.iso == target) return spec;
    }
    return null;
  }

  static String normalizeDigits(String input) {
    final StringBuffer buffer = StringBuffer();
    for (final int rune in input.runes) {
      final String ch = String.fromCharCode(rune);
      // الأرقام العربية الشرقية (٠-٩)
      if (rune >= 0x0660 && rune <= 0x0669) {
        buffer.write(rune - 0x0660);
        continue;
      }
      // الأرقام الفارسية/الأردية (۰-۹)
      if (rune >= 0x06F0 && rune <= 0x06F9) {
        buffer.write(rune - 0x06F0);
        continue;
      }
      // الأرقام اللاتينية (0-9)
      if (rune >= 0x0030 && rune <= 0x0039) {
        buffer.write(ch);
      }
    }
    return buffer.toString();
  }

  static ParsedPhoneResult parse(
    String rawInput, {
    String defaultIso = 'YE',
  }) {
    final String trimmed = rawInput.trim();
    if (trimmed.isEmpty) {
      return const ParsedPhoneResult(
        raw: '',
        digits: '',
        e164: '',
        national: '',
        iso: null,
        dialCode: null,
        countryNameAr: null,
        countryNameEn: null,
        flag: null,
        isValid: false,
        isLikelyMobile: false,
        error: 'empty_phone',
      );
    }

    String digits = normalizeDigits(trimmed);
    if (digits.startsWith('00') && digits.length > 4) {
      digits = digits.substring(2);
    }

    final bool hadExplicitPlus = trimmed.startsWith('+') || trimmed.startsWith('00');
    final CountryPhoneSpec? fallbackSpec = findByIso(defaultIso);

    CountryPhoneSpec? matchedSpec;
    String nationalDigits = digits;

    if (hadExplicitPlus) {
      matchedSpec = _matchDialCode(digits);
      if (matchedSpec != null) {
        nationalDigits = digits.substring(matchedSpec.dialCode.length);
      }
    } else if (fallbackSpec != null &&
        digits.startsWith(fallbackSpec.dialCode) &&
        digits.length > fallbackSpec.maxLen) {
      matchedSpec = fallbackSpec;
      nationalDigits = digits.substring(fallbackSpec.dialCode.length);
    } else {
      matchedSpec = fallbackSpec;
      nationalDigits = _stripLeadingTrunkZero(digits);
    }

    if (matchedSpec == null) {
      final bool validGeneric = digits.length >= 7 && digits.length <= 15;
      return ParsedPhoneResult(
        raw: trimmed,
        digits: digits,
        e164: validGeneric ? '+$digits' : '',
        national: nationalDigits,
        iso: null,
        dialCode: null,
        countryNameAr: null,
        countryNameEn: null,
        flag: null,
        isValid: validGeneric,
        isLikelyMobile: false,
        error: validGeneric ? null : 'invalid_length',
      );
    }

    final CountryPhoneSpec spec = matchedSpec;
    final bool validLength =
        nationalDigits.length >= spec.minLen && nationalDigits.length <= spec.maxLen;
    final bool likelyMobile = _isLikelyMobile(spec, nationalDigits);
    final String e164 = '${spec.dialCode}$nationalDigits';

    return ParsedPhoneResult(
      raw: trimmed,
      digits: digits,
      e164: validLength ? '+$e164' : '',
      national: nationalDigits,
      iso: spec.iso,
      dialCode: spec.dialCode,
      countryNameAr: spec.nameAr,
      countryNameEn: spec.nameEn,
      flag: spec.flag,
      isValid: validLength,
      isLikelyMobile: likelyMobile,
      error: validLength ? null : 'invalid_length',
    );
  }

  static CountryPhoneSpec? _matchDialCode(String digits) {
    final List<CountryPhoneSpec> sorted = List<CountryPhoneSpec>.from(countries)
      ..sort((a, b) => b.dialCode.length.compareTo(a.dialCode.length));

    for (final CountryPhoneSpec spec in sorted) {
      if (digits.startsWith(spec.dialCode)) {
        final String rest = digits.substring(spec.dialCode.length);
        if (rest.length >= spec.minLen && rest.length <= spec.maxLen + 2) {
          return spec;
        }
      }
    }
    return null;
  }

  static String _stripLeadingTrunkZero(String digits) {
    String current = digits;
    while (current.startsWith('0') && current.length > 1) {
      current = current.substring(1);
    }
    return current;
  }

  static bool _isLikelyMobile(CountryPhoneSpec spec, String national) {
    if (national.isEmpty || spec.mobilePrefixes.isEmpty) return false;
    for (final String prefix in spec.mobilePrefixes) {
      if (national.startsWith(prefix)) return true;
    }
    return false;
  }
}
