import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import '../database/db_helper.dart';
import '../services/thermal_printer_service.dart';

class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key});

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  int _tabIndex = 0; // 0: تقارير المبيعات, 1: كشف حساب العملاء
  int _statusFilter = 0; // 0: الكل, 1: مدفوعة, 2: آجل
  String _searchQuery = '';
  final _searchCtrl = TextEditingController();

  List _invoices = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    final invs = await DbHelper.instance.getInvoices('sale');
    if (!mounted) return;
    setState(() {
      _invoices = invs;
      _loading = false;
    });
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDark;
    final isWide = MediaQuery.of(context).size.width >= 900;
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final surfaceColor = isDark ? AppTheme.darkSurface : Colors.white;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;

    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 60),
        child: Center(child: CircularProgressIndicator()),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 10,
          runSpacing: 10,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'التقارير وكشف الحساب',
                  style: TextStyle(
                    fontSize: isWide ? 20 : 17.5,
                    fontWeight: FontWeight.w800,
                    color: titleColor,
                  ),
                ),
                Text(
                  'ملخص المبيعات • الذمم والآجل • كشف لكل عميل',
                  style: TextStyle(fontSize: 11.5, color: mutedColor),
                ),
              ],
            ),
            Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: surfaceColor,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: borderColor),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _tabPill('تقارير المبيعات', Icons.analytics_rounded, 0, isDark),
                  _tabPill('كشف العملاء', Icons.groups_rounded, 1, isDark),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        if (_tabIndex == 0)
          _buildSalesReportView(isDark, isWide)
        else
          _buildCustomerStatementsView(isDark, isWide),
      ],
    );
  }

  Widget _tabPill(String label, IconData icon, int index, bool isDark) {
    final active = _tabIndex == index;
    final inactiveColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;

    return InkWell(
      onTap: () => setState(() => _tabIndex = index),
      borderRadius: BorderRadius.circular(10),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          gradient: active ? AppTheme.tealGradient : null,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: active ? AppTheme.lightGold : inactiveColor),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.bold,
                color: active ? Colors.white : inactiveColor,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSalesReportView(bool isDark, bool isWide) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final innerBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;
    final accentIcon = isDark ? AppTheme.lightGold : AppTheme.primaryTeal;

    double totalSales = 0;
    double paidTotal = 0;
    double creditTotal = 0;
    double totalDiscounts = 0;

    for (final inv in _invoices) {
      final total = (inv['total'] as num?)?.toDouble() ?? 0.0;
      final disc = (inv['discount'] as num?)?.toDouble() ?? 0.0;
      totalSales += total;
      totalDiscounts += disc;
      if (inv['status'] == 'مدفوعة') {
        paidTotal += total;
      } else {
        creditTotal += total;
      }
    }

    final filtered = _invoices.where((inv) {
      final isPaid = inv['status'] == 'مدفوعة';
      if (_statusFilter == 1 && !isPaid) return false;
      if (_statusFilter == 2 && isPaid) return false;
      if (_searchQuery.isEmpty) return true;
      final q = _searchQuery.toLowerCase();
      return '${inv['party_name']}'.toLowerCase().contains(q) ||
          '${inv['invoice_no']}'.toLowerCase().contains(q);
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        GridView.count(
          crossAxisCount: isWide ? 4 : 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: isWide ? 2.1 : 1.35,
          children: [
            _statCard('إجمالي المبيعات', '\$${totalSales.toStringAsFixed(2)}', Icons.payments_rounded, AppTheme.primaryTeal, isDark, isWide),
            _statCard('المحصّل (مدفوع)', '\$${paidTotal.toStringAsFixed(2)}', Icons.check_circle_rounded, AppTheme.successGreen, isDark, isWide),
            _statCard('الآجل (ذمم)', '\$${creditTotal.toStringAsFixed(2)}', Icons.schedule_rounded, AppTheme.accentGold, isDark, isWide),
            _statCard('إجمالي الخصومات', '\$${totalDiscounts.toStringAsFixed(2)}', Icons.discount_rounded, AppTheme.dangerRed, isDark, isWide),
          ],
        ),
        const SizedBox(height: 14),
        Container(
          padding: EdgeInsets.all(isWide ? 16 : 12),
          decoration: AppTheme.cardDecoration(dark: isDark),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _searchCtrl,
                decoration: InputDecoration(
                  hintText: 'ابحث باسم العميل أو رقم الفاتورة...',
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  prefixIcon: Icon(Icons.search_rounded, color: accentIcon, size: 20),
                ),
                onChanged: (v) => setState(() => _searchQuery = v.trim()),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _filterChip('الكل (${_invoices.length})', 0, AppTheme.primaryTeal, isDark),
                  _filterChip('مدفوعة', 1, AppTheme.successGreen, isDark),
                  _filterChip('آجل (ذمم)', 2, AppTheme.accentGold, isDark),
                ],
              ),
              const SizedBox(height: 14),
              if (filtered.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 26),
                  child: Center(
                    child: Text('لا توجد فواتير مطابقة', style: TextStyle(color: mutedColor, fontSize: 12.5)),
                  ),
                )
              else
                ...filtered.map((inv) {
                  final total = (inv['total'] as num?)?.toDouble() ?? 0.0;
                  final isPaid = inv['status'] == 'مدفوعة';
                  final statusColor = isPaid ? AppTheme.successGreen : AppTheme.accentGold;
                  return Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: EdgeInsets.symmetric(horizontal: isWide ? 14 : 10, vertical: 10),
                    decoration: BoxDecoration(
                      color: innerBg,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: borderColor),
                    ),
                    child: Row(
                      children: [
                        CircleAvatar(
                          radius: isWide ? 19 : 16,
                          backgroundColor: statusColor.withOpacity(isDark ? 0.22 : 0.14),
                          child: Icon(Icons.receipt_long_rounded, color: statusColor, size: isWide ? 19 : 16),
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
                                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: titleColor),
                              ),
                              Text(
                                '${inv['invoice_no']}  •  ${inv['date']}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 10.5, color: mutedColor),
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
                              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5, color: titleColor),
                            ),
                            Text(
                              '${inv['status']}',
                              style: TextStyle(color: statusColor, fontSize: 10.5, fontWeight: FontWeight.bold),
                            ),
                          ],
                        ),
                        IconButton(
                          constraints: const BoxConstraints(),
                          padding: const EdgeInsets.only(right: 6),
                          icon: Icon(Icons.print_rounded, color: accentIcon, size: 20),
                          tooltip: 'إعادة طباعة',
                          onPressed: () async {
                            final lines = await DbHelper.instance.getInvoiceItems('${inv['invoice_no']}');
                            ThermalPrinterService.printInvoice(
                              invoiceNo: '${inv['invoice_no']}',
                              customerName: '${inv['party_name']}',
                              date: '${inv['date']}',
                              total: total,
                              status: '${inv['status']}',
                              lines: lines,
                            );
                          },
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

  Widget _buildCustomerStatementsView(bool isDark, bool isWide) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final innerBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;
    final accentIcon = isDark ? AppTheme.lightGold : AppTheme.primaryTeal;

    // تجميع الفواتير حسب اسم العميل
    final Map<String, Map<String, dynamic>> summary = {};
    for (final inv in _invoices) {
      final name = '${inv['party_name'] ?? 'عميل نقدي'}'.trim();
      final total = (inv['total'] as num?)?.toDouble() ?? 0.0;
      final isPaid = inv['status'] == 'مدفوعة';

      summary.putIfAbsent(name, () => {
            'name': name,
            'count': 0,
            'total': 0.0,
            'paid': 0.0,
            'credit': 0.0,
            'invoices': [],
          });

      summary[name]!['count'] = (summary[name]!['count'] as int) + 1;
      summary[name]!['total'] = (summary[name]!['total'] as double) + total;
      if (isPaid) {
        summary[name]!['paid'] = (summary[name]!['paid'] as double) + total;
      } else {
        summary[name]!['credit'] = (summary[name]!['credit'] as double) + total;
      }
      (summary[name]!['invoices'] as List).add(inv);
    }

    final customers = summary.values.toList();

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(isWide ? 18 : 12),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: customers.isEmpty
          ? Padding(
              padding: const EdgeInsets.symmetric(vertical: 28),
              child: Center(
                child: Text('لا توجد حسابات عملاء مسجلة حتى الآن', style: TextStyle(color: mutedColor, fontSize: 12.5)),
              ),
            )
          : Column(
              children: customers.map((c) {
                final name = c['name'] as String;
                final count = c['count'] as int;
                final total = c['total'] as double;
                final paid = c['paid'] as double;
                final credit = c['credit'] as double;
                final invList = c['invoices'] as List;

                return Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  decoration: BoxDecoration(
                    color: innerBg,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: borderColor),
                  ),
                  child: Theme(
                    data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                    child: ExpansionTile(
                      tilePadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                      leading: CircleAvatar(
                        backgroundColor: (credit > 0 ? AppTheme.accentGold : AppTheme.successGreen)
                            .withOpacity(isDark ? 0.22 : 0.14),
                        child: Icon(
                          Icons.person_rounded,
                          color: credit > 0 ? AppTheme.accentGold : AppTheme.successGreen,
                          size: 20,
                        ),
                      ),
                      title: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: titleColor),
                      ),
                      subtitle: Text(
                        '$count فواتير • مدفوع: \$${paid.toStringAsFixed(2)}',
                        style: TextStyle(fontSize: 11, color: mutedColor),
                      ),
                      trailing: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            '\$${total.toStringAsFixed(2)}',
                            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5, color: titleColor),
                          ),
                          Text(
                            credit > 0 ? 'آجل: \$${credit.toStringAsFixed(2)}' : 'مسدد بالكامل',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: credit > 0 ? AppTheme.dangerRed : AppTheme.successGreen,
                            ),
                          ),
                        ],
                      ),
                      children: [
                        const Divider(height: 1),
                        Padding(
                          padding: const EdgeInsets.all(10),
                          child: Column(
                            children: invList.map((inv) {
                              final invTotal = (inv['total'] as num?)?.toDouble() ?? 0.0;
                              final isPaid = inv['status'] == 'مدفوعة';
                              return Padding(
                                padding: const EdgeInsets.symmetric(vertical: 4),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(
                                      '${inv['invoice_no']}  (${inv['date']})',
                                      style: TextStyle(fontSize: 11.5, color: mutedColor),
                                    ),
                                    Row(
                                      children: [
                                        Text(
                                          '\$${invTotal.toStringAsFixed(2)}',
                                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: titleColor),
                                        ),
                                        const SizedBox(width: 8),
                                        Icon(
                                          isPaid ? Icons.check_circle_rounded : Icons.schedule_rounded,
                                          size: 16,
                                          color: isPaid ? AppTheme.successGreen : AppTheme.accentGold,
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              );
                            }).toList(),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }).toList(),
            ),
    );
  }

  Widget _statCard(String title, String value, IconData icon, Color color, bool isDark, bool isWide) {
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
              color: color.withOpacity(isDark ? 0.22 : 0.12),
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
                  style: TextStyle(fontSize: isWide ? 11 : 10, color: mutedColor, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 2),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text(
                    value,
                    style: TextStyle(fontSize: isWide ? 18 : 16, fontWeight: FontWeight.w800, color: titleColor),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _filterChip(String label, int index, Color color, bool isDark) {
    final active = _statusFilter == index;
    return InkWell(
      onTap: () => setState(() => _statusFilter = index),
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          color: active ? color : (isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: active ? color : (isDark ? AppTheme.darkBorder : AppTheme.borderLight),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.bold,
            color: active ? Colors.white : (isDark ? AppTheme.darkTextMuted : AppTheme.textMuted),
          ),
        ),
      ),
    );
  }
}
