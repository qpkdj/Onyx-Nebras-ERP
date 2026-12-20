import 'dart:math';

import 'package:flutter/material.dart';
import 'package:onyx_core/phone_smart_parser.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../owner_utils.dart';

class AgentsManagementScreen extends StatefulWidget {
  final void Function(String agentId, String agentName) onOpenAgentChat;

  const AgentsManagementScreen({super.key, required this.onOpenAgentChat});

  @override
  State<AgentsManagementScreen> createState() => _AgentsManagementScreenState();
}

class _AgentsManagementScreenState extends State<AgentsManagementScreen> {
  final _supabase = Supabase.instance.client;
  late final Stream<List>> _agentsStream;

  @override
  void initState() {
    super.initState();
    _agentsStream = _supabase
        .from('agents')
        .stream(primaryKey: ['id'])
        .order('created_at', ascending: false);
  }

  bool _isRecentlyOnline(Map<String, dynamic> agent) {
    if (agent['is_online'] != true) return false;
    final raw = agent['last_seen_at'] ?? agent['last_seen'];
    final dt = DateTime.tryParse(raw?.toString() ?? '');
    if (dt == null) return true;
    return DateTime.now().difference(dt.toLocal()).inMinutes <= 10;
  }

  Future<void> _toggleActive(Map<String, dynamic> agent) async {
    final id = agent['id']?.toString() ?? '';
    final next = !(agent['is_active'] == true);
    try {
      await _supabase
          .from('agents')
          .update({'is_active': next})
          .eq('id', id);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذّر تعديل الحالة: $e')),
      );
    }
  }

  void _openAgentForm({Map<String, dynamic>? existing}) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: OwnerColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(context).viewInsets.bottom,
        ),
        child: _AgentFormSheet(existing: existing),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _openAgentForm(),
        backgroundColor: OwnerColors.gold,
        foregroundColor: Colors.black,
        icon: const Icon(Icons.person_add_rounded),
        label: const Text('تسجيل وكيل'),
      ),
      body: StreamBuilder<List>>(
        stream: _agentsStream,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
              child: Text(
                'خطأ في قراءة الوكلاء: ${snapshot.error}',
                style: const TextStyle(color: OwnerColors.danger),
              ),
            );
          }

          final agents = snapshot.data ?? const [];
          if (agents.isEmpty) {
            return const Center(
              child: Text(
                'لا يوجد وكلاء مسجلون بعد',
                style: TextStyle(color: OwnerColors.textMuted),
              ),
            );
          }

          return ListView.separated(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 88),
            itemCount: agents.length,
            separatorBuilder: (_, __) => const SizedBox(height: 10),
            itemBuilder: (context, index) {
              final a = agents[index];
              final id = a['id']?.toString() ?? '';
              final name =
                  (a['full_name_ar'] ?? a['full_name'] ?? 'موزع').toString();
              final role = (a['role'] ?? 'agent').toString();
              final isOwnerRole = role == 'owner';
              final isActive = a['is_active'] == true;
              final isOnline = _isRecentlyOnline(a);
              final used = (a['licenses_used'] as num?)?.toInt() ?? 0;
              final quota = (a['license_quota'] as num?)?.toInt() ?? 0;
              final ratio =
                  (!isOwnerRole && quota > 0) ? (used / quota).clamp(0.0, 1.0) : 0.0;
              final phone = (a['phone_e164'] ??
                      '${a['country_code'] ?? ''} ${a['phone_number'] ?? ''}')
                  .toString()
                  .trim();

              return Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: OwnerColors.surface,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: isActive
                        ? OwnerColors.border
                        : OwnerColors.danger.withAlpha(110),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Stack(
                          children: [
                            CircleAvatar(
                              backgroundColor: isOwnerRole
                                  ? OwnerColors.gold.withAlpha(45)
                                  : OwnerColors.teal.withAlpha(35),
                              child: Icon(
                                isOwnerRole
                                    ? Icons.admin_panel_settings_rounded
                                    : Icons.storefront_rounded,
                                color: isOwnerRole
                                    ? OwnerColors.gold
                                    : OwnerColors.teal,
                              ),
                            ),
                            Positioned(
                              bottom: 0,
                              left: 0,
                              child: Container(
                                width: 11,
                                height: 11,
                                decoration: BoxDecoration(
                                  color: isOnline
                                      ? OwnerColors.teal
                                      : OwnerColors.textMuted,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: OwnerColors.surface,
                                    width: 2,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                name,
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 15,
                                ),
                              ),
                              Text(
                                '${a['agent_code'] ?? '-'} • ${isOwnerRole ? 'مطور' : (role == 'distributor' ? 'موزع' : 'وكيل')} • ${isOnline ? 'متصل الآن' : 'غير متصل'}',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: isOnline
                                      ? OwnerColors.teal
                                      : OwnerColors.textMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (!isOwnerRole)
                          Switch(
                            value: isActive,
                            onChanged: (_) => _toggleActive(a),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (phone.isNotEmpty)
                      Text(
                        'الهاتف: $phone',
                        style: const TextStyle(
                          fontSize: 12,
                          color: OwnerColors.textMuted,
                        ),
                      ),
                    if (!isOwnerRole) ...[
                      const SizedBox(height: 8),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'الحصة المستخدمة: $used / $quota',
                            style: const TextStyle(fontSize: 12),
                          ),
                          Text(
                            'المتبقي: ${(quota - used) < 0 ? 0 : (quota - used)}',
                            style: const TextStyle(
                              fontSize: 12,
                              color: OwnerColors.gold,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 5),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: LinearProgressIndicator(
                          value: ratio,
                          minHeight: 6,
                          backgroundColor: OwnerColors.surfaceLight,
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        OutlinedButton.icon(
                          onPressed: () => _openAgentForm(existing: a),
                          icon: const Icon(Icons.edit_rounded, size: 16),
                          label: const Text('تعديل'),
                        ),
                        const SizedBox(width: 8),
                        if (!isOwnerRole)
                          FilledButton.icon(
                            onPressed: () => widget.onOpenAgentChat(id, name),
                            icon: const Icon(Icons.chat_rounded, size: 16),
                            label: const Text('مراسلة'),
                          ),
                      ],
                    ),
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class _AgentFormSheet extends StatefulWidget {
  final Map<String, dynamic>? existing;

  const _AgentFormSheet({this.existing});

  @override
  State<_AgentFormSheet> createState() => _AgentFormSheetState();
}

class _AgentFormSheetState extends State<_AgentFormSheet> {
  final _supabase = Supabase.instance.client;
  final _formKey = GlobalKey<FormState>();

  late final TextEditingController _nameCtrl;
  late final TextEditingController _codeCtrl;
  late final TextEditingController _phoneCtrl;
  late final TextEditingController _quotaCtrl;
  late final TextEditingController _hwidCtrl;
  late final TextEditingController _serialCtrl;
  late final TextEditingController _authUserIdCtrl;

  String _role = 'agent';
  bool _isActive = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _nameCtrl = TextEditingController(
      text: (e?['full_name_ar'] ?? e?['full_name'] ?? '').toString(),
    );
    _codeCtrl = TextEditingController(
      text: (e?['agent_code'] ?? _generateAgentCode()).toString(),
    );
    _phoneCtrl = TextEditingController(
      text: (e?['phone_e164'] ??
              '${e?['country_code'] ?? ''}${e?['phone_number'] ?? ''}')
          .toString(),
    );
    _quotaCtrl = TextEditingController(
      text: ((e?['license_quota'] as num?)?.toInt() ?? 10).toString(),
    );
    _hwidCtrl = TextEditingController(text: (e?['hwid'] ?? '').toString());
    _serialCtrl = TextEditingController(
      text: (e?['activation_serial'] ?? '').toString(),
    );
    _authUserIdCtrl = TextEditingController(
      text: (e?['auth_user_id'] ?? '').toString(),
    );
    _role = (e?['role'] ?? 'agent').toString();
    _isActive = e?['is_active'] != false;
  }

  String _generateAgentCode() {
    final code = 1000 + Random.secure().nextInt(9000);
    return 'AGT-$code';
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _codeCtrl.dispose();
    _phoneCtrl.dispose();
    _quotaCtrl.dispose();
    _hwidCtrl.dispose();
    _serialCtrl.dispose();
    _authUserIdCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    final authUuid = _authUserIdCtrl.text.trim();
    if (authUuid.isNotEmpty && !isUuid(authUuid)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('صيغة auth_user_id غير صحيحة')),
      );
      return;
    }

    setState(() => _saving = true);
    try {
      final parsedPhone = PhoneSmartParser.parse(
        _phoneCtrl.text.trim(),
        defaultIso: 'YE',
      );
      final name = _nameCtrl.text.trim();
      final quota = int.tryParse(_quotaCtrl.text.trim()) ?? 0;

      final payload = <String, dynamic>{
        'full_name_ar': name,
        'full_name': name,
        'agent_code': _codeCtrl.text.trim().toUpperCase(),
        'country_code': parsedPhone.dialCode,
        'country_iso': parsedPhone.isoCode,
        'phone_number': parsedPhone.nationalNumber,
        'phone_e164': parsedPhone.e164,
        'whatsapp_e164': parsedPhone.e164,
        'role': _role,
        'license_quota': quota,
        'is_active': _isActive,
        'hwid': _hwidCtrl.text.trim().isEmpty
            ? null
            : _hwidCtrl.text.trim().toUpperCase(),
        'activation_serial': _serialCtrl.text.trim().isEmpty
            ? null
            : _serialCtrl.text.trim().toUpperCase(),
        'auth_user_id': authUuid.isEmpty ? null : authUuid,
      };

      if (widget.existing == null) {
        payload['licenses_used'] = 0;
        await _supabase.from('agents').insert(payload);
      } else {
        await _supabase
            .from('agents')
            .update(payload)
            .eq('id', widget.existing!['id']);
      }

      if (!mounted) return;
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            widget.existing == null
                ? 'تم تسجيل الوكيل بنجاح'
                : 'تم تحديث بيانات الوكيل',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('خطأ أثناء الحفظ: $e')),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(18),
      child: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.existing == null
                  ? 'تسجيل وكيل / موزع جديد'
                  : 'تعديل بيانات الوكيل',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 14),
            TextFormField(
              controller: _nameCtrl,
              decoration: const InputDecoration(labelText: 'الاسم الكامل *'),
              validator: (v) =>
                  (v == null || v.trim().isEmpty) ? 'أدخل الاسم' : null,
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _codeCtrl,
                    decoration: const InputDecoration(labelText: 'كود الوكيل'),
                    validator: (v) =>
                        (v == null || v.trim().isEmpty) ? 'مطلوب' : null,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextFormField(
                    controller: _quotaCtrl,
                    keyboardType: TextInputType.number,
                    decoration:
                        const InputDecoration(labelText: 'حصة التفعيلات'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            TextFormField(
              controller: _phoneCtrl,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(
                labelText: 'رقم الهاتف (يدعم +967 أو المحلي) *',
              ),
              validator: (v) => (v == null || v.trim().length < 7)
                  ? 'أدخل رقم هاتف صحيح'
                  : null,
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              value: _role,
              decoration: const InputDecoration(labelText: 'الدور'),
              items: const [
                DropdownMenuItem(value: 'agent', child: Text('وكيل (agent)')),
                DropdownMenuItem(
                  value: 'distributor',
                  child: Text('موزع (distributor)'),
                ),
                DropdownMenuItem(value: 'owner', child: Text('مطور (owner)')),
              ],
              onChanged: (v) => setState(() => _role = v ?? 'agent'),
            ),
            const SizedBox(height: 10),
            TextFormField(
              controller: _hwidCtrl,
              decoration: const InputDecoration(
                labelText: 'بصمة جهاز الموزع HWID (اختياري)',
              ),
            ),
            const SizedBox(height: 10),
            TextFormField(
              controller: _serialCtrl,
              decoration: const InputDecoration(
                labelText: 'سريال تفعيل تطبيق الموزع (اختياري)',
              ),
            ),
            const SizedBox(height: 10),
            TextFormField(
              controller: _authUserIdCtrl,
              decoration: const InputDecoration(
                labelText: 'Auth User UUID من Supabase Auth (اختياري)',
              ),
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('الحساب نشط'),
              value: _isActive,
              onChanged: (v) => setState(() => _isActive = v),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              height: 46,
              child: FilledButton(
                onPressed: _saving ? null : _save,
                child: _saving
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text(
                        'حفظ البيانات',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
