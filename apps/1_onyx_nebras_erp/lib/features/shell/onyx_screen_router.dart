import 'package:flutter/material.dart';
import '../../core/sync_engine/sync_engine.dart';
import '../inventory/items_screen.dart';
import '../partners/partners_screen.dart';
import '../permissions/staff_permissions_screen.dart';
import '../pos_sales/pos_screen.dart';
import '../purchases/purchases_stock_screen.dart';
import '../reports/reports_screen.dart';
import '../settings/backup_and_settings_screen.dart';
import '../settings/branches_screen.dart';
import '../settings/enterprise_control_screen.dart';
import '../settings/printer_settings_screen.dart';
import 'shell_models.dart';

/// يربط معرّفات القائمة الجانبية (`routeId`) بشاشات نظام أونكس نبراس ERP
/// ويعيد `null` عندما تكون الشاشة غير معرّفة أو مقيدة بصلاحيات المستخدم.
Widget? buildOnyxScreen({
  required BuildContext context,
  required ShellMenuItem item,
  required StaffSession session,
  required Map<String, dynamic> activation,
  required SyncEngine syncEngine,
  required void Function(String routeId) openRouteById,
  PrintReceiptCallback? onPrintReceipt,
  Future<void> Function()? onRunSync,
}) {
  // فحص الصلاحيات العام القادم من تعريف عنصر القائمة
  if (item.managerOnly && !session.isManager) {
    return null;
  }
  if (item.requiresReports && !session.isManager && !session.canViewReports) {
    return null;
  }

  final tenantId = activation['id']?.toString() ?? '';

  switch (item.routeId) {
    // ===================== الرئيسية =====================
    case 'dashboard':
      // تُعرض لوحة التحكم الرئيسية مباشرة داخل AppShell
      return null;

    // ===================== المبيعات ونقطة البيع =====================
    case 'pos_fast':
      return PosScreen(
        key: const ValueKey('pos_fast'),
        activationRecord: activation,
        staffSession: session,
        syncEngine: syncEngine,
        onPrintReceipt: onPrintReceipt,
      );

    case 'sales_invoices':
      return ReportsScreen(
        key: const ValueKey('sales_invoices'),
        activationRecord: activation,
        staffSession: session,
        syncEngine: syncEngine,
        initialMode: 'by_invoices',
      );

    // ===================== المشتريات وحركة المخزن =====================
    case 'purchase_invoices':
      return PurchasesStockScreen(
        key: const ValueKey('purchase_invoices'),
        activationRecord: activation,
        staffSession: session,
        syncEngine: syncEngine,
        initialMode: 'purchase',
      );

    case 'stock_in':
      return PurchasesStockScreen(
        key: const ValueKey('stock_in'),
        activationRecord: activation,
        staffSession: session,
        syncEngine: syncEngine,
        initialMode: 'stock_in',
      );

    case 'stock_out':
      return PurchasesStockScreen(
        key: const ValueKey('stock_out'),
        activationRecord: activation,
        staffSession: session,
        syncEngine: syncEngine,
        initialMode: 'stock_out',
      );

    // ===================== الأصناف والمجموعات =====================
    case 'items_card':
      return ItemsScreen(
        key: const ValueKey('items_card'),
        activationRecord: activation,
        staffSession: session,
        syncEngine: syncEngine,
        startOnGroupsTab: false,
        inquiryOnly: false,
      );

    case 'item_groups':
      return ItemsScreen(
        key: const ValueKey('item_groups'),
        activationRecord: activation,
        staffSession: session,
        syncEngine: syncEngine,
        startOnGroupsTab: true,
        inquiryOnly: false,
      );

    case 'items_inquiry':
      return ItemsScreen(
        key: const ValueKey('items_inquiry'),
        activationRecord: activation,
        staffSession: session,
        syncEngine: syncEngine,
        startOnGroupsTab: false,
        inquiryOnly: true,
      );

    // ===================== العملاء والموردون والسندات =====================
    case 'customers':
      return PartnersScreen(
        key: const ValueKey('customers'),
        activationRecord: activation,
        staffSession: session,
        syncEngine: syncEngine,
        initialMode: 'customer',
      );

    case 'suppliers':
      return PartnersScreen(
        key: const ValueKey('suppliers'),
        activationRecord: activation,
        staffSession: session,
        syncEngine: syncEngine,
        initialMode: 'supplier',
      );

    case 'account_statement':
      return PartnersScreen(
        key: const ValueKey('account_statement'),
        activationRecord: activation,
        staffSession: session,
        syncEngine: syncEngine,
        initialMode: 'all',
      );

    case 'partner_vouchers':
      return PartnersScreen(
        key: const ValueKey('partner_vouchers'),
        activationRecord: activation,
        staffSession: session,
        syncEngine: syncEngine,
        initialMode: 'vouchers',
      );

    case 'receipt_payment_vouchers':
      return PartnersScreen(
        key: const ValueKey('receipt_payment_vouchers'),
        activationRecord: activation,
        staffSession: session,
        syncEngine: syncEngine,
        initialMode: 'vouchers',
      );

    // ===================== مركز التقارير =====================
    case 'report_by_item':
      if (!session.isManager && !session.canViewReports) return null;
      return ReportsScreen(
        key: const ValueKey('report_by_item'),
        activationRecord: activation,
        staffSession: session,
        syncEngine: syncEngine,
        initialMode: 'by_item',
      );

    case 'report_by_group':
      if (!session.isManager && !session.canViewReports) return null;
      return ReportsScreen(
        key: const ValueKey('report_by_group'),
        activationRecord: activation,
        staffSession: session,
        syncEngine: syncEngine,
        initialMode: 'by_group',
      );

    case 'report_by_supplier':
      if (!session.isManager && !session.canViewReports) return null;
      return ReportsScreen(
        key: const ValueKey('report_by_supplier'),
        activationRecord: activation,
        staffSession: session,
        syncEngine: syncEngine,
        initialMode: 'by_supplier',
      );

    case 'report_by_customer':
      if (!session.isManager && !session.canViewReports) return null;
      return ReportsScreen(
        key: const ValueKey('report_by_customer'),
        activationRecord: activation,
        staffSession: session,
        syncEngine: syncEngine,
        initialMode: 'by_customer',
      );

    case 'report_by_invoices':
      if (!session.isManager && !session.canViewReports) return null;
      return ReportsScreen(
        key: const ValueKey('report_by_invoices'),
        activationRecord: activation,
        staffSession: session,
        syncEngine: syncEngine,
        initialMode: 'by_invoices',
      );

    case 'report_by_stock_move':
      if (!session.isManager && !session.canViewReports) return null;
      return ReportsScreen(
        key: const ValueKey('report_by_stock_move'),
        activationRecord: activation,
        staffSession: session,
        syncEngine: syncEngine,
        initialMode: 'by_stock_move',
      );

    case 'report_by_expiry':
      if (!session.isManager && !session.canViewReports) return null;
      return ReportsScreen(
        key: const ValueKey('report_by_expiry'),
        activationRecord: activation,
        staffSession: session,
        syncEngine: syncEngine,
        initialMode: 'by_expiry',
      );

    case 'report_by_reorder':
      if (!session.isManager && !session.canViewReports) return null;
      return ReportsScreen(
        key: const ValueKey('report_by_reorder'),
        activationRecord: activation,
        staffSession: session,
        syncEngine: syncEngine,
        initialMode: 'by_reorder',
      );

    case 'report_cross_filter':
      if (!session.isManager && !session.canViewReports) return null;
      return ReportsScreen(
        key: const ValueKey('report_cross_filter'),
        activationRecord: activation,
        staffSession: session,
        syncEngine: syncEngine,
        initialMode: 'cross_filter',
      );

    case 'report_financial':
      if (!session.isManager && !session.canViewReports) return null;
      return ReportsScreen(
        key: const ValueKey('report_financial'),
        activationRecord: activation,
        staffSession: session,
        syncEngine: syncEngine,
        initialMode: 'financial',
      );

    // ===================== الإعدادات والإدارة (للمدير فقط) =====================
    case 'settings_branches':
      if (!session.isManager) return null;
      return BranchesScreen(
        key: const ValueKey('settings_branches'),
        activationRecord: activation,
        staffSession: session,
        syncEngine: syncEngine,
      );

    case 'settings_permissions':
      if (!session.isManager) return null;
      return StaffPermissionsScreen(
        key: const ValueKey('settings_permissions'),
        tenantActivationId: tenantId,
      );

    case 'settings_printers':
      if (!session.isManager) return null;
      return PrinterSettingsScreen(
        key: const ValueKey('settings_printers'),
        activationRecord: activation,
        staffSession: session,
        syncEngine: syncEngine,
      );

    case 'settings_backup_sync':
      if (!session.isManager) return null;
      return BackupAndSettingsScreen(
        key: const ValueKey('settings_backup_sync'),
      );

    case 'settings_enterprise':
      if (!session.isManager) return null;
      return EnterpriseControlScreen(
        key: const ValueKey('settings_enterprise'),
      );

    default:
      return null;
  }
}
