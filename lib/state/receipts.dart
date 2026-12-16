part of 'app_state.dart';

extension ChatReceipts on AppState {
  List<String> _beginDelivery(ChatMessage m) {
    if (m.targets.isEmpty) m.targets.addAll(connected.values.map((p) => p.id));
    final remaining = m.targets.difference(m.confirmed);
    final links = [
      for (final pair in connected.entries)
        if (remaining.contains(pair.value.id)) pair.key,
    ];
    if (links.isEmpty || links.length != remaining.length) {
      m.status = MessageStatus.failed;
      _save();
      _refresh();
      return [];
    }
    _pending[m.id] = links.toSet();
    return links;
  }

  void _sent(ChatMessage m) {
    // A fast acknowledgement may arrive before the platform write completes.
    if (_disposed || !_pending.containsKey(m.id)) return;
    m.status = MessageStatus.sent;
    _deadlines[m.id] = Timer(
      const Duration(seconds: 45),
      () => _failDelivery(m),
    );
    _save();
    _refresh();
  }

  Iterable<String> _relayTargets(Conversation chat, String source) =>
      host && chat.isGroup
      ? [
          for (final e in connected.entries)
            if (e.key != source) e.value.id,
        ]
      : const [];

  void _ackIncoming(String link, Conversation chat, ChatMessage m) {
    _write(link, {'t': 'ack', 'id': m.id});
    if ((host && chat.isGroup) || m.seenHere) _report(chat, m);
  }

  // Called after layout only for incoming bubbles in the active viewport.
  void markRead(Conversation chat, ChatMessage m) {
    if (_disposed ||
        chat.demo ||
        m.isMine ||
        m.seenHere ||
        !_conversations.contains(chat) ||
        !chat.messages.contains(m)) {
      return;
    }
    m.seenHere = true;
    m.reportDue = true;
    if (chat.unread > 0) chat.unread--;
    _report(chat, m);
    _save();
    _refresh();
  }

  void _syncReadReceipts(String link) {
    final chat = current;
    if (chat == null) return;
    for (final m in chat.messages) {
      if (!m.isMine && m.sourceId == connected[link]?.id && m.reportDue) {
        _report(chat, m);
      }
    }
  }

  void _report(Conversation chat, ChatMessage m) {
    if (chat != current || !active || m.sourceId == null) return;
    final dest = connected.entries
        .where((e) => e.value.id == m.sourceId)
        .firstOrNull
        ?.key;
    if (dest == null) return;
    if (host && chat.isGroup) {
      // Host counts itself plus the other guests present at relay time.
      if (!m.confirmed.containsAll(m.targets)) return;
      final everyoneRead = m.seenHere && m.readers.containsAll(m.targets);
      _write(dest, {
        't': everyoneRead ? 'allRead' : 'allDelivered',
        'id': m.id,
      });
    } else if (m.seenHere) {
      _write(dest, {'t': 'read', 'id': m.id});
    }
  }

  bool _handleReceipt(
    String link,
    Peer sender,
    Conversation chat,
    Object? kind,
    String id,
  ) {
    if (!const {
      'ack',
      'read',
      'readOk',
      'allDelivered',
      'allRead',
    }.contains(kind)) {
      return false;
    }
    final m = chat.messages.where((item) => item.id == id).firstOrNull;
    if (m == null) return true;
    if (kind == 'readOk') {
      if (!m.isMine && m.sourceId == sender.id && m.reportDue) {
        m.reportDue = false;
        _save();
      }
      return true;
    }
    if (!m.targets.contains(sender.id)) return true;
    final aggregate = kind == 'allDelivered' || kind == 'allRead';
    final guestMessage = chat.isGroup && !host && m.isMine;
    if (aggregate && !guestMessage) return true;
    if (kind == 'read' && guestMessage) return true;
    final read = kind == 'read' || kind == 'allRead';
    if (read) _write(link, {'t': 'readOk', 'id': id});
    if (m.isMine && m.status == MessageStatus.read) return true;

    final firstDelivery = m.confirmed.add(sender.id);
    final firstRead = read && m.readers.add(sender.id);
    if (!m.isMine) {
      if (host && chat.isGroup && (firstDelivery || firstRead)) {
        _report(chat, m);
        _save();
      }
      return true;
    }
    _pending[id]?.remove(link);
    if (m.confirmed.containsAll(m.targets)) {
      _pending.remove(id);
      _deadlines.remove(id)?.cancel();
      if (m.readers.containsAll(m.targets)) {
        m.status = MessageStatus.read;
      } else if (guestMessage && !aggregate) {
        if (m.status != MessageStatus.delivered) {
          m.status = MessageStatus.receivedByHost;
        }
      } else {
        m.status = MessageStatus.delivered;
      }
    }
    _save();
    _refresh();
    return true;
  }
}
