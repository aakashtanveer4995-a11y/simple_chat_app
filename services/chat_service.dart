import 'dart:io';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class ChatService {
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  final FirebaseAuth _auth = FirebaseAuth.instance;
  final SupabaseClient _supabase = Supabase.instance.client;

  String get uid => _auth.currentUser!.uid;

  DocumentReference<Map<String, dynamic>> chatRef(String chatId) =>
      _firestore.collection('chats').doc(chatId);

  /* =========================
   * ENSURE CHAT EXISTS
   * ========================= */
  Future<void> ensureChatExists({
    required String chatId,
    required String otherUserId,
  }) async {
    final ref = chatRef(chatId);
    final doc = await ref.get();

    if (!doc.exists) {
      await ref.set({
        'participants': [uid, otherUserId],
        'createdAt': FieldValue.serverTimestamp(),
        'lastMessage': '',
        'lastMessageTime': FieldValue.serverTimestamp(),
        'lastSenderId': '',
        'pinnedBy': [],
        'archivedBy': [],
      });
    }
  }

  /* =========================
   * SEND TEXT MESSAGE
   * ========================= */
  Future<void> sendTextMessage({
    required String chatId,
    required String otherUserId,
    required String text,
    String? replyTo,
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;

    await ensureChatExists(
      chatId: chatId,
      otherUserId: otherUserId,
    );

    final msgRef = chatRef(chatId).collection('messages').doc();

    await msgRef.set({
      'senderId': uid,
      'type': 'text',
      'content': trimmed,
      'replyTo': replyTo,
      'timestamp': FieldValue.serverTimestamp(),
      'seenBy': [uid],
      'status': 'sent',
      'reactions': {},
    });

    await _updateChatMeta(chatId, trimmed);
  }

  /* =========================
   * SEND IMAGE
   * ========================= */
  Future<void> sendImageMessage({
    required String chatId,
    required String otherUserId,
    required File imageFile,
    String? replyTo,
  }) async {
    await ensureChatExists(
      chatId: chatId,
      otherUserId: otherUserId,
    );

    final path =
        'chat_images/${DateTime.now().millisecondsSinceEpoch}.jpg';

    await _supabase.storage
        .from('chat_files')
        .uploadBinary(path, await imageFile.readAsBytes());

    final url =
    _supabase.storage.from('chat_files').getPublicUrl(path);

    final msgRef = chatRef(chatId).collection('messages').doc();

    await msgRef.set({
      'senderId': uid,
      'type': 'image',
      'content': url,
      'replyTo': replyTo,
      'timestamp': FieldValue.serverTimestamp(),
      'seenBy': [uid],
      'status': 'sent',
      'reactions': {},
    });

    await _updateChatMeta(chatId, '📷 Photo');
  }

  /* =========================
   * SEND VOICE
   * ========================= */
  Future<void> sendVoiceMessage({
    required String chatId,
    required String otherUserId,
    required File voiceFile,
    required int durationSeconds,
    String? replyTo,
  }) async {
    await ensureChatExists(
      chatId: chatId,
      otherUserId: otherUserId,
    );

    final path =
        'chat_voices/${DateTime.now().millisecondsSinceEpoch}.aac';

    await _supabase.storage
        .from('chat_files')
        .uploadBinary(path, await voiceFile.readAsBytes());

    final url =
    _supabase.storage.from('chat_files').getPublicUrl(path);

    final msgRef = chatRef(chatId).collection('messages').doc();

    await msgRef.set({
      'senderId': uid,
      'type': 'voice',
      'content': url,
      'duration': durationSeconds,
      'replyTo': replyTo,
      'timestamp': FieldValue.serverTimestamp(),
      'seenBy': [uid],
      'status': 'sent',
      'reactions': {},
    });

    await _updateChatMeta(chatId, '🎤 Voice message');
  }

  /* =========================
   * MARK AS SEEN (FIXED VERSION)
   * ========================= */
  Future<void> markMessagesAsSeen(String chatId) async {
    final currentUid = uid;

    // Dusre bande ke messages fetch karo
    final snap = await chatRef(chatId)
        .collection('messages')
        .where('senderId', isNotEqualTo: currentUid)
        .limit(200) // safety ke liye limit, zarurat pade to badha dena
        .get();

    if (snap.docs.isEmpty) return;

    final batch = _firestore.batch();

    for (final doc in snap.docs) {
      final data = doc.data();
      final seenBy = data['seenBy'] as List<dynamic>? ?? [];

      // Agar already seen hai to skip
      if (seenBy.contains(currentUid)) continue;

      // Nahi dekha to add kar do
      batch.update(doc.reference, {
        'seenBy': FieldValue.arrayUnion([currentUid]),
        'status': 'seen',
      });
    }

    await batch.commit();
  }

  /* =========================
   * ADD REACTION SAFE
   * ========================= */
  Future<void> addReaction({
    required String chatId,
    required String messageId,
    required String emoji,
  }) async {
    final ref = chatRef(chatId)
        .collection('messages')
        .doc(messageId);

    await ref.update({
      'reactions.$emoji': FieldValue.increment(1),
    });
  }

  /* =========================
   * DELETE MESSAGE
   * ========================= */
  Future<void> deleteMessage(
      String chatId, String messageId) async {
    await chatRef(chatId)
        .collection('messages')
        .doc(messageId)
        .delete();
  }

  /* =========================
   * UPDATE CHAT META
   * ========================= */
  Future<void> _updateChatMeta(
      String chatId, String preview) async {
    await chatRef(chatId).update({
      'lastMessage': preview,
      'lastMessageTime': FieldValue.serverTimestamp(),
      'lastSenderId': uid,
    });
  }

  /* =========================
   * TYPING
   * ========================= */
  Future<void> setTyping(String chatId, bool typing) async {
    await chatRef(chatId).set(
      {'typing_$uid': typing},
      SetOptions(merge: true),
    );
  }
}