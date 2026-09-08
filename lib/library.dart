import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'channel.dart';

class Library extends ChangeNotifier {
  Library(this.preferences) {
    try {
      final saved = preferences.getString('library.v1');
      if (saved != null) {
        final json = jsonDecode(saved) as Map<String, dynamic>;
        final restored = (json['channels'] as List)
            .map(
              (item) =>
                  Channel.fromJson(Map<String, dynamic>.from(item as Map)),
            )
            .where((channel) => networkUri(channel.url) != null)
            .toList();
        final savedFavorites = Set<String>.from(json['favorites'] as List);
        channels = restored;
        favorites = savedFavorites;
        sourceName = json['sourceName'] as String? ?? 'My playlist';
      }
    } catch (_) {
      loadError =
          'The saved playlist could not be restored. Please import it again.';
    }
  }

  final SharedPreferences preferences;
  List<Channel> channels = [];
  Set<String> favorites = {};
  String sourceName = 'My library';
  String? loadError;
  Future<void> _pending = Future.value();

  Future<void> replace(List<Channel> imported, String name) {
    channels = imported;
    sourceName = name;
    favorites.retainAll(imported.map((channel) => channel.url));
    return _save();
  }

  Future<void> add(Channel channel) {
    if (!channels.any((item) => item.url == channel.url)) {
      channels = [...channels, channel];
    }
    return _save();
  }

  Future<void> toggleFavorite(Channel channel) {
    if (!favorites.remove(channel.url)) favorites.add(channel.url);
    return _save();
  }

  Future<void> _save() {
    final payload = jsonEncode({
      'channels': channels.map((channel) => channel.toJson()).toList(),
      'favorites': favorites.toList(),
      'sourceName': sourceName,
    });
    notifyListeners();
    final operation = _pending.then((_) async {
      if (!await preferences.setString('library.v1', payload)) {
        throw StateError('Could not save the library.');
      }
    });
    _pending = operation.catchError((Object _) {});
    return operation;
  }
}
