import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../permissions/staff_permissions_screen.dart';
import 'shell_models.dart';

typedef ShellScreenBuilder = Widget? Function(
  BuildContext context,
  ShellMenuItem item,
  StaffSession session,
  Map<String, dynamic> activationRecord,
  void Function(String routeId) openRouteById,
);

class AppShell extends StatefulWidget {
  final Map<String, dynamic> activationRecord;
  final StaffSession staffSession;
  final VoidCallback onSwitchUser;
  final bool isOnline;
  final int pendingSyncCount;
  final VoidCallback? onSyncNow;
  final bool initialDarkMode;
  final ValueChanged<bool>? onToggleTheme;
  final void Function(String action)? onShortcutAction;

  /// لربط شاشات المبيعات والمخزون والتقارير الفعلية لاحقاً دون تعديل هذا الملف
  final ShellScreenBuilder? screenBuilder;

  const AppShell({
    super.key,
    required this.activationRecord,
    required this.staffSession,
    required this.onSwitchUser,
    this.isOnline = true,
    this.pendingSyncCount = 0,
    this.onSyncNow,
    this.initialDarkMode = true,
    this.onToggleTheme,
    this.onShortcutAction,
    this.screenBuilder,
  });

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  static const double _wideBreakpoint = 900;

  late bool _isDark;
  late List<ShellModuleGroup> _groups;
  late Map<String, ShellMenuItem> _itemsById;

  final List<ShellMenuItem> _openTabs = [];
  int _activeTabIndex = 0;

  bool _isSidebarCollapsed = false;
  bool _isBotOpen = false;
  final Set<String> _expandedGroupIds = {'pos_sales', 'inventory'};

  final ScrollController _tabsScrollController = ScrollController();
  final TextEditingController _botInputController = TextEditingController();
  final List<_BotChatMessage> _botMessages = [];

  @override
  void initState() {
    super.initState();
    _isDark = widget.initialDarkMode;
    _rebuildNavigationModel();

    // تثبيت تبويب الرئيسية كبداية دائمة
    final dashboard = _itemsById['dashboard'];
    if (dashboard != null) {
      _openTabs.add(dashboard);
    } else if (_groups.isNotEmpty && _groups.first.items.isNotEmpty) {
      _openTabs.add(_groups.first.items.first);
    }

    _botMessages.add(
      _BotChatMessage(
        fromBot: true,
        text:
            'مرحباً ${widget.staffSession.username}، أنا البوت المساعد لنظام Onyx Nebras ERP. '
            'يمكنك سؤالي أو استخدام الأوامر السريعة بالأسفل.',
      ),
    );
  }

  @override
  void didUpdateWidget(covariant AppShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.staffSession.id != widget.staffSession.id ||
        oldWidget.staffSession.role != widget.staffSession.role ||
        oldWidget.staffSession.canViewReports !=
            widget.staffSession.canViewReports ||
        oldWidget.activationRecord != widget.activationRecord) {
      _rebuildNavigationModel();
      _openTabs.removeWhere((t) => !_itemsById.containsKey(t.routeId));
      if (_openTabs.isEmpty && _groups.isNotEmpty) {
        _openTabs.add(_groups.first.items.first);
      }
      _activeTabIndex = _activeTabIndex.clamp(0, _openTabs.length - 1);
    }
  }

  @override
  void dispose() {
    _tabsScrollController.dispose();
    _botInputController.dispose();
    super.dispose();
  }

  void _rebuildNavigationModel() {
    _groups = buildShellModules(widget.activationRecord, widget.staffSession);
    _itemsById = {
      for (final group in _groups)
        for (final item in group.items) item.routeId: item,
    };
  }

  ShellMenuItem get _activeItem =>
      _openTabs[_activeTabIndex.clamp(0, _openTabs.length - 1)];

  void _openItem(ShellMenuItem item) {
    if (!canAccessShellItem(item, widget.staffSession)) {
      _showToast('ليس لديك صلاحية للوصول إلى "${item.title}"', isError: true);
      return;
    }

    final existingIdx = _openTabs.indexWhere((t) => t.routeId == item.routeId);
    setState(() {
      if (existingIdx != -1) {
        _activeTabIndex = existingIdx;
      } else {
        _openTabs.add(item);
        _activeTabIndex = _openTabs.length - 1;
      }
      _expandedGroupIds.add(item.groupId);
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_tabsScrollController.hasClients) {
        _tabsScrollController.animateTo(
          _tabsScrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _openRouteById(String routeId) {
    final item = _itemsById[routeId];
    if (item != null) {
      _openItem(item);
    } else {
      _showToast('هذه الشاشة غير متاحة ضمن صلاحياتك الحالية', isError: true);
    }
  }

  void _closeTab(int index) {
    if (index < 0 || index >= _openTabs.length) return;
    if (!_openTabs[index].closable) return;

    setState(() {
      _openTabs.removeAt(index);
      if (_activeTabIndex >= _openTabs.length) {
        _activeTabIndex = _openTabs.length - 1;
      } else if (index < _activeTabIndex) {
        _activeTabIndex -= 1;
      }
    });
  }

  void _toggleTheme() {
    setState(() => _isDark = !_isDark);
    widget.onToggleTheme?.call(_isDark);
  }

  void _showToast(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message, textDirection: TextDirection.rtl),
          backgroundColor:
              isError ? Colors.red.shade700 : Colors.teal.shade700,
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 2),
        ),
      );
  }

  void _handleShortcut(String action) {
    if (widget.onShortcutAction != null) {
      widget.onShortcutAction!(action);
      return;
    }
    switch (action) {
      case 'save':
        _showToast('اختصار الحفظ (F9) مفعّل لشاشات الفواتير');
        break;
      case 'save_print':
        _showToast('اختصار الحفظ والطباعة (F10) مفعّل لشاشات الفواتير');
        break;
    }
  }

  void _handleBotQuery(String rawText) {
    final text = rawText.trim();
    if (text.isEmpty) return;

    _botInputController.clear();
    String reply;

    if (text.contains('نقطة البيع') || text.contains('بيع')) {
      _openRouteById('pos_fast');
      reply = 'تم فتح شاشة نقطة البيع السريعة (POS).';
    } else if (text.contains('ناقص') || text.contains('حد الطلب')) {
      if (widget.staffSession.canViewReports) {
        _openRouteById('report_by_reorder');
        reply = 'تم فتح تقرير الأصناف التي وصلت إلى حد الطلب.';
      } else {
        reply = 'عذراً، صلاحية عرض التقارير مغلقة لحسابك الحالي.';
      }
    } else if (text.contains('مورد') || text.contains('متقاطع')) {
      if (widget.staffSession.canViewReports) {
        _openRouteById('report_cross_filter');
        reply = 'تم فتح شاشة التقارير المتقاطعة (صنف × مورد أو عميل).';
      } else {
        reply = 'عذراً، ليس لديك صلاحية لفتح التقارير المالية.';
      }
    } else if (text.contains('صلاحيات')) {
      final s = widget.staffSession;
      reply = 'الدور: ${s.isManager ? "مدير" : "كاشير"}\n'
          'حذف الفواتير: ${s.canDeleteInvoice ? "مسموح" : "مقيّد"}\n'
          'تعديل السعر والخصم: ${s.canEditPrice ? "مسموح" : "مقيّد"}\n'
          'عرض التقارير: ${s.canViewReports ? "مسموح" : "مقيّد"}';
    } else if (text.contains('قطاع')) {
      reply = 'القطاع المفعّل: ${extractSectorName(widget.activationRecord)}';
    } else {
      reply =
          'وصل طلبك: "$text". سيتم ربط البوت بقاعدة SQLite المحلية في المرحلة الخامسة للإجابة مباشرة بالأرقام والتقارير.';
    }

    setState(() {
      _botMessages.add(_BotChatMessage(fromBot: false, text: text));
      _botMessages.add(_BotChatMessage(fromBot: true, text: reply));
    });
  }

  void _openMobileBotSheet(OnyxShellColors colors) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(ctx).viewInsets.bottom,
          ),
          child: SizedBox(
            height: MediaQuery.of(ctx).size.height * 0.72,
            child: StatefulBuilder(
              builder: (_, setSheetState) => _buildBotPanel(
                colors: colors,
                isBottomSheet: true,
                onClose: () => Navigator.pop(ctx),
                onSend: (q) {
                  _handleBotQuery(q);
                  setSheetState(() {});
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _openMobileMoreSheet(OnyxShellColors colors) {
    final quickIds = {'dashboard', 'pos_fast', 'items_inquiry', 'report_by_item'};
    final otherItems = _groups
        .expand((g) => g.items)
        .where((i) => !quickIds.contains(i.routeId))
        .toList();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: colors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: SafeArea(
          child: SizedBox(
            height: MediaQuery.of(ctx).size.height * 0.72,
            child: Column(
              children: [
                const SizedBox(height: 10),
                Container(
                  width: 44,
                  height: 4,
                  decoration: BoxDecoration(
                    color: colors.textMuted,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'جميع الوحدات المتاحة',
                        style: TextStyle(
                          color: colors.textPrimary,
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.pop(ctx),
                        icon: Icon(Icons.close, color: colors.textSecondary),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: GridView.builder(
                    padding: const EdgeInsets.fromLTRB(14, 0, 14, 18),
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 3,
                      crossAxisSpacing: 10,
                      mainAxisSpacing: 10,
                      childAspectRatio: 0.95,
                    ),
                    itemCount: otherItems.length,
                    itemBuilder: (_, index) {
                      final item = otherItems[index];
                      final isSelected = _activeItem.routeId == item.routeId;
                      return InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () {
                          Navigator.pop(ctx);
                          _openItem(item);
                        },
                        child: Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: isSelected
                                ? colors.accent.withValues(alpha: 0.2)
                                : colors.surfaceAlt,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color:
                                  isSelected ? colors.accent : colors.border,
                            ),
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                item.icon,
                                color:
                                    isSelected ? colors.accent : colors.cyan,
                                size: 28,
                              ),
                              const SizedBox(height: 8),
                              Text(
                                item.title,
                                textAlign: TextAlign.center,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: colors.textPrimary,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// بناء محتوى كل تبويب (يُستخدم كشاشة افتراضية حتى تُربط الشاشات الحقيقية)
  Widget _buildTabContent(ShellMenuItem item, OnyxShellColors colors) {
    final custom = widget.screenBuilder?.call(
      context,
      item,
      widget.staffSession,
      widget.activationRecord,
      _openRouteById,
    );
    if (custom != null) return custom;

    // ربط مباشر بشاشة صلاحيات المدير وتقييد الكاشير الجاهزة
    if (item.routeId == 'settings_permissions') {
      final tenantId = widget.activationRecord['id']?.toString() ?? '';
      return StaffPermissionsScreen(tenantActivationId: tenantId);
    }

    if (item.routeId == 'dashboard') {
      return _buildDashboardView(colors);
    }

    return _buildModulePlaceholder(item, colors);
  }

  Widget _buildDashboardView(OnyxShellColors colors) {
    final session = widget.staffSession;
    final sectorName = extractSectorName(widget.activationRecord);
    final subDepts = extractSubDepartments(widget.activationRecord);

    final quickShortcuts = <ShellMenuItem>[
      if (_itemsById['pos_fast'] != null) _itemsById['pos_fast']!,
      if (_itemsById['purchase_invoices'] != null)
        _itemsById['purchase_invoices']!,
      if (_itemsById['items_card'] != null) _itemsById['items_card']!,
      if (_itemsById['items_inquiry'] != null) _itemsById['items_inquiry']!,
      if (_itemsById['report_cross_filter'] != null)
        _itemsById['report_cross_filter']!,
      if (_itemsById['settings_permissions'] != null)
        _itemsById['settings_permissions']!,
    ];

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: colors.border),
            ),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 12,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'مرحباً، ${session.username}',
                      style: TextStyle(
                        color: colors.textPrimary,
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'القطاع المفعّل: $sectorName',
                      style: TextStyle(color: colors.accentSoft, fontSize: 13),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'الأقسام الفرعية: ${subDepts.join(" • ")}',
                      style:
                          TextStyle(color: colors.textSecondary, fontSize: 12),
                    ),
                  ],
                ),
                Chip(
                  backgroundColor: session.isManager
                      ? colors.accent.withValues(alpha: 0.2)
                      : colors.cyan.withValues(alpha: 0.15),
                  label: Text(
                    session.isManager
                        ? 'مدير (صلاحيات كاملة)'
                        : 'كاشير (خاضع للقيود)',
                    style: TextStyle(
                      color: session.isManager
                          ? colors.accentSoft
                          : colors.cyan,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),

          // مؤشرات الأرباح والمبيعات لا تظهر إلا عند السماح بعرض التقارير
          if (session.canViewReports) ...[
            LayoutBuilder(
              builder: (context, constraints) {
                final crossCount = constraints.maxWidth >= 950
                    ? 4
                    : (constraints.maxWidth >= 560 ? 2 : 1);
                final cards = [
                  ('مبيعات اليوم', '0.00', Icons.trending_up_rounded,
                      colors.teal),
                  ('مشتريات اليوم', '0.00', Icons.shopping_cart_rounded,
                      colors.cyan),
                  ('رصيد الصندوق', '0.00', Icons.account_balance_wallet_rounded,
                      colors.accent),
                  ('تنبيهات حد الطلب / الانتهاء', '0',
                      Icons.warning_amber_rounded, colors.danger),
                ];

                return GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: crossCount,
                    crossAxisSpacing: 12,
                    mainAxisSpacing: 12,
                    childAspectRatio: crossCount == 1 ? 3.8 : 2.3,
                  ),
                  itemCount: cards.length,
                  itemBuilder: (_, i) {
                    final c = cards[i];
                    return Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: colors.surface,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: c.$4.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Row(
                        children: [
                          CircleAvatar(
                            backgroundColor: c.$4.withValues(alpha: 0.16),
                            child: Icon(c.$3, color: c.$4),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  c.$1,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: colors.textSecondary,
                                    fontSize: 12,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  c.$2,
                                  style: TextStyle(
                                    color: colors.textPrimary,
                                    fontSize: 20,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                );
              },
            ),
            const SizedBox(height: 20),
          ] else ...[
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: colors.surfaceAlt,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: colors.border),
              ),
              child: Row(
                children: [
                  Icon(Icons.lock_outline, color: colors.accentSoft, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'تم إخفاء مؤشرات الأرباح والإجماليات لأن صلاحية عرض التقارير غير مفعّلة لهذا الكاشير.',
                      style: TextStyle(
                        color: colors.textSecondary,
                        fontSize: 12.5,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
          ],

          Text(
            'اختصارات سريعة',
            style: TextStyle(
              color: colors.textPrimary,
              fontSize: 15,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: quickShortcuts
                .map(
                  (item) => InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () => _openItem(item),
                    child: Container(
                      width: 175,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 16,
                      ),
                      decoration: BoxDecoration(
                        color: colors.surface,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: colors.border),
                      ),
                      child: Row(
                        children: [
                          Icon(item.icon, color: colors.cyan),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              item.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: colors.textPrimary,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                )
                .toList(),
          ),
        ],
      ),
    );
  }

  Widget _buildModulePlaceholder(ShellMenuItem item, OnyxShellColors colors) {
    final s = widget.staffSession;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 540),
          child: Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: colors.border),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircleAvatar(
                  radius: 30,
                  backgroundColor: colors.cyan.withValues(alpha: 0.14),
                  child: Icon(item.icon, size: 32, color: colors.cyan),
                ),
                const SizedBox(height: 14),
                Text(
                  item.title,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontSize: 19,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  item.subDepartment != null
                      ? 'قسم فرعي مخصص من القطاع: ${extractSectorName(widget.activationRecord)}'
                      : 'المعرف البرمجي للشاشة: ${item.routeId}',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: colors.textSecondary, fontSize: 12.5),
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: [
                    _permBadge(
                      'حذف الفواتير',
                      s.canDeleteInvoice,
                      colors,
                    ),
                    _permBadge(
                      'تعديل السعر والخصم',
                      s.canEditPrice,
                      colors,
                    ),
                    _permBadge(
                      'عرض التقارير',
                      s.canViewReports,
                      colors,
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                Text(
                  'الهيكل والتبويب جاهزان — ستُركّب هذه الشاشة مباشرة عبر screenBuilder في الخطوة التالية.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: colors.textMuted, fontSize: 12),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _permBadge(String label, bool allowed, OnyxShellColors colors) {
    final c = allowed ? colors.teal : colors.danger;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: c.withValues(alpha: 0.45)),
      ),
      child: Text(
        '$label: ${allowed ? "مسموح" : "مقيّد"}',
        style: TextStyle(color: c, fontSize: 11.5, fontWeight: FontWeight.w600),
      ),
    );
  }

  Widget _buildTopBar(OnyxShellColors colors, {required bool isWide}) {
    final sectorName = extractSectorName(widget.activationRecord);
    final businessOwner =
        widget.activationRecord['full_name_id'] as String? ?? 'Onyx Nebras ERP';

    return Container(
      height: 58,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(bottom: BorderSide(color: colors.border)),
      ),
      child: Row(
        children: [
          if (isWide)
            IconButton(
              tooltip:
                  _isSidebarCollapsed ? 'توسيع القائمة' : 'طي القائمة',
              onPressed: () =>
                  setState(() => _isSidebarCollapsed = !_isSidebarCollapsed),
              icon: Icon(
                _isSidebarCollapsed
                    ? Icons.menu_open_rounded
                    : Icons.menu_rounded,
                color: colors.textPrimary,
              ),
            ),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.asset(
              'packages/onyx_core/lib/logo/onyx_2.jpeg',
              width: 34,
              height: 34,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => Icon(
                Icons.business_rounded,
                color: colors.accent,
                size: 28,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  businessOwner,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontSize: isWide ? 14.5 : 13.5,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Text(
                  sectorName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: colors.accentSoft, fontSize: 11),
                ),
              ],
            ),
          ),

          // مؤشر المزامنة والاتصال
          InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: widget.onSyncNow,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: (widget.isOnline ? colors.teal : colors.accent)
                    .withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: (widget.isOnline ? colors.teal : colors.accent)
                      .withValues(alpha: 0.4),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    widget.isOnline
                        ? Icons.cloud_done_rounded
                        : Icons.cloud_off_rounded,
                    size: 16,
                    color: widget.isOnline ? colors.teal : colors.accentSoft,
                  ),
                  if (isWide) ...[
                    const SizedBox(width: 6),
                    Text(
                      widget.pendingSyncCount > 0
                          ? '${widget.isOnline ? "مزامنة" : "أوفلاين"} (${widget.pendingSyncCount})'
                          : (widget.isOnline ? 'متصل' : 'أوفلاين'),
                      style: TextStyle(
                        color: widget.isOnline
                            ? colors.teal
                            : colors.accentSoft,
                        fontSize: 11.5,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(width: 6),

          IconButton(
            tooltip: _isDark ? 'الوضع الفاتح' : 'الوضع الداكن',
            onPressed: _toggleTheme,
            icon: Icon(
              _isDark ? Icons.light_mode_rounded : Icons.dark_mode_rounded,
              color: colors.textSecondary,
              size: 21,
            ),
          ),

          if (isWide) ...[
            const SizedBox(width: 4),
            Chip(
              avatar: Icon(
                widget.staffSession.isManager
                    ? Icons.manage_accounts_rounded
                    : Icons.point_of_sale_rounded,
                size: 16,
                color: colors.accentSoft,
              ),
              backgroundColor: colors.surfaceAlt,
              side: BorderSide(color: colors.border),
              label: Text(
                widget.staffSession.username,
                style: TextStyle(color: colors.textPrimary, fontSize: 12),
              ),
            ),
            const SizedBox(width: 4),
            FilledButton.tonalIcon(
              style: FilledButton.styleFrom(
                backgroundColor: _isBotOpen
                    ? colors.accent.withValues(alpha: 0.28)
                    : colors.surfaceAlt,
                foregroundColor:
                    _isBotOpen ? colors.accentSoft : colors.cyan,
                padding: const EdgeInsets.symmetric(horizontal: 12),
              ),
              onPressed: () => setState(() => _isBotOpen = !_isBotOpen),
              icon: const Icon(Icons.auto_awesome_rounded, size: 18),
              label: const Text('البوت المساعد', style: TextStyle(fontSize: 12)),
            ),
          ],

          IconButton(
            tooltip: 'قفل / تبديل المستخدم',
            onPressed: widget.onSwitchUser,
            icon: Icon(Icons.logout_rounded, color: colors.danger, size: 21),
          ),
        ],
      ),
    );
  }

  Widget _buildSidebar(OnyxShellColors colors) {
    final activeId = _activeItem.routeId;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeInOut,
      width: _isSidebarCollapsed ? 72 : 264,
      decoration: BoxDecoration(
        color: colors.surface,
        border: BorderDirectional(end: BorderSide(color: colors.border)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final showExpanded = constraints.maxWidth > 140;

          if (!showExpanded) {
            // وضع الطي: أيقونات فقط مع تلميح وقائمة منبثقة للعناصر الفرعية
            return ListView.builder(
              padding: const EdgeInsets.symmetric(vertical: 10),
              itemCount: _groups.length,
              itemBuilder: (_, i) {
                final group = _groups[i];
                final isGroupActive =
                    group.items.any((it) => it.routeId == activeId);

                if (group.items.length == 1) {
                  final single = group.items.first;
                  return Tooltip(
                    message: single.title,
                    child: IconButton(
                      onPressed: () => _openItem(single),
                      icon: Icon(
                        single.icon,
                        color:
                            isGroupActive ? colors.accent : colors.textSecondary,
                      ),
                    ),
                  );
                }

                return PopupMenuButton<ShellMenuItem>(
                  tooltip: group.title,
                  color: colors.surfaceAlt,
                  onSelected: _openItem,
                  itemBuilder: (_) => group.items
                      .map(
                        (item) => PopupMenuItem<ShellMenuItem>(
                          value: item,
                          child: Directionality(
                            textDirection: TextDirection.rtl,
                            child: Row(
                              children: [
                                Icon(item.icon, size: 18, color: colors.cyan),
                                const SizedBox(width: 8),
                                Text(
                                  item.title,
                                  style: TextStyle(
                                    color: colors.textPrimary,
                                    fontSize: 13,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      )
                      .toList(),
                  child: Container(
                    height: 46,
                    margin: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: isGroupActive
                          ? colors.accent.withValues(alpha: 0.16)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      group.icon,
                      color:
                          isGroupActive ? colors.accent : colors.textSecondary,
                    ),
                  ),
                );
              },
            );
          }

          // وضع التوسيع الكامل
          return Theme(
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            child: ListView(
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
              children: _groups.map((group) {
                final isGroupActive =
                    group.items.any((it) => it.routeId == activeId);

                if (group.items.length == 1) {
                  final single = group.items.first;
                  final selected = single.routeId == activeId;
                  return Container(
                    margin: const EdgeInsets.only(bottom: 4),
                    decoration: BoxDecoration(
                      color: selected
                          ? colors.accent.withValues(alpha: 0.18)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: ListTile(
                      dense: true,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                      leading: Icon(
                        single.icon,
                        size: 20,
                        color: selected ? colors.accentSoft : colors.cyan,
                      ),
                      title: Text(
                        single.title,
                        style: TextStyle(
                          color: selected
                              ? colors.textPrimary
                              : colors.textSecondary,
                          fontWeight:
                              selected ? FontWeight.bold : FontWeight.w600,
                          fontSize: 13.5,
                        ),
                      ),
                      onTap: () => _openItem(single),
                    ),
                  );
                }

                final isExpanded = _expandedGroupIds.contains(group.id);
                return Container(
                  margin: const EdgeInsets.only(bottom: 4),
                  decoration: BoxDecoration(
                    color: isGroupActive
                        ? colors.surfaceAlt.withValues(alpha: 0.55)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: ExpansionTile(
                    key: PageStorageKey('group_${group.id}'),
                    initiallyExpanded: isExpanded,
                    onExpansionChanged: (open) {
                      setState(() {
                        if (open) {
                          _expandedGroupIds.add(group.id);
                        } else {
                          _expandedGroupIds.remove(group.id);
                        }
                      });
                    },
                    tilePadding: const EdgeInsets.symmetric(horizontal: 10),
                    childrenPadding: const EdgeInsets.only(bottom: 6),
                    leading: Icon(
                      group.icon,
                      size: 20,
                      color: isGroupActive
                          ? colors.accentSoft
                          : colors.textSecondary,
                    ),
                    title: Text(
                      group.title,
                      style: TextStyle(
                        color: isGroupActive
                            ? colors.textPrimary
                            : colors.textSecondary,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    iconColor: colors.accentSoft,
                    collapsedIconColor: colors.textMuted,
                    children: group.items.map((item) {
                      final selected = item.routeId == activeId;
                      return Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 1.5,
                        ),
                        child: ListTile(
                          dense: true,
                          visualDensity: VisualDensity.compact,
                          selected: selected,
                          selectedTileColor:
                              colors.accent.withValues(alpha: 0.2),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                          contentPadding: const EdgeInsetsDirectional.only(
                            start: 28,
                            end: 8,
                          ),
                          leading: Icon(
                            item.icon,
                            size: 17,
                            color: selected ? colors.accentSoft : colors.cyan,
                          ),
                          title: Text(
                            item.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: selected
                                  ? colors.textPrimary
                                  : colors.textSecondary,
                              fontSize: 12.2,
                              fontWeight: selected
                                  ? FontWeight.bold
                                  : FontWeight.normal,
                            ),
                          ),
                          onTap: () => _openItem(item),
                        ),
                      );
                    }).toList(),
                  ),
                );
              }).toList(),
            ),
          );
        },
      ),
    );
  }

  /// شريط التبويبات المفتوحة القابل للتمرير والإغلاق (مشابه لأونكس برو)
  Widget _buildTabsStrip(OnyxShellColors colors) {
    return Container(
      height: 42,
      decoration: BoxDecoration(
        color: colors.tabBarBg,
        border: Border(bottom: BorderSide(color: colors.border)),
      ),
      child: ListView.separated(
        controller: _tabsScrollController,
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        itemCount: _openTabs.length,
        separatorBuilder: (_, __) => const SizedBox(width: 6),
        itemBuilder: (_, index) {
          final tab = _openTabs[index];
          final isActive = index == _activeTabIndex;

          return InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => setState(() => _activeTabIndex = index),
            child: Container(
              padding: const EdgeInsetsDirectional.only(start: 10, end: 6),
              decoration: BoxDecoration(
                color: isActive ? colors.surface : colors.surfaceAlt,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: isActive ? colors.accent : colors.border,
                  width: isActive ? 1.2 : 1,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    tab.icon,
                    size: 15,
                    color: isActive ? colors.accentSoft : colors.textSecondary,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    tab.title,
                    style: TextStyle(
                      color:
                          isActive ? colors.textPrimary : colors.textSecondary,
                      fontSize: 12,
                      fontWeight:
                          isActive ? FontWeight.bold : FontWeight.normal,
                    ),
                  ),
                  if (tab.closable) ...[
                    const SizedBox(width: 4),
                    InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => _closeTab(index),
                      child: Padding(
                        padding: const EdgeInsets.all(2),
                        child: Icon(
                          Icons.close_rounded,
                          size: 14,
                          color: colors.textMuted,
                        ),
                      ),
                    ),
                  ] else
                    const SizedBox(width: 6),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildBotPanel({
    required OnyxShellColors colors,
    required VoidCallback onClose,
    required ValueChanged<String> onSend,
    bool isBottomSheet = false,
  }) {
    final quickPrompts = <String>[
      'افتح نقطة البيع',
      if (widget.staffSession.canViewReports) 'الأصناف الناقصة',
      if (widget.staffSession.canViewReports) 'تقرير صنف من مورد',
      'ماهي صلاحياتي',
      'القطاع المفعّل',
    ];

    return Container(
      width: isBottomSheet ? double.infinity : 320,
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: isBottomSheet
            ? const BorderRadius.vertical(top: Radius.circular(20))
            : BorderRadius.zero,
        border: isBottomSheet
            ? null
            : BorderDirectional(start: BorderSide(color: colors.border)),
      ),
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: colors.surfaceAlt,
              borderRadius: isBottomSheet
                  ? const BorderRadius.vertical(top: Radius.circular(20))
                  : BorderRadius.zero,
              border: Border(bottom: BorderSide(color: colors.border)),
            ),
            child: Row(
              children: [
                Icon(Icons.auto_awesome_rounded, color: colors.accentSoft),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'البوت المساعد الذكي',
                    style: TextStyle(
                      color: colors.textPrimary,
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: onClose,
                  icon: Icon(Icons.close, color: colors.textSecondary, size: 20),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(8),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: quickPrompts
                  .map(
                    (prompt) => ActionChip(
                      backgroundColor: colors.surfaceAlt,
                      side: BorderSide(color: colors.border),
                      label: Text(
                        prompt,
                        style: TextStyle(
                          color: colors.cyan,
                          fontSize: 11,
                        ),
                      ),
                      onPressed: () => onSend(prompt),
                    ),
                  )
                  .toList(),
            ),
          ),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.all(10),
              itemCount: _botMessages.length,
              itemBuilder: (_, i) {
                final msg = _botMessages[i];
                return Align(
                  alignment: msg.fromBot
                      ? AlignmentDirectional.centerStart
                      : AlignmentDirectional.centerEnd,
                  child: Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 9,
                    ),
                    constraints: const BoxConstraints(maxWidth: 260),
                    decoration: BoxDecoration(
                      color: msg.fromBot
                          ? colors.surfaceAlt
                          : colors.accent.withValues(alpha: 0.22),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: msg.fromBot
                            ? colors.border
                            : colors.accent.withValues(alpha: 0.5),
                      ),
                    ),
                    child: Text(
                      msg.text,
                      style: TextStyle(
                        color: colors.textPrimary,
                        fontSize: 12.5,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: colors.surfaceAlt,
              border: Border(top: BorderSide(color: colors.border)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _botInputController,
                    style: TextStyle(color: colors.textPrimary, fontSize: 13),
                    onSubmitted: onSend,
                    decoration: InputDecoration(
                      hintText: 'اكتب أمراً أو سؤالاً...',
                      hintStyle:
                          TextStyle(color: colors.textMuted, fontSize: 12.5),
                      isDense: true,
                      filled: true,
                      fillColor: colors.bg,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(20),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                CircleAvatar(
                  radius: 19,
                  backgroundColor: colors.accent,
                  child: IconButton(
                    icon: const Icon(
                      Icons.send_rounded,
                      size: 18,
                      color: Colors.black,
                    ),
                    onPressed: () => onSend(_botInputController.text),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildWorkspace(OnyxShellColors colors, {required bool isWide}) {
    return Expanded(
      child: Column(
        children: [
          if (isWide) _buildTabsStrip(colors),
          Expanded(
            child: IndexedStack(
              index: _activeTabIndex.clamp(0, _openTabs.length - 1),
              children: _openTabs
                  .map(
                    (tab) => KeyedSubtree(
                      key: ValueKey(tab.routeId),
                      child: _buildTabContent(tab, colors),
                    ),
                  )
                  .toList(),
            ),
          ),
        ],
      ),
    );
  }

  /// شريط التنقل السفلي للأندرويد (5 عناصر ثابتة مع حجب التقارير عند التقييد)
  Widget _buildMobileBottomBar(OnyxShellColors colors) {
    final canReports = widget.staffSession.canViewReports;
    final fourthRoute = canReports ? 'report_by_item' : 'sector_sub_0';
    final fourthLabel = canReports ? 'التقارير' : 'القطاع';
    final fourthIcon =
        canReports ? Icons.analytics_outlined : Icons.workspaces_outlined;
    final fourthSelectedIcon =
        canReports ? Icons.analytics_rounded : Icons.workspaces_rounded;

    final activeRoute = _activeItem.routeId;
    int selectedIndex = 4; // المزيد
    if (activeRoute == 'dashboard') {
      selectedIndex = 0;
    } else if (activeRoute == 'pos_fast') {
      selectedIndex = 1;
    } else if (activeRoute == 'items_inquiry') {
      selectedIndex = 2;
    } else if (activeRoute == fourthRoute) {
      selectedIndex = 3;
    }

    return NavigationBar(
      backgroundColor: colors.surface,
      indicatorColor: colors.accent.withValues(alpha: 0.24),
      selectedIndex: selectedIndex,
      onDestinationSelected: (idx) {
        switch (idx) {
          case 0:
            _openRouteById('dashboard');
            break;
          case 1:
            _openRouteById('pos_fast');
            break;
          case 2:
            _openRouteById('items_inquiry');
            break;
          case 3:
            _openRouteById(fourthRoute);
            break;
          case 4:
            _openMobileMoreSheet(colors);
            break;
        }
      },
      destinations: [
        NavigationDestination(
          icon: Icon(Icons.dashboard_outlined, color: colors.textSecondary),
          selectedIcon: Icon(Icons.dashboard_rounded, color: colors.accentSoft),
          label: 'الرئيسية',
        ),
        NavigationDestination(
          icon: Icon(Icons.point_of_sale_outlined, color: colors.textSecondary),
          selectedIcon:
              Icon(Icons.point_of_sale_rounded, color: colors.accentSoft),
          label: 'نقطة البيع',
        ),
        NavigationDestination(
          icon: Icon(Icons.inventory_2_outlined, color: colors.textSecondary),
          selectedIcon:
              Icon(Icons.inventory_2_rounded, color: colors.accentSoft),
          label: 'المخزون',
        ),
        NavigationDestination(
          icon: Icon(fourthIcon, color: colors.textSecondary),
          selectedIcon: Icon(fourthSelectedIcon, color: colors.accentSoft),
          label: fourthLabel,
        ),
        NavigationDestination(
          icon: Icon(Icons.apps_rounded, color: colors.textSecondary),
          selectedIcon: Icon(Icons.apps_rounded, color: colors.accentSoft),
          label: 'المزيد',
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = OnyxShellColors(_isDark);

    return Directionality(
      textDirection: TextDirection.rtl,
      child: CallbackShortcuts(
        bindings: <ShortcutActivator, VoidCallback>{
          const SingleActivator(LogicalKeyboardKey.f2): () =>
              _openRouteById('items_inquiry'),
          const SingleActivator(LogicalKeyboardKey.f4): () =>
              _openRouteById('customers'),
          const SingleActivator(LogicalKeyboardKey.f9): () =>
              _handleShortcut('save'),
          const SingleActivator(LogicalKeyboardKey.f10): () =>
              _handleShortcut('save_print'),
          const SingleActivator(LogicalKeyboardKey.keyW, control: true): () =>
              _closeTab(_activeTabIndex),
          const SingleActivator(LogicalKeyboardKey.keyB, control: true): () =>
              setState(() => _isBotOpen = !_isBotOpen),
          const SingleActivator(LogicalKeyboardKey.escape): () {
            if (_isBotOpen) setState(() => _isBotOpen = false);
          },
        },
        child: Focus(
          autofocus: true,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final isWide = constraints.maxWidth >= _wideBreakpoint;

              return Scaffold(
                backgroundColor: colors.bg,
                bottomNavigationBar:
                    isWide ? null : _buildMobileBottomBar(colors),
                floatingActionButton: isWide
                    ? null
                    : FloatingActionButton(
                        tooltip: 'البوت المساعد',
                        backgroundColor: colors.accent,
                        foregroundColor: Colors.black,
                        onPressed: () => _openMobileBotSheet(colors),
                        child: const Icon(Icons.auto_awesome_rounded),
                      ),
                body: SafeArea(
                  child: Column(
                    children: [
                      _buildTopBar(colors, isWide: isWide),
                      Expanded(
                        child: isWide
                            ? Row(
                                children: [
                                  _buildSidebar(colors),
                                  _buildWorkspace(colors, isWide: true),
                                  if (_isBotOpen)
                                    _buildBotPanel(
                                      colors: colors,
                                      onClose: () =>
                                          setState(() => _isBotOpen = false),
                                      onSend: _handleBotQuery,
                                    ),
                                ],
                              )
                            : Row(
                                children: [
                                  _buildWorkspace(colors, isWide: false),
                                ],
                              ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _BotChatMessage {
  final bool fromBot;
  final String text;

  const _BotChatMessage({required this.fromBot, required this.text});
}
