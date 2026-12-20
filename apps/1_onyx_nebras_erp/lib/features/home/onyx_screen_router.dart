import 'package:flutter/material.dart';
import '../../core/i18n/app_localizations.dart';
import '../../core/sync_engine/sync_engine.dart';
import '../accounts/general_ledger_screen.dart';
import '../accounts/payment_vouchers_screen.dart';
import '../accounts/receipt_vouchers_screen.dart';
import '../enterprise/enterprise_control_screen.dart';
import '../inventory/items_screen.dart';
import '../partners/partners_screen.dart';
import '../permissions/staff_permissions_screen.dart';
import '../pos_sales/pos_screen.dart';
import '../purchases/purchases_screen.dart';
import '../reports/reports_center_screen.dart';
import '../settings/backup_and_settings_screen.dart';
import '../settings/printer_settings_screen.dart';
import 'dashboard_home_view.dart';
import 'shell_models.dart';

/// الموجّه المركزي لجميع شاشات نظام أونكس نبراس (Onyx Nebras ERP)
/// متطابق بالكامل مع مسارات `OnyxRoutes` في `shell_models.dart`
class OnyxScreenRouter {
  OnyxScreenRouter._();

  static Widget buildScreen({
    required String route,
    required Map<String, dynamic> activationRecord,
    required StaffSession staffSession,
    required SyncEngine syncEngine,
    ValueChanged<String>? onNavigate,
  }) {
    final isManager = staffSession.isManager;
    final canViewReports = isManager || staffSession.canViewReports;

    switch (route) {
      // 1. الرئيسية
      case OnyxRoutes.dashboard:
        return DashboardHomeView(
          activationRecord: activationRecord,
          staffSession: staffSession,
          syncEngine: syncEngine,
          onNavigate: onNavigate,
        );

      // 2. المبيعات والمشتريات
      case OnyxRoutes.posSales:
        return PosScreen(
          activationRecord: activationRecord,
          staffSession: staffSession,
          syncEngine: syncEngine,
        );

      case OnyxRoutes.purchases:
        if (!isManager) return const _OnyxAccessDeniedView(managerOnly: true);
        return PurchasesScreen(
          activationRecord: activationRecord,
          staffSession: staffSession,
          syncEngine: syncEngine,
        );

      // 3. المخزون والأصناف والباركود
      case OnyxRoutes.items:
        if (!isManager) return const _OnyxAccessDeniedView(managerOnly: true);
        return ItemsScreen(
          activationRecord: activationRecord,
          staffSession: staffSession,
          syncEngine: syncEngine,
        );

      case OnyxRoutes.itemGroups:
        if (!isManager) return const _OnyxAccessDeniedView(managerOnly: true);
        return ItemsScreen(
          activationRecord: activationRecord,
          staffSession: staffSession,
          syncEngine: syncEngine,
          startOnGroupsTab: true,
        );

      case OnyxRoutes.itemInquiry:
        return ItemsScreen(
          activationRecord: activationRecord,
          staffSession: staffSession,
          syncEngine: syncEngine,
          inquiryOnly: true,
        );

      case OnyxRoutes.barcodeCenter:
        if (!isManager) return const _OnyxAccessDeniedView(managerOnly: true);
        return ItemsScreen(
          activationRecord: activationRecord,
          staffSession: staffSession,
          syncEngine: syncEngine,
        );

      // 4. الشركاء (العملاء والموردون)
      case OnyxRoutes.customers:
        return PartnersScreen(
          activationRecord: activationRecord,
          staffSession: staffSession,
          syncEngine: syncEngine,
          initialPartnerType: 'customer',
        );

      case OnyxRoutes.suppliers:
        if (!isManager) return const _OnyxAccessDeniedView(managerOnly: true);
        return PartnersScreen(
          activationRecord: activationRecord,
          staffSession: staffSession,
          syncEngine: syncEngine,
          initialPartnerType: 'supplier',
        );

      // 5. الحسابات والسندات
      case OnyxRoutes.receiptVouchers:
        return ReceiptVouchersScreen(
          activationRecord: activationRecord,
          staffSession: staffSession,
          syncEngine: syncEngine,
        );

      case OnyxRoutes.paymentVouchers:
        if (!isManager) return const _OnyxAccessDeniedView(managerOnly: true);
        return PaymentVouchersScreen(
          activationRecord: activationRecord,
          staffSession: staffSession,
          syncEngine: syncEngine,
        );

      case OnyxRoutes.generalLedger:
        if (!isManager) return const _OnyxAccessDeniedView(managerOnly: true);
        return GeneralLedgerScreen(
          activationRecord: activationRecord,
          staffSession: staffSession,
          syncEngine: syncEngine,
        );

      // 6. التقارير
      case OnyxRoutes.reportsCenter:
        if (!canViewReports) {
          return const _OnyxAccessDeniedView(managerOnly: false);
        }
        return ReportsCenterScreen(
          activationRecord: activationRecord,
          staffSession: staffSession,
          syncEngine: syncEngine,
        );

      // 7. الإعدادات والتحكم المؤسسي
      case OnyxRoutes.staffPermissions:
        if (!isManager) return const _OnyxAccessDeniedView(managerOnly: true);
        return StaffPermissionsScreen(
          activationRecord: activationRecord,
          staffSession: staffSession,
          syncEngine: syncEngine,
        );

      case OnyxRoutes.settingsPrinter:
        if (!isManager) return const _OnyxAccessDeniedView(managerOnly: true);
        return PrinterSettingsScreen(
          activationRecord: activationRecord,
          staffSession: staffSession,
          syncEngine: syncEngine,
        );

      case OnyxRoutes.settingsBackup:
        if (!isManager) return const _OnyxAccessDeniedView(managerOnly: true);
        return BackupAndSettingsScreen(
          activationRecord: activationRecord,
          staffSession: staffSession,
          syncEngine: syncEngine,
        );

      case OnyxRoutes.settingsEnterprise:
        if (!isManager) return const _OnyxAccessDeniedView(managerOnly: true);
        return EnterpriseControlScreen(
          activationRecord: activationRecord,
          staffSession: staffSession,
          syncEngine: syncEngine,
        );

      // المسار الافتراضي
      default:
        return DashboardHomeView(
          activationRecord: activationRecord,
          staffSession: staffSession,
          syncEngine: syncEngine,
          onNavigate: onNavigate,
        );
    }
  }
}

/// شاشة منع الوصول عند محاولة فتح مسار لا يملك الموظف صلاحيته
class _OnyxAccessDeniedView extends StatelessWidget {
  final bool managerOnly;

  const _OnyxAccessDeniedView({required this.managerOnly});

  @override
  Widget build(BuildContext context) {
    final lc = LocaleController.instance;
    final isAr = lc.isArabic;

    return Directionality(
      textDirection: lc.direction,
      child: Scaffold(
        backgroundColor: const Color(0xFF101820),
        body: Center(
          child: Container(
            constraints: const BoxConstraints(maxWidth: 420),
            margin: const EdgeInsets.all(24),
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: const Color(0xFF18222C),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: Colors.redAccent.withValues(alpha: 0.4),
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.lock_outline_rounded,
                  color: Colors.redAccent,
                  size: 48,
                ),
                const SizedBox(height: 12),
                Text(
                  isAr ? 'غير مصرح لك بالوصول' : 'Access Denied',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  managerOnly
                      ? (isAr
                          ? 'هذه الشاشة متاحة لحساب المدير فقط.'
                          : 'This screen is restricted to manager accounts.')
                      : (isAr
                          ? 'لا تملك صلاحية عرض التقارير في حسابك الحالي.'
                          : 'You do not have permission to view reports.'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white70, fontSize: 13),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
