part of 'app_state.dart';

extension ChatMedia on AppState {
  double? get receiving =>
      _incoming.isEmpty ? null : _incoming.values.first.progress;

  void _resetLink(String link) {
    _links[link] = (_links[link] ?? 0) + 1;
    _timeouts.remove(link)?.cancel();
    _incoming.remove(link);
    _queues.remove(link);
    _binaryMedia.remove(link);
    final chat = current;
    if (chat == null) return;
    for (final message in chat.messages) {
      if (_pending[message.id]?.contains(link) ?? false) {
        _interruptDelivery(chat, message);
        _save();
      }
    }
  }

  void _resetMedia() {
    _generation++;
    for (final t in _timeouts.values) {
      t.cancel();
    }
    _timeouts.clear();
    _links.clear();
    _binaryMedia.clear();
    _incoming.clear();
    _queues.clear();
  }

  void _prune(List<Conversation> removed) async {
    final files = <String, Attachment>{
      for (final c in removed)
        for (final m in c.messages)
          if (m.attachment != null) m.attachment!.digest: m.attachment!,
    };
    try {
      await _save();
      for (final entry in files.entries) {
        if (!_conversations.any(
          (c) => c.messages.any((m) => m.attachment?.digest == entry.key),
        )) {
          await vault.remove(entry.value);
        }
      }
    } catch (_) {
      if (!_disposed) _issue('Could not clear all local files.');
    }
  }

  Future<void> sendMedia(
    Conversation chat,
    Attachment asset,
    Uint8List bytes,
  ) async {
    if (usesRelay(chat)) {
      await _sendMeshMedia(chat, asset, bytes);
      return;
    }
    if (chat.members.any((peer) => isBlocked(peer.id))) {
      throw StateError('Unblock this user before sending media.');
    }
    if (!_conversations.contains(chat) ||
        (!chat.demo && (chat != current || connected.isEmpty))) {
      throw StateError('Reconnect to send.');
    }
    final generation = _generation;
    await vault.put(asset, bytes);
    if (_disposed ||
        generation != _generation ||
        !_conversations.contains(chat) ||
        (!chat.demo && (chat != current || connected.isEmpty))) {
      throw StateError('Disconnected before sending.');
    }
    final msg = ChatMessage(
      id: freshId(),
      text: asset.label,
      isMine: true,
      targets: chat.demo ? const [] : connected.values.map((p) => p.id),
      sentAt: DateTime.now(),
      attachment: asset,
      status: chat.demo ? MessageStatus.localPreview : MessageStatus.pending,
    );
    _push(chat, msg);
    if (!chat.demo) _dispatch(chat, msg, bytes);
  }

  Future<void> _retryMedia(Conversation chat, ChatMessage msg) async {
    msg.status = MessageStatus.pending;
    msg.progress = 0;
    _refresh();
    try {
      final bytes = await vault.read(msg.attachment!);
      if (_disposed || chat != current || connected.isEmpty) {
        msg.status = MessageStatus.failed;
        return;
      }
      _dispatch(chat, msg, bytes);
    } catch (_) {
      msg.status = MessageStatus.failed;
      if (!_disposed) _issue('This file is no longer on your phone.');
    }
  }

  void _failDelivery(ChatMessage msg) {
    if (_disposed || _pending.remove(msg.id) == null) return;
    _deadlines.remove(msg.id)?.cancel();
    msg.status = MessageStatus.failed;
    _save();
    _refresh();
  }

  void _dispatch(Conversation chat, ChatMessage msg, Uint8List bytes) {
    final targets = _beginDelivery(
      msg,
      includeConfirmed: chat.isGroup && !host,
    );
    if (targets.isEmpty) return;
    final attempt = _pending[msg.id];
    final sent = <String, int>{};
    var finished = 0;
    for (final target in targets) {
      _sendFile(target, chat, msg, bytes, name, (count) {
        if (!identical(attempt, _pending[msg.id])) return;
        sent[target] = count;
        msg.progress =
            sent.values.reduce((a, b) => a + b) /
            (targets.length * bytes.length);
        _refresh();
      }).then(
        (_) {
          if (++finished == targets.length &&
              identical(attempt, _pending[msg.id])) {
            _sent(msg);
          }
        },
        onError: (Object _) {
          if (identical(attempt, _pending[msg.id])) _failDelivery(msg);
        },
      );
    }
  }

  Future<void> _sendFile(
    String link,
    Conversation chat,
    ChatMessage msg,
    Uint8List bytes,
    String author,
    void Function(int)? progress,
  ) {
    final epoch = _generation, version = _links[link] ?? 0;
    final job = (_queues[link] ?? Future<void>.value()).then((_) async {
      Future<void> part(Packet packet) async {
        if (epoch != _generation ||
            version != (_links[link] ?? 0) ||
            chat != current ||
            !connected.containsKey(link) ||
            _disposed) {
          throw StateError('Disconnected');
        }
        await radio.send(link, packet);
      }

      await part({
        't': 'file',
        'id': msg.id,
        'author': author,
        'file': msg.attachment!.toJson(),
      });
      for (int start = 0; start < bytes.length; start += chunkSize) {
        final end = (start + chunkSize).clamp(0, bytes.length);
        final partBytes = Uint8List.sublistView(bytes, start, end);
        await part({
          't': 'chunk',
          'id': msg.id,
          'offset': start,
          'data': _binaryMedia.contains(link)
              ? partBytes
              : base64Encode(partBytes),
        });
        if (epoch == _generation) progress?.call(end);
      }
    });
    _queues[link] = job.catchError((Object _) {});
    return job;
  }

  void _receivePart(
    String link,
    Conversation chat,
    Peer sender,
    String id,
    Packet data,
  ) {
    try {
      if (data['t'] == 'file') {
        final String author = host || !chat.isGroup
            ? sender.name
            : data['author'];
        final asset = Attachment.from(data['file']);
        if (author.characters.length > 40 || asset.mime == webVoiceMime) return;
        _incoming[link] = IncomingMedia(id, asset, author);
      } else {
        final transfer = _incoming[link];
        if (transfer == null || transfer.id != id) return;
        if (transfer.append(data['offset'], data['data'])) {
          _timeouts.remove(link)?.cancel();
          _incoming.remove(link);
          _refresh();
          unawaited(_acceptFile(link, chat, transfer));
          return;
        }
      }
      _timeouts.remove(link)?.cancel();
      _timeouts[link] = Timer(const Duration(minutes: 2), () {
        _incoming.remove(link);
        _timeouts.remove(link);
        _refresh();
      });
      _refresh();
    } catch (_) {
      _incoming.remove(link);
      _timeouts.remove(link)?.cancel();
      _issue('Incomplete attachment. Ask the sender to retry.');
    }
  }

  Future<void> _acceptFile(
    String link,
    Conversation chat,
    IncomingMedia file,
  ) async {
    final generation = _generation, version = _links[link] ?? 0;
    final recipients = {
      for (final e in connected.entries)
        if (e.key != link) e.key: e.value.id,
    };
    final senderId = connected[link]!.id;
    try {
      final existing = chat.messages.where((m) => m.id == file.id).firstOrNull;
      if (existing != null &&
          (existing.isMine ||
              existing.sourceId != senderId ||
              existing.attachment?.digest != file.asset.digest)) {
        return;
      }
      await vault.put(file.asset, file.bytes);
      if (_disposed ||
          generation != _generation ||
          chat != current ||
          version != (_links[link] ?? 0) ||
          !connected.containsKey(link)) {
        return;
      }
      final message =
          existing ??
          ChatMessage(
            id: file.id,
            text: file.asset.label,
            sentAt: DateTime.now(),
            isMine: false,
            author: file.author,
            sourceId: senderId,
            targets: host && chat.isGroup ? recipients.values : const [],
            attachment: file.asset,
            status: MessageStatus.delivered,
          );
      if (existing == null) _push(chat, message);
      _ackIncoming(link, chat, message);
      if (host && chat.isGroup) {
        for (final other in recipients.keys) {
          if (connected[other]?.id != recipients[other]) continue;
          if (!message.targets.contains(recipients[other]) ||
              message.confirmed.contains(recipients[other])) {
            continue;
          }
          _sendFile(
            other,
            chat,
            message,
            file.bytes,
            file.author,
            null,
          ).catchError((Object _) {
            if (!_disposed && chat == current) {
              _issue('A group member missed an attachment.');
            }
          });
        }
      }
    } catch (_) {
      if (!_disposed) _issue('Could not store the received attachment.');
    }
  }
}
