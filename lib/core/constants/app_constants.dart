class AppSector {
  final String code;
  final String nameAr;
  final String nameEn;
  final String metaLabelAr;
  final String metaLabelEn;

  const AppSector({
    required this.code,
    required this.nameAr,
    required this.nameEn,
    required this.metaLabelAr,
    required this.metaLabelEn,
  });

  String label(bool isAr) => isAr ? nameAr : nameEn;
  String metaLabel(bool isAr) => isAr ? metaLabelAr : metaLabelEn;
}

class AppConstants {
  AppConstants._();

  static const String appNameAr = 'أونكس نبراس';
  static const String appNameEn = 'Onyx Nebras ERP';
  static const String brandName = 'نبراس SofT';
  static const String appVersion = '1.0.0';

  static const String supportWhatsApp = '967735114406';
  static const String supportWhatsAppDisplay = '+967 735 114 406';
  static const String supportTelegram = '@softnebras';
  static const String supportTelegramUrl = 'https://t.me/softnebras';

  // Local offline activation secret salt (change before commercial release)
  static const String offlineLicenseSecret = 'NEBRAS_SOFT_ONYX_ERP_V1_2026';

  static const List<String> currencies = <String>['YER', 'SAR', 'USD'];

  static const List<String> paymentMethods = <String>[
    'cash',
    'credit',
    'transfer',
    'visa',
    'mastercard',
  ];

  static String paymentMethodLabel(String code, bool isAr) {
    switch (code) {
      case 'cash':
        return isAr ? 'نقدي' : 'Cash';
      case 'credit':
        return isAr ? 'آجل' : 'Credit';
      case 'transfer':
        return isAr ? 'تحويل بنكي' : 'Transfer';
      case 'visa':
        return isAr ? 'فيزا (Visa)' : 'Visa';
      case 'mastercard':
        return isAr ? 'ماستركارد (Mastercard)' : 'Mastercard';
      default:
        return code;
    }
  }

  static bool isCardPayment(String code) => code == 'visa' || code == 'mastercard';

  static const List<AppSector> sectors = <AppSector>[
    AppSector(
      code: 'electronics',
      nameAr: 'إلكترونيات وهواتف ذكية',
      nameEn: 'Electronics & Mobiles',
      metaLabelAr: 'رقم IMEI / السيريال',
      metaLabelEn: 'IMEI / Serial',
    ),
    AppSector(
      code: 'supermarket',
      nameAr: 'سوبر ماركت ومواد غذائية',
      nameEn: 'Supermarket & Grocery',
      metaLabelAr: 'تاريخ الانتهاء / التشغيلة',
      metaLabelEn: 'Expiry / Batch',
    ),
    AppSector(
      code: 'home_appliances',
      nameAr: 'أدوات منزلية وكهربائيات',
      nameEn: 'Home Appliances',
      metaLabelAr: 'الضمان / الموديل',
      metaLabelEn: 'Warranty / Model',
    ),
    AppSector(
      code: 'auto_workshop',
      nameAr: 'ورش سيارات ومعدات ثقيلة',
      nameEn: 'Auto & Heavy Equipment',
      metaLabelAr: 'رقم القطعة / المركبة',
      metaLabelEn: 'Part / Vehicle No.',
    ),
    AppSector(
      code: 'apparel',
      nameAr: 'ملابس وأزياء وأحذية',
      nameEn: 'Apparel & Fashion',
      metaLabelAr: 'المقاس / اللون',
      metaLabelEn: 'Size / Color',
    ),
    AppSector(
      code: 'hospital',
      nameAr: 'مستشفيات وعيادات وصيدليات',
      nameEn: 'Hospitals & Clinics',
      metaLabelAr: 'التشغيلة / الصلاحية',
      metaLabelEn: 'Batch / Expiry',
    ),
    AppSector(
      code: 'library',
      nameAr: 'مكتبات وقرطاسية',
      nameEn: 'Libraries & Stationery',
      metaLabelAr: 'ISBN / المؤلف',
      metaLabelEn: 'ISBN / Author',
    ),
    AppSector(
      code: 'cosmetics',
      nameAr: 'تجميل وعطور',
      nameEn: 'Cosmetics & Perfumes',
      metaLabelAr: 'التركيز / الانتهاء',
      metaLabelEn: 'Shade / Expiry',
    ),
    AppSector(
      code: 'general',
      nameAr: 'نشاط تجاري عام',
      nameEn: 'General Business',
      metaLabelAr: 'بيان إضافي',
      metaLabelEn: 'Extra Note',
    ),
  ];

  static AppSector sectorByCode(String? code) {
    for (final AppSector s in sectors) {
      if (s.code == code) return s;
    }
    return sectors.first;
  }

  static const List<String> userRoles = <String>[
    'owner',
    'manager',
    'cashier',
    'accountant',
    'storekeeper',
  ];

  static String roleLabel(String role, bool isAr) {
    switch (role) {
      case 'owner':
        return isAr ? 'مالك النظام' : 'Owner';
      case 'manager':
        return isAr ? 'مدير فرع' : 'Manager';
      case 'cashier':
        return isAr ? 'كاشير / مبيعات' : 'Cashier';
      case 'accountant':
        return isAr ? 'محاسب' : 'Accountant';
      case 'storekeeper':
        return isAr ? 'أمين مخزن' : 'Storekeeper';
      default:
        return role;
    }
  }

  static const List<String> permissionKeys = <String>[
    'pos',
    'items',
    'purchases',
    'partners',
    'vouchers',
    'reports',
    'settings',
  ];

  static String permissionLabel(String key, bool isAr) {
    switch (key) {
      case 'pos':
        return isAr ? 'نقطة البيع (POS)' : 'Point of Sale';
      case 'items':
        return isAr ? 'الأصناف والمخزون' : 'Items & Stock';
      case 'purchases':
        return isAr ? 'المشتريات' : 'Purchases';
      case 'partners':
        return isAr ? 'العملاء والموردون' : 'Customers & Suppliers';
      case 'vouchers':
        return isAr ? 'السندات المالية' : 'Vouchers';
      case 'reports':
        return isAr ? 'التقارير والأرباح' : 'Reports';
      case 'settings':
        return isAr ? 'الإعدادات والنسخ الاحتياطي' : 'Settings & Backup';
      default:
        return key;
    }
  }

  static Map<String, bool> defaultPermissionsForRole(String role) {
    switch (role) {
      case 'owner':
      case 'manager':
        return <String, bool>{
          for (final String k in permissionKeys) k: true,
        };
      case 'cashier':
        return <String, bool>{
          'pos': true,
          'items': false,
          'purchases': false,
          'partners': true,
          'vouchers': false,
          'reports': false,
          'settings': false,
        };
      case 'accountant':
        return <String, bool>{
          'pos': false,
          'items': true,
          'purchases': true,
          'partners': true,
          'vouchers': true,
          'reports': true,
          'settings': false,
        };
      case 'storekeeper':
        return <String, bool>{
          'pos': false,
          'items': true,
          'purchases': true,
          'partners': false,
          'vouchers': false,
          'reports': true,
          'settings': false,
        };
      default:
        return <String, bool>{
          for (final String k in permissionKeys) k: false,
        };
    }
  }
}
