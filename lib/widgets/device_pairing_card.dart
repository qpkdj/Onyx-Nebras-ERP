import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../screens/owner_monitor_screen.dart';
import '../services/device_sync_service.dart';
import '../theme/app_theme.dart';

class DevicePairingCard extends StatefulWidget {
  const DevicePairingCard({super.key});

  @override
  State<DevicePairingCard> createState() => _DevicePairingCardState();
}

class _DevicePairingCardState extends State<DevicePairingCard> {
  DeviceSyncStatus? _status;
  List> _devices = [];
  bool _loading = true;
  bool _busy = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload({bool fetchDevices = true}) async {
    try {
      final status = await DeviceSyncService.instance.getStatus();
      List> devices = [];
      if (fetchDevices && status.paired && status.configured) {
        try {
          devices = await DeviceSyncService.instance.listPairedDevices();
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        _status = status;
        _devices = devices;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _message = 'تعذر قراءة حالة المزامنة: $e';
      });
    }
  }

  void _toast(String text, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(text),
        backgroundColor: error ? AppTheme.dangerRed : AppTheme.primaryTeal,
      ),
    );
  }

  Future<void> _showQrDialog({String targetRole = 'staff'}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final ticket = await DeviceSyncService.instance.createPairingQr(
        targetRole: targetRole,
      );
      if (!mounted) return;
      setState(() => _busy = false);
      await showDialog<void>(
        context: context,
        builder: (_) => _PairingQrDialog(ticket: ticket),
      );
      await _reload();
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      _toast('$e', error: true);
    }
  }

  Future<void> _openScanner() async {
    if (_busy) return;
    final scanned = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const _QrScannerPage()),
    );
    if (scanned == null || scanned.trim().isEmpty || !mounted) return;
    await _pairWithCode(scanned);
  }

  Future<void> _openManualCodeDialog() async {
    final entered = await showDialog<String>(
      context: context,
      builder: (_) => const _ManualPairCodeDialog(),
    );
    if (entered == null || entered.trim().isEmpty || !mounted) return;
    await _pairWithCode(entered);
  }

  Future<void> _pairWithCode(String raw) async {
    setState(() {
      _busy = true;
      _message = 'جارٍ الربط مع السيرفر...';
    });
    try {
      await DeviceSyncService.instance.redeemPairingPayload(raw);
      final syncRes = await DeviceSyncService.instance.syncNow();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _message =
            'تم الربط والمزامنة (سُحب ${syncRes.pulled} • رُفع ${syncRes.pushed})';
      });
      _toast('تم ربط الجهاز ومزامنة البيانات بنجاح');
      await _reload();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _message = 'فشل الربط: $e';
      });
      _toast('فشل الربط: $e', error: true);
    }
  }

  Future<void> _syncNow() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = 'جارٍ المزامنة مع السيرفر...';
    });
    try {
      final res = await DeviceSyncService.instance.syncNow();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _message =
            'آخر مزامنة ${res.syncedAt} (سُحب ${res.pulled} • رُفع ${res.pushed} • أوامر ${res.commandsExecuted})';
      });
      _toast('اكتملت المزامنة بنجاح');
      await _reload();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _message = 'خطأ في المزامنة: $e';
      });
      _toast('$e', error: true);
    }
  }

  Future<void> _openOwnerMonitor() async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const OwnerMonitorScreen()),
    );
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDark;
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;

    if (_loading) {
      return Container(
        padding: const EdgeInsets.all(16),
        decoration: AppTheme.cardDecoration(dark: isDark),
        child: const Center(child: CircularProgressIndicator()),
      );
    }

    final status = _status!;
    final isMobile = Platform.isAndroid || Platform.isIOS;
    final roleBadge = !status.paired
        ? 'غير مرتبط'
        : (status.isOwner ? 'مدير عام' : 'جهاز فرع');

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  gradient: AppTheme.tealGradient,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.sync_rounded,
                  color: AppTheme.lightGold,
                  size: 20,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'ربط الأجهزة والمزامنة وإدارة الفروع',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: titleColor,
                      ),
                    ),
                    Text(
                      status.paired
                          ? 'مرتبط بالسيرفر • ${status.deviceName}'
                          : 'غير مرتبط بعد',
                      style: TextStyle(fontSize: 11.5, color: mutedColor),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: (status.paired
                          ? (status.isOwner
                              ? AppTheme.accentGold
                              : AppTheme.successGreen)
                          : AppTheme.primaryTeal)
                      .withAlpha(38),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  roleBadge,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: status.paired
                        ? (status.isOwner
                            ? AppTheme.accentGold
                            : AppTheme.successGreen)
                        : AppTheme.primaryTeal,
                  ),
                ),
              ),
            ],
          ),
          if (!status.configured) ...[
            const SizedBox(height: 10),
            const Text(
              'تنبيه: قيم SUPABASE_URL و SUPABASE_ANON_KEY غير ممرّرة في هذا البناء.',
              style: TextStyle(
                color: AppTheme.dangerRed,
                fontSize: 12,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
          if (status.posLocked) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppTheme.dangerRed.withAlpha(28),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                'شاشة البيع مقفولة عن بُعد: ${status.posLockReason}',
                style: const TextStyle(
                  color: AppTheme.dangerRed,
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
          if (status.lastSyncAt.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'آخر مزامنة: ${status.lastSyncAt}',
              style: TextStyle(fontSize: 11.5, color: mutedColor),
            ),
          ],
          if (_message != null) ...[
            const SizedBox(height: 6),
            Text(
              _message!,
              style: TextStyle(fontSize: 11.5, color: titleColor),
            ),
          ],
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (!status.paired || status.isOwner)
                ElevatedButton.icon(
                  onPressed: (!status.configured || _busy)
                      ? null
                      : () => _showQrDialog(targetRole: 'staff'),
                  icon: const Icon(Icons.qr_code_2_rounded, size: 19),
                  label: Text(
                    status.paired
                        ? 'عرض باركود ربط عامل'
                        : 'إنشاء حساب مالك وعرض QR',
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.primaryTeal,
                    foregroundColor: Colors.white,
                  ),
                ),
              if (isMobile && !status.paired)
                ElevatedButton.icon(
                  onPressed: (!status.configured || _busy) ? null : _openScanner,
                  icon: const Icon(Icons.qr_code_scanner_rounded, size: 19),
                  label: const Text('مسح باركود الربط'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.primaryTeal,
                    foregroundColor: Colors.white,
                  ),
                ),
              if (!status.paired)
                OutlinedButton.icon(
                  onPressed: (!status.configured || _busy)
                      ? null
                      : _openManualCodeDialog,
                  icon: const Icon(Icons.pin_outlined, size: 18),
                  label: const Text('إدخال الرمز يدوياً'),
                ),
              if (status.paired)
                OutlinedButton.icon(
                  onPressed: _busy ? null : _syncNow,
                  icon: _busy
                      ? const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.cloud_sync_rounded, size: 18),
                  label: const Text('مزامنة الآن'),
                ),
              if (status.isOwner)
                ElevatedButton.icon(
                  onPressed: _busy ? null : _openOwnerMonitor,
                  icon: const Icon(Icons.admin_panel_settings_rounded, size: 19),
                  label: const Text('لوحة المدير العام'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.accentGold,
                    foregroundColor: Colors.black87,
                  ),
                ),
            ],
          ),
          if (_devices.isNotEmpty) ...[
            const SizedBox(height: 14),
            Divider(color: borderColor),
            const SizedBox(height: 6),
            Text(
              'الأجهزة (${_devices.length})',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.bold,
                color: titleColor,
              ),
            ),
            const SizedBox(height: 6),
            ..._devices.map((d) {
              final dId = '${d['device_id'] ?? ''}';
              final dName = '${d['device_name'] ?? dId}';
              final platform = '${d['platform'] ?? ''}';
              final role = '${d['device_role'] ?? 'staff'}';
              final active = d['is_active'] == true;
              final isSelf = dId == status.deviceId;
              return Container(
                margin: const EdgeInsets.only(bottom: 6),
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: borderColor),
                ),
                child: Row(
                  children: [
                    Icon(
                      platform == 'android'
                          ? Icons.phone_android_rounded
                          : Icons.desktop_windows_rounded,
                      color: role == 'owner'
                          ? AppTheme.accentGold
                          : AppTheme.primaryTeal,
                      size: 19,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        isSelf ? '$dName (هذا الجهاز)' : dName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: titleColor,
                        ),
                      ),
                    ),
                    if (!active)
                      const Text(
                        'مجمّد',
                        style: TextStyle(
                          color: AppTheme.dangerRed,
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                  ],
                ),
              );
            }),
          ],
        ],
      ),
    );
  }
}

class _ManualPairCodeDialog extends StatefulWidget {
  const _ManualPairCodeDialog();

  @override
  State<_ManualPairCodeDialog> createState() => _ManualPairCodeDialogState();
}

class _ManualPairCodeDialogState extends State<_ManualPairCodeDialog> {
  final _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: const Text('إدخال رمز الربط يدوياً'),
        content: TextField(
          controller: _ctrl,
          textAlign: TextAlign.center,
          textCapitalization: TextCapitalization.characters,
          decoration: const InputDecoration(
            hintText: 'أدخل الرمز المرسل من المدير العام',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('إلغاء'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(context).pop(_ctrl.text.trim()),
            child: const Text('ربط'),
          ),
        ],
      ),
    );
  }
}

class _PairingQrDialog extends StatefulWidget {
  final PairingTicket ticket;
  const _PairingQrDialog({required this.ticket});

  @override
  State<_PairingQrDialog> createState() => _PairingQrDialogState();
}

class _PairingQrDialogState extends State<_PairingQrDialog> {
  Timer? _timer;
  Duration _remaining = Duration.zero;

  @override
  void initState() {
    super.initState();
    _tick();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  void _tick() {
    final left = widget.ticket.expiresAt.difference(DateTime.now());
    if (!mounted) return;
    setState(() => _remaining = left.isNegative ? Duration.zero : left);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final expired = _remaining == Duration.zero;
    final mins = _remaining.inMinutes.toString().padLeft(2, '0');
    final secs = (_remaining.inSeconds % 60).toString().padLeft(2, '0');

    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: const Text('باركود ربط الجهاز'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'امسح الباركود بكاميرا تطبيق الأندرويد أو أرسل الرمز اليدوي للعامل.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12.5),
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: Colors.black12),
              ),
              child: QrImageView(
                data: widget.ticket.toQrPayload(),
                size: 210,
                backgroundColor: Colors.white,
              ),
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  'الرمز اليدوي: ${widget.ticket.pin}',
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 14,
                    letterSpacing: 1.5,
                  ),
                ),
                IconButton(
                  tooltip: 'نسخ الرمز',
                  icon: const Icon(Icons.copy_rounded, size: 17),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: widget.ticket.pin));
                  },
                ),
              ],
            ),
            Text(
              expired
                  ? 'انتهت صلاحية الباركود — أغلقه وأنشئ جديداً'
                  : 'صالح لمدة $mins:$secs',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: expired ? AppTheme.dangerRed : AppTheme.successGreen,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('إغلاق'),
          ),
        ],
      ),
    );
  }
}

class _QrScannerPage extends StatefulWidget {
  const _QrScannerPage();

  @override
  State<_QrScannerPage> createState() => _QrScannerPageState();
}

class _QrScannerPageState extends State<_QrScannerPage> {
  final MobileScannerController _controller = MobileScannerController();
  bool _handled = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('مسح باركود الربط'),
          backgroundColor: AppTheme.darkTeal,
          foregroundColor: Colors.white,
        ),
        body: Stack(
          children: [
            MobileScanner(
              controller: _controller,
              onDetect: (capture) {
                if (_handled) return;
                for (final barcode in capture.barcodes) {
                  final raw = barcode.rawValue;
                  if (raw != null && raw.trim().isNotEmpty) {
                    _handled = true;
                    Navigator.of(context).pop(raw.trim());
                    return;
                  }
                }
              },
            ),
            Align(
              alignment: Alignment.bottomCenter,
              child: Container(
                margin: const EdgeInsets.all(20),
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: Colors.black87,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Text(
                  'وجّه الكاميرا نحو باركود الربط',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white, fontSize: 12.5),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
