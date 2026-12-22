part of 'app_state.dart';

extension AutomaticReconnect on AppState {
  bool canReconnectChat(Conversation chat) {
    if (demo || !canQueueText(chat) || online(chat)) return false;
    final id = chat.members.single.id;
    return privateChatFor(id) == chat &&
        (pairings.saved(id) != null ||
            (!chat.mesh && reconnectTarget?.peer.id == id));
  }

  /// Start discovery from this conversation, without changing the user's
  /// auto-reconnect preference or substituting a different saved contact.
  Future<void> reconnectChat(Conversation chat) async {
    if (!canReconnectChat(chat) || busy) return;
    final id = chat.members.single.id;
    if (pairings.saved(id) != null) {
      if (!relayAllowed) {
        throw StateError('Allow Bluetooth relay to reconnect.');
      }
      if (active && _mesh == null) {
        throw StateError('End the current Bluetooth session first.');
      }
      if (_mesh == null) await startMesh();
      if (_disposed || !canReconnectChat(chat)) return;
      final session = _mesh;
      if (session == null || !active) {
        throw StateError(error ?? 'Turn on Bluetooth and try again.');
      }
      await session.retrySavedPeer(id, lastLink: _lastChatLinks[id]);
      return;
    }
    // Older direct/paired conversations have a single saved target.
    final target = reconnectTarget;
    if (target == null || target.peer.id != id) return;
    if (active) {
      if (_autoAttempt && current == null) {
        _tryAutoJoin();
        return;
      }
      throw StateError('End the current Bluetooth session first.');
    }
    _reconnectTimer?.cancel();
    _reconnectEpoch++;
    _recentReconnectLinks.clear();
    await _startSavedConnection(target);
    if (!_disposed && !active && !busy) {
      throw StateError(error ?? 'Turn on Bluetooth and try again.');
    }
  }

  bool get _shouldRetryReconnect {
    final target = reconnectTarget;
    return autoReconnectEnabled &&
        target != null &&
        !isBlocked(target.peer.id) &&
        groupId == null &&
        target.host == host &&
        target.paired == paired &&
        (current == null ||
            current!.members.any((peer) => peer.id == target.peer.id));
  }

  Future<void> _saveReconnect(ReconnectTarget target) async {
    if (!await preferences.setString(
      'bluetooth.reconnectTarget',
      target.encode(),
    )) {
      throw StateError('Could not save the paired phone.');
    }
    if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
        !(preferences.getBool('bluetooth.notificationAsked') ?? false)) {
      await preferences.setBool('bluetooth.notificationAsked', true);
      unawaited(ConnectionNotifications.prepare());
    }
  }

  void resumePreviousConnection() => _scheduleReconnect(immediate: true);

  void beginAutoReconnect() {
    if (_autoStarted) return;
    _autoStarted = true;
    _scheduleReconnect(immediate: true);
  }

  Future<void> setAutoReconnect(bool enabled) async {
    if (!await preferences.setBool('bluetooth.autoReconnect', enabled)) {
      throw StateError('Could not save auto-connect setting.');
    }
    _reconnectEpoch++;
    _reconnectTimer?.cancel();
    if (!enabled && _autoAttempt && current == null) await stop();
    if (enabled) _scheduleReconnect(immediate: true);
    _refresh();
  }

  void _scheduleReconnect({bool immediate = false}) {
    final target = reconnectTarget;
    if (_disposed ||
        !autoReconnectEnabled ||
        target == null ||
        isBlocked(target.peer.id) ||
        active ||
        busy) {
      return;
    }
    _reconnectTimer?.cancel();
    final epoch = _reconnectEpoch;
    final seconds = immediate ? 0 : (2 * (1 << _reconnectFailures.clamp(0, 4)));
    if (!immediate) _reconnectFailures++;
    _reconnectTimer = Timer(Duration(seconds: seconds), () async {
      if (_disposed ||
          epoch != _reconnectEpoch ||
          active ||
          busy ||
          !autoReconnectEnabled ||
          isBlocked(target.peer.id)) {
        return;
      }
      await _startSavedConnection(target);
    });
  }

  Future<void> _startSavedConnection(ReconnectTarget target) async {
    _autoAttempt = true;
    analytics.event(UsageEvent.reconnectAttempt);
    await start(hosting: target.host, usePaired: target.paired);
    if (!_disposed &&
        _autoAttempt &&
        active &&
        (!host || !autoReconnectEnabled) &&
        current == null) {
      _reconnectTimer = Timer(const Duration(seconds: 30), () {
        if (_autoAttempt && current == null && active && joining == null) {
          unawaited(stop('Waiting for the saved phone.', true));
        }
      });
    }
  }

  void _tryAutoJoin() {
    final target = reconnectTarget;
    if (!_autoAttempt ||
        _autoConnecting ||
        !active ||
        busy ||
        host ||
        target == null ||
        target.host ||
        joining != null ||
        nearby.isEmpty ||
        isBlocked(target.peer.id)) {
      return;
    }
    if (nearby.containsKey(target.link) &&
        (target.paired || !_recentReconnectLinks.contains(target.link))) {
      _connectCandidate(target.link);
    } else if (!target.paired && _candidateTimer == null) {
      // Collect service matches briefly so the first advertiser cannot starve
      // the real phone if the saved address changed.
      _candidateTimer = Timer(const Duration(seconds: 2), () {
        _candidateTimer = null;
        if (!_autoAttempt ||
            !active ||
            busy ||
            joining != null ||
            nearby.isEmpty ||
            isBlocked(target.peer.id)) {
          return;
        }
        final next =
            nearby.keys
                .where((id) => !_recentReconnectLinks.contains(id))
                .firstOrNull ??
            _recentReconnectLinks.firstWhere(nearby.containsKey);
        _connectCandidate(next);
      });
    }
  }

  void _connectCandidate(String link) {
    _candidateTimer?.cancel();
    _candidateTimer = null;
    _recentReconnectLinks.remove(link);
    _recentReconnectLinks.add(link);
    if (_recentReconnectLinks.length > 64) _recentReconnectLinks.removeAt(0);
    _autoConnecting = true;
    unawaited(join(link));
  }

  bool _handleReconnectPacket(String link, Packet packet) {
    final kind = packet['t'];
    if (kind == 'reconnect' && host) {
      final target = reconnectTarget;
      final nonce = packet['nonce'];
      if (target == null ||
          !target.host ||
          // A user can explicitly request one saved session with automatic
          // retries off. This attempt ends on success, stop or timeout.
          (!autoReconnectEnabled && !_autoAttempt) ||
          groupId != null ||
          full ||
          isBlocked(target.peer.id) ||
          nonce is! String ||
          !RegExp(r'^[0-9a-f]{32}$').hasMatch(nonce)) {
        _write(link, {'t': 'no'});
        return true;
      }
      if (packet['id'] != target.peer.id &&
          !matchesProof(
            reconnectProof(
              target.key,
              'lookup',
              identity,
              target.peer.id,
              nonce,
              '',
            ),
            packet['lookup'],
          )) {
        _write(link, {'t': 'no'});
        return true;
      }
      final challenge = freshId();
      _reconnectChallenges[link] = (nonce, challenge);
      _write(link, {'t': 'challenge', 'host': identity, 'nonce': challenge});
      return true;
    }
    if (kind == 'challenge' && !host && _autoAttempt && link == joining) {
      final target = reconnectTarget;
      final nonce = packet['nonce'];
      final clientNonce = _autoClientNonce;
      if (target == null ||
          target.host ||
          packet['host'] != target.peer.id ||
          nonce is! String ||
          !RegExp(r'^[0-9a-f]{32}$').hasMatch(nonce) ||
          clientNonce == null ||
          isBlocked(target.peer.id)) {
        unawaited(stop('Could not verify the saved phone.', true));
        return true;
      }
      _autoHostNonce = nonce;
      _write(link, {
        't': 'reconnectProof',
        'proof': reconnectProof(
          target.key,
          'client',
          target.peer.id,
          identity,
          clientNonce,
          nonce,
        ),
      });
      return true;
    }
    if (kind == 'reconnectProof' && host) {
      final target = reconnectTarget;
      final challenge = _reconnectChallenges.remove(link);
      if (target == null ||
          !target.host ||
          challenge == null ||
          full ||
          groupId != null ||
          isBlocked(target.peer.id)) {
        _write(link, {'t': 'no'});
        return true;
      }
      final (clientNonce, hostNonce) = challenge;
      final expected = reconnectProof(
        target.key,
        'client',
        identity,
        target.peer.id,
        clientNonce,
        hostNonce,
      );
      if (!matchesProof(expected, packet['proof'])) {
        _write(link, {'t': 'no'});
        return true;
      }
      _reconnectProofs[link] = reconnectProof(
        target.key,
        'host',
        identity,
        target.peer.id,
        clientNonce,
        hostNonce,
      );
      connected[link] = target.peer;
      current = _chat('dm-${target.peer.id}', target.peer.name, [target.peer]);
      _negotiateMedia(link, {'binaryMedia': 1});
      _roster();
      _syncReadReceipts(link);
      _onReconnected(target.peer);
      _refresh();
      return true;
    }
    return false;
  }

  bool _verifyReconnectHost(Peer owner, Packet packet) {
    final target = reconnectTarget;
    final clientNonce = _autoClientNonce, hostNonce = _autoHostNonce;
    if (target == null ||
        owner.id != target.peer.id ||
        target.host ||
        clientNonce == null ||
        hostNonce == null ||
        isBlocked(owner.id) ||
        packet['room'] != null) {
      return false;
    }
    final expected = reconnectProof(
      target.key,
      'host',
      owner.id,
      identity,
      clientNonce,
      hostNonce,
    );
    return matchesProof(expected, packet['reconnectProof']);
  }

  void _onReconnected(Peer peer) {
    analytics.event(UsageEvent.reconnectConnected);
    _recentReconnectLinks.clear();
    final target = reconnectTarget;
    final link = joining;
    if (!host && target != null && link != null && target.link != link) {
      unawaited(
        _saveReconnect(
          ReconnectTarget(
            peer: peer,
            key: target.key,
            host: false,
            paired: paired,
            link: link,
          ),
        ).catchError((Object _) {}),
      );
    }
    _reconnectTimer?.cancel();
    _reconnectFailures = 0;
    _autoAttempt = false;
    _autoConnecting = false;
    connectionNotice = '${peer.name} connected automatically.';
    unawaited(ConnectionNotifications.show(peer.name));
    _refresh();
  }
}
