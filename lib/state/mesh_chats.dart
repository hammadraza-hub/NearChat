part of 'app_state.dart';

extension MeshChats on AppState {
  bool get relayAllowed =>
      preferences.getBool('bluetooth.relayAllowed') == true;

  Future<void> allowRelay() async {
    if (radio case final BluetoothRadio transport when !demo) {
      await transport.requestRelayAccess();
    }
    if (!await preferences.setBool('bluetooth.relayAllowed', true)) {
      throw StateError('Could not save relay permission. Try again.');
    }
    _refresh();
  }

  Future<void> revokeRelay() async {
    if (!await preferences.setBool('bluetooth.relayAllowed', false)) {
      _issue('Could not save relay permission. Try again.');
      return;
    }
    await stop();
    _refresh();
  }

  Conversation? privateChatFor(String peer) =>
      _conversations
          .where((c) => c.id == 'dm-$peer' && !c.demo && !c.isGroup)
          .firstOrNull ??
      _conversations
          .where((c) => c.id == 'mesh-dm-$peer' && c.mesh)
          .firstOrNull;

  bool usesRelay(Conversation c) {
    if (c.isGroup || c.demo || c.members.length != 1 || _mesh == null) {
      return c.mesh;
    }
    return privateChatFor(c.members.single.id) == c;
  }

  bool canQueueText(Conversation c) =>
      relayAllowed &&
      _mesh != null &&
      !c.isGroup &&
      !c.demo &&
      c.members.length == 1 &&
      usesRelay(c) &&
      _conversations.contains(c) &&
      !isBlocked(c.members.single.id);

  bool online(Conversation chat) {
    if (!usesRelay(chat)) return chat.demo || current == chat;
    final session = _mesh;
    return active &&
        session != null &&
        _conversations.contains(chat) &&
        chat.members.isNotEmpty &&
        chat.members.every(
          (p) =>
              session.verified(p.id) &&
              (!chat.isGroup || (_joined[chat.id]?.contains(p.id) ?? false)),
        );
  }

  Iterable<Conversation> get meshInvites => _invites.values;
  bool get meshAttention =>
      _mesh != null &&
      (_mesh!.requests.isNotEmpty ||
          _mesh!.codes.isNotEmpty ||
          _invites.isNotEmpty);

  double? receivingFor(Conversation c) => usesRelay(c)
      ? (_mesh == null ? null : _meshMedia.progressFor(c))
      : receiving;

  void _retryRelayLater() {
    _relayRetry?.cancel();
    if (_disposed || !relayAllowed || active || busy) return;
    _relayRetry = Timer(const Duration(seconds: 15), startMesh);
  }

  Future<void> startMesh() async {
    if (!relayAllowed || _disposed || active || busy || demo) return;
    _relayRetry?.cancel();
    _reconnectTimer?.cancel();
    _reconnectEpoch++;
    _autoAttempt = host = paired = false;
    groupId = groupName = error = null;
    busy = true;
    late final LiveMesh session;
    bool live() => !_disposed && _mesh == session;
    void problem(String message) {
      if (live()) _issue(message);
    }

    Future<void> radioStopped(String message) async {
      if (!live()) return;
      await stop(message);
      _retryRelayLater();
    }

    session = LiveMesh(
      radio: radio,
      me: Peer(identity, name),
      blocked: isBlocked,
      changed: () {
        if (live()) _refresh();
      },
      problem: problem,
      found: (p) {
        if (!live()) return;
        nearby[p.id] = p;
        _refresh();
      },
      onRadioOff: () {
        unawaited(radioStopped('Bluetooth turned off.'));
      },
      onOffline: (id) {
        if (live()) _peerGone(id);
      },
      onVerified: (p) {
        if (live()) _verifiedPeer(p);
      },
      deliver: (peer, packet) {
        if (live()) _meshReceive(peer, packet);
      },
    );
    if (radio case final BluetoothRadio transport) {
      transport.paired = transport.backgroundScan = false;
      transport.automatic = true;
      transport.onScanFinished = null;
      transport.onFailure = (message) {
        unawaited(radioStopped(message));
      };
    }
    _mesh = session;
    _meshText = MeshChatMessages(
      localId: identity,
      sendEncrypted: session.send,
      lookup: _lookupMesh,
      isBlocked: isBlocked,
      onMessage: (chat, peer, id, text) {
        if (!live()) return;
        final message = ChatMessage(
          id: id,
          text: text,
          sourceId: peer.id,
          author: peer.name,
          sentAt: DateTime.now(),
          isMine: false,
          status: MessageStatus.delivered,
        );
        _push(chat, message);
        _meshReceipt(chat, message, 'ack');
      },
    );
    _meshMedia = MeshMediaTransfers(
      localId: identity,
      sendEncrypted: (peer, packet) async {
        if (_pending[packet['id']]?.contains(peer) != true) {
          throw StateError('Transfer ended');
        }
        await session.send(peer, packet);
      },
      sendWindow: _meshPart,
      onDiscard: _refresh,
      lookup: _lookupMesh,
      isBlocked: isBlocked,
      isActive: live,
      onComplete: (chat, peer, id, asset, bytes) {
        if (live()) {
          unawaited(_storeMeshFile(session, chat, peer, id, asset, bytes));
        }
      },
      onProgress: (chat, peer, id, offset) {
        if (!live()) return;
        if (offset % (chunkSize * 4) == 0) {
          _control(peer, {'t': 'progress', 'id': id, 'offset': offset});
        }
        _refresh();
      },
    );
    _refresh();
    var retry = false;
    try {
      await session.start();
      if (live()) active = true;
    } catch (e) {
      if (live()) {
        _detachMesh();
        nearby.clear();
        if (e is PlatformException && e.code == 'permission' ||
            e is StateError && e.message.startsWith('Allow Bluetooth')) {
          await preferences.setBool('bluetooth.relayAllowed', false);
        } else {
          retry = true;
        }
        error = switch (e) {
          StateError() => e.message,
          PlatformException() =>
            e.message ?? 'Check Nearby devices permissions.',
          _ => 'Could not start nearby chat. Check Bluetooth and try again.',
        };
      }
    } finally {
      if (_mesh == session || _mesh == null && !active) busy = false;
      if (retry) _retryRelayLater();
      _refresh();
    }
  }

  LiveMesh? _detachMesh() {
    final session = _mesh;
    if (session == null) return null;
    final routed = _conversations.where(usesRelay).toList();
    _mesh = null;
    _meshMedia.clear();
    _meshText.clear();
    _invites.clear();
    _joined.clear();
    _savingMedia.clear();
    for (final gate in _windows.values) {
      if (!gate.isCompleted) gate.complete(false);
    }
    _windows.clear();
    for (final c in routed) {
      for (final m in c.messages.where(
        (m) => m.isMine && _pending.containsKey(m.id),
      )) {
        m.status = MessageStatus.failed;
      }
    }
    if (!_disposed) _save();
    return session;
  }

  void _peerGone(String id) {
    _meshMedia.disconnect(id);
    for (final group in _joined.values) {
      group.remove(id);
    }
    for (final e in _windows.entries.toList()) {
      if (e.key.$1 == id && !e.value.isCompleted) e.value.complete(false);
    }
    for (final chat in _conversations.where(usesRelay)) {
      for (final m in chat.messages.where(
        (m) => m.isMine && (_pending[m.id]?.contains(id) ?? false),
      )) {
        if (m.attachment == null && canQueueText(chat)) {
          _pending.remove(m.id);
          _deadlines.remove(m.id)?.cancel();
          m.status = MessageStatus.queued;
          _save();
        } else {
          _failDelivery(m);
        }
      }
    }
  }

  void _verifiedPeer(Peer p) {
    privateChatFor(p.id) ?? _chat('mesh-dm-${p.id}', p.name, [p], mesh: true);
    for (final c in _conversations.where(
      (c) => usesRelay(c) && c.members.any((m) => m.id == p.id),
    )) {
      if (c.isGroup) _announce(c, p.id);
      _syncMeshReads(c, p.id);
      if (canQueueText(c)) {
        for (final m
            in c.messages
                .where((m) => m.isMine && m.status == MessageStatus.queued)
                .toList()) {
          _dispatchMesh(c, m, null);
        }
      }
    }
  }

  void _syncMeshReads(Conversation c, String id) {
    for (final m in c.messages.where(
      (m) => !m.isMine && m.sourceId == id && m.reportDue,
    )) {
      _meshReceipt(c, m, 'read');
    }
  }

  Conversation? _lookupMesh(String? group, String origin) {
    final id = group ?? 'mesh-dm-$origin';
    final chat = group == null
        ? privateChatFor(origin)
        : _conversations.where((c) => c.mesh && c.id == id).firstOrNull;
    if (chat == null ||
        _mesh?.verified(origin) != true ||
        !chat.members.any((p) => p.id == origin) ||
        (chat.isGroup && !(_joined[id]?.contains(origin) ?? false))) {
      return null;
    }
    return chat;
  }

  void _control(String peer, Packet packet) {
    final session = _mesh;
    if (session == null || !session.verified(peer)) return;
    unawaited(
      session.send(peer, packet).catchError((Object _) {
        if (session == _mesh && session.verified(peer)) {
          _issue('Could not update mesh status. Check your connection.');
        }
      }),
    );
  }

  // Members announce their own acceptance to each other over verified
  // channels. Nobody can acknowledge a group or message for someone else.
  List<String> _rosterIds(Conversation c) =>
      [identity, ...c.members.map((p) => p.id)]..sort();
  void _announce(Conversation c, String peer, {bool invite = false}) {
    _control(peer, {
      't': invite ? 'invite' : 'joined',
      'group': c.id,
      'title': c.title,
      'members': _rosterIds(c),
    });
  }

  Conversation createMeshGroup(String title, Set<String> ids) {
    final session = _mesh;
    if (session == null ||
        ids.length < 2 ||
        ids.length > 6 ||
        !ids.every(session.verified) ||
        title.trim().isEmpty ||
        title.trim().characters.length > 40 ||
        title.trim().length > 100) {
      throw StateError('Enter a group name and select 2 to 6 verified people.');
    }
    final c = _chat(
      freshId(),
      title.trim(),
      [for (final id in ids) session.paths[id]!.peer],
      group: true,
      mesh: true,
    );
    inviteMissing(c);
    return c;
  }

  void inviteMissing(Conversation c) {
    if (!c.mesh || !c.isGroup || !_conversations.contains(c)) return;
    for (final peer in c.members) {
      if (!(_joined[c.id]?.contains(peer.id) ?? false)) {
        _announce(c, peer.id, invite: true);
      }
    }
  }

  void _membership(String origin, Packet packet) {
    final id = packet['group'],
        title = packet['title'],
        ids = packet['members'];
    if (id is! String ||
        !RegExp(r'^[0-9a-f]{32}$').hasMatch(id) ||
        title is! String ||
        title.trim().isEmpty ||
        title.length > 100 ||
        title.characters.length > 40 ||
        ids is! List ||
        ids.length < 3 ||
        ids.length > 7 ||
        ids.toSet().length != ids.length ||
        !ids.contains(identity) ||
        !ids.contains(origin) ||
        ids.any(
          (v) =>
              v is! String ||
              isBlocked(v) ||
              (v != identity && !_mesh!.paths.containsKey(v)),
        )) {
      return;
    }
    final others = ids.cast<String>().where((id) => id != identity);
    final existing = _conversations.where((c) => c.id == id).firstOrNull;
    final candidate = existing ?? _invites[id];
    if (candidate == null) {
      if (packet['t'] != 'invite' || _invites.length >= 12) return;
      _invites[id] = Conversation(
        id: id,
        title: title,
        isGroup: true,
        mesh: true,
        members: [
          _mesh!.paths[origin]!.peer,
          for (final p in others.where((p) => p != origin))
            _mesh!.paths[p]!.peer,
        ],
      );
      _refresh();
      return;
    }
    if (!candidate.mesh ||
        !candidate.isGroup ||
        candidate.title != title ||
        !_sameIds(_rosterIds(candidate), ids)) {
      return;
    }
    if (existing == null) return;
    final first = _joined.putIfAbsent(id, () => {}).add(origin);
    if (first || packet['t'] == 'invite') _announce(existing, origin);
    if (first) _syncMeshReads(existing, origin);
    _refresh();
  }

  bool _sameIds(List<String> expected, List<dynamic> ids) =>
      expected.length == ids.length && expected.every(ids.contains);

  void answerInvite(Conversation c, bool accept) {
    if (_invites[c.id] != c) return;
    if (accept) {
      final session = _mesh;
      if (session == null || !c.members.every((p) => session.verified(p.id))) {
        _issue('Verify each group member before joining.');
        return;
      }
      final chat = _chat(
        c.id,
        c.title,
        [for (final p in c.members) session.paths[p.id]!.peer],
        group: true,
        mesh: true,
      );
      for (final p in chat.members) {
        _announce(chat, p.id);
      }
    } else {
      _control(c.members.first.id, {'t': 'decline', 'group': c.id});
    }
    _invites.remove(c.id);
    _refresh();
  }

  void _meshReceive(String origin, Packet packet) {
    final kind = packet['t'];
    if (kind == 'invite' || kind == 'joined') {
      _membership(origin, packet);
      return;
    }
    final group = packet['group'];
    if (group != null && group is! String) return;
    if (kind == 'decline') {
      final c = _conversations
          .where((c) => c.mesh && c.isGroup && c.id == group)
          .firstOrNull;
      if (c != null && c.members.any((p) => p.id == origin)) {
        _issue(
          '${_mesh!.paths[origin]!.peer.name} declined the invitation to ${c.title}.',
        );
      }
      return;
    }
    final id = packet['id'];
    if (id is! String || !RegExp(r'^[0-9a-f]{32}$').hasMatch(id)) return;
    if (kind == 'progress') {
      final offset = packet['offset'];
      if (offset is! int) return;
      final gate = _windows[(origin, id, offset)];
      if (gate != null && !gate.isCompleted) gate.complete(true);
      return;
    }
    if (kind == 'meshChunk') {
      _meshMedia.receive(origin, packet);
      return;
    }
    final c = _lookupMesh(group as String?, origin);
    if (c == null || c.members.any((p) => isBlocked(p.id))) return;
    final m = c.messages.where((item) => item.id == id).firstOrNull;
    if (kind == 'chatText' || kind == 'meshFile') {
      if (m != null) {
        final file = packet['file'];
        if (!m.isMine &&
            m.sourceId == origin &&
            (kind == 'chatText' &&
                    m.attachment == null &&
                    m.text == packet['text'] ||
                kind == 'meshFile' &&
                    m.attachment != null &&
                    file is Map &&
                    file['digest'] == m.attachment!.digest)) {
          _meshReceipt(c, m, m.seenHere ? 'read' : 'ack');
        }
        return;
      }
      if (kind == 'chatText') {
        _meshText.receive(origin, packet);
      } else {
        _meshMedia.receive(origin, packet);
      }
      return;
    }
    if (m == null) return;
    if (kind == 'readOk' && !m.isMine && m.sourceId == origin) {
      m.reportDue = false;
      _save();
      return;
    }
    if (!m.isMine ||
        !m.targets.contains(origin) ||
        (kind != 'ack' && kind != 'read')) {
      return;
    }
    if (kind == 'read') {
      m.readers.add(origin);
      _control(origin, {'t': 'readOk', 'id': id, if (c.isGroup) 'group': c.id});
    }
    m.confirmed.add(origin);
    _pending[id]?.remove(origin);
    // A retry may have found the complete file already present.
    for (final e in _windows.entries) {
      if (e.key.$1 == origin && e.key.$2 == id && !e.value.isCompleted) {
        e.value.complete(false);
      }
    }
    if (m.confirmed.containsAll(m.targets)) {
      _pending.remove(id);
      _deadlines.remove(id)?.cancel();
      m.status = m.readers.containsAll(m.targets)
          ? MessageStatus.read
          : MessageStatus.delivered;
      m.progress = 1;
    }
    _save();
    _refresh();
  }

  void _meshReceipt(Conversation c, ChatMessage m, String kind) {
    final origin = m.sourceId;
    if (origin == null ||
        _mesh == null ||
        _lookupMesh(c.isGroup ? c.id : null, origin) != c) {
      return;
    }
    _control(origin, {'t': kind, 'id': m.id, if (c.isGroup) 'group': c.id});
  }

  void _sendMesh(Conversation c, String body, ChatMessage? retry) {
    if (!online(c) && (!canQueueText(c) || retry?.attachment != null)) {
      throw StateError('Reconnect and verify everyone before sending.');
    }
    if (retry != null &&
        (!c.messages.contains(retry) ||
            !retry.isMine ||
            retry.status != MessageStatus.failed)) {
      return;
    }
    if (retry?.attachment != null) {
      unawaited(_retryMeshFile(c, retry!));
      return;
    }
    final text = retry?.text ?? body.trim();
    if (text.isEmpty) return;
    if (text.characters.length > 1000) {
      throw ArgumentError('Maximum 1000 characters.');
    }
    final m =
        retry ??
        ChatMessage(
          id: freshId(),
          text: text,
          sentAt: DateTime.now(),
          isMine: true,
          targets: c.members.map((p) => p.id),
        );
    if (!online(c)) {
      m.status = MessageStatus.queued;
      if (!c.messages.contains(m)) {
        _push(c, m);
      } else {
        _save();
        _refresh();
      }
      return;
    }
    _dispatchMesh(c, m, null);
  }

  Future<void> _retryMeshFile(Conversation c, ChatMessage m) async {
    final session = _mesh;
    m.status = MessageStatus.pending;
    _refresh();
    try {
      final bytes = await vault.read(m.attachment!);
      if (m.status != MessageStatus.pending) return;
      if (_mesh != session || !online(c)) throw StateError('Disconnected');
      _dispatchMesh(c, m, bytes);
    } catch (_) {
      m.status = MessageStatus.failed;
      if (!_disposed) _issue('File unavailable or connection lost.');
    }
  }

  Future<void> _sendMeshMedia(
    Conversation c,
    Attachment asset,
    Uint8List bytes,
  ) async {
    if (!online(c)) throw StateError('Reconnect and verify all members.');
    final session = _mesh;
    asset.check(bytes);
    await vault.put(asset, bytes);
    if (session != _mesh || !online(c)) {
      throw StateError('Disconnected before sending.');
    }
    final m = ChatMessage(
      id: freshId(),
      text: asset.label,
      sentAt: DateTime.now(),
      isMine: true,
      attachment: asset,
      targets: c.members.map((p) => p.id),
    );
    _dispatchMesh(c, m, bytes);
  }

  void _dispatchMesh(Conversation c, ChatMessage m, Uint8List? bytes) {
    final attempt = m.targets.difference(m.confirmed);
    if (attempt.isEmpty) return;
    _pending[m.id] = attempt;
    m.status = MessageStatus.pending;
    m.progress = 0;
    if (!c.messages.contains(m)) {
      _push(c, m);
    } else {
      _refresh();
    }
    final sent = <String, int>{};
    bool currentAttempt() => !_disposed && identical(attempt, _pending[m.id]);
    final task = bytes == null
        ? _meshText.sendText(
            c,
            messageId: m.id,
            text: m.text,
            skip: m.confirmed,
          )
        : _meshMedia.send(
            c,
            id: m.id,
            attachment: m.attachment!,
            bytes: bytes,
            skip: m.confirmed,
            onProgress: (recipient, count, total) {
              if (!currentAttempt()) return;
              sent[recipient] = count;
              m.progress =
                  m.targets.fold<int>(
                    0,
                    (sum, p) =>
                        sum +
                        (m.confirmed.contains(p) ? total : (sent[p] ?? 0)),
                  ) /
                  (total * m.targets.length);
              _refresh();
            },
          );
    unawaited(
      task.then<void>(
        (results) {
          if (!currentAttempt()) return;
          if (attempt.any((p) => results[p] != true)) {
            _failDelivery(m);
          } else {
            _sent(m);
          }
        },
        onError: (Object _) {
          if (currentAttempt()) _failDelivery(m);
        },
      ),
    );
  }

  // Pace the sender against the actual destination, including slow relays.
  Future<void> _meshPart(String peer, Packet packet, int offset) async {
    final id = packet['id'] as String;
    final attempt = _pending[id];
    final session = _mesh;
    if (session == null || attempt == null || !attempt.contains(peer)) {
      throw StateError('Interrupted');
    }
    final key = (peer, id, offset);
    final gate = _windows[key] = Completer<bool>();
    try {
      await session.send(peer, packet);
      if (!await gate.future.timeout(
        const Duration(seconds: 45),
        onTimeout: () => false,
      )) {
        throw StateError('Transfer stopped');
      }
    } finally {
      if (identical(_windows[key], gate)) _windows.remove(key);
    }
  }

  Future<void> _storeMeshFile(
    LiveMesh session,
    Conversation c,
    Peer sender,
    String id,
    Attachment asset,
    Uint8List bytes,
  ) async {
    final cipher = session.secure.exchange.sessionFor(sender.id);
    if (!_savingMedia.add(id)) return;
    final transfers = _meshMedia;
    try {
      await vault.put(asset, bytes);
      if (_disposed ||
          _mesh != session ||
          cipher == null ||
          !identical(cipher, session.secure.exchange.sessionFor(sender.id)) ||
          _lookupMesh(c.isGroup ? c.id : null, sender.id) != c ||
          c.messages.any((m) => m.id == id)) {
        return;
      }
      final m = ChatMessage(
        id: id,
        text: asset.label,
        sourceId: sender.id,
        author: sender.name,
        isMine: false,
        sentAt: DateTime.now(),
        attachment: asset,
        status: MessageStatus.delivered,
      );
      _push(c, m);
      _meshReceipt(c, m, 'ack');
    } catch (_) {
      if (!_disposed && session == _mesh) {
        _issue('Could not save the attachment.');
      }
    } finally {
      transfers.allowRetry(sender.id, id);
      if (_mesh == session) _savingMedia.remove(id);
    }
  }
}
