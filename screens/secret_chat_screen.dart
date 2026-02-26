import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../services/chat_service.dart';

class SecretChatScreen extends StatefulWidget {
  final String receiverId;
  final String receiverName;

  const SecretChatScreen({
    super.key,
    required this.receiverId,
    required this.receiverName,
  });

  @override
  State<SecretChatScreen> createState() => _SecretChatScreenState();
}

class _SecretChatScreenState extends State<SecretChatScreen> {
  final ChatService _chatService = ChatService();
  final TextEditingController _msgController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  bool _isDeleting = false;

  String get chatId {
    final ids = [_chatService.uid, widget.receiverId]..sort();
    return 'secret_${ids.join('_')}';
  }

  List<Map<String, dynamic>> _messages = [];

  @override
  void initState() {
    super.initState();
    _createSecretChatDocument();
    _listenToSecretMessages();
  }

  Future<void> _createSecretChatDocument() async {
    try {
      await FirebaseFirestore.instance
          .collection('secret_chats')
          .doc(chatId)
          .set({
        'participants': [_chatService.uid, widget.receiverId],
        'createdAt': FieldValue.serverTimestamp(),
        'lastUpdated': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    } catch (e) {
      debugPrint("Create secret chat document error: $e");
    }
  }

  void _listenToSecretMessages() {
    FirebaseFirestore.instance
        .collection('secret_chats')
        .doc(chatId)
        .collection('messages')
    // ✅ OLD → NEW ORDER
        .orderBy('timestamp', descending: false)
        .limit(100)
        .snapshots()
        .listen(
          (snapshot) {
        if (!mounted) return;

        setState(() {
          _messages = snapshot.docs.map((doc) {
            final data = doc.data();
            return {
              'id': doc.id,
              'senderId': data['senderId'],
              'content': data['content'],
              'timestamp': (data['timestamp'] as Timestamp?)?.toDate() ??
                  DateTime.now(),
              'isMe': data['senderId'] == _chatService.uid,
            };
          }).toList();
        });

        // ✅ Auto scroll to bottom when new message comes
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_scrollController.hasClients) {
            _scrollController.animateTo(
              _scrollController.position.maxScrollExtent,
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeOut,
            );
          }
        });
      },
      onError: (error) {
        debugPrint("Secret messages listener error: $error");
        if (mounted) {
          _deleteSecretChatAndPop(); // Auto close if deleted by other side
        }
      },
    );
  }

  Future<void> _sendSecretMessage() async {
    final text = _msgController.text.trim();
    if (text.isEmpty) return;

    try {
      await FirebaseFirestore.instance
          .collection('secret_chats')
          .doc(chatId)
          .update({
        'lastUpdated': FieldValue.serverTimestamp(),
        'lastMessage': text,
        'lastSenderId': _chatService.uid,
      });

      await FirebaseFirestore.instance
          .collection('secret_chats')
          .doc(chatId)
          .collection('messages')
          .add({
        'senderId': _chatService.uid,
        'content': text,
        'timestamp': FieldValue.serverTimestamp(),
      });

      _msgController.clear();
    } catch (e) {
      debugPrint("Send message error: $e");
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text("Send failed: $e"),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  Future<void> _performDeletion() async {
    if (_isDeleting) return;
    setState(() => _isDeleting = true);

    try {
      final msgSnapshot = await FirebaseFirestore.instance
          .collection('secret_chats')
          .doc(chatId)
          .collection('messages')
          .get();

      final batch = FirebaseFirestore.instance.batch();
      for (var doc in msgSnapshot.docs) {
        batch.delete(doc.reference);
      }
      await batch.commit();

      await FirebaseFirestore.instance
          .collection('secret_chats')
          .doc(chatId)
          .delete();
    } catch (e) {
      debugPrint("Deletion error: $e");
    } finally {
      if (mounted) setState(() => _isDeleting = false);
    }
  }

  Future<void> _deleteSecretChatAndPop() async {
    await _performDeletion();
    if (mounted) Navigator.pop(context);
  }

  @override
  void dispose() {
    _msgController.dispose();
    _scrollController.dispose();
    _performDeletion();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        await _deleteSecretChatAndPop();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text("Secret Chat with ${widget.receiverName}"),
          backgroundColor: Colors.purple,
          actions: [
            if (_isDeleting)
              const Padding(
                padding: EdgeInsets.all(8.0),
                child: SizedBox(
                  width: 20,
                  height: 20,
                  child:
                  CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                ),
              )
            else
              IconButton(
                icon: const Icon(Icons.delete_forever, color: Colors.white),
                onPressed: _deleteSecretChatAndPop,
              ),
          ],
        ),
        body: Column(
          children: [
            Expanded(
              child: _messages.isEmpty
                  ? const Center(child: Text("Start a secret conversation"))
                  : ListView.builder(
                controller: _scrollController,
                itemCount: _messages.length,
                itemBuilder: (context, index) {
                  final msg = _messages[index]; // ✅ SIMPLE & CORRECT
                  final isMe = msg['isMe'] as bool;
                  final ts = msg['timestamp'] as DateTime;

                  return Align(
                    alignment: isMe
                        ? Alignment.centerRight
                        : Alignment.centerLeft,
                    child: Container(
                      margin: const EdgeInsets.all(8),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color:
                        isMe ? Colors.purple[400] : Colors.grey[300],
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        msg['content'],
                        style: TextStyle(
                            color:
                            isMe ? Colors.white : Colors.black87),
                      ),
                    ),
                  );
                },
              ),
            ),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _msgController,
                    decoration:
                    const InputDecoration(hintText: "Type secret message"),
                    onSubmitted: (_) => _sendSecretMessage(),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.send, color: Colors.purple),
                  onPressed: _sendSecretMessage,
                ),
              ],
            )
          ],
        ),
      ),
    );
  }
}