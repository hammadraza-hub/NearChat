import 'dart:async';
import 'package:material_ui/material_ui.dart';
import '../services/app_engagement.dart';
import '../services/usage_analytics.dart';

Future<void> openStoreReview(
  BuildContext context,
  AppEngagement engagement,
) async {
  final opened = await engagement.openReview();
  if (!opened && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Could not open the store. Try again when Google Play is available.',
        ),
      ),
    );
  }
}

Future<void> actOnUpdate(BuildContext context, AppEngagement engagement) async {
  final ready = engagement.stage == UpdateStage.ready;
  final immediate = engagement.needsImmediate;
  if (ready || immediate) {
    final accepted = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ready ? 'Restart to update?' : 'Update NearChat?'),
        content: const Text(
          'The update may restart the app and interrupt Bluetooth connections. Finish your current chat or transfer first.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Not now'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(ready ? 'Restart' : 'Continue'),
          ),
        ],
      ),
    );
    if (accepted != true || !context.mounted) return;
  }
  if (ready) {
    await engagement.installUpdate();
  } else {
    await engagement.startUpdate(allowImmediate: immediate);
  }
}

String updateLabel(AppEngagement engagement) => switch (engagement.stage) {
  UpdateStage.idle => 'Check for updates',
  UpdateStage.checking => 'Checking Google Play…',
  UpdateStage.current => 'No update available on Google Play',
  UpdateStage.available => 'NearChat update available',
  UpdateStage.downloading => 'Downloading update…',
  UpdateStage.ready => 'Update ready to install',
  UpdateStage.installing => 'Installing update…',
  UpdateStage.failed => 'Could not check or finish update',
};

/// Lives on Home after Terms, relay consent and profile setup.
class AppStoreNotices extends StatefulWidget {
  const AppStoreNotices({super.key, required this.engagement});
  final AppEngagement engagement;
  @override
  State<AppStoreNotices> createState() => _AppStoreNoticesState();
}

class _AppStoreNoticesState extends State<AppStoreNotices>
    with WidgetsBindingObserver {
  bool _showingReview = false;
  AppEngagement get engagement => widget.engagement;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _onHome());
  }

  Future<void> _onHome({bool resumed = false}) async {
    if (!mounted) return;
    final foreground = WidgetsBinding.instance.lifecycleState;
    if (foreground != null && foreground != AppLifecycleState.resumed) return;
    if (!_showingReview &&
        engagement.reviewDue &&
        ModalRoute.of(context)?.isCurrent == true) {
      _showingReview = true;
      final show = await engagement.claimReview();
      if (!mounted) return;
      if (show) {
        engagement.analytics?.event(UsageEvent.reviewPromptShown);
        final write = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Review NearChat'),
            content: const Text(
              'Share an honest rating and review on the store. Your feedback helps improve NearChat.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Not now'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Write review'),
              ),
            ],
          ),
        );
        if (write == true && mounted) {
          await openStoreReview(context, engagement);
        }
      }
      _showingReview = false;
    }
    if (mounted && !_showingReview) {
      unawaited(engagement.check(automatic: true, resumed: resumed));
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_onHome(resumed: true));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: engagement,
    builder: (context, _) {
      final stage = engagement.stage;
      if (stage != UpdateStage.available &&
          stage != UpdateStage.ready &&
          stage != UpdateStage.downloading &&
          stage != UpdateStage.installing) {
        return const SizedBox.shrink();
      }
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(updateLabel(engagement)),
              if (stage == UpdateStage.downloading ||
                  stage == UpdateStage.installing)
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: LinearProgressIndicator(),
                )
              else
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: engagement.busy
                        ? null
                        : () => actOnUpdate(context, engagement),
                    child: Text(
                      stage == UpdateStage.ready
                          ? 'Restart to install'
                          : 'Update',
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
}

class AppStoreSettings extends StatelessWidget {
  const AppStoreSettings({super.key, required this.engagement});
  final AppEngagement engagement;
  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: engagement,
    builder: (context, _) => Column(
      children: [
        if (engagement.store.supportsReviews)
          ListTile(
            leading: const Icon(Icons.rate_review_outlined),
            title: const Text('Write a review'),
            subtitle: const Text('Share your experience on the store'),
            onTap: () => openStoreReview(context, engagement),
          ),
        if (engagement.store.supportsUpdates) ...[
          ListTile(
            leading: const Icon(Icons.system_update_outlined),
            title: const Text('Check for updates'),
            subtitle: Text(engagement.updateError ?? updateLabel(engagement)),
            enabled: !engagement.busy,
            onTap: () => engagement.check(),
          ),
          if (engagement.stage == UpdateStage.available ||
              engagement.stage == UpdateStage.ready)
            TextButton(
              onPressed: engagement.busy
                  ? null
                  : () => actOnUpdate(context, engagement),
              child: Text(
                engagement.stage == UpdateStage.ready
                    ? 'Restart to install'
                    : 'Update now',
              ),
            ),
        ],
      ],
    ),
  );
}
