import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import '../database/db_helper.dart';

class PurchasesScreen extends StatefulWidget {
  const PurchasesScreen({super.key});

  @override
  State<PurchasesScreen> createState() => _PurchasesScreenState();
}

class _PurchasesScreenState extends State<PurchasesScreen> {
  // 0: الكل, 1: مدفوعة, 2: آجل
  int _filterStatus = 0;
  String _searchQuery = '';
  final _searchCtrl = TextEditingController();

  List> _purchases = [];
  List _items = [];
  double _totalPurchases = 0.0;
  double _paidPurchases = 0.0;
  double _creditPurchases = 0.0;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _initAndLoad();
  }

  Future<void> _ensureTable() async {
    final db = await DbHelper.instance.database;
    await db.execute('''
      CREATE TABLE IF NOT EXISTS purchases (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        invoice_no TEXT NOT NULL,
        supplier_name TEXT NOT NULL,
        barcode TEXT,
        item_name TEXT NOT NULL,
        qty INTEGER NOT NULL,
        unit_cost REAL NOT NULL,
        total REAL NOT NULL,
        status TEXT NOT NULL,
        date TEXT NOT NULL
      )
    ''');
  }

  Future<void> _initAndLoad() async {
    await _ensureTable();
    final db = await DbHelper.instance.database;
    final rows = await db.query('purchases', orderBy: 'id DESC');
    final items = await DbHelper.instance.getItems();

    double total = 0.0;
    double paid = 0.0;
    double credit = 0.0;

    for (final r in rows) {
      final t = (r['total'] as num?)?.toDouble() ?? 0.0;
      total += t;
      if (r['status'] == 'مدفوعة') {
        paid += t;
      } else {
        credit += t;
      }
    }

    if (!mounted) return;
    setState(() {
      _purchases = rows;
      _items = items;
      _totalPurchases = total;
      _paidPurchases = paid;
      _creditPurchases = credit;
      _loading = false;
    });
  }

  void _showAddPurchaseDialog() {
    final isDark = AppTheme.isDark;
    final supplierCtrl = TextEditingController();
    final qtyCtrl = TextEditingController(text: '10');
    final costCtrl = TextEditingController();
    String status = 'مدفوعة';
    String? selectedBarcode = _items.isNotEmpty ? '${_items.first['barcode']}' : null;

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
                  Icons.shopping_cart_checkout_rounded,
                  color: isDark ? AppTheme.lightGold : AppTheme.primaryTeal,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'فاتورة مشتريات جديدة',
                    style: TextStyle(
                      fontSize: 15.5,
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
                    controller: supplierCtrl,
                    decoration: const InputDecoration(
                      labelText: 'اسم المورد',
                      prefixIcon: Icon(Icons.local_shipping_outlined),
                    ),
                  ),
                  const SizedBox(height: 10),
                  if (_items.isNotEmpty)
                    DropdownButtonFormField<String>(
                      value: selectedBarcode,
                      isExpanded: true,
                      dropdownColor: isDark ? AppTheme.darkSurface : Colors.white,
                      decoration: const InputDecoration(
                        labelText: 'اختر الصنف (لرفع الرصيد تلقائياً)',
                        prefixIcon: Icon(Icons.inventory_2_outlined),
                      ),
                      items: _items.map<DropdownMenuItem<String>>((it) {
                        return DropdownMenuItem<String>(
                          value: '${it['barcode']}',
                          child: Text(
                            '${it['name']} (متاح: ${it['qty']})',
                            overflow: TextOverflow.ellipsis,
                          ),
                        );
                      }).toList(),
                      onChanged: (v) => setDialogState(() => selectedBarcode = v),
                    )
                  else
                    const Text(
                      'ملاحظة: لا توجد أصناف في المخزن بعد. أضف أصنافاً من قسم المخازن أولاً.',
                      style: TextStyle(color: AppTheme.dangerRed, fontSize: 12),
                    ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: qtyCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: 'الكمية المشتراة'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: costCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: const InputDecoration(labelText: 'تكلفة الوحدة (\$)'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    value: status,
                    isExpanded: true,
                    dropdownColor: isDark ? AppTheme.darkSurface : Colors.white,
                    decoration: const InputDecoration(
                      labelText: 'حالة الدفع للمورد',
                      prefixIcon: Icon(Icons.payments_outlined),
                    ),
                    items: const [
                      DropdownMenuItem(value: 'مدفوعة', child: Text('مدفوعة (نقدي / تحويل)')),
                      DropdownMenuItem(value: 'آجل', child: Text('آجل (على الحساب للمورد)')),
                    ],
                    onChanged: (v) => setDialogState(() => status = v ?? 'مدفوعة'),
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
                  backgroundColor: AppTheme.primaryTeal,
                  foregroundColor: Colors.white,
                ),
                onPressed: () async {
                  final supplier = supplierCtrl.text.trim();
                  final qty = int.tryParse(qtyCtrl.text.trim()) ?? 0;
                  final cost = double.tryParse(costCtrl.text.trim()) ?? 0.0;

                  if (supplier.isEmpty || qty <= 0 || cost <= 0 || selectedBarcode == null) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('أدخل اسم المورد، الصنف، الكمية، وتكلفة صحيحة')),
                    );
                    return;
                  }

                  final item = _items.firstWhere(
                    (it) => '${it['barcode']}' == selectedBarcode,
                  );
                  final itemName = '${item['name']}';
                  final oldQty = (item['qty'] as num?)?.toInt() ?? 0;
                  final total = qty * cost;

                  final now = DateTime.now();
                  final no = 'PUR-${now.millisecondsSinceEpoch.toString().substring(7)}';
                  final dateStr = '${now.day}/${now.month}/${now.year}';

                  final db = await DbHelper.instance.database;
                  await db.insert('purchases', {
                    'invoice_no': no,
                    'supplier_name': supplier,
                    'barcode': selectedBarcode,
                    'item_name': itemName,
                    'qty': qty,
                    'unit_cost': cost,
                    'total': total,
                    'status': status,
                    'date': dateStr,
                  });

                  // رفع رصيد الصنف تلقائياً في المخزن
                  await db.update(
                    'items',
                    {'qty': oldQty + qty},
                    where: 'barcode = ?',
                    whereArgs: [selectedBarcode],
                  );

                  if (ctx.mounted) Navigator.pop(ctx);
                  await _initAndLoad();

                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        backgroundColor: AppTheme.successGreen,
                        content: Text('تم حفظ فاتورة الشراء $no وزيادة رصيد ($itemName) بـ +$qty'),
                      ),
                    );
                  }
                },
                icon: const Icon(Icons.save_rounded, size: 16),
                label: const Text('حفظ ورفع المخزون'),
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

    final filtered = _purchases.where((p) {
      final isPaid = p['status'] == 'مدفوعة';
      if (_filterStatus == 1 && !isPaid) return false;
      if (_filterStatus == 2 && isPaid) return false;
      if (_searchQuery.isEmpty) return true;
      final q = _searchQuery.toLowerCase();
      return '${p['supplier_name']}'.toLowerCase().contains(q) ||
          '${p['item_name']}'.toLowerCase().contains(q) ||
          '${p['invoice_no']}'.toLowerCase().contains(q);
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
                  'المشتريات والموردين',
                  style: TextStyle(
                    fontSize: isWide ? 20 : 17.5,
                    fontWeight: FontWeight.w800,
                    color: titleColor,
                  ),
                ),
                Text(
                  'توريد فوري للمخزن • متابعة مستحقات الموردين',
                  style: TextStyle(fontSize: 11.5, color: mutedColor),
                ),
              ],
            ),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primaryTeal,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              ),
              onPressed: _showAddPurchaseDialog,
              icon: const Icon(Icons.add_shopping_cart_rounded, size: 18),
              label: const Text('فاتورة شراء جديدة', style: TextStyle(fontWeight: FontWeight.bold)),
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
            _statCard('إجمالي المشتريات', '\$${_totalPurchases.toStringAsFixed(2)}', Icons.shopping_bag_rounded, AppTheme.primaryTeal, isDark, isWide),
            _statCard('المدفوع للموردين', '\$${_paidPurchases.toStringAsFixed(2)}', Icons.check_circle_rounded, AppTheme.successGreen, isDark, isWide),
            _statCard('الآجل (للموردين)', '\$${_creditPurchases.toStringAsFixed(2)}', Icons.schedule_rounded, AppTheme.accentGold, isDark, isWide),
            _statCard('عدد الفواتير', '${_purchases.length}', Icons.receipt_long_rounded, AppTheme.brightTeal, isDark, isWide),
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
                  hintText: 'ابحث باسم المورد، الصنف، أو رقم الفاتورة...',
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
                  _filterChip('الكل (${_purchases.length})', 0, AppTheme.primaryTeal, isDark),
                  _filterChip('مدفوعة', 1, AppTheme.successGreen, isDark),
                  _filterChip('آجل (ذمم موردين)', 2, AppTheme.accentGold, isDark),
                ],
              ),
              const SizedBox(height: 14),
              if (filtered.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 28),
                  child: Center(
                    child: Text('لا توجد فواتير مشتريات مسجلة حتى الآن', style: TextStyle(color: mutedColor, fontSize: 12.5)),
                  ),
                )
              else
                ...filtered.map((p) {
                  final isPaid = p['status'] == 'مدفوعة';
                  final color = isPaid ? AppTheme.successGreen : AppTheme.accentGold;
                  final total = (p['total'] as num?)?.toDouble() ?? 0.0;
                  final cost = (p['unit_cost'] as num?)?.toDouble() ?? 0.0;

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
                          child: Icon(Icons.local_shipping_rounded, color: color, size: 17),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${p['supplier_name']}  —  ${p['item_name']}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: titleColor),
                              ),
                              Text(
                                '${p['invoice_no']}  •  ${p['date']}  •  كمية: +${p['qty']} × \$${cost.toStringAsFixed(2)}',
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
                              '${p['status']}',
                              style: TextStyle(color: color, fontSize: 10.5, fontWeight: FontWeight.bold),
                            ),
                          ],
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
    final active = _filterStatus == index;
    return InkWell(
      onTap: () => setState(() => _filterStatus = index),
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
