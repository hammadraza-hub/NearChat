import 'dart:async';
import 'package:material_ui/material_ui.dart';
import '../services/android_nearby.dart';
import '../services/live_mesh.dart';
import '../state/app_state.dart';

class RangeStatusScreen extends StatefulWidget {
  const RangeStatusScreen({super.key, required this.state});
  final AppState state;
  @override
  State<RangeStatusScreen> createState() => _RangeStatusScreenState();
}

class _RangeStatusScreenState extends State<RangeStatusScreen> {
  Map<String, dynamic>? status;
  String? error;
  Timer? timer;
  bool loading = false;
  @override
  void initState() {
    super.initState();
    refresh();
    timer = Timer.periodic(const Duration(seconds: 3), (_) => refresh());
  }

  Future<void> refresh() async {
    if (loading) return;
    loading = true;
    try {
      final result = await AndroidNearby.rangeStatus();
      if (mounted) {
        setState(() {
          status = result;
          error = null;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => error =
              'Turn on Bluetooth and allow Nearby devices to view status.',
        );
      }
    } finally {
      loading = false;
    }
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final data = status;
    return Scaffold(
      appBar: AppBar(title: const Text('Bluetooth range status')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Range mode is automatic. Both phones need compatible hardware for Coded links. This screen shows the actual connection mode, not a distance estimate.',
          ),
          if (error != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text(error!),
            ),
          if (data != null) ...[
            ListTile(
              title: const Text('Long-range hardware'),
              subtitle: Text(
                data['codedSupported'] == true
                    ? 'Coded PHY supported'
                    : 'Standard Bluetooth',
              ),
            ),
            ListTile(
              title: const Text('Discovery'),
              subtitle: Text(
                'Advertising: ${data['advertising']}\nScanning: ${data['scanning']}',
              ),
            ),
            ListTile(
              title: const Text('Background service'),
              subtitle: Text(
                data['background'] == true
                    ? 'Running · uses battery'
                    : 'Stopped · open the app and restart Bluetooth chat',
              ),
            ),
            ListTile(
              title: const Text('Active Bluetooth links'),
              subtitle: Text(
                (data['links'] as List? ?? []).isEmpty
                    ? 'No connected links'
                    : (data['links'] as List).join('\n'),
              ),
            ),
          ],
          const Divider(),
          const Text(
            'Current chat routes',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          if (widget.state.mesh?.paths.isEmpty ?? true)
            const ListTile(title: Text('Waiting for nearby phones')),
          for (final path in widget.state.mesh?.paths.values ?? <MeshPath>[])
            ListTile(
              title: Text(path.peer.name),
              subtitle: Text(
                path.hops.length == 1
                    ? 'Direct'
                    : 'Via ${path.hops.length - 1} relay phone(s)',
              ),
            ),
          const Text(
            'A route can appear before safety-code verification. Delivery ticks confirm receipt. Force-stop and task removal end the background session.',
          ),
        ],
      ),
    );
  }
}
