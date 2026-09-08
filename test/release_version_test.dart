import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv/settings_screen.dart';

void main() {
  test('release/version.json matches the version in pubspec', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final declared = RegExp(
      r'^version:\s*(\S+)\+(\d+)\s*$',
      multiLine: true,
    ).firstMatch(pubspec);
    expect(
      declared,
      isNotNull,
      reason: 'pubspec.yaml needs a "version: x.y.z+n" line',
    );

    final published = ReleaseInfo.fromJson(
      jsonDecode(File('release/version.json').readAsStringSync()),
    );
    expect(published, isNotNull, reason: 'release/version.json is malformed');

    // The published manifest is what tells an installed copy that a newer
    // build exists. If it drifts from pubspec, devices are told the wrong
    // thing — so they are checked together.
    expect(
      published!.version,
      declared!.group(1),
      reason: 'version.json version must match pubspec',
    );
    expect(
      published.build,
      int.parse(declared.group(2)!),
      reason: 'version.json build must match the +n in pubspec',
    );
  });

  test('release details are only accepted when they are usable', () {
    expect(ReleaseInfo.fromJson(null), isNull);
    expect(ReleaseInfo.fromJson('0.4.0'), isNull);
    expect(ReleaseInfo.fromJson({'version': '0.4.0'}), isNull);
    expect(ReleaseInfo.fromJson({'build': 4}), isNull);
    expect(ReleaseInfo.fromJson({'version': '', 'build': 4}), isNull);
    expect(ReleaseInfo.fromJson({'version': '0.4.0', 'build': 'x'}), isNull);

    final info = ReleaseInfo.fromJson({
      'version': '0.4.0',
      'build': '4',
      'notes': '  ',
    });
    expect(info?.version, '0.4.0');
    expect(info?.build, 4);
    // Blank notes are absent rather than an empty line in the dialog.
    expect(info?.notes, isNull);
  });
}
