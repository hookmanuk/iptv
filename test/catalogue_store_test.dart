import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:iptv/catalogue_store.dart';
import 'package:iptv/channel.dart';
import 'package:iptv/library.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FailingStore extends CatalogueStore {
  _FailingStore(super.directory);
  @override
  Future<void> write(String payload) async =>
      throw const FileSystemException('Full');
}

class _GatedStore extends CatalogueStore {
  _GatedStore(super.directory);
  final started = Completer<void>();
  final resume = Completer<void>();
  @override
  Future<void> write(String payload) async {
    started.complete();
    await resume.future;
    await super.write(payload);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late SharedPreferences preferences;
  const channel = Channel(name: 'News', url: 'https://example.com/1');

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('iptv-catalogue-test-');
    SharedPreferences.setMockInitialValues({});
    preferences = await SharedPreferences.getInstance();
    final old = Library(preferences);
    await old.replace([channel], 'Provider');
    await old.toggleFavorite(channel);
  });
  tearDown(() => directory.delete(recursive: true));

  test(
    'migration removes legacy catalogue only after file save succeeds',
    () async {
      final store = CatalogueStore(directory);
      final library = await Library.load(preferences, catalogueStore: store);
      expect(library.channels.single.name, 'News');
      expect(preferences.containsKey('library.v1'), isTrue);
      await library.replace([channel], 'Updated');
      expect(preferences.containsKey('library.v1'), isFalse);
      final restored = await Library.load(preferences, catalogueStore: store);
      expect(restored.loadError, isNull);
      expect(restored.channels.single.url, channel.url);
      expect(restored.sourceName, 'Updated');
      expect(restored.favorites, [channel.url]);
    },
  );

  test('failed migration retains the working legacy catalogue', () async {
    final store = _FailingStore(directory);
    final library = await Library.load(preferences, catalogueStore: store);
    await expectLater(
      library.replace([channel], 'Updated'),
      throwsA(isA<FileSystemException>()),
    );
    expect(preferences.containsKey('library.v1'), isTrue);
    final restored = await Library.load(preferences, catalogueStore: store);
    expect(restored.sourceName, 'Provider');
    expect(restored.favorites, [channel.url]);
  });

  test(
    'an interrupted replacement is ignored and complete files replace safely',
    () async {
      final store = CatalogueStore(directory);
      final library = await Library.load(preferences, catalogueStore: store);
      await library.replace([channel], 'First');
      await File('${store.file.path}.next').writeAsString('{partial');
      expect(
        (await Library.load(preferences, catalogueStore: store)).sourceName,
        'First',
      );
      await library.replace([channel], 'Second');
      expect(
        (await Library.load(preferences, catalogueStore: store)).sourceName,
        'Second',
      );
    },
  );

  test('bad files fall back to legacy data or report an error', () async {
    final store = CatalogueStore(directory);
    await store.write('{broken');
    expect(
      (await Library.load(preferences, catalogueStore: store)).sourceName,
      'Provider',
    );
    await preferences.remove('library.v1');
    expect(
      (await Library.load(preferences, catalogueStore: store)).loadError,
      isNotNull,
    );
    await store.write('{"channels":[]}');
    expect(
      (await Library.load(preferences, catalogueStore: store)).loadError,
      isNotNull,
    );
  });

  test('favourite edits during file writes survive migration', () async {
    final store = _GatedStore(directory);
    final library = await Library.load(preferences, catalogueStore: store);
    final saving = library.replace([channel], 'Updated');
    await store.started.future;
    await library.toggleFavorite(channel);
    store.resume.complete();
    await saving;
    expect(
      (await Library.load(preferences, catalogueStore: store)).favorites,
      isEmpty,
    );
  });
}
