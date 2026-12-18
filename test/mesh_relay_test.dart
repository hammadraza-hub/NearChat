import 'package:flutter_test/flutter_test.dart';
import 'package:nearchat/services/mesh_relay.dart';

void main() {
  Map<String, dynamic> packet({int hops = 2}) => {
    't': 'mesh',
    'id': '0123456789abcdef0123456789abcdef',
    'from': 'a',
    'to': 'c',
    'hops': hops,
    'payload': {'t': 'msg', 'text': 'Hello'},
  };

  test('forwards over connected approved links and delivers once', () {
    final b = MeshRelay('b'), c = MeshRelay('c');
    final relay = b.receive(
      fromLink: 'a',
      approvedLinks: {'a', 'c'},
      packet: packet(),
    );
    expect(relay.links, {'c'});
    expect(relay.forward!['hops'], 1);
    expect(relay.delivery, isNull);
    final arrived = c.receive(
      fromLink: 'b',
      approvedLinks: {'b'},
      packet: relay.forward!,
    );
    expect(arrived.delivery!['payload'], {'t': 'msg', 'text': 'Hello'});
    expect(arrived.links, isEmpty);
    expect(
      b
          .receive(fromLink: 'c', approvedLinks: {'a', 'c'}, packet: packet())
          .links,
      isEmpty,
    );
  });

  test('does not relay expired, malformed or unapproved packets', () {
    final router = MeshRelay('b');
    expect(
      router
          .receive(fromLink: 'x', approvedLinks: {'a', 'c'}, packet: packet())
          .links,
      isEmpty,
    );
    expect(
      router
          .receive(
            fromLink: 'a',
            approvedLinks: {'a', 'c'},
            packet: packet(hops: 0),
          )
          .links,
      isEmpty,
    );
    router.clear();
    expect(
      router
          .receive(
            fromLink: 'a',
            approvedLinks: {'a', 'c'},
            packet: packet(hops: 7),
          )
          .links,
      isEmpty,
    );
  });

  test('does not forward a looped packet back from its own origin', () {
    final router = MeshRelay('a');
    final result = router.receive(
      fromLink: 'b',
      approvedLinks: {'b', 'other'},
      packet: packet(),
    );
    expect(result.links, isEmpty);
    expect(result.delivery, isNull);
  });

  test(
    'a shorter route can forward after a longer path exhausted its hops',
    () {
      final router = MeshRelay('b');
      final first = router.receive(
        fromLink: 'a',
        approvedLinks: {'a', 'c'},
        packet: packet(hops: 0),
      );
      expect(first.links, isEmpty);
      final shorter = router.receive(
        fromLink: 'a',
        approvedLinks: {'a', 'c'},
        packet: packet(hops: 2),
      );
      expect(shorter.links, {'c'});
      expect(shorter.forward!['hops'], 1);
    },
  );

  test(
    'a destination delivers only once even when a shorter route arrives',
    () {
      final router = MeshRelay('c');
      expect(
        router
            .receive(
              fromLink: 'b',
              approvedLinks: {'b'},
              packet: packet(hops: 0),
            )
            .delivery,
        isNotNull,
      );
      expect(
        router
            .receive(
              fromLink: 'b',
              approvedLinks: {'b'},
              packet: packet(hops: 2),
            )
            .delivery,
        isNull,
      );
    },
  );
}
