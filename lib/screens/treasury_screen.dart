import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import '../database/db_helper.dart';

class TreasuryScreen extends StatefulWidget {
  const TreasuryScreen({super.key});

  @override
  State<TreasuryScreen> createState() => _TreasuryScreenState();
}

class _TreasuryScreenState extends State<TreasuryScreen> {
  List _vouchers = [];
  String _voucherType = 'سند قبض';
  String _filterType = 'الكل';
  String _searchQuery = '';

  final _partyCtrl = TextEditingController();
  final _amountCtrl = TextEditingController();
  final _searchCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    final data = await DbHelper.instance.getVouchers();
    if (mounted) setState(() => _vouchers = data);
  }

  Future<void> _saveVoucher() async {
    final party = _partyCtrl.text.trim();
    final amount = double.tryParse(_amountCtrl.text.trim()) ?? 0.0;
    if (party.isEmpty || amount <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('أدخل اسم الجهة ومبلغاً صحيحاً أكبر من صفر')),
      );
      return;
    }

    final now = DateTime.now();
    final prefix = _voucherType == 'سند قبض' ? 'RV' : 'PV';
    final no = '$prefix-${now.millisecondsSinceEpoch.toString().substring(7)}';
    final dateStr = '${now.day}/${now.month}/${now.year}';

    await DbHelper.instance.insertVoucher({
      'voucher_no': no,
      'type': _voucherType,
      'party_name': party,
      'amount': amount,
      'currency': 'USD',
      'date': dateStr,
    });

    if (mounted) {
      _partyCtrl.clear();
      _amountCtrl.clear();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: _voucherType == 'سند قبض' ? AppTheme.successGreen : AppTheme.dangerRed,
          content: Text('تم حفظ $_voucherType رقم $no وتحديث رصيد الصندوق بنجاح'),
        ),
      );
    }
    await _loadData();
  }

  @override
  Widget build(BuildContext context) {
    final isWide = MediaQuery.of(context).size.width >= 950;

    double totalReceipts = 0;
    double totalPayments = 0;
    for (final v in _vouchers) {
      final amt = (v['amount'] as num?)?.toDouble() ?? 0.0;
      if (v['type'] == 'سند قبض') {
        totalReceipts += amt;
      } else {
        totalPayments += amt;
      }
    }
    final netCash = totalReceipts - totalPayments;

    final filtered = _vouchers.where((v) {
      if (_filterType != 'الكل' && v['type'] != _filterType) return false;
      if (_searchQuery.isEmpty) return true;
      final q = _searchQuery.toLowerCase();
      return '${v['party_name']}'.toLowerCase().contains(q) || '${v['voucher_no']}'.toLowerCase().contains(q);
    }).toList();

    final formPanel = Container(
      padding: const EdgeInsets.all(18),
      decoration: AppTheme.cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('إصدار سند جديد', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: AppTheme.textDark)),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _typeSelector('سند قبض', Icons.arrow_downward_rounded, AppTheme.successGreen),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _typeSelector('سند صرف', Icons.arrow_upward_rounded, AppTheme.dangerRed),
              ),
            ],
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _partyCtrl,
            decoration: InputDecoration(
              labelText: _voucherType == 'سند قبض' ? 'استلمنا من (العميل / الجهة)' : 'صرف إلى (المورد / المصروف)',
              prefixIcon: const Icon(Icons.person_outline_rounded),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _amountCtrl,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: 'المبلغ (\$)',
              prefixIcon: Icon(Icons.attach_money_rounded),
            ),
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: _voucherType == 'سند قبض' ? AppTheme.successGreen : AppTheme.dangerRed,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
              onPressed: _saveVoucher,
              icon: const Icon(Icons.check_circle_rounded, size: 18),
              label: Text('حفظ وترحيل $_voucherType', style: const TextStyle(fontWeight: FontWeight.bold)),
            ),
          ),
        ],
      ),
    );

    final historyPanel = Container(
      padding: const EdgeInsets.all(18),
      decoration: AppTheme.cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _searchCtrl,
            decoration: const InputDecoration(
              hintText: 'ابحث برقم السند أو اسم الجهة...',
              prefixIcon: Icon(Icons.search_rounded, color: AppTheme.primaryTeal),
            ),
            onChanged: (v) => setState(() => _searchQuery = v.trim()),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              _filterChip('الكل'),
              const SizedBox(width: 8),
              _filterChip('سند قبض'),
              const SizedBox(width: 8),
              _filterChip('سند صرف'),
            ],
          ),
          const SizedBox(height: 14),
          if (filtered.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 28),
              child: Center(
                child: Text('لا توجد سندات مطابقة للبحث', style: TextStyle(color: AppTheme.textMuted)),
              ),
            )
          else
            ...filtered.map((v) {
              final isReceipt = v['type'] == 'سند قبض';
              final color = isReceipt ? AppTheme.successGreen : AppTheme.dangerRed;
              final amount = (v['amount'] as num?)?.toDouble() ?? 0.0;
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
                      child: Icon(
                        isReceipt ? Icons.arrow_downward_rounded : Icons.arrow_upward_rounded,
                        color: color,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('${v['party_name']}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5)),
                          Text('${v['voucher_no']}  •  ${v['date']}  •  ${v['type']}', style: const TextStyle(fontSize: 11, color: AppTheme.textMuted)),
                        ],
                      ),
                    ),
                    Text(
                      '${isReceipt ? '+' : '-'}\$${amount.toStringAsFixed(2)}',
                      style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: color),
                    ),
                  ],
                ),
              );
            }),
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('الخزينة والبنوك', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: AppTheme.textDark)),
            Text('إدارة سندات القبض والصرف والتدفق النقدي اليومي', style: TextStyle(fontSize: 12, color: AppTheme.textMuted)),
          ],
        ),
        const SizedBox(height: 16),
        GridView.count(
          crossAxisCount: isWide ? 3 : 1,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: isWide ? 2.4 : 3.2,
          children: [
            _statCard('إجمالي المقبوضات', '+\$${totalReceipts.toStringAsFixed(2)}', Icons.arrow_downward_rounded, AppTheme.successGreen),
            _statCard('إجمالي المدفوعات', '-\$${totalPayments.toStringAsFixed(2)}', Icons.arrow_upward_rounded, AppTheme.dangerRed),
            _statCard('صافي حركة الخزينة', '\$${netCash.toStringAsFixed(2)}', Icons.account_balance_wallet_rounded, AppTheme.primaryTeal),
          ],
        ),
        const SizedBox(height: 18),
        if (isWide)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 2, child: formPanel),
              const SizedBox(width: 18),
              Expanded(flex: 3, child: historyPanel),
            ],
          )
        else ...[
          formPanel,
          const SizedBox(height: 16),
          historyPanel,
        ],
      ],
    );
  }

  Widget _typeSelector(String type, IconData icon, Color color) {
    final active = _voucherType == type;
    return InkWell(
      onTap: () => setState(() => _voucherType = type),
      borderRadius: BorderRadius.circular(12),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          color: active ? color : AppTheme.canvasBg,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: active ? color : AppTheme.borderLight),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 17, color: active ? Colors.white : color),
            const SizedBox(width: 6),
            Text(type, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: active ? Colors.white : AppTheme.textDark)),
          ],
        ),
      ),
    );
  }

  Widget _filterChip(String label) {
    final active = _filterType == label;
    return InkWell(
      onTap: () => setState(() => _filterType = label),
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: active ? AppTheme.primaryTeal : AppTheme.canvasBg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: active ? AppTheme.primaryTeal : AppTheme.borderLight),
        ),
        child: Text(label, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: active ? Colors.white : AppTheme.textMuted)),
      ),
    );
  }

  Widget _statCard(String title, String value, IconData icon, Color color) {
    return Container(
      padding: const EdgeInsets.all(16),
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
                Text(title, style: const TextStyle(fontSize: 11.5, color: AppTheme.textMuted, fontWeight: FontWeight.bold)),
                Text(value, style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: color)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
