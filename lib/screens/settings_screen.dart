import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../theme/app_theme.dart';
import '../services/license_service.dart';
import '../services/supabase_sync_service.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _serialCtrl = TextEditingController();
  final _urlCtrl = TextEditingController();
  final _keyCtrl = TextEditingController();
  String _hwid = '...';
  bool _isActivated = false;
  String _syncMessage = '';

  @override
  void initState() {
    super.initState();
    _loadState();
  }

  Future<void> _loadState() async {
    final hwid = await LicenseService.getDeviceHwid();
    final active = await LicenseService.isActivated();
    final cfg = await SupabaseSyncService.loadConfig();
    if (!mounted) return;
    setState(() {
      _hwid = hwid;
      _isActivated = active;
      _urlCtrl.text = '${cfg['url']}';
      _keyCtrl.text = '${cfg['key']}';
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('إعدادات النظام والترخيص والمزامنة', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: AppTheme.textDark)),
        const SizedBox(height: 16),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: Colors.grey.shade200)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('حماية النسخة والتفعيل (HWID)', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: (_isActivated ? AppTheme.successGreen : AppTheme.dangerRed).withOpacity(0.15),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      _isActivated ? 'مفعّل' : 'غير مفعّل',
                      style: TextStyle(color: _isActivated ? AppTheme.successGreen : AppTheme.dangerRed, fontWeight: FontWeight.bold, fontSize: 12),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(child: Text('معرّف الجهاز: $_hwid', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
                  IconButton(
                    icon: const Icon(Icons.copy, size: 18, color: AppTheme.primaryTeal),
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: _hwid));
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم نسخ معرّف الجهاز')));
                    },
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _serialCtrl,
                      decoration: const InputDecoration(labelText: 'أدخل مفتاح التفعيل (أو ONYX-DEMO-2026)', border: OutlineInputBorder()),
                    ),
                  ),
                  const SizedBox(width: 10),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16)),
                    onPressed: () async {
                      final ok = await LicenseService.activateWithSerial(_serialCtrl.text);
                      if (!mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(ok ? 'تم التفعيل بنجاح!' : 'مفتاح التفعيل غير صحيح')));
                      _loadState();
                    },
                    child: const Text('تفعيل'),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: Colors.grey.shade200)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('المزامنة السحابية (Supabase)', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
              const SizedBox(height: 12),
              TextField(controller: _urlCtrl, decoration: const InputDecoration(labelText: 'Supabase URL', border: OutlineInputBorder())),
              const SizedBox(height: 10),
              TextField(controller: _keyCtrl, decoration: const InputDecoration(labelText: 'Supabase Anon Key', border: OutlineInputBorder())),
              const SizedBox(height: 12),
              Row(
                children: [
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(backgroundColor: AppTheme.sidebarBg, foregroundColor: Colors.white),
                    onPressed: () async {
                      await SupabaseSyncService.saveConfig(_urlCtrl.text, _keyCtrl.text);
                      if (!mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم حفظ إعدادات Supabase')));
                    },
                    icon: const Icon(Icons.save, size: 16),
                    label: const Text('حفظ الإعدادات'),
                  ),
                  const SizedBox(width: 10),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.white),
                    onPressed: () async {
                      await SupabaseSyncService.saveConfig(_urlCtrl.text, _keyCtrl.text);
                      final msg = await SupabaseSyncService.syncAll();
                      if (!mounted) return;
                      setState(() => _syncMessage = msg);
                    },
                    icon: const Icon(Icons.cloud_sync, size: 16),
                    label: const Text('مزامنة الآن'),
                  ),
                ],
              ),
              if (_syncMessage.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(_syncMessage, style: const TextStyle(color: AppTheme.primaryTeal, fontWeight: FontWeight.bold, fontSize: 12)),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
