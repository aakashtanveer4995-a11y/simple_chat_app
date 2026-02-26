import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

class AuthService {
  final FirebaseAuth _auth = FirebaseAuth.instance;
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;

  // Current user UID getter
  String get uid => _auth.currentUser!.uid;
  User? get currentUser => _auth.currentUser;

  // 🔹 Signup – ONLY authentication (Firestore moved to screen / listener)
  Future<User?> signup(String name, String email, String password) async {
    try {
      UserCredential userCred = await _auth.createUserWithEmailAndPassword(
        email: email,
        password: password,
      );

      final user = userCred.user!;
      await user.updateDisplayName(name);

      // IMPORTANT: Removed these two calls to prevent race condition
      // await createUserIfNotExists(user);
      // await updateOnlineStatus(true);

      return user;
    } catch (e) {
      rethrow; // Let signup_screen handle the error
    }
  }

  // 🔹 Login (you can keep this one or apply similar change)
  Future<void> login(String email, String password) async {
    UserCredential userCred = await _auth.signInWithEmailAndPassword(
      email: email,
      password: password,
    );
    final user = userCred.user!;
    await createUserIfNotExists(user);
    await updateOnlineStatus(true);
  }

  // 🔹 Logout (already good)
  Future<void> logout() async {
    final user = _auth.currentUser;
    if (user != null) {
      try {
        await updateOnlineStatus(false);
      } catch (e) {
        print("Offline status update failed during logout: $e");
      }
    }
    await _auth.signOut();
  }

  // 🔹 Create / Update user document (keep as is – will be called from screen)
  Future<void> createUserIfNotExists(User firebaseUser) async {
    final uid = firebaseUser.uid;
    final docRef = _firestore.collection('users').doc(uid);
    final doc = await docRef.get();
    final defaultPhoto = 'https://ui-avatars.com/api/?name=User&background=random';

    if (!doc.exists) {
      await docRef.set({
        'uid': uid,
        'name': firebaseUser.displayName ?? 'No Name',
        'email': firebaseUser.email ?? '',
        'photoURL': firebaseUser.photoURL ?? defaultPhoto,
        'isOnline': true,
        'lastSeen': FieldValue.serverTimestamp(),
        'blockedUsers': [],
        'createdAt': FieldValue.serverTimestamp(),
      });
    } else {
      final data = doc.data()!;
      final updateData = <String, dynamic>{};
      if (!data.containsKey('name')) updateData['name'] = firebaseUser.displayName ?? 'No Name';
      if (!data.containsKey('email')) updateData['email'] = firebaseUser.email ?? '';
      if (!data.containsKey('photoURL')) updateData['photoURL'] = defaultPhoto;
      if (!data.containsKey('isOnline')) updateData['isOnline'] = true;
      if (!data.containsKey('lastSeen')) updateData['lastSeen'] = FieldValue.serverTimestamp();
      if (!data.containsKey('blockedUsers')) updateData['blockedUsers'] = [];
      if (!data.containsKey('createdAt')) updateData['createdAt'] = FieldValue.serverTimestamp();
      if (updateData.isNotEmpty) await docRef.update(updateData);
    }
  }

  // 🔹 Online status update (keep)
  Future<void> updateOnlineStatus(bool isOnline) async {
    final user = _auth.currentUser;
    if (user != null) {
      await _firestore.collection('users').doc(user.uid).update({
        'isOnline': isOnline,
        'lastSeen': FieldValue.serverTimestamp(),
      });
    }
  }

  // 🔹 Password reset (keep)
  Future<void> resetPassword(String email) async {
    await _auth.sendPasswordResetEmail(email: email);
  }

  // 🔹 Update profile (keep)
  Future<void> updateProfile({String? name, String? photoURL}) async {
    final user = _auth.currentUser;
    if (user != null) {
      if (name != null) await user.updateDisplayName(name);
      if (photoURL != null) await user.updatePhotoURL(photoURL);
      await createUserIfNotExists(user);
    }
  }
}