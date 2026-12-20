import 'package:flutter/material.dart';
import '../../core/i18n/app_localizations.dart';
import '../../core/sync_engine/sync_engine.dart';
import '../dashboard/dashboard_home_screen.dart';
import '../permissions/staff_permissions_screen.dart';
import '../pos_sales/pos_print_bridge.dart';
import '../settings/printer_config_service.dart';
import 'onyx_screen_router.dart';
import 'shell_models.dart';

class _ShellNavEntry {
  final String routeId;
  final String titleAr;
  final String titleEn;
  final IconData icon;
  final String groupAr;
  final String groupEn;
  final bool managerOnly;
  final bool reportsOnly;

  const _ShellNavEntry({
    required this.routeId,
    required this.titleAr,
    required this.titleEn,
    required this.icon,
    required this.groupAr,
    required this.groupEn,
    this.managerOnly = false,
    this.reportsOnly = false,
  });
}

class AppShell extends StatefulWidget {
  final Map<String, dynamic> activationRecord;
  final StaffSession staffSession;
  final SyncEngine syncEngine;
  final Future<void> Function()? onRunSync;
  final VoidCallback? onLogout;

  const AppShell({
    super.key,
    required this.activationRecord,
    required this.staffSession,
    required this.syncEngine,
    this.onRunSync,
    this.onLogout,
  });

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  static const String _dashboardId = 'dashboard';
  static const double _desktopBreakpoint = 960;

  final _lc = LocaleController.instance;
  final _searchCtrl = TextEditingController();
  final _dashboardRefresh = ValueNotifier<int>(0);

  String _menuSearch = '';
  bool _sidebarCollapsed = false;
  bool _syncing = false;
  PrinterSettings _printerBadge = const PrinterSettings();

  late final List<_ShellNavEntry> _allEntries = const [
    _ShellNavEntry(
      routeId: 'dashboard',
      titleAr: 'لوحة المؤشرات',
      titleEn: 'Dashboard',
      icon: Icons.dashboard_rounded,
      groupAr: 'الرئيسية',
      groupEn: 'Home',
    ),
    // --- المبيعات والمشتريات والمخزن ---
    _ShellNavEntry(
      routeId: 'pos_fast',
      titleAr: 'نقطة البيع (POS)',
      titleEn: 'Fast POS',
      icon: Icons.point_of_sale_rounded,
      groupAr: 'العمليات',
      groupEn: 'Operations',
    ),
    _ShellNavEntry(
      routeId: 'purchase_invoices',
      titleAr: 'فواتير المشتريات',
      titleEn: 'Purchase Invoices',
      icon: Icons.shopping_cart_checkout_rounded,
      groupAr: 'العمليات',
      groupEn: 'Operations',
    ),
    _ShellNavEntry(
      routeId: 'stock_in',
      titleAr: 'أمر توريد مخزني',
      titleEn: 'Stock In',
      icon: Icons.move_to_inbox_rounded,
      groupAr: 'العمليات',
      groupEn: 'Operations',
    ),
    _ShellNavEntry(
      routeId: 'stock_out',
      titleAr: 'أمر صرف مخزني',
      titleEn: 'Stock Out',
      icon: Icons.outbox_rounded,
      groupAr: 'العمليات',
      groupEn: 'Operations',
    ),
    // --- العملاء والموردون ---
    _ShellNavEntry(
      routeId: 'customers',
      titleAr: 'العملاء',
      titleEn: 'Customers',
      icon: Icons.people_alt_rounded,
      groupAr: 'الحسابات',
      groupEn: 'Partners',
    ),
    _ShellNavEntry(
      routeId: 'suppliers',
      titleAr: 'الموردون',
      titleEn: 'Suppliers',
      icon: Icons.local_shipping_rounded,
      groupAr: 'الحسابات',
      groupEn: 'Partners',
    ),
    // --- الأصناف والباركود ---
    _ShellNavEntry(
      routeId: 'items_card',
      titleAr: 'بطاقة الأصناف',
      titleEn: 'Items Card',
      icon: Icons.inventory_2_rounded,
      groupAr: 'المخزون والباركود',
      groupEn: 'Inventory',
    ),
    _ShellNavEntry(
      routeId: 'item_groups',
      titleAr: 'مجموعات الأصناف',
      titleEn: 'Item Groups',
      icon: Icons.workspaces_rounded,
      groupAr: 'المخزون والباركود',
      groupEn: 'Inventory',
    ),
    _ShellNavEntry(
      routeId: 'items_inquiry',
      titleAr: 'استعلام الأصناف',
      titleEn: 'Items Inquiry',
      icon: Icons.manage_search_rounded,
      groupAr: 'المخزون والباركود',
      groupEn: 'Inventory',
    ),
    _ShellNavEntry(
      routeId: 'barcode_print',
      titleAr: 'طباعة ملصقات الباركود',
      titleEn: 'Barcode Labels',
      icon: Icons.qr_code_2_rounded,
      groupAr: 'المخزون والباركود',
      groupEn: 'Inventory',
    ),
    // --- مركز التقارير ---
    _ShellNavEntry(
      routeId: 'report_by_item',
      titleAr: 'تقرير حسب الصنف',
      titleEn: 'Report by Item',
      icon: Icons.analytics_rounded,
      groupAr: 'مركز التقارير',
      groupEn: 'Reports',
      reportsOnly: true,
    ),
    _ShellNavEntry(
      routeId: 'report_by_group',
      titleAr: 'تقرير حسب المجموعة',
      titleEn: 'Report by Group',
      icon: Icons.pie_chart_rounded,
      groupAr: 'مركز التقارير',
      groupEn: 'Reports',
      reportsOnly: true,
    ),
    _ShellNavEntry(
      routeId: 'report_by_supplier',
      titleAr: 'تقرير حسب المورد',
      titleEn: 'Report by Supplier',
      icon: Icons.storefront_rounded,
      groupAr: 'مركز التقارير',
      groupEn: 'Reports',
      reportsOnly: true,
    ),
    _ShellNavEntry(
      routeId: 'report_by_customer',
      titleAr: 'تقرير حسب العميل',
      titleEn: 'Report by Customer',
      icon: Icons.assignment_ind_rounded,
      groupAr: 'مركز التقارير',
      groupEn: 'Reports',
      reportsOnly: true,
    ),
    _ShellNavEntry(
      routeId: 'report_by_invoices',
      titleAr: 'تقرير الفواتير',
      titleEn: 'Invoices Report',
      icon: Icons.receipt_rounded,
      groupAr: 'مركز التقارير',
      groupEn: 'Reports',
      reportsOnly: true,
    ),
    _ShellNavEntry(
      routeId: 'report_by_stock_move',
      titleAr: 'حركة المخزون',
      titleEn: 'Stock Movement',
      icon: Icons.swap_horiz_rounded,
      groupAr: 'مركز التقارير',
      groupEn: 'Reports',
      reportsOnly: true,
    ),
    _ShellNavEntry(
      routeId: 'report_by_expiry',
      titleAr: 'تقرير الصلاحيات',
      titleEn: 'Expiry Report',
      icon: Icons.event_busy_rounded,
      groupAr: 'مركز التقارير',
      groupEn: 'Reports',
      reportsOnly: true,
    ),
    _ShellNavEntry(
      routeId: 'report_by_reorder',
      titleAr: 'حد الطلب والنواقص',
      titleEn: 'Reorder Alerts',
      icon: Icons.warning_amber_rounded,
      groupAr: 'مركز التقارير',
      groupEn: 'Reports',
      reportsOnly: true,
    ),
    _ShellNavEntry(
      routeId: 'report_cross_filter',
      titleAr: 'التصفية المتقاطعة',
      titleEn: 'Cross-Filter Report',
      icon: Icons.filter_alt_rounded,
      groupAr: 'مركز التقارير',
      groupEn: 'Reports',
      reportsOnly: true,
    ),
    _ShellNavEntry(
      routeId: 'report_financial',
      titleAr: 'التقرير المالي',
      titleEn: 'Financial Report',
      icon: Icons.account_balance_wallet_rounded,
      groupAr: 'مركز التقارير',
      groupEn: 'Reports',
      reportsOnly: true,
    ),
    // --- الإعدادات والنظام ---
    _ShellNavEntry(
      routeId: 'settings_branches',
      titleAr: 'الفروع والمخازن',
      titleEn: 'Branches',
      icon: Icons.domain_rounded,
      groupAr: 'الإعدادات',
      groupEn: 'Settings',
    ),
    _ShellNavEntry(
      routeId: 'settings_permissions',
      titleAr: 'صلاحيات الموظفين',
      titleEn: 'Staff Permissions',
      icon: Icons.admin_panel_settings_rounded,
      groupAr: 'الإعدادات',
      groupEn: 'Settings',
      managerOnly: true,
    ),
    _ShellNavEntry(
      routeId: 'settings_printers',
      titleAr: 'الطابعات والباركود',
      titleEn: 'Printers & Labels',
      icon: Icons.print_rounded,
      groupAr: 'الإعدادات',
      groupEn: 'Settings',
    ),
    _ShellNavEntry(
      routeId: 'settings_backup_sync',
      titleAr: 'النسخ الاحتياطي والمزامنة',
      titleEn: 'Backup & Sync',
      icon: Icons.backup_rounded,
      groupAr: 'الإعدادات',
      groupEn: 'Settings',
      managerOnly: true,
    ),
  ];

  final List<String> _openTabIds = [_dashboardId];
  final Map<String, Widget> _cachedTabWidgets = {};
  int _activeIndex = 0;

  String _t(String ar, String en) => _lc.isArabic ? ar : en;

  @override
  void initState() {
    super.initState();
    _loadPrinterBadge();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkDailyBackupReminder();
    });
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _dashboardRefresh.dispose();
    super.dispose();
  }

  bool _canAccess(_ShellNavEntry e) {
    if (e.managerOnly && !widget.staffSession.isManager) return false;
    if (e.reportsOnly &&
        !widget.staffSession.isManager &&
        !widget.staffSession.canViewReports) {
      return false;
    }
    return true;
  }

  List<_ShellNavEntry> get _visibleEntries {
    final q = _menuSearch.trim().toLowerCase();
    return _allEntries.where((e) {
      if (!_canAccess(e)) return false;
      if (q.isEmpty) return true;
      return e.titleAr.toLowerCase().contains(q) ||
          e.titleEn.toLowerCase().contains(q) ||
          e.groupAr.toLowerCase().contains(q) ||
          e.groupEn.toLowerCase().contains(q);
    }).toList();
  }

  _ShellNavEntry? _findEntry(String routeId) {
    for (final e in _allEntries) {
      if (e.routeId == routeId) return e;
    }
    return null;
  }

  /// نقطة الربط الوحيدة مع نموذج `ShellMenuItem` في `shell_models.dart`
  /// (إذا اختلفت أسماء المعاملات المطلوبة داخل `shell_models.dart` عدّل هذه الدالة فقط)
  ShellMenuItem _toShellMenuItem(_ShellNavEntry e) {
    return ShellMenuItem(
      routeId: e.routeId,
      titleAr: e.titleAr,
      titleEn: e.titleEn,
      icon: e.icon,
    );
  }

  Future<void> _loadPrinterBadge() async {
    final loaded = await PrinterConfigService.loadSettings();
    if (!mounted) return;
    setState(() => _printerBadge = loaded);
  }

  Future<void> _checkDailyBackupReminder() async {
    if (!widget.staffSession.isManager) return;
    final flag =
        await PrinterConfigService.readLocalSetting('auto_backup_enabled');
    if (flag != 'true') return;

    final lastRaw =
        await PrinterConfigService.readLocalSetting('last_backup_at');
    final lastDate = lastRaw != null ? DateTime.tryParse(lastRaw) : null;
    final overdue = lastDate == null ||
        DateTime.now().difference(lastDate).inHours >= 24;

    if (!overdue || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          _t(
            'تذكير: مضى أكثر من 24 ساعة على آخر نسخة احتياطية.',
            'Reminder: over 24 hours since your last local backup.',
          ),
          textDirection: _lc.direction,
        ),
        backgroundColor: Colors.orange.shade800,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 6),
        action: SnackBarAction(
          label: _t('نسخ الآن', 'Backup Now'),
          textColor: Colors.white,
          onPressed: () => _openRouteById('settings_backup_sync'),
        ),
      ),
    );
  }

  /// نقطة ربط زر المزامنة اليدوية مع `SyncEngine`
  Future<void> _runSync() async {
    if (_syncing) return;
    setState(() => _syncing = true);
    try {
      if (widget.onRunSync != null) {
        await widget.onRunSync!();
        _dashboardRefresh.value++;
        _showToast(_t('اكتملت المزامنة السحابية', 'Cloud sync finished'));
      } else {
        // ملاحظة: استبدل هذا السطر بدالة المزامنة الفعلية في SyncEngine
        // مثال: await widget.syncEngine.syncNow();
        _showToast(
          _t(
            'مرّر onRunSync عند استدعاء AppShell أو اربط دالة SyncEngine داخل _runSync().',
            'Pass onRunSync to AppShell or call your SyncEngine method inside _runSync().',
          ),
          isError: true,
        );
      }
    } catch (e) {
      _showToast(_t('تعذرت المزامنة: $e', 'Sync failed: $e'), isError: true);
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  /// تبديل اللغة بين العربية والإنجليزية
  void _toggleLanguage() {
    // إذا كان LocaleController يوفر دالة مثل toggle() أو setLocale() استخدمها هنا
    final next = _lc.isArabic ? const Locale('en') : const Locale('ar');
    _lc.locale.value = next;
  }

  Widget _buildTabWidget(String routeId) {
    final existing = _cachedTabWidgets[routeId];
    if (existing != null) return existing;

    Widget built;
    if (routeId == _dashboardId) {
      built = DashboardHomeScreen(
        key: const ValueKey('tab_dashboard'),
        activationRecord: widget.activationRecord,
        staffSession: widget.staffSession,
        syncEngine: widget.syncEngine,
        openRouteById: _openRouteById,
        refreshSignal: _dashboardRefresh,
        onRunSync: _runSync,
        onPrintReceipt: (invoiceId, summary) =>
            PosPrintBridge.handleShellPrintCallback(
          invoiceId: invoiceId,
          summary: summary,
          activationRecord: widget.activationRecord,
          isArabicOverride: _lc.isArabic,
        ),
      );
    } else {
      final entry = _findEntry(routeId);
      if (entry == null || !_canAccess(entry)) {
        return Center(
          child: Text(
            _t('لا تملك صلاحية الوصول إلى هذه الشاشة', 'Access denied'),
            style: const TextStyle(color: Colors.orangeAccent),
          ),
        );
      }

      final screen = buildOnyxScreen(
        context: context,
        item: _toShellMenuItem(entry),
        session: widget.staffSession,
        activation: widget.activationRecord,
        syncEngine: widget.syncEngine,
        openRouteById: _openRouteById,
        onRunSync: _runSync,
        onPrintReceipt: (invoiceId, summary) =>
            PosPrintBridge.handleShellPrintCallback(
          invoiceId: invoiceId,
          summary: summary,
          activationRecord: widget.activationRecord,
          isArabicOverride: _lc.isArabic,
        ),
      );

      if (screen == null) {
        return Center(
          child: Text(
            _t('الشاشة غير متاحة أو مقيدة بالصلاحيات',
                'Screen unavailable or restricted'),
            style: const TextStyle(color: Colors.orangeAccent),
          ),
        );
      }
      built = screen;
    }

    _cachedTabWidgets[routeId] = built;
    return built;
  }

  void _openRouteById(String routeId, {bool closeDrawer = false}) {
    if (closeDrawer && Navigator.canPop(context)) {
      Navigator.pop(context);
    }

    if (routeId != _dashboardId) {
      final entry = _findEntry(routeId);
      if (entry == null) {
        _showToast(
          _t('المسار غير معرّف: $routeId', 'Unknown route: $routeId'),
          isError: true,
        );
        return;
      }
      if (!_canAccess(entry)) {
        _showToast(
          _t('ليس لديك صلاحية فتح هذه الشاشة', 'Permission required'),
          isError: true,
        );
        return;
      }
      // بناء مسبق للتحقق من عدم عودة null قبل فتح التبويب
      final check = buildOnyxScreen(
        context: context,
        item: _toShellMenuItem(entry),
        session: widget.staffSession,
        activation: widget.activationRecord,
        syncEngine: widget.syncEngine,
        openRouteById: _openRouteById,
        onRunSync: _runSync,
        onPrintReceipt: (invoiceId, summary) =>
            PosPrintBridge.handleShellPrintCallback(
          invoiceId: invoiceId,
          summary: summary,
          activationRecord: widget.activationRecord,
          isArabicOverride: _lc.isArabic,
        ),
      );
      if (check == null) {
        _showToast(
          _t('لا يمكن فتح هذه الشاشة بالصلاحيات الحالية',
              'Cannot open this screen with current permissions'),
          isError: true,
        );
        return;
      }
      _cachedTabWidgets.putIfAbsent(routeId, () => check);
    }

    final existingIdx = _openTabIds.indexOf(routeId);
    setState(() {
      if (existingIdx >= 0) {
        _activeIndex = existingIdx;
      } else {
        _openTabIds.add(routeId);
        _activeIndex = _openTabIds.length - 1;
      }
    });

    if (routeId == _dashboardId) {
      _dashboardRefresh.value++;
      _loadPrinterBadge();
    } else if (_openTabIds[_activeIndex] != 'settings_printers') {
      _loadPrinterBadge();
    }
  }

  void _closeTab(int index) {
    if (index == 0) return; // Dashboard يبقى مثبتاً
    final removedId = _openTabIds[index];
    setState(() {
      _openTabIds.removeAt(index);
      _cachedTabWidgets.remove(removedId);
      if (_activeIndex >= _openTabIds.length) {
        _activeIndex = _openTabIds.length - 1;
      } else if (index < _activeIndex) {
        _activeIndex--;
      }
    });
    if (_openTabIds[_activeIndex] == _dashboardId) {
      _dashboardRefresh.value++;
    }
  }

  void _showToast(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(msg, textDirection: _lc.direction),
          backgroundColor:
              isError ? Colors.red.shade700 : Colors.teal.shade700,
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  Widget _buildSidebarContent({required bool isDrawer}) {
    final visible = _visibleEntries;
    final activeRoute = _openTabIds[_activeIndex];
    final grouped = <String, List<_ShellNavEntry>>{};

    for (final e in visible) {
      final key = _lc.isArabic ? e.groupAr : e.groupEn;
      grouped.putIfAbsent(key, () => []).add(e);
    }

    final collapsed = !isDrawer && _sidebarCollapsed;

    return Container(
      width: collapsed ? 70 : 254,
      color: const Color(0xFF141D26),
      child: SafeArea(
        child: Column(
          children: [
            // شعار النظام
            Container(
              padding: EdgeInsets.symmetric(
                horizontal: collapsed ? 8 : 14,
                vertical: 14,
              ),
              decoration: const BoxDecoration(
                border: Border(bottom: BorderSide(color: Colors.white12)),
              ),
              child: Row(
                mainAxisAlignment: collapsed
                    ? MainAxisAlignment.center
                    : MainAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.all(7),
                    decoration: BoxDecoration(
                      color: Colors.amber.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.layers_rounded,
                      color: Colors.amberAccent,
                      size: 22,
                    ),
                  ),
                  if (!collapsed) ...[
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _t('أونكس نبراس ERP', 'Onyx Nebras ERP'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.amberAccent,
                              fontWeight: FontWeight.bold,
                              fontSize: 14.5,
                            ),
                          ),
                          Text(
                            widget.staffSession.isManager
                                ? _t('مدير النظام', 'Manager')
                                : _t('مستخدم', 'Staff'),
                            style: const TextStyle(
                              color: Colors.white54,
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),

            // حقل بحث سريع في القائمة
            if (!collapsed)
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 10, 10, 6),
                child: TextField(
                  controller: _searchCtrl,
                  onChanged: (v) => setState(() => _menuSearch = v),
                  style: const TextStyle(color: Colors.white, fontSize: 12.5),
                  decoration: InputDecoration(
                    hintText: _t('بحث في القوائم...', 'Search menu...'),
                    hintStyle:
                        const TextStyle(color: Colors.white38, fontSize: 12),
                    prefixIcon: const Icon(Icons.search,
                        color: Colors.amber, size: 17),
                    suffixIcon: _menuSearch.isNotEmpty
                        ? IconButton(
                            onPressed: () {
                              _searchCtrl.clear();
                              setState(() => _menuSearch = '');
                            },
                            icon: const Icon(Icons.close,
                                color: Colors.white54, size: 16),
                          )
                        : null,
                    filled: true,
                    fillColor: const Color(0xFF101820),
                    isDense: true,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),

            // عناصر القائمة
            Expanded(
              child: ListView(
                padding:
                    const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                children: grouped.entries.expand((grp) {
                  return [
                    if (!collapsed)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(10, 10, 10, 4),
                        child: Text(
                          grp.key,
                          style: const TextStyle(
                            color: Colors.white38,
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ...grp.value.map((e) {
                      final selected = e.routeId == activeRoute;
                      final title = _lc.isArabic ? e.titleAr : e.titleEn;

                      if (collapsed) {
                        return Tooltip(
                          message: title,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(10),
                            onTap: () => _openRouteById(
                              e.routeId,
                              closeDrawer: isDrawer,
                            ),
                            child: Container(
                              margin: const EdgeInsets.symmetric(vertical: 2),
                              padding: const EdgeInsets.symmetric(vertical: 10),
                              decoration: BoxDecoration(
                                color: selected
                                    ? Colors.amber.withValues(alpha: 0.18)
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Icon(
                                e.icon,
                                color: selected
                                    ? Colors.amberAccent
                                    : Colors.white70,
                                size: 21,
                              ),
                            ),
                          ),
                        );
                      }

                      return Container(
                        margin: const EdgeInsets.symmetric(vertical: 1.5),
                        decoration: BoxDecoration(
                          color: selected
                              ? Colors.amber.withValues(alpha: 0.14)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(10),
                          border: selected
                              ? Border.all(
                                  color: Colors.amber.withValues(alpha: 0.35),
                                )
                              : null,
                        ),
                        child: ListTile(
                          dense: true,
                          visualDensity: const VisualDensity(vertical: -2),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                          leading: Icon(
                            e.icon,
                            color: selected
                                ? Colors.amberAccent
                                : Colors.white70,
                            size: 19,
                          ),
                          title: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: selected
                                  ? Colors.amberAccent
                                  : Colors.white,
                              fontWeight: selected
                                  ? FontWeight.bold
                                  : FontWeight.normal,
                              fontSize: 12.8,
                            ),
                          ),
                          onTap: () => _openRouteById(
                            e.routeId,
                            closeDrawer: isDrawer,
                          ),
                        ),
                      );
                    }),
                  ];
                }).toList(),
              ),
            ),

            // زر طي القائمة الجانبية على سطح المكتب
            if (!isDrawer)
              Container(
                decoration: const BoxDecoration(
                  border: Border(top: BorderSide(color: Colors.white12)),
                ),
                child: IconButton(
                  tooltip: collapsed
                      ? _t('توسيع القائمة', 'Expand Menu')
                      : _t('طي القائمة', 'Collapse Menu'),
                  onPressed: () =>
                      setState(() => _sidebarCollapsed = !_sidebarCollapsed),
                  icon: Icon(
                    collapsed
                        ? Icons.chevron_right_rounded
                        : Icons.chevron_left_rounded,
                    color: Colors.white70,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildTabBar() {
    if (_openTabIds.length <= 1) return const SizedBox.shrink();

    return Container(
      height: 40,
      color: const Color(0xFF141D26),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        itemCount: _openTabIds.length,
        separatorBuilder: (_, __) => const SizedBox(width: 6),
        itemBuilder: (_, idx) {
          final id = _openTabIds[idx];
          final entry = _findEntry(id);
          final label = entry != null
              ? (_lc.isArabic ? entry.titleAr : entry.titleEn)
              : id;
          final isActive = idx == _activeIndex;

          return InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () {
              setState(() => _activeIndex = idx);
              if (id == _dashboardId) _dashboardRefresh.value++;
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                color: isActive
                    ? const Color(0xFF1E2B37)
                    : const Color(0xFF101820),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: isActive
                      ? Colors.amberAccent.withValues(alpha: 0.6)
                      : Colors.white12,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    entry?.icon ?? Icons.tab_rounded,
                    size: 14,
                    color: isActive ? Colors.amberAccent : Colors.white54,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    label,
                    style: TextStyle(
                      color: isActive ? Colors.white : Colors.white60,
                      fontSize: 12,
                      fontWeight:
                          isActive ? FontWeight.bold : FontWeight.normal,
                    ),
                  ),
                  if (idx > 0) ...[
                    const SizedBox(width: 6),
                    InkWell(
                      onTap: () => _closeTab(idx),
                      child: const Icon(
                        Icons.close_rounded,
                        size: 14,
                        color: Colors.white54,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Locale>(
      valueListenable: _lc.locale,
      builder: (context, _, __) {
        final isWide =
            MediaQuery.of(context).size.width >= _desktopBreakpoint;
        final activeEntry = _findEntry(_openTabIds[_activeIndex]);
        final activeTitle = activeEntry != null
            ? (_lc.isArabic ? activeEntry.titleAr : activeEntry.titleEn)
            : '';
        final company = PosPrintBridge.resolveCompanyName(
          widget.activationRecord,
          isArabic: _lc.isArabic,
        );

        return Directionality(
          textDirection: _lc.direction,
          child: Scaffold(
            backgroundColor: const Color(0xFF101820),
            drawer: isWide
                ? null
                : Drawer(
                    backgroundColor: const Color(0xFF141D26),
                    child: _buildSidebarContent(isDrawer: true),
                  ),
            appBar: AppBar(
              backgroundColor: const Color(0xFF18222C),
              elevation: 0,
              title: Text(
                activeTitle.isEmpty ? company : '$company  •  $activeTitle',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 15),
              ),
              actions: [
                // شارة حالة الطابعة الحرارية
                TextButton.icon(
                  onPressed: () => _openRouteById('settings_printers'),
                  icon: Icon(
                    _printerBadge.autoPrintReceipt
                        ? Icons.print_rounded
                        : Icons.print_disabled_rounded,
                    size: 18,
                    color: _printerBadge.autoPrintReceipt
                        ? Colors.tealAccent
                        : Colors.white54,
                  ),
                  label: Text(
                    '${_printerBadge.receiptPaperMm}mm',
                    style: TextStyle(
                      color: _printerBadge.autoPrintReceipt
                          ? Colors.tealAccent
                          : Colors.white54,
                      fontSize: 12,
                    ),
                  ),
                ),
                // مزامنة يدوية سريعة
                IconButton(
                  tooltip: _t('مزامنة سحابية', 'Cloud Sync'),
                  onPressed: _syncing ? null : _runSync,
                  icon: _syncing
                      ? const SizedBox(
                          width: 17,
                          height: 17,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.cyanAccent,
                          ),
                        )
                      : const Icon(
                          Icons.sync_rounded,
                          color: Colors.cyanAccent,
                        ),
                ),
                // تبديل اللغة
                TextButton(
                  onPressed: _toggleLanguage,
                  child: Text(
                    _lc.isArabic ? 'EN' : 'عربي',
                    style: const TextStyle(
                      color: Colors.amberAccent,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                if (widget.onLogout != null)
                  IconButton(
                    tooltip: _t('تسجيل الخروج', 'Logout'),
                    onPressed: widget.onLogout,
                    icon: const Icon(
                      Icons.logout_rounded,
                      color: Colors.redAccent,
                    ),
                  ),
              ],
            ),
            body: Row(
              children: [
                if (isWide) _buildSidebarContent(isDrawer: false),
                Expanded(
                  child: Column(
                    children: [
                      _buildTabBar(),
                      Expanded(
                        child: IndexedStack(
                          index: _activeIndex,
                          children: _openTabIds
                              .map(_buildTabWidget)
                              .toList(),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
