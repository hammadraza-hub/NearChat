import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import '../domain/media.dart';
import '../services/media_vault.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart' show PlatformException;
import '../services/android_nearby.dart';
import '../services/app_engagement.dart';
import '../services/usage_analytics.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../domain/chat.dart';
import '../services/chat_transport.dart';
import '../services/frames.dart';
import '../services/local_history.dart';
import '../services/reconnect_target.dart';
import '../services/connection_notifications.dart';
import '../services/live_mesh.dart';
import '../services/pairings.dart';
import '../services/mesh_chat_messages.dart';
import '../services/mesh_media_transfers.dart';

part 'attachments.dart';
part 'receipts.dart';
part 'reconnect.dart';
part 'mesh_chats.dart';

// Older profiles could exceed the Bluetooth and QR limits with joined emoji.
// Keep the saved preference intact and never split a grapheme on restoration.
String _usableProfileName(String value) {
  final clean = value.replaceAll(RegExp(r'[\x00-\x1f\x7f]'), ' ').trim();
  final result = StringBuffer();
  for (final character in clean.characters.take(40)) {
    if (result.length + character.length > 100) break;
    result.write(character);
  }
  return result.toString().trimRight();
}

class AppState extends ChangeNotifier {
  AppState(
    this.preferences, {
    this.history,
    Radio? transport,
    MediaVault? mediaVault,
    AppEngagement? engagement,
    UsageAnalytics? analytics,
  }) : _engagement = engagement,
       analytics = analytics ?? UsageAnalytics(preferences),
       vault = mediaVault ?? openVault(preferences),
       radio = transport ?? BluetoothRadio(),
       name = _usableProfileName(preferences.getString('profile.name') ?? ''),
       avatar = preferences.getInt('avatar') ?? 0,
       darkMode = preferences.getBool('theme.dark') ?? false,
       identity = preferences.getString('identity') ?? freshId();
  final SharedPreferences preferences;
  final AppEngagement? _engagement;
  late final AppEngagement engagement =
      _engagement ?? AppEngagement(preferences, analytics: analytics);
  final UsageAnalytics analytics;
  final History? history;
  Timer? _relayRetry;
  late final pairings = Pairings(identity);
  LiveMesh? _mesh;
  LiveMesh? get mesh => _mesh;
  late MeshChatMessages _meshText;
  late MeshMediaTransfers _meshMedia;
  final _invites = <String, Conversation>{};
  final _joined = <String, Set<String>>{};
  final _savingMedia = <String>{};
  final _windows = <(String, String, int), Completer<bool>>{};
  static const _blockedKey = 'safety.blockedUsers.v1';
  Future<void> _blockedUpdates = Future.value();

  Map<String, String> get blockedUsers {
    final raw = preferences.getString(_blockedKey);
    if (raw == null) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      return {
        for (final entry in decoded.entries)
          if (entry.key is String && entry.value is String)
            entry.key as String: entry.value as String,
      };
    } catch (_) {
      return {};
    }
  }

  bool isBlocked(String id) => blockedUsers.containsKey(id);

  Future<void> _updateBlocked(Peer peer, bool blocked) {
    final change = _blockedUpdates.then((_) async {
      final users = blockedUsers;
      if (blocked) {
        users[peer.id] = peer.name;
      } else {
        users.remove(peer.id);
      }
      if (!await preferences.setString(_blockedKey, jsonEncode(users))) {
        throw StateError('Could not save blocked users.');
      }
      if (blocked && (_mesh?.hasPeer(peer.id) ?? false)) {
        await stop('Mesh disconnected after blocking a user.');
        return;
      }
      if (blocked && _autoAttempt && reconnectTarget?.peer.id == peer.id) {
        await stop('Disconnected after blocking a user.');
        return;
      }
      if (blocked &&
          active &&
          (connected.values.any((p) => p.id == peer.id) ||
              (current?.members.any((p) => p.id == peer.id) ?? false))) {
        await stop('Disconnected after blocking a user.');
      } else {
        if (blocked) {
          for (final entry in requests.entries.toList()) {
            if (entry.value.id == peer.id) {
              requests.remove(entry.key);
              _write(entry.key, {'t': 'no'});
            }
          }
        }
        _refresh();
      }
    });
    _blockedUpdates = change.catchError((Object _) {});
    return change;
  }

  Future<void> blockUser(Peer peer) => _updateBlocked(peer, true);
  Future<void> unblockUser(Peer peer) => _updateBlocked(peer, false);
  final MediaVault vault;
  final _incoming = <String, IncomingMedia>{};
  final _timeouts = <String, Timer>{};
  final _queues = <String, Future<void>>{};
  final _links = <String, int>{};
  // Capabilities belong to one connection, including individual group members.
  final _binaryMedia = <String>{};

  void _negotiateMedia(String link, Packet data) {
    if (data['binaryMedia'] == 1) {
      _binaryMedia.add(link);
    } else {
      _binaryMedia.remove(link);
    }
  }

  int _generation = 0;
  bool _disposed = false;
  final Radio radio;
  String name;
  final String identity;
  int avatar;
  bool darkMode;
  void notifyTermsAccepted() => notifyListeners();
  bool get demo => !BluetoothRadio.supported && radio is BluetoothRadio;
  final List<Conversation> _conversations = [];
  List<Conversation> get conversations => List.unmodifiable(_conversations);
  final nearby = <String, Peer>{},
      requests = <String, Peer>{},
      connected = <String, Peer>{};
  bool paired = false;
  ReconnectTarget? get reconnectTarget => ReconnectTarget.decode(
    preferences.getString('bluetooth.reconnectTarget'),
  );
  bool get autoReconnectEnabled =>
      preferences.getBool('bluetooth.autoReconnect') ?? true;
  String? connectionNotice;
  void dismissConnectionNotice() {
    connectionNotice = null;
    _refresh();
  }

  bool _autoStarted = false, _autoAttempt = false, _autoConnecting = false;
  bool get reconnecting => _autoAttempt && current == null;
  Timer? _reconnectTimer;
  Timer? _candidateTimer;
  final _recentReconnectLinks = <String>[];
  int _reconnectEpoch = 0, _reconnectFailures = 0;
  String? _autoClientNonce, _autoHostNonce;
  final _reconnectCapabilities = <String>{};
  final _reconnectOffers = <String, String>{};
  final _reconnectProofs = <String, String>{};
  final _reconnectChallenges = <String, (String, String)>{};
  bool _scanFinished = false;
  bool get showingDiscovery =>
      active && !host && !paired && joining == null && current == null;
  bool get scanning => showingDiscovery && !_scanFinished;
  bool get supportsPaired =>
      BluetoothRadio.isAndroid && radio is BluetoothRadio;

  Future<void> openBluetoothSettings() async {
    try {
      await AndroidNearby.settings();
    } catch (_) {
      _issue('Open Bluetooth settings on your phone to pair the devices.');
    }
  }

  bool host = false, busy = false, active = false;
  String? error, joining;
  Conversation? current;
  String? groupName;
  String? groupId;
  Timer? _approval;
  final _pending = <String, Set<String>>{};
  final _deadlines = <String, Timer>{};
  Future<void> _saving = Future.value();
  final _onlineChats = <String>{};
  // Only a discovery hint. A private session still needs the saved pair key.
  final _lastChatLinks = <String, String>{};

  @override
  void notifyListeners() {
    final now = DateTime.now();
    var changed = false;
    for (final chat in _conversations.where((c) => !c.demo && !c.isGroup)) {
      final connectedNow =
          online(chat) && !chat.members.any((peer) => isBlocked(peer.id));
      final wasOnline = _onlineChats.contains(chat.id);
      if (connectedNow) {
        _onlineChats.add(chat.id);
      } else {
        _onlineChats.remove(chat.id);
      }
      if ((connectedNow &&
              (!wasOnline ||
                  chat.lastSeen == null ||
                  now.difference(chat.lastSeen!).inSeconds >= 30)) ||
          (!connectedNow && wasOnline)) {
        chat.lastSeen = now;
        changed = true;
      }
    }
    if (changed) unawaited(_save());
    super.notifyListeners();
  }

  String get snapshot => jsonEncode(_conversations);
  Future<void> load() async {
    if (!await preferences.setString('identity', identity)) {
      throw StateError(
        'Could not save this phone identity. Check device storage and retry.',
      );
    }
    if (!demo) {
      try {
        await pairings.load();
      } catch (_) {
        // A locked key store must not cause a new QR to replace saved keys.
        pairings.locked = true;
      }
    }
    final json = await history?.read();
    if (json != null) {
      _conversations.addAll(_parse(json));
    }
  }

  List<Conversation> _parse(String raw) {
    final chats = [
      for (final row in jsonDecode(raw) as List) Conversation.from(row),
    ];
    if (chats.map((c) => c.id).toSet().length != chats.length ||
        chats.any(
          (c) => c.title.trim().isEmpty || c.title.length > 100 || c.id.isEmpty,
        )) {
      throw const FormatException('Invalid local history');
    }
    return chats;
  }

  Future<void> _save() {
    final store = history;
    if (store == null) {
      return Future.value();
    }
    final json = snapshot;
    final op = _saving.then((_) => store.write(json));
    _saving = op.then<void>(
      (_) {
        if (!_disposed &&
            error == 'Could not save history. Check device storage.') {
          error = null;
          _refresh();
        }
      },
      onError: (Object _) {
        if (!_disposed) {
          error = 'Could not save history. Check device storage.';
          _refresh();
        }
      },
    );
    return op;
  }

  Future<void> setName(String value, [int? icon]) async {
    final clean = value.trim();
    if (clean.isEmpty || clean.characters.length > 40) {
      throw ArgumentError('Enter a name of up to 40 characters.');
    }
    if (_usableProfileName(clean) != clean) {
      throw ArgumentError(
        'Use a shorter name with fewer combined symbols or emoji.',
      );
    }
    if (!await preferences.setString('profile.name', clean)) {
      throw StateError('Could not save name.');
    }
    if (icon != null) {
      await preferences.setInt('avatar', icon);
      avatar = icon;
    }
    name = clean;
    notifyListeners();
  }

  Future<void> setDarkMode(bool value) async {
    await preferences.setBool('theme.dark', value);
    darkMode = value;
    notifyListeners();
  }

  Conversation _chat(
    String id,
    String title,
    List<Peer> peers, {
    bool group = false,
    bool sample = false,
    bool mesh = false,
  }) {
    var chat = _conversations.where((c) => c.id == id).firstOrNull;
    if (chat == null) {
      chat = Conversation(
        id: id,
        title: title,
        members: [...peers],
        isGroup: group,
        demo: sample,
        mesh: mesh,
      );
      _conversations.insert(0, chat);
    } else {
      if (chat.mesh != mesh || chat.isGroup != group) {
        throw StateError('Conversation type does not match.');
      }
      chat.title = title;
      chat.members
        ..clear()
        ..addAll(peers);
    }
    _save();
    notifyListeners();
    return chat;
  }

  Conversation openPrivate(Peer peer) =>
      _chat(peer.id, peer.name, [peer], sample: true);
  Conversation createGroup(String title, List<Peer> members) {
    if (title.trim().isEmpty ||
        title.trim().characters.length > 40 ||
        members.map((p) => p.id).toSet().length < 2) {
      throw ArgumentError('Choose a name and at least two people.');
    }
    return _chat(freshId(), title.trim(), members, group: true, sample: true);
  }

  void _push(Conversation chat, ChatMessage message) {
    chat.messages.add(message);
    if (!message.isMine) {
      chat.unread++;
    }
    _conversations.remove(chat);
    _conversations.insert(0, chat);
    _save();
    notifyListeners();
  }

  void addPreviewMessage(Conversation chat, String text) {
    final body = text.trim();
    if (body.isEmpty) {
      return;
    }
    if (!chat.demo || !_conversations.contains(chat)) {
      throw StateError('Unknown preview chat.');
    }
    if (body.characters.length > 1000) {
      throw ArgumentError('Maximum 1000 characters.');
    }
    _push(
      chat,
      ChatMessage(
        id: freshId(),
        text: body,
        sentAt: DateTime.now(),
        isMine: true,
      ),
    );
  }

  void clearChats() {
    if (active) {
      throw StateError('Disconnect first.');
    }
    final removed = [..._conversations];
    _conversations.clear();
    _prune(removed);
    notifyListeners();
  }

  void forget(Conversation c) {
    if (current == c || (usesRelay(c) && _mesh != null)) {
      throw StateError('Disconnect first.');
    }
    _conversations.remove(c);
    _prune([c]);
    notifyListeners();
  }

  void _refresh() {
    if (!_disposed) notifyListeners();
  }

  void dismiss() {
    error = null;
    notifyListeners();
  }

  void _issue(String message) {
    error = message;
    notifyListeners();
  }

  Future<void> start({
    required bool hosting,
    bool usePaired = false,
    String? group,
    String? room,
  }) async {
    if (active || busy) {
      return;
    }
    _relayRetry?.cancel();
    host = hosting;
    _scanFinished = false;
    paired = usePaired && supportsPaired && group == null;
    String? startupFailure;
    final transport = radio;
    if (transport is BluetoothRadio) {
      transport.paired = paired;
      transport.automatic = _autoAttempt;
      transport.backgroundScan =
          _autoAttempt &&
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed;
      transport.onScanFinished = () {
        _scanFinished = true;
        _refresh();
        if (_autoAttempt && current == null) {
          unawaited(stop('Waiting for the saved phone.', true));
        }
      };
      transport.onFailure = (reason) {
        if (_disposed) return;
        if (active) {
          unawaited(stop(reason, _shouldRetryReconnect));
        } else {
          startupFailure = reason;
        }
      };
    }
    groupName = group;
    groupId = group == null ? null : room ?? freshId();
    busy = true;
    error = null;
    notifyListeners();
    final startGeneration = _generation;
    try {
      await radio.start(host, _receive, (p) {
        if (_disposed) return;
        nearby[p.id] = p;
        notifyListeners();
        _tryAutoJoin();
      }, _lost);
      if (startupFailure != null) throw StateError(startupFailure!);
      if (_disposed || startGeneration != _generation) {
        await radio.stop();
        return;
      }
      active = true;
      analytics.event(UsageEvent.bluetoothStarted);
      _tryAutoJoin();
    } catch (e) {
      await radio.stop();
      analytics.event(UsageEvent.bluetoothStartFailed);
      nearby.clear();
      error = switch (e) {
        StateError() => e.message,
        PlatformException(
          code: 'permission' || 'off' || 'location' || 'listen' || 'bluetooth',
        ) =>
          e.message ?? 'Check Bluetooth permissions.',
        _ =>
          hosting
              ? 'Could not broadcast. Try hosting on the other phone.'
              : 'Bluetooth scan could not start. Check permissions and try again.',
      };
    } finally {
      busy = false;
      _refresh();
      _tryAutoJoin();
      if (_autoAttempt && !active) _scheduleReconnect();
    }
  }

  Future<void> join(String link) async {
    if (_mesh != null || !active || busy || host || joining != null) {
      return;
    }
    joining = link;
    final sessionGeneration = _generation;
    final automaticJoin = _autoAttempt;
    busy = true;
    error = null;
    notifyListeners();
    try {
      await radio.join(link).timeout(const Duration(seconds: 20));
      if (!active || sessionGeneration != _generation || joining != link) {
        return;
      }
      if (automaticJoin) {
        final target = reconnectTarget!;
        final nonce = _autoClientNonce = freshId();
        await radio.send(link, {
          't': 'reconnect',
          if (link == target.link)
            'id': identity
          else
            'lookup': reconnectProof(
              target.key,
              'lookup',
              target.peer.id,
              identity,
              nonce,
              '',
            ),
          'nonce': nonce,
        });
      } else {
        await radio.send(link, {
          't': 'ask',
          'who': Peer(identity, name),
          'binaryMedia': 1,
          'reconnect': 1,
        });
      }
      if (sessionGeneration == _generation &&
          joining == link &&
          current == null) {
        _approval = Timer(Duration(seconds: automaticJoin ? 10 : 60), () {
          if (sessionGeneration == _generation && current == null) {
            unawaited(stop('No response from the host.', automaticJoin));
          }
        });
      }
    } catch (_) {
      if (!_disposed && sessionGeneration == _generation) {
        await stop(
          paired
              ? 'Could not connect. Start a paired chat on the other phone first.'
              : 'Could not join. Move closer and try again.',
          automaticJoin,
        );
      }
    } finally {
      if (sessionGeneration == _generation) {
        busy = false;
        _refresh();
      }
    }
  }

  bool get full => connected.length >= (groupName == null ? 1 : 6);

  void startGroupFromPrivate() {
    if (!active ||
        !host ||
        paired ||
        groupId != null ||
        current == null ||
        connected.length != 1) {
      throw StateError('Connect one person in a nearby chat first.');
    }
    if (_pending.isNotEmpty || _incoming.isNotEmpty) {
      throw StateError('Wait for messages and files to finish sending first.');
    }
    groupId = freshId();
    groupName = 'Nearby group';
    current = _chat(
      groupId!,
      groupName!,
      connected.values.toList(),
      group: true,
    );
    _roster();
    notifyListeners();
  }

  Future<void> answer(String link, bool accept) async {
    final peer = requests.remove(link);
    if (peer == null) {
      return;
    }
    if (!accept ||
        isBlocked(peer.id) ||
        full ||
        peer.id == identity ||
        connected.values.any((p) => p.id == peer.id)) {
      _write(link, {'t': 'no'});
      notifyListeners();
      return;
    }
    if (groupId == null && _reconnectCapabilities.remove(link)) {
      final key = '${freshId()}${freshId()}';
      final generation = _generation;
      final linkVersion = _links[link] ?? 0;
      try {
        await _saveReconnect(
          ReconnectTarget(
            peer: peer,
            key: key,
            host: true,
            paired: paired,
            link: '',
          ),
        );
        if (active && !isBlocked(peer.id)) _reconnectOffers[link] = key;
      } catch (_) {
        // The approved chat can proceed without automatic reconnect.
      }
      if (!active ||
          _generation != generation ||
          (_links[link] ?? 0) != linkVersion ||
          isBlocked(peer.id) ||
          full ||
          connected.containsKey(link)) {
        _reconnectOffers.remove(link);
        return;
      }
    }
    _autoAttempt = false;
    connected[link] = peer;
    current = _chat(
      groupId ?? 'dm-${peer.id}',
      groupName ?? peer.name,
      connected.values.toList(),
      group: groupId != null,
    );
    if (full) {
      for (final key in requests.keys) {
        _write(key, {'t': 'no'});
      }
      requests.clear();
    }
    _roster();
    _syncReadReceipts(link);
    notifyListeners();
  }

  void _roster() {
    if (current == null) {
      return;
    }
    current!.members
      ..clear()
      ..addAll(connected.values);
    for (final key in connected.keys) {
      _write(key, {
        't': 'yes',
        'binaryMedia': 1,
        'room': groupId,
        'title': groupName,
        'who': Peer(identity, name),
        if (_reconnectOffers.containsKey(key))
          'reconnectKey': _reconnectOffers.remove(key),
        if (_reconnectProofs.containsKey(key))
          'reconnectProof': _reconnectProofs.remove(key),
        'others': [
          for (final e in connected.entries)
            if (e.key != key) e.value,
        ],
      });
    }
    _flushQueuedText(current!);
    _save();
  }

  void _write(String link, Packet packet) {
    radio.send(link, packet).catchError((Object _) {
      if (active) {
        _issue('A Bluetooth transfer failed. Check the connection.');
      }
    });
  }

  void _lost(String link) {
    if (!active) {
      return;
    }
    if (link.isEmpty || !host) {
      unawaited(stop('Connection ended.', _shouldRetryReconnect));
      return;
    }
    _resetLink(link);
    _reconnectChallenges.remove(link);
    requests.remove(link);
    if (connected.remove(link) != null) {
      connectionNotice = null;
      if (connected.isEmpty) {
        current = null;
      } else {
        _roster();
      }
    }
    notifyListeners();
  }

  Future<void> stop([
    String? reason,
    bool retry = false,
    bool keepBackgroundForRelayRetry = false,
  ]) async {
    if (!retry && !keepBackgroundForRelayRetry && radio is BluetoothRadio) {
      await (radio as BluetoothRadio).stopBackgroundService();
    }
    _relayRetry?.cancel();
    _candidateTimer?.cancel();
    _candidateTimer = null;
    if (!retry) _recentReconnectLinks.clear();
    final meshSession = _detachMesh();
    connectionNotice = null;
    _reconnectTimer?.cancel();
    if (!retry) _reconnectEpoch++;
    _autoConnecting = false;
    _autoClientNonce = null;
    _autoHostNonce = null;
    _reconnectChallenges.clear();
    _reconnectOffers.clear();
    _reconnectCapabilities.clear();
    _reconnectProofs.clear();
    _autoAttempt = false;
    _resetMedia();
    _approval?.cancel();
    active = false;
    busy = true;
    final currentChat = current;
    if (currentChat != null) {
      for (final m in currentChat.messages) {
        if (m.status == MessageStatus.pending ||
            m.status == MessageStatus.sent ||
            m.status == MessageStatus.receivedByHost) {
          _interruptDelivery(currentChat, m);
        }
      }
      _save();
    }
    for (final timer in _deadlines.values) {
      timer.cancel();
    }
    _deadlines.clear();
    _pending.clear();
    joining = null;
    current = null;
    requests.clear();
    connected.clear();
    nearby.clear();
    error = reason;
    notifyListeners();
    try {
      if (meshSession != null) {
        await meshSession.stop();
      } else {
        await radio.stop();
      }
    } finally {
      busy = false;
      _refresh();
      if (retry) _scheduleReconnect();
    }
  }

  void _receive(String link, Packet data) {
    if (!active) {
      return;
    }
    try {
      final kind = data['t'];
      if (_handleReconnectPacket(link, data)) return;
      if (host && kind == 'ask' && !connected.containsKey(link)) {
        final peer = Peer.from(data['who']);
        if (full ||
            isBlocked(peer.id) ||
            !RegExp(r'^[0-9a-f]{32}$').hasMatch(peer.id) ||
            peer.name.trim().isEmpty ||
            peer.name.characters.length > 40) {
          _write(link, {'t': 'no'});
          return;
        }
        _negotiateMedia(link, data);
        if (data['reconnect'] == 1 && groupId == null) {
          _reconnectCapabilities.add(link);
        }
        requests[link] = peer;
        notifyListeners();
        return;
      }
      if (!host && link == joining) {
        if (kind == 'no') {
          unawaited(stop('Your request was declined.', _autoAttempt));
          return;
        }
        if (kind == 'yes') {
          final owner = Peer.from(data['who']);
          if (_autoAttempt && !_verifyReconnectHost(owner, data)) {
            unawaited(stop('Could not verify the saved phone.', true));
            return;
          }
          final String? group = data['room'];
          if (group != null && !RegExp(r'^[0-9a-f]{32}$').hasMatch(group)) {
            return;
          }
          if (group != null &&
              _conversations.any((c) => c.id == group && c.mesh)) {
            return;
          }
          final peers = [
            owner,
            for (final item in data['others']) Peer.from(item),
          ];
          if (peers.any((peer) => isBlocked(peer.id))) {
            unawaited(stop('Disconnected because a participant is blocked.'));
            return;
          }
          final String title = group == null ? owner.name : data['title'];
          if (title.characters.length > 40 || peers.length > 6) {
            return;
          }
          _approval?.cancel();
          _negotiateMedia(link, data);
          connected[link] = owner;
          final movedToGroup =
              group != null && current != null && !current!.isGroup;
          current = _chat(
            group ?? 'dm-${owner.id}',
            title,
            peers,
            group: group != null,
          );
          if (movedToGroup) {
            connectionNotice =
                '${owner.name} started a group. Your private chat remains separate.';
          }
          if (!_autoAttempt && group == null) {
            final key = data['reconnectKey'];
            if (key is String && RegExp(r'^[0-9a-f]{64}$').hasMatch(key)) {
              unawaited(
                _saveReconnect(
                  ReconnectTarget(
                    peer: owner,
                    key: key,
                    host: false,
                    paired: paired,
                    link: link,
                  ),
                ).catchError((Object _) {}),
              );
            }
          } else if (_autoAttempt && group == null) {
            _onReconnected(owner);
          }
          _syncReadReceipts(link);
          _flushQueuedText(current!);
          notifyListeners();
          return;
        }
      }
      final chat = current;
      final sender = connected[link];
      if (sender == null || chat == null) {
        return;
      }
      if (isBlocked(sender.id)) {
        unawaited(stop('Disconnected because a participant is blocked.'));
        return;
      }
      final String id = data['id'];
      if (!RegExp(r'^[0-9a-f]{32}$').hasMatch(id)) {
        return;
      }
      if (kind == 'file' || kind == 'chunk') {
        _receivePart(link, chat, sender, id, data);
        return;
      }
      if (_handleReceipt(link, sender, chat, kind, id)) return;
      if (kind != 'msg') {
        return;
      }
      final String text = data['text'];
      if (text.trim().isEmpty || text.characters.length > 1000) {
        return;
      }
      final String author = host || !chat.isGroup
          ? sender.name
          : data['author'];
      if (author.characters.length > 40) {
        return;
      }
      final existing = chat.messages.where((m) => m.id == id).firstOrNull;
      if (existing != null) {
        if (!existing.isMine &&
            existing.sourceId == sender.id &&
            existing.text == text) {
          _ackIncoming(link, chat, existing);
          _relayText(chat, link, existing);
        }
        return;
      }
      final incoming = ChatMessage(
        sourceId: sender.id,
        targets: _relayTargets(chat, link),
        id: id,
        text: text,
        sentAt: DateTime.now(),
        isMine: false,
        author: author,
        status: MessageStatus.delivered,
      );
      _push(chat, incoming);
      _ackIncoming(link, chat, incoming);
      _relayText(chat, link, incoming);
    } catch (_) {
      _issue('Ignored an invalid message.');
    }
  }

  bool canQueueText(Conversation chat) =>
      !_disposed &&
      !chat.isGroup &&
      !chat.demo &&
      chat.members.length == 1 &&
      _conversations.contains(chat) &&
      !isBlocked(chat.members.single.id);

  void _interruptDelivery(Conversation chat, ChatMessage message) {
    _pending.remove(message.id);
    _deadlines.remove(message.id)?.cancel();
    message.status = message.attachment == null && canQueueText(chat)
        ? MessageStatus.queued
        : MessageStatus.failed;
  }

  void _flushQueuedText(Conversation chat) {
    if (!canQueueText(chat) || !online(chat)) return;
    final peerId = chat.members.single.id;
    final routed = usesRelay(chat);
    for (final message in chat.messages.toList()) {
      if (message.status != MessageStatus.queued ||
          !message.isMine ||
          message.attachment != null ||
          message.targets.length != 1 ||
          !message.targets.contains(peerId)) {
        continue;
      }
      if (routed) {
        _dispatchMesh(chat, message, null);
      } else if (message.allowDirectDelivery) {
        _dispatchDirectText(chat, message, retry: true);
      }
    }
  }

  void send(Conversation chat, String body, {ChatMessage? retry}) {
    if (retry == null && !online(chat) && canQueueText(chat)) {
      final text = body.trim();
      if (text.isEmpty) return;
      if (text.characters.length > 1000) {
        throw ArgumentError('Maximum 1000 characters.');
      }
      _push(
        chat,
        ChatMessage(
          id: freshId(),
          text: text,
          sentAt: DateTime.now(),
          isMine: true,
          targets: [chat.members.single.id],
          status: MessageStatus.queued,
          allowDirectDelivery: !usesRelay(chat),
        ),
      );
      return;
    }
    if (usesRelay(chat)) {
      _sendMesh(chat, body, retry);
      return;
    }
    if (chat.members.any((peer) => isBlocked(peer.id))) {
      throw StateError('Unblock this user before sending messages.');
    }
    if (retry?.attachment != null) {
      if (chat == current &&
          connected.isNotEmpty &&
          retry!.status == MessageStatus.failed) {
        unawaited(_retryMedia(chat, retry));
      }
      return;
    }
    final text = body.trim();
    if (text.isEmpty) {
      return;
    }
    if (chat.demo) {
      addPreviewMessage(chat, text);
      return;
    }
    if (chat != current || connected.isEmpty) {
      throw StateError('Reconnect to send.');
    }
    final message =
        retry ??
        ChatMessage(
          id: freshId(),
          text: text,
          targets: connected.values.map((p) => p.id),
          sentAt: DateTime.now(),
          isMine: true,
        );
    _dispatchDirectText(chat, message, retry: retry != null);
  }

  void _dispatchDirectText(
    Conversation chat,
    ChatMessage message, {
    required bool retry,
  }) {
    message.allowDirectDelivery = !chat.isGroup;
    message.status = MessageStatus.pending;
    if (!retry) {
      _push(chat, message);
    } else {
      notifyListeners();
    }
    final targets = _beginDelivery(
      message,
      includeConfirmed: retry && chat.isGroup && !host,
    );
    if (targets.isEmpty) return;
    final attempt = _pending[message.id];
    unawaited(
      Future.wait([
        for (final link in targets)
          radio.send(link, {
            't': 'msg',
            'id': message.id,
            'author': name,
            'text': message.text,
          }),
      ]).then<void>(
        (_) {
          if (identical(attempt, _pending[message.id])) _sent(message);
        },
        onError: (Object _) {
          if (identical(attempt, _pending[message.id])) _failDelivery(message);
        },
      ),
    );
  }

  @override
  void dispose() {
    engagement.dispose();
    analytics.dispose();
    if (radio is BluetoothRadio) {
      unawaited((radio as BluetoothRadio).stopBackgroundService());
    }
    _relayRetry?.cancel();
    _candidateTimer?.cancel();
    _disposed = true;
    _reconnectEpoch++;
    _reconnectTimer?.cancel();
    _resetMedia();
    _approval?.cancel();
    for (final t in _deadlines.values) {
      t.cancel();
    }
    final session = _detachMesh();
    if (session != null) {
      unawaited(session.stop());
    } else if (active) {
      unawaited(radio.stop());
    }
    super.dispose();
  }
}
