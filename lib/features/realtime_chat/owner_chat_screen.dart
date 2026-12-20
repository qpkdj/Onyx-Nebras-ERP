import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class OwnerChatScreen extends StatefulWidget {
  final String agentId;
  final String agentName;
  final String agentHwid;

  const OwnerChatScreen({
    super.key,
    required this.agentId,
    required this.agentName,
    required this.agentHwid,
  });

  @override
  State<OwnerChatScreen> createState() => _OwnerChatScreenState();
}

class _OwnerChatScreenState extends State<OwnerChatScreen> {
  final _supabase = Supabase.instance.client;
  final _messageController = TextEditingController();
  bool _isSending = false;

  @override
  void initState() {
    super.initState();
    _markAgentMessagesRead();
  }

  @override
  void dispose() {
    _messageController.dispose();
    super.dispose();
  }

  Future<void> _markAgentMessagesRead() async {
    await _supabase
        .from('chat_messages')
        .update({'is_read': true})
        .eq('agent_id', widget.agentId)
        .eq('sender_role', 'agent')
        .eq('is_read', false);
  }

  String _generateAgentSerial(String hwid) {
    final salt = 'ONYX_AGENT_KEY_2026_${DateTime.now().millisecondsSinceEpoch}';
    final hash = sha256.convert(utf8.encode('$hwid|$salt')).toString().toUpperCase();
    return 'AGX-${hash.substring(0, 4)}-${hash.substring(4, 8)}-${hash.substring(8, 12)}-${hash.substring(12, 16)}';
  }

  Future<void> _sendMessage({String? customText, bool isSerial = false}) async {
    final text = (customText ?? _messageController.text).trim();
    if (text.isEmpty) return;

    setState(() => _isSending = true);
    try {
      await _supabase.from('chat_messages').insert({
        'agent_id': widget.agentId,
        'sender_role': 'owner',
        'message_text': text,
        'is_serial_payload': isSerial,
      });
      if (!isSerial) _messageController.clear();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('فشل إرسال الرسالة: $e'), backgroundColor: Colors.red.shade700),
      );
    } finally {
      if (mounted) setState(() => _isSending = false);
    }
  }

  // توليد سريال التفعيل للوكيل وحفظه في السيرفر وإرساله داخل الدردشة
  Future<void> _issueAndSendSerial() async {
    final serial = _generateAgentSerial(widget.agentHwid);
    setState(() => _isSending = true);
    try {
      await _supabase
          .from('agents')
          .update({'activation_serial': serial})
          .eq('id', widget.agentId);

      await _sendMessage(customText: serial, isSerial: true);

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('تم توليد سريال الوكيل وإرساله عبر الدردشة'),
          backgroundColor: Colors.teal.shade700,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('خطأ أثناء إصدار السريال: $e'), backgroundColor: Colors.red.shade700),
      );
    } finally {
      if (mounted) setState(() => _isSending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFF101820),
        appBar: AppBar(
          backgroundColor: const Color(0xFF18222C),
          title: StreamBuilder<List>>(
            stream: _supabase
                .from('agents')
                .stream(primaryKey: ['id'])
                .eq('id', widget.agentId),
            builder: (context, snapshot) {
              final row = snapshot.data?.isNotEmpty == true ? snapshot.data!.first : null;
              final isOnline = row?['is_online'] == true;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(widget.agentName, style: const TextStyle(fontSize: 15)),
                  Text(
                    isOnline ? 'متصل الآن' : 'غير متصل',
                    style: TextStyle(
                      fontSize: 11,
                      color: isOnline ? Colors.greenAccent : Colors.white54,
                    ),
                  ),
                ],
              );
            },
          ),
          actions: [
            IconButton(
              tooltip: 'توليد وإرسال سريال التفعيل عبر الدردشة',
              onPressed: _isSending ? null : _issueAndSendSerial,
              icon: const Icon(Icons.vpn_key, color: Colors.amber),
            ),
          ],
        ),
        body: Column(
          children: [
            Expanded(
              child: StreamBuilder<List>>(
                stream: _supabase
                    .from('chat_messages')
                    .stream(primaryKey: ['id'])
                    .eq('agent_id', widget.agentId)
                    .order('created_at', ascending: true),
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting && !snapshot.hasData) {
                    return const Center(child: CircularProgressIndicator(color: Colors.amber));
                  }
                  final messages = snapshot.data ?? [];
                  if (messages.isEmpty) {
                    return const Center(
                      child: Text(
                        'ابدأ المحادثة مع الوكيل أو اضغط أيقونة المفتاح لإرسال السريال',
                        style: TextStyle(color: Colors.white54),
                      ),
                    );
                  }

                  return ListView.builder(
                    padding: const EdgeInsets.all(12),
                    itemCount: messages.length,
                    itemBuilder: (context, index) {
                      final msg = messages[index];
                      final isOwner = msg['sender_role'] == 'owner';
                      final isSerial = msg['is_serial_payload'] == true;
                      final text = msg['message_text'] as String? ?? '';

                      return Align(
                        alignment: isOwner ? Alignment.centerRight : Alignment.centerLeft,
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.all(12),
                          constraints: BoxConstraints(
                            maxWidth: MediaQuery.of(context).size.width * 0.78,
                          ),
                          decoration: BoxDecoration(
                            color: isSerial
                                ? const Color(0xFF231F10)
                                : (isOwner ? Colors.teal.shade800 : const Color(0xFF1F2B36)),
                            borderRadius: BorderRadius.circular(12),
                            border: isSerial ? Border.all(color: Colors.amber) : null,
                          ),
                          child: isSerial
                              ? Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text(
                                      'سريال تفعيل الوكيل:',
                                      style: TextStyle(color: Colors.amber, fontSize: 12),
                                    ),
                                    const SizedBox(height: 6),
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Flexible(
                                          child: SelectableText(
                                            text,
                                            textDirection: TextDirection.ltr,
                                            style: const TextStyle(
                                              color: Colors.amberAccent,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                        ),
                                        IconButton(
                                          icon: const Icon(Icons.copy, size: 18, color: Colors.white70),
                                          onPressed: () {
                                            Clipboard.setData(ClipboardData(text: text));
                                            ScaffoldMessenger.of(context).showSnackBar(
                                              const SnackBar(content: Text('تم نسخ السريال')),
                                            );
                                          },
                                        ),
                                      ],
                                    ),
                                  ],
                                )
                              : Text(text, style: const TextStyle(color: Colors.white, fontSize: 14)),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
            Container(
              color: const Color(0xFF18222C),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: SafeArea(
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _messageController,
                        style: const TextStyle(color: Colors.white),
                        decoration: InputDecoration(
                          hintText: 'اكتب رسالتك للوكيل...',
                          hintStyle: const TextStyle(color: Colors.white54),
                          filled: true,
                          fillColor: const Color(0xFF101820),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(24),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    CircleAvatar(
                      backgroundColor: Colors.amber.shade700,
                      child: IconButton(
                        onPressed: _isSending ? null : () => _sendMessage(),
                        icon: const Icon(Icons.send, color: Colors.black),
                      ),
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
