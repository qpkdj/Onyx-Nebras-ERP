import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import '../database/db_helper.dart';
import 'sales_screen.dart';
import 'inventory_screen.dart';
import 'login_screen.dart';

class DashboardScreen extends StatefulWidget {
  final Map<String, dynamic> currentUser;

  const DashboardScreen({
    super.key,
    required this.currentUser,
  });

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  int _selectedIndex = 0;
  int _itemsCount = 0;
  int _invoicesCount = 0;
  double _totalSales = 0.0;
  int _lowStockCount = 0;
  List _recentInvoices = [];

  @override
  void initState() {
    super.initState();
    _loadDashboardStats();
  }

  Future<void> _loadDashboardStats() async {
    final items = await DbHelper.instance.getItems();
    final invoices = await DbHelper.instance.getInvoices('sale');

    double salesSum = 0.0;
    for (final inv in invoices) {
      salesSum += (inv['total'] as num?)?.toDouble() ?? 0.0;
    }

    int lowCount = 0;
    for (final it in items) {
      final qty = (it['qty'] as num?)?.toInt() ?? 0;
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
    AppTheme.themeModeNotifier.value =
        nextDark ? ThemeMode.dark : ThemeMode.light;
    await DbHelper.instance.saveSettingsMap({
      'dark_mode': nextDark ? '1' : '0',
    });
    if (mounted) setState(() {});
  }

  void _logout() {
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => const LoginScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDark;
    final width = MediaQuery.of(context).size.width;
    final isWide = width >= 950;
    final bgColor = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: bgColor,
        drawer: isWide ? null : Drawer(child: _buildSidebarContent(isWide)),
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
    final userRole = '${widget.currentUser['role'] ?? 'مدير النظام'}';

    return Container(
      decoration: const BoxDecoration(gradient: AppTheme.darkExecutiveGradient),
      child: SafeArea(
        child: Column(
          children: [
            const SizedBox(height: 24),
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
                  width: 56,
                  height: 56,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => Container(
                    width: 56,
                    height: 56,
                    color: AppTheme.sidebarBg,
                    child: const Icon(
                      Icons.layers_rounded,
                      color: AppTheme.lightGold,
                      size: 30,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              'أونكس نبراس',
              style: TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.w900,
              ),
            ),
            const Text(
              'ULTRA ERP',
              style: TextStyle(
                color: AppTheme.lightGold,
                fontSize: 11,
                fontWeight: FontWeight.bold,
                letterSpacing: 1.8,
              ),
            ),
            const SizedBox(height: 24),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                children: [
                  _navTile(0, 'لوحة القيادة', Icons.dashboard_rounded, isWide),
                  _navTile(1, 'المبيعات (POS)', Icons.point_of_sale_rounded, isWide),
                  _navTile(2, 'المخازن والباركود', Icons.inventory_2_rounded, isWide),
                ],
              ),
            ),
            Container(
              margin: const EdgeInsets.all(12),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.06),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: Colors.white.withOpacity(0.1)),
              ),
              child: Row(
                children: [
                  const CircleAvatar(
                    radius: 18,
                    backgroundColor: AppTheme.accentGold,
                    child: Icon(
                      Icons.person_rounded,
                      color: AppTheme.sidebarBg,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 10),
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
                            fontSize: 12.5,
                          ),
                        ),
                        Text(
                          userRole,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: AppTheme.lightGold,
                            fontSize: 10.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'تسجيل الخروج',
                    icon: const Icon(
                      Icons.logout_rounded,
                      color: Colors.white70,
                      size: 20,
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
      margin: const EdgeInsets.only(bottom: 6),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () {
          setState(() => _selectedIndex = index);
          if (index == 0) _loadDashboardStats();
          if (!isWide) Navigator.of(context).pop();
        },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            gradient: active ? AppTheme.tealGradient : null,
            borderRadius: BorderRadius.circular(12),
            border: active
                ? Border.all(color: AppTheme.lightGold.withOpacity(0.4))
                : null,
          ),
          child: Row(
            children: [
              Icon(
                icon,
                color: active ? AppTheme.lightGold : Colors.white70,
                size: 20,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: active ? Colors.white : Colors.white70,
                    fontWeight: active ? FontWeight.bold : FontWeight.w500,
                    fontSize: 13.5,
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
    final titles = [
      'لوحة القيادة',
      'المبيعات (POS)',
      'المخازن والباركود',
    ];

    return Container(
      height: isWide ? 68 : 60,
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
                  titles[_selectedIndex],
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: isWide ? 17 : 15,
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
          IconButton(
            tooltip: isDark ? 'الوضع الفاتح' : 'الوضع الداكن',
            onPressed: _toggleThemeMode,
            icon: Icon(
              isDark ? Icons.light_mode_rounded : Icons.dark_mode_rounded,
              color: isDark ? AppTheme.lightGold : AppTheme.primaryTeal,
              size: 22,
            ),
          ),
          if (width >= 420)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: AppTheme.primaryTeal.withOpacity(isDark ? 0.25 : 0.1),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: AppTheme.primaryTeal.withOpacity(0.4),
                ),
              ),
              child: Text(
                '2026',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  color: isDark ? AppTheme.lightGold : AppTheme.primaryTeal,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildCurrentView(bool isDark, bool isWide) {
    if (_selectedIndex == 1) return const SalesScreen();
    if (_selectedIndex == 2) return const InventoryScreen();
    return _buildOverview(isDark, isWide);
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
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: isWide ? 2.0 : 1.35,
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
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 6,
                children: [
                  Text(
                    'أحدث فواتير المبيعات',
                    style: TextStyle(
                      fontSize: isWide ? 16 : 14.5,
                      fontWeight: FontWeight.bold,
                      color: titleColor,
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () => setState(() => _selectedIndex = 1),
                    icon: const Icon(Icons.open_in_new_rounded, size: 16),
                    label: const Text('فتح نقطة البيع', style: TextStyle(fontSize: 12.5)),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (_recentInvoices.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 28),
                  child: Center(
                    child: Text(
                      'لا توجد فواتير مبيعات مسجلة حتى الآن',
                      style: TextStyle(color: mutedColor, fontSize: 12.5),
                    ),
                  ),
                )
              else
                ..._recentInvoices.map((inv) {
                  final total = (inv['total'] as num?)?.toDouble() ?? 0.0;
                  final isPaid = inv['status'] == 'مدفوعة';
                  final statusColor =
                      isPaid ? AppTheme.successGreen : AppTheme.accentGold;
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
                          radius: isWide ? 20 : 17,
                          backgroundColor: statusColor.withOpacity(0.15),
                          child: Icon(
                            Icons.receipt_long_rounded,
                            color: statusColor,
                            size: isWide ? 19 : 17,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${inv['party_name']}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13,
                                  color: titleColor,
                                ),
                              ),
                              Text(
                                '${inv['invoice_no']}  •  ${inv['date']}',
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
                        const SizedBox(width: 8),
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
                              '${inv['status']}',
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
              color: color.withOpacity(isDark ? 0.2 : 0.12),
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
