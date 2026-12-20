import 'package:flutter/material.dart';

class CountryPhoneRule {
  final String nameAr;
  final String isoCode;
  final String dialCode;
  final String flagEmoji;
  final int localLength;
  final RegExp localPattern;

  const CountryPhoneRule({
    required this.nameAr,
    required this.isoCode,
    required this.dialCode,
    required this.flagEmoji,
    required this.localLength,
    required this.localPattern,
  });
}

class PhoneSmartParser {
  static const List<CountryPhoneRule> supportedCountries = [
    CountryPhoneRule(
      nameAr: 'اليمن',
      isoCode: 'YE',
      dialCode: '+967',
      flagEmoji: '🇾🇪',
      localLength: 9,
      localPattern: r'^7[01378]\d{7}$',
    ),
    CountryPhoneRule(
      nameAr: 'السعودية',
      isoCode: 'SA',
      dialCode: '+966',
      flagEmoji: '🇸🇦',
      localLength: 9,
      localPattern: r'^5\d{8}$',
    ),
    CountryPhoneRule(
      nameAr: 'مصر',
      isoCode: 'EG',
      dialCode: '+20',
      flagEmoji: '🇪🇬',
      localLength: 10,
      localPattern: r'^1[0125]\d{8}$',
    ),
    CountryPhoneRule(
      nameAr: 'الإمارات',
      isoCode: 'AE',
      dialCode: '+971',
      flagEmoji: '🇦🇪',
      localLength: 9,
      localPattern: r'^5[024568]\d{7}$',
    ),
    CountryPhoneRule(
      nameAr: 'عمان',
      isoCode: 'OM',
      dialCode: '+968',
      flagEmoji: '🇴🇲',
      localLength: 8,
      localPattern: r'^[79]\d{7}$',
    ),
    CountryPhoneRule(
      nameAr: 'الأردن',
      isoCode: 'JO',
      dialCode: '+962',
      flagEmoji: '🇯🇴',
      localLength: 9,
      localPattern: r'^7[789]\d{7}$',
    ),
  ];

  /// تنظيف النص الملصوق واستخراج مفتاح الدولة والرقم المحلي تلقائياً
  static PhoneParseResult parseOnPaste(
    String rawInput,
    CountryPhoneRule currentlySelected,
  ) {
    // إزالة المسافات والرموز غير الرقمية مع الاحتفاظ بـ +
    String cleaned = rawInput.replaceAll(RegExp(r'[^\d+]'), '');

    // تحويل 00 في البداية إلى +
    if (cleaned.startsWith('00')) {
      cleaned = '+${cleaned.substring(2)}';
    }

    // 1. التحقق مما إذا كان الرقم يحتوي على مفتاح دولة دولي
    for (final country in supportedCountries) {
      final rawDial = country.dialCode.replaceAll('+', '');
      if (cleaned.startsWith(country.dialCode)) {
        final local = cleaned.substring(country.dialCode.length);
        return PhoneParseResult(
          country: country,
          localNumber: local,
          errorMessage: _validateLocal(local, country),
        );
      } else if (cleaned.startsWith(rawDial) &&
          cleaned.length >= rawDial.length + country.localLength) {
        final local = cleaned.substring(rawDial.length);
        return PhoneParseResult(
          country: country,
          localNumber: local,
          errorMessage: _validateLocal(local, country),
        );
      }
    }

    // 2. إزالة الصفر المحلي في البداية (إن وجد)
    if (cleaned.startsWith('0')) {
      cleaned = cleaned.substring(1);
    }

    // 3. التحقق من مطابقة الرقم مع الدولة المختارة حالياً
    final error = _validateLocal(cleaned, currentlySelected);
    return PhoneParseResult(
      country: currentlySelected,
      localNumber: cleaned,
      errorMessage: error,
    );
  }

  static String? _validateLocal(String localNumber, CountryPhoneRule country) {
    if (localNumber.isEmpty) return 'يرجى إدخال رقم الهاتف';
    if (!country.localPattern.hasMatch(localNumber)) {
      return 'الرجاء اختيار الرقم الصحيح';
    }
    return null;
  }
}

class PhoneParseResult {
  final CountryPhoneRule country;
  final String localNumber;
  final String? errorMessage;

  PhoneParseResult({
    required this.country,
    required this.localNumber,
    this.errorMessage,
  });

  bool get isValid => errorMessage == null;
}

/// ويدجت جاهزة للاستخدام في تطبيق الوكيل ولوحة التفعيل
class SmartPhoneInputField extends StatefulWidget {
  final void Function(String dialCode, String localNumber, bool isValid)
      onChanged;
  final String label;

  const SmartPhoneInputField({
    super.key,
    required this.onChanged,
    this.label = 'رقم الهاتف',
  });

  @override
  State<SmartPhoneInputField> createState() => _SmartPhoneInputFieldState();
}

class _SmartPhoneInputFieldState extends State<SmartPhoneInputField> {
  final TextEditingController _controller = TextEditingController();
  CountryPhoneRule _selectedCountry = PhoneSmartParser.supportedCountries.first;
  String? _errorText;

  void _handleTextChange(String value) {
    final result = PhoneSmartParser.parseOnPaste(value, _selectedCountry);

    setState(() {
      _selectedCountry = result.country;
      _errorText = result.errorMessage;
      if (_controller.text != result.localNumber) {
        _controller.value = TextEditingValue(
          text: result.localNumber,
          selection:
              TextSelection.collapsed(offset: result.localNumber.length),
        );
      }
    });

    widget.onChanged(
      _selectedCountry.dialCode,
      result.localNumber,
      result.isValid,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // قائمة اختيار علم ومفتاح الدولة
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              border: Border.all(color: Colors.grey.shade400),
              borderRadius: BorderRadius.circular(10),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<CountryPhoneRule>(
                value: _selectedCountry,
                items: PhoneSmartParser.supportedCountries.map((country) {
                  return DropdownMenuItem(
                    value: country,
                    child: Text(
                      '${country.flagEmoji} ${country.dialCode}',
                      textDirection: TextDirection.ltr,
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  );
                }).toList(),
                onChanged: (newCountry) {
                  if (newCountry != null) {
                    setState(() => _selectedCountry = newCountry);
                    _handleTextChange(_controller.text);
                  }
                },
              ),
            ),
          ),
          const SizedBox(width: 10),
          // خانة رقم الهاتف
          Expanded(
            child: TextField(
              controller: _controller,
              keyboardType: TextInputType.phone,
              textDirection: TextDirection.ltr,
              onChanged: _handleTextChange,
              decoration: InputDecoration(
                labelText: widget.label,
                errorText: _errorText,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                prefixIcon: const Icon(Icons.phone_android),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
