import 'dart:io';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:flutter_sound/flutter_sound.dart';
import 'package:path_provider/path_provider.dart';
import 'package:just_audio/just_audio.dart';
import 'package:intl/intl.dart';
import 'package:photo_view/photo_view.dart';

import '../services/chat_service.dart';
import '../services/auth_service.dart';
import 'secret_chat_screen.dart';
import 'login_screen.dart';
import 'other_user_profile_screen.dart';

class ChatScreen extends StatefulWidget {
  final String receiverId;
  final String receiverName;

  const ChatScreen({
    super.key,
    required this.receiverId,
    required this.receiverName,
  });

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final ChatService _chatService = ChatService();
  final AuthService _authService = AuthService();

  final TextEditingController _msgController = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  final FlutterSoundRecorder _recorder = FlutterSoundRecorder();
  final AudioPlayer _audioPlayer = AudioPlayer();

  bool _isRecording = false;
  int _recordingSeconds = 0;
  Timer? _recordingTimer;

  Timer? _typingDebounceTimer;
  Timer? _reactionUpdateTimer;

  String? _typingUser;
  String? _lastSeenText;

  String? _replyToMessageId;
  String? _replyPreview;
  Map<String, dynamic>? _replyToMessageData;

  final Map<String, List<String>> _messageReactions = {};
  final Map<String, bool> _showReactions = {};

  List<DocumentSnapshot> _cachedMessages = [];
  Map<String, List<String>> _pendingReactionUpdates = {};

  // Voice playback state
  final Map<String, bool> _isPlaying = {};
  final Map<String, Duration> _currentPosition = {};

  String get chatId => ([_chatService.uid, widget.receiverId]..sort()).join('_');

  @override
  void initState() {
    super.initState();
    _initRecorder();
    _chatService.markMessagesAsSeen(chatId);
    _listenTypingAndPresence();
    _msgController.addListener(_handleTyping);
    _loadReactions();
  }

  Future<void> _initRecorder() async {
    await Permission.microphone.request();
    await _recorder.openRecorder();
  }

  void _listenTypingAndPresence() {
    FirebaseFirestore.instance.collection('chats').doc(chatId).snapshots().listen((snap) {
      if (!snap.exists || !mounted) return;
      final data = snap.data()!;
      final key = 'typing_${widget.receiverId}';
      setState(() => _typingUser = data[key] == true ? widget.receiverName : null);
    });

    FirebaseFirestore.instance.collection('users').doc(widget.receiverId).snapshots().listen((snap) {
      if (!snap.exists || !mounted) return;
      final ts = snap.data()!['lastActive'] as Timestamp?;
      if (ts == null) return;
      final diff = DateTime.now().difference(ts.toDate());
      setState(() {
        _lastSeenText = diff.inMinutes < 5 ? 'Online' : 'Last seen ${DateFormat('dd MMM, HH:mm').format(ts.toDate())}';
      });
    });
  }

  void _handleTyping() {
    _typingDebounceTimer?.cancel();
    _typingDebounceTimer = Timer(const Duration(milliseconds: 500), () {
      _chatService.setTyping(chatId, _msgController.text.trim().isNotEmpty);
    });
  }

  void _loadReactions() {
    FirebaseFirestore.instance
        .collection('chats')
        .doc(chatId)
        .collection('reactions')
        .limit(100)
        .snapshots()
        .listen((snap) {
      if (!mounted) return;

      Map<String, List<String>> newReactions = {};
      for (var doc in snap.docs) {
        final data = doc.data() as Map<String, dynamic>;
        final messageId = data['messageId'] as String?;
        final reaction = data['reaction'] as String?;
        if (messageId == null || reaction == null) continue;

        newReactions.putIfAbsent(messageId, () => []).add(reaction);
      }

      _pendingReactionUpdates = newReactions;

      _reactionUpdateTimer?.cancel();
      _reactionUpdateTimer = Timer(const Duration(milliseconds: 500), () {
        if (!mounted) return;

        bool hasChanges = _messageReactions.length != _pendingReactionUpdates.length ||
            !_messageReactions.keys.every((key) =>
            _pendingReactionUpdates.containsKey(key) &&
                _listEquals(_messageReactions[key]!, _pendingReactionUpdates[key]!));

        if (hasChanges) {
          setState(() {
            _messageReactions.clear();
            _messageReactions.addAll(_pendingReactionUpdates);
          });
        }
      });
    });
  }

  bool _listEquals<T>(List<T> a, List<T> b) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  Future<void> _sendText() async {
    final text = _msgController.text.trim();
    if (text.isEmpty) return;

    _msgController.clear();
    _scrollToBottom();

    setState(() {
      _replyToMessageId = null;
      _replyPreview = null;
      _replyToMessageData = null;
    });

    _chatService.sendTextMessage(
      chatId: chatId,
      otherUserId: widget.receiverId,
      text: text,
      replyTo: _replyToMessageId,
    ).catchError((e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Message send failed: $e')),
        );
      }
    });
  }

  Future<void> _captureAndSendImage() async {
    try {
      await Permission.camera.request();
      if (await Permission.camera.isDenied) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Camera permission denied')),
          );
        }
        return;
      }

      showModalBottomSheet(
        context: context,
        builder: (context) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.camera_alt),
                title: const Text('Take Photo'),
                onTap: () async {
                  Navigator.pop(context);
                  await _takePhotoWithCamera();
                },
              ),
              ListTile(
                leading: const Icon(Icons.photo_library),
                title: const Text('Choose from Gallery'),
                onTap: () async {
                  Navigator.pop(context);
                  await _sendImage();
                },
              ),
              ListTile(
                leading: const Icon(Icons.cancel, color: Colors.grey),
                title: const Text('Cancel', style: TextStyle(color: Colors.grey)),
                onTap: () => Navigator.pop(context),
              ),
            ],
          ),
        ),
      );
    } catch (e) {
      print('Camera error: $e');
    }
  }

  Future<void> _takePhotoWithCamera() async {
    final picker = ImagePicker();
    final picked = await picker.pickImage(
      source: ImageSource.camera,
      imageQuality: 85,
      maxWidth: 1080,
      maxHeight: 1080,
    );

    if (picked == null) return;

    try {
      await _chatService.sendImageMessage(
        chatId: chatId,
        otherUserId: widget.receiverId,
        imageFile: File(picked.path),
        replyTo: _replyToMessageId,
      );
      _scrollToBottom();
      setState(() {
        _replyToMessageId = null;
        _replyPreview = null;
        _replyToMessageData = null;
      });
    } catch (e) {
      print('Image send error: $e');
    }
  }

  Future<void> _sendImage() async {
    final picker = ImagePicker();
    final picked = await picker.pickImage(source: ImageSource.gallery);
    if (picked == null) return;

    try {
      await _chatService.sendImageMessage(
        chatId: chatId,
        otherUserId: widget.receiverId,
        imageFile: File(picked.path),
        replyTo: _replyToMessageId,
      );
      _scrollToBottom();
      setState(() {
        _replyToMessageId = null;
        _replyPreview = null;
        _replyToMessageData = null;
      });
    } catch (e) {
      print('Image send error: $e');
    }
  }

  Future<void> _toggleVoice() async {
    if (_isRecording) {
      final path = await _recorder.stopRecorder();
      _recordingTimer?.cancel();
      setState(() => _isRecording = false);

      if (path != null) {
        await _chatService.sendVoiceMessage(
          chatId: chatId,
          otherUserId: widget.receiverId,
          voiceFile: File(path),
          durationSeconds: _recordingSeconds,
          replyTo: _replyToMessageId,
        );
        await File(path).delete();
      }

      _scrollToBottom();
      setState(() {
        _recordingSeconds = 0;
        _replyToMessageId = null;
        _replyPreview = null;
        _replyToMessageData = null;
      });
    } else {
      final dir = await getTemporaryDirectory();
      final path = '${dir.path}/voice_${DateTime.now().millisecondsSinceEpoch}.aac';

      await _recorder.startRecorder(toFile: path);
      _recordingSeconds = 0;

      _recordingTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() => _recordingSeconds++);
      });

      setState(() => _isRecording = true);
    }
  }

  Future<void> _reactToMessage(String messageId, String reaction) async {
    await FirebaseFirestore.instance
        .collection('chats')
        .doc(chatId)
        .collection('reactions')
        .doc('${messageId}_${_chatService.uid}')
        .set({
      'messageId': messageId,
      'userId': _chatService.uid,
      'reaction': reaction,
      'timestamp': FieldValue.serverTimestamp(),
    });
  }

  Future<void> _removeReaction(String messageId) async {
    await FirebaseFirestore.instance
        .collection('chats')
        .doc(chatId)
        .collection('reactions')
        .doc('${messageId}_${_chatService.uid}')
        .delete();
  }

  void _setReply(String messageId, String message, String senderName) {
    setState(() {
      _replyToMessageId = messageId;
      _replyPreview = message.length > 30 ? '${message.substring(0, 30)}...' : message;
      _replyToMessageData = {'id': messageId, 'message': message, 'senderName': senderName};
    });
    _msgController.text = '';
    _msgController.selection = TextSelection.collapsed(offset: 0);
  }

  void _clearReply() {
    setState(() {
      _replyToMessageId = null;
      _replyPreview = null;
      _replyToMessageData = null;
    });
  }

  void _showReactionPicker(String messageId, Offset position) {
    setState(() => _showReactions[messageId] = true);

    final overlay = Overlay.of(context);
    late OverlayEntry overlayEntry;

    overlayEntry = OverlayEntry(
      builder: (context) => Positioned(
        left: position.dx - 60,
        top: position.dy - 60,
        child: Material(
          elevation: 4,
          borderRadius: BorderRadius.circular(20),
          child: Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
              boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.1), blurRadius: 10, spreadRadius: 2)],
            ),
            child: Row(
              children: ['❤️', '😂', '😮', '😢', '👍', '👎']
                  .map((reaction) => GestureDetector(
                onTap: () {
                  _reactToMessage(messageId, reaction);
                  overlayEntry.remove();
                  setState(() => _showReactions.remove(messageId));
                },
                child: Padding(
                  padding: const EdgeInsets.all(4.0),
                  child: Text(reaction, style: const TextStyle(fontSize: 24)),
                ),
              ))
                  .toList(),
            ),
          ),
        ),
      ),
    );

    overlay.insert(overlayEntry);

    Future.delayed(const Duration(seconds: 3), () {
      overlayEntry.remove();
      if (mounted) setState(() => _showReactions.remove(messageId));
    });
  }

  void _showMessageInfo(String messageId, Map<String, dynamic> msg) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Message Info'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Sent: ${DateFormat('dd MMM yyyy, hh:mm a').format((msg['timestamp'] as Timestamp).toDate())}'),
            if (msg['seen'] == true) ...[
              const SizedBox(height: 8),
              const Text('Seen', style: TextStyle(color: Colors.green)),
            ],
            if (_messageReactions[messageId]?.isNotEmpty == true) ...[
              const SizedBox(height: 8),
              const Text('Reactions:', style: TextStyle(fontWeight: FontWeight.bold)),
              Wrap(
                spacing: 4,
                children: (_messageReactions[messageId] ?? []).map((r) => Text(r, style: const TextStyle(fontSize: 20))).toList(),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
        ],
      ),
    );
  }

  bool _shouldShowDateSeparator(List<DocumentSnapshot> messages, int index) {
    if (index == 0) return true;
    if (index >= messages.length) return false;

    final current = messages[index].data() as Map<String, dynamic>?;
    final previous = messages[index - 1].data() as Map<String, dynamic>?;

    if (current == null || previous == null) return false;

    final currentTs = current['timestamp'] as Timestamp?;
    final previousTs = previous['timestamp'] as Timestamp?;

    if (currentTs == null || previousTs == null) return false;

    final currentDate = currentTs.toDate();
    final previousDate = previousTs.toDate();

    return currentDate.day != previousDate.day ||
        currentDate.month != previousDate.month ||
        currentDate.year != previousDate.year;
  }

  String _formatDate(DateTime date) {
    final today = DateTime.now();
    final yesterday = today.subtract(const Duration(days: 1));

    if (date.year == today.year && date.month == today.month && date.day == today.day) return 'Today';
    if (date.year == yesterday.year && date.month == yesterday.month && date.day == yesterday.day) return 'Yesterday';
    return DateFormat('dd MMM yyyy').format(date);
  }

  Widget _buildTypingDot(int index) {
    return AnimatedContainer(
      duration: Duration(milliseconds: 300 + (index * 100)),
      margin: const EdgeInsets.symmetric(horizontal: 2),
      width: 4,
      height: 4,
      decoration: const BoxDecoration(color: Colors.blue, shape: BoxShape.circle),
    );
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(0, duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
      }
    });
  }

  Widget _buildRecordingTimer() {
    if (!_isRecording) return const SizedBox.shrink();

    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8),
      color: Colors.red.withOpacity(0.1),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.mic, color: Colors.red, size: 20),
          const SizedBox(width: 8),
          Text(
            'Recording: $_recordingSeconds s',
            style: const TextStyle(
              color: Colors.red,
              fontSize: 16,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _recorder.closeRecorder();
    _audioPlayer.dispose();
    _msgController.dispose();
    _scrollController.dispose();
    _chatService.setTyping(chatId, false);
    _typingDebounceTimer?.cancel();
    _reactionUpdateTimer?.cancel();
    _recordingTimer?.cancel();
    super.dispose();
  }

  Widget _buildMessageBubble(DocumentSnapshot doc, int index, List<DocumentSnapshot> allMessages) {
    final msg = doc.data() as Map<String, dynamic>?;
    if (msg == null) return const SizedBox.shrink();

    final messageId = doc.id;
    final isMe = msg['senderId'] == _chatService.uid;
    final timestampRaw = msg['timestamp'] as Timestamp?;
    final timestamp = timestampRaw?.toDate() ?? DateTime.now();
    final timeStr = timestampRaw != null ? DateFormat('HH:mm').format(timestamp) : '--:--';
    final messageContent = msg['content'] as String? ?? '[No content]';
    final messageType = msg['type'] as String? ?? 'text';
    final senderName = msg['senderName'] as String? ?? 'Unknown';

    final reactions = _messageReactions[messageId] ?? [];
    final hasReactions = reactions.isNotEmpty;
    final shouldShowDate = _shouldShowDateSeparator(allMessages, index);

    Widget content;
    if (messageType == 'image') {
      content = GestureDetector(
        onTap: () {
          showDialog(
            context: context,
            builder: (context) => Dialog(
              backgroundColor: Colors.transparent,
              insetPadding: EdgeInsets.zero,
              child: SizedBox(
                width: MediaQuery.of(context).size.width,
                height: MediaQuery.of(context).size.height,
                child: Stack(
                  children: [
                    PhotoView(
                      imageProvider: NetworkImage(messageContent),
                      minScale: PhotoViewComputedScale.contained,
                      maxScale: PhotoViewComputedScale.covered * 2,
                    ),
                    Positioned(
                      top: 40,
                      right: 20,
                      child: IconButton(
                        icon: const Icon(Icons.close, color: Colors.white, size: 30),
                        onPressed: () => Navigator.pop(context),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Image.network(
            messageContent,
            width: 200,
            height: 150,
            fit: BoxFit.cover,
            loadingBuilder: (context, child, loadingProgress) {
              if (loadingProgress == null) return child;
              return Container(
                width: 200,
                height: 150,
                color: Colors.grey[200],
                child: Center(
                  child: CircularProgressIndicator(
                    value: loadingProgress.expectedTotalBytes != null
                        ? loadingProgress.cumulativeBytesLoaded / loadingProgress.expectedTotalBytes!
                        : null,
                  ),
                ),
              );
            },
          ),
        ),
      );
    } else if (messageType == 'voice') {
      final durationSec = msg['durationSeconds'] as int? ?? 0;
      final position = _currentPosition[messageId] ?? Duration.zero;
      final isPlayingThis = _isPlaying[messageId] ?? false;

      content = GestureDetector(
        onTap: () async {
          try {
            if (isPlayingThis) {
              await _audioPlayer.pause();
              setState(() => _isPlaying[messageId] = false);
            } else {
              await _audioPlayer.stop();
              await _audioPlayer.setUrl(messageContent);
              await _audioPlayer.play();

              setState(() => _isPlaying[messageId] = true);

              _audioPlayer.positionStream.listen((pos) {
                if (mounted) setState(() => _currentPosition[messageId] = pos);
              });

              _audioPlayer.playerStateStream.listen((state) {
                if (state.processingState == ProcessingState.completed && mounted) {
                  setState(() {
                    _isPlaying[messageId] = false;
                    _currentPosition[messageId] = Duration.zero;
                  });
                }
              });
            }
          } catch (e) {
            print('Voice play error: $e');
          }
        },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            color: isMe ? Colors.white : Colors.green[50],
            borderRadius: BorderRadius.circular(20),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                isPlayingThis ? Icons.pause_circle_filled : Icons.play_circle_filled,
                color: isMe ? Colors.blue : Colors.green,
                size: 40,
              ),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${position.inSeconds}s / $durationSec s',
                    style: TextStyle(
                      color: isMe ? Colors.blue : Colors.green,
                      fontWeight: FontWeight.w500,
                      fontSize: 13,
                    ),
                  ),
                  const SizedBox(height: 4),
                  SizedBox(
                    width: 140,
                    child: LinearProgressIndicator(
                      value: durationSec > 0 ? position.inSeconds / durationSec : 0.0,
                      minHeight: 5,
                      backgroundColor: Colors.grey[300],
                      valueColor: AlwaysStoppedAnimation<Color>(isMe ? Colors.blue : Colors.green),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    } else {
      content = Text(
        messageContent,
        style: TextStyle(fontSize: 16, color: isMe ? Colors.white : Colors.black87),
      );
    }

    Widget? replyPreview;
    final replyTo = msg['replyTo'] as String?;
    if (replyTo != null && replyTo.isNotEmpty) {
      replyPreview = Container(
        padding: const EdgeInsets.all(8),
        margin: const EdgeInsets.only(bottom: 8),
        decoration: BoxDecoration(
          color: isMe ? Colors.white.withOpacity(0.2) : Colors.grey.withOpacity(0.2),
          borderRadius: BorderRadius.circular(8),
          border: Border(left: BorderSide(color: isMe ? Colors.white : Colors.blue, width: 3)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Replying to ${msg['replyToName'] ?? 'message'}',
              style: TextStyle(fontSize: 12, color: isMe ? Colors.white70 : Colors.grey[700], fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            Text(
              msg['replyPreview'] ?? '',
              style: TextStyle(fontSize: 14, color: isMe ? Colors.white : Colors.black87),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      );
    }

    return Column(
      children: [
        if (shouldShowDate)
          Container(
            margin: const EdgeInsets.symmetric(vertical: 12),
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                decoration: BoxDecoration(color: Colors.grey[200], borderRadius: BorderRadius.circular(16)),
                child: Text(
                  _formatDate(timestamp),
                  style: TextStyle(fontSize: 12, color: Colors.grey[600], fontWeight: FontWeight.w500),
                ),
              ),
            ),
          ),

        GestureDetector(
          onLongPress: () => _showMessageOptions(context, messageId, messageContent, senderName, isMe),
          onDoubleTap: () {
            final box = context.findRenderObject() as RenderBox?;
            if (box != null) {
              final position = box.localToGlobal(Offset.zero);
              _showReactionPicker(messageId, position);
            }
          },
          child: Align(
            alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
            child: Container(
              constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.75),
              margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Column(
                crossAxisAlignment: isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                children: [
                  if (hasReactions && reactions.isNotEmpty)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                      margin: const EdgeInsets.only(bottom: 4),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(20),
                        boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.1), blurRadius: 4, offset: const Offset(0, 1))],
                      ),
                      child: Wrap(
                        spacing: 4,
                        children: reactions.map((r) => Text(r, style: const TextStyle(fontSize: 14))).toList(),
                      ),
                    ),

                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    decoration: BoxDecoration(
                      color: isMe ? Theme.of(context).primaryColor : Colors.grey[100],
                      borderRadius: BorderRadius.only(
                        topLeft: Radius.circular(isMe ? 20 : 4),
                        topRight: Radius.circular(isMe ? 4 : 20),
                        bottomLeft: const Radius.circular(20),
                        bottomRight: const Radius.circular(20),
                      ),
                      boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.1), blurRadius: 4, offset: const Offset(0, 2))],
                    ),
                    child: Column(
                      crossAxisAlignment: isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                      children: [
                        if (replyPreview != null) replyPreview,
                        content,
                        const SizedBox(height: 4),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              timeStr,
                              style: TextStyle(fontSize: 11, color: isMe ? Colors.white70 : Colors.grey[600]),
                            ),
                            if (isMe) ...[
                              const SizedBox(width: 4),
                              Stack(
                                children: [
                                  Icon(Icons.done, size: 12, color: msg['seen'] == true ? Colors.blue : Colors.grey[400]),
                                  if (msg['seen'] == true)
                                    Positioned(
                                      right: 0,
                                      child: Icon(Icons.done, size: 12, color: Colors.blue),
                                    ),
                                ],
                              ),
                              const SizedBox(width: 4),
                              Text(
                                'Seen',
                                style: TextStyle(fontSize: 9, color: msg['seen'] == true ? Colors.blue : Colors.grey[400]),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  void _showMessageOptions(BuildContext context, String messageId, String message, String senderName, bool isMyMessage) {
    showModalBottomSheet(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.reply),
              title: const Text('Reply'),
              onTap: () {
                Navigator.pop(context);
                _setReply(messageId, message, senderName);
              },
            ),
            ListTile(
              leading: const Icon(Icons.emoji_emotions),
              title: const Text('React'),
              onTap: () {
                Navigator.pop(context);
                final box = context.findRenderObject() as RenderBox?;
                if (box != null) {
                  final position = box.localToGlobal(Offset.zero);
                  _showReactionPicker(messageId, position);
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.info_outline),
              title: const Text('Message Info'),
              onTap: () {
                Navigator.pop(context);
                final msg = _cachedMessages.firstWhere(
                      (doc) => doc.id == messageId,
                  orElse: () => _cachedMessages.firstWhere(
                        (doc) => (doc.data() as Map<String, dynamic>)['content'] == message,
                  ),
                );
                _showMessageInfo(messageId, msg.data() as Map<String, dynamic>);
              },
            ),
            if (_messageReactions[messageId]?.contains(_chatService.uid) == true)
              ListTile(
                leading: const Icon(Icons.remove_circle_outline),
                title: const Text('Remove Reaction'),
                onTap: () {
                  Navigator.pop(context);
                  _removeReaction(messageId);
                },
              ),
            const SizedBox(height: 8),
            Container(height: 1, color: Colors.grey[300]),
            ListTile(
              leading: const Icon(Icons.cancel, color: Colors.grey),
              title: const Text('Cancel', style: TextStyle(color: Colors.grey)),
              onTap: () => Navigator.pop(context),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 1,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.black),
          onPressed: () => Navigator.pop(context),
        ),
        title: GestureDetector(
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (context) => OtherUserProfileScreen(
                  userId: widget.receiverId,
                  userName: widget.receiverName,
                ),
              ),
            );
          },
          child: Row(
            children: [
              const CircleAvatar(
                radius: 18,
                backgroundColor: Colors.blue,
                child: Icon(Icons.person, color: Colors.white),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.receiverName,
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: Colors.black),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _lastSeenText ?? '',
                      style: TextStyle(
                        fontSize: 12,
                        color: _lastSeenText == 'Online' ? Colors.green : Colors.grey[600],
                        fontWeight: _lastSeenText == 'Online' ? FontWeight.w600 : FontWeight.normal,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        actions: [
          IconButton(
            icon: Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(color: Colors.purple[50], shape: BoxShape.circle),
              child: const Icon(Icons.lock, size: 20, color: Colors.purple),
            ),
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => SecretChatScreen(
                    receiverId: widget.receiverId,
                    receiverName: widget.receiverName,
                  ),
                ),
              );
            },
            tooltip: 'Secret Chat',
          ),
          IconButton(
            icon: Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(color: Colors.red[50], shape: BoxShape.circle),
              child: const Icon(Icons.logout, size: 20, color: Colors.red),
            ),
            onPressed: () async {
              await _authService.logout();
              Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => const LoginScreen()));
            },
            tooltip: 'Logout',
          ),
        ],
      ),

      body: Column(
        children: [
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.grey[50]!, Colors.blue[50]!.withOpacity(0.3)],
                ),
              ),
              child: StreamBuilder<QuerySnapshot>(
                stream: FirebaseFirestore.instance
                    .collection('chats')
                    .doc(chatId)
                    .collection('messages')
                    .orderBy('timestamp', descending: true)
                    .limit(50)
                    .snapshots(),
                builder: (_, snap) {
                  if (snap.hasError) {
                    print('Stream error: ${snap.error}');
                    return Center(
                      child: Text(
                        'Error loading messages',
                        style: TextStyle(color: Colors.red[700]),
                      ),
                    );
                  }

                  if (snap.connectionState == ConnectionState.waiting) {
                    return const Center(child: CircularProgressIndicator());
                  }

                  if (!snap.hasData || snap.data!.docs.isEmpty) {
                    return Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.chat_bubble_outline, size: 80, color: Colors.grey[300]),
                          const SizedBox(height: 16),
                          Text(
                            'Start a conversation with ${widget.receiverName}',
                            style: TextStyle(fontSize: 16, color: Colors.grey[500]),
                          ),
                        ],
                      ),
                    );
                  }

                  final docs = snap.data!.docs;

                  // Only update cache and scroll when new messages arrive
                  if (docs.length != _cachedMessages.length) {
                    _cachedMessages = List.from(docs);
                    _scrollToBottom();
                  }

                  return ListView.builder(
                    reverse: true,
                    controller: _scrollController,
                    padding: const EdgeInsets.only(bottom: 8),
                    itemCount: _cachedMessages.length,
                    itemBuilder: (_, index) => _buildMessageBubble(_cachedMessages[index], index, _cachedMessages),
                  );
                },
              ),
            ),
          ),

          if (_replyToMessageData != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              color: Colors.blue[50],
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Replying to ${_replyToMessageData!['senderName']}',
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.blue),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _replyPreview ?? '',
                          style: const TextStyle(fontSize: 14),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  IconButton(icon: const Icon(Icons.close, size: 20), onPressed: _clearReply),
                ],
              ),
            ),

          if (_typingUser != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              color: Colors.white,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(color: Colors.blue[50], borderRadius: BorderRadius.circular(12)),
                    child: Row(
                      children: [
                        const SizedBox(width: 4),
                        Text('$_typingUser is typing', style: const TextStyle(fontSize: 14, color: Colors.blue, fontWeight: FontWeight.w500)),
                        const SizedBox(width: 4),
                        SizedBox(
                          height: 4,
                          child: Row(children: [_buildTypingDot(0), _buildTypingDot(1), _buildTypingDot(2)]),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

          _buildRecordingTimer(),

          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.white,
              border: Border.all(color: Colors.grey[200]!),
              boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.05), blurRadius: 8, offset: const Offset(0, -2))],
            ),
            child: Row(
              children: [
                const SizedBox(width: 8),

                Container(
                  decoration: BoxDecoration(color: Colors.grey[100], shape: BoxShape.circle),
                  child: IconButton(
                    icon: const Icon(Icons.camera_alt, size: 24, color: Colors.blueGrey),
                    onPressed: _captureAndSendImage,
                    tooltip: 'Take Photo',
                  ),
                ),
                const SizedBox(width: 8),

                Container(
                  decoration: BoxDecoration(
                    color: _isRecording ? Colors.red[50] : Colors.grey[100],
                    shape: BoxShape.circle,
                  ),
                  child: IconButton(
                    icon: Icon(
                      _isRecording ? Icons.stop : Icons.mic,
                      size: 24,
                      color: _isRecording ? Colors.red : Colors.blueGrey,
                    ),
                    onPressed: _toggleVoice,
                    tooltip: 'Voice Message',
                  ),
                ),
                const SizedBox(width: 8),

                Expanded(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    decoration: BoxDecoration(color: Colors.grey[100], borderRadius: BorderRadius.circular(25)),
                    child: Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _msgController,
                            style: const TextStyle(fontSize: 16),
                            decoration: const InputDecoration(
                              hintText: 'Type a message...',
                              border: InputBorder.none,
                              contentPadding: EdgeInsets.symmetric(vertical: 12),
                            ),
                            maxLines: 4,
                            minLines: 1,
                            onSubmitted: (_) => _sendText(),
                          ),
                        ),
                        if (_msgController.text.isNotEmpty)
                          GestureDetector(
                            onTap: _sendText,
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 200),
                              margin: const EdgeInsets.only(left: 8),
                              padding: const EdgeInsets.all(10),
                              decoration: const BoxDecoration(color: Colors.blue, shape: BoxShape.circle),
                              child: const Icon(Icons.send, color: Colors.white, size: 20),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}