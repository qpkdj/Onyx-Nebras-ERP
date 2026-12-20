import 'package:flutter/material.dart';

/// تعريف قطاع تجاري/خدمي واحد داخل منظومة أونكس نبراس
class OnyxSectorConfig {
  final String id;
  final String nameAr;
  final String nameEn;
  final String descriptionAr;
  final String descriptionEn;
  final IconData icon;
  final Color accentColor;
  final List<String> subDepartmentsAr;
  final List<String> subDepartmentsEn;
  final bool supportsExpiryTracking;
  final bool supportsSerialOrImei;
  final bool supportsWorkOrders;
  final bool supportsPatientOrPrescription;

  const OnyxSectorConfig({
    required this.id,
    required this.nameAr,
    required this.nameEn,
    required this.descriptionAr,
    required this.descriptionEn,
    required this.icon,
    required this.accentColor,
    required this.subDepartmentsAr,
    required this.subDepartmentsEn,
    this.supportsExpiryTracking = false,
    this.supportsSerialOrImei = false,
    this.supportsWorkOrders = false,
    this.supportsPatientOrPrescription = false,
  });

  String name({required bool isArabic}) => isArabic ? nameAr : nameEn;
  String description({required bool isArabic}) =>
      isArabic ? descriptionAr : descriptionEn;
  List<String> subDepartments({required bool isArabic}) =>
      isArabic ? subDepartmentsAr : subDepartmentsEn;
}

/// المرجع الموحد لجميع القطاعات وتقسيماتها الفرعية في أونكس نبراس
class OnyxSectorsConfig {
  OnyxSectorsConfig._();

  static const String defaultSectorId = 'mobile_electronics';

  static const List<OnyxSectorConfig> sectors = [
    OnyxSectorConfig(
      id: 'mobile_electronics',
      nameAr: 'الجوالات والإلكترونيات',
      nameEn: 'Mobile & Electronics',
      descriptionAr: 'إدارة الأجهزة، السريالات/IMEI، الإكسسوارات، والصيانة',
      descriptionEn: 'Devices, serials/IMEI, accessories, and repairs',
      icon: Icons.smartphone_rounded,
      accentColor: Color(0xFF00BFA5),
      subDepartmentsAr: ['هواتف جديدة', 'مستعمل', 'إكسسوارات', 'قطع صيانة', 'بطاقات وشحن'],
      subDepartmentsEn: ['New Phones', 'Used', 'Accessories', 'Spare Parts', 'Top-ups'],
      supportsSerialOrImei: true,
    ),
    OnyxSectorConfig(
      id: 'supermarket',
      nameAr: 'السوبرماركت والمواد الغذائية',
      nameEn: 'Supermarket & Grocery',
      descriptionAr: 'نقاط بيع سريعة، باركود الميزان، الصلاحية، والدفعات',
      descriptionEn: 'Fast POS, scale barcodes, expiry, and batches',
      icon: Icons.shopping_cart_rounded,
      accentColor: Color(0xFFFFB300),
      subDepartmentsAr: ['معلبات', 'ألبان ومبردات', 'مشروبات', 'مخبوزات', 'منظفات'],
      subDepartmentsEn: ['Canned', 'Dairy', 'Beverages', 'Bakery', 'Cleaning'],
      supportsExpiryTracking: true,
    ),
    OnyxSectorConfig(
      id: 'household_goods',
      nameAr: 'الأدوات المنزلية والكهربائية',
      nameEn: 'Household & Appliances',
      descriptionAr: 'أطقم المطبخ، الأجهزة المنزلية، الضمان، والتقسيط',
      descriptionEn: 'Kitchenware, appliances, warranty, and installments',
      icon: Icons.kitchen_rounded,
      accentColor: Color(0xFF29B6F6),
      subDepartmentsAr: ['أواني طبخ', 'أجهزة كهربائية', 'بلاستيك', 'زجاجيات', 'مستلزمات ضيافة'],
      subDepartmentsEn: ['Cookware', 'Appliances', 'Plastics', 'Glassware', 'Hosting'],
      supportsSerialOrImei: true,
    ),
    OnyxSectorConfig(
      id: 'workshops_heavy',
      nameAr: 'الورش والمركبات والمعدات الثقيلة',
      nameEn: 'Auto & Heavy Workshops',
      descriptionAr: 'أوامر العمل، قطع الغيار، أجور الفنيين، وفواتير الصيانة',
      descriptionEn: 'Work orders, spare parts, labor, and service invoices',
      icon: Icons.build_circle_rounded,
      accentColor: Color(0xFFFF7043),
      subDepartmentsAr: ['قطع غيار', 'زيوت وفلاتر', 'إطارات وبطاريات', 'أجور ميكانيك', 'كهرباء وبرمجة'],
      subDepartmentsEn: ['Spare Parts', 'Oils & Filters', 'Tires & Batteries', 'Labor', 'Diagnostics'],
      supportsWorkOrders: true,
    ),
    OnyxSectorConfig(
      id: 'apparel_fashion',
      nameAr: 'الملابس والأزياء والأحذية',
      nameEn: 'Apparel & Footwear',
      descriptionAr: 'المقاسات، الألوان، المواسم، وملصقات الباركود',
      descriptionEn: 'Sizes, colors, seasons, and barcode tags',
      icon: Icons.checkroom_rounded,
      accentColor: Color(0xFFEC407A),
      subDepartmentsAr: ['رجالي', 'نسائي', 'أطفال', 'أحذية', 'إكسسوارات أزياء'],
      subDepartmentsEn: ['Men', 'Women', 'Kids', 'Footwear', 'Accessories'],
    ),
    OnyxSectorConfig(
      id: 'pharmacies_hospitals',
      nameAr: 'الصيدليات والمراكز الطبية',
      nameEn: 'Pharmacies & Clinics',
      descriptionAr: 'التشغيلات، تواريخ الانتهاء، الوصفات، والخدمات الطبية',
      descriptionEn: 'Batches, expiry dates, prescriptions, and care fees',
      icon: Icons.local_pharmacy_rounded,
      accentColor: Color(0xFF66BB6A),
      subDepartmentsAr: ['أدوية', 'مستلزمات طبية', 'عناية شخصية', 'كشوفات', 'مختبر'],
      subDepartmentsEn: ['Medications', 'Supplies', 'Personal Care', 'Consultations', 'Lab'],
      supportsExpiryTracking: true,
      supportsPatientOrPrescription: true,
    ),
    OnyxSectorConfig(
      id: 'libraries_stationery',
      nameAr: 'المكتبات والقرطاسية',
      nameEn: 'Libraries & Stationery',
      descriptionAr: 'الكتب، الأدوات المدرسية، التصوير، والطباعة',
      descriptionEn: 'Books, school supplies, copying, and printing',
      icon: Icons.menu_book_rounded,
      accentColor: Color(0xFFAB47BC),
      subDepartmentsAr: ['كتب ومراجع', 'دفاتر وأقلام', 'مستلزمات مكتبية', 'خدمات طباعة'],
      subDepartmentsEn: ['Books', 'Notebooks & Pens', 'Office', 'Print Services'],
    ),
    OnyxSectorConfig(
      id: 'cosmetics_perfumes',
      nameAr: 'العطور ومستحضرات التجميل',
      nameEn: 'Perfumes & Cosmetics',
      descriptionAr: 'العطور الشرقية والفرنسية، التركيبات، والتعبئة',
      descriptionEn: 'Oud, perfumes, blends, and cosmetics',
      icon: Icons.spa_rounded,
      accentColor: Color(0xFFD4AF37),
      subDepartmentsAr: ['عود وبخور', 'عطور فرنسية', 'زيوت عطرية', 'مكياج وعناية'],
      subDepartmentsEn: ['Oud & Bakhoor', 'Perfumes', 'Essential Oils', 'Cosmetics'],
      supportsExpiryTracking: true,
    ),
  ];

  static OnyxSectorConfig resolveById(String? rawId) {
    final normalized = (rawId ?? '').trim().toLowerCase();
    if (normalized.isEmpty) return sectors.first;

    for (final s in sectors) {
      if (s.id.toLowerCase() == normalized) return s;
    }

    // مطابقة مرنة لأسماء قديمة أو عربية
    if (normalized.contains('mobile') || normalized.contains('جوال')) {
      return sectors[0];
    }
    if (normalized.contains('super') || normalized.contains('market') || normalized.contains('غذائ')) {
      return sectors[1];
    }
    if (normalized.contains('house') || normalized.contains('منزل')) {
      return sectors[2];
    }
    if (normalized.contains('work') || normalized.contains('auto') || normalized.contains('ورش')) {
      return sectors[3];
    }
    if (normalized.contains('cloth') || normalized.contains('ملابس')) {
      return sectors[4];
    }
    if (normalized.contains('hosp') || normalized.contains('pharm') || normalized.contains('طب')) {
      return sectors[5];
    }
    if (normalized.contains('libr') || normalized.contains('مكتب')) {
      return sectors[6];
    }
    if (normalized.contains('perf') || normalized.contains('عطر') || normalized.contains('تجميل')) {
      return sectors[7];
    }

    return sectors.first;
  }
}
