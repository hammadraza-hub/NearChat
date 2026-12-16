import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:nearchat/services/local_phone.dart';
import 'package:nearchat/services/path_registration.dart';

class RegistrationProbe extends PathRegistration {
  int calls = 0;
  @override
  void start() => calls++;
}

void main() {
  test(
    'phone writes its private file before requesting path registration',
    () async {
      final folder = await Directory.systemTemp.createTemp('nearchat_storage_');
      addTearDown(() => folder.delete(recursive: true));
      final file = File('${folder.path}/${PathRegistration.relativePath}');
      final registration = RegistrationProbe();
      final store = PhoneHistory(file, registration);
      expect(await store.read(), isNull);
      expect(registration.calls, 0);
      const body = '["سلام 📱"]';
      await store.write(body);
      expect(registration.calls, 1);
      expect(await PhoneHistory(file, registration).read(), body);
      expect(await File('${file.path}.tmp').exists(), isFalse);
      await store.write('[]');
      expect(await file.readAsString(), '[]');
    },
  );

  test('failed saves do not register a nonexistent history file', () async {
    final folder = await Directory.systemTemp.createTemp('nearchat_failure_');
    addTearDown(() => folder.delete(recursive: true));
    final registration = RegistrationProbe();
    final store = PhoneHistory(
      File('${folder.path}/missing/history-v1.json'),
      registration,
    );
    await expectLater(store.write('[]'), throwsA(isA<FileSystemException>()));
    expect(registration.calls, 0);
  });
}
