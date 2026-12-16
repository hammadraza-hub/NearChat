import 'dart:io';
import 'dart:typed_data';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../domain/media.dart';
import 'media_vault.dart';

MediaVault create(SharedPreferences prefs) => PhoneVault();

class PhoneVault implements MediaVault {
  PhoneVault({this.root});
  final Directory? root;
  Future<File> file(Attachment asset) async {
    final support = root ?? await getApplicationSupportDirectory();
    final dir = await Directory(
      '${support.path}/attachments',
    ).create(recursive: true);
    return File('${dir.path}/${asset.digest}');
  }

  @override
  Future<void> put(Attachment asset, Uint8List bytes) async {
    asset.check(bytes);
    final target = await file(asset);
    final temp = File(
      '${target.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
    );
    try {
      await temp.writeAsBytes(bytes, flush: true);
      await temp.rename(target.path);
    } finally {
      if (await temp.exists()) await temp.delete();
    }
  }

  @override
  Future<Uint8List> read(Attachment asset) async {
    final bytes = await (await file(asset)).readAsBytes();
    asset.check(bytes);
    return bytes;
  }

  @override
  Future<void> remove(Attachment asset) async {
    final target = await file(asset);
    if (await target.exists()) await target.delete();
  }
}

Future<String> recordingPath(String id) async =>
    '${(await getTemporaryDirectory()).path}/near-$id.m4a';
Future<Uint8List> takeRecording(String path) async {
  final file = File(path);
  try {
    return await file.readAsBytes();
  } finally {
    if (await file.exists()) await file.delete();
  }
}
