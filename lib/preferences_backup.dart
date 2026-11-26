import 'dart:convert';
import 'dart:io';
import 'package:shared_preferences/shared_preferences.dart';

/// The copy's name, inside a `backups` folder in the app's own data folder.
const preferencesBackupName = 'preferences-before-sync.json';

/// Saves a copy of everything stored — watch progress, favourites, episode
/// lists, settings, the login — before this version moves any of it under a
/// user or syncs it with another device.
///
/// Written once and never replaced, so it always holds what the device had
/// before. A fresh install has nothing to keep, and writes nothing. Returns
/// the copy, or null where there was nothing to copy.
Future<File?> backUpPreferencesOnce(
  SharedPreferences preferences,
  Directory directory,
) async {
  final file = File('${directory.path}/backups/$preferencesBackupName');
  if (await file.exists()) return file;
  final keys = preferences.getKeys();
  if (keys.isEmpty) return null;
  final payload = jsonEncode({
    'savedAt': DateTime.now().toUtc().toIso8601String(),
    'values': {for (final key in keys) key: preferences.get(key)},
  });
  await file.parent.create(recursive: true);
  // Written beside the real name and moved into place, so a copy cut off
  // half way is never mistaken for a whole one.
  final partial = File('${file.path}.part');
  await partial.writeAsString(payload, flush: true);
  await partial.rename(file.path);
  return file;
}

/// Puts every value in [backup] back, over whatever is stored now. Keys the
/// backup does not hold are left as they are.
Future<void> restorePreferences(
  SharedPreferences preferences,
  File backup,
) async {
  final json = jsonDecode(await backup.readAsString()) as Map<String, dynamic>;
  final values = json['values'] as Map<String, dynamic>;
  for (final MapEntry(:key, :value) in values.entries) {
    final stored = switch (value) {
      final String value => preferences.setString(key, value),
      final bool value => preferences.setBool(key, value),
      final int value => preferences.setInt(key, value),
      final double value => preferences.setDouble(key, value),
      final List<dynamic> value => preferences.setStringList(
        key,
        value.cast<String>(),
      ),
      _ => Future.value(true),
    };
    if (!await stored) throw StateError('Could not restore $key.');
  }
}
