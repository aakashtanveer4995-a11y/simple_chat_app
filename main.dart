import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart' as firebase_auth;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:onesignal_flutter/onesignal_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'screens/login_screen.dart';
import 'screens/users_screen.dart';
import 'screens/chat_screen.dart';

final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Firebase initialize
  await Firebase.initializeApp();

  // Supabase initialize
  await Supabase.initialize(
    url: 'https://rllbafsfoeehbvsfsdxp.supabase.co',
    anonKey: 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InJsbGJhZnNmb2VlaGJ2c2ZzZHhwIiwicm9sZSI6ImFub24iLCJpYXQiOjE3Njg0MTUwNTQsImV4cCI6MjA4Mzk5MTA1NH0.xfxbyntT2WKoYjdrDp1gpdY3u3a0nwCQboKif8i9uaQ',
  );

  // OneSignal initialize
  OneSignal.initialize("be16ec84-4bed-4387-98d9-51e014183bd2");
  OneSignal.Notifications.requestPermission(true);

  // Debug mode mein har baar auto logout (sirf testing ke liye)
  if (kDebugMode) {
    await firebase_auth.FirebaseAuth.instance.signOut();
    print("Debug mode: Auto-logout kiya gaya – har baar Login screen dikhegi");
  }

  // OneSignal Player ID save karo Firestore mein
  OneSignal.User.pushSubscription.addObserver((state) {
    final playerId = state.current?.id;
    if (playerId != null) {
      final uid = firebase_auth.FirebaseAuth.instance.currentUser?.uid;
      if (uid != null) {
        FirebaseFirestore.instance.collection('users').doc(uid).set({
          'onesignalPlayerId': playerId,
          'lastActive': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));
      }
    }
  });

  // Notification click → ChatScreen open
  OneSignal.Notifications.addClickListener((event) {
    final data = event.notification.additionalData;
    if (data != null && data['chatId'] != null && data['senderId'] != null) {
      final chatId = data['chatId'] as String;
      final senderId = data['senderId'] as String;

      FirebaseFirestore.instance.collection('users').doc(senderId).get().then((doc) {
        final name = doc.data()?['name'] ?? 'User';

        navigatorKey.currentState?.push(
          MaterialPageRoute(
            builder: (context) => ChatScreen(
              receiverId: senderId,
              receiverName: name,
            ),
          ),
        );
      }).catchError((e) {
        print("Failed to fetch sender name: $e");
      });
    }
  });

  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: navigatorKey,
      debugShowCheckedModeBanner: false,
      title: "Simple Chat App",
      theme: ThemeData(
        useMaterial3: false,
        primarySwatch: Colors.blue,
      ),
      home: _AuthWrapper(),
    );
  }
}

class _AuthWrapper extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return StreamBuilder<firebase_auth.User?>(
      stream: firebase_auth.FirebaseAuth.instance.authStateChanges(),
      builder: (context, snapshot) {
        // Waiting state
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }

        // User logged in hai
        if (snapshot.hasData && snapshot.data != null) {
          return const UsersScreen();
        }

        // User logged out hai
        return const LoginScreen();
      },
    );
  }
}