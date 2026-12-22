import 'package:firebase_core/firebase_core.dart';
import '../firebase_options.dart';

/// Share initialization between analytics and the existing path registration.
class FirebaseRuntime {
  static Future<FirebaseApp>? _pending;
  static Future<FirebaseApp> initialize() => _pending ??= _initialize();
  static Future<FirebaseApp> _initialize() async {
    try {
      return await Firebase.initializeApp(
        options: DefaultFirebaseOptions.currentPlatform,
      );
    } catch (_) {
      _pending = null;
      rethrow;
    }
  }
}
