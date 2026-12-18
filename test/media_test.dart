import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:nearchat/domain/chat.dart';
import 'package:nearchat/domain/media.dart';
import 'package:nearchat/services/frames.dart';
import 'package:nearchat/services/media_phone.dart';
import 'package:nearchat/state/app_state.dart';
import 'package:nearchat/ui/media_widgets.dart';
import 'offline_test.dart' show Memory, Wire;

class DropWire extends Wire {
  DropWire(super.id);
  bool rejectNextChunk = false;
  bool legacy = false;
  final binaryByLink = <String, bool>{};
  @override
  Future<void> send(String link, Packet data) async {
    if (legacy && (data['t'] == 'ask' || data['t'] == 'yes')) {
      data = Map.of(data)..remove('binaryMedia');
    }
    if (data['t'] == 'chunk') binaryByLink[link] = data['data'] is Uint8List;
    if (rejectNextChunk && data['t'] == 'chunk') {
      rejectNextChunk = false;
      throw StateError('Test interruption');
    }
    return super.send(link, data);
  }
}

Future<void> until(bool Function() done) async {
  for (int i = 0; i < 400 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(done(), isTrue);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  final sound = Uint8List(9017)..setAll(4, ascii.encode('ftypM4A '));
  final voice = Attachment.describe(voiceMime, sound, seconds: 2);
  test('partial, damaged, excessive or out-of-order files are rejected', () {
    expect(
      () => Attachment(photoMime, mediaLimit + 1, voice.digest, 0),
      throwsFormatException,
    );
    expect(() => Attachment(voiceMime, 50, '../bad', 0), throwsFormatException);
    final incoming = IncomingMedia(freshId(), voice, 'Sender');
    expect(() => incoming.append(1, 'AAAA'), throwsFormatException);
    expect(() => incoming.append(0, 'AAAA'), throwsFormatException);
    final bad = Uint8List.fromList(sound)..last = 1;
    expect(() {
      for (int offset = 0; offset < bad.length; offset += chunkSize) {
        incoming.append(
          offset,
          base64Encode(
            bad.sublist(offset, (offset + chunkSize).clamp(0, bad.length)),
          ),
        );
      }
    }, throwsFormatException);
    final decoder = FrameDecoder();
    final decoded = frames({
      't': 'chunk',
      'data': base64Encode(sound.sublist(0, chunkSize)),
    }, payload: 244).expand(decoder.add).single;
    expect(base64Decode(decoded['data']), sound.sublist(0, chunkSize));
  });

  for (final group in [false, true]) {
    test(
      '${group ? 'Group' : 'Private'} photos, voice clips, retry, restart and deletion',
      () async {
        final dir = await Directory.systemTemp.createTemp('near_files_');
        addTearDown(() => dir.delete(recursive: true));
        final prefs = await SharedPreferences.getInstance();
        final book = Memory();
        final a = DropWire('a'),
            b = DropWire('b'),
            c = DropWire('c')..legacy = true;
        a.endpoints.addAll({'b': b, 'c': c});
        b.endpoints['a'] = a;
        c.endpoints['a'] = a;
        PhoneVault vault(String id) =>
            PhoneVault(root: Directory('${dir.path}/$id'));
        final host = AppState(
          prefs,
          transport: a,
          history: book,
          mediaVault: vault('a'),
        );
        final bob = AppState(prefs, transport: b, mediaVault: vault('b'));
        final guest = AppState(prefs, transport: c, mediaVault: vault('c'));
        await host.setName('Ali');
        await bob.setName('Bilal');
        await guest.setName('Sara');
        await host.start(hosting: true, group: group ? 'Trip' : null);
        await bob.start(hosting: false);
        await bob.join('a');
        await host.answer('b', true);
        if (group) {
          await guest.start(hosting: false);
          await guest.join('a');
          await host.answer('c', true);
        }
        final photo = compressPhoto(
          img.encodePng(img.Image(width: 1120, height: 760)),
        );
        expect(img.decodeJpg(photo)!.width, photoEdge);
        expect(photo.length, lessThanOrEqualTo(photoBudget));
        expect(photo.length, greaterThan(chunkSize));
        final image = Attachment.describe(photoMime, photo);
        await host.sendMedia(host.current!, image, photo);
        await until(
          () => host.current!.messages.single.status == MessageStatus.delivered,
        );
        expect(
          await bob.vault.read(bob.current!.messages.single.attachment!),
          photo,
        );
        expect(a.binaryByLink['b'], true);
        if (group) expect(a.binaryByLink['c'], false);
        b.rejectNextChunk = true;
        await bob.sendMedia(bob.current!, voice, sound);
        await until(
          () => bob.current!.messages.last.status == MessageStatus.failed,
        );
        expect(b.binaryByLink['a'], true);
        expect(host.current!.messages.length, 1);
        final retry = bob.current!.messages.last;
        bob.send(bob.current!, retry.text, retry: retry);
        await until(() => retry.status == MessageStatus.delivered);
        expect(
          await host.vault.read(host.current!.messages.last.attachment!),
          sound,
        );
        if (group) {
          await until(() => guest.current!.messages.length == 2);
          expect(guest.current!.messages.last.author, 'Bilal');
          expect(await guest.vault.read(voice), sound);
        }
        host.markRead(host.current!, host.current!.messages.last);
        if (group) {
          expect(retry.status, MessageStatus.delivered);
          guest.markRead(guest.current!, guest.current!.messages.last);
        }
        expect(retry.status, MessageStatus.read);
        bob.markRead(bob.current!, bob.current!.messages.first);
        if (group) {
          guest.markRead(guest.current!, guest.current!.messages.first);
        }
        expect(host.current!.messages.first.status, MessageStatus.read);
        expect(book.data, isNot(contains(base64Encode(sound))));
        await host.stop();
        await bob.stop();
        if (group) await guest.stop();
        await Future<void>.delayed(Duration.zero);
        final restore = AppState(prefs, history: book, mediaVault: vault('a'));
        await restore.load();
        expect(restore.conversations.single.messages.map((m) => m.text), [
          'Photo',
          'Voice note',
        ]);
        expect(await restore.vault.read(image), photo);
        restore.clearChats();
        await until(
          () => Directory('${dir.path}/a/attachments').listSync().isEmpty,
        );
        for (final s in [restore, host, bob, guest]) {
          s.dispose();
        }
      },
    );
  }
}
