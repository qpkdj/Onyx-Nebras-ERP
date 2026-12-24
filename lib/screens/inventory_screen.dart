import 'package:flutter/material.dart';
import 'package:barcode_widget/barcode_widget.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import '../theme/app_theme.dart';
import '../database/db_helper.dart';
import '../widgets/scanner_dialog.dart';

class InventoryScreen extends StatefulWidget {
  const InventoryScreen({super.key});

  @override
  State<InventoryScreen> createState() => _InventoryScreenState();
}

class _InventoryScreenState extends State<InventoryScreen> {
  List _items = [];
  String _searchQuery = '';
  int _filterMode = 0;
  final _searchCtrl = TextEditingController();
  final stt.SpeechToText _speech = stt.SpeechToText();
  bool _isListening = false;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    final data = await DbHelper.instance.getItems();
    if (mounted) setState(() => _items = data);
  }

  Future<void> _toggleVoiceSearch() async {
    if (_isListening) {
      await _speech.stop();
      setState(() => _isListening = false);
      return;
    }
    final available = await _speech.initialize();
    if (!available) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('الميكروفون غير متاح أو لم يتم منح الإذن')),
        );
      }
      return;
    }
    setState(() => _isListening = true);
    _speech.listen(
      localeId: 'ar_SA',
      onResult: (res) {
        if (!mounted) return;
        setState(() {
          _searchCtrl.text = res.recognizedWords;
          _searchQuery = res.recognizedWords.trim();
        });
      },
    );
  }

  Future<void> _openScannerForSearch() async {
    final code = await showDialog<String>(
      context: context,
      builder: (_) => const BarcodeScannerDialog(),
    );
    if (code != null && mounted) {
      setState(() {
        _searchCtrl.text = code;
        _searchQuery = code;
      });
    }
  }

  void _showBarcodeDialog(String code, String name, double price, int qty) {
    final isDark = AppTheme.isDark;
    showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: isDark ? AppTheme.darkSurface : Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          title: Text(
            name,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.bold,
              color: isDark ? AppTheme.darkTextPrimary : AppTheme.textDark,
            ),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppTheme.borderLight),
                ),
                child: Column(
                  children: [
                    BarcodeWidget(
                      barcode: Barcode.code128(),
                      data: code,
                      width: 220,
                      height: 82,
                    ),
                    const SizedBox(height: 10),
                    Text('\$${price.toStringAsFixed(2)}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: AppTheme.primaryTeal)),
                    const SizedBox(height: 4),
                    Text('الرصيد المتاح: $qty', style: const TextStyle(fontSize: 12, color: AppTheme.textMuted)),
                  ],
                ),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق')),
          ],
        ),
      ),
    );
  }

  void _showAddItemDialog() async {
    final nextCode = await DbHelper.instance.generateNextSequentialCode(prefix: 'ONX');
    if (!mounted) return;

    final isDark = AppTheme.isDark;
    final barcodeCtrl = TextEditingController(text: nextCode);
    final nameCtrl = TextEditingController();
    final qtyCtrl = TextEditingController(text: '10');
    final priceCtrl = TextEditingController();

    showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: isDark ? AppTheme.darkSurface : Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          title: Row(
            children: [
              Icon(Icons.add_box_rounded, color: isDark ? AppTheme.lightGold : AppTheme.primaryTeal),
              const SizedBox(width: 8),
              Text(
                'إضافة صنف جديد (تسلسلي تلقائي)',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                  color: isDark ? AppTheme.darkTextPrimary : AppTheme.textDark,
                ),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: barcodeCtrl,
                decoration: InputDecoration(
                  labelText: 'الباركود / الرقم التسلسلي',
                  prefixIcon: const Icon(Icons.qr_code_rounded),
                  suffixIcon: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        icon: const Icon(Icons.auto_awesome_rounded, color: AppTheme.accentGold),
                        tooltip: 'توليد رقم تسلسلي جديد',
                        onPressed: () async {
                          final code = await DbHelper.instance.generateNextSequentialCode(prefix: 'ONX');
                          barcodeCtrl.text = code;
                        },
                      ),
                      IconButton(
                        icon: Icon(Icons.qr_code_scanner_rounded, color: isDark ? AppTheme.lightGold : AppTheme.primaryTeal),
                        tooltip: 'مسح بالكاميرا',
                        onPressed: () async {
                          final code = await showDialog<String>(
                            context: ctx,
                            builder: (_) => const BarcodeScannerDialog(),
                          );
                          if (code != null) barcodeCtrl.text = code;
                        },
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'اسم الصنف', prefixIcon: Icon(Icons.inventory_2_outlined))),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(child: TextField(controller: qtyCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'الكمية'))),
                  const SizedBox(width: 10),
                  Expanded(child: TextField(controller: priceCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'سعر البيع'))),
                ],
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.white),
              onPressed: () async {
                if (barcodeCtrl.text.trim().isEmpty || nameCtrl.text.trim().isEmpty) return;
                await DbHelper.instance.insertItem({
                  'barcode': barcodeCtrl.text.trim(),
                  'name': nameCtrl.text.trim(),
                  'qty': int.tryParse(qtyCtrl.text.trim()) ?? 0,
                  'price': double.tryParse(priceCtrl.text.trim()) ?? 0.0,
                });
                if (ctx.mounted) Navigator.pop(ctx);
                _loadData();
              },
              icon: const Icon(Icons.save_rounded, size: 16),
              label: const Text('حفظ الصنف'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDark;
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final accentIcon = isDark ? AppTheme.lightGold : AppTheme.primaryTeal;

    int totalUnits = 0;
    double totalValue = 0;
    int lowCount = 0;

    for (final it in _items) {
      final q = (it['qty'] as num?)?.toInt() ?? 0;
      final p = (it['price'] as num?)?.toDouble() ?? 0.0;
      totalUnits += q;
      totalValue += q * p;
      if (q <= 15) lowCount++;
    }

    final filtered = _items.where((it) {
      final q = (it['qty'] as num?)?.toInt() ?? 0;
      if (_filterMode == 1 && q > 15) return false;
      if (_filterMode == 2 && q <= 15) return false;
      if (_searchQuery.isEmpty) return true;
      final s = _searchQuery.toLowerCase();
      return '${it['name']}'.toLowerCase().contains(s) \vert{}\vert{} '${it['barcode']}'.toLowerCase().contains(s);
    }).toList();

    final isWide = MediaQuery.of(context).size.width >= 900;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('المخازن والباركود', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: titleColor)),
                Text('بحث صوتي • مسح بالكاميرا • توليد أرقام تسلسلية بالترتيب', style: TextStyle(fontSize: 12, color: mutedColor)),
              ],
            ),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12)),
              onPressed: _showAddItemDialog,
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('صنف جديد', style: TextStyle(fontWeight: FontWeight.bold)),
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
          childAspectRatio: isWide ? 2.1 : 1.7,
          children: [
            _statCard('إجمالي الأصناف', '${_items.length}', Icons.category_rounded, AppTheme.primaryTeal, isDark),
            _statCard('إجمالي الوحدات', '$totalUnits', Icons.inventory_2_rounded, AppTheme.brightTeal, isDark),
            _statCard('قيمة المخزون', '\$${totalValue.toStringAsFixed(0)}', Icons.monetization_on_rounded, AppTheme.accentGold, isDark),
            _statCard('قريب النفاد', '$lowCount', Icons.warning_amber_rounded, lowCount > 0 ? AppTheme.dangerRed : AppTheme.successGreen, isDark),
          ],
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: AppTheme.cardDecoration(dark: isDark),
          child: Column(
            children: [
              TextField(
                controller: _searchCtrl,
                decoration: InputDecoration(
                  hintText: 'ابحث بالاسم، بالصوت، أو امسح الباركود...',
                  prefixIcon: Icon(Icons.search_rounded, color: accentIcon),
                  suffixIcon: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        icon: Icon(_isListening ? Icons.mic_rounded : Icons.mic_none_rounded, color: _isListening ? AppTheme.dangerRed : accentIcon),
                        tooltip: 'بحث صوتي بالميكروفون',
                        onPressed: _toggleVoiceSearch,
                      ),
                      IconButton(
                        icon: Icon(Icons.qr_code_scanner_rounded, color: accentIcon),
                        tooltip: 'مسح الباركود بالكاميرا',
                        onPressed: _openScannerForSearch,
                      ),
                    ],
                  ),
                ),
                onChanged: (v) => setState(() => _searchQuery = v.trim()),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  _filterChip('الكل (${_items.length})', 0, AppTheme.primaryTeal, isDark),
                  const SizedBox(width: 8),
                  _filterChip('قريب النفاد ($lowCount)', 1, AppTheme.dangerRed, isDark),
                  const SizedBox(width: 8),
                  _filterChip('متوفر (${_items.length - lowCount})', 2, AppTheme.successGreen, isDark),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        if (filtered.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(36),
            decoration: AppTheme.cardDecoration(dark: isDark),
            child: Center(child: Text('لا توجد أصناف مطابقة للبحث الحالي', style: TextStyle(color: mutedColor))),
          )
        else
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: isWide ? 3 : 1,
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              childAspectRatio: isWide ? 1.9 : 2.6,
            ),
            itemCount: filtered.length,
            itemBuilder: (context, index) {
              final item = filtered[index];
              final code = '${item['barcode']}';
              final name = '${item['name']}';
              final qty = (item['qty'] as num?)?.toInt() ?? 0;
              final price = (item['price'] as num?)?.toDouble() ?? 0.0;
              final isLow = qty <= 15;
              final statusColor = isLow ? AppTheme.dangerRed : AppTheme.successGreen;

              return Container(
                padding: const EdgeInsets.all(14),
                decoration: AppTheme.cardDecoration(dark: isDark),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: AppTheme.primaryTeal.withOpacity(isDark ? 0.25 : 0.1),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(Icons.inventory_2_rounded, color: accentIcon, size: 20),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: titleColor)),
                              Text('باركود: $code', style: TextStyle(fontSize: 11, color: mutedColor)),
                            ],
                          ),
                        ),
                        IconButton(
                          icon: Icon(Icons.qr_code_2_rounded, color: accentIcon),
                          tooltip: 'عرض ملصق الباركود',
                          onPressed: () => _showBarcodeDialog(code, name, price, qty),
                        ),
                      ],
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(color: statusColor.withOpacity(isDark ? 0.22 : 0.12), borderRadius: BorderRadius.circular(8)),
                          child: Text(isLow ? 'قريب النفاد: $qty' : 'متوفر: $qty', style: TextStyle(color: statusColor, fontSize: 11, fontWeight: FontWeight.bold)),
                        ),
                        Text('\$${price.toStringAsFixed(2)}', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: accentIcon)),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
      ],
    );
  }

  Widget _statCard(String title, String value, IconData icon, Color color, bool isDark) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: color.withOpacity(isDark ? 0.22 : 0.12), borderRadius: BorderRadius.circular(12)),
            child: Icon(icon, color: color, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(title, style: TextStyle(fontSize: 11, color: mutedColor, fontWeight: FontWeight.bold), overflow: TextOverflow.ellipsis),
                Text(value, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: titleColor)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _filterChip(String label, int index, Color color, bool isDark) {
    final active = _filterMode == index;
    return InkWell(
      onTap: () => setState(() => _filterMode = index),
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: active ? color : (isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: active ? color : (isDark ? AppTheme.darkBorder : AppTheme.borderLight)),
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
