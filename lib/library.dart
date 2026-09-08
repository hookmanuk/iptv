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
        channels = restored;
        // Favourites are stored in display order. Older releases wrote an
        // unordered set to the same field, so any order is acceptable input.
        _setFavorites((json['favorites'] as List).cast<String>());
        sourceName = json['sourceName'] as String? ?? 'My playlist';
      }
    } catch (_) {
      loadError =
          'The saved playlist could not be restored. Please import it again.';
    }
  }

  final SharedPreferences preferences;
  List<Channel> channels = [];

  /// Favourite channel URLs, in the order the home screen shows them.
  List<String> favorites = [];
  Set<String> _favoriteUrls = {};
  String sourceName = 'My library';
  String? loadError;
  Future<void> _pending = Future.value();

  bool isFavorite(String url) => _favoriteUrls.contains(url);

  /// The favourite channels in display order, skipping any that the current
  /// playlist no longer contains.
  List<Channel> get favoriteChannels {
    final byUrl = {for (final channel in channels) channel.url: channel};
    return [
      for (final url in favorites)
        if (byUrl[url] != null) byUrl[url]!,
    ];
  }

  void _setFavorites(Iterable<String> urls) {
    favorites = [];
    _favoriteUrls = {};
    for (final url in urls) {
      if (_favoriteUrls.add(url)) favorites.add(url);
    }
  }

  Future<void> replace(List<Channel> imported, String name) {
    channels = imported;
    sourceName = name;
    final kept = imported.map((channel) => channel.url).toSet();
    _setFavorites(favorites.where(kept.contains));
    return _save();
  }

  Future<void> add(Channel channel) {
    if (!channels.any((item) => item.url == channel.url)) {
      channels = [...channels, channel];
    }
    return _save();
  }

  /// Adds a favourite at the end of the list, or removes an existing one.
  Future<void> toggleFavorite(Channel channel) {
    if (_favoriteUrls.remove(channel.url)) {
      favorites.remove(channel.url);
    } else {
      _favoriteUrls.add(channel.url);
      favorites.add(channel.url);
    }
    return _save();
  }

  /// Moves [url] into the place currently held by [targetUrl], shifting the
  /// others along. Both are identified by URL rather than position so that a
  /// favourite the current playlist no longer contains — hidden from the grid
  /// but still stored — cannot shift the move onto the wrong channel.
  Future<void> moveFavorite(String url, String targetUrl) {
    final from = favorites.indexOf(url);
    final to = favorites.indexOf(targetUrl);
    if (from < 0 || to < 0 || from == to) return Future.value();
    favorites.removeAt(from);
    favorites.insert(to, url);
    return _save();
  }

  Future<void> _save() {
    final payload = jsonEncode({
      'channels': channels.map((channel) => channel.toJson()).toList(),
      'favorites': favorites,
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
