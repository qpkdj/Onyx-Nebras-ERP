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

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  int _selectedIndex = 0;
  double _salesTotal = 0;
  double _expensesTotal = 0;
  double _profitTotal = 0;
  double _cashTotal = 0;
  List> _recentInvoices = [];

  final _menuItems = [
    {'title': 'الرئيسية', 'icon': Icons.home_outlined},
    {'title': 'الحسابات العامة', 'icon': Icons.account_balance_wallet_outlined},
    {'title': 'المبيعات والفواتير', 'icon': Icons.receipt_long_outlined},
    {'title': 'المشتريات والموردين', 'icon': Icons.shopping_cart_outlined},
    {'title': 'المخازن والمستودعات', 'icon': Icons.inventory_2_outlined},
    {'title': 'الخزينة والبنوك', 'icon': Icons.account_balance_outlined},
    {'title': 'القوائم والتقارير المالية', 'icon': Icons.bar_chart_outlined},
    {'title': 'إدارة المستخدمين', 'icon': Icons.people_outline},
    {'title': 'الإعدادات', 'icon': Icons.settings_outlined},
  ];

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
      _recentInvoices = List>.from(summary['recent'] ?? []);
    });
  }

  Widget _buildActiveScreen(bool isWide) {
    switch (_selectedIndex) {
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

  Widget _buildDashboardContent(bool isWide) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildBreadcrumbHeader(),
        const SizedBox(height: 16),
        _buildKpiCards(isWide),
        const SizedBox(height: 16),
        if (isWide)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 3, child: _buildMonthlyChartCard()),
              const SizedBox(width: 16),
              Expanded(flex: 1, child: _buildExpenseDonutCard()),
            ],
          )
        else ...[
          _buildMonthlyChartCard(),
          const SizedBox(height: 16),
          _buildExpenseDonutCard(),
        ],
        const SizedBox(height: 16),
        if (isWide)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 3, child: _buildRecentTransactionsCard()),
              const SizedBox(width: 16),
              Expanded(flex: 1, child: _buildQuickAccessCard()),
            ],
          )
        else ...[
          _buildRecentTransactionsCard(),
          const SizedBox(height: 16),
          _buildQuickAccessCard(),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final isWide = MediaQuery.of(context).size.width >= 900;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        drawer: isWide ? null : Drawer(child: _buildSidebar(isDrawer: true)),
        body: Row(
          children: [
            if (isWide) SizedBox(width: 240, child: _buildSidebar(isDrawer: false)),
            Expanded(
              child: Column(
                children: [
                  _buildTopBar(isWide),
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(16),
                      child: _buildActiveScreen(isWide),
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
    return Container(
      color: AppTheme.sidebarBg,
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
            child: Row(
              children: [
                Image.asset(
                  'assets/images/logo.png',
                  width: 44,
                  height: 44,
                  errorBuilder: (_, __, ___) => const CircleAvatar(
                    backgroundColor: AppTheme.primaryTeal,
                    child: Icon(Icons.layers, color: AppTheme.accentGold),
                  ),
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('ONYX NEBRAS', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
                      Text('ULTRA ERP', style: TextStyle(color: AppTheme.accentGold, fontWeight: FontWeight.bold, fontSize: 12)),
                      Text('النظام المحاسبي المتكامل', style: TextStyle(color: Colors.white60, fontSize: 10)),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const Divider(color: Colors.white12, height: 1),
          Expanded(
            child: ListView.builder(
              itemCount: _menuItems.length,
              itemBuilder: (context, index) {
                final item = _menuItems[index];
                final isSelected = index == _selectedIndex;
                return Container(
                  margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                  decoration: BoxDecoration(
                    color: isSelected ? Colors.white.withOpacity(0.1) : Colors.transparent,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: ListTile(
                    dense: true,
                    leading: Icon(
                      item['icon'] as IconData,
                      color: isSelected ? AppTheme.accentGold : Colors.white70,
                      size: 20,
                    ),
                    title: Text(
                      item['title'] as String,
                      style: TextStyle(
                        color: isSelected ? AppTheme.accentGold : Colors.white,
                        fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                        fontSize: 13,
                      ),
                    ),
                    onTap: () {
                      setState(() => _selectedIndex = index);
                      if (index == 0) _loadDashboard();
                      if (isDrawer) Navigator.pop(context);
                    },
                  ),
                );
              },
            ),
          ),
          const Divider(color: Colors.white12, height: 1),
          const Padding(
            padding: EdgeInsets.all(14),
            child: Row(
              children: [
                CircleAvatar(radius: 16, backgroundColor: Colors.white24, child: Icon(Icons.person, color: Colors.white, size: 18)),
                SizedBox(width: 10),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('المستخدم:', style: TextStyle(color: Colors.white54, fontSize: 10)),
                    Text('المدير المالي', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTopBar(bool isWide) {
    return Container(
      height: 64,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      color: AppTheme.topBarBg,
      child: Row(
        children: [
          if (!isWide)
            Builder(
              builder: (context) => IconButton(
                icon: const Icon(Icons.menu, color: Colors.white),
                onPressed: () => Scaffold.of(context).openDrawer(),
              ),
            ),
          Expanded(
            flex: 2,
            child: Container(
              height: 36,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(color: Colors.white.withOpacity(0.08), borderRadius: BorderRadius.circular(8)),
              child: const Row(
                children: [
                  Icon(Icons.search, color: Colors.white54, size: 18),
                  SizedBox(width: 8),
                  Text('بحث...', style: TextStyle(color: Colors.white54, fontSize: 12)),
                ],
              ),
            ),
          ),
          if (isWide) ...[
            const SizedBox(width: 12),
            GestureDetector(onTap: () => setState(() => _selectedIndex = 2), child: _topActionBtn('+ فاتورة جديدة', Icons.add)),
            const SizedBox(width: 8),
            GestureDetector(onTap: () => setState(() => _selectedIndex = 5), child: _topActionBtn('سند قبض', Icons.description_outlined)),
            const SizedBox(width: 8),
            GestureDetector(onTap: () => setState(() => _selectedIndex = 5), child: _topActionBtn('سند صرف', Icons.compare_arrows)),
          ],
          const Spacer(),
          const Text('2026/2027', style: TextStyle(color: Colors.white70, fontSize: 12)),
          const SizedBox(width: 12),
          const Icon(Icons.notifications_none, color: Colors.white, size: 20),
          const SizedBox(width: 10),
          const CircleAvatar(radius: 15, backgroundColor: AppTheme.accentGold, child: Icon(Icons.person, color: Colors.white, size: 16)),
        ],
      ),
    );
  }

  Widget _topActionBtn(String label, IconData icon) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(color: Colors.white.withOpacity(0.08), borderRadius: BorderRadius.circular(6), border: Border.all(color: Colors.white12)),
      child: Row(
        children: [
          Icon(icon, color: Colors.white, size: 14),
          const SizedBox(width: 6),
          Text(label, style: const TextStyle(color: Colors.white, fontSize: 11)),
        ],
      ),
    );
  }

  Widget _buildBreadcrumbHeader() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        const Text('الرئيسية  ›  النظام المحاسبي', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: AppTheme.textDark)),
        ElevatedButton.icon(
          style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10)),
          onPressed: () => setState(() => _selectedIndex = 2),
          icon: const Icon(Icons.add, size: 16),
          label: const Text('عملية جديدة', style: TextStyle(fontSize: 12)),
        ),
      ],
    );
  }

  Widget _buildKpiCards(bool isWide) {
    final cards = [
      _kpiCard('إجمالي المبيعات', '\$${_salesTotal.toStringAsFixed(2)}', 'مباشر من SQLite', AppTheme.primaryTeal, true),
      _kpiCard('إجمالي المشتريات', '\$${_expensesTotal.toStringAsFixed(2)}', 'مباشر من SQLite', AppTheme.dangerRed, false),
      _kpiCard('صافي الفرق', '\$${_profitTotal.toStringAsFixed(2)}', 'محدث تلقائياً', AppTheme.successGreen, _profitTotal >= 0),
      _kpiCard('رصيد الخزينة والبنوك', '\$${_cashTotal.toStringAsFixed(2)}', '1001 + 1002', AppTheme.accentGold, true),
    ];
    if (isWide) {
      return Row(children: cards.map((c) => Expanded(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 4), child: c))).toList());
    }
    return GridView.count(crossAxisCount: 2, shrinkWrap: true, physics: const NeverScrollableScrollPhysics(), mainAxisSpacing: 10, crossAxisSpacing: 10, childAspectRatio: 1.45, children: cards);
  }

  Widget _kpiCard(String title, String value, String trend, Color color, bool positive) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: Colors.grey.shade200)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(title, style: const TextStyle(fontSize: 12, color: AppTheme.textMuted, fontWeight: FontWeight.w600)),
              Container(
                padding: const EdgeInsets.all(5),
                decoration: BoxDecoration(color: color.withOpacity(0.12), borderRadius: BorderRadius.circular(6)),
                child: Icon(positive ? Icons.trending_up : Icons.trending_down, size: 14, color: color),
              ),
            ],
          ),
          Text(value, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: AppTheme.textDark)),
          Text(trend, style: TextStyle(fontSize: 11, color: color, fontWeight: FontWeight.bold)),
        ],
      ),
    );
  }

  Widget _buildMonthlyChartCard() {
    return Container(
      height: 290,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: Colors.grey.shade200)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('التحليل المالي الشهري', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
              Row(
                children: [
                  Icon(Icons.circle, size: 10, color: AppTheme.primaryTeal),
                  SizedBox(width: 4),
                  Text('المبيعات', style: TextStyle(fontSize: 11)),
                  SizedBox(width: 12),
                  Icon(Icons.circle, size: 10, color: AppTheme.accentGold),
                  SizedBox(width: 4),
                  Text('المشتريات', style: TextStyle(fontSize: 11)),
                ],
              ),
            ],
          ),
          const SizedBox(height: 16),
          Expanded(
            child: BarChart(
              BarChartData(
                alignment: BarChartAlignment.spaceAround,
                gridData: const FlGridData(show: true, drawVerticalLine: false),
                borderData: FlBorderData(show: false),
                titlesData: FlTitlesData(
                  rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  bottomTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      getTitlesWidget: (val, _) {
                        const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun'];
                        return Text(months[val.toInt() % months.length], style: const TextStyle(fontSize: 10));
                      },
                    ),
                  ),
                ),
                barGroups: List.generate(6, (i) {
                  return BarChartGroupData(x: i, barRods: [
                    BarChartRodData(toY: (i == 5 ? (_salesTotal / 1000).clamp(1, 50) : (10 + i * 3)).toDouble(), color: AppTheme.primaryTeal, width: 10),
                    BarChartRodData(toY: (i == 5 ? (_expensesTotal / 1000).clamp(1, 50) : (6 + i * 2)).toDouble(), color: AppTheme.accentGold, width: 10),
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
      height: 290,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: Colors.grey.shade200)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('توزيع المصروفات', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
          const SizedBox(height: 12),
          Expanded(
            child: PieChart(
              PieChartData(
                sectionsSpace: 2,
                centerSpaceRadius: 36,
                sections: [
                  PieChartSectionData(value: 40, color: AppTheme.primaryTeal, title: '40%', titleStyle: const TextStyle(color: Colors.white, fontSize: 11)),
                  PieChartSectionData(value: 25, color: AppTheme.accentGold, title: '25%', titleStyle: const TextStyle(color: Colors.white, fontSize: 11)),
                  PieChartSectionData(value: 20, color: const Color(0xFF5A9BA0), title: '20%', titleStyle: const TextStyle(color: Colors.white, fontSize: 11)),
                  PieChartSectionData(value: 15, color: const Color(0xFFE07A5F), title: '15%', titleStyle: const TextStyle(color: Colors.white, fontSize: 11)),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          const Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              Text('● تشغيلية', style: TextStyle(fontSize: 10, color: AppTheme.primaryTeal)),
              Text('● رواتب', style: TextStyle(fontSize: 10, color: AppTheme.accentGold)),
              Text('● إيجارات', style: TextStyle(fontSize: 10, color: Color(0xFFE07A5F))),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildRecentTransactionsCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: Colors.grey.shade200)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('آخر الحركات والعمليات المالية', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
          const SizedBox(height: 12),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              headingTextStyle: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: AppTheme.textDark),
              columns: const [
                DataColumn(label: Text('التاريخ')),
                DataColumn(label: Text('رقم المستند')),
                DataColumn(label: Text('الجهة')),
                DataColumn(label: Text('النوع')),
                DataColumn(label: Text('المبلغ')),
                DataColumn(label: Text('الحالة')),
              ],
              rows: _recentInvoices.map((r) {
                final status = '${r['status']}';
                final isSale = r['kind'] == 'sale';
                final total = (r['total'] as num?)?.toDouble() ?? 0.0;
                final badgeColor = status == 'مدفوعة' || status == 'مكتمل' ? AppTheme.successGreen : AppTheme.accentGold;
                return DataRow(cells: [
                  DataCell(Text('${r['date']}', style: const TextStyle(fontSize: 12))),
                  DataCell(Text('${r['invoice_no']}', style: const TextStyle(fontSize: 12))),
                  DataCell(Text('${r['party_name']}', style: const TextStyle(fontSize: 12))),
                  DataCell(Text(isSale ? 'مبيعات' : 'مشتريات', style: const TextStyle(fontSize: 12))),
                  DataCell(Text('\$${total.toStringAsFixed(2)}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold))),
                  DataCell(Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(color: badgeColor.withOpacity(0.15), borderRadius: BorderRadius.circular(12)),
                    child: Text(status, style: TextStyle(color: badgeColor, fontSize: 11, fontWeight: FontWeight.bold)),
                  )),
                ]);
              }).toList(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildQuickAccessCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: Colors.grey.shade200)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('الوصول السريع', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
          const SizedBox(height: 12),
          GestureDetector(onTap: () => setState(() => _selectedIndex = 6), child: _quickBtn('الميزانية العمومية', Icons.balance)),
          const SizedBox(height: 8),
          GestureDetector(onTap: () => setState(() => _selectedIndex = 6), child: _quickBtn('الأرباح والخسائر', Icons.trending_up)),
          const SizedBox(height: 8),
          GestureDetector(onTap: () => setState(() => _selectedIndex = 5), child: _quickBtn('التدفق النقدي', Icons.swap_horiz)),
        ],
      ),
    );
  }

  Widget _quickBtn(String title, IconData icon) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(color: AppTheme.canvasBg, borderRadius: BorderRadius.circular(8), border: Border.all(color: Colors.grey.shade200)),
      child: Row(
        children: [
          Icon(icon, color: AppTheme.primaryTeal, size: 18),
          const SizedBox(width: 10),
          Text(title, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }
}
