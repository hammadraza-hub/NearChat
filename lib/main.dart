import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'app.dart';
import 'services/local_history.dart';
import 'state/app_state.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(NearChatStartup(load: _load));
}

Future<AppState> _load() async {
  final preferences = await SharedPreferences.getInstance();
  final state = AppState(preferences, history: await openHistory(preferences));
  await state.load();
  return state;
}
