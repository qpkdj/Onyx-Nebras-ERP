import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import '../../core/i18n/app_localizations.dart';
import '../../core/sync_engine/sync_engine.dart';
import '../permissions/staff_permissions_screen.dart';
import 'printer_config_service.dart';

class PrinterSettingsScreen extends StatefulWidget {
  final Map<String, dynamic> activationRecord;
  final StaffSession staffSession;
  final SyncEngine syncEngine;

  const PrinterSettingsScreen({
    super.key,
    required this.activationRecord,
    required this.staffSession,
    required this.syncEngine,
  });

  @override
  State<PrinterSettingsScreen> createState() => _PrinterSettingsScreenState();
}

class _PrinterSettingsScreenState extends State<PrinterSettingsScreen> {
  final _lc = LocaleController.instance;

  final _headerCtrl = TextEditingController();
  final _footerCtrl = TextEditingController();
  final _currencyCtrl = TextEditingController();
  final _labelWidthCtrl = TextEditingController();
  final _labelHeightCtrl = TextEditingController();

  PrinterSettings _settings = const PrinterSettings();
  List<Printer> _printers = [];
  bool _loading = true;
  bool _saving = false;
  bool _testing = false;

  String _t(String ar, String en) => _lc.isArabic ? ar : en;

  String get _companyName {
    final candidates = [
      widget.activationRecord['shop_name'],
      widget.activationRecord['business_name'],
      widget.activationRecord['company_name'],
      widget.activationRecord['customer_name'],
    ];
    for (final c in candidates) {
      final s = c?.toString().trim() ?? '';
      if (s.isNotEmpty) return s;
    }
    return _t('أونكس نبراس ERP', 'Onyx Nebras ERP');
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _headerCtrl.dispose();
    _footerCtrl.dispose();
    _currencyCtrl.dispose();
    _labelWidthCtrl.dispose();
    _labelHeightCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final loaded = await PrinterConfigService.loadSettings();
    final printers = await PrinterConfigService.listAvailablePrinters();

    _headerCtrl.text = loaded.receiptHeader;
    _footerCtrl.text = loaded.receiptFooter;
    _currencyCtrl.text = loaded.receiptCurrency;
    _labelWidthCtrl.text = loaded.labelWidthMm.toStringAsFixed(0);
    _labelHeightCtrl.text = loaded.labelHeightMm.toStringAsFixed(0);

    if (!mounted) return;
    setState(() {
      _settings = loaded;
      _printers = printers;
      _loading = false;
    });
  }

  PrinterSettings _collectCurrentSettings() {
    final lw = (double.tryParse(_labelWidthCtrl.text.trim()) ?? 50.0)
        .clamp(25.0, 110.0);
    final lh = (double.tryParse(_labelHeightCtrl.text.trim()) ?? 25.0)
        .clamp(15.0, 100.0);
    return _settings.copyWith(
      receiptHeader: _headerCtrl.text.trim(),
      receiptFooter: _footerCtrl.text.trim(),
      receiptCurrency: _currencyCtrl.text.trim(),
      labelWidthMm: lw,
      labelHeightMm: lh,
    );
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final updated = _collectCurrentSettings();
      await PrinterConfigService.saveSettings(updated);
      setState(() => _settings = updated);
      _showMsg(_t('تم حفظ إعدادات الطابعات بنجاح', 'Printer settings saved'));
    } catch (e) {
      _showMsg(_t('تعذر الحفظ: $e', 'Save failed: $e'), isError: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _testReceipt() async {
    setState(() => _testing = true);
    try {
      final current = _collectCurrentSettings();
      final payload = ReceiptPrintPayload(
        companyName: _companyName,
        branchName: _t('الفرع الرئيسي', 'Main Branch'),
        invoiceId: 'TEST-1001',
        invoiceDate: DateTime.now().toString().substring(0, 16),
        invoiceTypeLabel: _t('فاتورة تجريبية', 'Test Receipt'),
        paymentMethodLabel: _t('كاش', 'Cash'),
        partnerName: _t('عميل نقدي', 'Walk-in Customer'),
        totalAmount: 1550.0,
        isArabic: _lc.isArabic,
        lines: [
          ReceiptLineData(
            name: _t('صنف تجريبي 1', 'Demo Item 1'),
            qty: 2,
            unitPrice: 500,
            lineTotal: 1000,
          ),
          ReceiptLineData(
            name: _t('صنف تجريبي 2', 'Demo Item 2'),
            qty: 1,
            unitPrice: 550,
            lineTotal: 550,
          ),
        ],
      );
      final arabicOk = await PrinterConfigService.printThermalReceipt(
        payload,
        settingsOverride: current,
      );
      if (!arabicOk && _lc.isArabic) {
        _showMsg(
          _t(
            'لم يُعثر على خط عربي — أضف Cairo-Regular.ttf في assets/fonts',
            'Arabic font not found; add Cairo-Regular.ttf under assets/fonts',
          ),
          isError: true,
        );
      }
    } catch (e) {
      _showMsg(_t('تعذر اختبار الطباعة: $e', 'Test failed: $e'), isError: true);
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  Future<void> _testBarcodeLabel() async {
    setState(() => _testing = true);
    try {
      final current = _collectCurrentSettings();
      final ok = await PrinterConfigService.printBarcodeLabels(
        items: [
          BarcodeLabelItem(
            id: 'demo',
            name: _t('صنف تجريبي', 'Demo Item'),
            barcode: '2001234567893',
            price: 1250.0,
            expiryDate: '2027-06-30',
            copies: current.barcodeColumns,
          ),
        ],
        settings: current,
        companyName: _companyName,
        isArabic: _lc.isArabic,
      );
      if (!ok && _lc.isArabic) {
        _showMsg(
          _t(
            'لم يُعثر على خط عربي — أضف Cairo-Regular.ttf في assets/fonts',
            'Arabic font not found; add Cairo-Regular.ttf under assets/fonts',
          ),
          isError: true,
        );
      }
    } catch (e) {
      _showMsg(_t('تعذر طباعة الملصق: $e', 'Label test failed: $e'),
          isError: true);
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  void _applyLabelPreset(int w, int h) {
    _labelWidthCtrl.text = '$w';
    _labelHeightCtrl.text = '$h';
    setState(() {
      _settings = _settings.copyWith(
        labelWidthMm: w.toDouble(),
        labelHeightMm: h.toDouble(),
      );
    });
  }

  void _showMsg(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(msg, textDirection: _lc.direction),
          backgroundColor:
              isError ? Colors.red.shade700 : Colors.teal.shade700,
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  Widget _sectionCard({
    required String title,
    required IconData icon,
    required Color accent,
    required List<Widget> children,
  }) {
    return Card(
      color: const Color(0xFF18222C),
      margin: const EdgeInsets.only(bottom: 14),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: accent.withValues(alpha: 0.25)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, color: accent, size: 22),
                const SizedBox(width: 8),
                Text(
                  title,
                  style: TextStyle(
                    color: accent,
                    fontWeight: FontWeight.bold,
                    fontSize: 15,
                  ),
                ),
              ],
            ),
            const Divider(color: Colors.white12, height: 22),
            ...children,
          ],
        ),
      ),
    );
  }

  Widget _printerDropdown({
    required String label,
    required String selectedUrl,
    required ValueChanged<Printer?> onSelected,
  }) {
    if (!PrinterConfigService.isDesktopPrintPlatform) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: const Color(0xFF101820),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(
          _t(
            'على Android يتم اختيار الطابعة (Bluetooth / Wi-Fi / USB) مباشرة عبر نافذة الطباعة الخاصة بالنظام.',
            'On Android, select your Bluetooth/Wi-Fi/USB printer through the system print dialog.',
          ),
          style: const TextStyle(color: Colors.white70, fontSize: 12),
        ),
      );
    }

    final validUrl = _printers.any((p) => p.url == selectedUrl)
        ? selectedUrl
        : '';

    return DropdownButtonFormField<String>(
      value: validUrl,
      isExpanded: true,
      dropdownColor: const Color(0xFF18222C),
      style: const TextStyle(color: Colors.white, fontSize: 13),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: const TextStyle(color: Colors.white60, fontSize: 12),
        filled: true,
        fillColor: const Color(0xFF101820),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide.none,
        ),
      ),
      items: [
        DropdownMenuItem(
          value: '',
          child: Text(_t('اسألني عند كل طباعة (معاينة)',
              'Ask every time (Preview)')),
        ),
        ..._printers.map(
          (pr) => DropdownMenuItem(
            value: pr.url,
            child: Text(
              pr.isDefault
                  ? '${pr.name} (${_t("الافتراضية", "Default")})'
                  : pr.name,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
      ],
      onChanged: (url) {
        if (url == null || url.isEmpty) {
          onSelected(null);
          return;
        }
        final match = _printers.firstWhere((p) => p.url == url);
        onSelected(match);
      },
    );
  }

  InputDecoration _inputDeco(String label) => InputDecoration(
        labelText: label,
        labelStyle: const TextStyle(color: Colors.white60, fontSize: 12),
        filled: true,
        fillColor: const Color(0xFF101820),
        isDense: true,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide.none,
        ),
      );

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Locale>(
      valueListenable: _lc.locale,
      builder: (context, _, __) {
        return Directionality(
          textDirection: _lc.direction,
          child: Scaffold(
            backgroundColor: const Color(0xFF101820),
            appBar: AppBar(
              backgroundColor: const Color(0xFF18222C),
              title: Text(
                _t('إعدادات الطابعات الحرارية والباركود',
                    'Thermal & Barcode Printers'),
                style: const TextStyle(fontSize: 16),
              ),
              actions: [
                IconButton(
                  tooltip: _t('تحديث قائمة الطابعات', 'Refresh Printers'),
                  onPressed: _load,
                  icon: const Icon(Icons.refresh, color: Colors.cyanAccent),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.amber.shade700,
                      foregroundColor: Colors.black,
                    ),
                    onPressed: _saving ? null : _save,
                    icon: const Icon(Icons.save_rounded, size: 18),
                    label: Text(_t('حفظ', 'Save')),
                  ),
                ),
              ],
            ),
            body: _loading
                ? const Center(
                    child: CircularProgressIndicator(color: Colors.amber),
                  )
                : ListView(
                    padding: const EdgeInsets.all(14),
                    children: [
                      _sectionCard(
                        title: _t('طابعة الفواتير الحرارية (POS)',
                            'Thermal Receipt Printer'),
                        icon: Icons.receipt_long_rounded,
                        accent: Colors.amberAccent,
                        children: [
                          _printerDropdown(
                            label: _t('الطابعة الافتراضية للفواتير',
                                'Default Receipt Printer'),
                            selectedUrl: _settings.receiptPrinterUrl,
                            onSelected: (pr) => setState(() {
                              _settings = _settings.copyWith(
                                receiptPrinterName: pr?.name ?? '',
                                receiptPrinterUrl: pr?.url ?? '',
                              );
                            }),
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 10,
                            runSpacing: 10,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(_t('مقاس الورق: ', 'Paper: '),
                                      style: const TextStyle(
                                          color: Colors.white70)),
                                  ChoiceChip(
                                    label: const Text('80mm'),
                                    selected: _settings.receiptPaperMm == 80,
                                    selectedColor: Colors.amber.shade700,
                                    onSelected: (_) => setState(() => _settings =
                                        _settings.copyWith(receiptPaperMm: 80)),
                                  ),
                                  const SizedBox(width: 6),
                                  ChoiceChip(
                                    label: const Text('58mm'),
                                    selected: _settings.receiptPaperMm == 58,
                                    selectedColor: Colors.amber.shade700,
                                    onSelected: (_) => setState(() => _settings =
                                        _settings.copyWith(receiptPaperMm: 58)),
                                  ),
                                ],
                              ),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(_t('النسخ: ', 'Copies: '),
                                      style: const TextStyle(
                                          color: Colors.white70)),
                                  IconButton(
                                    onPressed: _settings.receiptCopies > 1
                                        ? () => setState(() => _settings =
                                            _settings.copyWith(
                                                receiptCopies:
                                                    _settings.receiptCopies -
                                                        1))
                                        : null,
                                    icon: const Icon(Icons.remove_circle_outline,
                                        color: Colors.white70),
                                  ),
                                  Text('${_settings.receiptCopies}',
                                      style: const TextStyle(
                                          color: Colors.amberAccent,
                                          fontWeight: FontWeight.bold)),
                                  IconButton(
                                    onPressed: _settings.receiptCopies < 5
                                        ? () => setState(() => _settings =
                                            _settings.copyWith(
                                                receiptCopies:
                                                    _settings.receiptCopies +
                                                        1))
                                        : null,
                                    icon: const Icon(Icons.add_circle_outline,
                                        color: Colors.white70),
                                  ),
                                ],
                              ),
                            ],
                          ),
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            activeColor: Colors.amber,
                            title: Text(
                              _t('طباعة تلقائية بعد حفظ فاتورة البيع',
                                  'Auto-print receipt on sale save'),
                              style: const TextStyle(
                                  color: Colors.white, fontSize: 13.5),
                            ),
                            value: _settings.autoPrintReceipt,
                            onChanged: (v) => setState(() => _settings =
                                _settings.copyWith(autoPrintReceipt: v)),
                          ),
                          const SizedBox(height: 8),
                          TextField(
                            controller: _currencyCtrl,
                            style: const TextStyle(color: Colors.white),
                            decoration: _inputDeco(
                              _t('رمز العملة على الفاتورة والملصق (مثال: ر.ي / SAR)',
                                  'Currency Symbol (e.g. YER / USD)'),
                            ),
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            controller: _headerCtrl,
                            style: const TextStyle(color: Colors.white),
                            decoration: _inputDeco(
                              _t('ترويسة إضافية (الهاتف / العنوان / الرقم الضريبي)',
                                  'Header Text (Phone / Address / Tax ID)'),
                            ),
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            controller: _footerCtrl,
                            style: const TextStyle(color: Colors.white),
                            decoration: _inputDeco(
                              _t('رسالة أسفل الفاتورة', 'Footer Message'),
                            ),
                          ),
                          const SizedBox(height: 12),
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.amberAccent,
                              side: const BorderSide(color: Colors.amber),
                            ),
                            onPressed: _testing ? null : _testReceipt,
                            icon: const Icon(Icons.print_rounded, size: 18),
                            label: Text(_t('طباعة فاتورة تجريبية',
                                'Print Test Receipt')),
                          ),
                        ],
                      ),
                      _sectionCard(
                        title: _t('طابعة ملصقات الباركود (Label Printer)',
                            'Barcode Label Printer'),
                        icon: Icons.qr_code_2_rounded,
                        accent: Colors.tealAccent,
                        children: [
                          _printerDropdown(
                            label: _t('طابعة ملصقات الباركود',
                                'Default Label Printer'),
                            selectedUrl: _settings.barcodePrinterUrl,
                            onSelected: (pr) => setState(() {
                              _settings = _settings.copyWith(
                                barcodePrinterName: pr?.name ?? '',
                                barcodePrinterUrl: pr?.url ?? '',
                              );
                            }),
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(_t('مقاسات جاهزة: ', 'Presets: '),
                                  style:
                                      const TextStyle(color: Colors.white70)),
                              ActionChip(
                                backgroundColor: const Color(0xFF1E2B37),
                                label: const Text('50×25 mm',
                                    style: TextStyle(color: Colors.white)),
                                onPressed: () => _applyLabelPreset(50, 25),
                              ),
                              ActionChip(
                                backgroundColor: const Color(0xFF1E2B37),
                                label: const Text('40×30 mm',
                                    style: TextStyle(color: Colors.white)),
                                onPressed: () => _applyLabelPreset(40, 30),
                              ),
                              ActionChip(
                                backgroundColor: const Color(0xFF1E2B37),
                                label: const Text('38×25 mm',
                                    style: TextStyle(color: Colors.white)),
                                onPressed: () => _applyLabelPreset(38, 25),
                              ),
                              ActionChip(
                                backgroundColor: const Color(0xFF1E2B37),
                                label: const Text('58×40 mm',
                                    style: TextStyle(color: Colors.white)),
                                onPressed: () => _applyLabelPreset(58, 40),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: _labelWidthCtrl,
                                  keyboardType: TextInputType.number,
                                  style: const TextStyle(color: Colors.white),
                                  decoration: _inputDeco(
                                    _t('عرض الملصق (مم)', 'Width (mm)'),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: TextField(
                                  controller: _labelHeightCtrl,
                                  keyboardType: TextInputType.number,
                                  style: const TextStyle(color: Colors.white),
                                  decoration: _inputDeco(
                                    _t('ارتفاع الملصق (مم)', 'Height (mm)'),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 12,
                            runSpacing: 8,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(_t('نوع الرمز: ', 'Symbology: '),
                                      style: const TextStyle(
                                          color: Colors.white70)),
                                  for (final sym in [
                                    ('code128', 'Code 128'),
                                    ('ean13', 'EAN-13'),
                                    ('qr', 'QR'),
                                  ])
                                    Padding(
                                      padding: const EdgeInsets.only(left: 5),
                                      child: ChoiceChip(
                                        label: Text(sym.$2),
                                        selected:
                                            _settings.barcodeSymbology ==
                                                sym.$1,
                                        selectedColor: Colors.teal.shade400,
                                        onSelected: (_) => setState(() =>
                                            _settings = _settings.copyWith(
                                                barcodeSymbology: sym.$1)),
                                      ),
                                    ),
                                ],
                              ),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(_t('أعمدة بالصف: ', 'Columns: '),
                                      style: const TextStyle(
                                          color: Colors.white70)),
                                  for (final col in [1, 2, 3])
                                    Padding(
                                      padding: const EdgeInsets.only(left: 5),
                                      child: ChoiceChip(
                                        label: Text('$col'),
                                        selected:
                                            _settings.barcodeColumns == col,
                                        selectedColor: Colors.teal.shade400,
                                        onSelected: (_) => setState(() =>
                                            _settings = _settings.copyWith(
                                                barcodeColumns: col)),
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          CheckboxListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            activeColor: Colors.tealAccent,
                            title: Text(_t('إظهار اسم النشاط التجاري',
                                'Show Company Name'),
                                style: const TextStyle(color: Colors.white)),
                            value: _settings.barcodeShowCompany,
                            onChanged: (v) => setState(() => _settings =
                                _settings.copyWith(
                                    barcodeShowCompany: v ?? true)),
                          ),
                          CheckboxListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            activeColor: Colors.tealAccent,
                            title: Text(_t('إظهار اسم الصنف', 'Show Item Name'),
                                style: const TextStyle(color: Colors.white)),
                            value: _settings.barcodeShowName,
                            onChanged: (v) => setState(() => _settings =
                                _settings.copyWith(barcodeShowName: v ?? true)),
                          ),
                          CheckboxListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            activeColor: Colors.tealAccent,
                            title: Text(_t('إظهار سعر البيع', 'Show Price'),
                                style: const TextStyle(color: Colors.white)),
                            value: _settings.barcodeShowPrice,
                            onChanged: (v) => setState(() => _settings =
                                _settings.copyWith(
                                    barcodeShowPrice: v ?? true)),
                          ),
                          CheckboxListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            activeColor: Colors.tealAccent,
                            title: Text(_t('إظهار الرقم تحت الباركود',
                                'Show Human-Readable Code'),
                                style: const TextStyle(color: Colors.white)),
                            value: _settings.barcodeShowCodeText,
                            onChanged: (v) => setState(() => _settings =
                                _settings.copyWith(
                                    barcodeShowCodeText: v ?? true)),
                          ),
                          CheckboxListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            activeColor: Colors.tealAccent,
                            title: Text(_t('إظهار تاريخ الانتهاء (إن وجد)',
                                'Show Expiry Date (if available)'),
                                style: const TextStyle(color: Colors.white)),
                            value: _settings.barcodeShowExpiry,
                            onChanged: (v) => setState(() => _settings =
                                _settings.copyWith(
                                    barcodeShowExpiry: v ?? false)),
                          ),
                          const SizedBox(height: 10),
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.tealAccent,
                              side: const BorderSide(color: Colors.tealAccent),
                            ),
                            onPressed: _testing ? null : _testBarcodeLabel,
                            icon: const Icon(Icons.label_outline_rounded,
                                size: 18),
                            label: Text(_t('طباعة ملصق تجريبي',
                                'Print Test Label')),
                          ),
                        ],
                      ),
                    ],
                  ),
          ),
        );
      },
    );
  }
}
