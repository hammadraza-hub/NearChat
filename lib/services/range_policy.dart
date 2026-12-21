import 'dart:math' as math;

/// Conservative bounded costs. RSSI is a quality hint, never a distance.
double linkCost({int? rssi, required Duration silent, int writeMs = 0}) {
  final signal = rssi == null ? 0.0 : ((-70 - rssi) / 5).clamp(0.0, 5.0);
  final stale = ((silent.inSeconds - 24) / 12).clamp(0.0, 4.0);
  final slow = (writeMs / 1500).clamp(0.0, 2.0);
  return 1 + signal + stale + slow;
}

Duration retryDelay(int failures) =>
    Duration(seconds: math.min(30, 2 * (1 << failures.clamp(0, 4))));

bool retainRoute({
  required double currentCost,
  required double bestCost,
  required Duration age,
  required bool currentHealthy,
}) =>
    currentHealthy &&
    (currentCost <= bestCost + 0.75 ||
        (age.inSeconds < 20 && currentCost <= bestCost + 2));
