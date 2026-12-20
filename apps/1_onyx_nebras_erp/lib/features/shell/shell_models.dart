import 'dart:convert';
import 'package:flutter/material.dart';
import '../permissions/staff_permissions_screen.dart';

/// لوحة ألوان الواجهة مع دعم التبديل الفوري بين الوضع الداكن والفاتح
class OnyxShellColors {
  final bool isDark;

  const OnyxShellColors(this.isDark);

  Color get bg => isDark ? const Color(0xFF101820) : const Color(0xFFF3F6F9);
  Color get surface => isDark ? const Color(0xFF18222C) : Colors.white;
  Color get surfaceAlt =>
      isDark ? const Color(0xFF1E2B37) : const Color(0xFFE8EEF4);
  Color get tabBarBg =>
      isDark ? const Color(0xFF141D26) : const Color(0xFFE2E8F0);
  Color get border =>
      isDark ? Colors.white.withValues(alpha: 0.08) : Colors.black12;
  Color get textPrimary => isDark ? Colors.white : const Color(0xFF101820);
  Color get textSecondary =>
      isDark ? Colors.white70 : const Color(0xFF475569);
  Color get textMuted => isDark ? Colors.white38 : const Color(0xFF64748B);
  Color get accent => Colors.amber.shade700;
  Color get accentSoft =>
      isDark ? Colors.amberAccent : Colors.amber.shade900;
  Color get cyan => isDark ? Colors.cyanAccent : const Color(0xFF007B8F);
  Color get teal => Colors.teal.shade600;
  Color get danger => isDark ? Colors.redAccent : Colors.red.shade700;
}

/// عنصر فرعي يفتح كتبويب مستقل داخل منطقة العمل
class ShellMenuItem {
  final String routeId;
  final String title;
  final IconData icon;
  final String groupId;
  final bool managerOnly;
  final bool requiresReports;
  final bool closable;
  final String? subDepartment;

  const ShellMenuItem({
    required this.routeId,
    required this.title,
    required this.icon,
    required this.groupId,
    this.managerOnly = false,
    this.requiresReports = false,
    this.closable = true,
    this.subDepartment,
  });
}

/// مجموعة رئيسية داخل القائمة الجانبية
class ShellModuleGroup {
  final String id;
  final String title;
  final IconData icon;
  final List<ShellMenuItem> items;

  const ShellModuleGroup({
    required this.id,
    required this.title,
    required this.icon,
    required this.items,
  });
}

/// أسماء افتراضية للقطاعات في حال تشغيل النظام أوفلاين بدون join جدول sectors
const Map<String, String> kDefaultSectorNames = {
  'electronics_mobile': 'محلات الإلكترونيات ومستلزمات الهواتف الذكية',
  'supermarket': 'محلات السوبر ماركت والمواد الغذائية',
  'household_goods': 'محلات الأدوات المنزلية والكهربائية',
  'auto_workshops': 'ورش السيارات والدراجات النارية والمعدات الثقيلة',
  'clothing_fashion': 'محلات الملابس والأزياء',
  'hospitals_clinics': 'المستشفيات والعيادات الطبية',
  'pharmacies': 'الصيدليات والمستلزمات الطبية',
  'libraries': 'المكتبات والقرطاسية',
  'cosmetics_perfumes': 'محلات إكسسوارات التجميل والعطور',
  'restaurants_cafes': 'المطاعم والكافيهات',
};

/// أقسام فرعية افتراضية مطابقة لجدول sectors في schema.sql
const Map<String, List<String>> kDefaultSubDepartments = {
  'electronics_mobile': [
    'قسم الصيانة',
    'قسم البرمجة',
    'قسم الجوالات',
    'قسم الإكسسوارات',
    'قسم اللواحق وقطع الغيار',
  ],
  'supermarket': [
    'المواد الغذائية',
    'المجمدات',
    'المنظفات',
    'المشروبات',
    'قسم الوزن والباركود',
  ],
  'household_goods': [
    'أدوات المطبخ',
    'أجهزة كهربائية',
    'أواني منزلية',
    'بلاستيكيات',
  ],
  'auto_workshops': [
    'صيانة ميكانيك',
    'كهرباء سيارات',
    'قطع غيار',
    'كروت عمل وأجور يد',
  ],
  'clothing_fashion': [
    'قسم رجالي',
    'قسم نسائي',
    'قسم أطفال ولادي',
    'قسم أطفال بناتي',
  ],
  'hospitals_clinics': [
    'الاستقبال والمرضى',
    'العيادات الخارجية',
    'المختبر والأشعة',
    'الصيدلية الداخلية',
  ],
  'pharmacies': [
    'أدوية بوصفة',
    'أدوية عامة',
    'مستلزمات طبية',
    'عناية شخصية',
  ],
  'libraries': [
    'كتب',
    'قرطاسية مدرسية',
    'أدوات مكتبية',
    'خدمات طباعة وتصوير',
  ],
  'cosmetics_perfumes': [
    'عطور',
    'مكياج',
    'عناية بالبشرة',
    'إكسسوارات نسائية',
  ],
  'restaurants_cafes': [
    'طلبات داخلية وطاولات',
    'سفري',
    'توصيل',
    'مطبخ ومكونات',
  ],
};

String extractSectorId(Map<String, dynamic> activationRecord) {
  return activationRecord['sector_id'] as String? ?? 'electronics_mobile';
}

String extractSectorName(Map<String, dynamic> activationRecord) {
  final sectorMap = activationRecord['sectors'];
  if (sectorMap is Map<String, dynamic>) {
    final name = sectorMap['name_ar'] as String?;
    if (name != null && name.trim().isNotEmpty) return name.trim();
  }
  final id = extractSectorId(activationRecord);
  return kDefaultSectorNames[id] ?? id;
}

List<String> extractSubDepartments(Map<String, dynamic> activationRecord) {
  final sectorMap = activationRecord['sectors'];
  if (sectorMap is Map<String, dynamic>) {
    final raw = sectorMap['sub_departments'];
    if (raw is List && raw.isNotEmpty) {
      return raw.map((e) => e.toString()).toList();
    }
    if (raw is String && raw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List && decoded.isNotEmpty) {
          return decoded.map((e) => e.toString()).toList();
        }
      } catch (_) {
        // يُرجع القائمة الافتراضية أدناه
      }
    }
  }
  final id = extractSectorId(activationRecord);
  return kDefaultSubDepartments[id] ?? const ['القسم العام'];
}

IconData _iconForSubDepartment(String label, String sectorId) {
  if (label.contains('صيانة') || label.contains('ميكانيك')) {
    return Icons.build_rounded;
  }
  if (label.contains('برمجة')) return Icons.code_rounded;
  if (label.contains('جوال')) return Icons.smartphone_rounded;
  if (label.contains('إكسسوار')) return Icons.headphones_rounded;
  if (label.contains('كهرباء')) return Icons.electrical_services_rounded;
  if (label.contains('لواحق') || label.contains('قطع')) {
    return Icons.memory_rounded;
  }
  if (label.contains('كروت')) return Icons.assignment_rounded;
  if (label.contains('رجالي') ||
      label.contains('نسائي') ||
      label.contains('أطفال')) {
    return Icons.checkroom_rounded;
  }
  if (label.contains('أدوية') || label.contains('صيدل')) {
    return Icons.medication_rounded;
  }
  if (label.contains('مختبر') || label.contains('عياد')) {
    return Icons.local_hospital_rounded;
  }
  if (label.contains('كتب') || label.contains('قرطاس')) {
    return Icons.menu_book_rounded;
  }
  if (label.contains('عطور') || label.contains('مكياج')) {
    return Icons.auto_fix_high_rounded;
  }
  if (label.contains('طاولات') || label.contains('مطبخ')) {
    return Icons.restaurant_menu_rounded;
  }
  if (sectorId == 'supermarket') return Icons.shopping_basket_rounded;
  return Icons.grid_view_rounded;
}

bool canAccessShellItem(ShellMenuItem item, StaffSession session) {
  if (item.managerOnly && !session.isManager) return false;
  if (item.requiresReports && !session.canViewReports) return false;
  return true;
}

/// بناء هيكل الوحدات الكامل متوافقاً مع القطاع المفعّل وصلاحيات الموظف
List<ShellModuleGroup> buildShellModules(
  Map<String, dynamic> activationRecord,
  StaffSession session,
) {
  final sectorId = extractSectorId(activationRecord);
  final subDepartments = extractSubDepartments(activationRecord);

  final sectorItems = <ShellMenuItem>[
    for (int i = 0; i < subDepartments.length; i++)
      ShellMenuItem(
        routeId: 'sector_sub_$i',
        title: subDepartments[i],
        icon: _iconForSubDepartment(subDepartments[i], sectorId),
        groupId: 'sector_module',
        subDepartment: subDepartments[i],
      ),
  ];

  final allGroups = <ShellModuleGroup>[
    const ShellModuleGroup(
      id: 'dashboard',
      title: 'الرئيسية',
      icon: Icons.dashboard_rounded,
      items: [
        ShellMenuItem(
          routeId: 'dashboard',
          title: 'الرئيسية',
          icon: Icons.dashboard_rounded,
          groupId: 'dashboard',
          closable: false,
        ),
      ],
    ),
    const ShellModuleGroup(
      id: 'pos_sales',
      title: 'المبيعات ونقطة البيع',
      icon: Icons.point_of_sale_rounded,
      items: [
        ShellMenuItem(
          routeId: 'pos_fast',
          title: 'نقطة البيع السريعة (POS)',
          icon: Icons.flash_on_rounded,
          groupId: 'pos_sales',
        ),
        ShellMenuItem(
          routeId: 'sales_invoices',
          title: 'فواتير المبيعات',
          icon: Icons.receipt_long_rounded,
          groupId: 'pos_sales',
        ),
        ShellMenuItem(
          routeId: 'sales_returns',
          title: 'مردودات المبيعات',
          icon: Icons.assignment_return_rounded,
          groupId: 'pos_sales',
        ),
        ShellMenuItem(
          routeId: 'sales_quotes',
          title: 'عروض الأسعار',
          icon: Icons.request_quote_rounded,
          groupId: 'pos_sales',
        ),
        ShellMenuItem(
          routeId: 'pos_shift',
          title: 'إقفال الوردية',
          icon: Icons.lock_clock_rounded,
          groupId: 'pos_sales',
        ),
      ],
    ),
    const ShellModuleGroup(
      id: 'purchases',
      title: 'المشتريات',
      icon: Icons.shopping_cart_rounded,
      items: [
        ShellMenuItem(
          routeId: 'purchase_invoices',
          title: 'فواتير المشتريات',
          icon: Icons.add_shopping_cart_rounded,
          groupId: 'purchases',
          managerOnly: true,
        ),
        ShellMenuItem(
          routeId: 'purchase_returns',
          title: 'مردودات المشتريات',
          icon: Icons.undo_rounded,
          groupId: 'purchases',
          managerOnly: true,
        ),
        ShellMenuItem(
          routeId: 'purchase_orders',
          title: 'طلبات الشراء',
          icon: Icons.playlist_add_check_rounded,
          groupId: 'purchases',
          managerOnly: true,
        ),
        ShellMenuItem(
          routeId: 'purchase_expenses',
          title: 'مصاريف الشراء',
          icon: Icons.local_shipping_rounded,
          groupId: 'purchases',
          managerOnly: true,
        ),
      ],
    ),
    const ShellModuleGroup(
      id: 'inventory',
      title: 'المخزون والأصناف',
      icon: Icons.inventory_2_rounded,
      items: [
        ShellMenuItem(
          routeId: 'items_inquiry',
          title: 'استعلام السعر والكمية',
          icon: Icons.search_rounded,
          groupId: 'inventory',
        ),
        ShellMenuItem(
          routeId: 'item_groups',
          title: 'مجموعات الأصناف',
          icon: Icons.category_rounded,
          groupId: 'inventory',
          managerOnly: true,
        ),
        ShellMenuItem(
          routeId: 'items_card',
          title: 'بطاقة الصنف',
          icon: Icons.inventory_rounded,
          groupId: 'inventory',
          managerOnly: true,
        ),
        ShellMenuItem(
          routeId: 'stock_in',
          title: 'أوامر التوريد المخزني',
          icon: Icons.move_to_inbox_rounded,
          groupId: 'inventory',
          managerOnly: true,
        ),
        ShellMenuItem(
          routeId: 'stock_out',
          title: 'أوامر الصرف المخزني',
          icon: Icons.outbox_rounded,
          groupId: 'inventory',
          managerOnly: true,
        ),
        ShellMenuItem(
          routeId: 'stock_count',
          title: 'الجرد والتسويات',
          icon: Icons.fact_check_rounded,
          groupId: 'inventory',
          managerOnly: true,
        ),
        ShellMenuItem(
          routeId: 'barcode_print',
          title: 'طباعة ملصقات الباركود',
          icon: Icons.qr_code_2_rounded,
          groupId: 'inventory',
          managerOnly: true,
        ),
      ],
    ),
    const ShellModuleGroup(
      id: 'partners',
      title: 'العملاء والموردون',
      icon: Icons.groups_rounded,
      items: [
        ShellMenuItem(
          routeId: 'customers',
          title: 'دليل العملاء',
          icon: Icons.people_alt_rounded,
          groupId: 'partners',
          managerOnly: true,
        ),
        ShellMenuItem(
          routeId: 'suppliers',
          title: 'دليل الموردين',
          icon: Icons.storefront_rounded,
          groupId: 'partners',
          managerOnly: true,
        ),
        ShellMenuItem(
          routeId: 'account_statement',
          title: 'كشف الحساب',
          icon: Icons.article_rounded,
          groupId: 'partners',
          managerOnly: true,
        ),
        ShellMenuItem(
          routeId: 'debts_aging',
          title: 'متابعة الديون والآجل',
          icon: Icons.account_balance_wallet_rounded,
          groupId: 'partners',
          managerOnly: true,
        ),
        ShellMenuItem(
          routeId: 'partner_vouchers',
          title: 'سندات التحصيل والسداد',
          icon: Icons.payments_rounded,
          groupId: 'partners',
          managerOnly: true,
        ),
      ],
    ),
    const ShellModuleGroup(
      id: 'treasury',
      title: 'الصناديق والحسابات',
      icon: Icons.account_balance_rounded,
      items: [
        ShellMenuItem(
          routeId: 'cashboxes_banks',
          title: 'الصناديق والبنوك والبطاقات',
          icon: Icons.credit_card_rounded,
          groupId: 'treasury',
          managerOnly: true,
        ),
        ShellMenuItem(
          routeId: 'receipt_payment_vouchers',
          title: 'سندات القبض والصرف',
          icon: Icons.swap_horiz_rounded,
          groupId: 'treasury',
          managerOnly: true,
        ),
        ShellMenuItem(
          routeId: 'daily_expenses',
          title: 'المصروفات اليومية',
          icon: Icons.money_off_rounded,
          groupId: 'treasury',
          managerOnly: true,
        ),
        ShellMenuItem(
          routeId: 'journal_entries',
          title: 'القيود اليومية',
          icon: Icons.book_rounded,
          groupId: 'treasury',
          managerOnly: true,
        ),
        ShellMenuItem(
          routeId: 'chart_of_accounts',
          title: 'شجرة الحسابات',
          icon: Icons.account_tree_rounded,
          groupId: 'treasury',
          managerOnly: true,
        ),
      ],
    ),
    ShellModuleGroup(
      id: 'sector_module',
      title: 'وحدة القطاع التخصصي',
      icon: Icons.workspaces_rounded,
      items: sectorItems,
    ),
    const ShellModuleGroup(
      id: 'advanced_reports',
      title: 'التقارير المتقدمة',
      icon: Icons.analytics_rounded,
      items: [
        ShellMenuItem(
          routeId: 'report_by_item',
          title: 'تقرير حسب الصنف',
          icon: Icons.inventory_2_outlined,
          groupId: 'advanced_reports',
          requiresReports: true,
        ),
        ShellMenuItem(
          routeId: 'report_by_group',
          title: 'تقرير حسب المجموعة',
          icon: Icons.workspaces_outline,
          groupId: 'advanced_reports',
          requiresReports: true,
        ),
        ShellMenuItem(
          routeId: 'report_by_supplier',
          title: 'تقرير حسب المورد',
          icon: Icons.local_shipping_outlined,
          groupId: 'advanced_reports',
          requiresReports: true,
        ),
        ShellMenuItem(
          routeId: 'report_by_customer',
          title: 'تقرير حسب العميل',
          icon: Icons.person_search_rounded,
          groupId: 'advanced_reports',
          requiresReports: true,
        ),
        ShellMenuItem(
          routeId: 'report_by_invoices',
          title: 'فواتير مبيعات ومشتريات',
          icon: Icons.description_outlined,
          groupId: 'advanced_reports',
          requiresReports: true,
        ),
        ShellMenuItem(
          routeId: 'report_by_stock_move',
          title: 'التوريد والصرف المخزني',
          icon: Icons.compare_arrows_rounded,
          groupId: 'advanced_reports',
          requiresReports: true,
        ),
        ShellMenuItem(
          routeId: 'report_by_expiry',
          title: 'تقرير تاريخ الانتهاء',
          icon: Icons.event_busy_rounded,
          groupId: 'advanced_reports',
          requiresReports: true,
        ),
        ShellMenuItem(
          routeId: 'report_by_reorder',
          title: 'تقرير حد الطلب',
          icon: Icons.warning_amber_rounded,
          groupId: 'advanced_reports',
          requiresReports: true,
        ),
        ShellMenuItem(
          routeId: 'report_cross_filter',
          title: 'تقارير متقاطعة (صنف × مورد/عميل)',
          icon: Icons.filter_alt_rounded,
          groupId: 'advanced_reports',
          requiresReports: true,
        ),
        ShellMenuItem(
          routeId: 'report_financial',
          title: 'الصندوق والربحية وكشف الحساب',
          icon: Icons.query_stats_rounded,
          groupId: 'advanced_reports',
          requiresReports: true,
        ),
      ],
    ),
    const ShellModuleGroup(
      id: 'settings',
      title: 'التهيئة والإعدادات',
      icon: Icons.settings_rounded,
      items: [
        ShellMenuItem(
          routeId: 'settings_company',
          title: 'بيانات المنشأة والقطاع',
          icon: Icons.business_rounded,
          groupId: 'settings',
          managerOnly: true,
        ),
        ShellMenuItem(
          routeId: 'settings_printers',
          title: 'إعدادات الطابعات',
          icon: Icons.print_rounded,
          groupId: 'settings',
          managerOnly: true,
        ),
        ShellMenuItem(
          routeId: 'settings_backup_sync',
          title: 'النسخ الاحتياطي والمزامنة',
          icon: Icons.cloud_sync_rounded,
          groupId: 'settings',
          managerOnly: true,
        ),
        ShellMenuItem(
          routeId: 'settings_permissions',
          title: 'صلاحيات المدير وتقييد الكاشير',
          icon: Icons.admin_panel_settings_rounded,
          groupId: 'settings',
          managerOnly: true,
        ),
      ],
    ),
  ];

  // تصفية العناصر والمجموعات الفارغة تلقائياً حسب صلاحيات الموظف
  final filtered = <ShellModuleGroup>[];
  for (final group in allGroups) {
    final allowedItems =
        group.items.where((item) => canAccessShellItem(item, session)).toList();
    if (allowedItems.isNotEmpty) {
      filtered.add(
        ShellModuleGroup(
          id: group.id,
          title: group.title,
          icon: group.icon,
          items: allowedItems,
        ),
      );
    }
  }
  return filtered;
}
