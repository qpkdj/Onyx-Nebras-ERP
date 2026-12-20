import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:onyx_core/phone_smart_parser.dart';

class UserActivatorScreen extends StatefulWidget {
  final String agentId;
  final String agentName;

  const UserActivatorScreen({
    super.key,
    required this.agentId,
    required this.agentName,
  });

  @override
  State<UserActivatorScreen> createState() => _UserActivatorScreenState();
}

class _UserActivatorScreenState extends State<UserActivatorScreen> {
  final _supabase = Supabase.instance.client;
  final _picker = ImagePicker();

  final _fullNameController = TextEditingController();
  final _nationalIdController = TextEditingController();
  final _googleAccountController = TextEditingController();
  final _hwidController = TextEditingController();

  List> _sectors = [];
  String? _selectedSectorId;
  String _selectedPlatform = 'windows'; // windows أو android

  String _dialCode = '+967';
  String _localPhone = '';
  bool _isPhoneValid = false;

  File? _idFrontImage;
  File? _idBackImage;

  bool _isLoading = false;
  String? _generatedSerial;

  @override
  void initState() {
    super.initState();
    _loadSectors();
  }

  Future<void> _loadSectors() async {
    try {
      final data = await _supabase.from('sectors').select('id, name_ar');
      setState(() {
        _sectors = List>.from(data);
        if (_sectors.isNotEmpty) {
          _selectedSectorId = _sectors.first['id'] as String;
        }
      });
    } catch (e) {
      _showMsg('تعذر تحميل القطاعات: $e', true);
    }
  }

  Future<void> _pickImage({required bool isFront}) async {
    final picked = await _picker.pickImage(
      source: ImageSource.camera,
      imageQuality: 70,
    );
    if (picked == null) return;
    setState(() {
      if (isFront) {
        _idFrontImage = File(picked.path);
      } else {
        _idBackImage = File(picked.path);
      }
    });
  }

  // توليد سريال فريد مرتبط بمعرف الجهاز والقطاع
  String _generateSerial(String hwid, String sectorId) {
    final salt = 'ONYX_NEBRAS_2026_${DateTime.now().millisecondsSinceEpoch}';
    final bytes = utf8.encode('$hwid|$sectorId|$salt');
    final hash = sha256.convert(bytes).toString().toUpperCase();
    return 'ONX-${hash.substring(0, 4)}-${hash.substring(4, 8)}-${hash.substring(8, 12)}-${hash.substring(12, 16)}';
  }

  Future<String?> _uploadIdImage(File file, String path) async {
    await _supabase.storage.from('identity_cards').upload(path, file);
    return _supabase.storage.from('identity_cards').createSignedUrl(path, 60 * 60 * 24 * 365);
  }

  Future<void> _activateAndSync() async {
    if (_selectedSectorId == null) {
      _showMsg('يرجى اختيار القطاع', true);
      return;
    }
    if (_fullNameController.text.trim().isEmpty || _nationalIdController.text.trim().isEmpty) {
      _showMsg('يرجى إدخال الاسم الكامل والرقم الوطني', true);
      return;
    }
    if (!_isPhoneValid) {
      _showMsg('الرجاء اختيار الرقم الصحيح', true);
      return;
    }
    if (_hwidController.text.trim().isEmpty) {
      _showMsg('يرجى إدخال معرف جهاز المستخدم', true);
      return;
    }
    if (_idFrontImage == null || _idBackImage == null) {
      _showMsg('يرجى إرفاق صورتي الوجه الأمامي والخلفي للبطاقة أو الجواز', true);
      return;
    }

    setState(() => _isLoading = true);
    try {
      final timestamp = DateTime.now().millisecondsSinceEpoch;
      final nationalId = _nationalIdController.text.trim();
      final frontUrl = await _uploadIdImage(
        _idFrontImage!,
        '${widget.agentId}/${nationalId}_front_$timestamp.jpg',
      );
      final backUrl = await _uploadIdImage(
        _idBackImage!,
        '${widget.agentId}/${nationalId}_back_$timestamp.jpg',
      );

      final serial = _generateSerial(_hwidController.text.trim(), _selectedSectorId!);

      // إدخال العملية في جدول التفعيلات (يقوم التريجر بإشعار لوحة المطور تلقائياً)
      await _supabase.from('erp_activations').insert({
        'agent_id': widget.agentId,
        'sector_id': _selectedSectorId,
        'full_name_id': _fullNameController.text.trim(),
        'national_id': nationalId,
        'id_front_url': frontUrl,
        'id_back_url': backUrl,
        'country_code': _dialCode,
        'phone_number': _localPhone,
        'google_account': _googleAccountController.text.trim(),
        'device_hwid': _hwidController.text.trim(),
        'platform': _selectedPlatform,
        'license_serial': serial,
      });

      setState(() => _generatedSerial = serial);
      _showMsg('تم التفعيل والمزامنة بنجاح وإشعار المطور!', false);
    } catch (e) {
      _showMsg('حدث خطأ أثناء التفعيل: $e', true);
    } finally {
      setState(() => _isLoading = false);
    }
  }

  Future<void> _sendSerialViaWhatsApp() async {
    if (_generatedSerial == null) return;
    final cleanPhone = '$_dialCode$_localPhone'.replaceAll('+', '');
    final message = Uri.encodeComponent(
      'تم تفعيل نظام Onyx Nebras ERP بنجاح\n'
      'العميل: ${_fullNameController.text.trim()}\n'
      'الموزع المعتمد: ${widget.agentName}\n'
      'معرف الجهاز: ${_hwidController.text.trim()}\n'
      'سريال التفعيل:\n$_generatedSerial',
    );
    final url = Uri.parse('https://wa.me/$cleanPhone?text=$message');
    await launchUrl(url, mode: LaunchMode.externalApplication);
  }

  void _showMsg(String msg, bool isError) {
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
          title: const Text('تفعيل مستخدم جديد - Onyx Nebras'),
          backgroundColor: const Color(0xFF18222C),
        ),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // اختيار القطاع
              DropdownButtonFormField<String>(
                value: _selectedSectorId,
                dropdownColor: const Color(0xFF18222C),
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  labelText: 'اختر القطاع',
                  labelStyle: const TextStyle(color: Colors.white70),
                  prefixIcon: const Icon(Icons.category, color: Colors.amber),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                ),
                items: _sectors
                    .map(
                      (s) => DropdownMenuItem(
                        value: s['id'] as String,
                        child: Text(s['name_ar'] as String),
                      ),
                    )
                    .toList(),
                onChanged: (v) => setState(() => _selectedSectorId = v),
              ),
              const SizedBox(height: 12),

              // الاسم كما في البطاقة أو الجواز
              TextField(
                controller: _fullNameController,
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  labelText: 'الاسم الكامل كما في البطاقة الشخصية أو الجواز',
                  labelStyle: const TextStyle(color: Colors.white70),
                  prefixIcon: const Icon(Icons.badge, color: Colors.amber),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                ),
              ),
              const SizedBox(height: 12),

              // الرقم الوطني
              TextField(
                controller: _nationalIdController,
                keyboardType: TextInputType.number,
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  labelText: 'الرقم الوطني',
                  labelStyle: const TextStyle(color: Colors.white70),
                  prefixIcon: const Icon(Icons.credit_card, color: Colors.amber),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                ),
              ),
              const SizedBox(height: 12),

              // صورتي الوجه الأمامي والخلفي للهوية
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => _pickImage(isFront: true),
                      icon: Icon(
                        _idFrontImage == null ? Icons.camera_alt : Icons.check_circle,
                        color: _idFrontImage == null ? Colors.white70 : Colors.greenAccent,
                      ),
                      label: const Text('صورة الأمام'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => _pickImage(isFront: false),
                      icon: Icon(
                        _idBackImage == null ? Icons.camera_alt : Icons.check_circle,
                        color: _idBackImage == null ? Colors.white70 : Colors.greenAccent,
                      ),
                      label: const Text('صورة الخلف'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),

              // رقم هاتف المستخدم الذكي
              SmartPhoneInputField(
                label: 'رقم هاتف المستخدم',
                onChanged: (dial, local, isValid) {
                  _dialCode = dial;
                  _localPhone = local;
                  _isPhoneValid = isValid;
                },
              ),
              const SizedBox(height: 12),

              // حساب جوجل
              TextField(
                controller: _googleAccountController,
                keyboardType: TextInputType.emailAddress,
                textDirection: TextDirection.ltr,
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  labelText: 'حساب جوجل (Google Account)',
                  labelStyle: const TextStyle(color: Colors.white70),
                  prefixIcon: const Icon(Icons.email, color: Colors.cyanAccent),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                ),
              ),
              const SizedBox(height: 12),

              // نوع جهاز المستخدم (ويندوز / أندرويد)
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'windows', label: Text('حاسوب Windows'), icon: Icon(Icons.laptop)),
                  ButtonSegment(value: 'android', label: Text('جوال Android'), icon: Icon(Icons.phone_android)),
                ],
                selected: {_selectedPlatform},
                onSelectionChanged: (s) => setState(() => _selectedPlatform = s.first),
              ),
              const SizedBox(height: 12),

              // معرف جهاز المستخدم
              TextField(
                controller: _hwidController,
                textDirection: TextDirection.ltr,
                style: const TextStyle(color: Colors.cyanAccent),
                decoration: InputDecoration(
                  labelText: 'معرف جهاز المستخدم (HWID)',
                  labelStyle: const TextStyle(color: Colors.white70),
                  prefixIcon: const Icon(Icons.memory, color: Colors.cyanAccent),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                ),
              ),
              const SizedBox(height: 18),

              // زر التفعيل والمزامنة
              ElevatedButton.icon(
                onPressed: _isLoading ? null : _activateAndSync,
                icon: const Icon(Icons.verified_user),
                label: _isLoading
                    ? const CircularProgressIndicator(color: Colors.black)
                    : const Text('تفعيل وتوليد السريال أونلاين', style: TextStyle(fontWeight: FontWeight.bold)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.amber.shade700,
                  foregroundColor: Colors.black,
                  padding: const EdgeInsets.symmetric(vertical: 15),
                ),
              ),

              // عرض السريال المولد وزر الإرسال عبر واتساب
              if (_generatedSerial != null) ...[
                const SizedBox(height: 20),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFF18222C),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.amber),
                  ),
                  child: Column(
                    children: [
                      const Text('سريال التفعيل الجاهز:', style: TextStyle(color: Colors.white70)),
                      const SizedBox(height: 6),
                      SelectableText(
                        _generatedSerial!,
                        style: const TextStyle(
                          color: Colors.amberAccent,
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () {
                                Clipboard.setData(ClipboardData(text: _generatedSerial!));
                                _showMsg('تم نسخ السريال', false);
                              },
                              icon: const Icon(Icons.copy),
                              label: const Text('نسخ'),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: ElevatedButton.icon(
                              onPressed: _sendSerialViaWhatsApp,
                              icon: const Icon(Icons.send),
                              label: const Text('إرسال واتساب'),
                              style: ElevatedButton.styleFrom(backgroundColor: Colors.green.shade700),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
