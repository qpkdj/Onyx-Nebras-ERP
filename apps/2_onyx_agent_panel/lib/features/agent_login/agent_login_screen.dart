import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:onyx_core/phone_smart_parser.dart';

class AgentLoginScreen extends StatefulWidget {
  final String deviceHwid; // يُمرَّر تلقائياً من hwid_helper.dart
  final VoidCallback onActivated;

  const AgentLoginScreen({
    super.key,
    required this.deviceHwid,
    required this.onActivated,
  });

  @override
  State<AgentLoginScreen> createState() => _AgentLoginScreenState();
}

class _AgentLoginScreenState extends State<AgentLoginScreen> {
  final _nameController = TextEditingController();
  final _serialController = TextEditingController();
  final _supabase = Supabase.instance.client;

  String _dialCode = '+967';
  String _localPhone = '';
  bool _isPhoneValid = false;
  bool _isLoading = false;
  String? _statusMessage;

  // التحقق من أن الاسم رباعي وبالحروف العربية فقط
  bool _isValidQuadArabicName(String name) {
    final cleaned = name.trim().replaceAll(RegExp(r'\s+'), ' ');
    final parts = cleaned.split(' ');
    if (parts.length < 4) return false;
    final arabicOnly = RegExp(r'^[\u0600-\u06FF\s]+$');
    return arabicOnly.hasMatch(cleaned);
  }

  // إرسال طلب تسجيل/تفعيل الوكيل إلى Supabase (ليظهر في لوحة المطور)
  Future<void> _sendRequestToDeveloper() async {
    if (!_isValidQuadArabicName(_nameController.text)) {
      _showMsg('يرجى إدخال الاسم الرباعي كاملاً بالحروف العربية فقط', true);
      return;
    }
    if (!_isPhoneValid) {
      _showMsg('الرجاء اختيار الرقم الصحيح', true);
      return;
    }

    setState(() => _isLoading = true);
    try {
      await _supabase.from('agents').upsert({
        'full_name_ar': _nameController.text.trim(),
        'country_code': _dialCode,
        'phone_number': _localPhone,
        'hwid': widget.deviceHwid,
        'is_online': true,
        'last_seen': DateTime.now().toIso8601String(),
      }, onConflict: 'hwid');

      _showMsg('تم إرسال بياناتك إلى المطور، يمكنك الآن مراسلته عبر الدردشة أو واتساب لاستلام السريال.', false);
    } catch (e) {
      _showMsg('خطأ في الاتصال بالسيرفر: $e', true);
    } finally {
      setState(() => _isLoading = false);
    }
  }

  // إرسال البيانات عبر واتساب للمطور
  Future<void> _openWhatsApp() async {
    if (!_isValidQuadArabicName(_nameController.text) || !_isPhoneValid) {
      _showMsg('أكمل الاسم الرباعي ورقم الهاتف الصحيح أولاً', true);
      return;
    }
    final text = Uri.encodeComponent(
      'طلب تفعيل وكيل - Onyx Nebras ERP\n'
      'الاسم: ${_nameController.text.trim()}\n'
      'الهاتف: $_dialCode$_localPhone\n'
      'معرف الجهاز: ${widget.deviceHwid}',
    );
    final url = Uri.parse('https://wa.me/967735114406?text=$text');
    await launchUrl(url, mode: LaunchMode.externalApplication);
  }

  // التحقق من سريال التفعيل المرسل من المطور
  Future<void> _verifyActivationSerial() async {
    final serial = _serialController.text.trim();
    if (serial.isEmpty) {
      _showMsg('يرجى لصق سريال التفعيل أولاً', true);
      return;
    }

    setState(() => _isLoading = true);
    try {
      final response = await _supabase
          .from('agents')
          .select()
          .eq('hwid', widget.deviceHwid)
          .eq('activation_serial', serial)
          .maybeSingle();

      if (response == null) {
        _showMsg('السريال غير صحيح أو غير مرتبط بهذا الجهاز', true);
        return;
      }

      // تحديث حالة الوكيل كمفعل
      await _supabase
          .from('agents')
          .update({'is_active': true, 'is_online': true})
          .eq('id', response['id']);

      _showMsg('تم تفعيل حساب الوكيل بنجاح!', false);
      widget.onActivated();
    } catch (e) {
      _showMsg('تعذر التحقق من السريال: $e', true);
    } finally {
      setState(() => _isLoading = false);
    }
  }

  void _showMsg(String msg, bool isError) {
    setState(() => _statusMessage = msg);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg, textDirection: TextDirection.rtl),
        backgroundColor: isError ? Colors.red.shade700 : Colors.teal.shade700,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFF101820),
        appBar: AppBar(
          title: const Text('تسجيل وتفعيل الموزع - Onyx Nebras'),
          backgroundColor: const Color(0xFF18222C),
          centerTitle: true,
        ),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // شعار النظام
              Center(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: Image.asset(
                    'packages/onyx_core/lib/logo/onyx_2.jpeg',
                    height: 95,
                    fit: BoxFit.contain,
                  ),
                ),
              ),
              const SizedBox(height: 20),

              // الاسم الرباعي بالعربي
              TextField(
                controller: _nameController,
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  labelText: 'اسم الوكيل رباعي (بالحروف العربية)',
                  labelStyle: const TextStyle(color: Colors.white70),
                  prefixIcon: const Icon(Icons.person, color: Colors.amber),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                ),
              ),
              const SizedBox(height: 15),

              // رقم الهاتف الذكي
              SmartPhoneInputField(
                label: 'رقم هاتف الوكيل',
                onChanged: (dial, local, isValid) {
                  _dialCode = dial;
                  _localPhone = local;
                  _isPhoneValid = isValid;
                },
              ),
              const SizedBox(height: 15),

              // معرف الجهاز (HWID)
              TextField(
                readOnly: true,
                controller: TextEditingController(text: widget.deviceHwid),
                style: const TextStyle(color: Colors.cyanAccent, fontWeight: FontWeight.bold),
                textDirection: TextDirection.ltr,
                decoration: InputDecoration(
                  labelText: 'معرف الجهاز (HWID)',
                  labelStyle: const TextStyle(color: Colors.white70),
                  prefixIcon: const Icon(Icons.devices, color: Colors.cyanAccent),
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.copy, color: Colors.white70),
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: widget.deviceHwid));
                      _showMsg('تم نسخ معرف الجهاز', false);
                    },
                  ),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                ),
              ),
              const SizedBox(height: 16),

              // أزرار إرسال الطلب عبر واتساب أو الدردشة المباشرة
              Row(
                children: [
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: _isLoading ? null : _openWhatsApp,
                      icon: const Icon(Icons.chat),
                      label: const Text('واتساب المطور'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.green.shade700,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: _isLoading ? null : _sendRequestToDeveloper,
                      icon: const Icon(Icons.support_agent),
                      label: const Text('دردشة المطور'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.teal.shade700,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 25),
              const Divider(color: Colors.white24),
              const SizedBox(height: 15),

              // خانة سريال التفعيل
              TextField(
                controller: _serialController,
                style: const TextStyle(color: Colors.amberAccent, fontWeight: FontWeight.bold),
                textDirection: TextDirection.ltr,
                decoration: InputDecoration(
                  labelText: 'الصق سريال التفعيل المستلم من المطور',
                  labelStyle: const TextStyle(color: Colors.white70),
                  prefixIcon: const Icon(Icons.vpn_key, color: Colors.amber),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                ),
              ),
              const SizedBox(height: 15),

              ElevatedButton(
                onPressed: _isLoading ? null : _verifyActivationSerial,
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.amber.shade700,
                  foregroundColor: Colors.black,
                  padding: const EdgeInsets.symmetric(vertical: 15),
                ),
                child: _isLoading
                    ? const CircularProgressIndicator(color: Colors.black)
                    : const Text(
                        'تفعيل الدخول الآن',
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                      ),
              ),

              if (_statusMessage != null) ...[
                const SizedBox(height: 12),
                Text(
                  _statusMessage!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white70, fontSize: 13),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
