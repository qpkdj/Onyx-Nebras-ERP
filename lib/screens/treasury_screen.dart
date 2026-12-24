import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import '../database/db_helper.dart';

class TreasuryScreen extends StatefulWidget {
  const TreasuryScreen({super.key});

  @override
  State<TreasuryScreen> createState() => _TreasuryScreenState();
}

class _TreasuryScreenState extends State<TreasuryScreen> {
  // 0: الكل, 1: سند قبض, 2: سند صرف
  int _filterType = 0;
  String _searchQuery = '';
  final _searchCtrl = TextEditingController();

  List> _vouchers = [];
  double _paidSalesTotal = 0.0;
  double _totalReceipts = 0.0; // سندات قبض
  double _totalPayments = 0.0; // سندات صرف
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _initAndLoad();
  }

  Future<void> _ensureTable() async {
    final db = await DbHelper.instance.database;
    await db.execute('''
      CREATE TABLE IF NOT EXISTS vouchers (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        voucher_no TEXT NOT NULL,
        type TEXT NOT NULL,
        party_name TEXT NOT NULL,
        amount REAL NOT NULL,
        method TEXT NOT NULL,
        note TEXT,
        date TEXT NOT NULL
      )
    ''');
  }

  Future<void> _initAndLoad() async {
    await _ensureTable();
    final db = await DbHelper.instance.database;

    final rows = await db.query('vouchers', orderBy: 'id DESC');
    final salesInvoices = await DbHelper.instance.getInvoices('sale');

    double salesCash = 0.0;
    for (final inv in salesInvoices) {
      if (inv['status'] == 'مدفوعة') {
        salesCash += (inv['total'] as num?)?.toDouble() ?? 0.0;
      }
    }

    double receipts = 0.0;
    double payments = 0.0;
    for (final v in rows) {
      final amt = (v['amount'] as num?)?.toDouble() ?? 0.0;
      if (v['type'] == 'receipt') {
        receipts += amt;
      } else {
        payments += amt;
      }
    }

    if (!mounted) return;
    setState(() {
      _vouchers = rows;
      _paidSalesTotal = salesCash;
      _totalReceipts = receipts;
      _totalPayments = payments;
      _loading = false;
    });
  }

  double get _currentBalance => _paidSalesTotal + _totalReceipts - _totalPayments;

  Future<void> _deleteVoucher(int id) async {
    final db = await DbHelper.instance.database;
    await db.delete('vouchers', where: 'id = ?', whereArgs: [id]);
    await _initAndLoad();
  }

  void _showAddVoucherDialog(String type) {
    final isReceipt = type == 'receipt';
    final isDark = AppTheme.isDark;
    final partyCtrl = TextEditingController();
    final amountCtrl = TextEditingController();
    final noteCtrl = TextEditingController();
    String method = 'نقدي (الصندوق)';

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            backgroundColor: isDark ? AppTheme.darkSurface : Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            title: Row(
              children: [
                Icon(
                  isReceipt ? Icons.arrow_downward_rounded : Icons.arrow_upward_rounded,
                  color: isReceipt ? AppTheme.successGreen : AppTheme.dangerRed,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    isReceipt ? 'سند قبض جديد' : 'سند صرف جديد',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: isDark ? AppTheme.darkTextPrimary : AppTheme.textDark,
                    ),
                  ),
                ),
              ],
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: partyCtrl,
                    decoration: InputDecoration(
                      labelText: isReceipt ? 'استلمنا من (العميل / الجهة)' : 'صرفنا إلى (المورد / المصروف)',
                      prefixIcon: const Icon(Icons.person_outline_rounded),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: amountCtrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'المبلغ (\$)',
                      prefixIcon: Icon(Icons.attach_money_rounded),
                    ),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    value: method,
                    isExpanded: true,
                    dropdownColor: isDark ? AppTheme.darkSurface : Colors.white,
                    decoration: const InputDecoration(
                      labelText: 'الحساب / طريقة الدفع',
                      prefixIcon: Icon(Icons.account_balance_outlined),
                    ),
                    items: const [
                      DropdownMenuItem(value: 'نقدي (الصندوق)', child: Text('نقدي (الصندوق)')),
                      DropdownMenuItem(value: 'تحويل بنكي', child: Text('تحويل بنكي')),
                      DropdownMenuItem(value: 'بطاقة / فيزا / ماستركارد', child: Text('بطاقة / فيزا / ماستركارد')),
                    ],
                    onChanged: (v) => setDialogState(() => method = v ?? 'نقدي (الصندوق)'),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: noteCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'البيان / ملاحظة (اختياري)',
                      prefixIcon: Icon(Icons.notes_rounded),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('إلغاء'),
              ),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: isReceipt ? AppTheme.successGreen : AppTheme.dangerRed,
                  foregroundColor: Colors.white,
                ),
                onPressed: () async {
                  final amt = double.tryParse(amountCtrl.text.trim()) ?? 0.0;
                  final party = partyCtrl.text.trim();
                  if (party.isEmpty || amt <= 0) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('أدخل الاسم ومبلغاً صحيحاً أكبر من صفر')),
                    );
                    return;
                  }

                  final now = DateTime.now();
                  final prefix = isReceipt ? 'RCV' : 'PAY';
                  final no = '$prefix-${now.millisecondsSinceEpoch.toString().substring(7)}';
                  final dateStr = '${now.day}/${now.month}/${now.year}';

                  final db = await DbHelper.instance.database;
                  await db.insert('vouchers', {
                    'voucher_no': no,
                    'type': type,
                    'party_name': party,
                    'amount': amt,
                    'method': method,
                    'note': noteCtrl.text.trim(),
                    'date': dateStr,
                  });

                  if (ctx.mounted) Navigator.pop(ctx);
                  await _initAndLoad();

                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        backgroundColor: isReceipt ? AppTheme.successGreen : AppTheme.primaryTeal,
                        content: Text('تم حفظ السند $no بنجاح'),
                      ),
                    );
                  }
                },
                icon: const Icon(Icons.save_rounded, size: 16),
                label: const Text('حفظ السند'),
              ),
            ],
          ),
        ),
      ),
    );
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
    final innerBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;
    final accentIcon = isDark ? AppTheme.lightGold : AppTheme.primaryTeal;

    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 60),
        child: Center(child: CircularProgressIndicator()),
      );
    }

    final filtered = _vouchers.where((v) {
      if (_filterType == 1 && v['type'] != 'receipt') return false;
      if (_filterType == 2 && v['type'] != 'payment') return false;
      if (_searchQuery.isEmpty) return true;
      final q = _searchQuery.toLowerCase();
      return '${v['party_name']}'.toLowerCase().contains(q) ||
          '${v['voucher_no']}'.toLowerCase().contains(q) ||
          '${v['note'] ?? ''}'.toLowerCase().contains(q);
    }).toList();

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
                  'الخزينة والبنوك',
                  style: TextStyle(
                    fontSize: isWide ? 20 : 17.5,
                    fontWeight: FontWeight.w800,
                    color: titleColor,
                  ),
                ),
                Text(
                  'سندات القبض والصرف • مطابقة رصيد الصندوق التلقائية',
                  style: TextStyle(fontSize: 11.5, color: mutedColor),
                ),
              ],
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.successGreen,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  ),
                  onPressed: () => _showAddVoucherDialog('receipt'),
                  icon: const Icon(Icons.arrow_downward_rounded, size: 17),
                  label: const Text('سند قبض', style: TextStyle(fontWeight: FontWeight.bold)),
                ),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.dangerRed,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  ),
                  onPressed: () => _showAddVoucherDialog('payment'),
                  icon: const Icon(Icons.arrow_upward_rounded, size: 17),
                  label: const Text('سند صرف', style: TextStyle(fontWeight: FontWeight.bold)),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 14),
        GridView.count(
          crossAxisCount: isWide ? 4 : 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: isWide ? 2.1 : 1.5,
          children: [
            _statCard(
              'رصيد الصندوق الحالي',
              '\$${_currentBalance.toStringAsFixed(2)}',
              Icons.account_balance_wallet_rounded,
              _currentBalance >= 0 ? AppTheme.primaryTeal : AppTheme.dangerRed,
              isDark,
              isWide,
            ),
            _statCard(
              'مبيعات مدفوعة',
              '\$${_paidSalesTotal.toStringAsFixed(2)}',
              Icons.point_of_sale_rounded,
              AppTheme.brightTeal,
              isDark,
              isWide,
            ),
            _statCard(
              'إجمالي سندات القبض',
              '\$${_totalReceipts.toStringAsFixed(2)}',
              Icons.arrow_downward_rounded,
              AppTheme.successGreen,
              isDark,
              isWide,
            ),
            _statCard(
              'إجمالي سندات الصرف',
              '\$${_totalPayments.toStringAsFixed(2)}',
              Icons.arrow_upward_rounded,
              AppTheme.dangerRed,
              isDark,
              isWide,
            ),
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
                  hintText: 'ابحث برقم السند أو الاسم أو البيان...',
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
                  _filterChip('الكل (${_vouchers.length})', 0, AppTheme.primaryTeal, isDark),
                  _filterChip('سندات القبض', 1, AppTheme.successGreen, isDark),
                  _filterChip('سندات الصرف', 2, AppTheme.dangerRed, isDark),
                ],
              ),
              const SizedBox(height: 14),
              if (filtered.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 28),
                  child: Center(
                    child: Text(
                      'لا توجد سندات مسجلة حتى الآن',
                      style: TextStyle(color: mutedColor, fontSize: 12.5),
                    ),
                  ),
                )
              else
                ...filtered.map((v) {
                  final isReceipt = v['type'] == 'receipt';
                  final color = isReceipt ? AppTheme.successGreen : AppTheme.dangerRed;
                  final amt = (v['amount'] as num?)?.toDouble() ?? 0.0;
                  final note = '${v['note'] ?? ''}'.trim();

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
                          backgroundColor: color.withOpacity(isDark ? 0.22 : 0.14),
                          child: Icon(
                            isReceipt ? Icons.arrow_downward_rounded : Icons.arrow_upward_rounded,
                            color: color,
                            size: 18,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${v['party_name']}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: titleColor),
                              ),
                              Text(
                                '${v['voucher_no']}  •  ${v['date']}  •  ${v['method']}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 10.5, color: mutedColor),
                              ),
                              if (note.isNotEmpty)
                                Text(
                                  note,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 10.5, color: mutedColor.withOpacity(0.85)),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 6),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              '${isReceipt ? '+' : '-'}\$${amt.toStringAsFixed(2)}',
                              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5, color: color),
                            ),
                            Text(
                              isReceipt ? 'سند قبض' : 'سند صرف',
                              style: TextStyle(color: mutedColor, fontSize: 10, fontWeight: FontWeight.bold),
                            ),
                          ],
                        ),
                        IconButton(
                          constraints: const BoxConstraints(),
                          padding: const EdgeInsets.only(right: 6),
                          icon: Icon(Icons.delete_outline_rounded, color: mutedColor, size: 19),
                          tooltip: 'حذف السند',
                          onPressed: () => _deleteVoucher(v['id'] as int),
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
    final active = _filterType == index;
    return InkWell(
      onTap: () => setState(() => _filterType = index),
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
