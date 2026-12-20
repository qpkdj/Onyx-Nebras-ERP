import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class OwnerColors {
  OwnerColors._();

  static const Color background = Color(0xFF0B1117);
  static const Color surface = Color(0xFF141C26);
  static const Color surfaceLight = Color(0xFF1D2735);
  static const Color gold = Color(0xFFD4AF37);
  static const Color teal = Color(0xFF00BFA5);
  static const Color danger = Color(0xFFEF5350);
  static const Color warning = Color(0xFFFFB300);
  static const Color textPrimary = Color(0xFFF3F6FA);
  static const Color textMuted = Color(0xFF90A0B5);
  static const Color border = Color(0xFF263344);
}

String formatOnyxDateTime(dynamic raw) {
  if (raw == null) return '-';
  final parsed = DateTime.tryParse(raw.toString());
  if (parsed == null) return raw.toString();
  final local = parsed.toLocal();
  final y = local.year.toString().padLeft(4, '0');
  final m = local.month.toString().padLeft(2, '0');
  final d = local.day.toString().padLeft(2, '0');
  final hh = local.hour.toString().padLeft(2, '0');
  final mm = local.minute.toString().padLeft(2, '0');
  return '$y-$m-$d  $hh:$mm';
}

String resolveActivationStatus(Map<String, dynamic> row) {
  final raw = row['status']?.toString().trim().toLowerCase() ?? '';
  if (raw.isNotEmpty) return raw;
  final serial = row['license_serial']?.toString().trim() ?? '';
  return serial.isNotEmpty ? 'active' : 'pending';
}

String statusLabelAr(String status) {
  switch (status.toLowerCase()) {
    case 'active':
      return 'نشط';
    case 'suspended':
      return 'موقوف مؤقتاً';
    case 'revoked':
      return 'ملغى';
    case 'expired':
      return 'منتهي';
    default:
      return 'قيد المراجعة';
  }
}

Color statusColor(String status) {
  switch (status.toLowerCase()) {
    case 'active':
      return OwnerColors.teal;
    case 'suspended':
      return OwnerColors.warning;
    case 'revoked':
    case 'expired':
      return OwnerColors.danger;
    default:
      return const Color(0xFF42A5F5);
  }
}

String? normalizeKycObjectPath(String? raw) {
  if (raw == null) return null;
  var path = raw.trim();
  if (path.isEmpty) return null;
  if (path.startsWith('http://') || path.startsWith('https://')) return path;
  while (path.startsWith('/')) {
    path = path.substring(1);
  }
  const bucketPrefix = 'kyc_documents/';
  if (path.startsWith(bucketPrefix)) {
    path = path.substring(bucketPrefix.length);
  }
  return path.isEmpty ? null : path;
}

Future<void> copyTextWithSnack(
  BuildContext context,
  String text,
  String message,
) async {
  await Clipboard.setData(ClipboardData(text: text));
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(message),
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 2),
    ),
  );
}

bool isUuid(String value) {
  final re = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );
  return re.hasMatch(value.trim());
}
