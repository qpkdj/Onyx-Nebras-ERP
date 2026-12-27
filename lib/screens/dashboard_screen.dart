import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import '../database/db_helper.dart';
import '../services/in_app_updater.dart';
import 'accounts_screen.dart';
import 'sales_screen.dart';
import 'purchases_screen.dart';
import 'inventory_screen.dart';
import 'treasury_screen.dart';
import 'reports_screen.dart';
import 'users_screen.dart';
import 'settings_screen.dart';
import 'login_screen.dart';

typedef _JsonMap = Map<String, dynamic>;
typedef _JsonList = List<_JsonMap>;

double _toDouble(dynamic value) {
  if (value == null) return 0.0;
  if (value is num) return value.toDouble();
  return double.tryParse('$value'.trim()) ?? 0.0;
}

int _toInt(dynamic value) {
  if (value == null) return 0;
  if (value is num) return value.toInt();
  return int.tryParse('$value'.trim()) ?? _toDouble(value).toInt();
}

_JsonList _toJsonList(dynamic raw) {
  final _JsonList result = [];
  if (raw is Iterable) {
    for (final item in raw) {
      if (item is Map) {
        result.add(_JsonMap.from(item));
      }
    }
  }
  return result;
}

Color _tint(Color color, double opacity) {
  final alpha = (opacity * 255).round().clamp(0, 255);
  return color.withAlpha(alpha);
}

class _NavItem {
  final int index;
  final String title;
  final IconData icon;

  const _NavItem(this.index, this.title, this.icon);
}

class DashboardScreen extends StatefulWidget {
  final _JsonMap currentUser;

  const DashboardScreen({
    super.key,
    required this.currentUser,
  });

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  static const LinearGradient _sidebarGradient = LinearGradient(
    colors: [Color(0xFF061B1F), AppTheme.darkTeal, AppTheme.primaryTeal],
    begin: Alignment.topRight,
    end: Alignment.bottomLeft,
  );

  static const String _supabaseUrl = String.fromEnvironment('SUPABASE_URL');
  static const String _supabaseAnonKey = String.fromEnvironment(
    'SUPABASE_ANON_KEY',
  );

  int _selectedIndex = 0;
  int _itemsCount = 0;
  int _invoicesCount = 0;
  double _totalSales = 0.0;
  int _lowStockCount = 0;
  bool _checkingUpdate = false;
  _JsonList _recentInvoices = [];

  static const List<String> _sectionTitles = [
    'الرئيسية › النظام المحاسبي',
    'الحسابات العامة',
    'المبيعات والفواتير',
    'المشتريات والموردين',
    'المخازن والمستودعات',
    'الخزينة والبنوك',
    'القوائم والتقارير المالية',
    'إدارة المستخدمين',
    'الإعدادات والنسخ الاحتياطي',
  ];

  /// مفاتيح الصلاحيات المقابلة لكل تبويبة في جدول role_permissions
  static const Map<int, String> _permissionKeys = {
    0: 'dashboard',
    1: 'accounts',
    2: 'sales',
    3: 'purchases',
    4: 'inventory',
    5: 'treasury',
    6: 'reports',
    7: 'users',
    8: 'settings',
  };

  @override
  void initState() {
    super.initState();
    _loadDashboardStats();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _checkForUpdates(manual: false);
    });
  }

  Future<void> _checkForUpdates({required bool manual}) async {
    if (_checkingUpdate) return;

    if (_supabaseUrl.trim().isEmpty || _supabaseAnonKey.trim().isEmpty) {
      if (manual && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('إعدادات سيرفر التحديثات غير ممرّرة في هذه النسخة.'),
          ),
        );
      }
      return;
    }

    if (manual) {
      setState(() => _checkingUpdate = true);
    } else {
      _checkingUpdate = true;
    }

    try {
      await InAppUpdater.checkAndShow(
        context,
        supabaseUrl: _supabaseUrl,
        supabaseAnonKey: _supabaseAnonKey,
        appId: 'erp',
        showUpToDateMessage: manual,
      );
    } finally {
      if (mounted && manual) {
        setState(() => _checkingUpdate = false);
      } else {
        _checkingUpdate = false;
      }
    }
  }

  /// التحقق الصارم من صلاحية المستخدم للقسم (الافتراضي: منع لغير المدير العام)
  bool _hasPermission(int index) {
    if (index == 0) return true; // الرئيسية متاحة دائماً

    final role = '${widget.currentUser['role'] ?? ''}'.trim().toLowerCase();
    final uname = '${widget.currentUser['username'] ?? ''}'.trim().toLowerCase();
    // المدير العام فقط (أو حساب admin الرئيسي) يملك جميع الصلاحيات تلقائياً
    if (role == 'مدير عام' || role == 'admin' || uname == 'admin') {
      return true;
    }

    final rawPerms = widget.currentUser['permissions'];
    if (rawPerms is! Map || rawPerms.isEmpty) {
      return false;
    }

    final key = _permissionKeys[index];
    if (key == null || !rawPerms.containsKey(key)) return false;

    final val = rawPerms[key];
    return val == true ||
        '$val' == '1' ||
        '$val'.toLowerCase() == 'true';
  }

  Future<void> _loadDashboardStats() async {
    _JsonList items = [];
    _JsonList invoices = [];

    try {
      final rawItems = await DbHelper.instance.getItems();
      items = _toJsonList(rawItems);
    } catch (_) {
      items = [];
    }

    try {
      final rawInvoices = await DbHelper.instance.getInvoices('sale');
      invoices = _toJsonList(rawInvoices);
    } catch (_) {
      invoices = [];
    }

    double salesSum = 0.0;
    for (final inv in invoices) {
      salesSum += _toDouble(inv['total']);
    }

    int lowCount = 0;
    for (final it in items) {
      final qty = _toInt(it['qty']);
      if (qty <= 15) lowCount++;
    }

    if (!mounted) return;
    setState(() {
      _itemsCount = items.length;
      _invoicesCount = invoices.length;
      _totalSales = salesSum;
      _lowStockCount = lowCount;
      _recentInvoices = invoices.take(5).toList();
    });
  }

  Future<void> _toggleThemeMode() async {
    final nextDark = AppTheme.themeModeNotifier.value != ThemeMode.dark;
    AppTheme.setDarkMode(nextDark);
    try {
      await DbHelper.instance.saveSettingsMap({
        'dark_mode': nextDark ? '1' : '0',
      });
    } catch (_) {
      // تجاهل خطأ حفظ الإعداد مؤقتاً مع الإبقاء على التغيير الفوري في الواجهة
    }
    if (mounted) setState(() {});
  }

  void _logout() {
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute<void>(builder: (_) => const LoginScreen()),
      (route) => false,
    );
  }

  String _currentSectionTitle() {
    if (_selectedIndex >= 0 && _selectedIndex < _sectionTitles.length) {
      return _sectionTitles[_selectedIndex];
    }
    return _sectionTitles.first;
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDark;
    final width = MediaQuery.sizeOf(context).width;
    final isWide = width >= 950;
    final bgColor = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: bgColor,
        drawer: isWide
            ? null
            : Drawer(
                width: width * 0.78 > 290 ? 290 : width * 0.78,
                child: _buildSidebarContent(isWide),
              ),
        body: SafeArea(
          child: Row(
            children: [
              if (isWide)
                SizedBox(width: 250, child: _buildSidebarContent(isWide)),
              Expanded(
                child: Column(
                  children: [
                    _buildTopBar(isDark, isWide, width),
                    Expanded(
                      child: SingleChildScrollView(
                        padding: EdgeInsets.all(isWide ? 20 : 12),
                        child: _buildCurrentView(isDark, isWide),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSidebarContent(bool isWide) {
    final userName = '${widget.currentUser['username'] ?? 'admin'}';
    final userRole = '${widget.currentUser['role'] ?? 'المدير المالي'}';

    const allNavItems = [
      _NavItem(0, 'الرئيسية', Icons.home_outlined),
      _NavItem(1, 'الحسابات العامة', Icons.account_balance_wallet_outlined),
      _NavItem(2, 'المبيعات والفواتير', Icons.receipt_long_outlined),
      _NavItem(3, 'المشتريات والموردين', Icons.shopping_cart_outlined),
      _NavItem(4, 'المخازن والمستودعات', Icons.inventory_2_outlined),
      _NavItem(5, 'الخزينة والبنوك', Icons.account_balance_outlined),
      _NavItem(6, 'القوائم والتقارير المالية', Icons.analytics_outlined),
      _NavItem(7, 'إدارة المستخدمين', Icons.people_outline_rounded),
      _NavItem(8, 'الإعدادات', Icons.settings_outlined),
    ];

    final navItems =
        allNavItems.where((item) => _hasPermission(item.index)).toList();

    return Container(
      decoration: const BoxDecoration(gradient: _sidebarGradient),
      child: SafeArea(
        child: Column(
          children: [
            const SizedBox(height: 20),
            Container(
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                gradient: AppTheme.goldGradient,
                borderRadius: BorderRadius.circular(16),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(13),
                child: Image.asset(
                  'assets/images/logo.png',
                  width: 52,
                  height: 52,
                  fit: BoxFit.cover,
                  errorBuilder: (ctx, err, stack) => Container(
                    width: 52,
                    height: 52,
                    color: AppTheme.darkTeal,
                    child: const Icon(
                      Icons.layers_rounded,
                      color: AppTheme.lightGold,
                      size: 28,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
            const Text(
              'أونكس نبراس',
              style: TextStyle(
                color: Colors.white,
                fontSize: 17,
                fontWeight: FontWeight.w900,
              ),
            ),
            const Text(
              'ULTRA ERP',
              style: TextStyle(
                color: AppTheme.lightGold,
                fontSize: 10.5,
                fontWeight: FontWeight.bold,
                letterSpacing: 1.6,
              ),
            ),
            const SizedBox(height: 16),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                children: navItems
                    .map(
                      (item) => _navTile(
                        item.index,
                        item.title,
                        item.icon,
                        isWide,
                      ),
                    )
                    .toList(),
              ),
            ),
            Container(
              margin: const EdgeInsets.all(10),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: _tint(Colors.white, 0.06),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: _tint(Colors.white, 0.1)),
              ),
              child: Row(
                children: [
                  const CircleAvatar(
                    radius: 17,
                    backgroundColor: AppTheme.accentGold,
                    child: Icon(
                      Icons.person_rounded,
                      color: AppTheme.darkTeal,
                      size: 18,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          userName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: 12,
                          ),
                        ),
                        Text(
                          userRole,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: AppTheme.lightGold,
                            fontSize: 10,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'تسجيل الخروج',
                    constraints: const BoxConstraints(),
                    padding: const EdgeInsets.all(6),
                    icon: const Icon(
                      Icons.logout_rounded,
                      color: Colors.white70,
                      size: 19,
                    ),
                    onPressed: _logout,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _navTile(int index, String title, IconData icon, bool isWide) {
    final active = _selectedIndex == index;
    return Container(
      margin: const EdgeInsets.only(bottom: 4),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () {
          setState(() => _selectedIndex = index);
          if (index == 0) _loadDashboardStats();
          if (!isWide && Navigator.of(context).canPop()) {
            Navigator.of(context).pop();
          }
        },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            gradient: active ? AppTheme.tealGradient : null,
            borderRadius: BorderRadius.circular(12),
            border: active
                ? Border.all(color: _tint(AppTheme.lightGold, 0.4))
                : null,
          ),
          child: Row(
            children: [
              Icon(
                icon,
                color: active ? AppTheme.lightGold : Colors.white70,
                size: 19,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: active ? Colors.white : Colors.white70,
                    fontWeight: active ? FontWeight.bold : FontWeight.w500,
                    fontSize: 12.8,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar(bool isDark, bool isWide, double width) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final barBg = isDark ? AppTheme.darkSurface : Colors.white;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;
    final iconColor = isDark ? AppTheme.lightGold : AppTheme.primaryTeal;

    return Container(
      height: isWide ? 66 : 58,
      padding: EdgeInsets.symmetric(horizontal: isWide ? 18 : 8),
      decoration: BoxDecoration(
        color: barBg,
        border: Border(bottom: BorderSide(color: borderColor)),
      ),
      child: Row(
        children: [
          if (!isWide)
            Builder(
              builder: (ctx) => IconButton(
                icon: Icon(Icons.menu_rounded, color: titleColor),
                onPressed: () => Scaffold.of(ctx).openDrawer(),
              ),
            ),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _currentSectionTitle(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: isWide ? 16.5 : 14.5,
                    fontWeight: FontWeight.w800,
                    color: titleColor,
                  ),
                ),
                Text(
                  'Offline-First • SQLite',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 10, color: mutedColor),
                ),
              ],
            ),
          ),
          if (_selectedIndex == 0)
            IconButton(
              tooltip: 'تحديث الإحصائيات',
              onPressed: _loadDashboardStats,
              icon: Icon(
                Icons.refresh_rounded,
                color: iconColor,
                size: 20,
              ),
            ),
          IconButton(
            tooltip: 'فحص التحديثات',
            visualDensity: isWide
                ? VisualDensity.standard
                : VisualDensity.compact,
            onPressed: _checkingUpdate
                ? null
                : () => _checkForUpdates(manual: true),
            icon: _checkingUpdate
                ? SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: iconColor,
                    ),
                  )
                : Icon(
                    Icons.system_update_rounded,
                    color: iconColor,
                    size: 20,
                  ),
          ),
          IconButton(
            tooltip: isDark ? 'الوضع الفاتح' : 'الوضع الداكن',
            onPressed: _toggleThemeMode,
            icon: Icon(
              isDark ? Icons.light_mode_rounded : Icons.dark_mode_rounded,
              color: iconColor,
              size: 21,
            ),
          ),
          if (width >= 400)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
              decoration: BoxDecoration(
                color: _tint(AppTheme.primaryTeal, isDark ? 0.25 : 0.1),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: _tint(AppTheme.primaryTeal, 0.4)),
              ),
              child: Text(
                '2026',
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.bold,
                  color: iconColor,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildCurrentView(bool isDark, bool isWide) {
    final currentTitle = _currentSectionTitle();

    if (!_hasPermission(_selectedIndex)) {
      return Container(
        width: double.infinity,
        padding: EdgeInsets.all(isWide ? 40 : 28),
        decoration: AppTheme.cardDecoration(dark: isDark),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(
              Icons.lock_person_rounded,
              size: 46,
              color: AppTheme.dangerRed,
            ),
            const SizedBox(height: 12),
            Text(
              'لا تملك صلاحية الوصول إلى $currentTitle',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: isDark ? AppTheme.darkTextPrimary : AppTheme.textDark,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'تواصل مع المدير العام لتفعيل هذه الصلاحية لدورك الحالي.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12.5,
                color: isDark ? AppTheme.darkTextMuted : AppTheme.textMuted,
              ),
            ),
          ],
        ),
      );
    }

    switch (_selectedIndex) {
      case 0:
        return _buildOverview(isDark, isWide);
      case 1:
        return const AccountsScreen();
      case 2:
        return const SalesScreen();
      case 3:
        return const PurchasesScreen();
      case 4:
        return const InventoryScreen();
      case 5:
        return const TreasuryScreen();
      case 6:
        return const ReportsScreen();
      case 7:
        return UsersScreen(currentUser: widget.currentUser);
      case 8:
        return SettingsScreen();
      default:
        return Container(
          width: double.infinity,
          padding: EdgeInsets.all(isWide ? 40 : 28),
          decoration: AppTheme.cardDecoration(dark: isDark),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.construction_rounded,
                size: 44,
                color: isDark ? AppTheme.lightGold : AppTheme.primaryTeal,
              ),
              const SizedBox(height: 12),
              Text(
                'قسم $currentTitle',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 16.5,
                  fontWeight: FontWeight.bold,
                  color: isDark ? AppTheme.darkTextPrimary : AppTheme.textDark,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'جاهز للبرمجة والربط بقاعدة البيانات SQLite',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12.5,
                  color: isDark ? AppTheme.darkTextMuted : AppTheme.textMuted,
                ),
              ),
            ],
          ),
        );
    }
  }

  Widget _buildOverview(bool isDark, bool isWide) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;
    final rowBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        GridView.count(
          crossAxisCount: isWide ? 4 : 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: isWide ? 2.0 : 1.5,
          children: [
            _kpiCard(
              'إجمالي المبيعات',
              '\$${_totalSales.toStringAsFixed(2)}',
              Icons.payments_rounded,
              AppTheme.primaryTeal,
              isDark,
              isWide,
            ),
            _kpiCard(
              'عدد الفواتير',
              '$_invoicesCount',
              Icons.receipt_long_rounded,
              AppTheme.brightTeal,
              isDark,
              isWide,
            ),
            _kpiCard(
              'أصناف المخزن',
              '$_itemsCount',
              Icons.inventory_2_rounded,
              AppTheme.accentGold,
              isDark,
              isWide,
            ),
            _kpiCard(
              'قريب النفاد',
              '$_lowStockCount',
              Icons.warning_amber_rounded,
              _lowStockCount > 0 ? AppTheme.dangerRed : AppTheme.successGreen,
              isDark,
              isWide,
            ),
          ],
        ),
        const SizedBox(height: 16),
        Container(
          width: double.infinity,
          padding: EdgeInsets.all(isWide ? 18 : 14),
          decoration: AppTheme.cardDecoration(dark: isDark),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      'أحدث فواتير المبيعات',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: isWide ? 16 : 14.5,
                        fontWeight: FontWeight.bold,
                        color: titleColor,
                      ),
                    ),
                  ),
                  if (_hasPermission(2))
                    TextButton.icon(
                      onPressed: () => setState(() => _selectedIndex = 2),
                      icon: const Icon(Icons.open_in_new_rounded, size: 15),
                      label: const Text(
                        'نقطة البيع',
                        style: TextStyle(fontSize: 12),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              if (_recentInvoices.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 26),
                  child: Center(
                    child: Text(
                      'لا توجد فواتير مبيعات مسجلة حتى الآن',
                      style: TextStyle(color: mutedColor, fontSize: 12.5),
                    ),
                  ),
                )
              else
                ..._recentInvoices.map((inv) {
                  final total = _toDouble(inv['total']);
                  final status = '${inv['status'] ?? 'غير محدد'}';
                  final isPaid = status == 'مدفوعة';
                  final statusColor =
                      isPaid ? AppTheme.successGreen : AppTheme.accentGold;
                  final partyName = '${inv['party_name'] ?? 'عميل نقدي'}';
                  final invoiceNo = '${inv['invoice_no'] ?? '-'}';
                  final date = '${inv['date'] ?? '-'}';

                  return Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: EdgeInsets.symmetric(
                      horizontal: isWide ? 14 : 10,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: rowBg,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: borderColor),
                    ),
                    child: Row(
                      children: [
                        CircleAvatar(
                          radius: isWide ? 19 : 16,
                          backgroundColor: _tint(statusColor, 0.15),
                          child: Icon(
                            Icons.receipt_long_rounded,
                            color: statusColor,
                            size: 18,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                partyName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13,
                                  color: titleColor,
                                ),
                              ),
                              Text(
                                '$invoiceNo  •  $date',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 10.5,
                                  color: mutedColor,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 6),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              '\$${total.toStringAsFixed(2)}',
                              style: TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 13.5,
                                color: titleColor,
                              ),
                            ),
                            Text(
                              status,
                              style: TextStyle(
                                color: statusColor,
                                fontSize: 10.5,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  );
                }),
            ],
          ),
        ),
      ],
    );
  }

  Widget _kpiCard(
    String title,
    String value,
    IconData icon,
    Color color,
    bool isDark,
    bool isWide,
  ) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;

    return Container(
      padding: EdgeInsets.all(isWide ? 14 : 10),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Row(
        children: [
          Container(
            padding: EdgeInsets.all(isWide ? 10 : 8),
            decoration: BoxDecoration(
              color: _tint(color, isDark ? 0.2 : 0.12),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: color, size: isWide ? 22 : 19),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: isWide ? 11 : 10,
                    color: mutedColor,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 2),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text(
                    value,
                    style: TextStyle(
                      fontSize: isWide ? 18 : 16,
                      fontWeight: FontWeight.w800,
                      color: titleColor,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
