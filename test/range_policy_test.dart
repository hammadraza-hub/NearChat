import 'package:flutter_test/flutter_test.dart';
import 'package:nearchat/services/range_policy.dart';

void main() {
  test('weak or stale one-hop link costs more than two healthy hops', () {
    final healthy = linkCost(rssi: -60, silent: Duration.zero);
    expect(
      linkCost(rssi: -95, silent: Duration.zero),
      greaterThan(healthy * 2),
    );
    expect(
      linkCost(rssi: -60, silent: const Duration(seconds: 55)),
      greaterThan(healthy * 2),
    );
    expect(linkCost(silent: Duration.zero), healthy);
  });
  test('hysteresis ignores small fluctuations but releases a poor route', () {
    expect(
      retainRoute(
        currentCost: 2.4,
        bestCost: 2,
        age: const Duration(seconds: 30),
        currentHealthy: true,
      ),
      isTrue,
    );
    expect(
      retainRoute(
        currentCost: 6,
        bestCost: 2,
        age: const Duration(seconds: 2),
        currentHealthy: true,
      ),
      isFalse,
    );
    expect(
      retainRoute(
        currentCost: 2,
        bestCost: 2,
        age: Duration.zero,
        currentHealthy: false,
      ),
      isFalse,
    );
  });
  test('retry delay backs off and remains bounded', () {
    expect(
      [for (var i = 0; i < 7; i++) retryDelay(i).inSeconds],
      [2, 4, 8, 16, 30, 30, 30],
    );
  });
}
