import 'dart:io';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class MyProfileScreen extends StatefulWidget {
  const MyProfileScreen({super.key});

  @override
  State<MyProfileScreen> createState() => _MyProfileScreenState();
}

class _MyProfileScreenState extends State<MyProfileScreen> {
  final _auth = FirebaseAuth.instance;
  final _firestore = FirebaseFirestore.instance;
  final _supabase = Supabase.instance.client;
  final _picker = ImagePicker();

  String? _name;
  String? _email;
  String? _photoUrl;
  String _description = '';
  File? _tempImage;
  bool _isLoading = false;

  @override
  void initState() {
    super.initState();
    _loadProfile();
  }

  Future<void> _loadProfile() async {
    final user = _auth.currentUser;
    if (user == null) return;

    try {
      final doc = await _firestore.collection('users').doc(user.uid).get();
      if (doc.exists && mounted) {
        final data = doc.data()!;
        setState(() {
          _name = data['name'] ?? user.displayName ?? 'User';
          _email = data['email'] ?? user.email ?? '';
          _photoUrl = data['photoURL'];
          _description = data['description'] ?? '';
        });
      }
    } catch (e) {
      print("Profile load error: $e");
    }
  }

  Future<void> _pickImage() async {
    final picked = await _picker.pickImage(source: ImageSource.gallery);
    if (picked == null) return;

    setState(() {
      _tempImage = File(picked.path);
    });
  }

  Future<void> _uploadAndSave() async {
    if (_auth.currentUser == null) return;

    setState(() => _isLoading = true);

    String? newPhotoUrl = _photoUrl;

    try {
      if (_tempImage != null) {
        final userId = _auth.currentUser!.uid;
        final fileExt = _tempImage!.path.split('.').last;
        final fileName = '$userId.$fileExt';
        final filePath = 'profile_pics/$fileName';

        await _supabase.storage
            .from('chat_files')
            .uploadBinary(filePath, await _tempImage!.readAsBytes());

        newPhotoUrl = _supabase.storage.from('chat_files').getPublicUrl(filePath);
      }

      await _firestore.collection('users').doc(_auth.currentUser!.uid).update({
        'name': _name?.trim() ?? 'User',
        'description': _description.trim(),
        if (newPhotoUrl != null) 'photoURL': newPhotoUrl,
      });

      await _auth.currentUser?.updateDisplayName(_name?.trim());

      if (mounted) {
        setState(() {
          _photoUrl = newPhotoUrl;
          _tempImage = null;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("Profile updated successfully")),
        );
      }
    } catch (e) {
      print("Profile update error: $e");
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text("Error updating profile: $e")),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  ImageProvider _getProfileImage() {
    if (_tempImage != null) return FileImage(_tempImage!);
    if (_photoUrl != null && _photoUrl!.isNotEmpty) return NetworkImage(_photoUrl!);
    final displayName = _name ?? 'User';
    return NetworkImage(
      'https://ui-avatars.com/api/?name=${Uri.encodeComponent(displayName)}&background=random&size=128',
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text("My Profile"),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
            const SizedBox(height: 20),
            GestureDetector(
              onTap: _pickImage,
              child: Stack(
                alignment: Alignment.bottomRight,
                children: [
                  CircleAvatar(
                    radius: 70,
                    backgroundColor: Colors.grey[300],
                    backgroundImage: _getProfileImage(),
                    child: _tempImage == null && _photoUrl == null
                        ? const Icon(Icons.person, size: 70, color: Colors.white)
                        : null,
                  ),
                  CircleAvatar(
                    radius: 20,
                    backgroundColor: Colors.blue,
                    child: const Icon(Icons.camera_alt, color: Colors.white, size: 20),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 30),
            TextField(
              decoration: const InputDecoration(
                labelText: 'Name',
                border: OutlineInputBorder(),
              ),
              controller: TextEditingController(text: _name),
              onChanged: (val) => _name = val,
            ),
            const SizedBox(height: 16),
            TextField(
              decoration: const InputDecoration(
                labelText: 'Email',
                border: OutlineInputBorder(),
              ),
              controller: TextEditingController(text: _email),
              enabled: false,
            ),
            const SizedBox(height: 16),
            TextField(
              decoration: const InputDecoration(
                labelText: 'About / Description',
                border: OutlineInputBorder(),
                alignLabelWithHint: true,
              ),
              maxLines: 5,
              controller: TextEditingController(text: _description),
              onChanged: (val) => _description = val,
            ),
            const SizedBox(height: 40),
            SizedBox(
              width: double.infinity,
              height: 50,
              child: ElevatedButton.icon(
                icon: const Icon(Icons.save),
                label: const Text("Save Changes"),
                onPressed: _uploadAndSave,
              ),
            ),
          ],
        ),
      ),
    );
  }
}