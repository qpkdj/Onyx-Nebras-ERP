import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';

class HwidHelper {
  /// نوع المنصة المتوافق مع عمود platform في جدول erp_activations
  static String get currentPlatform {
    if (kIsWeb) return 'web';
    if (Platform.isWindows) return 'windows';
    if (Platform.isAndroid) return 'android';
    return Platform.operatingSystem;
  }

  /// استخراج معرف فريد وثابت للجهاز (أندرويد أو ويندوز)
  static Future<String> getDeviceHwid() async {
    if (kIsWeb) return 'ONX-WEB-0000-0000';

    final deviceInfo = DeviceInfoPlugin();
    String rawFingerprint;

    try {
      if (Platform.isAndroid) {
        final info = await deviceInfo.androidInfo;
        rawFingerprint =
            'AND|${info.id}|${info.brand}|${info.model}|${info.hardware}';
      } else if (Platform.isWindows) {
        final info = await deviceInfo.windowsInfo;
        rawFingerprint =
            'WIN|${info.deviceId}|${info.computerName}|${info.productId}';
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

    return 'ONX-${hash.substring(0, 4)}-${hash.substring(4, 8)}-${hash.substring(8, 12)}';
  }
}
