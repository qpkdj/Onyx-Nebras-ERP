import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import '../database/db_helper.dart';

class AccountsScreen extends StatefulWidget {
  const AccountsScreen({super.key});

  @override
  State<AccountsScreen> createState() => _AccountsScreenState();
}

class _AccountsScreenState extends State<AccountsScreen> {
  List> _accounts = [];

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    final data = await DbHelper.instance.getAccounts();
    if (mounted) setState(() => _accounts = data);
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
              ],
              rows: _accounts.map((a) {
                final bal = (a['balance'] as num?)?.toDouble() ?? 0.0;
                return DataRow(cells: [
                  DataCell(Text('${a['code']}')),
                  DataCell(Text('${a['name']}', style: const TextStyle(fontWeight: FontWeight.bold))),
                  DataCell(Text('${a['type']}')),
                  DataCell(Text('\$${bal.toStringAsFixed(2)}', style: const TextStyle(color: AppTheme.primaryTeal, fontWeight: FontWeight.bold))),
                ]);
              }).toList(),
            ),
          ),
        ),
      ],
    );
  }
}
