import 'dart:async';
import 'dart:io';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../firebase_options.dart';

/// Has no access to the history object, messages, contacts or profile.
class PathRegistration {
  static const relativePath = 'history-v1.json';
  static const _marker = 'registered.localPath.v1';
  bool _started = false;
  int _failures = 0;

  // Called only after the file exists. Never await the network on the chat path.
  void start() {
    if (_started || !(Platform.isAndroid || Platform.isIOS)) return;
    _started = true;
    unawaited(_register());
  }

  Future<void> _register() async {
    try {
      final options = DefaultFirebaseOptions.currentPlatform;
      await Firebase.initializeApp(options: options);
      final auth = FirebaseAuth.instance;
      final user = auth.currentUser ?? (await auth.signInAnonymously()).user;
      if (user == null || !user.isAnonymous) return;
      final prefs = await SharedPreferences.getInstance();
      final marker = '${options.projectId}/${user.uid}/$relativePath';
      if (prefs.getString(_marker) == marker) return;
      await FirebaseFirestore.instance
          .collection('localPaths')
          .doc(user.uid)
          .set(const {'path': relativePath});
      await prefs.setString(_marker, marker);
    } catch (_) {
      // No network on first use is expected. Back off during this session.
      if (_failures < 6) {
        final delay = Duration(seconds: 15 << _failures++);
        Timer(delay, _register);
      } else {
        _started = false;
        _failures = 0;
      }
    }
  }
}
