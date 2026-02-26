import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart' as firebase_auth;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/auth_service.dart';
import 'chat_screen.dart';
import 'login_screen.dart';
import 'my_profile_screen.dart';
import 'other_user_profile_screen.dart';

class UsersScreen extends StatefulWidget {
  const UsersScreen({super.key});

  @override
  State<UsersScreen> createState() => _UsersScreenState();
}

class _UsersScreenState extends State<UsersScreen> {
  final currentUser = firebase_auth.FirebaseAuth.instance.currentUser!;
  final auth = AuthService();
  String searchQuery = "";
  List<QueryDocumentSnapshot> _recentChats = [];
  List<String> _recentUserIds = [];
  bool _isLoadingRecent = true;

  @override
  void initState() {
    super.initState();
    _loadPersistentRecentUsers();
    _fetchRecentChats();
  }

  // ================== PERSISTENT STORAGE SOLUTION ==================
  Future<void> _loadPersistentRecentUsers() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedIds = prefs.getStringList('recent_user_ids_${currentUser.uid}') ?? [];

      if (mounted) {
        setState(() {
          _recentUserIds = savedIds;
        });
      }
    } catch (e) {
      print("Error loading persistent recent users: $e");
    }
  }

  Future<void> _savePersistentRecentUsers() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList('recent_user_ids_${currentUser.uid}', _recentUserIds);
    } catch (e) {
      print("Error saving persistent recent users: $e");
    }
  }

  void _addToRecentUsers(String userId) {
    if (!_recentUserIds.contains(userId)) {
      setState(() {
        _recentUserIds.add(userId);
        // Limit to last 50 users
        if (_recentUserIds.length > 50) {
          _recentUserIds.removeAt(0);
        }
      });
      _savePersistentRecentUsers(); // Save to persistent storage
    }
  }

  Future<void> refreshRecentChats() async {
    setState(() => _isLoadingRecent = true);
    await _fetchRecentChats();
  }

  Future<void> _fetchRecentChats() async {
    try {
      final snapshot = await FirebaseFirestore.instance
          .collection('chats')
          .where('participants', arrayContains: currentUser.uid)
          .orderBy('lastMessageTime', descending: true)
          .get();

      if (mounted) {
        setState(() {
          _recentChats = snapshot.docs;

          // Add chat participants to recent users
          for (var chat in snapshot.docs) {
            final participants = chat['participants'] as List<dynamic>? ?? [];
            final receiverId = participants.firstWhere(
                  (id) => id != currentUser.uid,
              orElse: () => '',
            ).toString();

            if (receiverId.isNotEmpty && !_recentUserIds.contains(receiverId)) {
              _recentUserIds.add(receiverId);
            }
          }

          _isLoadingRecent = false;
        });
        _savePersistentRecentUsers(); // Save updated list
      }
    } catch (e) {
      print("Recent chats fetch error: $e");
      if (mounted) setState(() => _isLoadingRecent = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text("Chats"),
        actions: [
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert),
            itemBuilder: (context) => [
              const PopupMenuItem(
                value: 'profile',
                child: ListTile(
                  leading: Icon(Icons.person),
                  title: Text('My Profile'),
                ),
              ),
              PopupMenuItem(
                value: 'clear_history',
                child: const ListTile(
                  leading: Icon(Icons.clear_all, color: Colors.orange),
                  title: Text('Clear Chat History', style: TextStyle(color: Colors.orange)),
                ),
              ),
              const PopupMenuItem(
                value: 'logout',
                child: ListTile(
                  leading: Icon(Icons.logout, color: Colors.red),
                  title: Text('Logout', style: TextStyle(color: Colors.red)),
                ),
              ),
            ],
            onSelected: (value) async {
              if (value == 'profile') {
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (context) => const MyProfileScreen()),
                );
              } else if (value == 'clear_history') {
                await _clearChatHistory();
              } else if (value == 'logout') {
                try {
                  await auth.logout();
                  Navigator.pushReplacement(
                    context,
                    MaterialPageRoute(builder: (context) => const LoginScreen()),
                  );
                } catch (e) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text("Logout failed: $e")),
                  );
                }
              }
            },
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(50),
          child: Padding(
            padding: const EdgeInsets.all(8.0),
            child: TextField(
              decoration: InputDecoration(
                hintText: "Search users by email...",
                prefixIcon: const Icon(Icons.search),
                suffixIcon: searchQuery.isNotEmpty
                    ? IconButton(
                  icon: const Icon(Icons.clear),
                  onPressed: () {
                    setState(() {
                      searchQuery = "";
                    });
                  },
                )
                    : null,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
                filled: true,
                fillColor: Colors.white,
              ),
              onChanged: (value) {
                setState(() {
                  searchQuery = value.toLowerCase().trim();
                });
              },
            ),
          ),
        ),
      ),
      body: RefreshIndicator(
        onRefresh: refreshRecentChats,
        child: _isLoadingRecent
            ? const Center(child: CircularProgressIndicator())
            : searchQuery.isNotEmpty
            ? _buildSearchResults()
            : _buildRecentChatsList(),
      ),
    );
  }

  Future<void> _clearChatHistory() async {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear Chat History'),
        content: const Text('This will remove all users from your recent chats list. Your actual chat messages will remain intact.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () async {
              Navigator.pop(context);
              setState(() {
                _recentUserIds.clear();
                _recentChats = [];
              });
              await _savePersistentRecentUsers();
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Chat history cleared')),
              );
            },
            child: const Text('Clear', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
  }

  Widget _buildSearchResults() {
    return StreamBuilder<QuerySnapshot>(
      stream: FirebaseFirestore.instance
          .collection('users')
          .orderBy('name')
          .snapshots(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }

        if (snapshot.hasError) {
          return Center(child: Text("Error: ${snapshot.error}"));
        }

        if (!snapshot.hasData || snapshot.data!.docs.isEmpty) {
          return _buildEmptySearchState();
        }

        var users = snapshot.data!.docs
            .where((doc) => doc['uid'] != currentUser.uid)
            .toList();

        if (searchQuery.isNotEmpty) {
          users = users.where((user) {
            final userData = user.data() as Map<String, dynamic>;
            final email = (userData['email'] as String?)?.toLowerCase() ?? '';
            return email == searchQuery.toLowerCase();
          }).toList();
        }

        if (users.isEmpty) {
          return _buildEmptySearchState();
        }

        return ListView.builder(
          itemCount: users.length,
          itemBuilder: (context, index) {
            final user = users[index];
            final userData = user.data() as Map<String, dynamic>;
            final photoURL = userData['photoURL'] as String? ??
                'https://ui-avatars.com/api/?name=${userData['name'] ?? 'User'}&background=random';
            final name = userData['name'] as String? ?? 'No Name';
            final email = userData['email'] as String? ?? 'No Email';
            final uid = userData['uid'] as String? ?? '';

            return Card(
              margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: ListTile(
                leading: CircleAvatar(
                  backgroundImage: NetworkImage(photoURL),
                  backgroundColor: Colors.grey[300],
                  child: photoURL.isEmpty ? Text(name[0].toUpperCase()) : null,
                ),
                title: Text(
                  name,
                  style: const TextStyle(fontWeight: FontWeight.w500),
                ),
                subtitle: Text(email),
                trailing: Icon(
                  _recentUserIds.contains(uid) ? Icons.history : Icons.chat,
                  color: _recentUserIds.contains(uid) ? Colors.blue : Colors.grey,
                ),
                onTap: () async {
                  _addToRecentUsers(uid); // Add to persistent list

                  await Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => ChatScreen(
                        receiverId: uid,
                        receiverName: name,
                      ),
                    ),
                  );
                  refreshRecentChats();
                },
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildEmptySearchState() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.email_outlined,
            size: 80,
            color: Colors.grey[300],
          ),
          const SizedBox(height: 16),
          const Text(
            "No user found",
            style: TextStyle(fontSize: 18, color: Colors.grey),
          ),
          const SizedBox(height: 8),
          const Text(
            "Enter complete email address",
            style: TextStyle(color: Colors.grey),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }

  Widget _buildRecentChatsList() {
    if (_recentChats.isEmpty && _recentUserIds.isEmpty) {
      return _buildEmptyRecentChatsState();
    }

    // Combine both sources: Firestore chats + persistent recent users
    final List<String> allUserIds = [..._recentUserIds];

    return ListView.builder(
      itemCount: allUserIds.length,
      itemBuilder: (context, index) {
        final receiverId = allUserIds[index];

        return FutureBuilder<DocumentSnapshot>(
          future: FirebaseFirestore.instance.collection('users').doc(receiverId).get(),
          builder: (context, snap) {
            if (!snap.hasData || !snap.data!.exists) {
              return const SizedBox.shrink();
            }

            final userData = snap.data!.data() as Map<String, dynamic>;
            final name = userData['name'] as String? ?? 'No Name';
            final email = userData['email'] as String? ?? '';
            final photoURL = userData['photoURL'] as String? ??
                'https://ui-avatars.com/api/?name=$name&background=random';

            // Find chat data for this user
            Map<String, dynamic>? chatData;
            for (var chat in _recentChats) {
              final participants = chat['participants'] as List<dynamic>? ?? [];
              if (participants.contains(receiverId)) {
                chatData = chat.data() as Map<String, dynamic>;
                break;
              }
            }

            final lastMessage = chatData?['lastMessage'] as String? ?? 'Start a conversation';
            final lastTime = chatData?['lastMessageTime'] as Timestamp?;
            final lastSenderId = chatData?['lastSenderId'] as String? ?? '';
            final unreadCount = chatData?['unread_${currentUser.uid}'] as int? ?? 0;
            final hasChat = chatData != null;

            return Card(
              margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: ListTile(
                leading: Stack(
                  children: [
                    CircleAvatar(
                      radius: 24,
                      backgroundImage: NetworkImage(photoURL),
                      backgroundColor: Colors.grey[300],
                    ),
                    if (unreadCount > 0)
                      Positioned(
                        right: 0,
                        top: 0,
                        child: Container(
                          padding: const EdgeInsets.all(4),
                          decoration: const BoxDecoration(
                            color: Colors.red,
                            shape: BoxShape.circle,
                          ),
                          child: Text(
                            unreadCount > 9 ? '9+' : unreadCount.toString(),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                title: Text(
                  name,
                  style: TextStyle(
                    fontWeight: unreadCount > 0 ? FontWeight.bold : FontWeight.normal,
                  ),
                ),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      email,
                      style: TextStyle(
                        fontSize: 12,
                        color: Colors.grey[600],
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      hasChat
                          ? (lastMessage.length > 30 ? '${lastMessage.substring(0, 30)}...' : lastMessage)
                          : 'Tap to start chat',
                      style: TextStyle(
                        fontWeight: lastSenderId != currentUser.uid && unreadCount > 0
                            ? FontWeight.bold
                            : FontWeight.normal,
                        color: hasChat
                            ? (lastSenderId != currentUser.uid && unreadCount > 0 ? Colors.black : Colors.grey[600])
                            : Colors.blue,
                        fontStyle: hasChat ? FontStyle.normal : FontStyle.italic,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
                trailing: hasChat && lastTime != null
                    ? Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      DateFormat('HH:mm').format(lastTime.toDate()),
                      style: TextStyle(
                        fontSize: 12,
                        color: unreadCount > 0 ? Colors.blue : Colors.grey,
                        fontWeight: unreadCount > 0 ? FontWeight.bold : FontWeight.normal,
                      ),
                    ),
                    if (unreadCount > 0)
                      Container(
                        margin: const EdgeInsets.only(top: 4),
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: Colors.blue,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Text(
                          'New',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                  ],
                )
                    : const Icon(Icons.chat, color: Colors.grey, size: 20),
                onTap: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => ChatScreen(
                        receiverId: receiverId,
                        receiverName: name,
                      ),
                    ),
                  );
                  refreshRecentChats();
                },
                onLongPress: () {
                  _showUserOptions(context, receiverId, name);
                },
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildEmptyRecentChatsState() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.chat_bubble_outline,
            size: 80,
            color: Colors.grey[300],
          ),
          const SizedBox(height: 16),
          const Text(
            "No recent chats",
            style: TextStyle(fontSize: 18, color: Colors.grey),
          ),
          const SizedBox(height: 8),
          const Text(
            "Search for users to start a conversation",
            style: TextStyle(color: Colors.grey),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }

  void _showUserOptions(BuildContext context, String userId, String userName) {
    showModalBottomSheet(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.remove_circle_outline, color: Colors.red),
              title: const Text('Remove from Recent', style: TextStyle(color: Colors.red)),
              onTap: () {
                Navigator.pop(context);
                _removeFromRecentUsers(userId, userName);
              },
            ),
            ListTile(
              leading: const Icon(Icons.person, color: Colors.blue),
              title: const Text('View Profile'),
              onTap: () {
                Navigator.pop(context);
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (context) => OtherUserProfileScreen(
                      userId: userId,
                      userName: userName,
                    ),
                  ),
                );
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

  void _removeFromRecentUsers(String userId, String userName) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove from Recent'),
        content: Text('Remove $userName from your recent chats list?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              setState(() {
                _recentUserIds.remove(userId);
              });
              _savePersistentRecentUsers();
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('Removed $userName from recent chats')),
              );
            },
            child: const Text('Remove', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
  }
}