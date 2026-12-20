import 'package:flutter/material.dart';

/// تعريف مسارات التنقل المركزية في نظام أونكس نبراس (Onyx Nebras ERP)
/// يجب أن تتطابق هذه القيم مع `onyx_screen_router.dart`
abstract class OnyxRoutes {
  static const String dashboard = 'dashboard';
  static const String posSales = 'pos_sales';
  static const String purchases = 'purchases';

  // المخزون والأصناف والباركود
  static const String items = 'items';
  static const String itemGroups = 'item_groups';
  static const String itemInquiry = 'item_inquiry';
  static const String barcodeCenter = 'barcode_center';

  // الشركاء (العملاء والموردون)
  static const String customers = 'customers';
  static const String suppliers = 'suppliers';

  // الحسابات والسندات
  static const String receiptVouchers = 'receipt_vouchers';
  static const String paymentVouchers = 'payment_vouchers';
  static const String generalLedger = 'general_ledger';

  // التقارير
  static const String reportsCenter = 'reports_center';

  // الإعدادات والتحكم
  static const String staffPermissions = 'staff_permissions';
  static const String settingsPrinter = 'settings_printer';
  static const String settingsBackup = 'settings_backup';
  static const String settingsEnterprise = 'settings_enterprise';
}

/// فئات تجميع عناصر القائمة الجانبية (Sidebar)
enum OnyxNavSection {
  main,
  salesAndPurchases,
  inventory,
  partnersAndAccounts,
  reports,
  settings,
}

/// عنصر تنقل داخل القائمة الرئيسية للنظام
class OnyxNavItem {
  final String route;
  final String titleAr;
  final String titleEn;
  final IconData icon;
  final OnyxNavSection section;
  final bool managerOnly;
  final bool requiresReportsPermission;
  final bool startOnGroupsTab;
  final bool inquiryOnly;

  const OnyxNavItem({
    required this.route,
    required this.titleAr,
    required this.titleEn,
    required this.icon,
    required this.section,
    this.managerOnly = false,
    this.requiresReportsPermission = false,
    this.startOnGroupsTab = false,
    this.inquiryOnly = false,
  });

  String title({required bool isArabic}) => isArabic ? titleAr : titleEn;
}

/// القائمة الموحدة لجميع شاشات أونكس نبراس
class OnyxMenuCatalog {
  static const List<OnyxNavItem> items = [
    // 1. الرئيسية
    OnyxNavItem(
      route: OnyxRoutes.dashboard,
      titleAr: 'لوحة التحكم',
      titleEn: 'Dashboard',
      icon: Icons.dashboard_rounded,
      section: OnyxNavSection.main,
    ),

    // 2. المبيعات والمشتريات
    OnyxNavItem(
      route: OnyxRoutes.posSales,
      titleAr: 'نقطة البيع (POS)',
      titleEn: 'Point of Sale',
      icon: Icons.point_of_sale_rounded,
      section: OnyxNavSection.salesAndPurchases,
    ),
    OnyxNavItem(
      route: OnyxRoutes.purchases,
      titleAr: 'فواتير المشتريات',
      titleEn: 'Purchase Invoices',
      icon: Icons.shopping_cart_checkout_rounded,
      section: OnyxNavSection.salesAndPurchases,
      managerOnly: true,
    ),

    // 3. المخزون والأصناف والباركود
    OnyxNavItem(
      route: OnyxRoutes.items,
      titleAr: 'الأصناف والمخزون',
      titleEn: 'Items & Inventory',
      icon: Icons.inventory_2_rounded,
      section: OnyxNavSection.inventory,
      managerOnly: true,
    ),
    OnyxNavItem(
      route: OnyxRoutes.itemGroups,
      titleAr: 'مجموعات الأصناف',
      titleEn: 'Item Groups',
      icon: Icons.folder_copy_rounded,
      section: OnyxNavSection.inventory,
      managerOnly: true,
      startOnGroupsTab: true,
    ),
    OnyxNavItem(
      route: OnyxRoutes.itemInquiry,
      titleAr: 'الاستعلام عن الأسعار',
      titleEn: 'Price Inquiry',
      icon: Icons.manage_search_rounded,
      section: OnyxNavSection.inventory,
      inquiryOnly: true,
    ),
    OnyxNavItem(
      route: OnyxRoutes.barcodeCenter,
      titleAr: 'مركز طباعة الباركود',
      titleEn: 'Barcode Center',
      icon: Icons.qr_code_2_rounded,
      section: OnyxNavSection.inventory,
      managerOnly: true,
    ),

    // 4. الشركاء والحسابات والسندات
    OnyxNavItem(
      route: OnyxRoutes.customers,
      titleAr: 'العملاء والمدينون',
      titleEn: 'Customers',
      icon: Icons.people_alt_rounded,
      section: OnyxNavSection.partnersAndAccounts,
    ),
    OnyxNavItem(
      route: OnyxRoutes.suppliers,
      titleAr: 'الموردون والدائنون',
      titleEn: 'Suppliers',
      icon: Icons.local_shipping_rounded,
      section: OnyxNavSection.partnersAndAccounts,
      managerOnly: true,
    ),
    OnyxNavItem(
      route: OnyxRoutes.receiptVouchers,
      titleAr: 'سندات القبض',
      titleEn: 'Receipt Vouchers',
      icon: Icons.call_received_rounded,
      section: OnyxNavSection.partnersAndAccounts,
    ),
    OnyxNavItem(
      route: OnyxRoutes.paymentVouchers,
      titleAr: 'سندات الصرف',
      titleEn: 'Payment Vouchers',
      icon: Icons.call_made_rounded,
      section: OnyxNavSection.partnersAndAccounts,
      managerOnly: true,
    ),
    OnyxNavItem(
      route: OnyxRoutes.generalLedger,
      titleAr: 'دفتر الأستاذ العام',
      titleEn: 'General Ledger',
      icon: Icons.account_balance_rounded,
      section: OnyxNavSection.partnersAndAccounts,
      managerOnly: true,
    ),

    // 5. التقارير
    OnyxNavItem(
      route: OnyxRoutes.reportsCenter,
      titleAr: 'مركز التقارير المتقدم',
      titleEn: 'Reports Center',
      icon: Icons.analytics_rounded,
      section: OnyxNavSection.reports,
      requiresReportsPermission: true,
    ),

    // 6. الإعدادات والتحكم المؤسسي
    OnyxNavItem(
      route: OnyxRoutes.staffPermissions,
      titleAr: 'الموظفون والصلاحيات',
      titleEn: 'Staff & Permissions',
      icon: Icons.admin_panel_settings_rounded,
      section: OnyxNavSection.settings,
      managerOnly: true,
    ),
    OnyxNavItem(
      route: OnyxRoutes.settingsPrinter,
      titleAr: 'إعدادات الطابعات والباركود',
      titleEn: 'Printer & Barcode Settings',
      icon: Icons.print_rounded,
      section: OnyxNavSection.settings,
      managerOnly: true,
    ),
    OnyxNavItem(
      route: OnyxRoutes.settingsBackup,
      titleAr: 'النسخ الاحتياطي والمزامنة',
      titleEn: 'Backup & Sync',
      icon: Icons.cloud_sync_rounded,
      section: OnyxNavSection.settings,
      managerOnly: true,
    ),
    OnyxNavItem(
      route: OnyxRoutes.settingsEnterprise,
      titleAr: 'التحكم المؤسسي والتراخيص',
      titleEn: 'Enterprise Control',
      icon: Icons.security_rounded,
      section: OnyxNavSection.settings,
      managerOnly: true,
    ),
  ];

  /// تصفية القائمة حسب صلاحيات الجلسة الحالية
  static List<OnyxNavItem> visibleFor({
    required bool isManager,
    required bool canViewReports,
  }) {
    return items.where((item) {
      if (item.managerOnly && !isManager) return false;
      if (item.requiresReportsPermission && !isManager && !canViewReports) {
        return false;
      }
      return true;
    }).toList();
  }
}
