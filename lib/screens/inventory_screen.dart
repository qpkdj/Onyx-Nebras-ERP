import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import '../theme/app_theme.dart';
import '../database/db_helper.dart';

class InventoryScreen extends StatefulWidget {
  const InventoryScreen({super.key});

  @override
  State<InventoryScreen> createState() => _InventoryScreenState();
}

class _InventoryScreenState extends State<InventoryScreen> {
  // 0: الأصناف والمخزون, 1: الجرد والتسوية, 2: المستودعات
  int _activeTab = 0;

  List _items = [];
  List> _adjustments = [];
  List> _warehouses = [];

  bool _loading = true;
  int _stockFilter = 0; // 0: الكل, 1: متوفر, 2: قريب النفاد, 3: نافد
  String _searchQuery = '';
  final _searchCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _initAndLoad();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _ensureTables() async {
    final db = await DbHelper.instance.database;
    await db.execute('''
      CREATE TABLE IF NOT EXISTS warehouses (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        code TEXT UNIQUE NOT NULL,
        name TEXT NOT NULL,
        location TEXT
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS stock_adjustments (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        barcode TEXT NOT NULL,
        item_name TEXT NOT NULL,
        old_qty INTEGER NOT NULL,
        new_qty INTEGER NOT NULL,
        diff INTEGER NOT NULL,
        reason TEXT NOT NULL,
        date TEXT NOT NULL
      )
    ''');

    final whRows = await db.query('warehouses');
    if (whRows.isEmpty) {
      await db.insert('warehouses', {
        'code': 'WH-01',
        'name': 'المستودع الرئيسي',
        'location': 'الفرع الرئيسي',
      });
    }
  }

  Future<void> _initAndLoad() async {
    await _ensureTables();
    final db = await DbHelper.instance.database;
    final items = await DbHelper.instance.getItems();
    final whs = await db.query('warehouses', orderBy: 'id ASC');
    final adjs = await db.query('stock_adjustments', orderBy: 'id DESC', limit: 30);

    if (!mounted) return;
    setState(() {
      _items = items;
      _warehouses = whs;
      _adjustments = adjs;
      _loading = false;
    });
  }

  String _generateNextBarcode() {
    final now = DateTime.now();
    return '628${now.millisecondsSinceEpoch.toString().substring(6)}';
  }

  // ─────────────────────────────────────────────
  // طباعة ملصق باركود PDF
  // ─────────────────────────────────────────────
  Future<void> _printBarcodeLabel(Map item) async {
    final name = '${item['name']}';
    final barcode = '${item['barcode']}';
    final price = (item['price'] as num?)?.toDouble() ?? 0.0;

    final doc = pw.Document();
    doc.addPage(
      pw.Page(
        pageFormat: const PdfPageFormat(60 * PdfPageFormat.mm, 40 * PdfPageFormat.mm),
        margin: const pw.EdgeInsets.all(6),
        build: (pw.Context context) {
          return pw.Center(
            child: pw.Column(
              mainAxisAlignment: pw.MainAxisAlignment.center,
              children: [
                pw.Text('ONYX NEBRAS ERP', style: pw.TextStyle(fontSize: 7, fontWeight: pw.FontWeight.bold)),
                pw.SizedBox(height: 2),
                pw.Text(name, maxLines: 1, style: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold)),
                pw.SizedBox(height: 3),
                pw.BarcodeWidget(
                  barcode: pw.Barcode.code128(),
                  data: barcode,
                  width: 120,
                  height: 34,
                  drawText: true,
                  textStyle: const pw.TextStyle(fontSize: 7),
                ),
                pw.SizedBox(height: 2),
                pw.Text('\$${price.toStringAsFixed(2)}', style: pw.TextStyle(fontSize: 9.5, fontWeight: pw.FontWeight.bold)),
              ],
            ),
          );
        },
      ),
    );

    await Printing.layoutPdf(
      onLayout: (PdfPageFormat format) async => doc.save(),
      name: 'barcode_$barcode.pdf',
    );
  }

  // ─────────────────────────────────────────────
  // إضافة أو تعديل صنف
  // ─────────────────────────────────────────────
  void _showAddOrEditItemDialog({Map? existing}) {
    final isEdit = existing != null;
    final isDark = AppTheme.isDark;
    final surfaceColor = isDark ? AppTheme.darkSurface : Colors.white;
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;

    final barcodeCtrl = TextEditingController(
      text: isEdit ? '${existing['barcode']}' : _generateNextBarcode(),
    );
    final nameCtrl = TextEditingController(text: isEdit ? '${existing['name']}' : '');
    final priceCtrl = TextEditingController(text: isEdit ? '${existing['price']}' : '');
    final qtyCtrl = TextEditingController(text: isEdit ? '${existing['qty']}' : '10');

    showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: surfaceColor,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          title: Row(
            children: [
              Icon(
                isEdit ? Icons.edit_rounded : Icons.add_box_rounded,
                color: isDark ? AppTheme.lightGold : AppTheme.primaryTeal,
              ),
              const SizedBox(width: 8),
              Text(
                isEdit ? 'تعديل بيانات الصنف' : 'إضافة صنف جديد',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: titleColor),
              ),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: barcodeCtrl,
                  enabled: !isEdit,
                  decoration: InputDecoration(
                    labelText: 'الباركود',
                    prefixIcon: const Icon(Icons.qr_code_rounded),
                    suffixIcon: isEdit
                        ? null
                        : IconButton(
                            tooltip: 'توليد باركود تلقائي',
                            icon: const Icon(Icons.autorenew_rounded),
                            onPressed: () => barcodeCtrl.text = _generateNextBarcode(),
                          ),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'اسم الصنف *',
                    prefixIcon: Icon(Icons.inventory_2_outlined),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: priceCtrl,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(labelText: 'سعر البيع (\$) *'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: qtyCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: 'الكمية *'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primaryTeal,
                foregroundColor: Colors.white,
              ),
              onPressed: () async {
                final barcode = barcodeCtrl.text.trim();
                final name = nameCtrl.text.trim();
                final price = double.tryParse(priceCtrl.text.trim()) ?? 0.0;
                final qty = int.tryParse(qtyCtrl.text.trim()) ?? 0;

                if (barcode.isEmpty || name.isEmpty || price <= 0) {
                  _showMsg('أدخل الباركود، الاسم، وسعر بيع صحيح', AppTheme.accentGold);
                  return;
                }

                final db = await DbHelper.instance.database;
                if (isEdit) {
                  await db.update(
                    'items',
                    {'name': name, 'price': price, 'qty': qty},
                    where: 'barcode = ?',
                    whereArgs: [barcode],
                  );
                } else {
                  await db.insert('items', {
                    'barcode': barcode,
                    'name': name,
                    'price': price,
                    'qty': qty,
                  });
                }

                if (ctx.mounted) Navigator.pop(ctx);
                await _initAndLoad();
                _showMsg(isEdit ? 'تم تحديث الصنف بنجاح' : 'تمت إضافة الصنف بنجاح', AppTheme.successGreen);
              },
              icon: const Icon(Icons.save_rounded, size: 16),
              label: const Text('حفظ'),
            ),
          ],
        ),
      ),
    );
  }

  // ─────────────────────────────────────────────
  // تسوية الجرد الفعلي
  // ─────────────────────────────────────────────
  void _showAdjustStockDialog(Map item) {
    final isDark = AppTheme.isDark;
    final surfaceColor = isDark ? AppTheme.darkSurface : Colors.white;
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;

    final oldQty = (item['qty'] as num?)?.toInt() ?? 0;
    final newQtyCtrl = TextEditingController(text: '$oldQty');
    String reason = 'جرد دوري';

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            backgroundColor: surfaceColor,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            title: Text(
              'تسوية جرد: ${item['name']}',
              style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.bold, color: titleColor),
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('الرصيد الحالي بالنظام: $oldQty', style: const TextStyle(fontWeight: FontWeight.bold, color: AppTheme.primaryTeal)),
                const SizedBox(height: 10),
                TextField(
                  controller: newQtyCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'الكمية الفعلية الجديدة',
                    prefixIcon: Icon(Icons.fact_check_outlined),
                  ),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  value: reason,
                  isExpanded: true,
                  dropdownColor: surfaceColor,
                  decoration: const InputDecoration(
                    labelText: 'سبب التسوية',
                    prefixIcon: Icon(Icons.notes_rounded),
                  ),
                  items: const [
                    DropdownMenuItem(value: 'جرد دوري', child: Text('جرد دوري')),
                    DropdownMenuItem(value: 'تالف / منتهي الصلاحية', child: Text('تالف / منتهي الصلاحية')),
                    DropdownMenuItem(value: 'فقد / عجز', child: Text('فقد / عجز')),
                    DropdownMenuItem(value: 'توريد يدوي / زيادة', child: Text('توريد يدوي / زيادة')),
                  ],
                  onChanged: (v) => setDialogState(() => reason = v ?? 'جرد دوري'),
                ),
              ],
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.white),
                onPressed: () async {
                  final newQty = int.tryParse(newQtyCtrl.text.trim()) ?? oldQty;
                  final diff = newQty - oldQty;
                  final now = DateTime.now();
                  final dateStr = '${now.day}/${now.month}/${now.year}';
                  final barcode = '${item['barcode']}';

                  final db = await DbHelper.instance.database;
                  await db.transaction((txn) async {
                    await txn.update('items', {'qty': newQty}, where: 'barcode = ?', whereArgs: [barcode]);
                    await txn.insert('stock_adjustments', {
                      'barcode': barcode,
                      'item_name': '${item['name']}',
                      'old_qty': oldQty,
                      'new_qty': newQty,
                      'diff': diff,
                      'reason': reason,
                      'date': dateStr,
                    });
                  });

                  if (ctx.mounted) Navigator.pop(ctx);
                  await _initAndLoad();
                  _showMsg('تمت تسوية المخزون وتسجيل الحركة ($diff)', AppTheme.successGreen);
                },
                icon: const Icon(Icons.check_circle_rounded, size: 16),
                label: const Text('اعتماد التسوية'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ─────────────────────────────────────────────
  // إضافة مستودع جديد
  // ─────────────────────────────────────────────
  void _showAddWarehouseDialog() {
    final isDark = AppTheme.isDark;
    final surfaceColor = isDark ? AppTheme.darkSurface : Colors.white;
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;

    final codeCtrl = TextEditingController(text: 'WH-0${_warehouses.length + 1}');
    final nameCtrl = TextEditingController();
    final locCtrl = TextEditingController();

    showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: surfaceColor,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          title: Text('إضافة مستودع / فرع جديد', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.bold, color: titleColor)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: codeCtrl, decoration: const InputDecoration(labelText: 'رمز المستودع')),
              const SizedBox(height: 10),
              TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'اسم المستودع *')),
              const SizedBox(height: 10),
              TextField(controller: locCtrl, decoration: const InputDecoration(labelText: 'الموقع / العنوان')),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.white),
              onPressed: () async {
                final code = codeCtrl.text.trim();
                final name = nameCtrl.text.trim();
                if (code.isEmpty || name.isEmpty) return;
                try {
                  final db = await DbHelper.instance.database;
                  await db.insert('warehouses', {
                    'code': code,
                    'name': name,
                    'location': locCtrl.text.trim(),
                  });
                  if (ctx.mounted) Navigator.pop(ctx);
                  await _initAndLoad();
                  _showMsg('تمت إضافة المستودع بنجاح', AppTheme.successGreen);
                } catch (_) {
                  _showMsg('رمز المستودع مستخدم مسبقاً', AppTheme.dangerRed);
                }
              },
              child: const Text('حفظ'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _deleteItem(String barcode) async {
    final db = await DbHelper.instance.database;
    await db.delete('items', where: 'barcode = ?', whereArgs: [barcode]);
    await _initAndLoad();
    _showMsg('تم حذف الصنف', AppTheme.primaryTeal);
  }

  void _showMsg(String text, Color color) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(backgroundColor: color, content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDark;
    final isWide = MediaQuery.of(context).size.width >= 950;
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

    int totalUnits = 0;
    double totalValue = 0.0;
    int lowStockCount = 0;

    for (final it in _items) {
      final q = (it['qty'] as num?)?.toInt() ?? 0;
      final p = (it['price'] as num?)?.toDouble() ?? 0.0;
      totalUnits += q;
      totalValue += q * p;
      if (q <= 15) lowStockCount++;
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
                Text('المخازن والمستودعات والباركود', style: TextStyle(fontSize: isWide ? 20 : 17.5, fontWeight: FontWeight.w800, color: titleColor)),
                Text('إدارة الأصناف • طباعة ملصقات الباركود • الجرد والتسوية • المستودعات', style: TextStyle(fontSize: 11.5, color: mutedColor)),
              ],
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10)),
                  onPressed: () => _showAddOrEditItemDialog(),
                  icon: const Icon(Icons.add_box_rounded, size: 18),
                  label: const Text('صنف جديد', style: TextStyle(fontWeight: FontWeight.bold)),
                ),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: isDark ? AppTheme.lightGold : AppTheme.primaryTeal,
                    side: BorderSide(color: isDark ? AppTheme.lightGold : AppTheme.primaryTeal),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  ),
                  onPressed: _showAddWarehouseDialog,
                  icon: const Icon(Icons.warehouse_outlined, size: 17),
                  label: const Text('مستودع جديد', style: TextStyle(fontWeight: FontWeight.bold)),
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
          childAspectRatio: isWide ? 2.15 : 1.5,
          children: [
            _statCard('إجمالي الأصناف', '${_items.length}', Icons.category_rounded, AppTheme.primaryTeal, isDark, isWide),
            _statCard('إجمالي الوحدات', '$totalUnits', Icons.inventory_2_rounded, AppTheme.brightTeal, isDark, isWide),
            _statCard('قيمة المخزون', '\$${totalValue.toStringAsFixed(0)}', Icons.monetization_on_rounded, AppTheme.accentGold, isDark, isWide),
            _statCard('قريب النفاد / نافد', '$lowStockCount', Icons.warning_amber_rounded, lowStockCount > 0 ? AppTheme.dangerRed : AppTheme.successGreen, isDark, isWide),
          ],
        ),
        const SizedBox(height: 14),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(color: surfaceColor, borderRadius: BorderRadius.circular(12), border: Border.all(color: borderColor)),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _tabPill('الأصناف والباركود', Icons.qr_code_2_rounded, 0, isDark),
                _tabPill('الجرد والتسوية (${_adjustments.length})', Icons.fact_check_rounded, 1, isDark),
                _tabPill('المستودعات (${_warehouses.length})', Icons.warehouse_rounded, 2, isDark),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        if (_activeTab == 0)
          _buildItemsTab(isDark, isWide)
        else if (_activeTab == 1)
          _buildAdjustmentsTab(isDark, isWide)
        else
          _buildWarehousesTab(isDark, isWide),
      ],
    );
  }

  Widget _buildItemsTab(bool isDark, bool isWide) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final innerBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;
    final accentIcon = isDark ? AppTheme.lightGold : AppTheme.primaryTeal;

    final filtered = _items.where((it) {
      final qty = (it['qty'] as num?)?.toInt() ?? 0;
      if (_stockFilter == 1 && qty <= 15) return false;
      if (_stockFilter == 2 && (qty == 0 || qty > 15)) return false;
      if (_stockFilter == 3 && qty != 0) return false;
      if (_searchQuery.isEmpty) return true;
      final q = _searchQuery.toLowerCase();
      return '${it['name']}'.toLowerCase().contains(q) || '${it['barcode']}'.toLowerCase().contains(q);
    }).toList();

    return Container(
      padding: EdgeInsets.all(isWide ? 16 : 12),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        children: [
          TextField(
            controller: _searchCtrl,
            decoration: InputDecoration(
              hintText: 'ابحث باسم الصنف أو الباركود...',
              prefixIcon: Icon(Icons.search_rounded, color: accentIcon),
            ),
            onChanged: (v) => setState(() => _searchQuery = v.trim()),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _filterChip('الكل (${_items.length})', 0, AppTheme.primaryTeal, isDark),
              _filterChip('متوفر', 1, AppTheme.successGreen, isDark),
              _filterChip('قريب النفاد', 2, AppTheme.accentGold, isDark),
              _filterChip('نافد', 3, AppTheme.dangerRed, isDark),
            ],
          ),
          const SizedBox(height: 12),
          if (filtered.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 28),
              child: Center(child: Text('لا توجد أصناف مطابقة', style: TextStyle(color: mutedColor))),
            )
          else
            ...filtered.map((it) {
              final qty = (it['qty'] as num?)?.toInt() ?? 0;
              final price = (it['price'] as num?)?.toDouble() ?? 0.0;
              final barcode = '${it['barcode']}';
              final statusColor = qty == 0 ? AppTheme.dangerRed : (qty <= 15 ? AppTheme.accentGold : AppTheme.successGreen);

              return Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: EdgeInsets.symmetric(horizontal: isWide ? 14 : 10, vertical: 10),
                decoration: BoxDecoration(color: innerBg, borderRadius: BorderRadius.circular(12), border: Border.all(color: borderColor)),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 17,
                      backgroundColor: statusColor.withOpacity(isDark ? 0.22 : 0.14),
                      child: Icon(Icons.inventory_2_rounded, color: statusColor, size: 17),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('${it['name']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: titleColor)),
                          Text('باركود: $barcode  •  سعر: \$${price.toStringAsFixed(2)}', style: TextStyle(fontSize: 10.5, color: mutedColor)),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(color: statusColor.withOpacity(0.15), borderRadius: BorderRadius.circular(8)),
                      child: Text('$qty', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5, color: statusColor)),
                    ),
                    IconButton(
                      constraints: const BoxConstraints(),
                      padding: const EdgeInsets.all(6),
                      icon: Icon(Icons.qr_code_rounded, color: accentIcon, size: 19),
                      tooltip: 'طباعة باركود PDF',
                      onPressed: () => _printBarcodeLabel(it),
                    ),
                    IconButton(
                      constraints: const BoxConstraints(),
                      padding: const EdgeInsets.all(6),
                      icon: Icon(Icons.fact_check_outlined, color: AppTheme.brightTeal, size: 19),
                      tooltip: 'تسوية جرد',
                      onPressed: () => _showAdjustStockDialog(it),
                    ),
                    IconButton(
                      constraints: const BoxConstraints(),
                      padding: const EdgeInsets.all(6),
                      icon: Icon(Icons.edit_outlined, color: mutedColor, size: 19),
                      tooltip: 'تعديل',
                      onPressed: () => _showAddOrEditItemDialog(existing: it),
                    ),
                    IconButton(
                      constraints: const BoxConstraints(),
                      padding: const EdgeInsets.all(6),
                      icon: const Icon(Icons.delete_outline_rounded, color: AppTheme.dangerRed, size: 19),
                      tooltip: 'حذف',
                      onPressed: () => _deleteItem(barcode),
                    ),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }

  Widget _buildAdjustmentsTab(bool isDark, bool isWide) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final innerBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(isWide ? 16 : 12),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: _adjustments.isEmpty
          ? Padding(
              padding: const EdgeInsets.symmetric(vertical: 28),
              child: Center(child: Text('لا توجد تسويات جرد مسجلة حتى الآن', style: TextStyle(color: mutedColor))),
            )
          : Column(
              children: _adjustments.map((a) {
                final diff = (a['diff'] as num?)?.toInt() ?? 0;
                final c = diff >= 0 ? AppTheme.successGreen : AppTheme.dangerRed;
                return Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(color: innerBg, borderRadius: BorderRadius.circular(12), border: Border.all(color: borderColor)),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('${a['item_name']}', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: titleColor)),
                            Text('${a['reason']}  •  ${a['date']}  •  من ${a['old_qty']} إلى ${a['new_qty']}', style: TextStyle(fontSize: 10.5, color: mutedColor)),
                          ],
                        ),
                      ),
                      Text('${diff >= 0 ? '+' : ''}$diff', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14, color: c)),
                    ],
                  ),
                );
              }).toList(),
            ),
    );
  }

  Widget _buildWarehousesTab(bool isDark, bool isWide) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final innerBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;
    final accentIcon = isDark ? AppTheme.lightGold : AppTheme.primaryTeal;

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(isWide ? 16 : 12),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        children: _warehouses.map((w) {
          return Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: innerBg, borderRadius: BorderRadius.circular(12), border: Border.all(color: borderColor)),
            child: Row(
              children: [
                CircleAvatar(
                  backgroundColor: AppTheme.primaryTeal.withOpacity(isDark ? 0.25 : 0.14),
                  child: Icon(Icons.warehouse_rounded, color: accentIcon, size: 19),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${w['name']}', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: titleColor)),
                      Text('الرمز: ${w['code']}  •  ${w['location'] ?? 'غير محدد'}', style: TextStyle(fontSize: 11, color: mutedColor)),
                    ],
                  ),
                ),
              ],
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
            decoration: BoxDecoration(color: color.withOpacity(isDark ? 0.22 : 0.12), borderRadius: BorderRadius.circular(12)),
            child: Icon(icon, color: color, size: isWide ? 22 : 19),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: isWide ? 11 : 10, color: mutedColor, fontWeight: FontWeight.bold)),
                const SizedBox(height: 2),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text(value, style: TextStyle(fontSize: isWide ? 18 : 16, fontWeight: FontWeight.w800, color: titleColor)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _tabPill(String label, IconData icon, int index, bool isDark) {
    final active = _activeTab == index;
    final inactiveColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;

    return InkWell(
      onTap: () => setState(() => _activeTab = index),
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
            Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: active ? Colors.white : inactiveColor)),
          ],
        ),
      ),
    );
  }

  Widget _filterChip(String label, int index, Color color, bool isDark) {
    final active = _stockFilter == index;
    return InkWell(
      onTap: () => setState(() => _stockFilter = index),
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          color: active ? color : (isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: active ? color : (isDark ? AppTheme.darkBorder : AppTheme.borderLight)),
        ),
        child: Text(
          label,
          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: active ? Colors.white : (isDark ? AppTheme.darkTextMuted : AppTheme.textMuted)),
        ),
      ),
    );
  }
}
