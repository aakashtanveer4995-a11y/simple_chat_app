import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

class UpdateUsersScreen extends StatefulWidget {
  const UpdateUsersScreen({super.key});

  @override
  State<UpdateUsersScreen> createState() => _UpdateUsersScreenState();
}

class _UpdateUsersScreenState extends State<UpdateUsersScreen> {
  bool updating = false;

  Future<void> updateAllUsers() async {
    setState(() => updating = true);

    final users = await FirebaseFirestore.instance.collection('users').get();
    int count = 0;

    for (var doc in users.docs) {
      final data = doc.data();
      final updated = <String, dynamic>{};

      if (!data.containsKey('photoURL')) {
        updated['photoURL'] =
        'https://www.example.com/default-avatar.png';
      }
      if (!data.containsKey('isOnline')) {
        updated['isOnline'] = false;
      }
      if (!data.containsKey('lastSeen')) {
        updated['lastSeen'] = DateTime.now().millisecondsSinceEpoch;
      }
      if (!data.containsKey('blockedUsers')) {
        updated['blockedUsers'] = [];
      }

      if (updated.isNotEmpty) {
        await doc.reference.update(updated);
        count++;
      }
    }

    setState(() => updating = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('✅ Updated $count users successfully!')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text("Update Users")),
      body: Center(
        child: updating
            ? const CircularProgressIndicator()
            : ElevatedButton(
          onPressed: updateAllUsers,
          child: const Text("Update All Users"),
        ),
      ),
    );
  }
}
