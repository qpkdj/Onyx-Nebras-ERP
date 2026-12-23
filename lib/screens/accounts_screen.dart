import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import '../database/db_helper.dart';

class AccountsScreen extends StatefulWidget {
  const AccountsScreen({super.key});

  @override
  State<AccountsScreen> createState() => _AccountsScreenState();
}

class _AccountsScreenState extends State<AccountsScreen> {
  List _accounts = [];

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    final data = await DbHelper.instance.getAccounts();
    if (mounted) setState(() => _accounts = data);
  }

  void _showStatementDialog(String code, String name, double balance) async {
    final rows = await DbHelper.instance.getAccountStatement(code);
    if (!mounted) return;

    double totalDebit = 0;
    double totalCredit = 0;
    for (final r in rows) {
      totalDebit += (r['debit'] as num?)?.toDouble() ?? 0.0;
      totalCredit += (r['credit'] as num?)?.toDouble() ?? 0.0;
    }

    showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text('كشف حساب: $name ($code)', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: AppTheme.primaryTeal)),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (rows.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 20),
                      child: Text('لا توجد حركات مسجلة في دفتر اليومية لهذا الحساب بعد.', style: TextStyle(color: AppTheme.textMuted, fontSize: 13)),
                    )
                  else
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: DataTable(
                        columns: const [
                          DataColumn(label: Text('التاريخ')),
                          DataColumn(label: Text('المرجع')),
                          DataColumn(label: Text('مدين')),
                          DataColumn(label: Text('دائن')),
                          DataColumn(label: Text('البيان')),
                        ],
                        rows: rows.map((r) {
                          final d = (r['debit'] as num?)?.toDouble() ?? 0.0;
                          final c = (r['credit'] as num?)?.toDouble() ?? 0.0;
                          return DataRow(cells: [
                            DataCell(Text('${r['date']}', style: const TextStyle(fontSize: 11))),
                            DataCell(Text('${r['ref_no']}', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold))),
                            DataCell(Text(d > 0 ? '\$${d.toStringAsFixed(2)}' : '-', style: const TextStyle(fontSize: 11, color: AppTheme.successGreen))),
                            DataCell(Text(c > 0 ? '\$${c.toStringAsFixed(2)}' : '-', style: const TextStyle(fontSize: 11, color: AppTheme.dangerRed))),
                            DataCell(Text('${r['note']}', style: const TextStyle(fontSize: 11))),
                          ]);
                        }).toList(),
                      ),
                    ),
                  const Divider(height: 20),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('إجمالي المدين: \$${totalDebit.toStringAsFixed(2)}', style: const TextStyle(fontSize: 12, color: AppTheme.successGreen, fontWeight: FontWeight.bold)),
                      Text('إجمالي الدائن: \$${totalCredit.toStringAsFixed(2)}', style: const TextStyle(fontSize: 12, color: AppTheme.dangerRed, fontWeight: FontWeight.bold)),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text('الرصيد الحالي: \$${balance.toStringAsFixed(2)}', style: const TextStyle(fontSize: 14, color: AppTheme.primaryTeal, fontWeight: FontWeight.bold)),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق')),
          ],
        ),
      ),
    );
  }

  void _showAddDialog() {
    final codeCtrl = TextEditingController();
    final nameCtrl = TextEditingController();
    final balanceCtrl = TextEditingController(text: '0');
    String selectedType = 'أصول';

    showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('إضافة حساب جديد'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: codeCtrl, decoration: const InputDecoration(labelText: 'رقم الحساب')),
              TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'اسم الحساب')),
              DropdownButtonFormField<String>(
                value: selectedType,
                decoration: const InputDecoration(labelText: 'نوع الحساب'),
                items: const [
                  DropdownMenuItem(value: 'أصول', child: Text('أصول')),
                  DropdownMenuItem(value: 'خصوم', child: Text('خصوم')),
                  DropdownMenuItem(value: 'إيرادات', child: Text('إيرادات')),
                  DropdownMenuItem(value: 'مصروفات', child: Text('مصروفات')),
                ],
                onChanged: (v) => selectedType = v ?? 'أصول',
              ),
              TextField(controller: balanceCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'الرصيد الافتتاحي')),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.white),
              onPressed: () async {
                if (codeCtrl.text.trim().isEmpty || nameCtrl.text.trim().isEmpty) return;
                await DbHelper.instance.insertAccount({
                  'code': codeCtrl.text.trim(),
                  'name': nameCtrl.text.trim(),
                  'type': selectedType,
                  'balance': double.tryParse(balanceCtrl.text.trim()) ?? 0.0,
                });
                if (ctx.mounted) Navigator.pop(ctx);
                _loadData();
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
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('الحسابات العامة › دليل الحسابات', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: AppTheme.textDark)),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.white),
              onPressed: _showAddDialog,
              icon: const Icon(Icons.add, size: 16),
              label: const Text('حساب جديد', style: TextStyle(fontSize: 12)),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Container(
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
                DataColumn(label: Text('الرصيد الحالي')),
                DataColumn(label: Text('كشف حساب')),
              ],
              rows: _accounts.map((a) {
                final code = '${a['code']}';
                final name = '${a['name']}';
                final bal = (a['balance'] as num?)?.toDouble() ?? 0.0;
                return DataRow(cells: [
                  DataCell(Text(code)),
                  DataCell(Text(name, style: const TextStyle(fontWeight: FontWeight.bold))),
                  DataCell(Text('${a['type']}')),
                  DataCell(Text('\$${bal.toStringAsFixed(2)}', style: const TextStyle(color: AppTheme.primaryTeal, fontWeight: FontWeight.bold))),
                  DataCell(
                    IconButton(
                      icon: const Icon(Icons.receipt_long, color: AppTheme.primaryTeal),
                      tooltip: 'عرض كشف الحساب التفصيلي',
                      onPressed: () => _showStatementDialog(code, name, bal),
                    ),
                  ),
                ]);
              }).toList(),
            ),
          ),
        ),
      ],
    );
  }
}
