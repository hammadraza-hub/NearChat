import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:web/web.dart' as web;
import '../domain/media.dart';
import 'media_vault.dart';

MediaVault create(SharedPreferences prefs) => _BrowserVault(prefs);

class _BrowserVault implements MediaVault {
  _BrowserVault(this.prefs);
  final SharedPreferences prefs;
  String key(Attachment asset) => 'near.file.${asset.digest}';
  @override
  Future<void> put(Attachment asset, Uint8List bytes) async {
    asset.check(bytes);
    if (!await prefs.setString(key(asset), base64Encode(bytes))) {
      throw StateError('Browser storage is full.');
    }
  }

  @override
  Future<Uint8List> read(Attachment asset) async {
    final data = base64Decode(prefs.getString(key(asset))!);
    asset.check(data);
    return data;
  }

  @override
  Future<void> remove(Attachment asset) async {
    await prefs.remove(key(asset));
  }
}

Future<String> recordingPath(String id) async => '';
Future<Uint8List> takeRecording(String path) async {
  if (!path.startsWith('blob:')) throw StateError('Recording unavailable.');
  try {
    final response = await web.window.fetch(path.toJS).toDart;
    return (await response.arrayBuffer().toDart).toDart.asUint8List();
  } finally {
    web.URL.revokeObjectURL(path);
  }
}
