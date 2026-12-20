import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class ActivationsAuditTab extends StatefulWidget {
  const ActivationsAuditTab({super.key});

  @override
  State<ActivationsAuditTab> createState() => _ActivationsAuditTabState();
}

class _ActivationsAuditTabState extends State<ActivationsAuditTab> {
  final _supabase = Supabase.instance.client;
  RealtimeChannel? _channel;
  List> _rows = [];
  bool _isLoading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _fetchActivations();
    _channel = _supabase
        .channel('erp_activations_audit')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'erp_activations',
          callback: (_) => _fetchActivations(),
        )
        .subscribe();
  }

  @override
  void dispose() {
    if (_channel != null) _supabase.removeChannel(_channel!);
    super.dispose();
  }

  Future<void> _fetchActivations() async {
    try {
      final data = await _supabase
          .from('erp_activations')
          .select('*, agents(full_name_ar), sectors(name_ar)')
          .order('created_at', ascending: false);

      if (!mounted) return;
      setState(() {
        _rows = List>.from(data);
        _isLoading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _isLoading = false;
      });
    }
  }

  Future<void> _verifyActivation(String id) async {
    await _supabase
        .from('erp_activations')
        .update({'is_verified_by_owner': true})
        .eq('id', id);
    await _fetchActivations();
  }

  void _previewImage(String title, String? url) {
    if (url == null || url.isEmpty) return;
    showDialog(
      context: context,
      builder: (_) => Directionality(
        textDirection: TextDirection.rtl,
        child: Dialog(
          backgroundColor: const Color(0xFF18222C),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppBar(
                title: Text(title, style: const TextStyle(fontSize: 15)),
                backgroundColor: const Color(0xFF101820),
                automaticallyImplyLeading: false,
                actions: [
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              SizedBox(
                height: 360,
                child: InteractiveViewer(
                  child: Image.network(
                    url,
                    fit: BoxFit.contain,
                    loadingBuilder: (_, child, progress) => progress == null
                        ? child
                        : const Center(child: CircularProgressIndicator(color: Colors.amber)),
                    errorBuilder: (_, __, ___) => const Center(
                      child: Text('تعذر تحميل الصورة', style: TextStyle(color: Colors.redAccent)),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator(color: Colors.amber));
    }
    if (_error != null) {
      return Center(
        child: Text('خطأ في تحميل التفعيلات: $_error', style: const TextStyle(color: Colors.redAccent)),
      );
    }
    if (_rows.isEmpty) {
      return const Center(
        child: Text('لا توجد عمليات تفعيل مسجلة بعد', style: TextStyle(color: Colors.white54)),
      );
    }

    return RefreshIndicator(
      onRefresh: _fetchActivations,
      child: ListView.builder(
        padding: const EdgeInsets.all(12),
        itemCount: _rows.length,
        itemBuilder: (context, index) {
          final r = _rows[index];
          final agentMap = r['agents'] as Map<String, dynamic>?;
          final sectorMap = r['sectors'] as Map<String, dynamic>?;
          final verified = r['is_verified_by_owner'] == true;

          return Card(
            color: const Color(0xFF18222C),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(
                color: verified ? Colors.teal.withValues(alpha: 0.5) : Colors.amber.withValues(alpha: 0.4),
              ),
            ),
            margin: const EdgeInsets.only(bottom: 12),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          r['full_name_id'] as String? ?? '',
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15),
                        ),
                      ),
                      Chip(
                        backgroundColor: verified ? Colors.teal.shade900 : Colors.orange.shade900,
                        label: Text(
                          verified ? 'تم الاعتماد' : 'قيد المراجعة',
                          style: const TextStyle(color: Colors.white, fontSize: 11),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text('الموزع: ${agentMap?['full_name_ar'] ?? 'مباشر'}',
                      style: const TextStyle(color: Colors.cyanAccent, fontSize: 13)),
                  Text('القطاع: ${sectorMap?['name_ar'] ?? r['sector_id']}',
                      style: const TextStyle(color: Colors.white70, fontSize: 13)),
                  Text('الرقم الوطني: ${r['national_id'] ?? ''}',
                      style: const TextStyle(color: Colors.white70, fontSize: 13)),
                  Text('الهاتف: ${r['country_code'] ?? ''}${r['phone_number'] ?? ''}',
                      style: const TextStyle(color: Colors.white70, fontSize: 13)),
                  Text('المنصة: ${r['platform'] ?? ''} | HWID: ${r['device_hwid'] ?? ''}',
                      style: const TextStyle(color: Colors.white54, fontSize: 12)),
                  const SizedBox(height: 6),
                  SelectableText(
                    'السريال: ${r['license_serial'] ?? ''}',
                    style: const TextStyle(color: Colors.amberAccent, fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => _previewImage('الوجه الأمامي للهوية', r['id_front_url'] as String?),
                          icon: const Icon(Icons.credit_card, size: 18),
                          label: const Text('أمام الهوية'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => _previewImage('الوجه الخلفي للهوية', r['id_back_url'] as String?),
                          icon: const Icon(Icons.flip_to_back, size: 18),
                          label: const Text('خلف الهوية'),
                        ),
                      ),
                    ],
                  ),
                  if (!verified) ...[
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.teal.shade700,
                          foregroundColor: Colors.white,
                        ),
                        onPressed: () => _verifyActivation(r['id'] as String),
                        icon: const Icon(Icons.check_circle),
                        label: const Text('اعتماد وتوثيق التفعيل'),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
