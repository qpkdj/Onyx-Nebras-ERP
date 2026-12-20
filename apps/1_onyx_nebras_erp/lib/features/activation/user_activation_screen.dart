import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:onyx_core/hwid_helper.dart';

class UserActivationScreen extends StatefulWidget {
  /// تُستدعى بعد نجاح التفعيل مع تمرير سجل التفعيل وبيانات القطاع والأقسام الفرعية
  final void Function(Map<String, dynamic> activationRecord) onActivated;

  const UserActivationScreen({
    super.key,
    required this.onActivated,
  });

  @override
  State<UserActivationScreen> createState() => _UserActivationScreenState();
}

class _UserActivationScreenState extends State<UserActivationScreen> {
  final _supabase = Supabase.instance.client;
  final _serialController = TextEditingController();

  String _deviceHwid = 'جاري القراءة...';
  bool _isHwidReady = false;
  bool _isLoading = false;
  String? _statusMessage;
  bool _isError = false;

  @override
  void initState() {
    super.initState();
    _initHwid();
  }

  @override
  void dispose() {
    _serialController.dispose();
    super.dispose();
  }

  Future<void> _initHwid() async {
    final hwid = await HwidHelper.getDeviceHwid();
    if (!mounted) return;
    setState(() {
      _deviceHwid = hwid;
      _isHwidReady = true;
    });
  }

  Future<void> _activateSystem() async {
    final serial = _serialController.text.trim().toUpperCase();
    if (!_isHwidReady) {
      _setStatus('انتظر لحظة حتى تكتمل قراءة معرف الجهاز', true);
      return;
    }
    if (serial.isEmpty) {
      _setStatus('يرجى لصق سريال التفعيل المرسل من الموزع المعتمد', true);
      return;
    }

    setState(() {
      _isLoading = true;
      _statusMessage = null;
    });

    try {
      final response = await _supabase
          .from('erp_activations')
          .select('*, sectors(id, name_ar, sub_departments)')
          .eq('device_hwid', _deviceHwid)
          .eq('license_serial', serial)
          .maybeSingle();

      if (response == null) {
        _setStatus(
          'سريال التفعيل غير صحيح أو غير مرتبط بمعرف هذا الجهاز',
          true,
        );
        return;
      }

      _setStatus('تم تفعيل نظام Onyx Nebras ERP بنجاح!', false);
      widget.onActivated(response);
    } catch (e) {
      _setStatus('تعذر التحقق من السريال، تأكد من الاتصال بالإنترنت: $e', true);
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _setStatus(String message, bool isError) {
    if (!mounted) return;
    setState(() {
      _statusMessage = message;
      _isError = isError;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message, textDirection: TextDirection.rtl),
        backgroundColor: isError ? Colors.red.shade700 : Colors.teal.shade700,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final platformLabel =
        HwidHelper.currentPlatform == 'windows' ? 'Windows' : 'Android';

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFF101820),
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: const Color(0xFF18222C),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: Colors.amber.withValues(alpha: 0.3),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // الشعار الرسمي من مكتبة onyx_core
                    Center(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(14),
                        child: Image.asset(
                          'packages/onyx_core/lib/logo/onyx_2.jpeg',
                          height: 100,
                          fit: BoxFit.contain,
                          errorBuilder: (_, __, ___) => const Icon(
                            Icons.business,
                            size: 72,
                            color: Colors.amber,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    const Text(
                      'تفعيل نظام Onyx Nebras ERP',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'أرسل معرف الجهاز إلى الموزع المعتمد ثم الصق سريال التفعيل أدناه ($platformLabel)',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white60,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 22),

                    // خانة معرف الجهاز مع النسخ السريع
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF101820),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: Colors.cyanAccent.withValues(alpha: 0.4),
                        ),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.memory, color: Colors.cyanAccent),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'معرف الجهاز (HWID)',
                                  style: TextStyle(
                                    color: Colors.white54,
                                    fontSize: 11,
                                  ),
                                ),
                                SelectableText(
                                  _deviceHwid,
                                  textDirection: TextDirection.ltr,
                                  style: const TextStyle(
                                    color: Colors.cyanAccent,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 15,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: 'نسخ معرف الجهاز',
                            icon: const Icon(Icons.copy, color: Colors.white70),
                            onPressed: !_isHwidReady
                                ? null
                                : () {
                                    Clipboard.setData(
                                      ClipboardData(text: _deviceHwid),
                                    );
                                    _setStatus('تم نسخ معرف الجهاز', false);
                                  },
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 18),

                    // خانة لصق سريال التفعيل
                    TextField(
                      controller: _serialController,
                      textDirection: TextDirection.ltr,
                      style: const TextStyle(
                        color: Colors.amberAccent,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1.1,
                      ),
                      decoration: InputDecoration(
                        labelText: 'سريال التفعيل (ONX-XXXX-...)',
                        labelStyle: const TextStyle(color: Colors.white70),
                        prefixIcon:
                            const Icon(Icons.vpn_key, color: Colors.amber),
                        suffixIcon: IconButton(
                          tooltip: 'لصق من الحافظة',
                          icon: const Icon(Icons.paste, color: Colors.white70),
                          onPressed: () async {
                            final data = await Clipboard.getData('text/plain');
                            if (data?.text != null) {
                              _serialController.text = data!.text!.trim();
                            }
                          },
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                    const SizedBox(height: 18),

                    ElevatedButton.icon(
                      onPressed: _isLoading ? null : _activateSystem,
                      icon: _isLoading
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.black,
                              ),
                            )
                          : const Icon(Icons.verified_user),
                      label: Text(
                        _isLoading
                            ? 'جاري التحقق...'
                            : 'تفعيل النظام والدخول',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.amber.shade700,
                        foregroundColor: Colors.black,
                        padding: const EdgeInsets.symmetric(vertical: 15),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),

                    if (_statusMessage != null) ...[
                      const SizedBox(height: 14),
                      Text(
                        _statusMessage!,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color:
                              _isError ? Colors.redAccent : Colors.tealAccent,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
