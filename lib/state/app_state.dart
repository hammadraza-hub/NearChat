import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import '../domain/media.dart';
import '../services/media_vault.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart' show PlatformException;
import '../services/android_nearby.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../domain/chat.dart';
import '../services/chat_transport.dart';
import '../services/frames.dart';
import '../services/local_history.dart';

part 'attachments.dart';
part 'receipts.dart';

class AppState extends ChangeNotifier {
  AppState(
    this.preferences, {
    this.history,
    Radio? transport,
    MediaVault? mediaVault,
  }) : vault = mediaVault ?? openVault(preferences),
       radio = transport ?? BluetoothRadio(),
       name = preferences.getString('profile.name') ?? '',
       avatar = preferences.getInt('avatar') ?? 0,
       darkMode = preferences.getBool('theme.dark') ?? false,
       identity = preferences.getString('identity') ?? freshId();
  final SharedPreferences preferences;
  final History? history;
  final MediaVault vault;
  final _incoming = <String, IncomingMedia>{};
  final _timeouts = <String, Timer>{};
  final _queues = <String, Future<void>>{};
  final _links = <String, int>{};
  int _generation = 0;
  bool _disposed = false;
  final Radio radio;
  String name;
  final String identity;
  int avatar;
  bool darkMode;
  bool get demo => !BluetoothRadio.supported && radio is BluetoothRadio;
  final List<Conversation> _conversations = [];
  List<Conversation> get conversations => List.unmodifiable(_conversations);
  final nearby = <String, Peer>{},
      requests = <String, Peer>{},
      connected = <String, Peer>{};
  bool paired = false;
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
  String get snapshot => jsonEncode(_conversations);
  Future<void> load() async {
    await preferences.setString('identity', identity);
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
    _saving = op.catchError((Object _) {
      error = 'Could not save history. Check device storage.';
      notifyListeners();
    });
    return op;
  }

  Future<void> setName(String value, [int? icon]) async {
    final clean = value.trim();
    if (clean.isEmpty || clean.characters.length > 40) {
      throw ArgumentError('Enter a name of up to 40 characters.');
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
  }) {
    var chat = _conversations.where((c) => c.id == id).firstOrNull;
    if (chat == null) {
      chat = Conversation(
        id: id,
        title: title,
        members: [...peers],
        isGroup: group,
        demo: sample,
      );
      _conversations.insert(0, chat);
    } else {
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
    if (current == c) {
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
    host = hosting;
    paired = usePaired && supportsPaired && group == null;
    String? startupFailure;
    final transport = radio;
    if (transport is BluetoothRadio) {
      transport.paired = paired;
      transport.onFailure = (reason) {
        if (_disposed) return;
        if (active) {
          unawaited(stop(reason));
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
    try {
      await radio.start(host, _receive, (p) {
        if (_disposed) return;
        nearby[p.id] = p;
        notifyListeners();
      }, _lost);
      if (startupFailure != null) throw StateError(startupFailure!);
      if (_disposed) {
        await radio.stop();
        return;
      }
      active = true;
    } catch (e) {
      await radio.stop();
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
    }
  }

  Future<void> join(String link) async {
    if (!active || busy || host || joining != null) {
      return;
    }
    joining = link;
    busy = true;
    error = null;
    notifyListeners();
    try {
      await radio.join(link).timeout(const Duration(seconds: 20));
      await radio.send(link, {'t': 'ask', 'who': Peer(identity, name)});
      if (joining != null && current == null) {
        _approval = Timer(const Duration(seconds: 60), () {
          unawaited(stop('No response from the host.'));
        });
      }
    } catch (_) {
      await stop(
        paired
            ? 'Could not connect. Start a paired chat on the other phone first.'
            : 'Could not join. Move closer and try again.',
      );
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  bool get full => connected.length >= (groupName == null ? 1 : 6);
  Future<void> answer(String link, bool accept) async {
    final peer = requests.remove(link);
    if (peer == null) {
      return;
    }
    if (!accept ||
        full ||
        peer.id == identity ||
        connected.values.any((p) => p.id == peer.id)) {
      _write(link, {'t': 'no'});
      notifyListeners();
      return;
    }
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
        'room': groupId,
        'title': groupName,
        'who': Peer(identity, name),
        'others': [
          for (final e in connected.entries)
            if (e.key != key) e.value,
        ],
      });
    }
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
      unawaited(stop('Connection ended.'));
      return;
    }
    _resetLink(link);
    requests.remove(link);
    if (connected.remove(link) != null) {
      if (connected.isEmpty) {
        current = null;
      } else {
        _roster();
      }
    }
    notifyListeners();
  }

  Future<void> stop([String? reason]) async {
    _resetMedia();
    _approval?.cancel();
    active = false;
    busy = true;
    final currentChat = current;
    if (currentChat != null) {
      for (final m in currentChat.messages) {
        if (m.status == MessageStatus.pending ||
            m.status == MessageStatus.sent) {
          m.status = MessageStatus.failed;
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
      await radio.stop();
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  void _receive(String link, Packet data) {
    if (!active) {
      return;
    }
    try {
      final kind = data['t'];
      if (host && kind == 'ask' && !connected.containsKey(link)) {
        final peer = Peer.from(data['who']);
        if (full ||
            !RegExp(r'^[0-9a-f]{32}$').hasMatch(peer.id) ||
            peer.name.trim().isEmpty ||
            peer.name.characters.length > 40) {
          _write(link, {'t': 'no'});
          return;
        }
        requests[link] = peer;
        notifyListeners();
        return;
      }
      if (!host && link == joining) {
        if (kind == 'no') {
          unawaited(stop('Your request was declined.'));
          return;
        }
        if (kind == 'yes') {
          final owner = Peer.from(data['who']);
          final String? group = data['room'];
          if (group != null && !RegExp(r'^[0-9a-f]{32}$').hasMatch(group)) {
            return;
          }
          final peers = [
            owner,
            for (final item in data['others']) Peer.from(item),
          ];
          final String title = group == null ? owner.name : data['title'];
          if (title.characters.length > 40 || peers.length > 6) {
            return;
          }
          _approval?.cancel();
          connected[link] = owner;
          current = _chat(
            group ?? 'dm-${owner.id}',
            title,
            peers,
            group: group != null,
          );
          _syncReadReceipts(link);
          notifyListeners();
          return;
        }
      }
      final chat = current;
      final sender = connected[link];
      if (sender == null || chat == null) {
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
      if (host && chat.isGroup) {
        for (final other in connected.keys) {
          if (other != link) {
            _write(other, {
              't': 'msg',
              'id': id,
              'author': author,
              'text': text,
            });
          }
        }
      }
    } catch (_) {
      _issue('Ignored an invalid message.');
    }
  }

  void send(Conversation chat, String body, {ChatMessage? retry}) {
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
    message.status = MessageStatus.pending;
    if (retry == null) {
      _push(chat, message);
    } else {
      notifyListeners();
    }
    final targets = _beginDelivery(message);
    if (targets.isEmpty) return;
    final attempt = _pending[message.id];
    unawaited(
      Future.wait([
        for (final link in targets)
          radio.send(link, {
            't': 'msg',
            'id': message.id,
            'author': name,
            'text': text,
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
    _disposed = true;
    _resetMedia();
    _approval?.cancel();
    for (final t in _deadlines.values) {
      t.cancel();
    }
    if (active) {
      unawaited(radio.stop());
    }
    super.dispose();
  }
}
