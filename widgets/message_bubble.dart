import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

class MessageBubble extends StatelessWidget {
  final String messageId;
  final bool isMe;
  final Map<String, dynamic> message;
  final VoidCallback onReply;
  final VoidCallback? onImageTap;
  final VoidCallback? onVoiceTap;
  final bool showSeen;

  const MessageBubble({
    super.key,
    required this.messageId,
    required this.isMe,
    required this.message,
    required this.onReply,
    this.onImageTap,
    this.onVoiceTap,
    this.showSeen = false,
  });

  @override
  Widget build(BuildContext context) {
    final type = message['type'] ?? 'text';
    final content = message['content'] ?? '';
    final reactions =
        message['reactions'] as Map<String, dynamic>? ?? {};
    final replyTo = message['replyTo'];

    final seenBy = message['seenBy'] as List<dynamic>? ?? [];
    final isSeen = seenBy.length > 1;

    final chatId = message['chatId'] ?? '';

    return GestureDetector(
      onLongPress:
      chatId.isNotEmpty ? () => _showOptions(context, chatId) : null,
      onHorizontalDragEnd: (_) => onReply(),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Align(
              alignment: isMe
                  ? Alignment.centerRight
                  : Alignment.centerLeft,
              child: Container(
                margin:
                const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: isMe
                      ? Colors.blue[400]
                      : Colors.grey[300],
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Column(
                  crossAxisAlignment: isMe
                      ? CrossAxisAlignment.end
                      : CrossAxisAlignment.start,
                  children: [
                    if (replyTo != null)
                      Container(
                        padding: const EdgeInsets.all(6),
                        margin:
                        const EdgeInsets.only(bottom: 6),
                        decoration: BoxDecoration(
                          color: Colors.white24,
                          borderRadius:
                          BorderRadius.circular(6),
                        ),
                        child: Text(
                          replyTo,
                          style:
                          const TextStyle(fontSize: 12),
                        ),
                      ),
                    _buildContent(type, content),
                    const SizedBox(height: 6),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (reactions.isNotEmpty)
                          Wrap(
                            spacing: 4,
                            children:
                            reactions.entries.map((e) {
                              return Text(
                                  '${e.key} ${e.value}');
                            }).toList(),
                          ),
                        if (isMe && showSeen)
                          Padding(
                            padding:
                            const EdgeInsets.only(left: 6),
                            child: Icon(
                              isSeen
                                  ? Icons.done_all
                                  : Icons.done,
                              size: 16,
                              color: isSeen
                                  ? Colors.lightBlueAccent
                                  : Colors.white,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildContent(String type, String content) {
    if (type == 'image') {
      return Image.network(
        content,
        width: 180,
        fit: BoxFit.cover,
      );
    }
    if (type == 'voice') {
      return const Text("🎤 Voice message");
    }
    return Text(content);
  }

  void _showOptions(BuildContext context, String chatId) {
    showModalBottomSheet(
      context: context,
      builder: (_) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: ['❤️', '😂', '👍', '🔥']
                .map((emoji) => ListTile(
              title: Text(emoji,
                  style:
                  const TextStyle(fontSize: 24)),
              onTap: () {
                FirebaseFirestore.instance
                    .collection('chats')
                    .doc(chatId)
                    .collection('messages')
                    .doc(messageId)
                    .update({
                  'reactions.$emoji':
                  FieldValue.increment(1),
                });
                Navigator.pop(context);
              },
            ))
                .toList(),
          ),
        );
      },
    );
  }
}