import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class ConnectionNotifications {
  static const _channel = MethodChannel('nearchat/connection_notifications');

  static Future<void> prepare() async {
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.android &&
            defaultTargetPlatform != TargetPlatform.iOS)) {
      return;
    }
    try {
      await _channel.invokeMethod<void>('prepare');
    } on PlatformException {
      // A denied notification permission does not prevent chatting.
    } on MissingPluginException {
      // The UI still displays the connection status.
    }
  }

  static Future<void> show(String name) async {
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.android &&
            defaultTargetPlatform != TargetPlatform.iOS)) {
      return;
    }
    try {
      await _channel.invokeMethod<void>('connected', name);
    } on PlatformException {
      // A denied notification permission does not prevent chatting.
    } on MissingPluginException {
      // The UI still displays the connection status.
    }
  }
}
