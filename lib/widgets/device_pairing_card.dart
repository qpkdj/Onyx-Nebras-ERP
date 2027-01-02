import 'dart:io' show Platform;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../services/currency_service.dart';
import '../services/owner_sync_service.dart';
import '../theme/app_theme.dart';
import 'owner_qr_scanner_screen.dart';

Color _tint(Color color, double opacity) {
  final alpha = (opacity * 255).round().clamp(0, 255);
  return color.withAlpha(alpha);
}

class DevicePairingCard extends StatefulWidget {
  final String companyName;
  final String? supabaseUrl;
  final String? supabaseAnonKey;

  const DevicePairingCard({
    super.key,
    this.companyName = '',
    this.supabaseUrl,
    this.supabaseAnonKey,
  });

  @override
  State<DevicePairingCard> createState() => _DevicePairingCardState();
}

class _DevicePairingCardState extends State<DevicePairingCard> {
  static const List<int> _intervalOptions = [1, 3, 5, 10, 15, 30, 60];
  static const String _envSupabaseUrl = String.fromEnvironment('SUPABASE_URL');
  static const String _envSupabaseAnonKey = String.fromEnvironment(
    'SUPABASE_ANON_KEY',
  );

  final _viewerPayloadCtrl = TextEditingController();
  final _deviceLabelCtrl = TextEditingController();

  OwnerSyncConfig _config = const OwnerSyncConfig();
  OwnerJsonList _pairedDevices = [];
  bool _loading = true;
  bool _busy = false;
  bool _showFullToken = false;

  String _lastQrPayload = '';
  Uint8List? _qrPngBytes;
  bool _renderingQr = false;
  String _qrError = '';

  String get _cleanUrl {
    final passed = (widget.supabaseUrl ?? '').trim();
    return passed.isNotEmpty ? passed : _envSupabaseUrl.trim();
  }

  String get _cleanAnonKey {
    final passed = (widget.supabaseAnonKey ?? '').trim();
    return passed.isNotEmpty ? passed : _envSupabaseAnonKey.trim();
  }

  bool get _hasSupabaseConfig => _cleanUrl.isNotEmpty && _cleanAnonKey.isNotEmpty;

  bool get _supportsCameraScan =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  @override
  void initState() {
    super.initState();
    _loadState();
  }

  @override
  void didUpdateWidget(covariant DevicePairingCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.companyName != widget.companyName &&
        _config.isHost &&
        _config.isConfigured) {
      _refreshQrPreview(_config);
    }
  }

  @override
  void dispose() {
    _viewerPayloadCtrl.dispose();
    _deviceLabelCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadState() async {
    try {
      final cfg = await OwnerSyncService.instance.loadConfig();
      final devices = await OwnerSyncService.instance.listPairedDevices();
      if (!mounted) return;
      setState(() {
        _config = cfg;
        _pairedDevices = devices;
        _loading = false;
      });
      if (cfg.isHost && cfg.isConfigured) {
        await _refreshQrPreview(cfg);
      } else {
        setState(() {
          _lastQrPayload = '';
          _qrPngBytes = null;
          _qrError = '';
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      _showSnack('تعذر تحميل إعدادات الربط الخارجي: $e', isError: true);
    }
  }

  Future<void> _refreshQrPreview(OwnerSyncConfig cfg) async {
    if (!cfg.isConfigured) return;
    final payload = OwnerSyncService.instance.buildPairingPayload(
      cfg,
      companyNameOverride: widget.companyName.trim().isNotEmpty
          ? widget.companyName.trim()
          : cfg.companyName,
    );
    if (payload == _lastQrPayload && _qrPngBytes != null) return;

    setState(() {
      _renderingQr = true;
      _qrError = '';
      _lastQrPayload = payload;
    });

    try {
      final doc = pw.Document();
      doc.addPage(
        pw.Page(
          pageFormat: const PdfPageFormat(260, 260, marginAll: 16),
          build: (pw.Context ctx) => pw.Center(
            child: pw.BarcodeWidget(
              barcode: pw.Barcode.qrCode(),
              data: payload,
              width: 228,
              height: 228,
              drawText: false,
            ),
          ),
        ),
      );
      final pdfBytes = await doc.save();
      Uint8List? pngBytes;
      await for (final raster
          in Printing.raster(pdfBytes, pages: const [0], dpi: 180)) {
        pngBytes = await raster.toPng();
        break;
      }

      if (!mounted) return;
      setState(() {
        _qrPngBytes = pngBytes;
        _renderingQr = false;
        _qrError = pngBytes == null ? 'تعذر تحويل رمز QR إلى صورة.' : '';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _qrPngBytes = null;
        _renderingQr = false;
        _qrError = 'تعذر توليد صورة QR محلياً — يمكنك نسخ نص الربط مباشرةً.';
      });
    }
  }

  Future<void> _enableHostMode() async {
    setState(() => _busy = true);
    try {
      final cfg = await OwnerSyncService.instance.enableHostMode(
        companyName: widget.companyName.trim().isNotEmpty
            ? widget.companyName.trim()
            : null,
        currency: CurrencyService.instance.code,
        autoPushEnabled: _config.autoPushEnabled,
        intervalMinutes:
            _config.intervalMinutes <= 0 ? 5 : _config.intervalMinutes,
      );

      if (_hasSupabaseConfig && cfg.autoPushEnabled) {
        await OwnerSyncService.instance.startAutoPushIfEnabled(
          supabaseUrl: _cleanUrl,
          supabaseAnonKey: _cleanAnonKey,
          pushImmediately: false,
        );
      }

      final devices = await OwnerSyncService.instance.listPairedDevices();
      if (!mounted) return;
      setState(() {
        _config = cfg;
        _pairedDevices = devices;
        _busy = false;
      });
      await _refreshQrPreview(cfg);
      _showSnack('تم تفعيل هذا الجهاز كـ "جهاز المتجر المرسل".');
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      _showSnack('تعذر تفعيل وضع المرسل: $e', isError: true);
    }
  }

  Future<void> _regenerateCredentials() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('تجديد مفتاح الربط'),
          content: const Text(
            'سيتم إنشاء معرّف متجر ومفتاح أمان جديدَين، ولن تعمل أجهزة المراقبة السابقة حتى تقترن بالرمز الجديد. هل تريد المتابعة؟',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('إلغاء'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.dangerRed,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('تجديد الرمز'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    try {
      final cfg = await OwnerSyncService.instance.regeneratePairingCredentials(
        companyName: widget.companyName.trim().isNotEmpty
            ? widget.companyName.trim()
            : null,
      );
      if (_hasSupabaseConfig && cfg.autoPushEnabled) {
        await OwnerSyncService.instance.startAutoPushIfEnabled(
          supabaseUrl: _cleanUrl,
          supabaseAnonKey: _cleanAnonKey,
          pushImmediately: false,
        );
      }
      final devices = await OwnerSyncService.instance.listPairedDevices();
      if (!mounted) return;
      setState(() {
        _config = cfg;
        _pairedDevices = devices;
        _busy = false;
      });
      await _refreshQrPreview(cfg);
      _showSnack('تم توليد رمز اقتران جديد بنجاح.');
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      _showSnack('تعذر تجديد الرمز: $e', isError: true);
    }
  }

  Future<void> _updateAutoPushSettings({
    bool? autoPushEnabled,
    int? intervalMinutes,
  }) async {
    final next = _config.copyWith(
      autoPushEnabled: autoPushEnabled ?? _config.autoPushEnabled,
      intervalMinutes: intervalMinutes ?? _config.intervalMinutes,
    );
    setState(() => _config = next);
    final saved = await OwnerSyncService.instance.saveConfig(next);
    if (_hasSupabaseConfig &&
        saved.enabled &&
        saved.isHost &&
        saved.autoPushEnabled) {
      await OwnerSyncService.instance.startAutoPushIfEnabled(
        supabaseUrl: _cleanUrl,
        supabaseAnonKey: _cleanAnonKey,
        pushImmediately: false,
      );
    } else {
      OwnerSyncService.instance.stopAutoPushTimer();
    }
    if (!mounted) return;
    setState(() => _config = saved);
  }

  Future<void> _pushNow() async {
    if (!_hasSupabaseConfig) {
      _showSnack(
        'إعدادات سيرفر Supabase غير ممرّرة في هذه النسخة (تأكد من تمريرها في dashboard_screen.dart و--dart-define).',
        isError: true,
      );
      return;
    }

    setState(() => _busy = true);
    final res = await OwnerSyncService.instance.pushSnapshotNow(
      supabaseUrl: _cleanUrl,
      supabaseAnonKey: _cleanAnonKey,
      companyNameOverride: widget.companyName.trim().isNotEmpty
          ? widget.companyName.trim()
          : null,
    );
    final cfg = await OwnerSyncService.instance.loadConfig();
    final devices = await OwnerSyncService.instance.listPairedDevices();
    if (!mounted) return;
    setState(() {
      _config = cfg;
      _pairedDevices = devices;
      _busy = false;
    });
    _showSnack(res.message, isError: !res.ok);
  }

  Future<void> _pairAsViewer() async {
    final raw = _viewerPayloadCtrl.text.trim();
    if (raw.isEmpty) {
      _showSnack(
        'الصق نص رمز الربط (JSON) المستخرج من رمز QR أولاً.',
        isError: true,
      );
      return;
    }

    setState(() => _busy = true);
    final res = await OwnerSyncService.instance.pairAsViewerFromQr(
      raw,
      deviceLabel: _deviceLabelCtrl.text.trim(),
    );
    if (!res.ok) {
      if (!mounted) return;
      setState(() => _busy = false);
      _showSnack(res.message, isError: true);
      return;
    }

    String finalMessage = res.message;
    if (_hasSupabaseConfig) {
      final pullRes = await OwnerSyncService.instance.pullSnapshotNow(
        supabaseUrl: _cleanUrl,
        supabaseAnonKey: _cleanAnonKey,
      );
      if (pullRes.ok) {
        finalMessage = '${res.message} وتم جلب آخر لقطة بنجاح.';
      } else {
        finalMessage = '${res.message} (${pullRes.message})';
      }
    }

    final cfg = await OwnerSyncService.instance.loadConfig();
    final devices = await OwnerSyncService.instance.listPairedDevices();
    if (!mounted) return;
    _viewerPayloadCtrl.clear();
    setState(() {
      _config = cfg;
      _pairedDevices = devices;
      _busy = false;
      _lastQrPayload = '';
      _qrPngBytes = null;
    });
    _showSnack(finalMessage);
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty) {
      _showSnack('الحافظة فارغة حالياً.', isError: true);
      return;
    }
    setState(() => _viewerPayloadCtrl.text = text);
  }

  Future<void> _scanQrWithCamera() async {
    if (!_supportsCameraScan) {
      _showSnack(
        'المسح المباشر بالكاميرا مخصّص لتطبيق الهاتف (Android/iOS). على الكمبيوتر استخدم زر «لصق من الحافظة».',
        isError: true,
      );
      return;
    }

    final scanned = await Navigator.of(context).push<String>(
      MaterialPageRoute<String>(
        builder: (_) => const OwnerQrScannerScreen(),
      ),
    );

    if (!mounted || scanned == null || scanned.trim().isEmpty) return;

    setState(() => _viewerPayloadCtrl.text = scanned.trim());
    await _pairAsViewer();
  }

  Future<void> _disconnect({required bool clearCredentials}) async {
    if (clearCredentials) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text('إلغاء الربط ومسح المفتاح'),
            content: const Text(
              'سيتم إيقاف المزامنة السحابية وحذف بيانات الربط والمفتاح المحفوظين على هذا الجهاز. هل تريد المتابعة؟',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('تراجع'),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.dangerRed,
                  foregroundColor: Colors.white,
                ),
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('إلغاء الربط'),
              ),
            ],
          ),
        ),
      );
      if (confirmed != true || !mounted) return;
    }

    setState(() => _busy = true);
    final cfg = await OwnerSyncService.instance.disconnectSync(
      clearCredentials: clearCredentials,
    );
    if (!mounted) return;
    setState(() {
      _config = cfg;
      _busy = false;
      if (clearCredentials) {
        _lastQrPayload = '';
        _qrPngBytes = null;
        _qrError = '';
      }
    });
    _showSnack(
      clearCredentials
          ? 'تم إلغاء الربط ومسح المفتاح.'
          : 'تم إيقاف المزامنة مؤقتاً.',
    );
  }

  Future<void> _resumeSync() async {
    if (!_config.isConfigured) {
      _showSnack('فعّل وضع المرسل أو اقترن بجهاز متجر أولاً.', isError: true);
      return;
    }
    final next = _config.copyWith(
      enabled: true,
      lastStatus: 'تم استئناف المزامنة',
      lastError: '',
    );
    final saved = await OwnerSyncService.instance.saveConfig(next);
    if (_hasSupabaseConfig && saved.isHost && saved.autoPushEnabled) {
      await OwnerSyncService.instance.startAutoPushIfEnabled(
        supabaseUrl: _cleanUrl,
        supabaseAnonKey: _cleanAnonKey,
        pushImmediately: false,
      );
    }
    if (!mounted) return;
    setState(() => _config = saved);
    _showSnack('تم تفعيل المزامنة السحابية.');
  }

  Future<void> _deletePairedDevice(OwnerJsonMap device) async {
    final id = _toInt(device['id']);
    if (id <= 0) return;
    await OwnerSyncService.instance.removePairedDevice(id);
    final devices = await OwnerSyncService.instance.listPairedDevices();
    if (!mounted) return;
    setState(() => _pairedDevices = devices);
    _showSnack('تم حذف الجهاز من السجل المحلي.');
  }

  Future<void> _printQrPdf() async {
    if (!_config.isConfigured) return;
    final payload = _lastQrPayload.isNotEmpty
        ? _lastQrPayload
        : OwnerSyncService.instance.buildPairingPayload(
            _config,
            companyNameOverride: widget.companyName,
          );
    try {
      final doc = pw.Document();
      doc.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.all(32),
          build: (pw.Context ctx) => pw.Center(
            child: pw.Column(
              mainAxisAlignment: pw.MainAxisAlignment.center,
              children: [
                pw.Text(
                  'ONYX NEBRAS ERP - Owner Sync Pairing QR',
                  style: pw.TextStyle(
                    fontSize: 16,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
                pw.SizedBox(height: 8),
                pw.Text(
                  'Store ID: ${_config.storeId}',
                  style: const pw.TextStyle(fontSize: 10),
                ),
                pw.SizedBox(height: 20),
                pw.BarcodeWidget(
                  barcode: pw.Barcode.qrCode(),
                  data: payload,
                  width: 240,
                  height: 240,
                  drawText: false,
                ),
                pw.SizedBox(height: 16),
                pw.Text(
                  'Keep this QR code private — it grants read access to store snapshots.',
                  style: const pw.TextStyle(fontSize: 9.5),
                ),
              ],
            ),
          ),
        ),
      );
      await Printing.layoutPdf(
        onLayout: (PdfPageFormat format) async => doc.save(),
        name: 'onyx_pairing_qr.pdf',
      );
    } catch (e) {
      _showSnack('تعذر طباعة رمز QR: $e', isError: true);
    }
  }

  Future<void> _copyText(String text, String label) async {
    if (text.trim().isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    _showSnack('تم نسخ $label');
  }

  int _toInt(dynamic val) {
    if (val == null) return 0;
    if (val is num) return val.toInt();
    return int.tryParse('$val'.trim()) ?? 0;
  }

  String _maskedToken(String raw) {
    final t = raw.trim();
    if (t.isEmpty) return '-';
    if (_showFullToken || t.length <= 10) return t;
    return '${t.substring(0, 6)}••••••••${t.substring(t.length - 4)}';
  }

  void _showSnack(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: isError ? AppTheme.dangerRed : AppTheme.primaryTeal,
        content: Text(message),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDark;
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;
    final rowBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;

    if (_loading) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 40),
        decoration: AppTheme.cardDecoration(dark: isDark),
        child: const Center(child: CircularProgressIndicator()),
      );
    }

    final isWide = MediaQuery.sizeOf(context).width >= 900;
    final roleLabel = _config.isHost
        ? 'جهاز المتجر المرسل (Host)'
        : (_config.isViewer ? 'جهاز مراقبة عن بُعد (Viewer)' : 'غير مرتبط');
    final statusColor = !_config.isConfigured
        ? mutedColor
        : (_config.enabled ? AppTheme.successGreen : AppTheme.accentGold);

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(isWide ? 20 : 14),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.all(9),
                    decoration: BoxDecoration(
                      color: _tint(AppTheme.primaryTeal, isDark ? 0.25 : 0.12),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      Icons.wifi_tethering_rounded,
                      color: isDark ? AppTheme.lightGold : AppTheme.primaryTeal,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'الربط الخارجي ومراقبة المالك (QR / سحابي)',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                          color: titleColor,
                        ),
                      ),
                      Text(
                        'مزامنة لقطات مالية آمنة عبر Supabase دون كشف قاعدة SQLite',
                        style: TextStyle(fontSize: 11.5, color: mutedColor),
                      ),
                    ],
                  ),
                ],
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: _tint(statusColor, isDark ? 0.22 : 0.12),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: _tint(statusColor, 0.5)),
                ),
                child: Text(
                  _config.isConfigured
                      ? '$roleLabel • ${_config.enabled ? "نشط" : "موقوف"}'
                      : 'غير مرتبط',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.bold,
                    color: statusColor,
                  ),
                ),
              ),
            ],
          ),
          if (!_hasSupabaseConfig) ...[
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(11),
              decoration: BoxDecoration(
                color: _tint(AppTheme.accentGold, isDark ? 0.18 : 0.12),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: _tint(AppTheme.accentGold, 0.55)),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.warning_amber_rounded,
                    color: AppTheme.accentGold,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'مفاتيح SUPABASE_URL وSUPABASE_ANON_KEY غير ممرّرة حالياً إلى هذا البناء. تأكد من إضافتها عبر --dart-define عند البناء.',
                      style: TextStyle(fontSize: 11.5, color: titleColor),
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (_config.lastError.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: _tint(AppTheme.dangerRed, isDark ? 0.2 : 0.1),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: _tint(AppTheme.dangerRed, 0.45)),
              ),
              child: Text(
                'آخر خطأ: ${_config.lastError}',
                style: const TextStyle(
                  fontSize: 11.5,
                  color: AppTheme.dangerRed,
                ),
              ),
            ),
          ] else if (_config.lastStatus.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              'الحالة: ${_config.lastStatus}'
              '${_config.lastPushAt.isNotEmpty ? "  •  آخر رفع: ${_config.lastPushAt}" : ""}'
              '${_config.lastPullAt.isNotEmpty ? "  •  آخر جلب: ${_config.lastPullAt}" : ""}',
              style: TextStyle(fontSize: 11.5, color: mutedColor),
            ),
          ],
          const Divider(height: 22),
          _buildHostSection(
            isDark,
            isWide,
            titleColor,
            mutedColor,
            borderColor,
            rowBg,
          ),
          const SizedBox(height: 14),
          _buildViewerSection(
            isDark,
            isWide,
            titleColor,
            mutedColor,
            borderColor,
            rowBg,
          ),
          const SizedBox(height: 14),
          if (_config.isConfigured) ...[
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (_config.enabled)
                  OutlinedButton.icon(
                    onPressed: _busy
                        ? null
                        : () => _disconnect(clearCredentials: false),
                    icon: const Icon(
                      Icons.pause_circle_outline_rounded,
                      size: 18,
                    ),
                    label: const Text('إيقاف المزامنة مؤقتاً'),
                  )
                else
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.primaryTeal,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: _busy ? null : _resumeSync,
                    icon: const Icon(Icons.play_arrow_rounded, size: 18),
                    label: const Text('استئناف المزامنة'),
                  ),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppTheme.dangerRed,
                    side: BorderSide(color: _tint(AppTheme.dangerRed, 0.5)),
                  ),
                  onPressed:
                      _busy ? null : () => _disconnect(clearCredentials: true),
                  icon: const Icon(Icons.link_off_rounded, size: 18),
                  label: const Text('إلغاء الربط ومسح المفتاح'),
                ),
              ],
            ),
            const Divider(height: 22),
          ],
          Text(
            'الأجهزة المسجّلة محلياً (${_pairedDevices.length})',
            style: TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 13.5,
              color: titleColor,
            ),
          ),
          const SizedBox(height: 8),
          if (_pairedDevices.isEmpty)
            Text(
              'لا توجد أجهزة مقترنة مسجّلة حتى الآن.',
              style: TextStyle(fontSize: 12, color: mutedColor),
            )
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: _pairedDevices.length,
              separatorBuilder: (ctx, idx) => const SizedBox(height: 8),
              itemBuilder: (ctx, idx) {
                final d = _pairedDevices[idx];
                final label = '${d['device_label'] ?? 'جهاز غير مسمّى'}';
                final role = '${d['role'] ?? 'viewer'}';
                final pairedAt = '${d['paired_at'] ?? ''}';
                final lastSync = '${d['last_sync_at'] ?? ''}';
                return Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: rowBg,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: borderColor),
                  ),
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 17,
                        backgroundColor: _tint(AppTheme.primaryTeal, 0.16),
                        child: Icon(
                          role == 'host'
                              ? Icons.desktop_windows_rounded
                              : Icons.phone_android_rounded,
                          size: 18,
                          color: isDark
                              ? AppTheme.lightGold
                              : AppTheme.primaryTeal,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 12.5,
                                color: titleColor,
                              ),
                            ),
                            Text(
                              '${role == 'host' ? "مرسل (المتجر)" : "مراقب (المالك)"}'
                              '  •  الاقتران: $pairedAt'
                              '${lastSync.isNotEmpty ? "  •  آخر مزامنة: $lastSync" : ""}',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 10.5,
                                color: mutedColor,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'حذف من السجل',
                        onPressed: _busy ? null : () => _deletePairedDevice(d),
                        icon: const Icon(
                          Icons.delete_outline_rounded,
                          size: 19,
                          color: AppTheme.dangerRed,
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _buildHostSection(
    bool isDark,
    bool isWide,
    Color titleColor,
    Color mutedColor,
    Color borderColor,
    Color rowBg,
  ) {
    final isHostReady = _config.isHost && _config.isConfigured;

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(isWide ? 16 : 12),
      decoration: BoxDecoration(
        color: rowBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color:
              isHostReady ? _tint(AppTheme.primaryTeal, 0.55) : borderColor,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                '1) إعداد هذا الجهاز كمتجر مرسل (توليد رمز QR)',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.bold,
                  color: titleColor,
                ),
              ),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryTeal,
                  foregroundColor: Colors.white,
                ),
                onPressed: _busy ? null : _enableHostMode,
                icon: Icon(
                  isHostReady
                      ? Icons.verified_rounded
                      : Icons.qr_code_2_rounded,
                  size: 18,
                ),
                label: Text(
                  isHostReady ? 'وضع المرسل مفعّل' : 'تفعيل كجهاز مرسل',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'يرفع ملخص المبيعات والمشتريات والأرباح والمخزون والخزينة دورياً إلى Supabase لمتابعتها من هاتف المالك.',
            style: TextStyle(fontSize: 11.5, color: mutedColor),
          ),
          if (isHostReady) ...[
            const Divider(height: 20),
            if (isWide)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildQrBox(isDark, borderColor, mutedColor),
                  const SizedBox(width: 16),
                  Expanded(
                    child: _buildHostControls(
                      isDark,
                      titleColor,
                      mutedColor,
                      borderColor,
                    ),
                  ),
                ],
              )
            else ...[
              Center(child: _buildQrBox(isDark, borderColor, mutedColor)),
              const SizedBox(height: 12),
              _buildHostControls(isDark, titleColor, mutedColor, borderColor),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildQrBox(bool isDark, Color borderColor, Color mutedColor) {
    return Container(
      width: 196,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_renderingQr)
            const SizedBox(
              width: 170,
              height: 170,
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_qrPngBytes != null)
            Image.memory(
              _qrPngBytes!,
              width: 170,
              height: 170,
              fit: BoxFit.contain,
            )
          else
            SizedBox(
              width: 170,
              height: 170,
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.qr_code_2_rounded,
                      size: 52,
                      color: Colors.black54,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _qrError.isNotEmpty ? _qrError : 'اضغط تحديث لعرض QR',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 10,
                        color: Colors.black54,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 6),
          Text(
            'امسح الرمز بهاتف المالك',
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.bold,
              color: isDark ? Colors.black87 : mutedColor,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHostControls(
    bool isDark,
    Color titleColor,
    Color mutedColor,
    Color borderColor,
  ) {
    final safeInterval = _intervalOptions.contains(_config.intervalMinutes)
        ? _config.intervalMinutes
        : 5;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'معرّف المتجر: ${_config.storeId}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.bold,
                  color: titleColor,
                ),
              ),
            ),
            IconButton(
              tooltip: 'نسخ معرّف المتجر',
              constraints: const BoxConstraints(),
              padding: const EdgeInsets.all(6),
              onPressed: () => _copyText(_config.storeId, 'معرّف المتجر'),
              icon: const Icon(Icons.copy_rounded, size: 17),
            ),
          ],
        ),
        Row(
          children: [
            Expanded(
              child: Text(
                'مفتاح الأمان: ${_maskedToken(_config.pairingToken)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11.5, color: mutedColor),
              ),
            ),
            IconButton(
              tooltip: _showFullToken ? 'إخفاء المفتاح' : 'إظهار المفتاح',
              constraints: const BoxConstraints(),
              padding: const EdgeInsets.all(6),
              onPressed: () => setState(() => _showFullToken = !_showFullToken),
              icon: Icon(
                _showFullToken
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
                size: 17,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Container(
          decoration: BoxDecoration(
            color: isDark ? AppTheme.darkSurface : Colors.white,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: borderColor),
          ),
          child: SwitchListTile(
            dense: true,
            title: Text(
              'الرفع التلقائي الدوري للسحابة',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.bold,
                color: titleColor,
              ),
            ),
            value: _config.autoPushEnabled,
            activeThumbColor: AppTheme.primaryTeal,
            onChanged: _busy
                ? null
                : (v) => _updateAutoPushSettings(autoPushEnabled: v),
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              'كل:',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: titleColor,
              ),
            ),
            ..._intervalOptions.map(
              (m) => ChoiceChip(
                label: Text('$m د'),
                selected: safeInterval == m,
                selectedColor: _tint(AppTheme.primaryTeal, 0.24),
                onSelected: _busy
                    ? null
                    : (_) => _updateAutoPushSettings(intervalMinutes: m),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primaryTeal,
                foregroundColor: Colors.white,
              ),
              onPressed: _busy ? null : _pushNow,
              icon: _busy
                  ? const SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.cloud_upload_rounded, size: 18),
              label: const Text('رفع لقطة الآن'),
            ),
            OutlinedButton.icon(
              onPressed: () {
                final payload = _lastQrPayload.isNotEmpty
                    ? _lastQrPayload
                    : OwnerSyncService.instance.buildPairingPayload(
                        _config,
                        companyNameOverride: widget.companyName,
                      );
                _copyText(payload, 'كود الربط (JSON)');
              },
              icon: const Icon(Icons.copy_all_rounded, size: 18),
              label: const Text('نسخ كود الربط'),
            ),
            OutlinedButton.icon(
              onPressed: _printQrPdf,
              icon: const Icon(Icons.print_rounded, size: 18),
              label: const Text('طباعة QR (PDF)'),
            ),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: AppTheme.dangerRed,
                side: BorderSide(color: _tint(AppTheme.dangerRed, 0.5)),
              ),
              onPressed: _busy ? null : _regenerateCredentials,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('تجديد المفتاح'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildViewerSection(
    bool isDark,
    bool isWide,
    Color titleColor,
    Color mutedColor,
    Color borderColor,
    Color rowBg,
  ) {
    final isViewerReady = _config.isViewer && _config.isConfigured;

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(isWide ? 16 : 12),
      decoration: BoxDecoration(
        color: rowBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color:
              isViewerReady ? _tint(AppTheme.accentGold, 0.65) : borderColor,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '2) ربط هذا الجهاز كمراقب لمتجر آخر (Viewer)',
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.bold,
              color: titleColor,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'على هاتف المالك اضغط «مسح QR بالكاميرا» لمسح الرمز مباشرةً من شاشة المتجر، أو الصق كود الربط (JSON) المنسوخ من زر «نسخ كود الربط» هنا.',
            style: TextStyle(fontSize: 11.5, color: mutedColor),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _deviceLabelCtrl,
            decoration: const InputDecoration(
              labelText: 'اسم هذا الجهاز (اختياري، مثل: هاتف المدير)',
              prefixIcon: Icon(Icons.devices_rounded),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _viewerPayloadCtrl,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'نص كود الربط (JSON من رمز QR)',
              hintText:
                  '{"v":1,"type":"onyx_owner_sync","store_id":"...","token":"..."}',
              prefixIcon: Icon(Icons.qr_code_scanner_rounded),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (_supportsCameraScan)
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.accentGold,
                    foregroundColor: AppTheme.darkTeal,
                  ),
                  onPressed: _busy ? null : _scanQrWithCamera,
                  icon: const Icon(Icons.qr_code_scanner_rounded, size: 18),
                  label: const Text(
                    'مسح QR بالكاميرا',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryTeal,
                  foregroundColor: Colors.white,
                ),
                onPressed: _busy ? null : _pairAsViewer,
                icon: const Icon(Icons.link_rounded, size: 18),
                label: const Text(
                  'ربط هذا الجهاز وجلب البيانات',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
              OutlinedButton.icon(
                onPressed: _busy ? null : _pasteFromClipboard,
                icon: const Icon(Icons.content_paste_rounded, size: 18),
                label: const Text('لصق من الحافظة'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
// END_OF_DEVICE_PAIRING_CARD
