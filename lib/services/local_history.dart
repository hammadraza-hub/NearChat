import 'package:shared_preferences/shared_preferences.dart';
import 'local_web.dart' if (dart.library.io) 'local_phone.dart' as platform;

abstract interface class History {
  Future<String?> read();
  Future<void> write(String value);
}

Future<History> openHistory(SharedPreferences prefs) => platform.open(prefs);
