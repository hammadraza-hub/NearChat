import 'dart:math';
import 'media.dart';

String freshId() {
  final random = Random.secure();
  return List.generate(
    16,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

enum MessageStatus {
  localPreview,
  queued,
  pending,
  sent,
  delivered,
  read,
  receivedByHost,
  failed,
}

class Peer {
  const Peer(this.id, this.name);
  final String id;
  final String name;
  Map<String, String> toJson() => {'id': id, 'name': name};
  factory Peer.from(Map data) => Peer(data['id'], data['name']);
}

class ChatMessage {
  ChatMessage({
    required this.id,
    required this.text,
    required this.sentAt,
    required this.isMine,
    this.author = '',
    this.attachment,
    this.sourceId,
    Iterable<String> targets = const [],
    this.seenHere = false,
    this.reportDue = false,
    this.allowDirectDelivery = false,
    this.status = MessageStatus.localPreview,
  }) : targets = targets.toSet();
  // Stable phone IDs survive a reconnect, unlike Bluetooth link handles.
  final String? sourceId;
  final Set<String> targets;
  final confirmed = <String>{};
  final readers = <String>{};
  bool seenHere, reportDue;
  // A queued encrypted message must never fall back to a legacy plaintext link.
  bool allowDirectDelivery;
  final Attachment? attachment;
  double progress = 0;
  final String id, text, author;
  final DateTime sentAt;
  final bool isMine;
  MessageStatus status;
  Map<String, dynamic> toJson() => {
    'id': id,
    'text': text,
    'mine': isMine,
    'author': author,
    'time': sentAt.millisecondsSinceEpoch,
    'state': status.name,
    if (sourceId != null) 'source': sourceId,
    if (targets.isNotEmpty) 'targets': targets.toList(),
    if (confirmed.isNotEmpty) 'confirmed': confirmed.toList(),
    if (readers.isNotEmpty) 'readers': readers.toList(),
    if (!isMine) 'seenHere': seenHere,
    if (reportDue) 'reportDue': true,
    if (allowDirectDelivery) 'allowDirectDelivery': true,
    if (attachment != null) 'attachment': attachment!.toJson(),
  };
  factory ChatMessage.from(Map m) =>
      ChatMessage(
          id: m['id'],
          text: m['text'],
          sourceId: m['source'],
          targets: (m['targets'] as List?)?.cast<String>() ?? const [],
          seenHere: m['seenHere'] ?? false,
          reportDue: m['reportDue'] ?? false,
          allowDirectDelivery: m['allowDirectDelivery'] == true,
          attachment: m['attachment'] == null
              ? null
              : Attachment.from(m['attachment']),
          isMine: m['mine'],
          author: m['author'],
          sentAt: DateTime.fromMillisecondsSinceEpoch(m['time']),
          status:
              m['state'] == 'pending' ||
                  m['state'] == 'sent' ||
                  m['state'] == 'receivedByHost'
              ? MessageStatus.failed
              : MessageStatus.values.byName(m['state']),
        )
        ..confirmed.addAll(
          (m['confirmed'] as List?)?.cast<String>() ?? const [],
        )
        ..readers.addAll((m['readers'] as List?)?.cast<String>() ?? const []);
}

class Conversation {
  Conversation({
    required this.id,
    required this.title,
    required this.members,
    this.isGroup = false,
    this.demo = false,
    this.mesh = false,
    this.lastSeen,
  });
  final String id;
  String title;
  final List<Peer> members;
  final bool isGroup, demo, mesh;
  DateTime? lastSeen;
  int unread = 0;
  final List<ChatMessage> messages = [];
  Map<String, dynamic> toJson() => {
    'id': id,
    'name': title,
    'members': members,
    'group': isGroup,
    'demo': demo,
    if (mesh) 'mesh': true,
    if (lastSeen != null) 'lastSeen': lastSeen!.millisecondsSinceEpoch,
    'unread': unread,
    'messages': messages,
  };
  factory Conversation.from(Map m) =>
      Conversation(
          id: m['id'],
          title: m['name'],
          members: [for (final p in m['members']) Peer.from(p)],
          isGroup: m['group'],
          demo: m['demo'],
          mesh: m['mesh'] == true,
          lastSeen: m['lastSeen'] is int
              ? DateTime.fromMillisecondsSinceEpoch(m['lastSeen'])
              : null,
        )
        ..unread = m['unread']
        ..messages.addAll([
          for (final item in m['messages']) ChatMessage.from(item),
        ]);
}
