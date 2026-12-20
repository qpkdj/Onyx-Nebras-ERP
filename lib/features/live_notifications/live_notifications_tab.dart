import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class LiveNotificationsTab extends StatelessWidget {
  final void Function(int tabIndex) onOpenTab;

  const LiveNotificationsTab({super.key, required this.onOpenTab});

  String _formatTime(String? iso) {
    if (iso == null) return '';
    final dt = DateTime.tryParse(iso)?.toLocal();
    if (dt == null) return '';
    final d = '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
    final t = '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
    return '$d | $t';
  }

  Future<void> _markAsRead(String id) async {
    await Supabase.instance.client
        .from('owner_notifications')
        .update({'is_read': true})
        .eq('id', id);
  }

  Future<void> _markAllAsRead() async {
    await Supabase.instance.client
        .from('owner_notifications')
        .update({'is_read': true})
        .eq('is_read', false);
  }

  @override
  Widget build(BuildContext context) {
    final supabase = Supabase.instance.client;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'إشعارات الطلبات والتفعيلات',
                style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15),
              ),
              TextButton.icon(
                onPressed: _markAllAsRead,
                icon: const Icon(Icons.done_all, size: 18, color: Colors.amber),
                label: const Text('تعليم الكل كمقروء', style: TextStyle(color: Colors.amber)),
              ),
            ],
          ),
        ),
        Expanded(
          child: StreamBuilder<List>>(
            stream: supabase
                .from('owner_notifications')
                .stream(primaryKey: ['id'])
                .order('created_at', ascending: false),
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting && !snapshot.hasData) {
                return const Center(child: CircularProgressIndicator(color: Colors.amber));
              }
              if (snapshot.hasError) {
                return Center(
                  child: Text('خطأ في تحميل الإشعارات: ${snapshot.error}',
                      style: const TextStyle(color: Colors.redAccent)),
                );
              }
              final items = snapshot.data ?? [];
              if (items.isEmpty) {
                return const Center(
                  child: Text('لا توجد إشعارات حتى الآن', style: TextStyle(color: Colors.white54)),
                );
              }

              return ListView.builder(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                itemCount: items.length,
                itemBuilder: (context, index) {
                  final n = items[index];
                  final isRead = n['is_read'] == true;
                  final type = n['type'] as String? ?? 'new_user_activation';

                  IconData icon;
                  Color color;
                  int targetTab;

                  switch (type) {
                    case 'new_agent_request':
                      icon = Icons.person_add;
                      color = Colors.cyanAccent;
                      targetTab = 1;
                      break;
                    case 'chat_message':
                      icon = Icons.chat_bubble;
                      color = Colors.tealAccent;
                      targetTab = 1;
                      break;
                    default:
                      icon = Icons.verified;
                      color = Colors.amber;
                      targetTab = 2;
                  }

                  return Card(
                    color: isRead ? const Color(0xFF151E26) : const Color(0xFF1E2D3A),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: BorderSide(
                        color: isRead ? Colors.transparent : color.withValues(alpha: 0.5),
                      ),
                    ),
                    margin: const EdgeInsets.only(bottom: 10),
                    child: ListTile(
                      onTap: () async {
                        if (!isRead) await _markAsRead(n['id'] as String);
                        onOpenTab(targetTab);
                      },
                      leading: CircleAvatar(
                        backgroundColor: color.withValues(alpha: 0.15),
                        child: Icon(icon, color: color),
                      ),
                      title: Text(
                        n['title'] as String? ?? 'إشعار',
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: isRead ? FontWeight.normal : FontWeight.bold,
                        ),
                      ),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const SizedBox(height: 4),
                          Text(
                            n['body'] as String? ?? '',
                            style: const TextStyle(color: Colors.white70, fontSize: 13),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _formatTime(n['created_at'] as String?),
                            style: const TextStyle(color: Colors.white38, fontSize: 11),
                          ),
                        ],
                      ),
                      trailing: isRead
                          ? null
                          : const Icon(Icons.circle, size: 10, color: Colors.amber),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}
