import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import '../database/db_helper.dart';

class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key});

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  int _tab = 0;
  List _trialBalance = [];
  List _journalEntries = [];
  List _currencies = [];
  List _lowStockItems = [];
  List _allItems = [];
  List _itemMovements = [];
  String? _selectedBarcode;
  Map _dailyReport = {};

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
    final low = await DbHelper.instance.getLowStockItems(threshold: 15);
    final items = await DbHelper.instance.getItems();
    final daily = await DbHelper.instance.getDailyClosingReport(todayStr);

    if (!mounted) return;
    setState(() {
      _trialBalance = tb;
      _journalEntries = je;
      _currencies = cur;
      _lowStockItems = low;
      _allItems = items;
      _dailyReport = daily;
    });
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

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('القوائم والتقارير المالية والعملات', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: AppTheme.textDark)),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _tabBtn('ميزان المراجعة', 0, Icons.fact_check_outlined),
            _tabBtn('دفتر اليومية', 1, Icons.menu_book_outlined),
            _tabBtn('أسعار الصرف', 2, Icons.currency_exchange),
            _tabBtn('إقفال اليومية (Z)', 3, Icons.point_of_sale),
            _tabBtn('حركة صنف والمخزون', 4, Icons.inventory_outlined),
          ],
        ),
        const SizedBox(height: 16),
        if (_tab == 0) _buildTrialBalance(),
        if (_tab == 1) _buildJournalEntries(),
        if (_tab == 2) _buildCurrencies(),
        if (_tab == 3) _buildDailyClosing(),
        if (_tab == 4) _buildItemMovementAndAlerts(),
      ],
    );
  }

  Widget _tabBtn(String label, int index, IconData icon) {
    final active = _tab == index;
    return ElevatedButton.icon(
      style: ElevatedButton.styleFrom(
        backgroundColor: active ? AppTheme.primaryTeal : Colors.white,
        foregroundColor: active ? Colors.white : AppTheme.textDark,
        side: BorderSide(color: active ? AppTheme.primaryTeal : Colors.grey.shade300),
      ),
      onPressed: () {
        setState(() => _tab = index);
        _loadAll();
      },
      icon: Icon(icon, size: 16),
      label: Text(label, style: const TextStyle(fontSize: 12)),
    );
  }

  Widget _buildTrialBalance() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: Colors.grey.shade200)),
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
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: Colors.grey.shade200)),
      child: _journalEntries.isEmpty
          ? const Padding(
              padding: EdgeInsets.all(20),
              child: Text('لا توجد قيود يومية مسجلة بعد. قم بإنشاء فاتورة مبيعات تفصيلية ليتم ترحيل القيد تلقائياً.', style: TextStyle(color: AppTheme.textMuted)),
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
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: Colors.grey.shade200)),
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
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: Colors.grey.shade200)),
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

  Widget _buildItemMovementAndAlerts() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: Colors.grey.shade200)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  Icon(Icons.warning_amber_rounded, color: AppTheme.dangerRed, size: 20),
                  SizedBox(width: 6),
                  Text('تنبيهات الأصناف قريبة النفاد (الكمية ≤ 15)', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: AppTheme.dangerRed)),
                ],
              ),
              const SizedBox(height: 10),
              if (_lowStockItems.isEmpty)
                const Text('جميع الأصناف متوفرة بكميات آمنة.', style: TextStyle(color: AppTheme.successGreen, fontSize: 12))
              else
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: _lowStockItems.map((it) {
                    return Chip(
                      backgroundColor: AppTheme.dangerRed.withOpacity(0.1),
                      label: Text('${it['name']} (متبقي: ${it['qty']})', style: const TextStyle(fontSize: 11, color: AppTheme.dangerRed, fontWeight: FontWeight.bold)),
                    );
                  }).toList(),
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: Colors.grey.shade200)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('تقرير حركة صنف محدد', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                value: _selectedBarcode,
                decoration: const InputDecoration(labelText: 'اختر الصنف لعرض حركته', border: OutlineInputBorder(), isDense: true),
                items: _allItems.map((it) {
                  return DropdownMenuItem<String>(
                    value: '${it['barcode']}',
                    child: Text('${it['name']} (${it['barcode']})'),
                  );
                }).toList(),
                onChanged: (v) {
                  if (v != null) _loadItemMovement(v);
                },
              ),
              const SizedBox(height: 12),
              if (_selectedBarcode != null && _itemMovements.isEmpty)
                const Text('لا توجد حركات بيع أو شراء مسجلة لهذا الصنف بعد.', style: TextStyle(color: AppTheme.textMuted, fontSize: 12))
              else if (_itemMovements.isNotEmpty)
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: DataTable(
                    columns: const [
                      DataColumn(label: Text('التاريخ')),
                      DataColumn(label: Text('الفاتورة')),
                      DataColumn(label: Text('النوع')),
                      DataColumn(label: Text('الجهة')),
                      DataColumn(label: Text('الكمية')),
                      DataColumn(label: Text('الإجمالي')),
                    ],
                    rows: _itemMovements.map((m) {
                      final isSale = m['kind'] == 'sale';
                      final total = (m['line_total'] as num?)?.toDouble() ?? 0.0;
                      return DataRow(cells: [
                        DataCell(Text('${m['date']}')),
                        DataCell(Text('${m['invoice_no']}', style: const TextStyle(fontWeight: FontWeight.bold))),
                        DataCell(Text(isSale ? 'بيع' : 'شراء', style: TextStyle(color: isSale ? AppTheme.primaryTeal : AppTheme.accentGold, fontWeight: FontWeight.bold))),
                        DataCell(Text('${m['party_name']}')),
                        DataCell(Text('${m['qty']}')),
                        DataCell(Text('\$${total.toStringAsFixed(2)}')),
                      ]);
                    }).toList(),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
