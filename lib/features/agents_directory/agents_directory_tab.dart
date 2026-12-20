import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../realtime_chat/owner_chat_screen.dart';

class AgentsDirectoryTab extends StatefulWidget {
  const AgentsDirectoryTab({super.key});

  @override
  State<AgentsDirectoryTab> createState() => _AgentsDirectoryTabState();
}

class _AgentsDirectoryTabState extends State<AgentsDirectoryTab> {
  final _supabase = Supabase.instance.client;
  final _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  String _formatPresence(bool isOnline, String? lastSeenIso) {
    if (isOnline) return 'متصل الآن';
    if (lastSeenIso == null) return 'غير متصل';
    final dt = DateTime.tryParse(lastSeenIso)?.toLocal();
    if (dt == null) return 'غير متصل';
    final diff = DateTime.now().difference(dt);
    if (diff.inMinutes < 1) return 'آخر ظهور: الآن';
    if (diff.inMinutes < 60) return 'آخر ظهور: منذ ${diff.inMinutes} دقيقة';
    if (diff.inHours < 24) return 'آخر ظهور: منذ ${diff.inHours} ساعة';
    return 'آخر ظهور: منذ ${diff.inDays} يوم';
  }

  Future<void> _showAddAgentDialog() async {
    final nameCtrl = TextEditingController();
    final dialCtrl = TextEditingController(text: '+967');
    final phoneCtrl = TextEditingController();
    final hwidCtrl = TextEditingController();

    await showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: const Color(0xFF18222C),
          title: const Text('إضافة بيانات وكيل جديد', style: TextStyle(color: Colors.white)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(
                    labelText: 'الاسم الرباعي بالحروف العربية',
                    labelStyle: TextStyle(color: Colors.white70),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    SizedBox(
                      width: 80,
                      child: TextField(
                        controller: dialCtrl,
                        textDirection: TextDirection.ltr,
                        style: const TextStyle(color: Colors.white),
                        decoration: const InputDecoration(
                          labelText: 'المفتاح',
                          labelStyle: TextStyle(color: Colors.white70),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: phoneCtrl,
                        keyboardType: TextInputType.phone,
                        textDirection: TextDirection.ltr,
                        style: const TextStyle(color: Colors.white),
                        decoration: const InputDecoration(
                          labelText: 'رقم الهاتف',
                          labelStyle: TextStyle(color: Colors.white70),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: hwidCtrl,
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(color: Colors.cyanAccent),
                  decoration: const InputDecoration(
                    labelText: 'معرف جهاز الوكيل (HWID)',
                    labelStyle: TextStyle(color: Colors.white70),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('إلغاء', style: TextStyle(color: Colors.white54)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.amber.shade700,
                foregroundColor: Colors.black,
              ),
              onPressed: () async {
                final name = nameCtrl.text.trim();
                final phone = phoneCtrl.text.trim();
                final hwid = hwidCtrl.text.trim();
                if (name.isEmpty || phone.isEmpty || hwid.isEmpty) return;

                try {
                  final inserted = await _supabase.from('agents').upsert({
                    'full_name_ar': name,
                    'country_code': dialCtrl.text.trim(),
                    'phone_number': phone,
                    'hwid': hwid,
                    'is_active': false,
                    'last_seen': DateTime.now().toIso8601String(),
                  }, onConflict: 'hwid').select().single();

                  if (!mounted) return;
                  Navigator.pop(ctx);
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => OwnerChatScreen(
                        agentId: inserted['id'] as String,
                        agentName: inserted['full_name_ar'] as String,
                        agentHwid: inserted['hwid'] as String,
                      ),
                    ),
                  );
                } catch (e) {
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('خطأ: $e'), backgroundColor: Colors.red.shade700),
                  );
                }
              },
              child: const Text('حفظ وفتح الدردشة'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: Colors.amber.shade700,
        foregroundColor: Colors.black,
        onPressed: _showAddAgentDialog,
        icon: const Icon(Icons.person_add_alt_1),
        label: const Text('إضافة وكيل'),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: TextField(
              controller: _searchController,
              style: const TextStyle(color: Colors.white),
              onChanged: (v) => setState(() => _query = v.trim().toLowerCase()),
              decoration: InputDecoration(
                hintText: 'ابحث عن الوكيل بالاسم أو الرقم أو HWID...',
                hintStyle: const TextStyle(color: Colors.white54),
                prefixIcon: const Icon(Icons.search, color: Colors.amber),
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.clear, color: Colors.white54),
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _query = '');
                        },
                      ),
                filled: true,
                fillColor: const Color(0xFF18222C),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
          Expanded(
            child: StreamBuilder<List>>(
              stream: _supabase
                  .from('agents')
                  .stream(primaryKey: ['id'])
                  .order('last_seen', ascending: false),
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting && !snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator(color: Colors.amber));
                }
                if (snapshot.hasError) {
                  return Center(
                    child: Text('خطأ: ${snapshot.error}', style: const TextStyle(color: Colors.redAccent)),
                  );
                }

                final allAgents = snapshot.data ?? [];
                final filtered = allAgents.where((a) {
                  if (_query.isEmpty) return true;
                  final name = (a['full_name_ar'] as String? ?? '').toLowerCase();
                  final phone = '${a['country_code'] ?? ''}${a['phone_number'] ?? ''}'.toLowerCase();
                  final hwid = (a['hwid'] as String? ?? '').toLowerCase();
                  return name.contains(_query) || phone.contains(_query) || hwid.contains(_query);
                }).toList();

                if (filtered.isEmpty) {
                  return const Center(
                    child: Text('لا يوجد وكلاء مطابقون للبحث', style: TextStyle(color: Colors.white54)),
                  );
                }

                return ListView.builder(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 80),
                  itemCount: filtered.length,
                  itemBuilder: (context, index) {
                    final agent = filtered[index];
                    final isOnline = agent['is_online'] == true;
                    final isActive = agent['is_active'] == true;
                    final presence = _formatPresence(isOnline, agent['last_seen'] as String?);

                    return Card(
                      color: const Color(0xFF18222C),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      margin: const EdgeInsets.only(bottom: 10),
                      child: ListTile(
                        leading: Stack(
                          children: [
                            CircleAvatar(
                              backgroundColor: Colors.teal.shade800,
                              child: const Icon(Icons.person, color: Colors.white),
                            ),
                            Positioned(
                              bottom: 0,
                              right: 0,
                              child: Container(
                                width: 12,
                                height: 12,
                                decoration: BoxDecoration(
                                  color: isOnline ? Colors.greenAccent : Colors.grey,
                                  shape: BoxShape.circle,
                                  border: Border.all(color: const Color(0xFF18222C), width: 2),
                                ),
                              ),
                            ),
                          ],
                        ),
                        title: Row(
                          children: [
                            Expanded(
                              child: Text(
                                agent['full_name_ar'] as String? ?? '',
                                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                color: isActive
                                    ? Colors.teal.withValues(alpha: 0.25)
                                    : Colors.orange.withValues(alpha: 0.2),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                isActive ? 'مفعل' : 'بانتظار التفعيل',
                                style: TextStyle(
                                  color: isActive ? Colors.tealAccent : Colors.orangeAccent,
                                  fontSize: 11,
                                ),
                              ),
                            ),
                          ],
                        ),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const SizedBox(height: 4),
                            Text(
                              '${agent['country_code'] ?? ''}${agent['phone_number'] ?? ''}',
                              textDirection: TextDirection.ltr,
                              style: const TextStyle(color: Colors.white70, fontSize: 12),
                            ),
                            Text(
                              presence,
                              style: TextStyle(
                                color: isOnline ? Colors.greenAccent : Colors.white54,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                        trailing: IconButton(
                          tooltip: 'فتح الدردشة وإرسال السريال',
                          icon: const Icon(Icons.chat, color: Colors.amber),
                          onPressed: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => OwnerChatScreen(
                                  agentId: agent['id'] as String,
                                  agentName: agent['full_name_ar'] as String? ?? '',
                                  agentHwid: agent['hwid'] as String? ?? '',
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
