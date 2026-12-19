import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import '../domain/chat.dart';
import '../state/app_state.dart';

class MessageTicks extends StatelessWidget {
  const MessageTicks({super.key, required this.message, this.previewAge = 0});
  final ChatMessage message;
  final int previewAge;

  @override
  Widget build(BuildContext context) {
    if (!message.isMine) return const SizedBox.shrink();
    final preview = message.status == MessageStatus.localPreview;
    final status = preview
        ? (previewAge == 0
              ? MessageStatus.sent
              : previewAge == 1
              ? MessageStatus.delivered
              : MessageStatus.read)
        : message.status;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final (icon, label) = switch (status) {
      MessageStatus.queued => (Icons.schedule_rounded, 'Waiting for a route'),
      MessageStatus.pending => (Icons.schedule_rounded, 'Sending'),
      MessageStatus.sent => (Icons.done_rounded, 'Sent'),
      MessageStatus.receivedByHost => (Icons.done_rounded, 'Received by host'),
      MessageStatus.delivered => (Icons.done_all_rounded, 'Delivered'),
      MessageStatus.read => (Icons.done_all_rounded, 'Read'),
      MessageStatus.failed => (Icons.error_outline_rounded, 'Unconfirmed'),
      MessageStatus.localPreview => (Icons.done_rounded, 'Preview'),
    };
    final color = status == MessageStatus.read
        ? (dark ? const Color(0xFF59D5FF) : const Color(0xFF0075CB))
        : status == MessageStatus.failed
        ? Theme.of(context).colorScheme.error
        : dark
        ? const Color(0xFFBCC6D4)
        : const Color(0xFF586577);
    final description = preview ? 'Preview · $label' : label;
    return Tooltip(
      message: description,
      excludeFromSemantics: true,
      child: Icon(
        icon,
        color: color,
        size: 18,
        semanticLabel: description,
        textDirection: TextDirection.ltr,
      ),
    );
  }
}

/// Lazy lists prebuild offscreen children. Only report a bubble after layout,
/// while its route is current, the app is active and the bubble is in view.
class ReadOnScreen extends StatefulWidget {
  const ReadOnScreen({
    super.key,
    required this.state,
    required this.chat,
    required this.message,
    required this.child,
  });
  final AppState state;
  final Conversation chat;
  final ChatMessage message;
  final Widget child;
  @override
  State<ReadOnScreen> createState() => _ReadOnScreenState();
}

class _ReadOnScreenState extends State<ReadOnScreen>
    with WidgetsBindingObserver {
  ScrollPosition? position;
  bool queued = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final p = Scrollable.of(context).position;
    if (position != p) {
      position?.removeListener(_schedule);
      position = p;
      p.addListener(_schedule);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _schedule();
  }

  void _schedule() {
    if (!mounted || queued) return;
    queued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      queued = false;
      if (!mounted ||
          widget.message.seenHere ||
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      final box = context.findRenderObject();
      final view = Scrollable.of(context).context.findRenderObject();
      if (box is! RenderBox ||
          view is! RenderBox ||
          !box.attached ||
          !box.hasSize ||
          !view.hasSize) {
        return;
      }
      final y = box.localToGlobal(Offset.zero, ancestor: view).dy;
      final height =
          math.min(view.size.height, y + box.size.height) - math.max(0.0, y);
      if (height > 0 &&
          height >= math.min(view.size.height, box.size.height) * .5) {
        widget.state.markRead(widget.chat, widget.message);
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  Widget build(BuildContext context) {
    if (ModalRoute.isCurrentOf(context) == true) _schedule();
    return widget.child;
  }

  @override
  void dispose() {
    position?.removeListener(_schedule);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}
