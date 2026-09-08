import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'channel.dart';

class XtreamException implements Exception {
  const XtreamException(this.message);
  final String message;
  @override
  String toString() => message;
}

class XtreamImport {
  const XtreamImport({required this.channels, required this.sourceName});
  final List<Channel> channels;
  final String sourceName;
}

typedef XtreamLoader =
    Future<XtreamImport> Function({
      required String server,
      required String username,
      required String password,
    });

/// Accept a server root or an API URL, without retaining pasted query secrets.
Uri xtreamServerUri(String value) {
  final uri = networkUri(value);
  if (uri == null || uri.userInfo.isNotEmpty) {
    throw const XtreamException(
      'Enter an HTTP or HTTPS server URL, including its port if required.',
    );
  }
  final segments = uri.pathSegments.where((part) => part.isNotEmpty).toList();
  if (segments.isNotEmpty &&
      const [
        'player_api.php',
        'get.php',
        'xmltv.php',
      ].contains(segments.last.toLowerCase())) {
    segments.removeLast();
  }
  return Uri(
    scheme: uri.scheme,
    host: uri.host,
    port: uri.hasPort ? uri.port : null,
    pathSegments: ['', ...segments, ''],
  );
}

class XtreamApi {
  XtreamApi(
    this.client, {
    this.timeout = const Duration(seconds: 30),
    this.maxResponseBytes = 50 * 1024 * 1024,
  });
  final http.Client client;
  final Duration timeout;
  final int maxResponseBytes;

  Future<XtreamImport> importLive({
    required String server,
    required String username,
    required String password,
  }) async {
    final base = xtreamServerUri(server);
    final user = username.trim();
    if (user.isEmpty || password.isEmpty) {
      throw const XtreamException('Enter your username and password.');
    }
    final prefix = base.pathSegments.where((part) => part.isNotEmpty).toList();
    Uri apiUri([String? action]) => base.replace(
      pathSegments: [...prefix, 'player_api.php'],
      queryParameters: {
        'username': user,
        'password': password,
        'action': ?action,
      },
    );

    try {
      final account = await _get(apiUri());
      final info = account is Map ? account['user_info'] : null;
      if (info is! Map ||
          !const ['1', 'true'].contains(info['auth'].toString())) {
        throw const XtreamException(
          'Login failed. Check your server, username and password.',
        );
      }
      final status = info['status']?.toString().trim().toLowerCase();
      if (status != null && status.isNotEmpty && status != 'active') {
        throw const XtreamException(
          'This account is expired or inactive. Contact your provider.',
        );
      }
      final rawFormats = info['allowed_output_formats'];
      final formats = rawFormats is List
          ? rawFormats.map((item) => item.toString().toLowerCase()).toSet()
          : <String>{};
      final extension = formats.isEmpty || formats.contains('ts')
          ? 'ts'
          : formats.contains('m3u8')
          ? 'm3u8'
          : null;
      if (extension == null) {
        throw const XtreamException(
          'This account does not allow TS or HLS live streams.',
        );
      }

      final responses = await Future.wait([
        _get(apiUri('get_live_categories')),
        _get(apiUri('get_live_streams')),
      ]);
      final categories = <String, String>{};
      for (final item in _list(responses[0])) {
        if (item is! Map) continue;
        final id = item['category_id']?.toString();
        final name = item['category_name']?.toString().trim() ?? '';
        if (id != null && name.isNotEmpty) categories[id] = name;
      }
      final channels = <Channel>[];
      final seen = <String>{};
      for (final item in _list(responses[1])) {
        if (item is! Map) continue;
        final id = item['stream_id']?.toString() ?? '';
        if (!RegExp(r'^\d+$').hasMatch(id) ||
            int.tryParse(id) == 0 ||
            !seen.add(id)) {
          continue;
        }
        final name = item['name']?.toString().trim() ?? '';
        final icon = item['stream_icon']?.toString().trim() ?? '';
        channels.add(
          Channel(
            name: name.isEmpty ? 'Channel $id' : name,
            url: base
                .replace(
                  pathSegments: [
                    ...prefix,
                    'live',
                    user,
                    password,
                    '$id.$extension',
                  ],
                )
                .toString(),
            group: categories[item['category_id']?.toString()] ?? 'General',
            logo: icon.isEmpty
                ? null
                : networkUri(icon, base: base)?.toString(),
          ),
        );
      }
      if (channels.isEmpty) {
        throw const XtreamException(
          'Login succeeded, but this account has no available live channels.',
        );
      }
      return XtreamImport(
        channels: channels,
        sourceName: base.hasPort ? '${base.host}:${base.port}' : base.host,
      );
    } on XtreamException {
      rethrow;
    } on TimeoutException {
      throw const XtreamException(
        'The server took too long to respond. Please try again.',
      );
    } catch (_) {
      // Never display raw exceptions or response bodies: they can contain credentials.
      throw const XtreamException(
        'Unable to connect to the provider. Check the server URL and your connection.',
      );
    }
  }

  List<dynamic> _list(dynamic value) {
    if (value is List) return value;
    if (value is Map && value.isEmpty) return [];
    throw const XtreamException(
      'The provider returned an invalid channel list. Please try again.',
    );
  }

  Future<dynamic> _get(Uri uri) => (() async {
    final response = await client.send(
      http.Request('GET', uri)..headers['Accept'] = 'application/json',
    );
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw const XtreamException(
        'Access denied. Check your login details and account status.',
      );
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw XtreamException(
        'The provider returned HTTP ${response.statusCode}. Please try again.',
      );
    }
    final bytes = <int>[];
    await for (final chunk in response.stream) {
      if (bytes.length + chunk.length > maxResponseBytes) {
        throw const XtreamException(
          'The provider response is too large to import.',
        );
      }
      bytes.addAll(chunk);
    }
    try {
      return jsonDecode(
        utf8.decode(bytes).replaceFirst(RegExp(r'^\uFEFF'), ''),
      );
    } on FormatException {
      throw const XtreamException(
        'The server did not return a valid Xtream Codes response. Check the server URL.',
      );
    }
  })().timeout(timeout);
}
