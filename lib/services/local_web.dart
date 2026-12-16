import 'package:shared_preferences/shared_preferences.dart';
import 'local_history.dart';

Future<History> open(SharedPreferences prefs) async => WebHistory(prefs);

class WebHistory implements History {
  WebHistory(this.prefs);
  final SharedPreferences prefs;
  @override
  Future<String?> read() async => prefs.getString('near.history');
  @override
  Future<void> write(String value) async {
    if (!await prefs.setString('near.history', value)) {
      throw StateError('Storage full');
    }
  }
}
