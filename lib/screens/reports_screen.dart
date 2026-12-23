import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import '../database/db_helper.dart';

class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key});

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  // التبويبات الرئيسية
  int _mainTab = 0; // 0: تقارير الأصناف والعمليات, 1: ميزان المراجعة, 2: دفتر اليومية, 3: أسعار الصرف, 4: إقفال اليومية (Z)

  // نوع التقرير الفرعي داخل "تقارير الأصناف والعمليات"
  String _reportType = 'حسب الصنف';
  String _searchQuery = '';
  String _selectedParty = 'الكل';
  String _selectedBarcode = '';
  String _selectedStatus = 'الكل';

  List _trialBalance = [];
  List _journalEntries = [];
  List _currencies = [];
  List _allItems = [];
  List _salesInvoices = [];
  List _purchaseInvoices = [];
  List _vouchers = [];
  List _itemMovements = [];
  Map _dailyReport = {};

  final _searchCtrl = TextEditingController();

  final List _reportTypes = [
    {'title': 'حسب الصنف', 'icon': Icons.inventory_2_rounded},
    {'title': 'حسب المجموعة', 'icon': Icons.category_rounded},
    {'title': 'حسب المورد', 'icon': Icons.local_shipping_rounded},
    {'title': 'حسب العميل', 'icon': Icons.person_search_rounded},
    {'title': 'حسب المبيعات', 'icon': Icons.point_of_sale_rounded},
    {'title': 'حسب المشتريات', 'icon': Icons.shopping_bag_rounded},
    {'title': 'حسب التوريد والصرف', 'icon': Icons.swap_vert_circle_rounded},
    {'title': 'حسب تاريخ الانتهاء', 'icon': Icons.event_busy_rounded},
    {'title': 'حسب الطلب (إعادة الطلب)', 'icon': Icons.warning_amber_rounded},
    {'title': 'الأكثر مبيعاً', 'icon': Icons.trending_up_rounded},
    {'title': 'الأرباح والخسائر', 'icon': Icons.analytics_rounded},
  ];

  @override
  void initState() {
    super.initState();
    _loadAll();
  }

  Future<void> _loadAll() async {
    final now = DateTime.now();
    final todayStr = '${now.day}/${now.month}/${now.year}';

    final tb = await DbHelper.instance.getTrialBalance();
    final je = await DbHelper.instance.getJournalEntries();
    final cur = await DbHelper.instance.getCurrencies();
    final items = await DbHelper.instance.getItems();
    final sales = await DbHelper.instance.getInvoices('sale');
    final purchases = await DbHelper.instance.getInvoices('purchase');
    final vouchers = await DbHelper.instance.getVouchers();
    final daily = await DbHelper.instance.getDailyClosingReport(todayStr);

    if (!mounted) return;
    setState(() {
      _trialBalance = tb;
      _journalEntries = je;
      _currencies = cur;
      _allItems = items;
      _salesInvoices = sales;
      _purchaseInvoices = purchases;
      _vouchers = vouchers;
      _dailyReport = daily;
      if (_selectedBarcode.isEmpty && items.isNotEmpty) {
        _selectedBarcode = '${items.first['barcode']}';
      }
    });

    if (_selectedBarcode.isNotEmpty) {
      await _loadItemMovement(_selectedBarcode);
    }
  }

  Future<void> _loadItemMovement(String barcode) async {
    final moves = await DbHelper.instance.getItemMovement(barcode);
    if (!mounted) return;
    setState(() {
      _selectedBarcode = barcode;
      _itemMovements = moves;
    });
  }

  void _editCurrencyRate(String code, String name, double currentRate) {
    final ctrl = TextEditingController(text: '$currentRate');
    showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text('تعديل سعر صرف $name ($code)'),
          content: TextField(
            controller: ctrl,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'سعر الصرف مقابل الدولار (USD)'),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.white),
              onPressed: () async {
                final val = double.tryParse(ctrl.text.trim());
                if (val == null || val <= 0) return;
                await DbHelper.instance.updateCurrencyRate(code, val);
                if (ctx.mounted) Navigator.pop(ctx);
                _loadAll();
              },
              child: const Text('حفظ'),
            ),
          ],
        ),
      ),
    );
  }

  String _extractGroup(String name) {
    if (name.contains('-')) {
      return name.split('-').last.trim();
    }
    if (name.contains(' ')) {
      return name.split(' ').first.trim();
    }
    return 'عام';
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('مركز التقارير والتحليل المالي الذكي', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: AppTheme.textDark)),
            Text('تقارير الأصناف، المجموعات، الموردين، العملاء، المبيعات، المشتريات، التوريد والصرف، والعملات', style: TextStyle(fontSize: 12, color: AppTheme.textMuted)),
          ],
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _mainTabBtn('تقارير الأصناف والعمليات', 0, Icons.auto_awesome_mosaic_rounded),
            _mainTabBtn('ميزان المراجعة', 1, Icons.fact_check_outlined),
            _mainTabBtn('دفتر اليومية', 2, Icons.menu_book_outlined),
            _mainTabBtn('أسعار الصرف', 3, Icons.currency_exchange),
            _mainTabBtn('إقفال اليومية (Z)', 4, Icons.point_of_sale),
          ],
        ),
        const SizedBox(height: 16),
        if (_mainTab == 0) _buildSmartReportsHub(),
        if (_mainTab == 1) _buildTrialBalance(),
        if (_mainTab == 2) _buildJournalEntries(),
        if (_mainTab == 3) _buildCurrencies(),
        if (_mainTab == 4) _buildDailyClosing(),
      ],
    );
  }

  Widget _mainTabBtn(String label, int index, IconData icon) {
    final active = _mainTab == index;
    return ElevatedButton.icon(
      style: ElevatedButton.styleFrom(
        backgroundColor: active ? AppTheme.primaryTeal : Colors.white,
        foregroundColor: active ? Colors.white : AppTheme.textDark,
        side: BorderSide(color: active ? AppTheme.primaryTeal : AppTheme.borderLight),
      ),
      onPressed: () {
        setState(() => _mainTab = index);
        _loadAll();
      },
      icon: Icon(icon, size: 16),
      label: Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
    );
  }

  Widget _buildSmartReportsHub() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // شريط اختيار نوع التقرير
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: AppTheme.cardDecoration(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('اختر نوع التقرير:', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: AppTheme.textDark)),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: _reportTypes.map((rt) {
                  final title = '${rt['title']}';
                  final icon = rt['icon'] as IconData;
                  final active = _reportType == title;
                  return InkWell(
                    onTap: () {
                      setState(() {
                        _reportType = title;
                        _selectedParty = 'الكل';
                        _selectedStatus = 'الكل';
                      });
                    },
                    borderRadius: BorderRadius.circular(10),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        gradient: active ? AppTheme.tealGradient : null,
                        color: active ? null : AppTheme.canvasBg,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: active ? AppTheme.primaryTeal : AppTheme.borderLight),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(icon, size: 15, color: active ? AppTheme.lightGold : AppTheme.primaryTeal),
                          const SizedBox(width: 6),
                          Text(title, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: active ? Colors.white : AppTheme.textDark)),
                        ],
                      ),
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _searchCtrl,
                decoration: InputDecoration(
                  hintText: 'بحث سريع داخل تقرير ($_reportType)...',
                  prefixIcon: const Icon(Icons.search_rounded, color: AppTheme.primaryTeal),
                ),
                onChanged: (v) => setState(() => _searchQuery = v.trim()),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _buildSelectedReportContent(),
      ],
    );
  }

  Widget _buildSelectedReportContent() {
    switch (_reportType) {
      case 'حسب الصنف':
        return _reportByItem();
      case 'حسب المجموعة':
        return _reportByGroup();
      case 'حسب المورد':
        return _reportByParty(isSale: false, title: 'تقرير المشتريات حسب المورد');
      case 'حسب العميل':
        return _reportByParty(isSale: true, title: 'تقرير المبيعات حسب العميل');
      case 'حسب المبيعات':
        return _reportInvoices(isSale: true, title: 'تقرير المبيعات التفصيلي');
      case 'حسب المشتريات':
        return _reportInvoices(isSale: false, title: 'تقرير المشتريات التفصيلي');
      case 'حسب التوريد والصرف':
        return _reportSupplyAndIssue();
      case 'حسب تاريخ الانتهاء':
        return _reportByExpiry();
      case 'حسب الطلب (إعادة الطلب)':
        return _reportLowStock();
      case 'الأكثر مبيعاً':
        return _reportTopSellers();
      case 'الأرباح والخسائر':
        return _reportProfitAndLoss();
      default:
        return _reportByItem();
    }
  }

  Widget _reportByItem() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: AppTheme.cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('تقرير حركة ورصيد صنف محدد', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: AppTheme.textDark)),
          const SizedBox(height: 10),
          if (_allItems.isNotEmpty)
            DropdownButtonFormField<String>(
              value: _allItems.any((it) => '${it['barcode']}' == _selectedBarcode) ? _selectedBarcode : '${_allItems.first['barcode']}',
              decoration: const InputDecoration(labelText: 'اختر الصنف لعرض حركته'),
              items: _allItems.map((it) {
                return DropdownMenuItem<String>(
                  value: '${it['barcode']}',
                  child: Text('${it['name']} (${it['barcode']}) • رصيد: ${it['qty']}'),
                );
              }).toList(),
              onChanged: (v) {
                if (v != null) _loadItemMovement(v);
              },
            ),
          const SizedBox(height: 14),
          if (_itemMovements.isEmpty)
            const Text('لا توجد حركات بيع أو شراء مسجلة لهذا الصنف حتى الآن.', style: TextStyle(color: AppTheme.textMuted))
          else
            ..._itemMovements.map((m) {
              final isSale = m['kind'] == 'sale';
              final total = (m['line_total'] as num?)?.toDouble() ?? 0.0;
              return _reportRowCard(
                title: '${m['party_name']}',
                subtitle: '${m['invoice_no']}  •  ${m['date']}  •  الكمية: ${m['qty']}',
                trailing: '\$${total.toStringAsFixed(2)}',
                badge: isSale ? 'مبيعات' : 'مشتريات',
                color: isSale ? AppTheme.primaryTeal : AppTheme.accentGold,
                icon: isSale ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded,
              );
            }),
        ],
      ),
    );
  }

  Widget _reportByGroup() {
    final Map groupMap = {};
    for (final it in _allItems) {
      final name = '${it['name']}';
      final group = _extractGroup(name);
      if (_searchQuery.isNotEmpty && !group.toLowerCase().contains(_searchQuery.toLowerCase()) && !name.toLowerCase().contains(_searchQuery.toLowerCase())) {
        continue;
      }
      final qty = (it['qty'] as num?)?.toInt() ?? 0;
      final price = (it['price'] as num?)?.toDouble() ?? 0.0;
      if (!groupMap.containsKey(group)) {
        groupMap[group] = {'count': 0, 'qty': 0, 'value': 0.0};
      }
      groupMap[group]['count'] = (groupMap[group]['count'] as int) + 1;
      groupMap[group]['qty'] = (groupMap[group]['qty'] as int) + qty;
      groupMap[group]['value'] = (groupMap[group]['value'] as double) + (qty * price);
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: AppTheme.cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('تقرير المخزون حسب المجموعة / التصنيف', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
          const SizedBox(height: 12),
          ...groupMap.entries.map((e) {
            final d = e.value as Map;
            final val = (d['value'] as num).toDouble();
            return _reportRowCard(
              title: 'مجموعة: ${e.key}',
              subtitle: 'عدد الأصناف: ${d['count']}  •  إجمالي الوحدات: ${d['qty']}',
              trailing: '\$${val.toStringAsFixed(2)}',
              badge: 'تقييم المخزون',
              color: AppTheme.primaryTeal,
              icon: Icons.category_rounded,
            );
          }),
        ],
      ),
    );
  }

  Widget _reportByParty({required bool isSale, required String title}) {
    final source = isSale ? _salesInvoices : _purchaseInvoices;
    final Set partiesSet = {'الكل'};
    for (final inv in source) {
      partiesSet.add('${inv['party_name']}');
    }
    final parties = partiesSet.toList();

    final filtered = source.where((inv) {
      final p = '${inv['party_name']}';
      if (_selectedParty != 'الكل' && p != _selectedParty) return false;
      if (_searchQuery.isNotEmpty && !p.toLowerCase().contains(_searchQuery.toLowerCase()) && !'${inv['invoice_no']}'.toLowerCase().contains(_searchQuery.toLowerCase())) {
        return false;
      }
      return true;
    }).toList();

    double sum = 0;
    for (final inv in filtered) {
      sum += (inv['total'] as num?)?.toDouble() ?? 0.0;
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: AppTheme.cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
              Text('الإجمالي: \$${sum.toStringAsFixed(2)}', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: AppTheme.primaryTeal)),
            ],
          ),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            value: parties.contains(_selectedParty) ? _selectedParty : 'الكل',
            decoration: InputDecoration(labelText: isSale ? 'اختر العميل' : 'اختر المورد'),
            items: parties.map((p) => DropdownMenuItem<String>(value: '$p', child: Text('$p'))).toList(),
            onChanged: (v) => setState(() => _selectedParty = v ?? 'الكل'),
          ),
          const SizedBox(height: 12),
          ...filtered.map((inv) {
            final total = (inv['total'] as num?)?.toDouble() ?? 0.0;
            return _reportRowCard(
              title: '${inv['party_name']}',
              subtitle: '${inv['invoice_no']}  •  ${inv['date']}  •  ${inv['payment_method'] ?? 'نقدي'}',
              trailing: '\$${total.toStringAsFixed(2)}',
              badge: '${inv['status']}',
              color: isSale ? AppTheme.primaryTeal : AppTheme.accentGold,
              icon: isSale ? Icons.person_rounded : Icons.local_shipping_rounded,
            );
          }),
        ],
      ),
    );
  }

  Widget _reportInvoices({required bool isSale, required String title}) {
    final source = isSale ? _salesInvoices : _purchaseInvoices;
    final filtered = source.where((inv) {
      final st = '${inv['status']}';
      if (_selectedStatus != 'الكل' && st != _selectedStatus) return false;
      if (_searchQuery.isNotEmpty && !'${inv['party_name']}'.toLowerCase().contains(_searchQuery.toLowerCase()) && !'${inv['invoice_no']}'.toLowerCase().contains(_searchQuery.toLowerCase())) {
        return false;
      }
      return true;
    }).toList();

    double sum = 0;
    for (final inv in filtered) {
      sum += (inv['total'] as num?)?.toDouble() ?? 0.0;
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: AppTheme.cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
              Text('\$${sum.toStringAsFixed(2)}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: AppTheme.primaryTeal)),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: ['الكل', 'مدفوعة', 'آجل', 'مكتمل'].map((st) {
              final active = _selectedStatus == st;
              return Padding(
                padding: const EdgeInsets.only(left: 6),
                child: InkWell(
                  onTap: () => setState(() => _selectedStatus = st),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: active ? AppTheme.primaryTeal : AppTheme.canvasBg,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(st, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: active ? Colors.white : AppTheme.textMuted)),
                  ),
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 12),
          ...filtered.map((inv) {
            final total = (inv['total'] as num?)?.toDouble() ?? 0.0;
            return _reportRowCard(
              title: '${inv['invoice_no']} - ${inv['party_name']}',
              subtitle: '${inv['date']}  •  ${inv['payment_method'] ?? 'نقدي'}',
              trailing: '\$${total.toStringAsFixed(2)}',
              badge: '${inv['status']}',
              color: inv['status'] == 'آجل' ? AppTheme.accentGold : AppTheme.successGreen,
              icon: isSale ? Icons.point_of_sale_rounded : Icons.shopping_bag_rounded,
            );
          }),
        ],
      ),
    );
  }

  Widget _reportSupplyAndIssue() {
    double receipts = 0;
    double payments = 0;
    for (final v in _vouchers) {
      final a = (v['amount'] as num?)?.toDouble() ?? 0.0;
      if (v['type'] == 'سند قبض') {
        receipts += a;
      } else {
        payments += a;
      }
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: AppTheme.cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('تقرير التوريد والصرف (المقبوضات والمدفوعات)', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(child: _miniSummary('إجمالي التوريد (قبض)', '+\$${receipts.toStringAsFixed(2)}', AppTheme.successGreen)),
              const SizedBox(width: 10),
              Expanded(child: _miniSummary('إجمالي الصرف', '-\$${payments.toStringAsFixed(2)}', AppTheme.dangerRed)),
            ],
          ),
          const SizedBox(height: 12),
          ..._vouchers.map((v) {
            final isIn = v['type'] == 'سند قبض';
            final amt = (v['amount'] as num?)?.toDouble() ?? 0.0;
            return _reportRowCard(
              title: '${v['party_name']}',
              subtitle: '${v['voucher_no']}  •  ${v['date']}',
              trailing: '${isIn ? '+' : '-'}\$${amt.toStringAsFixed(2)}',
              badge: isIn ? 'توريد' : 'صرف',
              color: isIn ? AppTheme.successGreen : AppTheme.dangerRed,
              icon: isIn ? Icons.arrow_downward_rounded : Icons.arrow_upward_rounded,
            );
          }),
        ],
      ),
    );
  }

  Widget _reportByExpiry() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: AppTheme.cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('تقرير الأصناف حسب تاريخ الانتهاء (الصلاحية)', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          const Text('يعرض هذا التقرير حالة الصلاحية للأصناف المسجلة؛ الأصناف الإلكترونية غير محددة بانتهاء، ويمكنك ربط حقل expiry_date للأغذية والأدوية.', style: TextStyle(fontSize: 12, color: AppTheme.textMuted)),
          const SizedBox(height: 12),
          ..._allItems.map((it) {
            final hasExpiry = it['expiry_date'] != null && '${it['expiry_date']}'.isNotEmpty;
            final expiry = hasExpiry ? '${it['expiry_date']}' : 'غير محدد (صنف دائم)';
            return _reportRowCard(
              title: '${it['name']}',
              subtitle: 'باركود: ${it['barcode']}  •  تاريخ الانتهاء: $expiry',
              trailing: 'الكمية: ${it['qty']}',
              badge: hasExpiry ? 'مراقب' : 'دائم',
              color: hasExpiry ? AppTheme.accentGold : AppTheme.successGreen,
              icon: Icons.event_available_rounded,
            );
          }),
        ],
      ),
    );
  }

  Widget _reportLowStock() {
    final low = _allItems.where((it) => ((it['qty'] as num?)?.toInt() ?? 0) <= 15).toList();
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: AppTheme.cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('تقرير الأصناف حسب الطلب وحد إعادة الطلب (${low.length})', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: AppTheme.dangerRed)),
          const SizedBox(height: 12),
          if (low.isEmpty)
            const Text('جميع الأصناف فوق حد الطلب الآمن.', style: TextStyle(color: AppTheme.successGreen))
          else
            ...low.map((it) {
              return _reportRowCard(
                title: '${it['name']}',
                subtitle: 'باركود: ${it['barcode']}  •  حد الطلب: 15',
                trailing: 'متبقي: ${it['qty']}',
                badge: 'اطلب الآن',
                color: AppTheme.dangerRed,
                icon: Icons.warning_amber_rounded,
              );
            }),
        ],
      ),
    );
  }

  Widget _reportTopSellers() {
    final sorted = List.from(_allItems);
    sorted.sort((a, b) => ((b['price'] as num?)?.toDouble() ?? 0).compareTo((a['price'] as num?)?.toDouble() ?? 0));
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: AppTheme.cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('الأصناف الأعلى قيمة وأهمية في المخزون', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
          const SizedBox(height: 12),
          ...sorted.map((it) {
            final p = (it['price'] as num?)?.toDouble() ?? 0.0;
            final q = (it['qty'] as num?)?.toInt() ?? 0;
            return _reportRowCard(
              title: '${it['name']}',
              subtitle: 'باركود: ${it['barcode']}  •  الكمية: $q',
              trailing: '\$${(p * q).toStringAsFixed(2)}',
              badge: 'قيمة كلية',
              color: AppTheme.primaryTeal,
              icon: Icons.trending_up_rounded,
            );
          }),
        ],
      ),
    );
  }

  Widget _reportProfitAndLoss() {
    double totalSales = 0;
    double totalPurchases = 0;
    for (final s in _salesInvoices) {
      totalSales += (s['total'] as num?)?.toDouble() ?? 0.0;
    }
    for (final p in _purchaseInvoices) {
      totalPurchases += (p['total'] as num?)?.toDouble() ?? 0.0;
    }
    final net = totalSales - totalPurchases;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: AppTheme.cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('ملخص الأرباح والخسائر التقديرية', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          const SizedBox(height: 14),
          _summaryRow('إجمالي إيرادات المبيعات', '\$${totalSales.toStringAsFixed(2)}', AppTheme.successGreen),
          _summaryRow('إجمالي تكلفة المشتريات', '\$${totalPurchases.toStringAsFixed(2)}', AppTheme.dangerRed),
          const Divider(height: 24),
          _summaryRow(
            net >= 0 ? 'صافي الربح التقديري' : 'صافي العجز التقديري',
            '\$${net.toStringAsFixed(2)}',
            net >= 0 ? AppTheme.primaryTeal : AppTheme.dangerRed,
            bold: true,
          ),
        ],
      ),
    );
  }

  Widget _reportRowCard({
    required String title,
    required String subtitle,
    required String trailing,
    required String badge,
    required Color color,
    required IconData icon,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: AppTheme.canvasBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.borderLight),
      ),
      child: Row(
        children: [
          CircleAvatar(
            backgroundColor: color.withOpacity(0.14),
            child: Icon(icon, color: color, size: 19),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                Text(subtitle, style: const TextStyle(fontSize: 11, color: AppTheme.textMuted)),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(trailing, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14, color: color)),
              Container(
                margin: const EdgeInsets.only(top: 3),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(color: color.withOpacity(0.14), borderRadius: BorderRadius.circular(8)),
                child: Text(badge, style: TextStyle(color: color, fontSize: 10, fontWeight: FontWeight.bold)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _miniSummary(String label, String value, Color color) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: color.withOpacity(0.1),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withOpacity(0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: TextStyle(fontSize: 11, color: color, fontWeight: FontWeight.bold)),
          const SizedBox(height: 4),
          Text(value, style: TextStyle(fontSize: 18, color: color, fontWeight: FontWeight.w800)),
        ],
      ),
    );
  }

  Widget _buildTrialBalance() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: AppTheme.cardDecoration(),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: DataTable(
          columns: const [
            DataColumn(label: Text('رقم الحساب')),
            DataColumn(label: Text('اسم الحساب')),
            DataColumn(label: Text('النوع')),
            DataColumn(label: Text('حركة مدين')),
            DataColumn(label: Text('حركة دائن')),
            DataColumn(label: Text('الرصيد الحالي')),
          ],
          rows: _trialBalance.map((r) {
            final debit = (r['total_debit'] as num?)?.toDouble() ?? 0.0;
            final credit = (r['total_credit'] as num?)?.toDouble() ?? 0.0;
            final bal = (r['balance'] as num?)?.toDouble() ?? 0.0;
            return DataRow(cells: [
              DataCell(Text('${r['code']}')),
              DataCell(Text('${r['name']}', style: const TextStyle(fontWeight: FontWeight.bold))),
              DataCell(Text('${r['type']}')),
              DataCell(Text('\$${debit.toStringAsFixed(2)}', style: const TextStyle(color: AppTheme.successGreen))),
              DataCell(Text('\$${credit.toStringAsFixed(2)}', style: const TextStyle(color: AppTheme.dangerRed))),
              DataCell(Text('\$${bal.toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.bold, color: AppTheme.primaryTeal))),
            ]);
          }).toList(),
        ),
      ),
    );
  }

  Widget _buildJournalEntries() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: AppTheme.cardDecoration(),
      child: _journalEntries.isEmpty
          ? const Padding(
              padding: EdgeInsets.all(20),
              child: Text('لا توجد قيود يومية مسجلة بعد. قم بإنشاء فاتورة مبيعات ليتم ترحيل القيد تلقائياً.', style: TextStyle(color: AppTheme.textMuted)),
            )
          : SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                columns: const [
                  DataColumn(label: Text('رقم القيد')),
                  DataColumn(label: Text('المرجع')),
                  DataColumn(label: Text('الحساب')),
                  DataColumn(label: Text('مدين')),
                  DataColumn(label: Text('دائن')),
                  DataColumn(label: Text('البيان')),
                ],
                rows: _journalEntries.map((j) {
                  final debit = (j['debit'] as num?)?.toDouble() ?? 0.0;
                  final credit = (j['credit'] as num?)?.toDouble() ?? 0.0;
                  return DataRow(cells: [
                    DataCell(Text('${j['entry_no']}', style: const TextStyle(fontWeight: FontWeight.bold))),
                    DataCell(Text('${j['ref_no']}')),
                    DataCell(Text('${j['account_code']}')),
                    DataCell(Text(debit > 0 ? '\$${debit.toStringAsFixed(2)}' : '-', style: const TextStyle(color: AppTheme.successGreen))),
                    DataCell(Text(credit > 0 ? '\$${credit.toStringAsFixed(2)}' : '-', style: const TextStyle(color: AppTheme.dangerRed))),
                    DataCell(Text('${j['note']}')),
                  ]);
                }).toList(),
              ),
            ),
    );
  }

  Widget _buildCurrencies() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: AppTheme.cardDecoration(),
      child: Column(
        children: _currencies.map((c) {
          final code = '${c['code']}';
          final name = '${c['name']}';
          final rate = (c['rate'] as num?)?.toDouble() ?? 1.0;
          final isBase = (c['is_base'] as num?)?.toInt() == 1;
          return ListTile(
            leading: CircleAvatar(
              backgroundColor: isBase ? AppTheme.accentGold : AppTheme.primaryTeal,
              child: Text(code, style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold)),
            ),
            title: Text(name, style: const TextStyle(fontWeight: FontWeight.bold)),
            subtitle: Text(isBase ? 'العملة الأساسية للنظام' : '1 USD = $rate $code'),
            trailing: isBase
                ? const Text('ثابتة', style: TextStyle(color: AppTheme.textMuted, fontSize: 12))
                : IconButton(
                    icon: const Icon(Icons.edit, color: AppTheme.primaryTeal),
                    onPressed: () => _editCurrencyRate(code, name, rate),
                  ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildDailyClosing() {
    final totalSales = (_dailyReport['total_sales'] as num?)?.toDouble() ?? 0.0;
    final cashSales = (_dailyReport['cash_sales'] as num?)?.toDouble() ?? 0.0;
    final creditSales = (_dailyReport['credit_sales'] as num?)?.toDouble() ?? 0.0;
    final bankSales = (_dailyReport['bank_sales'] as num?)?.toDouble() ?? 0.0;
    final receipts = (_dailyReport['receipts'] as num?)?.toDouble() ?? 0.0;
    final payments = (_dailyReport['payments'] as num?)?.toDouble() ?? 0.0;
    final netCash = (_dailyReport['net_cash'] as num?)?.toDouble() ?? 0.0;
    final count = (_dailyReport['invoice_count'] as num?)?.toInt() ?? 0;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: AppTheme.cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('تقرير إقفال اليومية (Z-Report) - تاريخ ${_dailyReport['date'] ?? ''}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: AppTheme.primaryTeal)),
          const Divider(height: 24),
          _summaryRow('عدد فواتير المبيعات اليوم', '$count فاتورة', AppTheme.textDark),
          _summaryRow('إجمالي المبيعات اليوم', '\$${totalSales.toStringAsFixed(2)}', AppTheme.primaryTeal),
          _summaryRow('• مبيعات نقدية', '\$${cashSales.toStringAsFixed(2)}', AppTheme.successGreen),
          _summaryRow('• مبيعات آجلة', '\$${creditSales.toStringAsFixed(2)}', AppTheme.accentGold),
          _summaryRow('• تحويلات بنكية', '\$${bankSales.toStringAsFixed(2)}', AppTheme.textDark),
          const Divider(height: 20),
          _summaryRow('إجمالي سندات القبض', '+\$${receipts.toStringAsFixed(2)}', AppTheme.successGreen),
          _summaryRow('إجمالي سندات الصرف', '-\$${payments.toStringAsFixed(2)}', AppTheme.dangerRed),
          const Divider(height: 20),
          _summaryRow('صافي النقد المتوقع بالصندوق', '\$${netCash.toStringAsFixed(2)}', AppTheme.primaryTeal, bold: true),
        ],
      ),
    );
  }

  Widget _summaryRow(String label, String value, Color color, {bool bold = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: TextStyle(fontSize: bold ? 15 : 13, fontWeight: bold ? FontWeight.bold : FontWeight.normal)),
          Text(value, style: TextStyle(fontSize: bold ? 16 : 14, fontWeight: FontWeight.bold, color: color)),
        ],
      ),
    );
  }
}
