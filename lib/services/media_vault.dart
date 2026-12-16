import 'dart:typed_data';
import 'package:shared_preferences/shared_preferences.dart';
import '../domain/media.dart';
import 'media_browser.dart' if (dart.library.io) 'media_phone.dart' as platform;

abstract interface class MediaVault {
  Future<void> put(Attachment asset, Uint8List data);
  Future<Uint8List> read(Attachment asset);
  Future<void> remove(Attachment asset);
}

MediaVault openVault(SharedPreferences prefs) => platform.create(prefs);
Future<String> recordingPath(String id) => platform.recordingPath(id);
Future<Uint8List> takeRecording(String path) => platform.takeRecording(path);
