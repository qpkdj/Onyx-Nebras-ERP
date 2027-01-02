import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../theme/app_theme.dart';

class OwnerQrScannerScreen extends StatefulWidget {
  const OwnerQrScannerScreen({super.key});

  @override
  State<OwnerQrScannerScreen> createState() => _OwnerQrScannerScreenState();
}

class _OwnerQrScannerScreenState extends State<OwnerQrScannerScreen> {
  final MobileScannerController _controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.noDuplicates,
    formats: const [BarcodeFormat.qrCode],
  );

  bool _handled = false;
  bool _isWarning = false;
  String _hintMessage = 'وجّه الكاميرا نحو رمز QR الظاهر في شاشة إعدادات المتجر';

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _handleDetect(BarcodeCapture capture) {
    if (_handled) return;

    for (final barcode in capture.barcodes) {
      final raw = (barcode.rawValue ?? '').trim();
      if (raw.isEmpty) continue;

      final looksLikePairing =
          raw.contains('store_id') && raw.contains('token');
      if (!looksLikePairing) {
        if (!mounted) return;
        setState(() {
          _isWarning = true;
          _hintMessage =
              'هذا الرمز لا يخص ربط أونكس نبراس — امسح رمز QR من تبويب الربط الخارجي.';
        });
        return;
      }

      _handled = true;
      Navigator.of(context).pop(raw);
      return;
    }
  }

  Future<void> _toggleTorch() async {
    try {
      await _controller.toggleTorch();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('الفلاش غير متاح على هذا الجهاز.')),
      );
    }
  }

  Future<void> _switchCamera() async {
    try {
      await _controller.switchCamera();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تعذر تبديل الكاميرا على هذا الجهاز.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: AppTheme.darkTeal,
          foregroundColor: Colors.white,
          title: const Text(
            'مسح رمز QR للربط',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
          actions: [
            IconButton(
              tooltip: 'تشغيل / إطفاء الفلاش',
              onPressed: _toggleTorch,
              icon: const Icon(Icons.flash_on_rounded),
            ),
            IconButton(
              tooltip: 'تبديل الكاميرا',
              onPressed: _switchCamera,
              icon: const Icon(Icons.cameraswitch_rounded),
            ),
          ],
        ),
        body: Stack(
          fit: StackFit.expand,
          children: [
            MobileScanner(
              controller: _controller,
              onDetect: _handleDetect,
            ),
            IgnorePointer(
              child: Center(
                child: Container(
                  width: 245,
                  height: 245,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: AppTheme.lightGold,
                      width: 3,
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              left: 16,
              right: 16,
              bottom: 28,
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: _isWarning
                      ? AppTheme.dangerRed.withAlpha(220)
                      : Colors.black.withAlpha(190),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: _isWarning
                        ? Colors.white54
                        : AppTheme.lightGold.withAlpha(140),
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _hintMessage,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        side: const BorderSide(color: Colors.white54),
                      ),
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.keyboard_rounded, size: 18),
                      label: const Text('إلغاء ولصق الكود يدوياً'),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
// END_OF_OWNER_QR_SCANNER_SCREEN
