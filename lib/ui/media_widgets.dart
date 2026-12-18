import 'dart:async';
import 'dart:math' show min, sqrt;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:record/record.dart';
import 'package:image_picker/image_picker.dart';
import 'package:file_selector/file_selector.dart' as files;
import 'package:image/image.dart' as img;
import '../domain/chat.dart';
import '../domain/media.dart';
import '../state/app_state.dart';
import '../services/media_vault.dart';

// Bound outgoing photos separately from the existing receive and history limit.
const photoBudget = 20 * 1024;
const photoEdge = 720;

Uint8List compressPhoto(Uint8List input) {
  final original = img.decodeImage(input, frame: 0);
  if (original == null) {
    throw const FormatException('Choose a JPEG or PNG photo.');
  }
  final source = img.bakeOrientation(original);
  source.exif = img.ExifData();
  source.iccProfile = null;
  final longest = source.width >= source.height ? source.width : source.height;
  var edge = longest.clamp(1, photoEdge);
  for (final quality in [68, 58, 50, 42, 36]) {
    // Use the original pixels on each pass rather than recompressing a JPEG.
    final photo = edge == longest
        ? source
        : img.copyResize(
            source,
            width: source.width >= source.height ? edge : null,
            height: source.height > source.width ? edge : null,
            interpolation: img.Interpolation.average,
          );
    final jpeg = img.encodeJpg(
      photo,
      quality: quality,
      chroma: img.JpegChroma.yuv420,
    );
    if (jpeg.length <= photoBudget) return jpeg;
    // A very detailed image needs a larger reduction than a mostly flat one.
    final scale = sqrt(photoBudget / jpeg.length).clamp(0.5, 0.93);
    edge = (edge * scale).round().clamp(min(192, edge), edge);
  }
  throw const FormatException('Choose a smaller photo.');
}

RecordConfig voiceConfig(AudioEncoder encoder) => RecordConfig(
  encoder: encoder,
  bitRate: 16000,
  sampleRate: 16000,
  numChannels: 1,
);

enum _Pick { camera, gallery, audio, voice }

class MediaButton extends StatefulWidget {
  const MediaButton({
    super.key,
    required this.state,
    required this.chat,
    this.mic = false,
    this.camera = false,
  });
  final AppState state;
  final Conversation chat;
  final bool mic, camera;
  @override
  State<MediaButton> createState() => _MediaButtonState();
}

class _MediaButtonState extends State<MediaButton> {
  bool busy = false;
  Future<void> pick() async {
    FocusScope.of(context).unfocus();
    final state = widget.state, chat = widget.chat;
    final action = widget.mic
        ? _Pick.voice
        : widget.camera
        ? _Pick.camera
        : await showModalBottomSheet<_Pick>(
            context: context,
            showDragHandle: true,
            builder: (ctx) => SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final row in [
                    (
                      _Pick.camera,
                      Icons.photo_camera_outlined,
                      'Camera',
                      'Take a new photo',
                    ),
                    (
                      _Pick.gallery,
                      Icons.photo_library_outlined,
                      'Gallery',
                      'Choose a photo',
                    ),
                    (
                      _Pick.audio,
                      Icons.audio_file_outlined,
                      'Audio file',
                      'MP3 or M4A • up to 192 KB',
                    ),
                    (
                      _Pick.voice,
                      Icons.mic_none_rounded,
                      'Voice note',
                      'Record up to 30 seconds',
                    ),
                  ])
                    ListTile(
                      leading: CircleAvatar(child: Icon(row.$2)),
                      title: Text(row.$3),
                      subtitle: Text(row.$4),
                      onTap: () => Navigator.pop(ctx, row.$1),
                    ),
                  const SizedBox(height: 12),
                ],
              ),
            ),
          );
    if (!mounted || action == null) return;
    setState(() => busy = true);
    try {
      Uint8List bytes;
      Attachment asset;
      if (action == _Pick.voice) {
        final result = await showModalBottomSheet<(Attachment, Uint8List)>(
          context: context,
          isDismissible: false,
          enableDrag: false,
          builder: (_) => const _VoiceRecorder(),
        );
        if (result == null || !mounted) return;
        asset = result.$1;
        bytes = result.$2;
      } else if (action == _Pick.audio) {
        final file = await files.openFile(
          acceptedTypeGroups: const [
            files.XTypeGroup(
              label: 'Audio',
              extensions: ['mp3', 'm4a'],
              mimeTypes: ['audio/mpeg', 'audio/mp4', 'audio/x-m4a'],
              uniformTypeIdentifiers: ['public.mp3', 'public.mpeg-4-audio'],
            ),
          ],
        );
        if (file == null) return;
        if (await file.length() > mediaLimit) {
          throw const FormatException('Choose an MP3 or M4A up to 192 KB.');
        }
        bytes = await file.readAsBytes();
        asset = Attachment.describe(
          file.name.toLowerCase().endsWith('.mp3') ? mp3Mime : voiceMime,
          bytes,
        );
      } else {
        final file = await ImagePicker().pickImage(
          source: action == _Pick.camera
              ? ImageSource.camera
              : ImageSource.gallery,
          maxWidth: 960,
          maxHeight: 960,
          imageQuality: 88,
          requestFullMetadata: false,
        );
        if (file == null) return;
        if (await file.length() > 12 * 1024 * 1024) {
          throw const FormatException('Choose a smaller photo.');
        }
        bytes = await compute(compressPhoto, await file.readAsBytes());
        asset = Attachment.describe(photoMime, bytes);
      }
      if (!mounted) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(
            'Send to ${chat.title}?',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (asset.photo)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: Image.memory(
                      bytes,
                      fit: BoxFit.contain,
                      height: 220,
                      width: 280,
                    ),
                  )
                else
                  VoicePlayer(asset: asset, bytes: bytes),
                const SizedBox(height: 12),
                Text(
                  '${asset.photo || action == _Pick.voice ? 'Compressed · ' : ''}${asset.info} · ${chat.demo ? 'Local preview' : 'Bluetooth'}',
                  style: Theme.of(ctx).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton.icon(
              onPressed: () => Navigator.pop(ctx, true),
              icon: const Icon(Icons.send_rounded),
              label: const Text('Send'),
            ),
          ],
        ),
      );
      if (confirmed == true && mounted) {
        await state.sendMedia(chat, asset, bytes);
      }
    } catch (e) {
      if (mounted) {
        final message = e is FormatException
            ? e.message
            : e is StateError
            ? e.message
            : 'Could not open media. Check permissions and available storage.';
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(message)));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final icon = busy
        ? const SizedBox.square(
            dimension: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : Icon(
            widget.mic
                ? Icons.mic_rounded
                : widget.camera
                ? Icons.photo_camera_outlined
                : Icons.add_circle_outline_rounded,
          );
    return widget.mic
        ? IconButton.filled(
            tooltip: 'Record voice note',
            onPressed: busy ? null : pick,
            icon: icon,
          )
        : IconButton(
            tooltip: widget.camera ? 'Camera' : 'Attach photo or audio',
            onPressed: busy ? null : pick,
            icon: icon,
          );
  }
}

String _clock(int seconds) =>
    '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';

class _VoiceRecorder extends StatefulWidget {
  const _VoiceRecorder();
  @override
  State<_VoiceRecorder> createState() => _VoiceRecorderState();
}

class _VoiceRecorderState extends State<_VoiceRecorder>
    with WidgetsBindingObserver {
  final _recorder = AudioRecorder();
  final _clockWatch = Stopwatch();
  Timer? timer;
  bool recording = false, finishing = false;
  String? error;
  String mime = voiceMime;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(start());
  }

  Future<void> start() async {
    try {
      if (!await _recorder.hasPermission()) {
        if (mounted) {
          setState(
            () => error =
                'Allow microphone access in Settings to record a voice note.',
          );
        }
        return;
      }
      if (!mounted || finishing) return;
      var encoder = AudioEncoder.aacLc;
      if (kIsWeb && !await _recorder.isEncoderSupported(encoder)) {
        encoder = AudioEncoder.opus;
        mime = webVoiceMime;
      }
      final path = await recordingPath(freshId());
      if (!mounted || finishing) return;
      await _recorder.start(voiceConfig(encoder), path: path);
      if (!mounted || finishing) return;
      _clockWatch.start();
      setState(() => recording = true);
      timer = Timer.periodic(const Duration(milliseconds: 250), (_) {
        if (_clockWatch.elapsed.inSeconds >= 30) {
          unawaited(finish());
        } else {
          setState(() {});
        }
      });
    } catch (_) {
      if (mounted) {
        setState(
          () =>
              error = 'Microphone unavailable. Check permission and try again.',
        );
      }
    }
  }

  Future<void> finish() async {
    if (!recording || finishing) return;
    finishing = true;
    timer?.cancel();
    _clockWatch.stop();
    setState(() => recording = false);
    try {
      final path = await _recorder.stop();
      if (path == null) throw StateError('No audio');
      final bytes = await takeRecording(path);
      if (bytes.length > mediaLimit) {
        throw const FormatException('Recording too large. Try a shorter note.');
      }
      final asset = Attachment.describe(
        mime,
        bytes,
        seconds: (_clockWatch.elapsedMilliseconds / 1000).ceil().clamp(1, 30),
      );
      if (mounted) Navigator.pop(context, (asset, bytes));
    } catch (e) {
      if (mounted) {
        setState(
          () => error = e is FormatException
              ? e.message
              : 'Could not finish recording. Try again.',
        );
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (recording && state != AppLifecycleState.resumed) unawaited(finish());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    timer?.cancel();
    final discard = !finishing;
    finishing = true;
    unawaited(() async {
      try {
        if (discard) await _recorder.cancel();
      } catch (_) {}
      await _recorder.dispose();
    }());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(18, 22, 18, 22),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.mic_rounded,
            size: 38,
            color: recording
                ? Colors.red
                : Theme.of(context).colorScheme.primary,
          ),
          const SizedBox(height: 8),
          Text(
            error ??
                (recording
                    ? 'Recording voice note'
                    : finishing
                    ? 'Preparing audio…'
                    : 'Opening microphone…'),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          if (error == null) ...[
            Text('${_clock(_clockWatch.elapsed.inSeconds)} / 0:30'),
            const SizedBox(height: 12),
            LinearProgressIndicator(
              value: (_clockWatch.elapsedMilliseconds / 30000).clamp(0, 1),
            ),
          ],
          const SizedBox(height: 18),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
              if (error == null)
                FilledButton.icon(
                  onPressed: recording ? finish : null,
                  icon: const Icon(Icons.stop_rounded),
                  label: const Text('Stop & review'),
                ),
            ],
          ),
        ],
      ),
    ),
  );
}

class InlineAttachment extends StatefulWidget {
  const InlineAttachment({super.key, required this.state, required this.asset});
  final AppState state;
  final Attachment asset;
  @override
  State<InlineAttachment> createState() => _InlineAttachmentState();
}

class _InlineAttachmentState extends State<InlineAttachment> {
  late final data = widget.state.vault.read(widget.asset);
  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List>(
    future: data,
    builder: (ctx, snap) {
      if (snap.hasError) return const Text('File unavailable');
      if (!snap.hasData) {
        return const SizedBox(
          width: 175,
          height: 40,
          child: Center(child: LinearProgressIndicator()),
        );
      }
      final bytes = snap.data!;
      if (!widget.asset.photo) {
        return VoicePlayer(bytes: bytes, asset: widget.asset);
      }
      return Semantics(
        label: 'Open photo',
        button: true,
        child: GestureDetector(
          onTap: () => Navigator.push(
            ctx,
            MaterialPageRoute<void>(
              builder: (_) => Scaffold(
                backgroundColor: Colors.black,
                appBar: AppBar(title: const Text('Photo')),
                body: Center(
                  child: InteractiveViewer(
                    maxScale: 5,
                    child: Image.memory(
                      bytes,
                      errorBuilder: (_, _, _) =>
                          const Icon(Icons.broken_image, color: Colors.white),
                    ),
                  ),
                ),
              ),
            ),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Image.memory(
              bytes,
              width: 224,
              height: 176,
              cacheWidth: 480,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => const Text('Cannot open photo'),
            ),
          ),
        ),
      );
    },
  );
}

class VoicePlayer extends StatefulWidget {
  const VoicePlayer({super.key, required this.bytes, required this.asset});
  final Uint8List bytes;
  final Attachment asset;
  @override
  State<VoicePlayer> createState() => _VoicePlayerState();
}

class _VoicePlayerState extends State<VoicePlayer> {
  static AudioPlayer? active;
  AudioPlayer? player;
  bool playing = false, loading = false;
  late int duration = widget.asset.seconds * 1000;
  int position = 0;
  final List<StreamSubscription<dynamic>> subs = [];
  AudioPlayer create() {
    final p = AudioPlayer();
    subs.add(
      p.onPlayerStateChanged.listen((v) {
        if (mounted) setState(() => playing = v == PlayerState.playing);
      }),
    );
    subs.add(
      p.onDurationChanged.listen((v) {
        if (mounted) setState(() => duration = v.inMilliseconds);
      }),
    );
    subs.add(
      p.onPositionChanged.listen((v) {
        if (mounted) setState(() => position = v.inMilliseconds);
      }),
    );
    subs.add(
      p.onPlayerComplete.listen((_) {
        if (mounted) {
          setState(() {
            position = 0;
            playing = false;
          });
        }
      }),
    );
    return p;
  }

  Future<void> toggle() async {
    setState(() => loading = true);
    try {
      final p = player ??= create();
      if (playing) {
        await p.pause();
        return;
      }
      if (active != p) {
        await active?.pause();
        active = p;
      }
      if (!mounted) return;
      if (p.state == PlayerState.paused) {
        await p.resume();
      } else {
        await p.play(BytesSource(widget.bytes, mimeType: widget.asset.mime));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not play this recording.')),
        );
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  void dispose() {
    if (active == player) active = null;
    for (final sub in subs) {
      unawaited(sub.cancel());
    }
    unawaited(player?.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 224,
    child: Row(
      children: [
        IconButton.filled(
          tooltip: playing ? 'Pause' : 'Play audio',
          onPressed: loading ? null : toggle,
          icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                widget.asset.label,
                style: Theme.of(context).textTheme.labelLarge,
              ),
              const SizedBox(height: 5),
              LinearProgressIndicator(
                value: duration > 0 ? (position / duration).clamp(0, 1) : 0,
                borderRadius: BorderRadius.circular(4),
              ),
              const SizedBox(height: 3),
              Text(
                duration > 0
                    ? '${_clock(position ~/ 1000)} / ${_clock((duration / 1000).ceil())}'
                    : widget.asset.info,
                style: Theme.of(context).textTheme.labelSmall,
              ),
            ],
          ),
        ),
      ],
    ),
  );
}
