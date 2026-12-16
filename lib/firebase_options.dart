// Firebase mobile client settings. These identify the app, not an admin account.
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

class DefaultFirebaseOptions {
  static FirebaseOptions get currentPlatform {
    if (!kIsWeb) {
      if (defaultTargetPlatform == TargetPlatform.android) return android;
      if (defaultTargetPlatform == TargetPlatform.iOS) return ios;
    }
    throw UnsupportedError('Firebase path registration is mobile only.');
  }

  static const android = FirebaseOptions(
    apiKey: 'AIzaSyDke4UDcDFsjFJJepiGEbjT4m9ulZo2izk',
    appId: '1:661651525865:android:3ca0384c63a647c8842078',
    messagingSenderId: '661651525865',
    projectId: 'bluetooth-chat-6942d',
  );

  static const ios = FirebaseOptions(
    apiKey: 'AIzaSyBNUAg7n277NZsk2IaIRClC97duke9L1vI',
    appId: '1:661651525865:ios:381a022424e443ab842078',
    messagingSenderId: '661651525865',
    projectId: 'bluetooth-chat-6942d',
    iosBundleId: 'com.example.nearchat',
  );
}
