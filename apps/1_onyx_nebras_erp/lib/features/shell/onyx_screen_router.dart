import 'package:flutter/material.dart';
import '../../core/sync_engine/sync_engine.dart';
import '../inventory/items_screen.dart';
import '../partners/partners_screen.dart';
import '../permissions/staff_permissions_screen.dart';
import '../pos_sales/pos_screen.dart';
import '../purchases/purchases_stock_screen.dart';
import '../reports/reports_screen.dart';
import '../settings/backup_sync_screen.dart';
import '../settings/barcode_print_screen.dart';
import '../settings/branches_screen.dart';
import '../settings/printer_settings_screen.dart';
import 'shell_models.dart';

typedef PrintReceiptCallback = Future<void> Function(
  String invoiceId,
  Map<String, dynamic> summary,
);

/// يربط معرّفات القائمة الجانبية (routeId) بشاشات النظام الفعلية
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
  Widget? reportRoute(String mode) {
    if (!session.isManager && !session.canViewReports) return null;
    return ReportsScreen(
      key: ValueKey('report_$mode'),
      activationRecord: activation,
      staffSession: session,
      syncEngine: syncEngine,
      initialMode: mode,
    );
  }

  switch (item.routeId) {
    case 'pos_fast':
      return PosScreen(
        key: const ValueKey('pos_fast'),
        activationRecord: activation,
        staffSession: session,
        syncEngine: syncEngine,
        onPrintReceipt: onPrintReceipt,
      );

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

    case 'customers':
      return PartnersScreen(
        key: const ValueKey('customers'),
        activationRecord: activation,
        staffSession: session,
        syncEngine: syncEngine,
        initialType: 'customer',
      );

    case 'suppliers':
      return PartnersScreen(
        key: const ValueKey('suppliers'),
        activationRecord: activation,
        staffSession: session,
        syncEngine: syncEngine,
        initialType: 'supplier',
      );

    case 'items_card':
      return ItemsScreen(
        key: const ValueKey('items_card'),
        activationRecord: activation,
        staffSession: session,
        syncEngine: syncEngine,
      );

    case 'item_groups':
      return ItemsScreen(
        key: const ValueKey('item_groups'),
        activationRecord: activation,
        staffSession: session,
        syncEngine: syncEngine,
        startOnGroupsTab: true,
      );

    case 'items_inquiry':
      return ItemsScreen(
        key: const ValueKey('items_inquiry'),
        activationRecord: activation,
        staffSession: session,
        syncEngine: syncEngine,
        inquiryOnly: true,
      );

    case 'barcode_print':
      return BarcodePrintScreen(
        key: const ValueKey('barcode_print'),
        activationRecord: activation,
        staffSession: session,
        syncEngine: syncEngine,
      );

    // --- مركز التقارير ---
    case 'report_by_item':
      return reportRoute('by_item');
    case 'report_by_group':
      return reportRoute('by_group');
    case 'report_by_supplier':
      return reportRoute('by_supplier');
    case 'report_by_customer':
      return reportRoute('by_customer');
    case 'report_by_invoices':
      return reportRoute('by_invoices');
    case 'report_by_stock_move':
      return reportRoute('by_stock_move');
    case 'report_by_expiry':
      return reportRoute('by_expiry');
    case 'report_by_reorder':
      return reportRoute('by_reorder');
    case 'report_cross_filter':
      return reportRoute('cross_filter');
    case 'report_financial':
      return reportRoute('financial');

    // --- الإعدادات ---
    case 'settings_branches':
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
        tenantActivationId: activation['id']?.toString() ?? '',
      );

    case 'settings_printers':
      return PrinterSettingsScreen(
        key: const ValueKey('settings_printers'),
        activationRecord: activation,
        staffSession: session,
        syncEngine: syncEngine,
      );

    case 'settings_backup_sync':
      if (!session.isManager) return null;
      return BackupSyncScreen(
        key: const ValueKey('settings_backup_sync'),
        activationRecord: activation,
        staffSession: session,
        syncEngine: syncEngine,
        onRunSync: onRunSync,
      );

    default:
      return null;
  }
}
