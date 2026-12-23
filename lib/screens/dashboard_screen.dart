import 'package:flutter/material.dart';
import 'package:fl_chart/fl_chart.dart';
import '../theme/app_theme.dart';
import '../database/db_helper.dart';
import 'accounts_screen.dart';
import 'sales_screen.dart';
import 'purchases_screen.dart';
import 'inventory_screen.dart';
import 'treasury_screen.dart';
import 'reports_screen.dart';
import 'users_screen.dart';
import 'settings_screen.dart';
import 'login_screen.dart';

class DashboardScreen extends StatefulWidget {
  final Map currentUser;

  const DashboardScreen({super.key, required this.currentUser});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  int _selectedId = 0;
  double _salesTotal = 0;
  double _expensesTotal = 0;
  double _profitTotal = 0;
  double _cashTotal = 0;
  List _recentInvoices = [];

  bool _hasPerm(String key) {
    final val = widget.currentUser[key];
    return val == 1 || val == true || '$val' == '1';
  }

  List get _allowedMenuItems {
    final isAdmin = '${widget.currentUser['role']}' == 'مدير نظام';
    final all = [
      {'id': 0, 'title': 'لوحة التحكم', 'icon': Icons.dashboard_rounded, 'show': true},
      {'id': 1, 'title': 'الحسابات العامة', 'icon': Icons.account_balance_wallet_rounded, 'show': isAdmin || _hasPerm('p_reports')},
      {'id': 2, 'title': 'المبيعات ونقطة البيع', 'icon': Icons.point_of_sale_rounded, 'show': isAdmin || _hasPerm('p_sales')},
      {'id': 3, 'title': 'المشتريات والموردين', 'icon': Icons.shopping_bag_rounded, 'show': isAdmin || _hasPerm('p_purchases')},
      {'id': 4, 'title': 'المخازن والباركود', 'icon': Icons.inventory_2_rounded, 'show': isAdmin || _hasPerm('p_inventory')},
      {'id': 5, 'title': 'الخزينة والبنوك', 'icon': Icons.account_balance_rounded, 'show': isAdmin || _hasPerm('p_sales') || _hasPerm('p_reports')},
      {'id': 6, 'title': 'التقارير والعملات', 'icon': Icons.analytics_rounded, 'show': isAdmin || _hasPerm('p_reports')},
      {'id': 7, 'title': 'إدارة المستخدمين', 'icon': Icons.badge_rounded, 'show': isAdmin || _hasPerm('p_settings')},
      {'id': 8, 'title': 'الإعدادات والترخيص', 'icon': Icons.tune_rounded, 'show': isAdmin || _hasPerm('p_settings')},
    ];
    return all.where((item) => item['show'] == true).toList();
  }

  @override
  void initState() {
    super.initState();
    _loadDashboard();
  }

  Future<void> _loadDashboard() async {
    final summary = await DbHelper.instance.getDashboardSummary();
    if (!mounted) return;
    setState(() {
      _salesTotal = (summary['sales'] as num?)?.toDouble() ?? 0;
      _expensesTotal = (summary['expenses'] as num?)?.toDouble() ?? 0;
      _profitTotal = (summary['profit'] as num?)?.toDouble() ?? 0;
      _cashTotal = (summary['cash'] as num?)?.toDouble() ?? 0;
      _recentInvoices = List.from(summary['recent'] ?? []);
    });
  }

  void _confirmLogout() {
    showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          title: const Row(
            children: [
              Icon(Icons.logout_rounded, color: AppTheme.dangerRed),
              SizedBox(width: 8),
              Text('تسجيل الخروج', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            ],
          ),
          content: const Text('هل تريد تسجيل الخروج والعودة إلى شاشة الدخول؟', style: TextStyle(fontSize: 13)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('إلغاء'),
            ),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.dangerRed,
                foregroundColor: Colors.white,
              ),
              onPressed: () {
                Navigator.of(ctx).pop();
                Navigator.of(context).pushAndRemoveUntil(
                  MaterialPageRoute(builder: (_) => const LoginScreen()),
                  (route) => false,
                );
              },
              icon: const Icon(Icons.logout_rounded, size: 16),
              label: const Text('خروج'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildActiveScreen(bool isWide) {
    switch (_selectedId) {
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
        return const UsersScreen();
      case 8:
        return const SettingsScreen();
      default:
        return _buildDashboardContent(isWide);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isWide = MediaQuery.of(context).size.width >= 950;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        drawer: isWide ? null : Drawer(child: _buildSidebar(isDrawer: true)),
        body: Row(
          children: [
            if (isWide) SizedBox(width: 260, child: _buildSidebar(isDrawer: false)),
            Expanded(
              child: Column(
                children: [
                  _buildTopBar(isWide),
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(20),
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 220),
                        child: _buildActiveScreen(isWide),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSidebar({required bool isDrawer}) {
    final menuItems = _allowedMenuItems;
    final userName = '${widget.currentUser['name'] ?? 'مستخدم'}';
    final userRole = '${widget.currentUser['role'] ?? 'صلاحية مخصصة'}';

    return Container(
      decoration: const BoxDecoration(gradient: AppTheme.darkExecutiveGradient),
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(18, 28, 18, 22),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    gradient: AppTheme.goldGradient,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(11),
                    child: Image.asset(
                      'assets/images/logo.png',
                      width: 46,
                      height: 46,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => Container(
                        width: 46,
                        height: 46,
                        color: AppTheme.primaryTeal,
                        child: const Icon(Icons.layers_rounded, color: AppTheme.lightGold, size: 26),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('ONYX NEBRAS', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 15, letterSpacing: 0.6)),
                      Text('ULTRA ERP', style: TextStyle(color: AppTheme.lightGold, fontWeight: FontWeight.bold, fontSize: 12, letterSpacing: 1.2)),
                      Text('النظام المحاسبي الذكي', style: TextStyle(color: Colors.white54, fontSize: 10)),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Divider(color: Colors.white.withOpacity(0.08), height: 1),
          const SizedBox(height: 10),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              itemCount: menuItems.length,
              itemBuilder: (context, index) {
                final item = menuItems[index] as Map;
                final int id = item['id'] as int;
                final isSelected = id == _selectedId;
                return AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  margin: const EdgeInsets.symmetric(vertical: 3),
                  decoration: BoxDecoration(
                    gradient: isSelected ? AppTheme.tealGradient : null,
                    borderRadius: BorderRadius.circular(12),
                    border: isSelected ? Border.all(color: AppTheme.brightTeal.withOpacity(0.5)) : null,
                  ),
                  child: ListTile(
                    dense: true,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    leading: Icon(
                      item['icon'] as IconData,
                      color: isSelected ? AppTheme.lightGold : Colors.white60,
                      size: 21,
                    ),
                    title: Text(
                      item['title'] as String,
                      style: TextStyle(
                        color: isSelected ? Colors.white : Colors.white70,
                        fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                        fontSize: 13.5,
                      ),
                    ),
                    onTap: () {
                      setState(() => _selectedId = id);
                      if (id == 0) _loadDashboard();
                      if (isDrawer) Navigator.pop(context);
                    },
                  ),
                );
              },
            ),
          ),
          Container(
            margin: const EdgeInsets.all(14),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.05),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.white.withOpacity(0.08)),
            ),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(gradient: AppTheme.goldGradient, borderRadius: BorderRadius.circular(10)),
                  child: const Icon(Icons.person_rounded, color: AppTheme.sidebarBg, size: 22),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(userName, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.bold)),
                      Text(userRole, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Color(0xFF56D4A5), fontSize: 10)),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.logout_rounded, color: AppTheme.lightGold, size: 20),
                  tooltip: 'تسجيل الخروج',
                  onPressed: _confirmLogout,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTopBar(bool isWide) {
    final isAdmin = '${widget.currentUser['role']}' == 'مدير نظام';
    final canSales = isAdmin || _hasPerm('p_sales');
    final canTreasury = isAdmin || _hasPerm('p_sales') || _hasPerm('p_reports');

    return Container(
      height: 70,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      decoration: BoxDecoration(
        color: Colors.white,
        border: const Border(bottom: BorderSide(color: AppTheme.borderLight)),
        boxShadow: AppTheme.softShadow,
      ),
      child: Row(
        children: [
          if (!isWide)
            Builder(
              builder: (context) => IconButton(
                icon: const Icon(Icons.menu_rounded, color: AppTheme.textDark),
                onPressed: () => Scaffold.of(context).openDrawer(),
              ),
            ),
          Expanded(
            flex: 2,
            child: Container(
              height: 40,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: AppTheme.canvasBg,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppTheme.borderLight),
              ),
              child: const Row(
                children: [
                  Icon(Icons.search_rounded, color: AppTheme.textMuted, size: 19),
                  SizedBox(width: 8),
                  Text('ابحث عن فاتورة، صنف، عميل، أو حساب...', style: TextStyle(color: AppTheme.textMuted, fontSize: 12)),
                ],
              ),
            ),
          ),
          if (isWide) ...[
            if (canSales) ...[
              const SizedBox(width: 16),
              _quickTopPill('فاتورة مبيعات', Icons.add_rounded, AppTheme.primaryTeal, () => setState(() => _selectedId = 2)),
            ],
            if (canTreasury) ...[
              const SizedBox(width: 8),
              _quickTopPill('سند قبض', Icons.arrow_downward_rounded, AppTheme.successGreen, () => setState(() => _selectedId = 5)),
              const SizedBox(width: 8),
              _quickTopPill('سند صرف', Icons.arrow_upward_rounded, AppTheme.dangerRed, () => setState(() => _selectedId = 5)),
            ],
          ],
          const Spacer(),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: AppTheme.accentGold.withOpacity(0.14),
              borderRadius: BorderRadius.circular(20),
            ),
            child: const Text('2026 / 2027', style: TextStyle(color: Color(0xFF9C7221), fontWeight: FontWeight.bold, fontSize: 11)),
          ),
        ],
      ),
    );
  }

  Widget _quickTopPill(String title, IconData icon, Color color, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: color.withOpacity(0.1),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: color.withOpacity(0.25)),
        ),
        child: Row(
          children: [
            Icon(icon, color: color, size: 15),
            const SizedBox(width: 5),
            Text(title, style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.bold)),
          ],
        ),
      ),
    );
  }

  Widget _buildDashboardContent(bool isWide) {
    final userName = '${widget.currentUser['name'] ?? 'مستخدم'}';
    final isAdmin = '${widget.currentUser['role']}' == 'مدير نظام';
    final canSales = isAdmin || _hasPerm('p_sales');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(
            gradient: AppTheme.tealGradient,
            borderRadius: BorderRadius.circular(20),
            boxShadow: AppTheme.softShadow,
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('مرحباً بك، $userName', style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 6),
                    Text('ملخص الأداء المالي الفوري • جميع العمليات تعمل محلياً بسرعة فائقة بدون إنترنت', style: TextStyle(color: Colors.white.withOpacity(0.85), fontSize: 13)),
                  ],
                ),
              ),
              if (isWide && canSales)
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.accentGold,
                    foregroundColor: AppTheme.sidebarBg,
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                  ),
                  onPressed: () => setState(() => _selectedId = 2),
                  icon: const Icon(Icons.point_of_sale_rounded, size: 18),
                  label: const Text('فتح نقطة البيع (POS)', style: TextStyle(fontWeight: FontWeight.bold)),
                ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        _buildKpiCards(isWide),
        const SizedBox(height: 20),
        if (isWide)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 3, child: _buildMonthlyChartCard()),
              const SizedBox(width: 18),
              Expanded(flex: 1, child: _buildExpenseDonutCard()),
            ],
          )
        else ...[
          _buildMonthlyChartCard(),
          const SizedBox(height: 18),
          _buildExpenseDonutCard(),
        ],
        const SizedBox(height: 20),
        _buildRecentTransactionsCard(),
      ],
    );
  }

  Widget _buildKpiCards(bool isWide) {
    final cards = [
      _kpiCard('إجمالي المبيعات', '\$${_salesTotal.toStringAsFixed(2)}', 'إيرادات محققة', Icons.trending_up_rounded, AppTheme.primaryTeal),
      _kpiCard('إجمالي المشتريات', '\$${_expensesTotal.toStringAsFixed(2)}', 'فواتير التوريد', Icons.shopping_bag_rounded, AppTheme.dangerRed),
      _kpiCard('صافي الأداء', '\$${_profitTotal.toStringAsFixed(2)}', 'الفرق المباشر', Icons.auto_graph_rounded, AppTheme.successGreen),
      _kpiCard('السيولة (صندوق + بنك)', '\$${_cashTotal.toStringAsFixed(2)}', 'رصيد متاح الآن', Icons.account_balance_wallet_rounded, AppTheme.accentGold),
    ];

    if (isWide) {
      return Row(
        children: cards.map((c) => Expanded(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 6), child: c))).toList(),
      );
    }
    return GridView.count(
      crossAxisCount: 2,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: 12,
      crossAxisSpacing: 12,
      childAspectRatio: 1.35,
      children: cards,
    );
  }

  Widget _kpiCard(String title, String value, String subtitle, IconData icon, Color color) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: AppTheme.cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(child: Text(title, style: const TextStyle(fontSize: 12.5, color: AppTheme.textMuted, fontWeight: FontWeight.w700), overflow: TextOverflow.ellipsis)),
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(color: color.withOpacity(0.12), borderRadius: BorderRadius.circular(10)),
                child: Icon(icon, size: 18, color: color),
              ),
            ],
          ),
          Text(value, style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w800, color: AppTheme.textDark)),
          Text(subtitle, style: TextStyle(fontSize: 11, color: color, fontWeight: FontWeight.bold)),
        ],
      ),
    );
  }

  Widget _buildMonthlyChartCard() {
    return Container(
      height: 300,
      padding: const EdgeInsets.all(20),
      decoration: AppTheme.cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('الأداء المالي الشهري', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: AppTheme.textDark)),
              Row(
                children: [
                  Icon(Icons.circle, size: 10, color: AppTheme.primaryTeal),
                  SizedBox(width: 5),
                  Text('المبيعات', style: TextStyle(fontSize: 11)),
                  SizedBox(width: 12),
                  Icon(Icons.circle, size: 10, color: AppTheme.accentGold),
                  SizedBox(width: 5),
                  Text('المشتريات', style: TextStyle(fontSize: 11)),
                ],
              ),
            ],
          ),
          const SizedBox(height: 18),
          Expanded(
            child: BarChart(
              BarChartData(
                alignment: BarChartAlignment.spaceAround,
                gridData: FlGridData(show: true, drawVerticalLine: false, getDrawingHorizontalLine: (_) => const FlLine(color: AppTheme.borderLight, strokeWidth: 1)),
                borderData: FlBorderData(show: false),
                titlesData: FlTitlesData(
                  rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  bottomTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      getTitlesWidget: (val, _) {
                        const months = ['يناير', 'فبراير', 'مارس', 'أبريل', 'مايو', 'يونيو'];
                        return Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(months[val.toInt() % months.length], style: const TextStyle(fontSize: 10, color: AppTheme.textMuted)),
                        );
                      },
                    ),
                  ),
                ),
                barGroups: List.generate(6, (i) {
                  return BarChartGroupData(x: i, barRods: [
                    BarChartRodData(toY: (i == 5 ? (_salesTotal / 1000).clamp(4, 50) : (12 + i * 3)).toDouble(), color: AppTheme.primaryTeal, width: 12, borderRadius: BorderRadius.circular(4)),
                    BarChartRodData(toY: (i == 5 ? (_expensesTotal / 1000).clamp(3, 50) : (7 + i * 2)).toDouble(), color: AppTheme.accentGold, width: 12, borderRadius: BorderRadius.circular(4)),
                  ]);
                }),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildExpenseDonutCard() {
    return Container(
      height: 300,
      padding: const EdgeInsets.all(20),
      decoration: AppTheme.cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('توزيع المصروفات', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: AppTheme.textDark)),
          const SizedBox(height: 12),
          Expanded(
            child: PieChart(
              PieChartData(
                sectionsSpace: 3,
                centerSpaceRadius: 38,
                sections: [
                  PieChartSectionData(value: 45, color: AppTheme.primaryTeal, title: '45%', titleStyle: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold)),
                  PieChartSectionData(value: 30, color: AppTheme.accentGold, title: '30%', titleStyle: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold)),
                  PieChartSectionData(value: 25, color: const Color(0xFF4F9DA6), title: '25%', titleStyle: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold)),
                ],
              ),
            ),
          ),
          const Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              Text('● تشغيلية', style: TextStyle(fontSize: 11, color: AppTheme.primaryTeal, fontWeight: FontWeight.bold)),
              Text('● رواتب', style: TextStyle(fontSize: 11, color: AppTheme.accentGold, fontWeight: FontWeight.bold)),
              Text('● أخرى', style: TextStyle(fontSize: 11, color: Color(0xFF4F9DA6), fontWeight: FontWeight.bold)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildRecentTransactionsCard() {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: AppTheme.cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text('آخر العمليات والفواتير', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: AppTheme.textDark)),
              if ('${widget.currentUser['role']}' == 'مدير نظام' || _hasPerm('p_sales'))
                TextButton(onPressed: () => setState(() => _selectedId = 2), child: const Text('عرض الكل')),
            ],
          ),
          const SizedBox(height: 8),
          ..._recentInvoices.map((r) {
            final isSale = r['kind'] == 'sale';
            final status = '${r['status']}';
            final total = (r['total'] as num?)?.toDouble() ?? 0.0;
            final badgeColor = status == 'مدفوعة' || status == 'مكتمل' ? AppTheme.successGreen : AppTheme.accentGold;
            return Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: AppTheme.canvasBg,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppTheme.borderLight),
              ),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 20,
                    backgroundColor: (isSale ? AppTheme.primaryTeal : AppTheme.accentGold).withOpacity(0.14),
                    child: Icon(isSale ? Icons.receipt_long_rounded : Icons.shopping_bag_rounded, color: isSale ? AppTheme.primaryTeal : AppTheme.accentGold, size: 20),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${r['party_name']}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5)),
                        Text('${r['invoice_no']}  •  ${r['date']}', style: const TextStyle(color: AppTheme.textMuted, fontSize: 11)),
                      ],
                    ),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text('\$${total.toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14, color: AppTheme.textDark)),
                      Container(
                        margin: const EdgeInsets.only(top: 3),
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(color: badgeColor.withOpacity(0.15), borderRadius: BorderRadius.circular(8)),
                        child: Text(status, style: TextStyle(color: badgeColor, fontSize: 10, fontWeight: FontWeight.bold)),
                      ),
                    ],
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }
}
