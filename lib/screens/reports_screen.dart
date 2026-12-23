import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import '../database/db_helper.dart';

class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key});

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  int _tab = 0; // 0: ميزان المراجعة, 1: القيود اليومية, 2: أسعار الصرف
  List _trialBalance = [];
  List _journalEntries = [];
  List _currencies = [];

  @override
  void initState() {
    super.initState();
    _loadAll();
  }

  Future<void> _loadAll() async {
    final tb = await DbHelper.instance.getTrialBalance();
    final je = await DbHelper.instance.getJournalEntries();
    final cur = await DbHelper.instance.getCurrencies();
    if (!mounted) return;
    setState(() {
      _trialBalance = tb;
      _journalEntries = je;
      _currencies = cur;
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
          children: [
            _tabBtn('ميزان المراجعة', 0, Icons.fact_check_outlined),
            _tabBtn('دفتر اليومية العامة', 1, Icons.menu_book_outlined),
            _tabBtn('أسعار الصرف اليومية', 2, Icons.currency_exchange),
          ],
        ),
        const SizedBox(height: 16),
        if (_tab == 0) _buildTrialBalance(),
        if (_tab == 1) _buildJournalEntries(),
        if (_tab == 2) _buildCurrencies(),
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
}
