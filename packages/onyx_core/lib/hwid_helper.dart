import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';

class HwidHelper {
  HwidHelper._();

  static String? _cachedHwid;

  /// نوع المنصة المتوافق مع عمود platform في جدول erp_activations
  static String get currentPlatform {
    if (kIsWeb) return 'web';
    if (Platform.isWindows) return 'windows';
    if (Platform.isAndroid) return 'android';
    return Platform.operatingSystem;
  }

  /// استخراج معرف فريد للجهاز (أندرويد أو ويندوز) بصيغة ONX-XXXX-XXXX-XXXX
  static Future<String> getDeviceHwid({bool forceRefresh = false}) async {
    if (!forceRefresh && _cachedHwid != null && _cachedHwid!.isNotEmpty) {
      return _cachedHwid!;
    }

    if (kIsWeb) {
      _cachedHwid = 'ONX-WEB-0000-0000';
      return _cachedHwid!;
    }

    final deviceInfo = DeviceInfoPlugin();
    String rawFingerprint;

    try {
      if (Platform.isAndroid) {
        final info = await deviceInfo.androidInfo;
        rawFingerprint = [
          'AND',
          info.id.trim(),
          info.brand.trim(),
          info.model.trim(),
          info.hardware.trim(),
          info.fingerprint.trim(),
        ].join('|');
      } else if (Platform.isWindows) {
        final info = await deviceInfo.windowsInfo;
        rawFingerprint = [
          'WIN',
          info.deviceId.trim(),
          info.productId.trim(),
          info.computerName.trim(),
        ].join('|');
      } else {
        rawFingerprint =
            'OTH|${Platform.operatingSystem}|${Platform.localHostname}';
      }
    } catch (_) {
      rawFingerprint =
          'FBK|${Platform.operatingSystem}|${Platform.localHostname}';
    }

    final hash = sha256
        .convert(utf8.encode('ONYX_NEBRAS_HWID|$rawFingerprint'))
        .toString()
        .toUpperCase();

    final formatted =
        'ONX-${hash.substring(0, 4)}-${hash.substring(4, 8)}-${hash.substring(8, 12)}';
    _cachedHwid = formatted;
    return formatted;
  }

  /// توحيد صيغة السريال أو المعرف المدخل للمقارنة الآمنة
  static String normalizeCode(String input) =>
      input.trim().toUpperCase().replaceAll(RegExp(r'\s+'), '');
}
