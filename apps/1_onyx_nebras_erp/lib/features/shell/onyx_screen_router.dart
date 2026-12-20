import 'package:flutter/material.dart';
import '../../core/sync_engine/sync_engine.dart';
import '../inventory/items_screen.dart';
import '../permissions/staff_permissions_screen.dart';
import '../pos_sales/pos_screen.dart';
import '../settings/branches_screen.dart';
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
}) {
  switch (item.routeId) {
    case 'pos_fast':
      return PosScreen(
        key: const ValueKey('pos_fast'),
        activationRecord: activation,
        staffSession: session,
        syncEngine: syncEngine,
        onPrintReceipt: onPrintReceipt,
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

    default:
      return null;
  }
}
