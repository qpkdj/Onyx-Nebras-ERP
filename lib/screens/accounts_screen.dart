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
  String _filterType = 'الكل';
  String _searchQuery = '';
  final _searchCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    final data = await DbHelper.instance.getAccounts();
    if (mounted) setState(() => _accounts = data);
  }

  Color _typeColor(String type) {
    switch (type) {
      case 'أصول':
        return AppTheme.primaryTeal;
      case 'خصوم':
        return AppTheme.accentGold;
      case 'إيرادات':
        return AppTheme.successGreen;
      case 'مصروفات':
        return AppTheme.dangerRed;
      default:
        return AppTheme.textMuted;
    }
  }

  void _showStatementDialog(String code, String name, String type, double balance) async {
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
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          title: Row(
            children: [
              CircleAvatar(
                backgroundColor: _typeColor(type).withOpacity(0.14),
                child: Icon(Icons.receipt_long_rounded, color: _typeColor(type), size: 20),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('كشف حساب: $name', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: AppTheme.textDark)),
                    Text('رقم الحساب: $code  •  التصنيف: $type', style: const TextStyle(fontSize: 11, color: AppTheme.textMuted)),
                  ],
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: 560,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(child: _miniKpi('إجمالي المدين', '\$${totalDebit.toStringAsFixed(2)}', AppTheme.successGreen)),
                      const SizedBox(width: 8),
                      Expanded(child: _miniKpi('إجمالي الدائن', '\$${totalCredit.toStringAsFixed(2)}', AppTheme.dangerRed)),
                      const SizedBox(width: 8),
                      Expanded(child: _miniKpi('الرصيد الحالي', '\$${balance.toStringAsFixed(2)}', AppTheme.primaryTeal)),
                    ],
                  ),
                  const SizedBox(height: 14),
                  if (rows.isEmpty)
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(24),
                      decoration: BoxDecoration(color: AppTheme.canvasBg, borderRadius: BorderRadius.circular(12)),
                      child: const Center(
                        child: Text('لا توجد حركات مسجلة في دفتر اليومية لهذا الحساب بعد.', style: TextStyle(color: AppTheme.textMuted, fontSize: 12.5)),
                      ),
                    )
                  else
                    ...rows.map((r) {
                      final d = (r['debit'] as num?)?.toDouble() ?? 0.0;
                      final c = (r['credit'] as num?)?.toDouble() ?? 0.0;
                      final isDebit = d > 0;
                      return Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: AppTheme.canvasBg,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: AppTheme.borderLight),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('${r['note']}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5)),
                                  Text('المرجع: ${r['ref_no']}  •  التاريخ: ${r['date']}', style: const TextStyle(fontSize: 10.5, color: AppTheme.textMuted)),
                                ],
                              ),
                            ),
                            Text(
                              isDebit ? '+\$${d.toStringAsFixed(2)} (مدين)' : '-\$${c.toStringAsFixed(2)} (دائن)',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: isDebit ? AppTheme.successGreen : AppTheme.dangerRed,
                              ),
                            ),
                          ],
                        ),
                      );
                    }),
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

  void _showAddAccountDialog() {
    final codeCtrl = TextEditingController();
    final nameCtrl = TextEditingController();
    final balanceCtrl = TextEditingController(text: '0');
    String selectedType = 'أصول';

    showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          title: const Row(
            children: [
              Icon(Icons.account_balance_wallet_rounded, color: AppTheme.primaryTeal),
              SizedBox(width: 8),
              Text('إضافة حساب جديد لدليل الحسابات', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: codeCtrl, decoration: const InputDecoration(labelText: 'رقم الحساب (مثال: 1205)')),
              const SizedBox(height: 10),
              TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'اسم الحساب')),
              const SizedBox(height: 10),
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
              const SizedBox(height: 10),
              TextField(controller: balanceCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'الرصيد الافتتاحي (\$)')),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            ElevatedButton.icon(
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
              icon: const Icon(Icons.save_rounded, size: 16),
              label: const Text('حفظ الحساب'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isWide = MediaQuery.of(context).size.width >= 950;

    double assets = 0;
    double liabilities = 0;
    double revenues = 0;
    double expenses = 0;

    for (final a in _accounts) {
      final b = (a['balance'] as num?)?.toDouble() ?? 0.0;
      switch (a['type']) {
        case 'أصول':
          assets += b;
          break;
        case 'خصوم':
          liabilities += b;
          break;
        case 'إيرادات':
          revenues += b;
          break;
        case 'مصروفات':
          expenses += b;
          break;
      }
    }

    final filtered = _accounts.where((a) {
      if (_filterType != 'الكل' && a['type'] != _filterType) return false;
      if (_searchQuery.isEmpty) return true;
      final q = _searchQuery.toLowerCase();
      return '${a['name']}'.toLowerCase().contains(q) || '${a['code']}'.toLowerCase().contains(q);
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('الحسابات العامة ودليل الحسابات', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: AppTheme.textDark)),
                Text('استعراض الأرصدة، إضافة الحسابات، وكشوف الحسابات التفصيلية', style: TextStyle(fontSize: 12, color: AppTheme.textMuted)),
              ],
            ),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12)),
              onPressed: _showAddAccountDialog,
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('حساب جديد', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        ),
        const SizedBox(height: 16),
        GridView.count(
          crossAxisCount: isWide ? 4 : 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: isWide ? 2.2 : 1.7,
          children: [
            _statCard('إجمالي الأصول', '\$${assets.toStringAsFixed(0)}', Icons.account_balance_rounded, AppTheme.primaryTeal),
            _statCard('إجمالي الخصوم', '\$${liabilities.toStringAsFixed(0)}', Icons.credit_card_rounded, AppTheme.accentGold),
            _statCard('إجمالي الإيرادات', '\$${revenues.toStringAsFixed(0)}', Icons.trending_up_rounded, AppTheme.successGreen),
            _statCard('إجمالي المصروفات', '\$${expenses.toStringAsFixed(0)}', Icons.trending_down_rounded, AppTheme.dangerRed),
          ],
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: AppTheme.cardDecoration(),
          child: Column(
            children: [
              TextField(
                controller: _searchCtrl,
                decoration: const InputDecoration(
                  hintText: 'ابحث برقم الحساب أو اسمه...',
                  prefixIcon: Icon(Icons.search_rounded, color: AppTheme.primaryTeal),
                ),
                onChanged: (v) => setState(() => _searchQuery = v.trim()),
              ),
              const SizedBox(height: 12),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: ['الكل', 'أصول', 'خصوم', 'إيرادات', 'مصروفات'].map((t) {
                    final active = _filterType == t;
                    final color = t == 'الكل' ? AppTheme.primaryTeal : _typeColor(t);
                    return Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: InkWell(
                        onTap: () => setState(() => _filterType = t),
                        borderRadius: BorderRadius.circular(10),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                          decoration: BoxDecoration(
                            color: active ? color : AppTheme.canvasBg,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: active ? color : AppTheme.borderLight),
                          ),
                          child: Text(t, style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: active ? Colors.white : AppTheme.textMuted)),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: isWide ? 3 : 1,
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
            childAspectRatio: isWide ? 2.0 : 2.8,
          ),
          itemCount: filtered.length,
          itemBuilder: (context, index) {
            final a = filtered[index];
            final code = '${a['code']}';
            final name = '${a['name']}';
            final type = '${a['type']}';
            final bal = (a['balance'] as num?)?.toDouble() ?? 0.0;
            final color = _typeColor(type);

            return InkWell(
              onTap: () => _showStatementDialog(code, name, type, bal),
              borderRadius: BorderRadius.circular(16),
              child: Container(
                padding: const EdgeInsets.all(16),
                decoration: AppTheme.cardDecoration(),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(color: color.withOpacity(0.12), borderRadius: BorderRadius.circular(10)),
                          child: Icon(Icons.account_balance_wallet_rounded, color: color, size: 20),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: AppTheme.textDark)),
                              Text('حساب رقم: $code', style: const TextStyle(fontSize: 11, color: AppTheme.textMuted)),
                            ],
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(color: color.withOpacity(0.12), borderRadius: BorderRadius.circular(8)),
                          child: Text(type, style: TextStyle(color: color, fontSize: 10.5, fontWeight: FontWeight.bold)),
                        ),
                      ],
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('\$${bal.toStringAsFixed(2)}', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: color)),
                        const Row(
                          children: [
                            Text('كشف الحساب', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: AppTheme.primaryTeal)),
                            SizedBox(width: 4),
                            Icon(Icons.arrow_back_ios_new_rounded, size: 12, color: AppTheme.primaryTeal),
                          ],
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _statCard(String title, String value, IconData icon, Color color) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: AppTheme.cardDecoration(),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: color.withOpacity(0.12), borderRadius: BorderRadius.circular(12)),
            child: Icon(icon, color: color, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(title, style: const TextStyle(fontSize: 11, color: AppTheme.textMuted, fontWeight: FontWeight.bold), overflow: TextOverflow.ellipsis),
                Text(value, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: color)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _miniKpi(String label, String value, Color color) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: color.withOpacity(0.1),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withOpacity(0.25)),
      ),
      child: Column(
        children: [
          Text(label, style: TextStyle(fontSize: 10.5, color: color, fontWeight: FontWeight.bold)),
          const SizedBox(height: 3),
          Text(value, style: TextStyle(fontSize: 13.5, color: color, fontWeight: FontWeight.w800)),
        ],
      ),
    );
  }
}
