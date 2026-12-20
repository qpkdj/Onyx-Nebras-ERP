import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../owner_utils.dart';

class NotificationsScreen extends StatefulWidget {
  final ValueChanged<String> onOpenActivation;
  final ValueChanged<String> onOpenAgentChat;

  const NotificationsScreen({
    super.key,
    required this.onOpenActivation,
    required this.onOpenAgentChat,
  });

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  final _supabase = Supabase.instance.client;
  late final Stream<List>> _stream;
  bool _onlyUnread = false;

  @override
  void initState() {
    super.initState();
    _stream = _supabase
        .from('owner_notifications')
        .stream(primaryKey: ['id'])
        .order('created_at', ascending: false);
  }

  Future<void> _markAsRead(String id) async {
    try {
      await _supabase
          .from('owner_notifications')
          .update({'is_read': true})
          .eq('id', id);
    } catch (_) {}
  }

  Future<void> _markAllRead() async {
    try {
      await _supabase
          .from('owner_notifications')
          .update({'is_read': true})
          .eq('is_read', false);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تم تحديد جميع الإشعارات كمقروءة')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذّر التحديث: $e')),
      );
    }
  }

  Future<void> _handleTap(Map<String, dynamic> notif) async {
    final id = notif['id']?.toString() ?? '';
    if (id.isNotEmpty && notif['is_read'] != true) {
      await _markAsRead(id);
    }

    final type = notif['type']?.toString() ?? '';
    final relatedId = notif['related_id']?.toString() ?? '';
    if (relatedId.isEmpty) return;

    if (type == 'new_activation') {
      widget.onOpenActivation(relatedId);
      return;
    }

    if (type == 'chat_message' || type == 'serial_message') {
      try {
        final msg = await _supabase
            .from('chat_messages')
            .select('agent_id')
            .eq('id', relatedId)
            .maybeSingle();
        final agentId = msg?['agent_id']?.toString() ?? '';
        if (agentId.isNotEmpty) {
          widget.onOpenAgentChat(agentId);
        }
      } catch (_) {}
    }
  }

  IconData _iconForType(String type) {
    switch (type) {
      case 'new_activation':
        return Icons.verified_user_rounded;
      case 'serial_message':
        return Icons.vpn_key_rounded;
      case 'chat_message':
        return Icons.chat_rounded;
      default:
        return Icons.notifications_rounded;
    }
  }

  Color _colorForType(String type) {
    switch (type) {
      case 'new_activation':
        return OwnerColors.teal;
      case 'serial_message':
        return OwnerColors.gold;
      case 'chat_message':
        return const Color(0xFF42A5F5);
      default:
        return OwnerColors.textMuted;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
          child: Row(
            children: [
              FilterChip(
                label: const Text('الكل'),
                selected: !_onlyUnread,
                onSelected: (_) => setState(() => _onlyUnread = false),
              ),
              const SizedBox(width: 8),
              FilterChip(
                label: const Text('غير مقروءة'),
                selected: _onlyUnread,
                onSelected: (_) => setState(() => _onlyUnread = true),
              ),
              const Spacer(),
              TextButton.icon(
                onPressed: _markAllRead,
                icon: const Icon(Icons.done_all_rounded, size: 18),
                label: const Text('قراءة الكل'),
              ),
            ],
          ),
        ),
        Expanded(
          child: StreamBuilder<List>>(
            stream: _stream,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return Center(
                  child: Text(
                    'خطأ في قراءة الإشعارات: ${snapshot.error}',
                    style: const TextStyle(color: OwnerColors.danger),
                  ),
                );
              }

              final allRows = snapshot.data ?? const [];
              final rows = _onlyUnread
                  ? allRows.where((r) => r['is_read'] != true).toList()
                  : allRows;

              if (rows.isEmpty) {
                return const Center(
                  child: Text(
                    'لا توجد إشعارات حالياً',
                    style: TextStyle(color: OwnerColors.textMuted),
                  ),
                );
              }

              return ListView.separated(
                padding: const EdgeInsets.all(12),
                itemCount: rows.length,
                separatorBuilder: (_, __) => const SizedBox(height: 8),
                itemBuilder: (context, index) {
                  final n = rows[index];
                  final type = n['type']?.toString() ?? '';
                  final isUnread = n['is_read'] != true;
                  final accent = _colorForType(type);

                  return Material(
                    color: isUnread
                        ? OwnerColors.surfaceLight
                        : OwnerColors.surface,
                    borderRadius: BorderRadius.circular(14),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () => _handleTap(n),
                      child: Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: isUnread
                                ? accent.withAlpha(140)
                                : OwnerColors.border,
                          ),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            CircleAvatar(
                              backgroundColor: accent.withAlpha(35),
                              child: Icon(_iconForType(type), color: accent),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          n['title']?.toString() ?? 'إشعار',
                                          style: TextStyle(
                                            fontWeight: isUnread
                                                ? FontWeight.bold
                                                : FontWeight.w500,
                                          ),
                                        ),
                                      ),
                                      if (isUnread)
                                        Container(
                                          width: 8,
                                          height: 8,
                                          decoration: const BoxDecoration(
                                            color: OwnerColors.gold,
                                            shape: BoxShape.circle,
                                          ),
                                        ),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    n['body']?.toString() ?? '',
                                    style: const TextStyle(
                                      color: OwnerColors.textMuted,
                                      fontSize: 13,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    formatOnyxDateTime(n['created_at']),
                                    style: const TextStyle(
                                      color: OwnerColors.textMuted,
                                      fontSize: 11,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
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
