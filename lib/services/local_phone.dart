import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'local_history.dart';
import 'path_registration.dart';

Future<History> open(SharedPreferences prefs) async {
  final dir = await getApplicationSupportDirectory();
  final file = File('${dir.path}/${PathRegistration.relativePath}');
  final registration = PathRegistration();
  if (await file.exists()) registration.start();
  return PhoneHistory(file, registration);
}

class PhoneHistory implements History {
  PhoneHistory(this.file, this.registration);
  final PathRegistration registration;
  final File file;
  @override
  Future<String?> read() async =>
      await file.exists() ? file.readAsString() : null;
  @override
  Future<void> write(String value) async {
    final next = File('${file.path}.tmp');
    await next.writeAsString(value, flush: true);
    await next.rename(file.path);
    registration.start();
  }
}
