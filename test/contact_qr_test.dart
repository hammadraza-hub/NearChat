import 'package:flutter_test/flutter_test.dart';
import 'package:nearchat/services/contact_qr.dart';
import 'package:nearchat/state/app_state.dart';
import 'reconnect_test.dart' show MemoryPreferences;

class FailingIdentityPreferences extends MemoryPreferences {
  @override
  Future<bool> setString(String key, String value) async =>
      key == 'identity' ? false : super.setString(key, value);
}

void main() {
  const id = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
  test('QR round trips Unicode and preserves the stable user ID', () {
    final qr = ContactQr(id: id, name: 'علی 😀', hint: '1234567890abcdef');
    final decoded = ContactQr.parse(qr.encode());
    expect(decoded.id, id);
    expect(decoded.name, 'علی 😀');
    expect(decoded.hint, qr.hint);
    expect(
      ContactQr.parse(ContactQr(id: id, name: 'New name').encode()).id,
      id,
    );
  });
  test('only valid, bounded NearChat contact payloads are accepted', () {
    final good = ContactQr(id: id, name: 'Ali').encode();
    for (final bad in [
      'https://example.com',
      good.replaceFirst('v=1', 'v=2'),
      '$good&id=$id',
      '$good&secret=anything',
      '$good#fragment',
      good.replaceFirst(id, 'bad-id'),
      '$good&hint=not-a-hint',
      ContactQr(
        id: id,
        name: 'Ali',
      ).encode().replaceFirst('name=Ali', 'name=%0A'),
      'x' * 1025,
    ]) {
      expect(() => ContactQr.parse(bad), throwsFormatException, reason: bad);
    }
    expect(() => SafetyQr.parse(good), throwsFormatException);
    expect(
      () => ContactQr.parse(SafetyQr.encode('ABCDEF1234567890')),
      throwsFormatException,
    );
  });
  test('safety QR format preserves the independently compared code', () {
    expect(
      SafetyQr.parse(SafetyQr.encode('ABCDEF1234567890')),
      'ABCDEF1234567890',
    );
    expect(
      () => SafetyQr.parse('nearchat://verify?v=1&code=short'),
      throwsFormatException,
    );
  });
  test(
    'each installation gets a persisted distinct ID; restart keeps it',
    () async {
      final prefs = MemoryPreferences();
      final first = AppState(prefs), other = AppState(MemoryPreferences());
      await first.load();
      await other.load();
      final restarted = AppState(prefs);
      expect(first.identity, restarted.identity);
      expect(first.identity, isNot(other.identity));
      first.dispose();
      other.dispose();
      restarted.dispose();
    },
  );
  test(
    'identity write failure stops startup instead of issuing an unsaved QR',
    () async {
      final state = AppState(FailingIdentityPreferences());
      await expectLater(state.load(), throwsStateError);
      state.dispose();
    },
  );
}
