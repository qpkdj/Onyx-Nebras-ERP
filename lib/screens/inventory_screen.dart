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
  // 0: الأصناف والمخزون, 1: الجرد والتسوية, 2: المستودعات والتحويل
  int _activeTab = 0;

  List _items = [];
  List> _adjustments = [];
  List> _warehouses = [];
  List> _transfers = [];
  int _nextSerialCounter = 1;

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

    await db.execute('''
      CREATE TABLE IF NOT EXISTS warehouse_transfers (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        barcode TEXT NOT NULL,
        item_name TEXT NOT NULL,
        qty INTEGER NOT NULL,
        from_warehouse TEXT NOT NULL,
        to_warehouse TEXT NOT NULL,
        note TEXT,
        date TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS barcode_sequences (
        id INTEGER PRIMARY KEY CHECK (id = 1),
        last_serial INTEGER NOT NULL DEFAULT 0
      )
    ''');

    final seqRows = await db.query('barcode_sequences', where: 'id = 1');
    if (seqRows.isEmpty) {
      await db.insert('barcode_sequences', {'id': 1, 'last_serial': 0});
    }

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
    final adjs = await db.query('stock_adjustments', orderBy: 'id DESC', limit: 40);
    final trs = await db.query('warehouse_transfers', orderBy: 'id DESC', limit: 40);
    final seqRows = await db.query('barcode_sequences', where: 'id = 1');
    final lastSerial = seqRows.isNotEmpty ? ((seqRows.first['last_serial'] as num?)?.toInt() ?? 0) : 0;

    if (!mounted) return;
    setState(() {
      _items = items;
      _warehouses = whs;
      _adjustments = adjs;
      _transfers = trs;
      _nextSerialCounter = lastSerial + 1;
      _loading = false;
    });
  }

  Future<int> _reserveSerialRange(int count) async {
    final db = await DbHelper.instance.database;
    int startSerial = _nextSerialCounter;
    await db.transaction((txn) async {
      final rows = await txn.query('barcode_sequences', where: 'id = 1');
      final last = rows.isNotEmpty ? ((rows.first['last_serial'] as num?)?.toInt() ?? 0) : 0;
      startSerial = last + 1;
      await txn.update(
        'barcode_sequences',
        {'last_serial': last + count},
        where: 'id = 1',
      );
    });
    if (mounted) {
      setState(() => _nextSerialCounter = startSerial + count);
    }
    return startSerial;
  }

  String _formatSerialCode(String prefix, int numVal, int padLength) {
    return '$prefix${numVal.toString().padLeft(padLength, '0')}';
  }

  // ─────────────────────────────────────────────
  // نافذة توليد وطباعة باركودات تسلسلية (Bulk PDF)
  // ─────────────────────────────────────────────
  void _showSequentialBarcodeDialog({Map? item}) {
    final isDark = AppTheme.isDark;
    final surfaceColor = isDark ? AppTheme.darkSurface : Colors.white;
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;

    final name = item != null ? '${item['name']}' : 'صنف أونكس نبراس';
    final price = item != null ? ((item['price'] as num?)?.toDouble() ?? 0.0) : 0.0;
    final prefixCtrl = TextEditingController(text: 'SN-');
    final startCtrl = TextEditingController(text: '$_nextSerialCounter');
    final countCtrl = TextEditingController(text: '10');
    int padLength = 4;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final startNum = int.tryParse(startCtrl.text.trim()) ?? _nextSerialCounter;
          final countNum = (int.tryParse(countCtrl.text.trim()) ?? 1).clamp(1, 200);
          final previewFirst = _formatSerialCode(prefixCtrl.text.trim(), startNum, padLength);
          final previewLast = _formatSerialCode(prefixCtrl.text.trim(), startNum + countNum - 1, padLength);

          return Directionality(
            textDirection: TextDirection.rtl,
            child: AlertDialog(
              backgroundColor: surfaceColor,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
              title: Row(
                children: [
                  const Icon(Icons.qr_code_2_rounded, color: AppTheme.accentGold),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'توليد باركودات برقم تسلسلي',
                      style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.bold, color: titleColor),
                    ),
                  ),
                ],
              ),
              content: SizedBox(
                width: 420,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('الصنف: $name', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: titleColor)),
                      if (price > 0)
                        Text('السعر: \$${price.toStringAsFixed(2)}', style: TextStyle(fontSize: 11.5, color: mutedColor)),
                      const Divider(height: 20),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: prefixCtrl,
                              decoration: const InputDecoration(labelText: 'البادئة (مثال: SN- أو NS-)'),
                              onChanged: (_) => setDialogState(() {}),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: DropdownButtonFormField<int>(
                              value: padLength,
                              dropdownColor: surfaceColor,
                              decoration: const InputDecoration(labelText: 'عدد الخانات'),
                              items: const [
                                DropdownMenuItem(value: 3, child: Text('3 خانات (001)')),
                                DropdownMenuItem(value: 4, child: Text('4 خانات (0001)')),
                                DropdownMenuItem(value: 5, child: Text('5 خانات (00001)')),
                                DropdownMenuItem(value: 6, child: Text('6 خانات (000001)')),
                              ],
                              onChanged: (v) => setDialogState(() => padLength = v ?? 4),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: startCtrl,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(labelText: 'رقم البداية'),
                              onChanged: (_) => setDialogState(() {}),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextField(
                              controller: countCtrl,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(labelText: 'عدد الملصقات (1 - 200)'),
                              onChanged: (_) => setDialogState(() {}),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: isDark ? AppTheme.darkBorder : AppTheme.borderLight),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('معاينة النطاق التسلسلي:', style: TextStyle(fontSize: 11, color: mutedColor)),
                            const SizedBox(height: 3),
                            Text(
                              'من: $previewFirst   →   إلى: $previewLast',
                              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: AppTheme.primaryTeal),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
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
                    final prefix = prefixCtrl.text.trim();
                    final count = (int.tryParse(countCtrl.text.trim()) ?? 1).clamp(1, 200);
                    final manualStart = int.tryParse(startCtrl.text.trim());
                    final start = (manualStart != null && manualStart > 0)
                        ? manualStart
                        : await _reserveSerialRange(count);

                    if (manualStart != null && manualStart >= _nextSerialCounter) {
                      final db = await DbHelper.instance.database;
                      await db.update(
                        'barcode_sequences',
                        {'last_serial': start + count - 1},
                        where: 'id = 1',
                      );
                      if (mounted) {
                        setState(() => _nextSerialCounter = start + count);
                      }
                    }

                    if (ctx.mounted) Navigator.pop(ctx);
                    await _printSequentialBarcodesPdf(
                      itemName: name,
                      price: price,
                      prefix: prefix,
                      start: start,
                      count: count,
                      padLength: padLength,
                    );
                  },
                  icon: const Icon(Icons.print_rounded, size: 17),
                  label: const Text('توليد وطباعة PDF'),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _printSequentialBarcodesPdf({
    required String itemName,
    required double price,
    required String prefix,
    required int start,
    required int count,
    required int padLength,
  }) async {
    final doc = pw.Document();

    for (int i = 0; i < count; i++) {
      final code = _formatSerialCode(prefix, start + i, padLength);
      doc.addPage(
        pw.Page(
          pageFormat: const PdfPageFormat(60 * PdfPageFormat.mm, 40 * PdfPageFormat.mm),
          margin: const pw.EdgeInsets.all(5),
          build: (pw.Context context) {
            return pw.Center(
              child: pw.Column(
                mainAxisAlignment: pw.MainAxisAlignment.center,
                children: [
                  pw.Text('ONYX NEBRAS ERP', style: pw.TextStyle(fontSize: 6.5, fontWeight: pw.FontWeight.bold)),
                  pw.SizedBox(height: 1.5),
                  pw.Text(itemName, maxLines: 1, style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold)),
                  pw.SizedBox(height: 3),
                  pw.BarcodeWidget(
                    barcode: pw.Barcode.code128(),
                    data: code,
                    width: 125,
                    height: 32,
                    drawText: true,
                    textStyle: const pw.TextStyle(fontSize: 7.5),
                  ),
                  pw.SizedBox(height: 2),
                  pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    children: [
                      pw.Text('SN: $code', style: const pw.TextStyle(fontSize: 6.5)),
                      if (price > 0)
                        pw.Text('\$${price.toStringAsFixed(2)}', style: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold)),
                    ],
                  ),
                ],
              ),
            );
          },
        ),
      );
    }

    await Printing.layoutPdf(
      onLayout: (PdfPageFormat format) async => doc.save(),
      name: 'barcodes_${prefix}${start}_${start + count - 1}.pdf',
    );
  }

  // ─────────────────────────────────────────────
  // إضافة / تعديل صنف مع باركود تسلسلي تلقائي
  // ─────────────────────────────────────────────
  void _showAddOrEditItemDialog({Map? existing}) {
    final isEdit = existing != null;
    final isDark = AppTheme.isDark;
    final surfaceColor = isDark ? AppTheme.darkSurface : Colors.white;
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;

    final barcodeCtrl = TextEditingController(
      text: isEdit ? '${existing['barcode']}' : _formatSerialCode('ONX-', _nextSerialCounter, 5),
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
                isEdit ? 'تعديل بيانات الصنف' : 'إضافة صنف بباركود تسلسلي',
                style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.bold, color: titleColor),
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
                    labelText: 'الباركود / الرقم التسلسلي',
                    prefixIcon: const Icon(Icons.qr_code_rounded),
                    suffixIcon: isEdit
                        ? null
                        : IconButton(
                            tooltip: 'توليد رقم تسلسلي جديد',
                            icon: const Icon(Icons.autorenew_rounded),
                            onPressed: () {
                              barcodeCtrl.text = _formatSerialCode('ONX-', _nextSerialCounter, 5);
                            },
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
              style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.white),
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
                  await _reserveSerialRange(1);
                }

                if (ctx.mounted) Navigator.pop(ctx);
                await _initAndLoad();
                _showMsg(isEdit ? 'تم تحديث الصنف بنجاح' : 'تمت إضافة الصنف وحفظ الرقم التسلسلي', AppTheme.successGreen);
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
                  decoration: const InputDecoration(labelText: 'الكمية الفعلية الجديدة', prefixIcon: Icon(Icons.fact_check_outlined)),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  value: reason,
                  isExpanded: true,
                  dropdownColor: surfaceColor,
                  decoration: const InputDecoration(labelText: 'سبب التسوية', prefixIcon: Icon(Icons.notes_rounded)),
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
  // تحويل بين المستودعات
  // ─────────────────────────────────────────────
  void _showTransferDialog() {
    if (_items.isEmpty || _warehouses.length < 2) {
      _showMsg('أضف مستودعاً ثانياً على الأقل لتتمكن من التحويل بين المستودعات', AppTheme.accentGold);
      return;
    }

    final isDark = AppTheme.isDark;
    final surfaceColor = isDark ? AppTheme.darkSurface : Colors.white;
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;

    String selectedBarcode = '${_items.first['barcode']}';
    String fromWh = '${_warehouses.first['name']}';
    String toWh = '${_warehouses[1]['name']}';
    final qtyCtrl = TextEditingController(text: '1');
    final noteCtrl = TextEditingController();

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            backgroundColor: surfaceColor,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            title: Row(
              children: [
                const Icon(Icons.swap_horiz_rounded, color: AppTheme.accentGold),
                const SizedBox(width: 8),
                Text('تحويل بضاعة بين مستودعين', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.bold, color: titleColor)),
              ],
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<String>(
                    value: selectedBarcode,
                    isExpanded: true,
                    dropdownColor: surfaceColor,
                    decoration: const InputDecoration(labelText: 'الصنف'),
                    items: _items.map((it) {
                      return DropdownMenuItem<String>(
                        value: '${it['barcode']}',
                        child: Text('${it['name']} (الرصيد: ${it['qty']})', overflow: TextOverflow.ellipsis),
                      );
                    }).toList(),
                    onChanged: (v) => setDialogState(() => selectedBarcode = v ?? selectedBarcode),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    value: fromWh,
                    isExpanded: true,
                    dropdownColor: surfaceColor,
                    decoration: const InputDecoration(labelText: 'من مستودع'),
                    items: _warehouses.map((w) => DropdownMenuItem<String>(value: '${w['name']}', child: Text('${w['name']}'))).toList(),
                    onChanged: (v) => setDialogState(() => fromWh = v ?? fromWh),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    value: toWh,
                    isExpanded: true,
                    dropdownColor: surfaceColor,
                    decoration: const InputDecoration(labelText: 'إلى مستودع'),
                    items: _warehouses.map((w) => DropdownMenuItem<String>(value: '${w['name']}', child: Text('${w['name']}'))).toList(),
                    onChanged: (v) => setDialogState(() => toWh = v ?? toWh),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: qtyCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'الكمية المحوّلة'),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: noteCtrl,
                    decoration: const InputDecoration(labelText: 'ملاحظات (اختياري)'),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.white),
                onPressed: () async {
                  if (fromWh == toWh) {
                    _showMsg('اختر مستودعين مختلفين للتحويل', AppTheme.dangerRed);
                    return;
                  }
                  final qty = int.tryParse(qtyCtrl.text.trim()) ?? 0;
                  if (qty <= 0) return;
                  final item = _items.firstWhere((e) => '${e['barcode']}' == selectedBarcode);
                  final now = DateTime.now();
                  final db = await DbHelper.instance.database;
                  await db.insert('warehouse_transfers', {
                    'barcode': selectedBarcode,
                    'item_name': '${item['name']}',
                    'qty': qty,
                    'from_warehouse': fromWh,
                    'to_warehouse': toWh,
                    'note': noteCtrl.text.trim(),
                    'date': '${now.day}/${now.month}/${now.year}',
                  });
                  if (ctx.mounted) Navigator.pop(ctx);
                  await _initAndLoad();
                  _showMsg('تم تسجيل تحويل المخزون بنجاح', AppTheme.successGreen);
                },
                icon: const Icon(Icons.check_rounded, size: 17),
                label: const Text('اعتماد التحويل'),
              ),
            ],
          ),
        ),
      ),
    );
  }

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
                Text('المخازن والمستودعات والباركود التسلسلي', style: TextStyle(fontSize: isWide ? 20 : 17.5, fontWeight: FontWeight.w800, color: titleColor)),
                Text('عداد الباركود التسلسلي التالي: $_nextSerialCounter  •  توليد دفعات PDF • تحويل بين المستودعات', style: TextStyle(fontSize: 11.5, color: mutedColor)),
              ],
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(backgroundColor: AppTheme.accentGold, foregroundColor: AppTheme.sidebarBg, padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10)),
                  onPressed: () => _showSequentialBarcodeDialog(),
                  icon: const Icon(Icons.qr_code_2_rounded, size: 18),
                  label: const Text('توليد باركود تسلسلي', style: TextStyle(fontWeight: FontWeight.bold)),
                ),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10)),
                  onPressed: () => _showAddOrEditItemDialog(),
                  icon: const Icon(Icons.add_box_rounded, size: 18),
                  label: const Text('صنف جديد', style: TextStyle(fontWeight: FontWeight.bold)),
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
                _tabPill('المستودعات والتحويل (${_warehouses.length})', Icons.warehouse_rounded, 2, isDark),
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
              hintText: 'ابحث باسم الصنف أو الباركود التسلسلي...',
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
                      icon: Icon(Icons.qr_code_2_rounded, color: accentIcon, size: 19),
                      tooltip: 'توليد باركودات تسلسلية PDF لهذا الصنف',
                      onPressed: () => _showSequentialBarcodeDialog(item: it),
                    ),
                    IconButton(
                      constraints: const BoxConstraints(),
                      padding: const EdgeInsets.all(6),
                      icon: const Icon(Icons.fact_check_outlined, color: AppTheme.brightTeal, size: 19),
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

    return Column(
      children: [
        Container(
          width: double.infinity,
          padding: EdgeInsets.all(isWide ? 16 : 12),
          decoration: AppTheme.cardDecoration(dark: isDark),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  Text('المستودعات والفروع (${_warehouses.length})', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5, color: titleColor)),
                  Wrap(
                    spacing: 8,
                    children: [
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(foregroundColor: accentIcon, side: BorderSide(color: accentIcon)),
                        onPressed: _showTransferDialog,
                        icon: const Icon(Icons.swap_horiz_rounded, size: 17),
                        label: const Text('تحويل بضاعة'),
                      ),
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.white),
                        onPressed: _showAddWarehouseDialog,
                        icon: const Icon(Icons.add_rounded, size: 17),
                        label: const Text('مستودع جديد'),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 12),
              ..._warehouses.map((w) {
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
              }),
            ],
          ),
        ),
        if (_transfers.isNotEmpty) ...[
          const SizedBox(height: 14),
          Container(
            width: double.infinity,
            padding: EdgeInsets.all(isWide ? 16 : 12),
            decoration: AppTheme.cardDecoration(dark: isDark),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('سجل التحويلات بين المستودعات', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: titleColor)),
                const SizedBox(height: 10),
                ..._transfers.map((t) {
                  return Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                    decoration: BoxDecoration(color: innerBg, borderRadius: BorderRadius.circular(10), border: Border.all(color: borderColor)),
                    child: Row(
                      children: [
                        const Icon(Icons.swap_horiz_rounded, color: AppTheme.accentGold, size: 19),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('${t['item_name']}  (×${t['qty']})', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5, color: titleColor)),
                              Text('من: ${t['from_warehouse']}  ←  إلى: ${t['to_warehouse']}  •  ${t['date']}', style: TextStyle(fontSize: 10.5, color: mutedColor)),
                            ],
                          ),
                        ),
                      ],
                    ),
                  );
                }),
              ],
            ),
          ),
        ],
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
