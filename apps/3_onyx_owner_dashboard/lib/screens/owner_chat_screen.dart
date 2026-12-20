import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../owner_utils.dart';

class OwnerChatListScreen extends StatefulWidget {
  final void Function(String agentId, String agentName) onOpenAgentChat;

  const OwnerChatListScreen({super.key, required this.onOpenAgentChat});

  @override
  State<OwnerChatListScreen> createState() => _OwnerChatListScreenState();
}

class _OwnerChatListScreenState extends State<OwnerChatListScreen> {
  final _supabase = Supabase.instance.client;
  late final Stream<List>> _agentsStream;
  late final Stream<List>> _messagesStream;

  @override
  void initState() {
    super.initState();
    _agentsStream = _supabase
        .from('agents')
        .stream(primaryKey: ['id'])
        .order('created_at', ascending: false);

    _messagesStream = _supabase
        .from('chat_messages')
        .stream(primaryKey: ['id'])
        .order('created_at', ascending: false);
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List>>(
      stream: _agentsStream,
      builder: (context, agentSnap) {
        if (agentSnap.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        final agents = (agentSnap.data ?? const [])
            .where((a) => a['role']?.toString() != 'owner')
            .toList();

        return StreamBuilder<List>>(
          stream: _messagesStream,
          builder: (context, msgSnap) {
            final messages = msgSnap.data ?? const [];

            final lastByAgent = <String, Map<String, dynamic>>{};
            final unreadByAgent = <String, int>{};

            for (final m in messages) {
              final aid = m['agent_id']?.toString() ?? '';
              if (aid.isEmpty) continue;
              lastByAgent.putIfAbsent(aid, () => m);
              if (m['sender_role']?.toString() == 'agent' &&
                  m['is_read'] != true) {
                unreadByAgent[aid] = (unreadByAgent[aid] ?? 0) + 1;
              }
            }

            if (agents.isEmpty) {
              return const Center(
                child: Text(
                  'أضف وكيلاً أولاً لبدء المراسلة',
                  style: TextStyle(color: OwnerColors.textMuted),
                ),
              );
            }

            return ListView.separated(
              padding: const EdgeInsets.all(12),
              itemCount: agents.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (context, index) {
                final a = agents[index];
                final id = a['id']?.toString() ?? '';
                final name =
                    (a['full_name_ar'] ?? a['full_name'] ?? 'موزع').toString();
                final lastMsg = lastByAgent[id];
                final unread = unreadByAgent[id] ?? 0;

                return Material(
                  color: OwnerColors.surface,
                  borderRadius: BorderRadius.circular(14),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () => widget.onOpenAgentChat(id, name),
                    child: Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: unread > 0
                              ? OwnerColors.gold.withAlpha(130)
                              : OwnerColors.border,
                        ),
                      ),
                      child: Row(
                        children: [
                          CircleAvatar(
                            backgroundColor: OwnerColors.teal.withAlpha(35),
                            child: Text(
                              name.isNotEmpty ? name.characters.first : 'م',
                              style: const TextStyle(color: OwnerColors.teal),
                            ),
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
                                const SizedBox(height: 3),
                                Text(
                                  lastMsg == null
                                      ? 'لا توجد رسائل بعد'
                                      : (lastMsg['message_text'] ?? '')
                                          .toString(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: OwnerColors.textMuted,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (unread > 0)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: OwnerColors.gold,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Text(
                                '$unread',
                                style: const TextStyle(
                                  color: Colors.black,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12,
                                ),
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
        );
      },
    );
  }
}

class OwnerChatConversationScreen extends StatefulWidget {
  final String agentId;
  final String agentName;

  const OwnerChatConversationScreen({
    super.key,
    required this.agentId,
    required this.agentName,
  });

  @override
  State<OwnerChatConversationScreen> createState() =>
      _OwnerChatConversationScreenState();
}

class _OwnerChatConversationScreenState
    extends State<OwnerChatConversationScreen> {
  final _supabase = Supabase.instance.client;
  final _msgCtrl = TextEditingController();
  final _markingReadIds = <String>{};

  late final Stream<List>> _stream;
  bool _isSerialPayload = false;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _stream = _supabase
        .from('chat_messages')
        .stream(primaryKey: ['id'])
        .eq('agent_id', widget.agentId)
        .order('created_at', ascending: true);
  }

  @override
  void dispose() {
    _msgCtrl.dispose();
    super.dispose();
  }

  Future<void> _markUnreadIncoming(List> messages) async {
    for (final m in messages) {
      final id = m['id']?.toString() ?? '';
      if (id.isEmpty) continue;
      if (m['sender_role']?.toString() == 'agent' &&
          m['is_read'] != true &&
          !_markingReadIds.contains(id)) {
        _markingReadIds.add(id);
        try {
          await _supabase
              .from('chat_messages')
              .update({'is_read': true})
              .eq('id', id);
        } catch (_) {
          _markingReadIds.remove(id);
        }
      }
    }
  }

  Future<void> _sendMessage() async {
    final text = _msgCtrl.text.trim();
    if (text.isEmpty || _sending) return;

    setState(() => _sending = true);
    try {
      await _supabase.from('chat_messages').insert({
        'agent_id': widget.agentId,
        'sender_role': 'owner',
        'message_text': text,
        'is_serial_payload': _isSerialPayload,
        'is_read': false,
      });
      _msgCtrl.clear();
      if (mounted && _isSerialPayload) {
        setState(() => _isSerialPayload = false);
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('فشل إرسال الرسالة: $e')),
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(widget.agentName, style: const TextStyle(fontSize: 16)),
              const Text(
                'محادثة مباشرة — chat_messages',
                style: TextStyle(fontSize: 11, color: OwnerColors.textMuted),
              ),
            ],
          ),
        ),
        body: Column(
          children: [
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
                        'خطأ في تحميل المحادثة: ${snapshot.error}',
                        style: const TextStyle(color: OwnerColors.danger),
                      ),
                    );
                  }

                  final messages = snapshot.data ?? const [];
                  if (messages.isNotEmpty) {
                    WidgetsBinding.instance.addPostFrameCallback(
                      (_) => _markUnreadIncoming(messages),
                    );
                  }

                  if (messages.isEmpty) {
                    return const Center(
                      child: Text(
                        'لا توجد رسائل بعد. ابدأ المحادثة أدناه.',
                        style: TextStyle(color: OwnerColors.textMuted),
                      ),
                    );
                  }

                  return ListView.builder(
                    padding: const EdgeInsets.all(12),
                    itemCount: messages.length,
                    itemBuilder: (context, index) {
                      final m = messages[index];
                      final isOwner = m['sender_role']?.toString() == 'owner';
                      final isSerial = m['is_serial_payload'] == true;
                      final body = (m['message_text'] ?? '').toString();

                      return Align(
                        alignment: isOwner
                            ? Alignment.centerRight
                            : Alignment.centerLeft,
                        child: Container(
                          margin: const EdgeInsets.symmetric(vertical: 4),
                          padding: const EdgeInsets.all(12),
                          constraints: BoxConstraints(
                            maxWidth: MediaQuery.of(context).size.width * 0.8,
                          ),
                          decoration: BoxDecoration(
                            color: isSerial
                                ? OwnerColors.gold.withAlpha(35)
                                : (isOwner
                                    ? OwnerColors.teal.withAlpha(42)
                                    : OwnerColors.surfaceLight),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: isSerial
                                  ? OwnerColors.gold
                                  : OwnerColors.border,
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (isSerial)
                                const Padding(
                                  padding: EdgeInsets.only(bottom: 4),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.vpn_key_rounded,
                                        size: 14,
                                        color: OwnerColors.gold,
                                      ),
                                      SizedBox(width: 4),
                                      Text(
                                        'حمولة سريال تفعيل',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.bold,
                                          color: OwnerColors.gold,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              SelectableText(body),
                              const SizedBox(height: 6),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    formatOnyxDateTime(m['created_at']),
                                    style: const TextStyle(
                                      fontSize: 10,
                                      color: OwnerColors.textMuted,
                                    ),
                                  ),
                                  if (isSerial) ...[
                                    const SizedBox(width: 8),
                                    InkWell(
                                      onTap: () => copyTextWithSnack(
                                        context,
                                        body,
                                        'تم نسخ السريال',
                                      ),
                                      child: const Icon(
                                        Icons.copy_rounded,
                                        size: 14,
                                        color: OwnerColors.gold,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              color: OwnerColors.surface,
              child: SafeArea(
                top: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        FilterChip(
                          avatar: const Icon(Icons.vpn_key_rounded, size: 16),
                          label: const Text('إرسال كسريال تفعيل'),
                          selected: _isSerialPayload,
                          onSelected: (v) =>
                              setState(() => _isSerialPayload = v),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _msgCtrl,
                            minLines: 1,
                            maxLines: 4,
                            decoration: InputDecoration(
                              hintText: _isSerialPayload
                                  ? 'الصق سريال التفعيل هنا...'
                                  : 'اكتب رسالتك للموزع...',
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        IconButton.filled(
                          onPressed: _sending ? null : _sendMessage,
                          style: IconButton.styleFrom(
                            backgroundColor: OwnerColors.gold,
                            foregroundColor: Colors.black,
                          ),
                          icon: _sending
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.send_rounded),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
